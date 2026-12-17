import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/utils/local_date_time.dart';
import 'package:mobile_ver/features/jadwal/models/jadwal_item.dart';
import 'package:mobile_ver/features/jadwal/repositories/offline_first_jadwal_repository.dart';
import 'package:mobile_ver/features/jadwal/services/jadwal_scheduler_service.dart';
import 'package:mobile_ver/features/reminder/models/reminder_list_item.dart';
import 'package:mobile_ver/features/reminder/models/upcoming_reminder.dart';
import 'package:mobile_ver/features/todo/models/todo_item.dart';
import 'package:mobile_ver/features/todo/repositories/api_todo_repository.dart';
import 'package:mobile_ver/features/todo/repositories/offline_first_todo_repository.dart';
import 'package:mobile_ver/features/todo/widgets/todo_task_tile.dart';
import 'package:sqflite/sqflite.dart';

import '../../support/fake_http_api_client.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  group('LocalDateTime helper', () {
    test('parseLocalDateTime converts offset ISO strings to local DateTime', () {
      const iso = '2026-05-10T14:30:00+07:00';
      final parsed = parseLocalDateTime(iso);
      final expected = DateTime.parse(iso).toLocal();

      expect(parsed, isNotNull);
      expect(parsed!.isUtc, isFalse);
      expect(parsed, expected);
    });

    test('toLocalWallClock normalizes UTC DateTime to local', () {
      final utc = DateTime.utc(2026, 5, 10, 7, 30);
      final local = toLocalWallClock(utc);

      expect(local.isUtc, isFalse);
      expect(local, utc.toLocal());
    });
  });

  group('V-ACT-12 Todo timezone round-trip', () {
    testWidgets('TodoTaskTile formats UTC dueDate in local wall clock', (tester) async {
      final utcDue = DateTime.utc(2026, 5, 10, 7, 30);
      final expectedLocal = utcDue.toLocal();
      final expectedHourMinute =
          '${expectedLocal.hour.toString().padLeft(2, '0')}:${expectedLocal.minute.toString().padLeft(2, '0')}';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodoTaskTile(
              item: TodoItem(
                id: 1,
                title: 'Kumpul Laporan',
                description: '',
                createdAt: DateTime.now(),
                dueDate: utcDue,
                priority: TodoPriority.high,
                completed: false,
              ),
              onToggleCompleted: (_) {},
              onDelete: (_) {},
            ),
          ),
        ),
      );

      expect(find.textContaining(expectedHourMinute), findsOneWidget);
    });

    test('OfflineFirstTodoRepository preserves local time on toggle complete', () async {
      const serverIso = '2026-05-10T14:30:00+07:00';
      final expectedLocal = DateTime.parse(serverIso).toLocal();
      final expectedDate =
          '${expectedLocal.year.toString().padLeft(4, '0')}-${expectedLocal.month.toString().padLeft(2, '0')}-${expectedLocal.day.toString().padLeft(2, '0')}';
      final expectedTime =
          '${expectedLocal.hour.toString().padLeft(2, '0')}:${expectedLocal.minute.toString().padLeft(2, '0')}';

      final db = _MemoryTzDatabase();
      db.table('todo_local').add({
        'local_uuid': 'todo-uuid-1',
        'local_int_id': -10,
        'user_id': 1,
        'server_id': 42,
        'title': 'Review Materi',
        'description': '',
        'completed': 0,
        'due_at': serverIso,
        'priority': 'high',
        'server_version': 1,
        'sync_status': 'synced',
        'deleted_locally': 0,
        'created_at': '2026-05-10T01:00:00Z',
        'updated_at': '2026-05-10T01:00:00Z',
        'dirty_at': null,
      });

      final repo = OfflineFirstTodoRepository(
        userId: 1,
        syncService: SyncService(client: FakeHttpApiClient(), database: db),
        database: db,
      );

      final items = await repo.fetchAll();
      final item = items.single;
      expect(item.dueDate?.isUtc, isFalse);

      await repo.update(item.copyWith(completed: !item.completed));

      final outbox = db.table('sync_outbox').single;
      final payload = jsonDecode(outbox['payload_json']! as String) as Map<String, dynamic>;
      expect(payload['reminder_date'], expectedDate);
      expect(payload['reminder_time'], expectedTime);
    });

    test('ApiTodoRepository preserves local wall clock in round-trip', () async {
      const serverIso = '2026-05-10T14:30:00+07:00';
      final expectedLocal = DateTime.parse(serverIso).toLocal();
      final expectedDate =
          '${expectedLocal.year.toString().padLeft(4, '0')}-${expectedLocal.month.toString().padLeft(2, '0')}-${expectedLocal.day.toString().padLeft(2, '0')}';
      final expectedTime =
          '${expectedLocal.hour.toString().padLeft(2, '0')}:${expectedLocal.minute.toString().padLeft(2, '0')}';

      final client = FakeHttpApiClient()
        ..when(
          'GET',
          '/todolist',
          statusCode: 200,
          body: jsonEncode({
            'data': [
              {
                'id': 15,
                'nama_item': 'Quiz',
                'status': false,
                'reminder_enabled': true,
                'reminder_at': serverIso,
                'created_at': '2026-05-10T01:00:00Z',
              },
            ],
          }),
        )
        ..when(
          'PUT',
          '/todolist/15',
          statusCode: 200,
          body: jsonEncode({
            'data': {
              'id': 15,
              'nama_item': 'Quiz',
              'status': true,
              'reminder_enabled': true,
              'reminder_at': serverIso,
              'created_at': '2026-05-10T01:00:00Z',
            },
          }),
        );

      final repo = ApiTodoRepository(client: client);
      final items = await repo.fetchAll();
      expect(items.single.dueDate?.isUtc, isFalse);

      await repo.update(items.single.copyWith(completed: true));
      expect(client.requests.last.body?['reminder_date'], expectedDate);
      expect(client.requests.last.body?['reminder_time'], expectedTime);
    });
  });

  group('V-ACT-11 Jadwal timezone & scheduler', () {
    test('OfflineFirstJadwalRepository and JadwalSchedulerService normalize to local date', () async {
      const startIso = '2026-05-10T18:00:00+07:00';
      const endIso = '2026-05-10T19:00:00+07:00';
      final localStart = DateTime.parse(startIso).toLocal();
      final localEnd = DateTime.parse(endIso).toLocal();

      final db = _MemoryTzDatabase();
      db.table('jadwal_local').add({
        'local_uuid': 'jadwal-uuid-1',
        'local_int_id': -20,
        'user_id': 1,
        'server_id': 99,
        'title': 'Rapat Malam',
        'type': 'rapat',
        'start_at': startIso,
        'end_at': endIso,
        'location': 'Zoom',
        'notes': '',
        'completed': 0,
        'matkul_names_json': '[]',
        'primary_matkul_json': null,
        'matkul_previews_json': '[]',
        'server_version': 1,
        'sync_status': 'synced',
        'deleted_locally': 0,
        'created_at': '2026-05-10T01:00:00Z',
        'updated_at': '2026-05-10T01:00:00Z',
        'dirty_at': null,
      });

      final repo = OfflineFirstJadwalRepository(
        userId: 1,
        syncService: SyncService(client: FakeHttpApiClient(), database: db),
        database: db,
      );
      final rows = await repo.fetchAll();
      expect(rows.single.startAt.isUtc, isFalse);
      expect(rows.single.endAt.isUtc, isFalse);

      const scheduler = JadwalSchedulerService();
      final dayItems = scheduler.itemsForDate(
        allItems: rows,
        date: DateTime(localStart.year, localStart.month, localStart.day),
      );
      expect(dayItems, hasLength(1));

      final conflict = scheduler.hasConflict(
        allItems: rows,
        candidate: JadwalItem(
          id: 0,
          title: 'Bentrok',
          type: JadwalType.personal,
          startAt: localStart.add(const Duration(minutes: 15)),
          endAt: localEnd.add(const Duration(minutes: 15)),
          location: '',
          notes: '',
          completed: false,
        ),
      );
      expect(conflict, isTrue);
    });
  });

  group('V-ACT-10 Reminder models parse to local', () {
    test('ReminderListItem and UpcomingReminder convert ISO offsets to local', () {
      const iso = '2026-05-10T14:30:00+07:00';
      final item = ReminderListItem.fromJson({
        'id': 1,
        'title': 'Minum Obat',
        'target_type': 'todolist',
        'target_label': 'To-Do',
        'target_context': 'To-Do: Minum Obat',
        'destination': 'todo',
        'active': true,
        'scheduled_at': iso,
        'scheduled_label': 'Minggu, 10 Mei 2026 • 14:30',
      });
      final upcoming = UpcomingReminder.fromJson({
        'id': 1,
        'title': 'Minum Obat',
        'target_type': 'todolist',
        'scheduled_at': iso,
        'scheduled_label': 'Minggu, 10 Mei 2026 14:30',
        'relative_label': '1 jam lagi',
        'time_left_text': 'Sisa 1 jam',
        'seconds_left': 3600,
      });

      expect(item.scheduledAt?.isUtc, isFalse);
      expect(item.scheduledAt, DateTime.parse(iso).toLocal());
      expect(upcoming.scheduledAt?.isUtc, isFalse);
      expect(upcoming.scheduledAt, DateTime.parse(iso).toLocal());
    });
  });
}

