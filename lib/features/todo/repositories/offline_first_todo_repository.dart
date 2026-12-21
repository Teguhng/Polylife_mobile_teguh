import 'dart:async';

import 'package:sqflite/sqflite.dart';

import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/sync/cache_first_list_loader.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_outbox_manager.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/sync/sync_uuid.dart';
import 'package:mobile_ver/core/utils/local_date_time.dart';
import 'package:mobile_ver/features/todo/models/todo_item.dart';
import 'package:mobile_ver/features/todo/repositories/todo_repository.dart';

class OfflineFirstTodoRepository
    implements TodoRepository, SyncListCache<TodoItem> {
  OfflineFirstTodoRepository({
    required this.userId,
    SyncService syncService = const SyncService(),
    Database? database,
  }) : _syncService = syncService,
       _databaseOverride = database;

  final int userId;
  final SyncService _syncService;
  final Database? _databaseOverride;

  Future<Database> get _database async =>
      _databaseOverride ?? await AppDatabase.instance.database;

  @override
  Future<List<TodoItem>> fetchAll() async {
    await synchronize();
    return readCached();
  }

  @override
  Future<void> synchronize() => _syncService.syncNow(userId);

  String? get lastSyncError => SyncService.lastPullError(userId);

  @override
  Future<List<TodoItem>> readCached() async {
    if (userId <= 0) {
      return const <TodoItem>[];
    }

    final db = await _database;
    final rows = await db.query(
      'todo_local',
      where: 'user_id = ? AND deleted_locally = 0',
      whereArgs: [userId],
      orderBy: 'completed ASC, due_at IS NULL ASC, due_at ASC, created_at DESC',
    );

    final items = rows.map(_fromRow).toList()
      ..sort((a, b) {
        if (a.completed != b.completed) {
          return a.completed ? 1 : -1;
        }
        final dueA = a.dueDate;
        final dueB = b.dueDate;
        if (dueA == null && dueB != null) return 1;
        if (dueA != null && dueB == null) return -1;
        if (dueA != null && dueB != null) {
          final byDue = dueA.compareTo(dueB);
          if (byDue != 0) return byDue;
        }
        return b.createdAt.compareTo(a.createdAt);
      });

    return items;
  }

  @override
  Future<TodoItem> create(TodoItem item) async {
    final localUuid = SyncUuid.v4();
    final now = DateTime.now().toIso8601String();
    final payload = _toPayload(item);
    final localId = _localId(localUuid);

    await (await _database).transaction((txn) async {
      await txn.insert('todo_local', {
        'local_uuid': localUuid,
        'local_int_id': localId,
        'user_id': userId,
        'server_id': null,
        'title': item.title.trim(),
        'description': item.description.trim(),
        'completed': item.completed ? 1 : 0,
        'due_at': item.dueDate == null
            ? null
            : toLocalWallClock(item.dueDate!).toIso8601String(),
        'priority': item.priority == TodoPriority.high ? 'high' : 'normal',
        'server_version': 0,
        'sync_status': SyncStatus.pendingCreate.wireName,
        'deleted_locally': 0,
        'created_at': now,
        'updated_at': now,
        'dirty_at': now,
      });
      await SyncOutboxManager.enqueueUpsert(
        txn,
        userId: userId,
        entityType: 'todolist',
        entityLocalUuid: localUuid,
        entityServerId: null,
        currentSyncStatus: SyncStatus.pendingCreate.wireName,
        requestedAction: 'create',
        payload: payload,
        baseServerVersion: null,
        now: now,
      );
    });

    unawaited(_syncService.pushPending(userId));
    return item.copyWith(
      id: localId,
      localUuid: localUuid,
      syncStatus: SyncStatus.pendingCreate.wireName,
    );
  }

  @override
  Future<TodoItem> update(TodoItem item) async {
    final now = DateTime.now().toIso8601String();
    final payload = _toPayload(item);

    late String localUuid;
    int? serverId;
    late int serverVersion;
    late String nextStatus;

    await (await _database).transaction((txn) async {
      final row = await _findRowInTxn(txn, item);
      if (row == null) {
        throw Exception('Todo lokal tidak ditemukan');
      }

      localUuid = row['local_uuid']?.toString() ?? item.localUuid;
      serverId = (row['server_id'] as num?)?.toInt();
      serverVersion = (row['server_version'] as num?)?.toInt() ?? 0;
      final currentStatus =
          row['sync_status']?.toString() ?? SyncStatus.synced.wireName;
      nextStatus =
          currentStatus == SyncStatus.pendingCreate.wireName || serverId == null
          ? SyncStatus.pendingCreate.wireName
          : SyncStatus.pendingUpdate.wireName;

      await txn.update(
        'todo_local',
        {
          'title': item.title.trim(),
          'description': item.description.trim(),
          'completed': item.completed ? 1 : 0,
          'due_at': item.dueDate == null
              ? null
              : toLocalWallClock(item.dueDate!).toIso8601String(),
          'priority': item.priority == TodoPriority.high ? 'high' : 'normal',
          'sync_status': nextStatus,
          'updated_at': now,
          'dirty_at': now,
        },
        where: 'user_id = ? AND local_uuid = ?',
        whereArgs: [userId, localUuid],
      );

      await SyncOutboxManager.enqueueUpsert(
        txn,
        userId: userId,
        entityType: 'todolist',
        entityLocalUuid: localUuid,
        entityServerId: serverId,
        currentSyncStatus: currentStatus,
        requestedAction: 'update',
        payload: payload,
        baseServerVersion: serverVersion,
        now: now,
      );
    });

    unawaited(_syncService.pushPending(userId));
    return item.copyWith(
      localUuid: localUuid,
      serverId: serverId,
      serverVersion: serverVersion,
      syncStatus: nextStatus,
    );
  }

  @override
  Future<void> delete(int id) async {
    final now = DateTime.now().toIso8601String();
    var found = false;

    await (await _database).transaction((txn) async {
      final row = await _findRowByIdInTxn(txn, id);
      if (row == null) {
        return;
      }
      found = true;

      final localUuid = row['local_uuid']?.toString() ?? '';
      final serverId = (row['server_id'] as num?)?.toInt();
      final serverVersion = (row['server_version'] as num?)?.toInt() ?? 0;
      final currentStatus =
          row['sync_status']?.toString() ?? SyncStatus.synced.wireName;

      final shouldHardDelete = await SyncOutboxManager.enqueueDelete(
        txn,
        userId: userId,
        entityType: 'todolist',
        entityLocalUuid: localUuid,
        entityServerId: serverId,
        currentSyncStatus: currentStatus,
        baseServerVersion: serverVersion,
        now: now,
      );

      if (shouldHardDelete) {
        await txn.delete(
          'todo_local',
          where: 'user_id = ? AND local_uuid = ?',
          whereArgs: [userId, localUuid],
        );
      } else {
        await txn.update(
          'todo_local',
          {
            'deleted_locally': 1,
            'sync_status': SyncStatus.pendingDelete.wireName,
            'updated_at': now,
            'dirty_at': now,
          },
          where: 'user_id = ? AND local_uuid = ?',
          whereArgs: [userId, localUuid],
        );
      }
    });

    if (found) {
      unawaited(_syncService.pushPending(userId));
    }
  }

  Future<Map<String, Object?>?> _findRowInTxn(
    DatabaseExecutor db,
    TodoItem item,
  ) async {
    if (item.localUuid.isNotEmpty) {
      final rows = await db.query(
        'todo_local',
        where: 'user_id = ? AND local_uuid = ?',
        whereArgs: [userId, item.localUuid],
        limit: 1,
      );
      if (rows.isNotEmpty) return rows.first;
    }

    return _findRowByIdInTxn(db, item.id);
  }

  Future<Map<String, Object?>?> _findRowByIdInTxn(
    DatabaseExecutor db,
    int id,
  ) async {
    final rows = await db.query(
      'todo_local',
      where: 'user_id = ? AND (server_id = ? OR local_int_id = ?)',
      whereArgs: [userId, id, id],
      limit: 1,
    );

    return rows.isEmpty ? null : rows.first;
  }

  TodoItem _fromRow(Map<String, Object?> row) {
    final serverId = (row['server_id'] as num?)?.toInt();
    final localUuid = row['local_uuid']?.toString() ?? '';
    final dueAt = parseLocalDateTime(row['due_at']);
    final priority = row['priority']?.toString() == 'high'
        ? TodoPriority.high
        : TodoPriority.normal;

    return TodoItem(
      id: serverId ?? _localId(localUuid),
      localUuid: localUuid,
      serverId: serverId,
      serverVersion: (row['server_version'] as num?)?.toInt() ?? 0,
      syncStatus: row['sync_status']?.toString() ?? SyncStatus.synced.wireName,
      title: row['title']?.toString() ?? '',
      description: row['description']?.toString() ?? '',
      createdAt:
          parseLocalDateTime(row['created_at']) ??
          DateTime.now(),
      dueDate: dueAt,
      priority: priority,
      completed: row['completed'] == 1,
    );
  }

  Map<String, dynamic> _toPayload(TodoItem item) {
    final dueDate = item.dueDate == null ? null : toLocalWallClock(item.dueDate!);
    return {
      'nama_item': item.title.trim(),
      'status': item.completed,
      'reminder_enabled': dueDate != null,
      'reminder_date': dueDate == null ? null : _dateKey(dueDate),
      'reminder_time': dueDate == null ? null : _timeKey(dueDate),
    };
  }

  int _localId(String value) {
    var hash = 0;
    for (final code in value.codeUnits) {
      hash = 0x1fffffff & (hash + code);
      hash = 0x1fffffff & (hash + ((0x0007ffff & hash) << 10));
      hash ^= hash >> 6;
    }
    return -hash.abs();
  }

  String _dateKey(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  String _timeKey(DateTime date) {
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
