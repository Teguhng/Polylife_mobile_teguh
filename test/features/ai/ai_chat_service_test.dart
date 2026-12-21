import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/features/ai/models/ai_assistant_preferences.dart';
import 'package:mobile_ver/features/ai/models/ai_chat_models.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
import 'package:mobile_ver/features/ai/services/science_executor.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalStorage.resetMemoryCacheForTest();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storage,
      (_) async => 'fixture-token',
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, null);
  });

  test(
    'native ticket retries the receipt without rerunning the program',
    () async {
      const channel = MethodChannel('polylife/science');
      var calls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls++;
        return utf8.encode(
          '{"values":{"total":19},"checks":[{"name":"sum","passed":true}],"trusted":true}',
        );
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final service = AiChatService();
      final submissions = <String>[];
      await http.runWithClient(
        () async {
          await expectLater(service.run(42), throwsA(isA<TimeoutException>()));
          await service.run(42);
        },
        () => MockClient((req) async {
          if (req.url.path.endsWith('/runs/42')) {
            return http.Response(
              '{"status":"running","science_execution":{"id":3}}',
              202,
            );
          }
          if (req.url.path.endsWith('/3/claim')) {
            return http.Response(
              jsonEncode({
                'id': 3,
                'auto_execute': true,
                'execution_mode': 'client_script',
                'token': 'fixture',
                'attempt': 1,
                'program': {
                  'version': 'client-js-1',
                  'source': 'function compute(){}',
                  'inputs': {},
                  'checks': ['sum'],
                  'hash': 'a' * 64,
                },
              }),
              200,
            );
          }
          expect(req.url.path, '/api/v1/ai/science/3/submit');
          submissions.add(req.body);
          if (submissions.length == 1) throw TimeoutException('response lost');
          return http.Response('{"status":"accepted"}', 202);
        }),
      );
      expect(calls, 1);
      expect(submissions.first, submissions.last);
      expect(jsonDecode(submissions.last)['result']['values']['total'], 19);
      expect(submissions.last, isNot(contains('trusted')));
    },
  );

  test('rejects changed output names and nonfinite results', () {
    for (final value in [19, double.infinity]) {
      expect(
        () => AndroidScienceExecutor.validateResult(
          {
            'values': {'total': value},
            'checks': [],
          },
          [value == 19 ? 'wrong' : 'total'],
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'SSE joins split UTF-8, replaces previews and preserves final data',
    () async {
      final bytes = utf8.encode(
        'data: {"status":"running","partial_reply":"Halo"}\n\n'
        'data: {"delta":" 🌏"}\n\n'
        'data: {"partial_reply":"Revisi"}\n\n'
        'data: {"status":"success","reply":"Final"}\n\n',
      );
      final events = await AiChatService.decodeRunEvents(
        Stream.fromIterable(bytes.map((b) => [b])),
      ).toList();
      expect(events[1]['partial_reply'], 'Halo 🌏');
      expect(events[2]['partial_reply'], 'Revisi');
      expect(events.last['reply'], 'Final');
    },
  );

  test('interrupted SSE continues the same run without resubmitting', () async {
    final paths = <String>[];
    final events = await http.runWithClient(
      () => AiChatService().watchRun(12, stream: true).toList(),
      () => MockClient((request) async {
        expect(request.method, 'GET');
        paths.add(request.url.path);
        if (paths.length == 1) {
          expect(request.headers['Accept'], 'text/event-stream');
          expect(request.headers['Authorization'], isNotEmpty);
          return http.Response(
            'data: {"status":"running","partial_reply":"He"}\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.Response('{"status":"success","reply":"Hello"}', 200);
      }),
    );
    expect(paths, ['/api/v1/ai/runs/12/events', '/api/v1/ai/runs/12']);
    expect(events.first['partial_reply'], 'He');
    expect(events.last['reply'], 'Hello');
  });

  test('retries a timed-out submission with the same request ID', () async {
    final payloads = <Map<String, dynamic>>[];
    final accepted = await http.runWithClient(
      () => AiChatService().send('Ringkas pengeluaran.', sessionId: 12),
      () => MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/ai/chat');
        payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (payloads.length == 1) throw TimeoutException('First response lost');
        return http.Response('{"run_id":25,"session_id":12}', 202);
      }),
    );

    expect(accepted['run_id'], 25);
    expect(payloads, hasLength(2));
    expect(payloads.first['request_id'], isNotEmpty);
    expect(payloads.last, payloads.first);
  });

  test(
    'stores mode per account and uses the plan default if it expires',
    () async {
      final service = AiChatService();
      await LocalStorage.saveUser(User.fromJson({'id': 42}));
      await service.saveResponseMode(AiResponseMode.standard);
      await LocalStorage.saveUser(User.fromJson({'id': 43}));
      expect(await service.preferredResponseMode(), isNull);
      await LocalStorage.saveUser(User.fromJson({'id': 42}));
      final payloads = <Map<String, dynamic>>[];

      await http.runWithClient(
        () => service.send('Halo'),
        () => MockClient((request) async {
          payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          return payloads.length == 1
              ? http.Response(
                  '{"code":"mode_not_allowed","message":"Mode terkunci."}',
                  403,
                )
              : http.Response('{"run_id":25,"session_id":12}', 202);
        }),
      );

      expect(payloads, hasLength(2));
      expect(payloads.first['response_mode'], 'default');
      expect(payloads.last.containsKey('response_mode'), isFalse);
      expect(payloads.last['request_id'], payloads.first['request_id']);
    },
  );

  test('retries a status timeout without losing the completed reply', () async {
    var calls = 0;
    final result = await http.runWithClient(
      () => AiChatService().run(25),
      () => MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/ai/runs/25');
        if (++calls == 1) throw TimeoutException('Temporary timeout');
        return http.Response('{"status":"success","reply":"Ringkasan"}', 200);
      }),
    );

    expect(calls, 2);
    expect(result['reply'], 'Ringkasan');
  });

  test('a delete retry checks whether the session is already gone', () async {
    final methods = <String>[];
    await http.runWithClient(
      () => AiChatService().deleteSession(25),
      () => MockClient((request) async {
        expect(request.url.path, '/api/v1/ai/sessions/25');
        methods.add(request.method);
        return http.Response('{"message":"Percakapan tidak ditemukan."}', 404);
      }),
    );
    expect(methods, ['DELETE', 'GET']);
  });

  test('surfaces persistent timeouts after a single retry', () async {
    var calls = 0;
    await expectLater(
      http.runWithClient(
        () => AiChatService().run(25),
        () => MockClient((_) async {
          calls++;
          throw TimeoutException('No response');
        }),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(calls, 2);
  });

  test(
    'AI settings request Bank Reset and keep weekly billing semantics',
    () async {
      final dashboard = await http.runWithClient(
        () => AiChatService().settings(),
        () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/v1/ai/entitlement');
          expect(request.url.queryParameters, {'include': 'reset_bank'});
          return http.Response(
            jsonEncode({
              'entitlement': {
                'plan_name': 'Plus',
                'weekly_token_limit': 1250000,
                'weekly_tokens_used': 1500000,
                'weekly_resets_at': '2026-12-14T19:57:00+07:00',
                'monthly_token_limit': 5000000,
                'monthly_tokens_used': 1500000,
                'allowed_modes': ['eco', 'default'],
              },
              'reset_bank': {
                'enabled': true,
                'cap_pct': 25,
                'available_total': 2,
                'checkpoints': [
                  {
                    'title': 'Reset 5 Jam',
                    'progress_pct': 100,
                    'can_claim': true,
                  },
                ],
              },
            }),
            200,
          );
        }),
      );

      final weekly = dashboard.quotas.single;
      expect(weekly.label, 'Mingguan');
      expect(weekly.usedFraction, 1);
      expect(weekly.resetsAt, DateTime.utc(2026, 12, 14, 12, 57));
      expect(dashboard.resetBank?.availableTickets, 2);
      expect(dashboard.resetBank?.capacityPercent, 25);
      expect(dashboard.resetBank?.checkpoints.single.canClaim, isTrue);
    },
  );

  test('fetches entitlement summary and parses 402 quota error', () async {
    final entitlement = await http.runWithClient(
      () => AiChatService().entitlement(),
      () => MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/ai/entitlement');
        return http.Response(
          '{"entitlement":{"plan_code":"free","plan_name":"Free","monthly_token_limit":60000,"monthly_tokens_remaining":45000}}',
          200,
        );
      }),
    );

    expect(entitlement?['plan_name'], 'Free');
    expect(entitlement?['monthly_tokens_remaining'], 45000);

    await expectLater(
      http.runWithClient(
        () => AiChatService().send('Halo'),
        () => MockClient(
          (_) async => http.Response(
            '{"status":"error","code":"monthly_token_limit_exceeded","message":"Kuota habis."}',
            402,
          ),
        ),
      ),
      throwsA(
        isA<AiChatApiException>()
            .having((e) => e.statusCode, 'statusCode', 402)
            .having((e) => e.code, 'code', 'monthly_token_limit_exceeded')
            .having(
              (e) => e.isEntitlementBlocked,
              'isEntitlementBlocked',
              isTrue,
            ),
      ),
    );
  });

  test('welcomePrompt returns server greeting and falls back safely on errors', () async {
    final prompt = await http.runWithClient(
      () => AiChatService().welcomePrompt(),
      () => MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/ai/welcome');
        return http.Response(
          '{"welcome_prompt":{"key":"urgent_deadline","text":"Cicil yang paling dekat dulu?"}}',
          200,
        );
      }),
    );
    expect(prompt.key, 'urgent_deadline');
    expect(prompt.text, 'Cicil yang paling dekat dulu?');

    final fallback = await http.runWithClient(
      () => AiChatService().welcomePrompt(),
      () => MockClient((_) async => http.Response('{"message":"Server error"}', 500)),
    );
    expect(fallback, AiWelcomePrompt.fallback);
  });

  test('loadInitialWorkspace uses single include=welcome_prompt call or fake sessions()', () async {
    var requests = 0;
    final bootstrap = await http.runWithClient(
      () => AiChatService().loadInitialWorkspace(),
      () => MockClient((request) async {
        requests++;
        expect(request.url.path, '/api/v1/ai/sessions');
        expect(request.url.queryParameters, {'include': 'welcome_prompt'});
        return http.Response(
          jsonEncode({
            'sessions': [
              {'id': 7, 'title': 'Catatan Kalkulus'},
            ],
            'welcome_prompt': {
              'key': 'in_class',
              'text': 'Mau catat poin kelas?',
            },
          }),
          200,
        );
      }),
    );
    expect(requests, 1);
    expect(bootstrap.sessions.single['id'], 7);
    expect(bootstrap.welcomePrompt.key, 'in_class');

    final fake = _FakeSessionsOverrideService();
    var fakeHttpCalls = 0;
    final fakeBootstrap = await http.runWithClient(
      fake.loadInitialWorkspace,
      () => MockClient((_) async {
        fakeHttpCalls++;
        return http.Response('{}', 500);
      }),
    );
    expect(fakeHttpCalls, 0);
    expect(fakeBootstrap.sessions.single['id'], 99);
    expect(fakeBootstrap.welcomePrompt, AiWelcomePrompt.fallback);
  });

  test('send forwards thinking_effort and welcome_prompt_key on turn 1 with 422 retry', () async {
    final payloads = <Map<String, dynamic>>[];
    final accepted = await http.runWithClient(
      () => AiChatService().send(
        'Iya boleh',
        thinkingEffort: AiThinkingEffort.high,
        welcomePromptKey: 'urgent_deadline',
      ),
      () => MockClient((request) async {
        payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (payloads.length == 1) {
          return http.Response(
            '{"message":"The given data was invalid.","errors":{"welcome_prompt_key":["Tidak valid."]}}',
            422,
          );
        }
        return http.Response('{"run_id":31,"session_id":14}', 202);
      }),
    );

    expect(accepted['run_id'], 31);
    expect(payloads, hasLength(2));
    expect(payloads.first['thinking_effort'], 'high');
    expect(payloads.first['welcome_prompt_key'], 'urgent_deadline');
    expect(payloads.last.containsKey('welcome_prompt_key'), isFalse);
    expect(payloads.last['request_id'], payloads.first['request_id']);

    // Follow-up turns or default key never include welcome_prompt_key.
    final followUpPayloads = <Map<String, dynamic>>[];
    await http.runWithClient(
      () => AiChatService().send(
        'Lanjut',
        sessionId: 14,
        thinkingEffort: AiThinkingEffort.low,
        welcomePromptKey: 'urgent_deadline',
      ),
      () => MockClient((request) async {
        followUpPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"run_id":32,"session_id":14}', 202);
      }),
    );
    expect(followUpPayloads.single.containsKey('welcome_prompt_key'), isFalse);
    expect(followUpPayloads.single['thinking_effort'], 'low');
  });

  test('messages and run request include=process and parse sanitized process steps', () async {
    final sessionPayload = await http.runWithClient(
      () => AiChatService().messages(17),
      () => MockClient((request) async {
        expect(request.url.path, '/api/v1/ai/sessions/17');
        expect(request.url.queryParameters, {'include': 'process'});
        return http.Response(
          jsonEncode({
            'messages': [
              {
                'id': 1,
                'role': 'user',
                'content': 'Cek tugas',
                'created_at': '2026-12-20T10:00:00Z',
              },
              {
                'id': 2,
                'role': 'assistant',
                'content': 'Ada 2 tugas.',
                'process': {
                  'phase': 'completed',
                  'duration_ms': 1400,
                  'steps': [
                    {
                      'kind': 'tool_call',
                      'status': 'completed',
                      'label': 'Memeriksa daftar tugas',
                      'execution_mode': null,
                      'duration_ms': 900,
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    final parsed = (sessionPayload['messages'] as List)
        .map((e) => AiChatMessage.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    expect(parsed.first.isUser, isTrue);
    expect(parsed.last.process?.summaryLabel, 'Proses AI · 2 dtk');
    expect(parsed.last.process?.steps.single.label, 'Memeriksa daftar tugas');

    final runPayload = await http.runWithClient(
      () => AiChatService().run(55),
      () => MockClient((request) async {
        expect(request.url.path, '/api/v1/ai/runs/55');
        expect(request.url.queryParameters, {'include': 'process'});
        return http.Response(
          jsonEncode({
            'status': 'running',
            'process': {
              'phase': 'processing',
              'duration_ms': null,
              'steps': [
                {
                  'kind': 'tool_call',
                  'status': 'running',
                  'label': 'Menjalankan skrip lokal',
                  'execution_mode': 'client_script',
                  'duration_ms': null,
                },
              ],
            },
          }),
          202,
        );
      }),
    );
    final liveProcess = AiRunProcess.tryParse(runPayload['process']);
    expect(liveProcess?.scriptCount, 1);
    expect(liveProcess?.steps.single.isRunning, isTrue);
  });

  test('syncThinkingEffort uses dedicated endpoint with 404 assistant-settings fallback', () async {
    final endpoints = <String>[];
    final res = await http.runWithClient(
      () => AiChatService().syncThinkingEffort(AiThinkingEffort.high),
      () => MockClient((request) async {
        expect(request.method, 'PATCH');
        endpoints.add(request.url.path);
        if (request.url.path.endsWith('/settings/thinking')) {
          return http.Response('{"message":"Not Found"}', 404);
        }
        expect(request.url.path, '/api/v1/ai/assistant-settings');
        return http.Response(
          jsonEncode({
            'assistant_name': 'PolyBot',
            'personality_tone': 'friendly_peer',
            'allowed_modes': ['eco', 'default'],
            'default_mode': 'default',
            'thinking_effort': 'high',
            'max_thinking_effort': 'max',
          }),
          200,
        );
      }),
    );

    expect(endpoints, [
      '/api/v1/ai/settings/thinking',
      '/api/v1/ai/assistant-settings',
    ]);
    expect(res.effort, AiThinkingEffort.high);
    expect(res.maxEffort, AiThinkingEffort.max);
  });
}

class _FakeSessionsOverrideService extends AiChatService {
  @override
  Future<List<Map<String, dynamic>>> sessions() async => [
    {'id': 99, 'title': 'Dari Fake'},
  ];
}
