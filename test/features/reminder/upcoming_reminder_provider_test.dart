import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/reminder/providers/upcoming_reminder_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const secureStorage = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const sqlite = MethodChannel('com.tekartik.sqflite');
  var databaseOpened = false;
  late List<int> cacheReads;
  late Future<List<Map<String, Object?>>> Function() readCache;

  setUpAll(() => databaseFactory = databaseFactorySqflitePlugin);

  setUp(() {
    LocalStorage.resetMemoryCacheForTest();
    SharedPreferences.setMockInitialValues({});
    cacheReads = [];
    readCache = () async => [];
    messenger.setMockMethodCallHandler(secureStorage, (_) async => null);
    messenger.setMockMethodCallHandler(sqlite, (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'getDatabasesPath':
          return '/test/databases';
        case 'openDatabase':
          databaseOpened = true;
          return {'id': 1};
        case 'execute':
        case 'closeDatabase':
          return null;
        case 'query':
          final sql = args!['sql'] as String;
          if (sql == 'PRAGMA journal_mode=WAL') {
            return [
              {'journal_mode': 'wal'},
            ];
          }
          if (sql == 'PRAGMA user_version') {
            return [
              {'user_version': 7},
            ];
          }
          expect(sql, contains('FROM reminder_local WHERE user_id = ?'));
          cacheReads.add((args['arguments'] as List).single as int);
          return readCache();
        default:
          throw StateError('Unexpected SQLite method: ${call.method}');
      }
    });
  });

  tearDownAll(() async {
    if (databaseOpened) await (await AppDatabase.instance.database).close();
    messenger.setMockMethodCallHandler(secureStorage, null);
    messenger.setMockMethodCallHandler(sqlite, null);
  });

  test('refreshing the same account shares its pending request', () async {
    await _scenario((scope, api, uncaught) async {
      scope.read(userProvider.notifier).state = _user(1);
      scope.listen(upcomingReminderProvider, (_, _) {});
      final original = scope.read(upcomingReminderProvider.notifier);
      await api.request(0);
      final originalError = _requestError(original.fetchReminder());

      scope.read(userProvider.notifier).state = _user(
        1,
        name: 'Updated profile',
      );
      final current = scope.read(upcomingReminderProvider.notifier);
      final refresh = current.fetchReminder(force: true);
      if (!identical(original, current)) await api.request(1);
      api.completePending(_response('Current reminder'));
      await refresh;
      final error = await originalError;

      expect(api.count, 1);
      expect(current, same(original));
      expect(error, isNull);
      expect(uncaught, isEmpty);
      expect(
        scope.read(upcomingReminderProvider).requireValue?.title,
        'Current reminder',
      );

      await current.fetchReminder();
      expect(api.count, 1);
      final forced = current.fetchReminder(force: true, showLoader: false);
      (await api.request(1)).complete(_response('Changed reminder'));
      await forced;
      expect(
        scope.read(upcomingReminderProvider).requireValue?.title,
        'Changed reminder',
      );
    });
  });

  test('switching accounts discards the old network response', () async {
    await _scenario((scope, api, uncaught) async {
      scope.read(userProvider.notifier).state = _user(1);
      scope.listen(upcomingReminderProvider, (_, _) {});
      final old = scope.read(upcomingReminderProvider.notifier);
      final oldResponse = await api.request(0);
      final oldError = _requestError(old.fetchReminder());

      scope.read(userProvider.notifier).state = _user(2);
      final current = scope.read(upcomingReminderProvider.notifier);
      final ready = current.fetchReminder();
      (await api.request(1)).complete(_response('New account reminder'));
      await ready;

      oldResponse.complete(_response('Previous account reminder'));
      expect(await oldError, isNull);
      expect(uncaught, isEmpty);
      expect(cacheReads, isEmpty);
      expect(current.userId, 2);
      expect(
        scope.read(upcomingReminderProvider).requireValue?.title,
        'New account reminder',
      );
    });
  });

  test(
    'logout skips a late failure and leaves no signed-out request',
    () async {
      await _scenario((scope, api, uncaught) async {
        scope.read(userProvider.notifier).state = _user(1);
        scope.listen(upcomingReminderProvider, (_, _) {});
        final old = scope.read(upcomingReminderProvider.notifier);
        final oldResponse = await api.request(0);
        final oldError = _requestError(old.fetchReminder());

        api.autoResponse = _response(null);
        scope.read(userProvider.notifier).state = null;
        final refresh = scope
            .read(upcomingReminderProvider.notifier)
            .fetchReminder(force: true);
        oldResponse.completeError(http.ClientException('Offline fixture'));
        final error = await oldError;
        await refresh;

        expect(error, isNull);
        expect(uncaught, isEmpty);
        expect(cacheReads, isEmpty);
        expect(api.count, 1);
        expect(scope.read(upcomingReminderProvider).requireValue, isNull);
      });
    },
  );

  test(
    'switching accounts discards a fallback already reading SQLite',
    () async {
      final lookupStarted = Completer<void>();
      final oldRows = Completer<List<Map<String, Object?>>>();
      readCache = () {
        lookupStarted.complete();
        return oldRows.future;
      };
      await _scenario((scope, api, uncaught) async {
        scope.read(userProvider.notifier).state = _user(1);
        scope.listen(upcomingReminderProvider, (_, _) {});
        final old = scope.read(upcomingReminderProvider.notifier);
        final oldResponse = await api.request(0);
        final oldError = _requestError(old.fetchReminder());
        oldResponse.completeError(http.ClientException('Offline fixture'));
        await lookupStarted.future.timeout(const Duration(seconds: 3));

        scope.read(userProvider.notifier).state = _user(2);
        final ready = scope
            .read(upcomingReminderProvider.notifier)
            .fetchReminder();
        (await api.request(1)).complete(_response('New account reminder'));
        await ready;

        oldRows.complete([_cachedReminder()]);
        expect(await oldError, isNull);
        expect(uncaught, isEmpty);
        expect(cacheReads, [1]);
        expect(
          scope.read(upcomingReminderProvider).requireValue?.title,
          'New account reminder',
        );
      });
    },
  );

  test('an active account keeps its SQLite fallback when offline', () async {
    readCache = () async => [_cachedReminder()];
    await _scenario((scope, api, uncaught) async {
      scope.read(userProvider.notifier).state = _user(1);
      final ready = scope
          .read(upcomingReminderProvider.notifier)
          .fetchReminder();
      (await api.request(
        0,
      )).completeError(http.ClientException('Offline fixture'));
      await ready;

      expect(cacheReads, [1]);
      expect(uncaught, isEmpty);
      expect(
        scope.read(upcomingReminderProvider).requireValue?.title,
        'Cached reminder',
      );
    });
  });

  test('an active account falls back to SQLite on HTTP 503 error', () async {
    readCache = () async => [_cachedReminder()];
    await _scenario((scope, api, uncaught) async {
      scope.read(userProvider.notifier).state = _user(1);
      final ready = scope
          .read(upcomingReminderProvider.notifier)
          .fetchReminder();
      (await api.request(0)).complete(http.Response('unavailable', 503));
      await ready;

      expect(cacheReads, [1]);
      expect(uncaught, isEmpty);
      expect(
        scope.read(upcomingReminderProvider).requireValue?.title,
        'Cached reminder',
      );
    });
  });
}

