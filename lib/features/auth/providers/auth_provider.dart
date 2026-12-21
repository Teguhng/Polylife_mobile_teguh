import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';
import 'package:sqflite/sqflite.dart' show DatabaseException;
import 'package:mobile_ver/core/config/app_mode.dart';
import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/media/local_image_cache.dart';
import 'package:mobile_ver/core/network/api_client.dart';
import 'package:mobile_ver/core/notifications/reminder_notification_service.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/features/pengumuman/providers/pengumuman_provider.dart';
import 'package:mobile_ver/features/reminder/models/reminder_list_item.dart';

import '../models/user_model.dart';

class AuthActionResult {
  const AuthActionResult._({required this.isSuccess, required this.message});

  const AuthActionResult.success(String message)
    : this._(isSuccess: true, message: message);

  const AuthActionResult.failure(String message)
    : this._(isSuccess: false, message: message);

  final bool isSuccess;
  final String message;
}

final userProvider = StateProvider<User?>((ref) => null);
final authLoadingProvider = StateProvider<bool>((ref) => true);
final authNoticeProvider = StateProvider<String?>((ref) => null);

class AuthController extends StateNotifier<bool> {
  final Ref ref;
  final HttpApiClient _apiClient;
  final SyncService _syncService;
  final Future<bool> Function(int userId) _hasPendingOutbox;
  final Future<void> Function(int userId) _clearUserData;
  final Future<void> Function(int userId) _clearSyncedUserData;
  final Future<void> Function(int activeUserId) _clearOtherUsersData;

  bool _isHandlingAuthRejection = false;
  bool _isLoggingOut = false;

  AuthController(
    this.ref, {
    HttpApiClient apiClient = const StaticApiClientAdapter(),
    SyncService syncService = const SyncService(),
    bool autoCheckAuth = true,
    Future<bool> Function(int userId)? hasPendingOutboxOverride,
    Future<void> Function(int userId)? clearUserDataOverride,
    Future<void> Function(int activeUserId)? clearOtherUsersDataOverride,
  }) : _apiClient = apiClient,
       _syncService = syncService,
       _hasPendingOutbox =
           hasPendingOutboxOverride ?? AppDatabase.instance.hasPendingOutbox,
       _clearUserData =
           clearUserDataOverride ?? AppDatabase.instance.clearUserData,
       _clearSyncedUserData =
           clearUserDataOverride ?? AppDatabase.instance.clearSyncedUserData,
       _clearOtherUsersData =
           clearOtherUsersDataOverride ??
           AppDatabase.instance.clearOtherUsersData,
       super(false) {
    SyncService.setOnAuthRequired(_onSyncAuthRequired);
    SyncService.onTodoReminderChanged = _onTodoReminderChanged;
    SyncService.onRemindersSynced = _onRemindersSynced;
    if (autoCheckAuth) {
      _checkAuthStatus();
    } else {
      ref.read(authLoadingProvider.notifier).state = false;
    }
  }

  @override
  void dispose() {
    SyncService.setOnAuthRequired(null);
    SyncService.onTodoReminderChanged = null;
    SyncService.onRemindersSynced = null;
    super.dispose();
  }

  Future<void> _onRemindersSynced(int userId) async {
    if (_isLoggingOut || ref.read(userProvider)?.id != userId) return;
    try {
      await ReminderNotificationService.instance
          .scheduleUserRemindersFromDatabase(userId);
    } catch (_) {}
  }

  Future<void> _onTodoReminderChanged(
    int userId,
    Map<String, dynamic> reminder,
  ) async {
    if (_isLoggingOut || ref.read(userProvider)?.id != userId) return;
    // schedule() also cancels existing alarms when the reminder is inactive.
    await ReminderNotificationService.instance.schedule(
      ReminderListItem.fromJson(reminder),
    );
  }

  Future<void> _onSyncAuthRequired(
    int userId,
    int statusCode,
    String message,
  ) async {
    if (_isLoggingOut) return;
    final currentUser =
        ref.read(userProvider) ?? await LocalStorage.getCachedUser();
    if (currentUser?.id != userId) return;
    await _handleAuthRejection(
      statusCode: statusCode,
      message: message,
      currentUser: currentUser,
    );
  }

