import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mobile_ver/core/network/api_client.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ai_assistant_preferences.dart';
import 'ai_chat_service.dart';

class AiThinkingSyncResult {
  const AiThinkingSyncResult({
    required this.effort,
    this.maxEffort,
  });

  final AiThinkingEffort? effort;
  final AiThinkingEffort? maxEffort;
}

class AiThinkingSyncController extends ChangeNotifier {
  AiThinkingSyncController({
    required Future<AiThinkingSyncResult> Function(AiThinkingEffort effort)
    syncRemote,
    Future<String?> Function()? resolveStorageKey,
    Future<SharedPreferences?> Function()? resolvePrefs,
    this.debounceDuration = const Duration(seconds: 4),
    this.rateLimitBackoffInitial = const Duration(seconds: 15),
    this.rateLimitBackoffMax = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _syncRemote = syncRemote,
       _resolveStorageKey = resolveStorageKey ?? _defaultStorageKey,
       _resolvePrefs = resolvePrefs ?? _defaultPrefs,
       _clock = clock ?? DateTime.now;

  final Future<AiThinkingSyncResult> Function(AiThinkingEffort effort)
  _syncRemote;
  final Future<String?> Function() _resolveStorageKey;
  final Future<SharedPreferences?> Function() _resolvePrefs;
  final Duration debounceDuration;
  final Duration rateLimitBackoffInitial;
  final Duration rateLimitBackoffMax;
  final DateTime Function() _clock;

  AiThinkingEffort? _maxEffort;
  AiThinkingEffort? _currentEffort;
  AiThinkingEffort? _lastSyncedEffort;
  bool _isSaving = false;
  bool _isPendingDebounce = false;
  bool _isInteracting = false;
  bool _isRateLimited = false;
  int _rateLimitAttempts = 0;
  String? _errorMessage;
  Timer? _debounceTimer;
  Timer? _backoffTimer;
  int _generation = 0;
  bool _resyncRequested = false;
  bool _disposed = false;
  String? _activeStorageKey;
  SharedPreferences? _cachedPrefs;

  bool get isAvailable => _maxEffort != null && _currentEffort != null;

  AiThinkingEffort? get currentEffort => _currentEffort;

  AiThinkingEffort? get lastSyncedEffort => _lastSyncedEffort;

  AiThinkingEffort? get maxEffort => _maxEffort;

  bool get isDirty =>
      _maxEffort != null &&
      _currentEffort != null &&
      _currentEffort != _lastSyncedEffort;

  bool get isSaving => _isSaving;

  bool get isPendingSync => _isPendingDebounce || _isSaving;

  bool get isInteracting => _isInteracting;

  bool get isRateLimited => _isRateLimited;

  bool get isGlowActive =>
      isAvailable && (_isInteracting || _isSaving || _isPendingDebounce);

  String? get errorMessage => _errorMessage;

  static Future<String?> _defaultStorageKey() async {
    try {
      final user = await LocalStorage.getCachedUser();
      return user == null
          ? null
          : 'polylife.ai.thinking.${ApiClient.baseUrl}.${user.id}';
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<SharedPreferences?> _defaultPrefs() async {
    try {
      return await SharedPreferences.getInstance();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> configureFromPreferences(AiAssistantPreferences prefs) async {
    if (_disposed) return;
    _generation++;
    _cancelTimers();
    _resyncRequested = false;
    _isSaving = false;
    _isRateLimited = false;
    _rateLimitAttempts = 0;
    _errorMessage = null;

    final max = prefs.maxThinkingEffort;
    _maxEffort = max;
    if (max == null) {
      _lastSyncedEffort = null;
      _currentEffort = null;
      _notify();
      return;
    }

    final serverEffort = (prefs.thinkingEffort ?? AiThinkingEffort.low).clampTo(
      max,
    );
    _lastSyncedEffort = serverEffort;
    _currentEffort = serverEffort;

    _activeStorageKey = await _resolveStorageKey();
    _cachedPrefs = await _resolvePrefs();
    if (_disposed) return;

    final saved = _readLocal();
    if (saved != null && saved.dirty) {
      final restored = saved.effort.clampTo(max);
      if (restored != serverEffort) {
        _currentEffort = restored;
        _scheduleDebounce();
      } else {
        await _clearStorage();
      }
    } else if (saved != null) {
      await _clearStorage();
    }
    _notify();
  }

  void applyServerPreferences(AiAssistantPreferences prefs) {
    if (_disposed) return;
    _generation++;
    _cancelTimers();
    _resyncRequested = false;
    _isSaving = false;
    _isRateLimited = false;
    _rateLimitAttempts = 0;
    _errorMessage = null;

    final max = prefs.maxThinkingEffort;
    _maxEffort = max;
    if (max == null) {
      _lastSyncedEffort = null;
      _currentEffort = null;
    } else {
      final serverEffort = (prefs.thinkingEffort ?? AiThinkingEffort.low)
          .clampTo(max);
      _lastSyncedEffort = serverEffort;
      _currentEffort = serverEffort;
    }
    unawaited(_clearStorage());
    _notify();
  }

  void setInteracting(bool interacting) {
    if (_disposed || _isInteracting == interacting) return;
    _isInteracting = interacting;
    _notify();
  }

  void select(AiThinkingEffort effort) {
    if (_disposed || _maxEffort == null) return;
    final next = effort.clampTo(_maxEffort!);
    if (next == _currentEffort && _errorMessage == null && !_isRateLimited) {
      return;
    }

    _currentEffort = next;
    _errorMessage = null;
    _isRateLimited = false;
    _rateLimitAttempts = 0;

    if (_currentEffort == _lastSyncedEffort) {
      _generation++;
      _cancelTimers();
      _resyncRequested = false;
      _isSaving = false;
      unawaited(_clearStorage());
      _notify();
      return;
    }

    unawaited(_writeDirty(next));
    _scheduleDebounce();
    _notify();
  }

  AiThinkingEffort? prepareForChatSend() {
    if (_disposed || !isAvailable) return null;
    _cancelTimers();
    _resyncRequested = false;
    _generation++;
    _isSaving = false;
    _isRateLimited = false;
    _errorMessage = null;
    _notify();
    return _currentEffort;
  }

  Future<void> confirmChatSubmitted(AiThinkingEffort? sentEffort) async {
    if (_disposed || !isAvailable) return;
    if (sentEffort != null && _maxEffort != null) {
      _lastSyncedEffort = sentEffort.clampTo(_maxEffort!);
    }
    if (_currentEffort == _lastSyncedEffort) {
      _cancelTimers();
      _isSaving = false;
      await _clearStorage();
    } else {
      await _writeDirty(_currentEffort!);
      _scheduleDebounce();
    }
    _notify();
  }

  void restorePendingAfterChatError({AiChatApiException? error}) {
    if (_disposed || !isAvailable) return;
    if (error != null &&
        (error.code == 'thinking_effort_not_allowed' ||
            ((error.statusCode == 403 || error.statusCode == 422) &&
                error.code != null &&
                error.code!.contains('thinking')))) {
      rejectEntitlement(error.message);
      return;
    }
    if (isDirty) {
      unawaited(_writeDirty(_currentEffort!));
      _scheduleDebounce();
      _notify();
    }
  }

  void rejectEntitlement([String? message]) {
    if (_disposed) return;
    _generation++;
    _cancelTimers();
    _resyncRequested = false;
    _isSaving = false;
    _isRateLimited = false;
    _currentEffort = _lastSyncedEffort;
    _errorMessage = message != null && message.trim().isNotEmpty
        ? message.trim()
        : 'Pilihan penalaran tidak tersedia untuk paketmu.';
    unawaited(_clearStorage());
    _notify();
  }

  Future<void> flush({bool respectRateLimit = false}) async {
    if (_disposed || !isAvailable || !isDirty) return;
    if (respectRateLimit && _isRateLimited) return;
    _cancelTimers();
    if (_isSaving) {
      _resyncRequested = true;
      return;
    }

    final target = _currentEffort!;
    final opGen = ++_generation;
    _isSaving = true;
    _resyncRequested = false;
    _isRateLimited = false;
    _notify();

    try {
      final result = await _syncRemote(target);
      if (_disposed || opGen != _generation) return;

      if (result.maxEffort != null) {
        _maxEffort = result.maxEffort;
      }
      final max = _maxEffort!;
      final synced = (result.effort ?? target).clampTo(max);
      _lastSyncedEffort = synced;
      _rateLimitAttempts = 0;
      _isRateLimited = false;
      _errorMessage = null;
      if (_currentEffort == synced) {
        await _clearStorage();
      } else {
        await _writeDirty(_currentEffort!);
        _resyncRequested = true;
      }
    } on AiChatApiException catch (error) {
      if (_disposed || opGen != _generation) return;
      if (error.statusCode == 429) {
        _isRateLimited = true;
        _rateLimitAttempts++;
        await _writeDirty(_currentEffort!);
        _scheduleRateLimitBackoff();
      } else if (error.statusCode == 403 || error.statusCode == 422) {
        _cancelTimers();
        _resyncRequested = false;
        _currentEffort = _lastSyncedEffort;
        _errorMessage = error.message;
        await _clearStorage();
      } else {
        await _writeDirty(_currentEffort!);
        _errorMessage = error.message;
      }
    } catch (_) {
      if (_disposed || opGen != _generation) return;
      await _writeDirty(_currentEffort!);
      _errorMessage = 'Pilihan penalaran belum tersinkron.';
    } finally {
      if (!_disposed && opGen == _generation) {
        _isSaving = false;
        _notify();
        if (_resyncRequested && isDirty && !_isRateLimited) {
          _resyncRequested = false;
          unawaited(flush());
        }
      }
    }
  }

  Future<void> flushOnDispose() async {
    if (!isAvailable || !isDirty || _isSaving || _isRateLimited) return;
    final target = _currentEffort!;
    final storageKey = _activeStorageKey;
    final prefs = _cachedPrefs;
    try {
      await _syncRemote(target);
      if (storageKey != null && prefs != null) {
        await prefs.remove(storageKey);
      }
    } catch (_) {
      // Best-effort flush during widget disposal; dirty entry stays in storage.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelTimers();
    _resyncRequested = false;
    super.dispose();
  }

  void _scheduleDebounce() {
    _cancelTimers();
    if (!isDirty) return;
    _isPendingDebounce = true;
    _debounceTimer = Timer(debounceDuration, () {
      _debounceTimer = null;
      _isPendingDebounce = false;
      if (!_disposed) {
        unawaited(flush());
      }
    });
  }

  void _scheduleRateLimitBackoff() {
    _backoffTimer?.cancel();
    if (!isDirty || _disposed) return;
    final multiplier = math.pow(2, math.max(0, _rateLimitAttempts - 1)).toInt();
    final delayMs = math.min(
      rateLimitBackoffMax.inMilliseconds,
      rateLimitBackoffInitial.inMilliseconds * multiplier,
    );
    _backoffTimer = Timer(Duration(milliseconds: delayMs), () {
      _backoffTimer = null;
      if (!_disposed && isDirty) {
        _isRateLimited = false;
        unawaited(flush());
      }
    });
  }

  void _cancelTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _backoffTimer?.cancel();
    _backoffTimer = null;
    _isPendingDebounce = false;
  }

  _StoredThinkingDraft? _readLocal() {
    final key = _activeStorageKey;
    final prefs = _cachedPrefs;
    if (key == null || prefs == null) return null;
    try {
      final raw = prefs.getString(key);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final effort = AiThinkingEffort.parse(decoded['value']);
      if (effort == null) return null;
      return _StoredThinkingDraft(
        effort: effort,
        dirty: decoded['dirty'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDirty(AiThinkingEffort effort) async {
    _activeStorageKey ??= await _resolveStorageKey();
    _cachedPrefs ??= await _resolvePrefs();
    final key = _activeStorageKey;
    final prefs = _cachedPrefs;
    if (key == null || prefs == null) return;
    try {
      await prefs.setString(
        key,
        jsonEncode({
          'value': effort.name,
          'dirty': true,
          'updatedAt': _clock().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {
      // Restricted device storage must never block interaction.
    }
  }

  Future<void> _clearStorage() async {
    final key = _activeStorageKey;
    final prefs = _cachedPrefs;
    if (key == null || prefs == null) return;
    try {
      await prefs.remove(key);
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}

class _StoredThinkingDraft {
  const _StoredThinkingDraft({required this.effort, required this.dirty});

  final AiThinkingEffort effort;
  final bool dirty;
}
