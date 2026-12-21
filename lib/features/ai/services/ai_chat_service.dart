import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_ver/core/network/api_client.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ai_assistant_preferences.dart';
import '../models/ai_chat_models.dart';
import '../models/ai_settings.dart';
import 'ai_thinking_sync.dart';
import 'science_executor.dart';

class AiChatApiException implements Exception {
  const AiChatApiException(this.message, {required this.statusCode, this.code});

  final String message;
  final int statusCode;
  final String? code;

  bool get isEntitlementBlocked => statusCode == 402 || statusCode == 403;

  @override
  String toString() => message;
}

class AiChatService {
  AiChatService({ScienceExecutor? executor})
    : _executor = executor ?? AndroidScienceExecutor();

  final ScienceExecutor _executor;
  late final String _clientId = _requestId();
  int? _ticket;
  Map<String, dynamic>? _submission;
  bool _disposed = false;
  http.Client? _events;

  void closeScience() {
    _disposed = true;
    _events?.close();
    if (_ticket != null && _submission == null) {
      unawaited(_executor.cancel());
    }
  }

  Future<AiAssistantPreferences> assistantPreferences() async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/assistant-settings'),
    );
    return AiAssistantPreferences.fromJson(
      _decode(response.body, response.statusCode),
    );
  }

  Future<AiAssistantPreferences> updateAssistantPreferences(
    Map<String, String?> changes,
  ) async {
    final response = await ApiClient.patch('/ai/assistant-settings', changes);
    return AiAssistantPreferences.fromJson(
      _decode(response.body, response.statusCode),
    );
  }

  Future<AiThinkingSyncResult> syncThinkingEffort(
    AiThinkingEffort effort,
  ) async {
    var response = await ApiClient.patch('/ai/settings/thinking', {
      'thinking_effort': effort.name,
    });
    if (response.statusCode == 404) {
      response = await ApiClient.patch('/ai/assistant-settings', {
        'thinking_effort': effort.name,
      });
    }
    final body = _decode(response.body, response.statusCode);
    return AiThinkingSyncResult(
      effort: AiThinkingEffort.parse(body['thinking_effort']) ?? effort,
      maxEffort: AiThinkingEffort.parse(body['max_thinking_effort']),
    );
  }

  Future<AiWelcomePrompt> welcomePrompt() async {
    try {
      final response = await _retryTimeout(() => ApiClient.get('/ai/welcome'));
      final body = _decode(response.body, response.statusCode);
      return AiWelcomePrompt.fromJson(body);
    } catch (_) {
      return AiWelcomePrompt.fallback;
    }
  }

  Future<AiWorkspaceBootstrap> loadInitialWorkspace() async {
    if (runtimeType == AiChatService) {
      final response = await _retryTimeout(
        () => ApiClient.get('/ai/sessions?include=welcome_prompt'),
      );
      final body = _decode(response.body, response.statusCode);
      final list = ((body['sessions'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final prompt =
          AiWelcomePrompt.tryParse(body['welcome_prompt']) ??
          AiWelcomePrompt.fallback;
      return AiWorkspaceBootstrap(sessions: list, welcomePrompt: prompt);
    }

    final list = await sessions();
    return AiWorkspaceBootstrap(
      sessions: list,
      welcomePrompt: AiWelcomePrompt.fallback,
    );
  }

  Future<AiResponseMode?> preferredResponseMode() async {
    final key = await _responseModeKey();
    if (key == null) return null;
    final prefs = await SharedPreferences.getInstance();
    return AiResponseMode.parse(prefs.getString(key));
  }

  Future<void> saveResponseMode(AiResponseMode mode) async {
    final key = await _responseModeKey();
    if (key == null) {
      throw StateError('Sesi akun tidak tersedia.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, mode.value)) {
      throw StateError('Pilihan mode belum tersimpan.');
    }
  }

  Future<String?> _responseModeKey() async {
    final user = await LocalStorage.getCachedUser();
    return user == null
        ? null
        : 'polylife.ai.mode.${ApiClient.baseUrl}.${user.id}';
  }

  Future<AiSettings> settings() async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/entitlement?include=reset_bank'),
    );
    return AiSettings.fromJson(_decode(response.body, response.statusCode));
  }

  Future<Map<String, dynamic>?> entitlement() async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/entitlement'),
    );
    final body = _decode(response.body, response.statusCode);
    final raw = body['entitlement'];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  Future<List<Map<String, dynamic>>> sessions() async {
    final response = await _retryTimeout(() => ApiClient.get('/ai/sessions'));
    final body = _decode(response.body, response.statusCode);
    return ((body['sessions'] as List?) ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<Map<String, dynamic>> messages(int sessionId) async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/sessions/$sessionId?include=process'),
    );
    return _decode(response.body, response.statusCode);
  }

  Future<void> deleteSession(int sessionId) async {
    final response = await ApiClient.delete('/ai/sessions/$sessionId');
    if (response.statusCode == 404) {
      // A prior request may have succeeded without returning a response.
      // Confirm the session is gone through the existing read endpoint.
      try {
        await messages(sessionId);
      } on AiChatApiException catch (error) {
        if (error.statusCode == 404) return;
        rethrow;
      }
    }
    final result = _decode(response.body, response.statusCode);
    if (result['status'] != 'success' || result['session_id'] != sessionId) {
      throw const FormatException('Server belum mengonfirmasi penghapusan.');
    }
  }

  Future<Map<String, dynamic>> send(
    String message, {
    int? sessionId,
    AiThinkingEffort? thinkingEffort,
    String? welcomePromptKey,
  }) async {
    // The server may have accepted the message before the response timed out.
    // Reuse the same request ID so the retry retrieves the original run.
    final trimmedWelcomeKey = welcomePromptKey?.trim();
    final payload = <String, Object?>{
      'message': message,
      'session_id': sessionId,
      'request_id': _requestId(),
      'stream_reply': true,
      if (_executor.version != null) 'science_runtime': _executor.version,
      if (thinkingEffort != null) 'thinking_effort': thinkingEffort.name,
      if (sessionId == null &&
          trimmedWelcomeKey != null &&
          trimmedWelcomeKey.isNotEmpty &&
          trimmedWelcomeKey != AiWelcomePrompt.defaultKey)
        'welcome_prompt_key': trimmedWelcomeKey,
    };
    try {
      final mode = await preferredResponseMode();
      if (mode != null) payload['response_mode'] = mode.value;
    } on MissingPluginException {
      // Device preferences are optional. The API can select the plan default.
    } on PlatformException {
      // Device preferences are optional. The API can select the plan default.
    }

    Future<Map<String, dynamic>> submit() async {
      final response = await ApiClient.post('/ai/chat', payload);
      return _decode(response.body, response.statusCode);
    }

    var retriedModeCompat = false;
    var retriedWelcomeCompat = false;
    while (true) {
      try {
        return await _retryTimeout(submit);
      } on AiChatApiException catch (error) {
        // This rejection happens before a run is accepted. A plan may have
        // changed since the mode was saved on this device.
        if (!retriedModeCompat &&
            error.code == 'mode_not_allowed' &&
            payload.remove('response_mode') != null) {
          retriedModeCompat = true;
          continue;
        }
        // Older servers or stale welcome keys reject welcome_prompt_key with 422.
        if (!retriedWelcomeCompat &&
            error.statusCode == 422 &&
            payload.remove('welcome_prompt_key') != null) {
          retriedWelcomeCompat = true;
          continue;
        }
        rethrow;
      }
    }
  }

  Stream<Map<String, dynamic>> watchRun(
    int runId, {
    required bool stream,
  }) async* {
    final elapsed = Stopwatch()..start();
    const limit = Duration(seconds: 1020);
    while (stream && !_disposed && elapsed.elapsed < limit) {
      final client = http.Client();
      _events = client;
      try {
        final response = await ApiClient.openEvents(
          client,
          '/ai/runs/$runId/events?include=process',
        );
        if (response.statusCode != 200 ||
            response.headers['content-type']?.startsWith('text/event-stream') !=
                true) {
          break;
        }
        await for (final status in decodeRunEvents(
          response.stream.timeout(const Duration(seconds: 5)),
        )) {
          if (_disposed) return;
          if (status['science_execution'] != null) {
            // Use the existing receipt/retry path until local computation settles.
            stream = false;
            break;
          }
          yield status;
          if (status['status'] != 'running') return;
        }
      } on Exception {
        // The original request remains active. Observe that same run via JSON.
        break;
      } finally {
        client.close();
        _events = null;
      }
    }

    var failures = 0;
    for (var attempt = 0; !_disposed && elapsed.elapsed < limit; attempt++) {
      await Future<void>.delayed(
        Duration(milliseconds: attempt < 15 ? 1000 : 1500),
      );
      if (_disposed) return;
      try {
        final status = await run(runId);
        failures = 0;
        yield status;
        if (status['status'] != 'running') return;
      } on Exception {
        if (++failures >= 3) rethrow;
      }
    }
  }

  static Stream<Map<String, dynamic>> decodeRunEvents(
    Stream<List<int>> bytes,
  ) async* {
    Map<String, dynamic>? status;
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final event = jsonDecode(line.substring(5));
      if (event is! Map<String, dynamic>) throw const FormatException();
      if (event['reconnect'] == true) return;
      if (event['status'] != null) {
        status = event;
      } else if (status != null) {
        final previous = status['partial_reply'] ?? '';
        status = {
          ...status,
          'partial_reply':
              event['partial_reply'] ?? '$previous${event['delta']}',
        };
      } else {
        throw const FormatException();
      }
      yield status;
      if (status['status'] != 'running') return;
    }
    throw const FormatException('Incomplete event stream');
  }

  Future<Map<String, dynamic>> run(int runId) async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/runs/$runId?include=process'),
    );
    final status = _decode(
      response.body,
      response.statusCode,
      acceptRunning: true,
    );
    final execution = status['science_execution'];
    if (!_disposed &&
        _executor.version != null &&
        execution is Map &&
        execution['id'] is int) {
      await _handleScience(execution['id'] as int);
    } else {
      _ticket = null;
      _submission = null;
    }
    return status;
  }

  Future<void> _handleScience(int id) async {
    // A retry reuses both the claim ID and the exact receipt, never the script.
    final path = '/ai/science/$id';
    if (_ticket != id) {
      _ticket = id;
      _submission = null;
    }
    if (_submission == null) {
      final response = await ApiClient.post('$path/claim', {
        'client_id': _clientId,
      });
      if (response.statusCode == 409) return;
      final claim = _decode(response.body, response.statusCode);
      if (claim['id'] != id || claim['execution_mode'] != 'client_script') {
        return;
      }
      final receipt = <String, dynamic>{
        'token': claim['token'],
        'attempt': claim['attempt'],
      };
      if (_disposed || claim['auto_execute'] != true) {
        receipt['failure'] = 'cancelled';
      } else {
        try {
          final program = claim['program'];
          if (program is! Map<String, dynamic>) throw const FormatException();
          receipt['result'] = await _executor.execute(program);
        } on FormatException {
          receipt['failure'] = 'invalid_input';
        } on MissingPluginException {
          receipt['failure'] = 'unavailable';
        } on PlatformException catch (e) {
          receipt['failure'] =
              const {
                'cancelled',
                'timeout',
                'unavailable',
                'version_mismatch',
                'syntax_error',
              }.contains(e.code)
              ? e.code
              : 'execution_failed';
        }
      }
      _submission = receipt;
    }
    final response = await ApiClient.post('$path/submit', _submission!);
    if (response.statusCode != 409) _decode(response.body, response.statusCode);
  }

  Future<T> _retryTimeout<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on TimeoutException {
      return request();
    }
  }

  Map<String, dynamic> _decode(
    String source,
    int statusCode, {
    bool acceptRunning = false,
  }) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) throw const FormatException('Respons AI tidak valid.');
    final body = Map<String, dynamic>.from(decoded);
    final success = statusCode >= 200 && statusCode < 300;
    if (!success && !(acceptRunning && statusCode == 202)) {
      String? fieldMessage;
      final errors = body['errors'];
      if (statusCode == 422 && errors is Map) {
        for (final entry in errors.values) {
          if (entry is List && entry.isNotEmpty && entry.first != null) {
            final text = entry.first.toString().trim();
            if (text.isNotEmpty) {
              fieldMessage = text;
              break;
            }
          }
        }
      }
      final rawMessage = body['message']?.toString().trim();
      throw AiChatApiException(
        (fieldMessage != null &&
                (rawMessage == null ||
                    rawMessage.isEmpty ||
                    rawMessage == 'The given data was invalid.'))
            ? fieldMessage
            : (rawMessage != null && rawMessage.isNotEmpty
                  ? rawMessage
                  : 'Permintaan AI gagal.'),
        statusCode: statusCode,
        code: body['code']?.toString(),
      );
    }
    return body;
  }

  String _requestId() {
    final random = Random.secure();
    String group(int length) => List.generate(
      length,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
    return '${group(8)}-${group(4)}-4${group(3)}-a${group(3)}-${group(12)}';
  }
}
