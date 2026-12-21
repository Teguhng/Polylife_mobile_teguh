import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_ver/core/observability/app_error_reporter.dart';
import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/core/sync/cache_first_list_loader.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_outbox_manager.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/features/jadwal/models/jadwal_item.dart';
import 'package:mobile_ver/features/jadwal/repositories/offline_first_jadwal_repository.dart';
import 'package:mobile_ver/features/todo/repositories/offline_first_todo_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../support/fake_http_api_client.dart';

const _cursor = '2026-10-13T02:00:00Z';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final secureStore = <String, String>{};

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

  for (final action in ['update', 'delete']) {
    test('lost create acknowledgement preserves a later $action', () async {
      final db = _ResilienceMemoryDatabase();
      final client = _LostCreateAckClient();
      final sync = SyncService(client: client, database: db);
      db.table('todo_local').add({
        'local_uuid': 'draft',
        'user_id': 1,
        'title': 'First',
        'sync_status': SyncStatus.pendingCreate.wireName,
      });
      await SyncOutboxManager.enqueueUpsert(
        db,
        userId: 1,
        entityType: 'todolist',
        entityLocalUuid: 'draft',
        entityServerId: null,
        currentSyncStatus: SyncStatus.pendingCreate.wireName,
        requestedAction: 'create',
        payload: {'nama_item': 'First'},
        baseServerVersion: null,
        now: _cursor,
      );
      await sync.pushPending(1);
      final first = db.table('sync_outbox').single;
      expect(first['status'], 'failed');
      expect(client.serverTodos.values.single['nama_item'], 'First');
      if (action == 'update') {
        db.table('todo_local').single['title'] = 'Edited';
        await SyncOutboxManager.enqueueUpsert(
          db,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'draft',
          entityServerId: null,
          currentSyncStatus: SyncStatus.pendingCreate.wireName,
          requestedAction: action,
          payload: {'nama_item': 'Edited'},
          baseServerVersion: null,
          now: _cursor,
        );
      } else {
        final dropLocal = await SyncOutboxManager.enqueueDelete(
          db,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'draft',
          entityServerId: null,
          currentSyncStatus: SyncStatus.pendingCreate.wireName,
          baseServerVersion: null,
          now: _cursor,
        );
        expect(dropLocal, isFalse);
        db.table('todo_local').single['deleted_locally'] = 1;
      }
      // Simulate backoff expiry, never sleep or force the order of requests.
      first['locked_until'] = null;
      await sync.pushPending(1);
      final saved = client.serverTodos.values.single;
      if (action == 'update') {
        expect(saved['nama_item'], 'Edited');
        expect(db.table('todo_local').single['title'], 'Edited');
      } else {
        expect(saved['deleted_at'], isNotNull);
      }
      expect(client.replayedOperation, first['operation_id']);
      expect(db.table('sync_outbox'), isEmpty);
    });
  }

  test('permanent delete removes only clean cached notes', () async {
    final db = _ResilienceMemoryDatabase();
    for (final id in ['clean', 'dirty']) {
      db.table('catatan_local').add({
        'user_id': 1,
        'local_uuid': id,
        'sync_status': id == 'clean' ? 'synced' : 'pending_update',
        'judul': 'Offline',
        'server_version': 1,
      });
    }
    final client = _PullClient({
      'catatan': [
        for (final id in ['clean', 'dirty'])
          {
            'sync_uuid': id,
            'server_version': 2,
            'deleted_at': _cursor,
            'purged': true,
          },
      ],
    });
    await SyncService(client: client, database: db).pullChanges(1);
    final draft = db.table('catatan_local').single;
    expect(draft['local_uuid'], 'dirty');
    expect(draft['judul'], 'Offline');
    expect(db.table('sync_metadata').single['value'], _cursor);
  });

  group('paged pull', () {
    const epoch = '1970-01-01T00:00:00Z';
    const token = 'page1.first';
    late _ResilienceMemoryDatabase db;

    setUp(() {
      db = _ResilienceMemoryDatabase();
      AppErrorReporter.clearForTest();
    });
    tearDown(AppErrorReporter.clearForTest);

    test('commits two pages sharing a timestamp and finishes at ISO', () async {
      final client = _PagedClient([
        _page([1, 2], token, more: true),
        _page([3], _cursor),
      ]);
      await SyncService(client: client, database: db).pullChanges(1);
      expect(client.cursors, [epoch, token]);
      expect(client.queries.every((q) => q['replay_boundary'] == '1'), isTrue);
      expect(client.queries.every((q) => int.parse(q['limit']!) > 0), isTrue);
      expect(db.table('todo_local'), hasLength(3));
      expect(db.table('sync_metadata').single['value'], _cursor);
    });

    test('legacy truncated results restart once at original cursor', () async {
      final client = _PagedClient([
        _page([1], _cursor, more: true),
        _page([1, 2], _cursor),
      ]);
      await SyncService(client: client, database: db).pullChanges(1);
      expect(client.cursors, [epoch, epoch]);
      expect(client.queries.first.containsKey('limit'), isTrue);
      expect(client.queries.last.containsKey('limit'), isFalse);
      expect(db.table('todo_local'), hasLength(2));
    });

    for (final entry in {
      'repeated cursor': _page([2], token, more: true),
      'missing cursor': _page([2], null, more: true),
      'HTTP error': http.Response('private-error-body', 503),
      'malformed response': http.Response('private-error-body', 200),
      'record without a sync id': http.Response(
        '{"data":{"entities":{"todolist":[{}]},"cursor":"$_cursor"}}',
        200,
      ),
    }.entries) {
      test('resumes from last committed page after ${entry.key}', () async {
        final client = _PagedClient([
          _page([1], token, more: true),
          entry.value,
          _page([2], _cursor),
        ]);
        final sync = SyncService(client: client, database: db);
        await sync.pullChanges(1);
        expect(client.cursors, [epoch, token]);
        expect(db.table('todo_local'), hasLength(1));
        expect(db.table('sync_metadata').single['value'], token);
        final error = AppErrorReporter.recentErrors.single;
        expect(error.source, startsWith('sync.pull'));
        expect(error.message, isNot(contains('private-error-body')));
        expect(SyncService.lastPullError(1), isNotNull);
        await sync.pullChanges(1);
        expect(SyncService.lastPullError(1), isNull);
        expect(client.cursors, [epoch, token, token]);
        expect(db.table('todo_local'), hasLength(2));
        expect(db.table('sync_metadata').single['value'], _cursor);
      });
    }
  });

  test('todo alarm state changes are delivered once after commit', () async {
    final db = _ResilienceMemoryDatabase();
    db.table('reminder_local').add({
      'local_uuid': 'alarm',
      'user_id': 1,
      'sync_status': 'synced',
      'active': 1,
      'server_version': 3,
    });
    final changes = <bool>[];
    SyncService.onTodoReminderChanged = (userId, reminder) async {
      expect(userId, 1);
      expect(db.table('sync_metadata').single['value'], _cursor);
      changes.add(reminder['active'] as bool);
    };
    addTearDown(() => SyncService.onTodoReminderChanged = null);
    final record = {
      'id': 9,
      'sync_uuid': 'alarm',
      'target_type': 'todolist',
      'active': false,
      'server_version': 2,
    };
    final client = _PullClient({'reminder': [record]});
    final sync = SyncService(client: client, database: db);
    await sync.pullChanges(1); // Stale revision cannot cancel an alarm.
    expect(changes, isEmpty);
    record['server_version'] = 4;
    await sync.pullChanges(1);
    await sync.pullChanges(1); // Cursor replay.
    expect(changes, [false]);
    record['active'] = true;
    record['server_version'] = 5;
    await sync.pullChanges(1);
    expect(changes, [false, true]);
  });

  test('reopening a task retains the disabled reminder date', () async {
    final db = _ResilienceMemoryDatabase();
    final client = _PullClient({
      'todolist': [
        {
          'id': 44,
          'sync_uuid': 'completed',
          'nama_item': 'Read',
          'status': true,
          'reminder_enabled': false,
          'reminder_at': '2026-10-15T08:45:00',
        },
      ],
    });
    final sync = SyncService(client: client, database: db);
    final repository = OfflineFirstTodoRepository(
      userId: 1,
      syncService: sync,
      database: db,
    );
    final completed = (await repository.fetchAll()).single;
    expect(completed.completed, isTrue);
    await repository.update(completed.copyWith(completed: false));
    await sync.pushPending(1);
    final sent = client.requests.single.body!['operations'] as List;
    expect(sent.single['payload']['reminder_enabled'], isTrue);
    expect(sent.single['payload']['reminder_date'], '2026-10-15');
    expect(sent.single['payload']['reminder_time'], '08:45');
  });

  test(
    'V-LAT-02 legacy multi-mutation outbox drains sequentially without self-conflict',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('todo_local').add({
        'local_uuid': 'todo-1',
        'local_int_id': 1,
        'user_id': 1,
        'server_id': 10,
        'title': 'Edit kedua',
        'server_version': 1,
        'sync_status': SyncStatus.pendingDelete.wireName,
        'deleted_locally': 1,
      });
      db.table('sync_outbox').addAll([
        {
          'operation_id': 'op-update-1',
          'user_id': 1,
          'entity_type': 'todolist',
          'entity_local_uuid': 'todo-1',
          'entity_server_id': 10,
          'action': 'update',
          'payload_json': jsonEncode({'nama_item': 'Edit pertama'}),
          'base_server_version': 1,
          'status': 'pending',
          'attempt_count': 0,
          'created_at': '2026-10-13T02:00:01Z',
        },
        {
          'operation_id': 'op-delete-1',
          'user_id': 1,
          'entity_type': 'todolist',
          'entity_local_uuid': 'todo-1',
          'entity_server_id': 10,
          'action': 'delete',
          'payload_json': '{}',
          'base_server_version': 1,
          'status': 'pending',
          'attempt_count': 0,
          'created_at': '2026-10-13T02:00:02Z',
        },
      ]);

      final client = _StatefulServerSyncClient();
      client.serverTodos[10] = {
        'id': 10,
        'sync_uuid': 'todo-1',
        'server_version': 1,
        'nama_item': 'Awal',
        'status': false,
        'created_at': _cursor,
        'updated_at': _cursor,
      };

      await SyncService(client: client, database: db).pushPending(1);

      expect(db.table('sync_outbox'), isEmpty);
      expect(client.conflictCount, 0);
      expect(db.table('todo_local').single['deleted_locally'], 1);
      expect(db.table('todo_local').single['sync_status'], 'synced');
    },
  );

  test(
    'V-LAT-09 HTTP 422 quarantines offending op and still syncs healthy ops in batch',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('sync_outbox').addAll([
        {
          'operation_id': 'op-bad',
          'user_id': 1,
          'entity_type': 'todolist',
          'entity_local_uuid': 'todo-bad',
          'action': 'create',
          'payload_json': jsonEncode({'nama_item': ''}),
          'status': 'pending',
          'attempt_count': 0,
          'created_at': '2026-10-13T02:00:01Z',
        },
        {
          'operation_id': 'op-good',
          'user_id': 1,
          'entity_type': 'todolist',
          'entity_local_uuid': 'todo-good',
          'action': 'create',
          'payload_json': jsonEncode({'nama_item': 'Valid Todo'}),
          'status': 'pending',
          'attempt_count': 0,
          'created_at': '2026-10-13T02:00:02Z',
        },
      ]);

      final client = _Batch422Client();
      await SyncService(client: client, database: db).pushPending(1);

      expect(
        db.table('sync_outbox').where((r) => r['operation_id'] == 'op-good'),
        isEmpty,
      );
      expect(
        db
            .table('sync_outbox')
            .where((r) => r['operation_id'] == 'op-bad')
            .single['status'],
        'rejected',
      );
      expect(db.table('todo_local').single['title'], 'Valid Todo');
    },
  );

  test(
    'V-LAT-10 in-flight push does not overwrite concurrent local edit or resurrect delete',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('todo_local').add({
        'local_uuid': 'todo-race',
        'local_int_id': 101,
        'user_id': 1,
        'server_id': 55,
        'title': 'Edit 1 (M1)',
        'server_version': 1,
        'sync_status': SyncStatus.pendingUpdate.wireName,
        'deleted_locally': 0,
      });
      db.table('sync_outbox').add({
        'operation_id': 'op-m1',
        'user_id': 1,
        'entity_type': 'todolist',
        'entity_local_uuid': 'todo-race',
        'entity_server_id': 55,
        'action': 'update',
        'payload_json': jsonEncode({'nama_item': 'Edit 1 (M1)'}),
        'base_server_version': 1,
        'status': 'pending',
        'attempt_count': 0,
        'created_at': '2026-10-13T02:00:01Z',
      });

      final entered = Completer<void>();
      final release = Completer<void>();
      final client = _StatefulServerSyncClient()
        ..serverTodos[55] = {
          'id': 55,
          'sync_uuid': 'todo-race',
          'server_version': 1,
          'nama_item': 'Awal',
          'status': false,
          'created_at': _cursor,
          'updated_at': _cursor,
        }
        ..beforePost = () async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };

      final pushFuture = SyncService(client: client, database: db).pushPending(1);
      await entered.future;

      // Simulate concurrent local edit M2 while op-m1 is still in-flight
      await db.transaction((txn) async {
        await txn.update(
          'todo_local',
          {
            'title': 'Edit 2 (M2)',
            'sync_status': SyncStatus.pendingUpdate.wireName,
          },
          where: 'local_uuid = ?',
          whereArgs: ['todo-race'],
        );
        await txn.delete(
          'sync_outbox',
          where: 'operation_id = ?',
          whereArgs: ['op-m1'],
        );
        await txn.insert('sync_outbox', {
          'operation_id': 'op-m2',
          'user_id': 1,
          'entity_type': 'todolist',
          'entity_local_uuid': 'todo-race',
          'entity_server_id': 55,
          'action': 'update',
          'payload_json': jsonEncode({'nama_item': 'Edit 2 (M2)'}),
          'base_server_version': 1,
          'depends_on_operation_id': 'op-m1',
          'status': 'pending',
          'attempt_count': 0,
          'created_at': '2026-10-13T02:00:02Z',
        });
      });

      release.complete();
      await pushFuture;

      expect(db.table('todo_local').single['title'], 'Edit 2 (M2)');
      expect(db.table('sync_outbox'), isEmpty);
      expect(client.serverTodos[55]?['nama_item'], 'Edit 2 (M2)');
      expect(client.conflictCount, 0);
    },
  );

  test(
    'V-LAT-02 & V-LAT-09 SyncOutboxManager coalesces offline edits/deletes and rotates operation_id',
    () async {
      final db = _ResilienceMemoryDatabase();
      await db.transaction((txn) async {
        await SyncOutboxManager.enqueueUpsert(
          txn,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'todo-coal',
          entityServerId: 20,
          currentSyncStatus: SyncStatus.synced.wireName,
          requestedAction: 'update',
          payload: {'nama_item': 'Edit 1'},
          baseServerVersion: 3,
          now: _cursor,
        );
      });
      final firstOpId = db.table('sync_outbox').single['operation_id'] as String;

      await db.transaction((txn) async {
        await SyncOutboxManager.enqueueUpsert(
          txn,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'todo-coal',
          entityServerId: 20,
          currentSyncStatus: SyncStatus.pendingUpdate.wireName,
          requestedAction: 'update',
          payload: {'nama_item': 'Edit 2'},
          baseServerVersion: 3,
          now: _cursor,
        );
      });
      expect(db.table('sync_outbox'), hasLength(1));
      final secondOpId = db.table('sync_outbox').single['operation_id'] as String;
      expect(secondOpId, isNot(firstOpId));
      expect(db.table('sync_outbox').single['action'], 'update');

      await db.transaction((txn) async {
        final hardDelete = await SyncOutboxManager.enqueueDelete(
          txn,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'todo-coal',
          entityServerId: 20,
          currentSyncStatus: SyncStatus.pendingUpdate.wireName,
          baseServerVersion: 3,
          now: _cursor,
        );
        expect(hardDelete, isFalse);
      });
      expect(db.table('sync_outbox'), hasLength(1));
      expect(db.table('sync_outbox').single['action'], 'delete');
    },
  );

  test(
    'V-LAT-11 SyncService 401 notifies callback and recoverAuthRequiredOperations unblocks on re-login',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('sync_outbox').add({
        'operation_id': 'op-auth-1',
        'user_id': 1,
        'entity_type': 'todolist',
        'entity_local_uuid': 'todo-auth-1',
        'action': 'create',
        'payload_json': jsonEncode({'nama_item': 'After relogin'}),
        'status': 'pending',
        'attempt_count': 0,
        'created_at': _cursor,
      });

      final authEvents = <(int, int)>[];
      final client401 = _StatusSyncClient(401);
      final service401 = SyncService(
        client: client401,
        database: db,
        onAuthRequired: (userId, statusCode, _) async {
          authEvents.add((userId, statusCode));
        },
      );
      await service401.pushPending(1);

      expect(authEvents, [(1, 401)]);
      expect(db.table('sync_outbox').single['status'], 'auth_required');

      // Re-login recovers auth_required rows back to pending and syncs them
      final client200 = _Batch422Client();
      final service200 = SyncService(client: client200, database: db);
      await service200.recoverAuthRequiredOperations(1);
      expect(db.table('sync_outbox').single['status'], 'pending');

      await service200.pushPending(1);
      expect(db.table('sync_outbox'), isEmpty);
      expect(db.table('todo_local').single['title'], 'After relogin');
    },
  );

  test(
    'V-LAT-10 in-flight create + concurrent SyncOutboxManager.enqueueDelete rebases delete without resurrection',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('todo_local').add({
        'local_uuid': 'todo-create-del',
        'local_int_id': 202,
        'user_id': 1,
        'server_id': null,
        'title': 'Item Baru',
        'server_version': 0,
        'sync_status': SyncStatus.pendingCreate.wireName,
        'deleted_locally': 0,
      });
      db.table('sync_outbox').add({
        'operation_id': 'op-create-del-1',
        'user_id': 1,
        'entity_type': 'todolist',
        'entity_local_uuid': 'todo-create-del',
        'entity_server_id': null,
        'action': 'create',
        'payload_json': jsonEncode({'nama_item': 'Item Baru'}),
        'base_server_version': null,
        'status': 'pending',
        'attempt_count': 0,
        'created_at': '2026-10-13T02:00:01Z',
      });

      final entered = Completer<void>();
      final release = Completer<void>();
      final client = _StatefulServerSyncClient()
        ..nextCreatedServerId = 77
        ..beforePost = () async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };

      final pushFuture = SyncService(client: client, database: db).pushPending(1);
      await entered.future;

      // Concurrent delete while create is in-flight
      await db.transaction((txn) async {
        final shouldHardDelete = await SyncOutboxManager.enqueueDelete(
          txn,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'todo-create-del',
          entityServerId: null,
          currentSyncStatus: SyncStatus.pendingCreate.wireName,
          baseServerVersion: 0,
          now: '2026-10-13T02:00:02Z',
        );
        expect(shouldHardDelete, isFalse);
        await txn.update(
          'todo_local',
          {
            'deleted_locally': 1,
            'sync_status': SyncStatus.pendingDelete.wireName,
          },
          where: 'local_uuid = ?',
          whereArgs: ['todo-create-del'],
        );
      });

      release.complete();
      await pushFuture;

      expect(db.table('todo_local').single['deleted_locally'], 1);
      expect(db.table('sync_outbox'), isEmpty);
      expect(client.serverTodos[77]?['deleted_at'], isNotNull);
      expect(client.conflictCount, 0);
    },
  );

  test(
    'V-LAT-02 remote conflict updates local server_version so subsequent edit heals cleanly',
    () async {
      final db = _ResilienceMemoryDatabase();
      db.table('todo_local').add({
        'local_uuid': 'todo-conf',
        'local_int_id': 303,
        'user_id': 1,
        'server_id': 88,
        'title': 'Stale Edit',
        'server_version': 1,
        'sync_status': SyncStatus.pendingUpdate.wireName,
        'deleted_locally': 0,
      });
      db.table('sync_outbox').add({
        'operation_id': 'op-conf-1',
        'user_id': 1,
        'entity_type': 'todolist',
        'entity_local_uuid': 'todo-conf',
        'entity_server_id': 88,
        'action': 'update',
        'payload_json': jsonEncode({'nama_item': 'Stale Edit'}),
        'base_server_version': 1,
        'status': 'pending',
        'attempt_count': 0,
        'created_at': '2026-10-13T02:00:01Z',
      });

      final client = _StatefulServerSyncClient()
        ..serverTodos[88] = {
          'id': 88,
          'sync_uuid': 'todo-conf',
          'server_version': 2,
          'nama_item': 'Remote Edit',
          'status': false,
          'created_at': _cursor,
          'updated_at': _cursor,
        };

      await SyncService(client: client, database: db).pushPending(1);

      expect(db.table('todo_local').single['sync_status'], 'conflict');
      expect(db.table('todo_local').single['server_version'], 2);
      expect(client.conflictCount, 1);

      // User edits again using the updated local server_version = 2
      await db.transaction((txn) async {
        await txn.update(
          'todo_local',
          {
            'title': 'Resolved Local Edit',
            'sync_status': SyncStatus.pendingUpdate.wireName,
          },
          where: 'local_uuid = ?',
          whereArgs: ['todo-conf'],
        );
        await SyncOutboxManager.enqueueUpsert(
          txn,
          userId: 1,
          entityType: 'todolist',
          entityLocalUuid: 'todo-conf',
          entityServerId: 88,
          currentSyncStatus: SyncStatus.conflict.wireName,
          requestedAction: 'update',
          payload: {'nama_item': 'Resolved Local Edit'},
          baseServerVersion: db.table('todo_local').single['server_version'] as int,
          now: '2026-10-13T02:00:03Z',
        );
      });

      await SyncService(client: client, database: db).pushPending(1);

      expect(db.table('sync_outbox'), isEmpty);
      expect(db.table('todo_local').single['sync_status'], 'synced');
      expect(db.table('todo_local').single['server_version'], 3);
      expect(client.serverTodos[88]?['nama_item'], 'Resolved Local Edit');
    },
  );

  test(
    'onRemindersSynced fires for new or rescheduled reminders across any target type',
    () async {
      final db = _ResilienceMemoryDatabase();
      final syncedUsers = <int>[];
      SyncService.onRemindersSynced = (userId) async {
        syncedUsers.add(userId);
      };
      addTearDown(() => SyncService.onRemindersSynced = null);

      final client = _PullClient({
        'reminder': [
          {
            'id': 51,
            'sync_uuid': 'rem-jadwal-1',
            'target_type': 'jadwal',
            'title': 'Kuliah AI',
            'active': true,
            'scheduled_at': '2026-10-15T08:00:00+07:00',
            'server_version': 1,
          },
        ],
      });

      await SyncService(client: client, database: db).pullChanges(1);
      expect(syncedUsers, [1]);
    },
  );

  test(
    'unreadable encrypted catatan outbox row promotes successor and updates rejected state',
    () async {
      AppErrorReporter.clearForTest();
      addTearDown(AppErrorReporter.clearForTest);
      LocalDataCrypto.clearMemoryCacheForTest();
      final db = _ResilienceMemoryDatabase();
      db.table('catatan_local').add({
        'user_id': 1,
        'local_uuid': 'note-corrupt',
        'sync_status': SyncStatus.pendingUpdate.wireName,
        'judul': 'Corrupt',
        'server_version': 1,
      });
      db.table('sync_outbox').add({
        'operation_id': 'op-corrupt',
        'user_id': 1,
        'entity_type': 'catatan',
        'entity_local_uuid': 'note-corrupt',
        'entity_server_id': 12,
        'action': 'update',
        'payload_json': 'plc:v1:invalid:mac:cipher',
        'base_server_version': 1,
        'depends_on_operation_id': null,
        'status': 'pending',
        'attempt_count': 1,
        'created_at': _cursor,
        'updated_at': _cursor,
      });

      final client = FakeHttpApiClient();
      await SyncService(client: client, database: db).pushPending(1);

      expect(db.table('sync_outbox').single['status'], 'rejected');
      expect(db.table('catatan_local').single['sync_status'], 'rejected');
      expect(
        AppErrorReporter.recentErrors.any(
          (e) => e.source == 'sync.push.decrypt',
        ),
        isTrue,
      );
    },
  );

  test(
    'OfflineFirstJadwalRepository.delete uses injected database override',
    () async {
      final db = _ResilienceMemoryDatabase();
      final sync = SyncService(client: FakeHttpApiClient(), database: db);
      final repo = OfflineFirstJadwalRepository(
        userId: 1,
        syncService: sync,
        database: db,
      );

      final created = await repo.create(
        JadwalItem(
          id: 0,
          title: 'Seminar Lokal',
          type: JadwalType.personal,
          startAt: DateTime(2026, 6, 10, 9, 0),
          endAt: DateTime(2026, 6, 10, 10, 0),
          location: 'Aula',
          notes: '',
          completed: false,
        ),
      );
      expect(await repo.readCached(), hasLength(1));

      await repo.delete(created.id);
      expect(await repo.readCached(), isEmpty);
    },
  );

  test(
    'CacheFirstListLoader surfaces sync error when cache is empty and pull failed',
    () async {
      var errorCount = 0;
      final published = <List<String>>[];
      final cache = _FailingEmptyCache();
      final loader = CacheFirstListLoader<String>(
        fetchAll: () async => const <String>[],
        cache: cache,
        lastSyncError: () => 'http_500',
        isActive: () => true,
        onStart: () {},
        onData: published.add,
        onError: () => errorCount++,
      );

      await loader.load();

      expect(published, isEmpty);
      expect(errorCount, 1);
    },
  );
}

