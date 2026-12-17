import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:mobile_ver/core/network/api_client.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ai_assistant_preferences.dart';
import '../models/ai_settings.dart';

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
      () => ApiClient.get('/ai/sessions/$sessionId'),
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

  Future<Map<String, dynamic>> send(String message, {int? sessionId}) async {
    // The server may have accepted the message before the response timed out.
    // Reuse the same request ID so the retry retrieves the original run.
    final payload = <String, Object?>{
      'message': message,
      'session_id': sessionId,
      'request_id': _requestId(),
      'stream_reply': true,
    };
    try {
      final mode = await preferredResponseMode();
      if (mode != null) payload['response_mode'] = mode.value;
    } on PlatformException {
      // Device preferences are optional. The API can select the plan default.
    }

    Future<Map<String, dynamic>> submit() async {
      final response = await ApiClient.post('/ai/chat', payload);
      return _decode(response.body, response.statusCode);
    }

    try {
      return await submit();
    } on TimeoutException {
      return submit();
    } on AiChatApiException catch (error) {
      // This rejection happens before a run is accepted. A plan may have
      // changed since the mode was saved on this device.
      if (error.code != 'mode_not_allowed' ||
          payload.remove('response_mode') == null) {
        rethrow;
      }
      return _retryTimeout(submit);
    }
  }

  Future<Map<String, dynamic>> run(int runId) async {
    final response = await _retryTimeout(
      () => ApiClient.get('/ai/runs/$runId'),
    );
    return _decode(response.body, response.statusCode, acceptRunning: true);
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
      throw AiChatApiException(
        body['message']?.toString() ?? 'Permintaan AI gagal.',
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
