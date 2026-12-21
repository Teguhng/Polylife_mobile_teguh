import 'dart:async';
import 'dart:convert';

import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/sync/cache_first_list_loader.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_outbox_manager.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/sync/sync_uuid.dart';
import 'package:mobile_ver/core/utils/local_date_time.dart';
import 'package:sqflite/sqflite.dart';
import 'package:mobile_ver/features/jadwal/models/jadwal_item.dart';
import 'package:mobile_ver/features/jadwal/repositories/jadwal_repository.dart';

class OfflineFirstJadwalRepository
    implements JadwalRepository, SyncListCache<JadwalItem> {
  OfflineFirstJadwalRepository({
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
  Future<List<JadwalItem>> fetchAll() async {
    await synchronize();
    return readCached();
  }

  @override
  Future<void> synchronize() => _syncService.syncNow(userId);

  String? get lastSyncError => SyncService.lastPullError(userId);

  @override
  Future<List<JadwalItem>> readCached() async {
    if (userId <= 0) return const <JadwalItem>[];

    final db = await _database;
    final rows = await db.query(
      'jadwal_local',
      where: 'user_id = ? AND deleted_locally = 0',
      whereArgs: [userId],
      orderBy: 'start_at ASC, local_int_id ASC',
    );

    final items = rows.map(_fromRow).toList()
      ..sort((a, b) {
        final byStart = a.startAt.compareTo(b.startAt);
        if (byStart != 0) return byStart;
        return a.id.compareTo(b.id);
      });

    return items;
  }

  @override
  Future<JadwalItem> create(JadwalItem item) async {
    final localUuid = SyncUuid.v4();
    final localId = _localId(localUuid);
    final now = DateTime.now().toIso8601String();

    await (await _database).transaction((txn) async {
      await txn.insert('jadwal_local', {
        'local_uuid': localUuid,
        'local_int_id': localId,
        'user_id': userId,
        'server_id': null,
        'title': item.title.trim(),
        'type': _typeToApi(item.type),
        'start_at': toLocalWallClock(item.startAt).toIso8601String(),
        'end_at': toLocalWallClock(item.endAt).toIso8601String(),
        'location': item.location.trim(),
        'notes': item.notes.trim(),
        'completed': item.completed ? 1 : 0,
        'matkul_names_json': '[]',
        'primary_matkul_json': null,
        'matkul_previews_json': '[]',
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
        entityType: 'jadwal',
        entityLocalUuid: localUuid,
        entityServerId: null,
        currentSyncStatus: SyncStatus.pendingCreate.wireName,
        requestedAction: 'create',
        payload: _toPayload(item),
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
  Future<JadwalItem> update(JadwalItem item) async {
    final now = DateTime.now().toIso8601String();
    final payload = _toPayload(item);

    late String localUuid;
    int? serverId;
    late int serverVersion;
    late String nextStatus;

    await (await _database).transaction((txn) async {
      final row = await _findRowInTxn(txn, item);
      if (row == null) throw Exception('Jadwal lokal tidak ditemukan');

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
        'jadwal_local',
        {
          'title': item.title.trim(),
          'type': _typeToApi(item.type),
          'start_at': toLocalWallClock(item.startAt).toIso8601String(),
          'end_at': toLocalWallClock(item.endAt).toIso8601String(),
          'location': item.location.trim(),
          'notes': item.notes.trim(),
          'completed': item.completed ? 1 : 0,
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
        entityType: 'jadwal',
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
      if (row == null) return;
      found = true;

      final localUuid = row['local_uuid']?.toString() ?? '';
      final serverId = (row['server_id'] as num?)?.toInt();
      final serverVersion = (row['server_version'] as num?)?.toInt() ?? 0;
      final currentStatus =
          row['sync_status']?.toString() ?? SyncStatus.synced.wireName;

      final shouldHardDelete = await SyncOutboxManager.enqueueDelete(
        txn,
        userId: userId,
        entityType: 'jadwal',
        entityLocalUuid: localUuid,
        entityServerId: serverId,
        currentSyncStatus: currentStatus,
        baseServerVersion: serverVersion,
        now: now,
      );

      if (shouldHardDelete) {
        await txn.delete(
          'jadwal_local',
          where: 'user_id = ? AND local_uuid = ?',
          whereArgs: [userId, localUuid],
        );
      } else {
        await txn.update(
          'jadwal_local',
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
    JadwalItem item,
  ) async {
    if (item.localUuid.isNotEmpty) {
      final rows = await db.query(
        'jadwal_local',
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
      'jadwal_local',
      where: 'user_id = ? AND (server_id = ? OR local_int_id = ?)',
      whereArgs: [userId, id, id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  JadwalItem _fromRow(Map<String, Object?> row) {
    final localUuid = row['local_uuid']?.toString() ?? '';
    final serverId = (row['server_id'] as num?)?.toInt();
    final startAt =
        parseLocalDateTime(row['start_at']) ?? DateTime.now();
    var endAt =
        parseLocalDateTime(row['end_at']) ??
        startAt.add(const Duration(hours: 1));
    if (!endAt.isAfter(startAt)) {
      endAt = startAt.add(const Duration(hours: 1));
    }
    final matkulPreviews = _parseMatkulPreviews(row['matkul_previews_json']);
    final primaryMatkul =
        _parsePrimaryMatkul(row['primary_matkul_json']) ??
        (matkulPreviews.isNotEmpty ? matkulPreviews.first : null);

    return JadwalItem(
      id: serverId ?? _localId(localUuid),
      localUuid: localUuid,
      serverId: serverId,
      serverVersion: (row['server_version'] as num?)?.toInt() ?? 0,
      syncStatus: row['sync_status']?.toString() ?? SyncStatus.synced.wireName,
      title: row['title']?.toString() ?? '',
      type: _typeFromApi(row['type']?.toString() ?? ''),
      startAt: startAt,
      endAt: endAt,
      location: row['location']?.toString() ?? '',
      notes: row['notes']?.toString() ?? '',
      completed: row['completed'] == 1,
      matkulNames: _parseMatkulNames(row['matkul_names_json']),
      primaryMatkul: primaryMatkul,
      matkulPreviews: matkulPreviews,
    );
  }

  Map<String, dynamic> _toPayload(JadwalItem item) {
    return {
      'title': item.title.trim(),
      'type': _typeToApi(item.type),
      'start_at': toLocalWallClock(item.startAt).toIso8601String(),
      'end_at': toLocalWallClock(item.endAt).toIso8601String(),
      'location': item.location.trim(),
      'notes': item.notes.trim(),
      'completed': item.completed,
    };
  }

  String _typeToApi(JadwalType type) {
    switch (type) {
      case JadwalType.kuliah:
        return 'kuliah';
      case JadwalType.tugas:
        return 'tugas';
      case JadwalType.ujian:
        return 'ujian';
      case JadwalType.rapat:
        return 'rapat';
      case JadwalType.personal:
        return 'personal';
    }
  }

  JadwalType _typeFromApi(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'kuliah':
        return JadwalType.kuliah;
      case 'tugas':
        return JadwalType.tugas;
      case 'ujian':
        return JadwalType.ujian;
      case 'rapat':
        return JadwalType.rapat;
      default:
        return JadwalType.personal;
    }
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

  List<String> _parseMatkulNames(Object? value) {
    final decoded = _decodeJson(value);
    if (decoded is! List) return const <String>[];

    return decoded
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  JadwalMatkulPreview? _parsePrimaryMatkul(Object? value) {
    final decoded = _decodeJson(value);
    if (decoded is! Map) return null;

    return _parseMatkulPreview(Map<String, dynamic>.from(decoded));
  }

  List<JadwalMatkulPreview> _parseMatkulPreviews(Object? value) {
    final decoded = _decodeJson(value);
    if (decoded is! List) return const <JadwalMatkulPreview>[];

    return decoded
        .whereType<Map>()
        .map((row) => _parseMatkulPreview(Map<String, dynamic>.from(row)))
        .whereType<JadwalMatkulPreview>()
        .toList();
  }

  Object? _decodeJson(Object? value) {
    final raw = value?.toString() ?? '';
    if (raw.trim().isEmpty) return null;

    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  JadwalMatkulPreview? _parseMatkulPreview(Map<String, dynamic> mapped) {
    final name = (mapped['nama'] ?? '').toString().trim();
    if (name.isEmpty) return null;

    final rawScheduleDays = mapped['schedule_days'];
    final scheduleDays = rawScheduleDays is List
        ? rawScheduleDays
              .map((value) => value.toString().trim().toLowerCase())
              .where((value) => value.isNotEmpty)
              .toList()
        : const <String>[];

    final rawScheduleEntries = mapped['schedule_entries'];
    final scheduleEntries = rawScheduleEntries is List
        ? rawScheduleEntries.whereType<Map>().map((row) {
            final entry = Map<String, dynamic>.from(row);
            return JadwalMatkulScheduleEntry(
              hari: _nullableText(entry['hari']),
              jamMulai: _nullableText(entry['jam_mulai']),
              jamSelesai: _nullableText(entry['jam_selesai']),
              ruangan: _nullableText(entry['ruangan']),
              kelas: _nullableText(entry['kelas']),
            );
          }).toList()
        : const <JadwalMatkulScheduleEntry>[];

    return JadwalMatkulPreview(
      id: int.tryParse((mapped['id'] ?? '').toString()),
      name: name,
      kelas: _nullableText(mapped['kelas']),
      ruangan: _nullableText(mapped['ruangan']),
      timeLabel: _nullableText(mapped['time_label']),
      warnaLabel: _nullableText(mapped['warna_label']),
      scheduleDays: scheduleDays,
      scheduleEntries: scheduleEntries,
    );
  }

  String? _nullableText(Object? value) {
    final text = (value ?? '').toString().trim();
    return text.isEmpty ? null : text;
  }
}