class _FailingEmptyCache implements SyncListCache<String> {
  @override
  Future<List<String>> readCached() async => const <String>[];

  @override
  Future<void> synchronize() async {}
}

http.Response _page(List<int> ids, String? cursor, {bool more = false}) {
  final body = jsonEncode({
    'data': {
      'cursor': ?cursor,
      'has_more': more,
      'entities': {
        'todolist': [
          for (final id in ids)
            {'id': id, 'sync_uuid': 'task-$id', 'updated_at': _cursor},
        ],
      },
    },
  });
  return http.Response(body, 200);
}

class _PagedClient extends FakeHttpApiClient {
  _PagedClient(this.responses);
  final List<http.Response> responses;
  final queries = <Map<String, String>>[];
  Iterable<String?> get cursors => queries.map((q) => q['cursor']);

  @override
  Future<http.Response> get(String endpoint) async {
    queries.add(Uri.parse(endpoint).queryParameters);
    return responses.removeAt(0);
  }
}

class _PullClient extends FakeHttpApiClient {
  _PullClient(this.entities);
  final Map<String, dynamic> entities;

  @override
  Future<http.Response> get(String endpoint) async => http.Response(
    jsonEncode({'data': {'cursor': _cursor, 'entities': entities}}),
    200,
  );
}

