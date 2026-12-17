import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../support/fake_http_api_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final secureStore = <String, String>{};
  final testUser = User(
    id: 77,
    name: 'Offline User',
    email: 'offline@polylife.test',
    role: 'user',
    roleLabel: 'Pengguna',
    accountStatus: 'active',
  );

  setUp(() {
    LocalStorage.resetMemoryCacheForTest();
    SharedPreferences.setMockInitialValues({});
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
          final args = (call.arguments as Map?)?.cast<Object?, Object?>() ?? {};
          final key = args['key']?.toString();
          switch (call.method) {
            case 'read':
              return key == null ? null : secureStore[key];
            case 'write':
              if (key != null) {
                secureStore[key] = args['value']?.toString() ?? '';
              }
              return null;
            case 'delete':
              if (key != null) {
                secureStore.remove(key);
              }
              return null;
            case 'deleteAll':
              secureStore.clear();
              return null;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  test(
    'V-LAT-11 cold start /auth/me 500/503/429 retains session and never wipes local DB',
    () async {
      for (final status in [500, 503, 429]) {
        await LocalStorage.saveToken('token-$status');
        await LocalStorage.saveUser(testUser);
        var clearedUserId = 0;

        final container = ProviderContainer();
        final controller = AuthController(
          container.read(Provider<Ref>((ref) => ref)),
          apiClient: _MockAuthApiClient(getStatusCode: status),
          syncService: const SyncService(),
          autoCheckAuth: false,
          hasPendingOutboxOverride: (_) async => false,
          clearUserDataOverride: (uid) async {
            clearedUserId = uid;
          },
          clearOtherUsersDataOverride: (_) async {},
        );
        addTearDown(() {
          controller.dispose();
          container.dispose();
        });

        await controller.checkAuthStatusForTest();

        expect(controller.state, isTrue);
        expect(container.read(userProvider)?.id, testUser.id);
        expect(await LocalStorage.getToken(), 'token-$status');
        expect(clearedUserId, 0);
      }
    },
  );

  test(
    'login reports a local database failure after a valid API response',
    () async {
      final container = ProviderContainer();
      final controller = AuthController(
        container.read(Provider<Ref>((ref) => ref)),
        apiClient: _MockAuthApiClient(getStatusCode: 200, loginUser: testUser),
        autoCheckAuth: false,
        clearOtherUsersDataOverride: (_) async {
          throw _LoginDatabaseException();
        },
      );
      addTearDown(() {
        controller.dispose();
        container.dispose();
      });

      final error = await controller.login(testUser.email, 'test-password');

      expect(
        error,
        'Data lokal aplikasi gagal diakses. Login belum dapat diselesaikan.',
      );
      expect(controller.state, isFalse);
      expect(await LocalStorage.getToken(), isNull);
    },
  );

  test(
    'V-LAT-11 cold start /auth/me 401 preserves local DB when pending outbox exists and clears when empty',
    () async {
      await LocalStorage.saveToken('expired-token');
      await LocalStorage.saveUser(testUser);
      var clearedWithPending = 0;

      final container1 = ProviderContainer();
      final controller1 = AuthController(
        container1.read(Provider<Ref>((ref) => ref)),
        apiClient: _MockAuthApiClient(getStatusCode: 401),
        syncService: const SyncService(),
        autoCheckAuth: false,
        hasPendingOutboxOverride: (_) async => true,
        clearUserDataOverride: (uid) async {
          clearedWithPending = uid;
        },
        clearOtherUsersDataOverride: (_) async {},
      );
      addTearDown(() {
        controller1.dispose();
        container1.dispose();
      });

      await controller1.checkAuthStatusForTest();
      expect(controller1.state, isFalse);
      expect(await LocalStorage.getToken(), isNull);
      expect(clearedWithPending, 0);
      expect(container1.read(authNoticeProvider), isNotNull);

      // Without pending outbox, 401 wipes local data
      await LocalStorage.saveToken('expired-token-2');
      await LocalStorage.saveUser(testUser);
      var clearedWithoutPending = 0;
      final container2 = ProviderContainer();
      final controller2 = AuthController(
        container2.read(Provider<Ref>((ref) => ref)),
        apiClient: _MockAuthApiClient(getStatusCode: 401),
        syncService: const SyncService(),
        autoCheckAuth: false,
        hasPendingOutboxOverride: (_) async => false,
        clearUserDataOverride: (uid) async {
          clearedWithoutPending = uid;
        },
        clearOtherUsersDataOverride: (_) async {},
      );
      addTearDown(() {
        controller2.dispose();
        container2.dispose();
      });

      await controller2.checkAuthStatusForTest();
      expect(controller2.state, isFalse);
      expect(clearedWithoutPending, testUser.id);
    },
  );

  test(
    'V-LAT-11 cold start /auth/me 403 wipes local data even with pending outbox and login clears other users data',
    () async {
      await LocalStorage.saveToken('banned-token');
      await LocalStorage.saveUser(testUser);
      var clearedOn403 = 0;
      var clearedOtherForUser = 0;

      final container = ProviderContainer();
      final controller = AuthController(
        container.read(Provider<Ref>((ref) => ref)),
        apiClient: _MockAuthApiClient(
          getStatusCode: 403,
          loginUser: User(
            id: 88,
            name: 'New User',
            email: 'new@polylife.test',
            role: 'user',
            roleLabel: 'Pengguna',
            accountStatus: 'active',
          ),
        ),
        syncService: SyncService(
          client: _NoopSyncClient(),
          database: _NoopDatabase(),
        ),
        autoCheckAuth: false,
        hasPendingOutboxOverride: (_) async => true,
        clearUserDataOverride: (uid) async {
          clearedOn403 = uid;
        },
        clearOtherUsersDataOverride: (uid) async {
          clearedOtherForUser = uid;
        },
      );
      addTearDown(() {
        controller.dispose();
        container.dispose();
      });

      await controller.checkAuthStatusForTest();
      expect(controller.state, isFalse);
      expect(clearedOn403, testUser.id);

      final loginError = await controller.login('new@polylife.test', 'secret123');
      expect(loginError, isNull);
      expect(controller.state, isTrue);
      expect(clearedOtherForUser, 88);
      expect(container.read(authNoticeProvider), isNull);
    },
  );
}

class _LoginDatabaseException extends DatabaseException {
  _LoginDatabaseException() : super('Synthetic database open failure');

  @override
  int? getResultCode() => 0;

  @override
  Object? get result => null;
}

class _MockAuthApiClient extends FakeHttpApiClient {
  _MockAuthApiClient({required this.getStatusCode, this.loginUser});

  final int getStatusCode;
  final User? loginUser;

  @override
  Future<http.Response> get(String endpoint) async {
    return http.Response(
      jsonEncode({'message': 'Status $getStatusCode'}),
      getStatusCode,
    );
  }

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    if (endpoint == '/auth/login' && loginUser != null) {
      return http.Response(
        jsonEncode({
          'data': {
            'access_token': 'fresh-token',
            'user': loginUser!.toJson(),
          },
        }),
        200,
      );
    }
    return http.Response(jsonEncode({'message': 'ok'}), 200);
  }
}

class _NoopSyncClient extends FakeHttpApiClient {
  @override
  Future<http.Response> get(String endpoint) async =>
      http.Response(jsonEncode({'data': {'cursor': '', 'entities': {}}}), 200);

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async =>
      http.Response(jsonEncode({'data': {'operations': []}}), 200);
}

class _NoopDatabase implements Database, Transaction {
  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async =>
      const <Map<String, Object?>>[];

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async =>
      1;

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async =>
      0;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) =>
      action(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
