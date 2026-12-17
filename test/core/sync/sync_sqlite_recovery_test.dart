@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_outbox_manager.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/sync/sync_uuid.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/catatan/providers/catatan_provider.dart';
import 'package:mobile_ver/features/keuangan/providers/keuangan_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fake_http_api_client.dart';

const _time = '2026-12-12T00:00:00Z';
const _user = 15;
typedef _Map = Map<String, dynamic>;

http.Response _reply(_Map data) =>
    http.Response(jsonEncode({'data': data}), 200);

class _Server extends FakeHttpApiClient {
  final batches = <List<_Map>>[];
  late FutureOr<http.Response> Function(List<_Map>) push;
  FutureOr<http.Response> Function(Uri)? read;

  @override
  Future<http.Response> post(String endpoint, _Map body) async {
    if (endpoint.endsWith('logout')) return _reply({});
    final ops = (body['operations'] as List).cast<_Map>();
    batches.add(ops);
    return push(ops);
  }

  @override
  Future<http.Response> get(String endpoint) async => read == null
      ? _reply({'entities': {}, 'cursor': _time})
      : read!(Uri.parse(endpoint));
}

_Map _task(String uuid, {int version = 2, String title = 'first'}) => {
  'id': 42,
  'sync_uuid': uuid,
  'nama_item': title,
  'server_version': version,
  'status': false,
};