  static final User _mockUser = User(
    id: 999,
    name: 'UI Tester',
    email: 'ui.tester@polylife.local',
    role: 'user',
    roleLabel: 'Pengguna',
    accountStatus: 'active',
    emailVerifiedAt: DateTime.now().toIso8601String(),
    affiliation: const UserAffiliation(
      type: 'university',
      name: 'PolyLife UI Lab',
      studentIdType: 'nim',
      studentIdNumber: '000000',
      status: 'verified',
    ),
    profile: const UserProfile(
      displayName: 'UI Tester',
      themePreference: 'system',
      timezone: 'Asia/Jakarta',
      locale: 'id',
    ),
  );

  Future<void> checkAuthStatusForTest() => _checkAuthStatus();

  Future<void> _checkAuthStatus() async {
    if (AppMode.uiOnly) {
      ref.read(userProvider.notifier).state = _mockUser;
      state = true;
      ref.read(authLoadingProvider.notifier).state = false;
      return;
    }

    final token = await LocalStorage.getToken();
    if (token != null) {
      final cachedUser = await LocalStorage.getCachedUser();
      if (cachedUser != null) {
        ref.read(userProvider.notifier).state = cachedUser;
        state = true;
        ref.read(authLoadingProvider.notifier).state = false;
      }

      try {
        final response = await _apiClient.get('/auth/me');
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body)['data'];
          final user = User.fromJson(Map<String, dynamic>.from(data));
          await LocalStorage.saveUser(user);
          ref.read(authNoticeProvider.notifier).state = null;
          ref.read(userProvider.notifier).state = user;
          state = true;
          ref.read(authLoadingProvider.notifier).state = false;
          unawaited(_syncAfterAuth(user.id));
        } else if (response.statusCode == 401 || response.statusCode == 403) {
          final latestCachedUser = cachedUser ?? await LocalStorage.getCachedUser();
          await _handleAuthRejection(
            statusCode: response.statusCode,
            message: _messageFromResponse(
              response.body,
              response.statusCode == 403
                  ? 'Akses akun ditolak. Silakan login ulang.'
                  : 'Sesi berakhir. Silakan login kembali.',
            ),
            currentUser: latestCachedUser,
          );
        } else {
          await _restoreCachedSessionOffline();
        }
      } on StateError {
        final latestCachedUser =
            ref.read(userProvider) ?? cachedUser ?? await LocalStorage.getCachedUser();
        await _clearLocalSession(latestCachedUser);
      } catch (_) {
        // Keep local session on transient network/startup failure.
        await _restoreCachedSessionOffline();
      }
    } else {
      ref.read(userProvider.notifier).state = null;
      state = false;
    }
    ref.read(authLoadingProvider.notifier).state = false;
  }

  Future<void> _syncAfterAuth(int userId) async {
    try {
      await _syncService.recoverAuthRequiredOperations(userId);
      await _syncService.syncNow(userId);
      await ReminderNotificationService.instance
          .scheduleUserRemindersFromDatabase(userId);
    } catch (_) {}
  }

  Future<void> _restoreCachedSessionOffline() async {
    final cachedUser = await LocalStorage.getCachedUser();
    ref.read(userProvider.notifier).state = cachedUser;
    state = cachedUser != null;
    if (cachedUser != null) {
      try {
        await ReminderNotificationService.instance
            .scheduleUserRemindersFromDatabase(cachedUser.id);
      } catch (_) {}
    }
  }

  Future<String?> login(String email, String password) async {
    if (AppMode.uiOnly) {
      ref.read(userProvider.notifier).state = _mockUser;
      state = true;
      return null;
    }

    try {
      final response = await _apiClient.post('/auth/login', {
        'email': email,
        'password': password,
        'device_name': 'flutter-app',
      });

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final data =
            body['data'] as Map<String, dynamic>? ?? <String, dynamic>{};
        final token = data['access_token']?.toString() ?? '';
        final userData = data['user'];

        if (token.isEmpty || userData is! Map<String, dynamic>) {
          return 'Respons login tidak valid.';
        }

        final previousUser =
            ref.read(userProvider) ?? await LocalStorage.getCachedUser();
        final user = User.fromJson(userData);
        await _clearOtherUsersData(user.id);
        if (previousUser != null && previousUser.id != user.id) {
          await LocalImageCache.clearUserCaches(previousUser.id);
        }
        await LocalStorage.saveToken(token);
        await LocalStorage.saveUser(user);
        ref.read(authNoticeProvider.notifier).state = null;
        ref.read(userProvider.notifier).state = user;
        state = true;
        await _syncService.recoverAuthRequiredOperations(user.id);
        await _syncService.syncNow(user.id);
        try {
          await ReminderNotificationService.instance
              .scheduleUserRemindersFromDatabase(user.id);
        } catch (_) {}
        return null; // success
      } else {
        return _messageFromResponse(response.body, 'Login gagal.');
      }
    } on DatabaseException {
      return 'Data lokal aplikasi gagal diakses. Login belum dapat diselesaikan.';
    } on StateError catch (e) {
      return e.message;
    } catch (e) {
      return 'Network error occurred';
    }
  }

  Future<AuthActionResult> register({
    required String name,
    required String email,
    required String password,
    required String passwordConfirmation,
  }) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success(
        'Akun berhasil dibuat. Silakan login kembali.',
      );
    }

    try {
      final response = await ApiClient.post('/auth/register', {
        'name': name,
        'email': email,
        'password': password,
        'password_confirmation': passwordConfirmation,
      });

      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      final message = _messageFromResponse(
        response.body,
        isSuccess ? 'Akun berhasil dibuat.' : 'Registrasi gagal.',
      );

      return isSuccess
          ? AuthActionResult.success(message)
          : AuthActionResult.failure(message);
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> requestPasswordReset(String email) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success(
        'Jika email terdaftar, link reset password akan dikirim.',
      );
    }

    try {
      final response = await ApiClient.post('/auth/forgot-password', {
        'email': email,
      });

      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      final message = _messageFromResponse(
        response.body,
        isSuccess
            ? 'Jika email terdaftar, link reset password akan dikirim.'
            : 'Permintaan reset password gagal.',
      );

      return isSuccess
          ? AuthActionResult.success(message)
          : AuthActionResult.failure(message);
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> refreshCurrentUser() async {
    if (AppMode.uiOnly) {
      ref.read(userProvider.notifier).state = _mockUser;
      state = true;
      return const AuthActionResult.success('Profil diperbarui.');
    }

    try {
      final response = await _apiClient.get('/auth/me');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body)['data'];
        final user = User.fromJson(Map<String, dynamic>.from(data));
        await LocalStorage.saveUser(user);
        ref.read(authNoticeProvider.notifier).state = null;
        ref.read(userProvider.notifier).state = user;
        state = true;
        await _syncService.recoverAuthRequiredOperations(user.id);
        await _syncService.syncNow(user.id);
        return const AuthActionResult.success('Profil diperbarui.');
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        final currentUser =
            ref.read(userProvider) ?? await LocalStorage.getCachedUser();
        await _handleAuthRejection(
          statusCode: response.statusCode,
          message: _messageFromResponse(
            response.body,
            'Sesi berakhir. Silakan login kembali.',
          ),
          currentUser: currentUser,
        );
      }

      return AuthActionResult.failure(
        _messageFromResponse(response.body, 'Gagal memuat profil.'),
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure(
        'Profil lokal tetap dipakai. Koneksi belum tersedia.',
      );
    }
  }

  Future<AuthActionResult> updateProfile({
    required String displayName,
    required String bio,
    required String phone,
    required String dateOfBirth,
    required String gender,
    required String location,
    required String themePreference,
    required String timezone,
    required String locale,
  }) async {
    if (AppMode.uiOnly) {
      ref.read(userProvider.notifier).state = _mockUser;
      return const AuthActionResult.success('Profil berhasil diperbarui.');
    }

    try {
      final response = await ApiClient.patch('/profile', {
        'display_name': _nullableString(displayName),
        'bio': _nullableString(bio),
        'phone': _nullableString(phone),
        'date_of_birth': _nullableString(dateOfBirth),
        'gender': _nullableString(gender),
        'location': _nullableString(location),
        'theme_preference': themePreference,
        'timezone': _nullableString(timezone),
        'locale': _nullableString(locale),
      });

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Profil berhasil diperbarui.',
        failureFallback: 'Profil gagal diperbarui.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> uploadProfileAvatar(
    String filePath, {
    String? mimeTypeHint,
  }) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success('Foto profil berhasil diperbarui.');
    }

    try {
      final response = await ApiClient.postMultipart(
        '/profile/avatar',
        fileField: 'avatar',
        filePath: filePath,
        filename: _avatarUploadFilename(filePath, mimeTypeHint),
        contentType: _avatarUploadMediaType(filePath, mimeTypeHint),
      );

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Foto profil berhasil diperbarui.',
        failureFallback: 'Foto profil gagal diperbarui.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> uploadProfileAvatarBytes(Uint8List bytes) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success('Foto profil berhasil diperbarui.');
    }

    try {
      final response = await ApiClient.postMultipartBytes(
        '/profile/avatar',
        fileField: 'avatar',
        bytes: bytes,
        filename: 'avatar.jpg',
        contentType: MediaType('image', 'jpeg'),
      );

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Foto profil berhasil diperbarui.',
        failureFallback: 'Foto profil gagal diperbarui.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> deleteProfileAvatar() async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success('Foto profil berhasil dihapus.');
    }

    try {
      final response = await ApiClient.delete('/profile/avatar');

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Foto profil berhasil dihapus.',
        failureFallback: 'Foto profil gagal dihapus.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> updatePassword({
    required String currentPassword,
    required String password,
    required String passwordConfirmation,
  }) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success(
        'Password berhasil diperbarui. Silakan login kembali.',
      );
    }

    final currentUser =
        ref.read(userProvider) ?? await LocalStorage.getCachedUser();

    try {
      final response = await ApiClient.patch('/profile/password', {
        'current_password': currentPassword,
        'password': password,
        'password_confirmation': passwordConfirmation,
      });

      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      final message = _messageFromResponse(
        response.body,
        isSuccess
            ? 'Password berhasil diperbarui. Silakan login kembali.'
            : 'Password gagal diperbarui.',
      );

      if (!isSuccess) {
        return AuthActionResult.failure(message);
      }

      await _clearLocalSession(currentUser);

      return AuthActionResult.success(message);
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> submitAffiliationRequest({
    required String affiliationType,
    required String affiliationName,
    required String studentIdType,
    required String studentIdNumber,
  }) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success(
        'Pengajuan afiliasi berhasil dikirim.',
      );
    }

    try {
      final response = await ApiClient.post('/profile/affiliation-request', {
        'affiliation_type': affiliationType,
        'affiliation_name': affiliationName,
        'student_id_type': studentIdType,
        'student_id_number': studentIdNumber,
      });

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Pengajuan afiliasi berhasil dikirim.',
        failureFallback: 'Pengajuan afiliasi gagal dikirim.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> cancelAffiliationRequest() async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success('Pengajuan afiliasi dibatalkan.');
    }

    try {
      final response = await ApiClient.delete('/profile/affiliation-request');

      return _persistUserActionResponse(
        response.body,
        response.statusCode,
        successFallback: 'Pengajuan afiliasi dibatalkan.',
        failureFallback: 'Pengajuan afiliasi gagal dibatalkan.',
      );
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<AuthActionResult> deleteAccount({required String password}) async {
    if (AppMode.uiOnly) {
      return const AuthActionResult.success('Akun berhasil dihapus.');
    }

    final currentUser = ref.read(userProvider);

    try {
      final response = await ApiClient.deleteWithBody('/profile/account', {
        'password': password,
      });

      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      final message = _messageFromResponse(
        response.body,
        isSuccess ? 'Akun berhasil dihapus.' : 'Akun gagal dihapus.',
      );

      if (!isSuccess) {
        return AuthActionResult.failure(message);
      }

      await _clearLocalSession(currentUser, discardChanges: true);

      return AuthActionResult.success(message);
    } on StateError catch (e) {
      return AuthActionResult.failure(e.message);
    } catch (_) {
      return const AuthActionResult.failure('Network error occurred');
    }
  }

  Future<void> logout() async {
    if (AppMode.uiOnly) {
      ref.read(userProvider.notifier).state = _mockUser;
      state = true;
      return;
    }

    _isLoggingOut = true;
    try {
      final currentUser =
          ref.read(userProvider) ?? await LocalStorage.getCachedUser();
      if (currentUser != null) {
        try {
          await _syncService.syncNow(currentUser.id);
        } catch (_) {
          // Logout still removes the session. Unsent changes stay with the owner.
        }
      }

      try {
        await _apiClient.post('/auth/logout', {});
      } catch (_) {
        // Keep logout local even if server request fails.
      }
      await _clearLocalSession(currentUser);
    } finally {
      _isLoggingOut = false;
    }
  }

  Future<void> _handleAuthRejection({
    required int statusCode,
    required String message,
    required User? currentUser,
  }) async {
    if (_isHandlingAuthRejection || _isLoggingOut) {
      return;
    }
    _isHandlingAuthRejection = true;
    try {
      final preserveOfflineOutbox =
          statusCode == 401 &&
          currentUser != null &&
          await _hasPendingOutbox(currentUser.id);

      if (!preserveOfflineOutbox && currentUser != null) {
        await ReminderNotificationService.instance.cancelAll();
        final clear = statusCode == 401 ? _clearSyncedUserData : _clearUserData;
        await clear(currentUser.id);
      }

      if (currentUser != null) {
        SyncService.clearPullError(currentUser.id);
      }
      await LocalImageCache.clearUserCaches(currentUser?.id);
      await LocalStorage.removeToken();
      await LocalStorage.removeUser();
      ref.read(authNoticeProvider.notifier).state = message;
      ref.read(userProvider.notifier).state = null;
      ref.invalidate(pengumumanProvider);
      state = false;
    } finally {
      _isHandlingAuthRejection = false;
    }
  }

  Future<void> _clearLocalSession(
    User? currentUser, {
    bool discardChanges = false,
  }) async {
    if (currentUser != null) {
      SyncService.clearPullError(currentUser.id);
      await ReminderNotificationService.instance.cancelAll();
      final clear = discardChanges ? _clearUserData : _clearSyncedUserData;
      await clear(currentUser.id);
    }
    await LocalImageCache.clearUserCaches(currentUser?.id);
    await LocalStorage.removeToken();
    await LocalStorage.removeUser();
    ref.read(userProvider.notifier).state = null;
    ref.invalidate(pengumumanProvider);
    state = false;
  }

  String _messageFromResponse(String responseBody, String fallback) {
    try {
      final body = jsonDecode(responseBody) as Map<String, dynamic>;
      final errors = body['errors'];

      if (errors is Map<String, dynamic> && errors.isNotEmpty) {
        final firstError = errors.values.first;
        if (firstError is List && firstError.isNotEmpty) {
          return firstError.first.toString();
        }
        return firstError.toString();
      }

      return body['message']?.toString() ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  Future<AuthActionResult> _persistUserActionResponse(
    String responseBody,
    int statusCode, {
    required String successFallback,
    required String failureFallback,
  }) async {
    final isSuccess = statusCode >= 200 && statusCode < 300;
    final message = _messageFromResponse(
      responseBody,
      isSuccess ? successFallback : failureFallback,
    );

    if (!isSuccess) {
      return AuthActionResult.failure(message);
    }

    try {
      final body = jsonDecode(responseBody) as Map<String, dynamic>;
      final data = body['data'];
      final userData = data is Map ? data['user'] : null;

      if (userData is Map) {
        final user = User.fromJson(Map<String, dynamic>.from(userData));
        await LocalStorage.saveUser(user);
        ref.read(userProvider.notifier).state = user;
        state = true;
      }
    } catch (_) {
      // Keep the successful action result even if response parsing fails.
    }

    return AuthActionResult.success(message);
  }

  String? _nullableString(String value) {
    final trimmed = value.trim();

    return trimmed.isEmpty ? null : trimmed;
  }

  String _avatarUploadFilename(String filePath, String? mimeTypeHint) {
    final extension = _avatarUploadExtension(filePath, mimeTypeHint);
    return 'avatar$extension';
  }

  MediaType _avatarUploadMediaType(String filePath, String? mimeTypeHint) {
    final extension = _avatarUploadExtension(filePath, mimeTypeHint);
    switch (extension) {
      case '.png':
        return MediaType('image', 'png');
      case '.webp':
        return MediaType('image', 'webp');
      case '.jpg':
      case '.jpeg':
      default:
        return MediaType('image', 'jpeg');
    }
  }

  String _avatarUploadExtension(String filePath, String? mimeTypeHint) {
    final normalizedMime = (mimeTypeHint ?? '').toLowerCase().trim();
    if (normalizedMime == 'image/png') {
      return '.png';
    }
    if (normalizedMime == 'image/webp') {
      return '.webp';
    }
    if (normalizedMime == 'image/jpeg' || normalizedMime == 'image/jpg') {
      return '.jpg';
    }

    final normalized = filePath.toLowerCase();
    if (normalized.endsWith('.png')) {
      return '.png';
    }
    if (normalized.endsWith('.webp')) {
      return '.webp';
    }
    if (normalized.endsWith('.jpeg')) {
      return '.jpeg';
    }
    return '.jpg';
  }
}

final authProvider = StateNotifierProvider<AuthController, bool>((ref) {
  return AuthController(ref);
});