class _MemoryTzDatabase implements Database {
  final Map<String, List<Map<String, Object?>>> _tables = {};

  List<Map<String, Object?>> table(String name) =>
      _tables.putIfAbsent(name, () => <Map<String, Object?>>[]);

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
  }) async {
    var rows = this.table(table).map((row) => Map<String, Object?>.from(row)).toList();
    if (where != null) {
      rows = rows.where((row) => _matches(row, where, whereArgs ?? const [])).toList();
    }
    if (limit != null && rows.length > limit) {
      rows = rows.take(limit).toList();
    }
    return rows;
  }

  bool _matches(Map<String, Object?> row, String where, List<Object?> args) {
    if (where == 'user_id = ? AND deleted_locally = 0') {
      return row['user_id'] == args[0] && row['deleted_locally'] == 0;
    }
    if (where == 'local_uuid = ?') {
      return row['local_uuid'] == args[0];
    }
    if (where == 'user_id = ? AND (server_id = ? OR local_int_id = ?)') {
      return row['user_id'] == args[0] &&
          (row['server_id'] == args[1] || row['local_int_id'] == args[2]);
    }
    if (where == 'user_id = ? AND entity_type = ? AND entity_local_uuid = ?') {
      return row['user_id'] == args[0] &&
          row['entity_type'] == args[1] &&
          row['entity_local_uuid'] == args[2];
    }
    return true;
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    this.table(table).add(Map<String, Object?>.from(values));
    return this.table(table).length;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    var count = 0;
    for (final row in this.table(table)) {
      if (where == null || _matches(row, where, whereArgs ?? const [])) {
        row.addAll(values);
        count++;
      }
    }
    return count;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final list = this.table(table);
    final before = list.length;
    if (where == null) {
      list.clear();
      return before;
    }
    list.removeWhere((row) => _matches(row, where, whereArgs ?? const []));
    return before - list.length;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) {
    return action(_MemoryTzTransaction(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryTzTransaction implements Transaction {
  _MemoryTzTransaction(this._db);
  final _MemoryTzDatabase _db;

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
  }) =>
      _db.query(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      );

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.insert(table, values);

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.update(table, values, where: where, whereArgs: whereArgs);

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) =>
      _db.delete(table, where: where, whereArgs: whereArgs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