_Map _success(_Map op, _Map record) => {
  'operation_id': op['operation_id'],
  'status': 'synced',
  'entity_type': op['entity_type'],
  'client_uuid': op['client_uuid'],
  'server_id': record['id'],
  'server_version': record['server_version'],
  'record': record,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Database db;
  late _Server server;
  late SyncService sync;
  late String uuid;

  setUpAll(() async {
    final root = await Directory.systemTemp.createTemp('polylife-sync-');
    sqfliteFfiInit();
    sqlite.databaseFactory = databaseFactoryFfiNoIsolate;
    await sqlite.databaseFactory.setDatabasesPath(root.path);
    expect(await sqlite.getDatabasesPath(), root.path);
    db = await AppDatabase.instance.database;
    expect(File(db.path).parent.path, root.path);
    addTearDown(() async {
      final path = db.path;
      await db.close();
      await sqlite.databaseFactory.deleteDatabase(path);
      await root.delete();
    });
  });

  setUp(() async {
    final vault = <String, String>{};
    SharedPreferences.setMockInitialValues({});
    LocalStorage.resetMemoryCacheForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
          final args = call.arguments as Map;
          final key = args['key'];
          if (call.method == 'read') return vault[key];
          if (call.method == 'write') {
            vault[key as String] = args['value'] as String;
          }
          if (call.method == 'delete') vault.remove(key);
          return null;
        });
    await AppDatabase.instance.clearUserData(_user);
    server = _Server();
    sync = SyncService(client: server, database: db);
    uuid = SyncUuid.v4();
  });

  Future<List<Map<String, Object?>>> rows([String table = 'sync_outbox']) =>
      db.query(table, where: 'user_id = ?', whereArgs: [_user]);

  Future<void> edit(String title) async {
    await db.transaction((txn) async {
      await txn.insert('todo_local', {
        'local_uuid': uuid,
        'user_id': _user,
        'server_id': 42,
        'local_int_id': 42,
        'title': title,
        'server_version': 1,
        'sync_status': 'pending_update',
        'dirty_at': _time,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await SyncOutboxManager.enqueueUpsert(
        txn,
        userId: _user,
        entityType: 'todolist',
        entityLocalUuid: uuid,
        entityServerId: 42,
        currentSyncStatus: 'pending_update',
        requestedAction: 'update',
        payload: {'nama_item': title},
        baseServerVersion: 1,
        now: _time,
      );
    });
  }

  Future<void> conflict() async {
    await edit('mine');
    server.push = (ops) => _reply({
      'operations': [
        {
          'operation_id': ops.single['operation_id'],
          'status': 'conflict',
          'client_uuid': uuid,
          'entity_type': 'todolist',
          'server_version': 2,
          'server_record': _task(uuid),
        },
      ],
    });
    await sync.pushPending(_user);
    expect((await rows()).single['status'], 'conflict');
    await db.insert('sync_metadata', {
      'key': syncCursorKey(_user),
      'value': _time,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  AuthController session() {
    final container = ProviderContainer();
    final ctrl = AuthController(
      container.read(Provider<Ref>((r) => r)),
      syncService: sync,
      apiClient: server,
      autoCheckAuth: false,
    );
    container.read(userProvider.notifier).state = User(
      id: _user,
      name: 'Test',
      email: 'test@example.invalid',
      role: 'user',
      roleLabel: 'Test',
      accountStatus: 'active',
    );
    addTearDown(() {
      ctrl.dispose();
      container.dispose();
    });
    return ctrl;
  }

  for (final status in [
    'pending',
    'failed',
    'rejected',
    'conflict',
    'auth_required',
  ]) {
    test('401 preserves a lone $status edit', () async {
      await edit('mine');
      await db.update('sync_outbox', {'status': status});
      final ctrl = session();
      server.read = (_) => http.Response('', 401);
      await sync.pullChanges(_user);
      expect(ctrl.state, isFalse);
      expect((await rows()).single['status'], status);
      expect((await rows('todo_local')).single['title'], 'mine');
    });
  }

  test(
    'logout and account switch keep only outstanding local changes for their owner',
    () async {
      await edit('mine');
      await db.insert('todo_local', {
        'local_uuid': SyncUuid.v4(),
        'local_int_id': 3,
        'server_id': 3,
        'user_id': _user,
        'title': 'cached',
        'sync_status': 'synced',
      });
      server.push = (_) => throw const SocketException('offline');
      await sync.pushPending(_user);
      final ctrl = session();
      await ctrl.logout();
      expect(ctrl.state, isFalse);
      expect((await rows()).single['status'], 'failed');
      await AppDatabase.instance.clearOtherUsersData(99);
      expect((await rows('todo_local')).single['title'], 'mine');
      expect((await rows()).single['entity_local_uuid'], uuid);
      await sync.pushPending(99);
      expect(server.batches, hasLength(1));
    },
  );

  test(
    'replay the same update before sending a newer edit based on its receipt',
    () async {
      await edit('first');
      server.push = (_) => throw const SocketException('lost reply');
      await sync.pushPending(_user);
      final sent = server.batches.single.single;
      await edit('second');
      await edit('last');
      expect(await rows(), hasLength(2));
      await db.update('sync_outbox', {'locked_until': null});
      server.push = (ops) {
        final op = ops.single;
        final replay = op['operation_id'] == sent['operation_id'];
        final record = _task(
          uuid,
          title: op['payload']['nama_item'],
          version: replay ? 2 : 3,
        );
        return _reply({
          'operations': [_success(op, record)],
        });
      };
      await sync.pushPending(_user);
      expect(server.batches[1].single, sent);
      expect(server.batches.last.single['base_server_version'], 2);
      expect((await rows('todo_local')).single['title'], 'last');
      expect(await rows(), isEmpty);
    },
  );

  test(
    'accepting the server uses a scoped lookup even after the cursor advanced',
    () async {
      await conflict();
      Uri? requested;
      server.read = (uri) {
        requested = uri;
        return _reply({'record': _task(uuid, version: 3, title: 'latest')});
      };
      await sync.resolveConflictAcceptServer(_user, 'todolist', uuid);
      expect(requested!.queryParameters, {
        'lookup_type': 'todolist',
        'lookup_uuid': uuid,
      });
      final item = (await rows('todo_local')).single;
      expect(item['title'], 'latest');
      expect(item['server_version'], 3);
      expect(item['sync_status'], 'synced');
      expect(await rows(), isEmpty);
      expect(
        (await db.query(
          'sync_metadata',
          where: 'key = ?',
          whereArgs: [syncCursorKey(_user)],
        )).single['value'],
        _time,
      );
    },
  );

  for (final mode in ['offline', 'older', 'wrong uuid', 'missing']) {
    test(
      'server resolution retains the conflict when lookup is $mode',
      () async {
        await conflict();
        server.read = (_) => switch (mode) {
          'offline' => throw const SocketException('offline'),
          'older' => _reply({'record': _task(uuid, version: 1)}),
          'wrong uuid' => _reply({'record': _task(SyncUuid.v4())}),
          _ => _reply({'entities': {}, 'cursor': _time}),
        };
        await expectLater(
          sync.resolveConflictAcceptServer(_user, 'todolist', uuid),
          throwsA(isA<Exception>()),
        );
        expect((await rows()).single['status'], 'conflict');
        expect((await rows('todo_local')).single['title'], 'mine');
      },
    );
  }

  test(
    'a new local edit during conflict lookup wins over the old decision',
    () async {
      await conflict();
      server.read = (_) async {
        await edit('newer local');
        return _reply({'record': _task(uuid)});
      };
      await sync.resolveConflictAcceptServer(_user, 'todolist', uuid);
      expect((await rows()).single['status'], 'pending');
      expect((await rows('todo_local')).single['title'], 'newer local');
    },
  );

  for (final http422 in [true, false]) {
    test(
      'a rejected predecessor does not strand a corrected edit (422: $http422)',
      () async {
        await edit('invalid');
        server.push = (_) => throw const SocketException('offline');
        await sync.pushPending(_user);
        await edit('corrected');
        await db.update('sync_outbox', {'locked_until': null});
        server.push = (ops) {
          final op = ops.single;
          if (op['payload']['nama_item'] == 'invalid') {
            if (http422) return http.Response('{}', 422);
            return _reply({
              'operations': [
                {
                  'operation_id': op['operation_id'],
                  'status': 'failed',
                  'retryable': false,
                },
              ],
            });
          }
          return _reply({
            'operations': [_success(op, _task(uuid, title: 'corrected'))],
          });
        };
        await sync.pushPending(_user);
        expect(server.batches, hasLength(3));
        expect(server.batches.last.single['action'], 'update');
        expect(server.batches.last.single['base_server_version'], 1);
        expect(await rows(), isEmpty);
        expect((await rows('todo_local')).single['title'], 'corrected');
      },
    );
  }

  for (final mode in [
    'missing',
    'duplicate',
    'foreign',
    'no record',
    'truncated',
    'wrong record',
  ]) {
    test(
      'an invalid $mode receipt backs off without losing valid siblings',
      () async {
        await edit('first');
        final second = SyncUuid.v4();
        await db.transaction(
          (txn) => SyncOutboxManager.enqueueUpsert(
            txn,
            userId: _user,
            entityType: 'todolist',
            entityLocalUuid: second,
            entityServerId: 43,
            currentSyncStatus: 'synced',
            requestedAction: 'update',
            payload: {'nama_item': 'sibling'},
            baseServerVersion: 1,
            now: _time,
          ),
        );
        server.push = (ops) {
          final replies = <_Map>[];
          for (final op in ops) {
            if (op['client_uuid'] == second) {
              replies.add(_success(op, {..._task(second), 'id': 43}));
              continue;
            }
            final ack = _success(op, _task(uuid));
            if (mode == 'duplicate') replies.addAll([ack, ack]);
            if (mode == 'foreign') {
              replies.add({...ack, 'operation_id': SyncUuid.v4()});
            }
            if (mode == 'no record') replies.add({...ack, 'record': null});
            if (mode == 'truncated') {
              replies.add(_success(op, _task(uuid)..remove('nama_item')));
            }
            if (mode == 'wrong record') {
              replies.add({...ack, 'record': _task(second)});
            }
          }
          return _reply({'operations': replies});
        };
        await sync.pushPending(_user);
        expect(server.batches, hasLength(1));
        final failed = (await rows()).single;
        expect(failed['entity_local_uuid'], uuid);
        expect(failed['status'], 'failed');
        expect(failed['attempt_count'], 1);
        expect(failed['locked_until'], isNotNull);
        expect(
          (await rows(
            'todo_local',
          )).singleWhere((row) => row['local_uuid'] == uuid)['sync_status'],
          'pending_update',
        );
      },
    );
  }

  test(
    'not_found completes a pending delete without leaving hidden data',
    () async {
      await edit('discard');
      await db.transaction((txn) async {
        await txn.update('todo_local', {
          'sync_status': 'pending_delete',
          'deleted_locally': 1,
        });
        await SyncOutboxManager.enqueueDelete(
          txn,
          userId: _user,
          entityType: 'todolist',
          entityLocalUuid: uuid,
          entityServerId: 42,
          currentSyncStatus: 'pending_update',
          baseServerVersion: 1,
          now: _time,
        );
      });
      server.push = (ops) => _reply({
        'operations': [
          {'operation_id': ops.single['operation_id'], 'status': 'not_found'},
        ],
      });
      await sync.pushPending(_user);
      expect(await rows(), isEmpty);
      expect(await rows('todo_local'), isEmpty);
    },
  );

  for (final outcome in ['offline', 'conflict', 'rejected']) {
    test(
      'permanent deletion reports $outcome without losing the note',
      () async {
        final body = await LocalDataCrypto.encryptString(_user, 'recoverable');
        await db.insert('catatan_local', {
          'local_uuid': uuid,
          'user_id': _user,
          'local_int_id': 42,
          'server_id': 42,
          'sync_status': 'synced',
          'server_version': 1,
          'status_sampah': 1,
          'judul': 'Trash',
          'isi': body,
          'preview_isi': '',
          'tanggal': '2026-12-12',
        });
        final client = MockClient((req) async {
          if (req.method == 'GET') {
            return _reply({'cursor': _time, 'entities': {}});
          }
          if (outcome == 'offline') throw const SocketException('offline');
          if (outcome == 'rejected') return http.Response('{}', 422);
          final op = (jsonDecode(req.body)['operations'] as List).single;
          return _reply({
            'operations': [
              {
                'operation_id': op['operation_id'],
                'status': 'conflict',
                'server_version': 2,
                'server_record': {
                  'sync_uuid': uuid,
                  'id': 42,
                  'server_version': 2,
                  'judul': 'Edited',
                  'isi': 'remote',
                  'tanggal': '2026-12-12',
                },
              },
            ],
          });
        });
        await http.runWithClient(() async {
          final notes = CatatanNotifier(userId: _user);
          addTearDown(notes.dispose);
          await notes.fetchCatatan(showLoader: false);
          final result = await notes.purgeCatatan(42);
          expect(
            result,
            outcome == 'offline'
                ? CatatanPurgeResult.queued
                : CatatanPurgeResult.failed,
          );
          final stored = (await rows('catatan_local')).single;
          expect(stored['deleted_locally'], outcome == 'offline' ? 1 : 0);
          expect(
            (await rows()).single['status'],
            outcome == 'offline' ? 'failed' : outcome,
          );
          if (outcome == 'offline') {
            await session().logout();
            await AppDatabase.instance.clearOtherUsersData(99);
            LocalDataCrypto.clearMemoryCacheForTest();
            final retained = (await rows('catatan_local')).single;
            expect(
              await LocalDataCrypto.decryptString(
                _user,
                retained['isi'] as String,
              ),
              'recoverable',
            );
          } else {
            expect(notes.state.valueOrNull!.single.statusSampah, isTrue);
          }
        }, () => client);
      },
    );
  }

  for (final legacy in [false, true]) {
    test(
      'permanent note deletion completes through a tombstone (legacy: $legacy)',
      () async {
        await db.transaction((txn) async {
          await txn.insert('catatan_local', {
            'local_uuid': uuid,
            'user_id': _user,
            'server_id': 42,
            'local_int_id': 42,
            'sync_status': 'pending_delete',
            'deleted_locally': 1,
            'server_version': 1,
            'judul': 'Trash',
            'isi': '',
            'preview_isi': '',
            'tanggal': '2026-12-12',
          });
          await SyncOutboxManager.enqueueDelete(
            txn,
            userId: _user,
            entityType: 'catatan',
            entityLocalUuid: uuid,
            entityServerId: 42,
            currentSyncStatus: 'synced',
            baseServerVersion: 1,
            now: _time,
          );
        });
        if (legacy) {
          await db.update('sync_outbox', {
            'action': 'delete',
            'attempt_count': 1,
          });
        }
        server.push = (ops) => _reply({
          'operations': [
            _success(ops.single, {
              'id': 42,
              'sync_uuid': uuid,
              'server_version': server.batches.length + 1,
              'deleted_at': _time,
              if (ops.single['action'] == 'purge')
                'purged': true
              else ...{
                'judul': 'Trash',
                'isi': 'body',
                'tanggal': '2026-12-12',
              },
            }),
          ],
        });
        await sync.pushPending(_user);
        expect(server.batches.last.single['action'], 'purge');
        if (legacy) {
          expect(server.batches.first.single['action'], 'delete');
          expect(server.batches.last.single['base_server_version'], 2);
          expect(
            server.batches.last.single['operation_id'],
            isNot(server.batches.first.single['operation_id']),
          );
        }
        expect(await rows(), isEmpty);
        expect(await rows('catatan_local'), isEmpty);
      },
    );
  }

  for (final kind in ['catatan', 'keuangan']) {
    test(
      'editing a $kind draft opened before acknowledgement keeps the same UUID',
      () async {
        final finance = kind == 'keuangan';
        final now = DateTime.now();
        final day = now.toIso8601String().substring(0, 10);
        final fields = finance
            ? <String, dynamic>{
                'jenis': 'pengeluaran',
                'kategori': 'Test',
                'nominal': 10000.0,
                'tanggal': day,
              }
            : {
                'judul': 'Sample',
                'isi': 'first',
                'tanggal': day,
                'show_preview': false,
                'status_sampah': false,
              };
        final row = finance
            ? fields
            : {
                ...fields,
                'isi': await LocalDataCrypto.encryptString(_user, 'first'),
                'preview_isi': '',
                'show_preview': 0,
                'has_full_isi': 1,
                'status_sampah': 0,
              };
        const formId = -5;
        await db.transaction((txn) async {
          await txn.insert('${kind}_local', {
            'local_uuid': uuid,
            'user_id': _user,
            'local_int_id': formId,
            'sync_status': 'pending_create',
            'server_version': 0,
            'dirty_at': _time,
            ...row,
          });
          await SyncOutboxManager.enqueueUpsert(
            txn,
            userId: _user,
            entityType: kind,
            entityLocalUuid: uuid,
            entityServerId: null,
            currentSyncStatus: 'pending_create',
            requestedAction: 'create',
            payload: fields,
            baseServerVersion: null,
            now: _time,
          );
        });
        final operations = <_Map>[];
        final client = MockClient((req) async {
          if (req.method == 'GET') {
            return _reply({'cursor': _time, 'entities': {}});
          }
          final op =
              (jsonDecode(req.body)['operations'] as List).single as _Map;
          operations.add(op);
          final record = <String, dynamic>{
            ...op['payload'],
            'sync_uuid': op['client_uuid'],
            'id': 42,
            'server_version': operations.length,
            if (!finance) 'has_full_isi': true,
          };
          return _reply({
            'operations': [_success(op, record)],
          });
        });
        await http.runWithClient(() async {
          await const SyncService().pushPending(_user);
          final money = finance ? KeuanganNotifier(userId: _user) : null;
          final notes = finance ? null : CatatanNotifier(userId: _user);
          addTearDown(() {
            money?.dispose();
            notes?.dispose();
          });
          if (finance) {
            await money!.fetchKeuangan(showLoader: false);
          } else {
            await notes!.fetchCatatan(showLoader: false);
          }
          final ok = finance
              ? await money!.updateTransaction(
                  id: formId,
                  jenis: 'pengeluaran',
                  kategori: 'Test',
                  deskripsi: null,
                  nominal: 15000,
                  tanggal: now,
                )
              : await notes!.updateCatatan(
                  formId,
                  'Sample',
                  'second',
                  day,
                  false,
                );
          expect(ok, isTrue);
          expect(operations.map((op) => op['action']), ['create', 'update']);
          expect(operations.last['client_uuid'], uuid);
          expect(operations.last['server_id'], 42);
          final stored = (await rows('${kind}_local')).single;
          expect(stored['local_int_id'], formId);
          if (finance) expect(stored['nominal'], 15000);
          // An editor can outlive an actual deletion too.
          await db.delete(
            '${kind}_local',
            where: 'local_uuid = ?',
            whereArgs: [uuid],
          );
          final stale = finance
              ? await money!.updateTransaction(
                  id: formId,
                  jenis: 'pengeluaran',
                  kategori: 'Test',
                  deskripsi: null,
                  nominal: 18000,
                  tanggal: now,
                )
              : await notes!.updateCatatan(
                  formId,
                  'Sample',
                  'third',
                  day,
                  false,
                );
          expect(stale, isFalse);
          expect(await rows('${kind}_local'), isEmpty);
          expect(operations, hasLength(2));
        }, () => client);
      },
    );
  }
}