class _LostCreateAckClient extends _StatefulServerSyncClient {
  http.Response? _receipt;
  String? replayedOperation;

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    final op = (body['operations'] as List).single;
    if (op['action'] != 'create') return super.post(endpoint, body);
    if (_receipt == null) {
      _receipt = await super.post(endpoint, body);
      throw TimeoutException('Response lost after commit');
    }
    // Laravel deduplicates create by client UUID even for a new operation ID.
    replayedOperation = op['operation_id'] as String;
    final decoded = jsonDecode(_receipt!.body);
    decoded['data']['operations'].single['operation_id'] = replayedOperation;
    return http.Response(jsonEncode(decoded), 200);
  }
}

class _StatusSyncClient extends FakeHttpApiClient {
  _StatusSyncClient(this.statusCode);
  final int statusCode;

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    return http.Response(jsonEncode({'message': 'Unauthorized'}), statusCode);
  }
}

class _StatefulServerSyncClient extends FakeHttpApiClient {
  final Map<int, Map<String, dynamic>> serverTodos = {};
  int nextCreatedServerId = 70;
  int conflictCount = 0;
  Future<void> Function()? beforePost;

  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    await beforePost?.call();
    final operations = (body['operations'] as List).cast<Map<String, dynamic>>();
    final results = <Map<String, dynamic>>[];

