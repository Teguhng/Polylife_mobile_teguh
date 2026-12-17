import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalStorage {
  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'auth_user';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static String? _cachedToken;
  static bool _tokenLoaded = false;
  static User? _cachedUser;
  static bool _userLoaded = false;

  @visibleForTesting
  static void resetMemoryCacheForTest() {
    _cachedToken = null;
    _tokenLoaded = false;
    _cachedUser = null;
    _userLoaded = false;
  }

  static Future<void> saveToken(String token) async {
    final normalizedToken = token.trim();
    if (normalizedToken.isEmpty) {
      await removeToken();
      return;
    }

    _cachedToken = normalizedToken;
    _tokenLoaded = true;
    await _secureStorage.write(key: _tokenKey, value: normalizedToken);

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }

  static Future<String?> getToken() async {
    if (_tokenLoaded) {
      return _cachedToken;
    }

    final secureToken = (await _secureStorage.read(key: _tokenKey))?.trim();
    if (secureToken != null && secureToken.isNotEmpty) {
      _cachedToken = secureToken;
      _tokenLoaded = true;
      return secureToken;
    }

    final prefs = await SharedPreferences.getInstance();
    final legacyToken = prefs.getString(_tokenKey)?.trim();
    if (legacyToken == null || legacyToken.isEmpty) {
      if (legacyToken != null) {
        await prefs.remove(_tokenKey);
      }

      _cachedToken = null;
      _tokenLoaded = true;
      return null;
    }

    await _secureStorage.write(key: _tokenKey, value: legacyToken);
    await prefs.remove(_tokenKey);

    _cachedToken = legacyToken;
    _tokenLoaded = true;
    return legacyToken;
  }

  static Future<void> removeToken() async {
    _cachedToken = null;
    _tokenLoaded = true;
    await _secureStorage.delete(key: _tokenKey);

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }

  static Future<void> saveUser(User user) async {
    _cachedUser = user;
    _userLoaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, jsonEncode(user.toJson()));
  }

  static Future<User?> getCachedUser() async {
    if (_userLoaded) {
      return _cachedUser;
    }

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_userKey);
    if (raw == null || raw.trim().isEmpty) {
      _cachedUser = null;
      _userLoaded = true;
      return null;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final user = User.fromJson(decoded);
        _cachedUser = user;
        _userLoaded = true;
        return user;
      }
      if (decoded is Map) {
        final user = User.fromJson(Map<String, dynamic>.from(decoded));
        _cachedUser = user;
        _userLoaded = true;
        return user;
      }
    } catch (_) {
      await prefs.remove(_userKey);
    }

    _cachedUser = null;
    _userLoaded = true;
    return null;
  }

  static Future<void> removeUser() async {
    _cachedUser = null;
    _userLoaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
  }
}