User _user(int id, {String name = 'User'}) => User(
  id: id,
  name: name,
  email: 'fixture@example.test',
  role: 'user',
  roleLabel: 'Pengguna',
);

http.Response _response(String? title) => http.Response(
  jsonEncode({
    'data': title == null ? null : {'id': 1, 'title': title},
  }),
  200,
);

Map<String, Object?> _cachedReminder() => {
  'server_id': 1,
  'title': 'Cached reminder',
  'scheduled_at': DateTime.now()
      .add(const Duration(hours: 2))
      .toIso8601String(),
};

Future<Object?> _requestError(Future<void> request) =>
    request.then<Object?>((_) => null, onError: (Object error) => error);

Future<void> _scenario(
  Future<void> Function(ProviderContainer, _ReminderApi, List<Object>) run,
) {
  final done = Completer<void>();
  final uncaught = <Object>[];
  final api = _ReminderApi();
  // Capture failures from the request started by the notifier's constructor.
  runZonedGuarded(() async {
    try {
      await http.runWithClient(() async {
        final scope = ProviderContainer();
        try {
          await run(scope, api, uncaught);
        } finally {
          api.completePending(_response(null));
          scope.dispose();
        }
      }, () => MockClient(api.send));
      done.complete();
    } catch (error, stack) {
      done.completeError(error, stack);
    }
  }, (error, _) => uncaught.add(error));
  return done.future;
}

class _ReminderApi {
  final _requests = <Completer<http.Response>>[];
  final _arrivals = <int, Completer<Completer<http.Response>>>{};
  http.Response? autoResponse;

  int get count => _requests.length;

  Future<http.Response> send(http.Request request) {
    expect(request.method, 'GET');
    expect(request.url.path, endsWith('/reminder/next'));
    final pending = Completer<http.Response>();
    _arrivals.remove(count)?.complete(pending);
    _requests.add(pending);
    if (autoResponse case final response?) pending.complete(response);
    return pending.future;
  }

  Future<Completer<http.Response>> request(int index) => index < count
      ? Future.value(_requests[index])
      : _arrivals
            .putIfAbsent(index, Completer<Completer<http.Response>>.new)
            .future
            .timeout(const Duration(seconds: 3));

  void completePending(http.Response response) {
    for (final pending in _requests.where((pending) => !pending.isCompleted)) {
      pending.complete(response);
    }
  }
}