    for (final op in operations) {
      if (op['action'] == 'create') {
        final newId = nextCreatedServerId++;
        final payload = Map<String, dynamic>.from(op['payload'] as Map);
        final created = {
          'id': newId,
          'sync_uuid': op['client_uuid'],
          'server_version': 1,
          'nama_item': payload['nama_item'] ?? 'Created',
          'status': false,
          'created_at': _cursor,
          'updated_at': _cursor,
        };
        serverTodos[newId] = created;
        results.add({
          'operation_id': op['operation_id'],
          'entity_type': 'todolist',
          'status': 'synced',
          'server_id': newId,
          'client_uuid': op['client_uuid'],
          'server_version': 1,
          'record': Map<String, dynamic>.from(created),
        });
        continue;
      }

      final serverId = op['server_id'] as int?;
      final current = serverId == null ? null : serverTodos[serverId];
      if (current != null &&
          op['base_server_version'] != null &&
          op['base_server_version'] != current['server_version']) {
        conflictCount++;
        results.add({
          'operation_id': op['operation_id'],
          'entity_type': op['entity_type'],
          'status': 'conflict',
          'server_id': serverId,
          'client_uuid': op['client_uuid'],
          'server_version': current['server_version'],
          'server_record': current,
          'error': {'message': 'Record sudah berubah di server.'},
        });
        continue;
      }

      if (op['action'] == 'delete' && current != null) {
        current['server_version'] = (current['server_version'] as int) + 1;
        current['deleted_at'] = _cursor;
        results.add({
          'operation_id': op['operation_id'],
          'entity_type': 'todolist',
          'status': 'synced',
          'server_id': serverId,
          'client_uuid': op['client_uuid'],
          'server_version': current['server_version'],
          'record': Map<String, dynamic>.from(current),
        });
        continue;
      }

      if (op['action'] == 'update' && current != null) {
        final payload = Map<String, dynamic>.from(op['payload'] as Map);
        current['nama_item'] = payload['nama_item'] ?? current['nama_item'];
        current['server_version'] = (current['server_version'] as int) + 1;
        results.add({
          'operation_id': op['operation_id'],
          'entity_type': 'todolist',
          'status': 'synced',
          'server_id': serverId,
          'client_uuid': op['client_uuid'],
          'server_version': current['server_version'],
          'record': Map<String, dynamic>.from(current),
        });
      }
    }

