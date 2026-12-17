import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/features/ai/models/ai_assistant_preferences.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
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
}