    return http.Response(
      jsonEncode({'data': {'operations': results}}),
      200,
    );
  }
}

class _Batch422Client extends FakeHttpApiClient {
  @override
  Future<http.Response> post(String endpoint, Map<String, dynamic> body) async {
    final operations = (body['operations'] as List).cast<Map<String, dynamic>>();
    if (operations.any((op) => op['operation_id'] == 'op-bad')) {
      final badIndex = operations.indexWhere(
        (op) => op['operation_id'] == 'op-bad',
      );
      return http.Response(
        jsonEncode({
          'message': 'Validation failed',
          'errors': {
            'operations.$badIndex.payload.nama_item': ['Required'],
          },
        }),
        422,
      );
    }

    return http.Response(
      jsonEncode({
        'data': {
          'operations': operations.map((op) {
            return {
              'operation_id': op['operation_id'],
              'entity_type': 'todolist',
              'status': 'synced',
              'server_id': 99,
              'client_uuid': op['client_uuid'],
              'server_version': 1,
              'record': {
                'id': 99,
                'sync_uuid': op['client_uuid'],
                'server_version': 1,
                'nama_item': (op['payload'] as Map)['nama_item'],
                'status': false,
                'created_at': _cursor,
                'updated_at': _cursor,
              },
            };
          }).toList(),
        },
      }),
      200,
    );
  }
}

class _ResilienceMemoryDatabase implements Database, Transaction {
  final _tables = <String, List<Map<String, Object?>>>{};
  List<Map<String, Object?>> table(String name) =>
      _tables.putIfAbsent(name, () => []);

  bool _matches(Map<String, Object?> row, String? where, List<Object?>? args) {
    if (where == null) return true;
    final values = args ?? [];
    if (where == 'key = ?') return row['key'] == values[0];
    if (where == 'local_uuid = ?') return row['local_uuid'] == values[0];
    if (where == 'operation_id = ?') return row['operation_id'] == values[0];
    if (where == 'user_id = ? AND status = ?') {
      return row['user_id'] == values[0] && row['status'] == values[1];
    }
    if (where == 'user_id = ? AND local_uuid = ?') {
      return row['user_id'] == values[0] && row['local_uuid'] == values[1];
    }
    if (where == 'user_id = ? AND entity_type = ? AND entity_local_uuid = ?') {
      return row['user_id'] == values[0] &&
          row['entity_type'] == values[1] &&
          row['entity_local_uuid'] == values[2];
    }
    if (where.startsWith('operation_id IN')) {
      return values.contains(row['operation_id']);
    }
    if (where == 'user_id = ? AND deleted_locally = 0') {
      return row['user_id'] == values[0] && row['deleted_locally'] == 0;
    }
    if (where == 'user_id = ? AND status IN (?, ?)') {
      return row['user_id'] == values[0] &&
          values.skip(1).contains(row['status']);
    }
    if (where == 'user_id = ? AND (server_id = ? OR local_int_id = ?)') {
      return row['user_id'] == values[0] &&
          (row['server_id'] == values[1] || row['local_int_id'] == values[2]);
    }
    throw UnsupportedError('Unsupported predicate: $where');
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String name, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final rows = table(name).where((row) => _matches(row, where, whereArgs));
    return rows
        .skip(offset ?? 0)
        .take(limit ?? rows.length)
        .map((row) => Map<String, Object?>.from(row))
        .toList();
  }

  @override
  Future<int> insert(
    String name,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final key = name == 'sync_metadata'
        ? 'key'
        : (name == 'sync_outbox' ? 'operation_id' : 'local_uuid');
    if (conflictAlgorithm == ConflictAlgorithm.replace) {
      table(name).removeWhere((row) => row[key] == values[key]);
    }
    table(name).add(Map<String, Object?>.from(values));
    return 1;
  }

  @override
  Future<int> delete(
    String name, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final previous = table(name).length;
    table(name).removeWhere((row) => _matches(row, where, whereArgs));
    return previous - table(name).length;
  }

  @override
  Future<int> update(
    String name,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final rows = table(
      name,
    ).where((row) => _matches(row, where, whereArgs)).toList();
    for (final row in rows) {
      row.addAll(values);
    }
    return rows.length;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    final args = arguments!;
    final row = table(
      'sync_outbox',
    ).where((row) => row['operation_id'] == args.last).single;
    row['attempt_count'] = (row['attempt_count'] as int) + 1;
    if (args.length == 4) {
      row.addAll({
        'status': args[0],
        'updated_at': args[1],
        'error_message': args[2],
      });
    }
    return 1;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
