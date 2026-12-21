import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:mobile_ver/core/database/app_database.dart';
import 'package:mobile_ver/core/network/api_client.dart';
import 'package:mobile_ver/core/observability/app_error_reporter.dart';
import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_receipts.dart';
import 'package:mobile_ver/core/sync/sync_target.dart';
import 'package:mobile_ver/core/sync/sync_uuid.dart';
import 'package:sqflite/sqflite.dart';

typedef SyncAuthRequiredCallback =
    Future<void> Function(int userId, int statusCode, String message);

enum _BatchOutcome { progressed, halted }

class SyncService {
  const SyncService({
    HttpApiClient client = const StaticApiClientAdapter(),
    Database? database,
    SyncAuthRequiredCallback? onAuthRequired,
  }) : _client = client,
       _databaseOverride = database,
       _onAuthRequiredOverride = onAuthRequired;

  final HttpApiClient _client;
  final Database? _databaseOverride;
  final SyncAuthRequiredCallback? _onAuthRequiredOverride;

  static final Map<int, Future<void>> _pendingSyncs = {};
  static final Map<int, Future<void>> _refreshes = {};
  static final Map<int, String> _lastPullErrors = {};
  static final Set<String> _inFlightOperationIds = <String>{};
  static SyncAuthRequiredCallback? _globalAuthRequiredCallback;
  static Future<void> Function(int userId, Map<String, dynamic> reminder)?
  onTodoReminderChanged;
  static Future<void> Function(int userId)? onRemindersSynced;
  static final StreamController<int> _conflictEvents =
      StreamController<int>.broadcast();

  static Stream<int> get conflictEvents => _conflictEvents.stream;

  static void notifyConflictsChanged(int userId) {
    if (userId > 0 && !_conflictEvents.isClosed) {
      _conflictEvents.add(userId);
    }
  }

  static String? lastPullError(int userId) => _lastPullErrors[userId];

  static void clearPullError(int userId) {
    _lastPullErrors.remove(userId);
  }

  static const int _pushBatchSize = 25;
  static const int _maxDrainPasses = 8;
  static const int _pullPageSize = 200;
  static const int _maxPullPages = 100;
  static const String _pagePrefix = 'page1.';
  static const String _epoch = '1970-01-01T00:00:00Z';

  static void setOnAuthRequired(SyncAuthRequiredCallback? callback) {
    _globalAuthRequiredCallback = callback;
  }

  static bool isOperationInFlight(String operationId) =>
      _inFlightOperationIds.contains(operationId);

  Future<Database> get _database async =>
      _databaseOverride ?? await AppDatabase.instance.database;

  Future<void> syncNow(int userId) {
    final existing = _refreshes[userId];
    if (existing != null && identical(_pendingSyncs[userId], existing)) {
      return existing;
    }
    final refresh = _serialize(userId, () async {
      await _pushPending(userId);
      await _pullChanges(userId);
    });
    if (userId > 0) _refreshes[userId] = refresh;
    return refresh;
  }

  Future<void> pushPending(int userId) =>
      _serialize(userId, () => _pushPending(userId));

  Future<void> pullChanges(int userId) =>
      _serialize(userId, () => _pullChanges(userId));

  Future<void> recoverAuthRequiredOperations(int userId) async {
    if (userId <= 0) return;
    final db = await _database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'sync_outbox',
      {
        'status': 'pending',
        'locked_until': null,
        'error_message': null,
        'updated_at': now,
      },
      where: 'user_id = ? AND status = ?',
      whereArgs: [userId, SyncStatus.authRequired.wireName],
    );
  }

  Future<void> resolveConflictAcceptServer(
    int userId,
    String entityType,
    String localUuid,
  ) => _serialize(userId, () async {
    final table = _tableForEntity(entityType);
    if (table == null || localUuid.isEmpty) return;
    final db = await _database;
    final target = SyncTarget(userId, entityType, localUuid);
    final before = await target.outbox(db);
    if (!before.any((row) => row['status'] == SyncStatus.conflict.wireName)) {
      return;
    }

    final response = await _client.get(target.lookupPath);
    if (response.statusCode == 401 || response.statusCode == 403) {
      await _notifyAuthRequired(
        userId,
        response.statusCode,
        'Sesi berakhir. Silakan login kembali.',
      );
    }
    if (response.statusCode != 200) {
      throw const FormatException('Data konflik belum dapat diambil.');
    }
    final data = _decodeMap(response.body)['data'];
    final record = data is Map ? data['record'] : null;
    if (record is! Map<String, dynamic>) {
      throw const FormatException('Data konflik tidak lengkap.');
    }

    final alarms = <Map<String, dynamic>>[];
    await db.transaction((txn) async {
      // Local edits are independent of the network queue. Never discard an
      // edit committed after the user made the resolution decision.
      if (!await target.unchanged(txn, before)) return;
      final local = await target.localRow(txn, table);
      if (local == null ||
          local['sync_status'] != SyncStatus.conflict.wireName) {
        return;
      }
      if (!SyncReceipts.matchesRecord(
            record,
            entityType,
            localUuid,
            local['server_id'] as int?,
          ) ||
          _toInt(record['server_version']) < _toInt(local['server_version'])) {
        throw const FormatException(
          'Identitas atau versi konflik tidak sesuai.',
        );
      }

      await _applyServerRecord(
        txn,
        userId,
        entityType,
        record,
        force: true,
        onAlarmChanged: alarms.add,
      );
      await txn.delete(
        'sync_outbox',
        where: SyncTarget.outboxWhere,
        whereArgs: target.args,
      );
    });
    for (final alarm in alarms) {
      await onTodoReminderChanged?.call(userId, alarm);
    }
    if (entityType == 'reminder') {
      await onRemindersSynced?.call(userId);
    }
    notifyConflictsChanged(userId);
  });

  Future<void> resolveConflictKeepLocal(
    int userId,
    String entityType,
    String localUuid,
  ) => _serialize(userId, () async {
    final table = _tableForEntity(entityType);
    if (table == null || localUuid.isEmpty) return;
    final target = SyncTarget(userId, entityType, localUuid);
    final db = await _database;
    final changed = await db.transaction((txn) async {
      final local = await target.localRow(txn, table);
      if (local == null ||
          local['sync_status'] != SyncStatus.conflict.wireName) {
        return 0;
      }
      final latestVersion = _toInt(local['server_version']);
      if (latestVersion <= 0) {
        throw const FormatException('Versi konflik tidak tersedia.');
      }
      return txn.update(
        'sync_outbox',
        {
          'base_server_version': latestVersion,
          'status': 'pending',
          'locked_until': null,
          'error_message': null,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: '${SyncTarget.outboxWhere} AND status = ?',
        whereArgs: [...target.args, SyncStatus.conflict.wireName],
      );
    });
    if (changed > 0) {
      try {
        await _pushPending(userId);
      } finally {
        notifyConflictsChanged(userId);
      }
    }
  });

  Future<List<SyncConflictItem>> listConflicts(int userId) async {
    if (userId <= 0) return const [];
    final db = await _database;
    final outboxRows = await db.query(
      'sync_outbox',
      where: 'user_id = ? AND status = ?',
      whereArgs: [userId, SyncStatus.conflict.wireName],
      orderBy: 'updated_at DESC',
    );
    if (outboxRows.isEmpty) return const [];

    final items = <SyncConflictItem>[];
    for (final op in outboxRows) {
      final entityType = op['entity_type']?.toString() ?? '';
      final localUuid = op['entity_local_uuid']?.toString() ?? '';
      final table = _tableForEntity(entityType);
      if (table == null || localUuid.isEmpty) continue;

      final localRows = await db.query(
        table,
        where: 'user_id = ? AND local_uuid = ?',
        whereArgs: [userId, localUuid],
        limit: 1,
      );
      final local = localRows.firstOrNull;
      final summary = _summarizeLocalConflict(entityType, local);
      items.add(
        SyncConflictItem(
          operationId: op['operation_id']?.toString() ?? '',
          entityType: entityType,
          entityLocalUuid: localUuid,
          entityServerId: (op['entity_server_id'] as num?)?.toInt(),
          action: op['action']?.toString() ?? 'update',
          baseServerVersion: (op['base_server_version'] as num?)?.toInt(),
          serverVersion: math.max(
            _toInt(local?['server_version']),
            _toInt(op['base_server_version']),
          ),
          title: summary.title,
          subtitle: summary.subtitle,
          localDetail: summary.detail,
          errorMessage: op['error_message']?.toString(),
          updatedAt: op['updated_at']?.toString() ?? '',
          localHiddenPreview: summary.hiddenPreview,
        ),
      );
    }
    return items;
  }

  Future<String?> latestOutboxStatus(
    int userId,
    String entityType,
    String localUuid,
  ) async {
    if (userId <= 0 || localUuid.isEmpty) return null;
    final db = await _database;
    final rows = await db.query(
      'sync_outbox',
      columns: ['status'],
      where: SyncTarget.outboxWhere,
      whereArgs: [userId, entityType, localUuid],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    return rows.firstOrNull?['status']?.toString();
  }

  Future<SyncConflictServerSummary> fetchConflictServerSummary(
    int userId,
    String entityType,
    String localUuid, {
    bool hidePreview = false,
  }) async {
    final target = SyncTarget(userId, entityType, localUuid);
    final response = await _client.get(target.lookupPath);
    if (response.statusCode == 401 || response.statusCode == 403) {
      await _notifyAuthRequired(
        userId,
        response.statusCode,
        'Sesi berakhir. Silakan login kembali.',
      );
    }
    if (response.statusCode != 200) {
      throw const FormatException('Data server belum dapat dimuat.');
    }
    final data = _decodeMap(response.body)['data'];
    final record = data is Map ? data['record'] : null;
    if (record is! Map) {
      throw const FormatException('Data server tidak lengkap.');
    }
    final map = Map<String, dynamic>.from(record);
    final deleted =
        map['purged'] == true ||
        (map['deleted_at']?.toString() ?? '').isNotEmpty;
    final serverVersion = _toInt(map['server_version']);
    final updatedAt = map['updated_at']?.toString() ?? '';

    if (deleted) {
      return SyncConflictServerSummary(
        title: map['purged'] == true
            ? 'Dihapus permanen di server'
            : 'Dihapus di server',
        detail: 'Versi terbaru sudah tidak tersedia di daftar aktif.',
        serverVersion: serverVersion,
        deleted: true,
        updatedAt: updatedAt,
      );
    }

    switch (entityType) {
      case 'catatan':
        final showPreview = !hidePreview && _toBool(map['show_preview']);
        final judul = map['judul']?.toString().trim() ?? '';
        final inTrash = _toBool(map['status_sampah']);
        final tanggal = map['tanggal']?.toString() ?? '';
        final parts = <String>[
          if (tanggal.isNotEmpty) tanggal,
          if (inTrash) 'Di sampah' else 'Aktif',
          if (!showPreview) 'Pratinjau disembunyikan',
        ];
        return SyncConflictServerSummary(
          title: judul.isEmpty ? 'Catatan tanpa judul' : judul,
          detail: parts.join(' · '),
          serverVersion: serverVersion,
          deleted: false,
          hiddenPreview: !showPreview,
          updatedAt: updatedAt,
        );
      case 'keuangan':
        final deskripsi = map['deskripsi']?.toString().trim() ?? '';
        final kategori = map['kategori']?.toString().trim() ?? '';
        final jenis = map['jenis']?.toString() ?? '';
        final nominal = _toDouble(map['nominal']).toStringAsFixed(0);
        final tanggal = map['tanggal']?.toString() ?? '';
        return SyncConflictServerSummary(
          title: deskripsi.isNotEmpty
              ? deskripsi
              : (kategori.isNotEmpty ? kategori : 'Transaksi'),
          detail: '$jenis · Rp $nominal${tanggal.isNotEmpty ? ' · $tanggal' : ''}',
          serverVersion: serverVersion,
          deleted: false,
          updatedAt: updatedAt,
        );
      case 'todolist':
        final done = _toBool(map['status']);
        final reminderAt = map['reminder_at']?.toString() ?? '';
        return SyncConflictServerSummary(
          title: (map['nama_item']?.toString().trim().isNotEmpty == true)
              ? map['nama_item'].toString().trim()
              : 'To-Do',
          detail: '${done ? 'Selesai' : 'Aktif'}${reminderAt.isNotEmpty ? ' · $reminderAt' : ''}',
          serverVersion: serverVersion,
          deleted: false,
          updatedAt: updatedAt,
        );
      case 'jadwal':
        final startAt = map['start_at']?.toString() ?? '';
        final location = map['location']?.toString().trim() ?? '';
        return SyncConflictServerSummary(
          title: (map['title']?.toString().trim().isNotEmpty == true)
              ? map['title'].toString().trim()
              : 'Jadwal',
          detail: [
            if (startAt.isNotEmpty) startAt,
            if (location.isNotEmpty) location,
          ].join(' · '),
          serverVersion: serverVersion,
          deleted: false,
          updatedAt: updatedAt,
        );
      case 'reminder':
        final active = _toBool(map['active']);
        final scheduled = map['scheduled_label']?.toString().isNotEmpty == true
            ? map['scheduled_label'].toString()
            : (map['scheduled_at']?.toString() ?? '');
        return SyncConflictServerSummary(
          title: (map['title']?.toString().trim().isNotEmpty == true)
              ? map['title'].toString().trim()
              : 'Pengingat',
          detail: '${active ? 'Aktif' : 'Nonaktif'}${scheduled.isNotEmpty ? ' · $scheduled' : ''}',
          serverVersion: serverVersion,
          deleted: false,
          updatedAt: updatedAt,
        );
      default:
        return SyncConflictServerSummary(
          title: 'Versi server',
          detail: updatedAt,
          serverVersion: serverVersion,
          deleted: false,
          updatedAt: updatedAt,
        );
    }
  }

  ({String title, String subtitle, String detail, bool hiddenPreview})
  _summarizeLocalConflict(String entityType, Map<String, Object?>? local) {
    if (local == null) {
      return (
        title: 'Item lokal',
        subtitle: 'Data lokal tidak ditemukan',
        detail: '',
        hiddenPreview: false,
      );
    }
    switch (entityType) {
      case 'catatan':
        final judul = local['judul']?.toString().trim() ?? '';
        final tanggal = local['tanggal']?.toString() ?? '';
        final inTrash = local['status_sampah'] == 1;
        final showPreview = local['show_preview'] == 1;
        final parts = <String>[
          if (tanggal.isNotEmpty) tanggal,
          if (inTrash) 'Di sampah' else 'Aktif',
          if (!showPreview) 'Pratinjau disembunyikan',
        ];
        return (
          title: judul.isEmpty ? 'Catatan tanpa judul' : judul,
          subtitle: tanggal.isNotEmpty ? tanggal : 'Catatan',
          detail: parts.join(' · '),
          hiddenPreview: !showPreview,
        );
      case 'keuangan':
        final deskripsi = local['deskripsi']?.toString().trim() ?? '';
        final kategori = local['kategori']?.toString().trim() ?? '';
        final jenis = local['jenis']?.toString() ?? '';
        final nominal = _toDouble(local['nominal']).toStringAsFixed(0);
        final tanggal = local['tanggal']?.toString() ?? '';
        return (
          title: deskripsi.isNotEmpty
              ? deskripsi
              : (kategori.isNotEmpty ? kategori : 'Transaksi'),
          subtitle: '$jenis · Rp $nominal',
          detail: '$jenis · Rp $nominal${tanggal.isNotEmpty ? ' · $tanggal' : ''}',
          hiddenPreview: false,
        );
      case 'todolist':
        final title = local['title']?.toString().trim() ?? '';
        final done = local['completed'] == 1;
        final dueAt = local['due_at']?.toString() ?? '';
        return (
          title: title.isNotEmpty ? title : 'To-Do',
          subtitle: done ? 'Selesai' : 'Aktif',
          detail: '${done ? 'Selesai' : 'Aktif'}${dueAt.isNotEmpty ? ' · $dueAt' : ''}',
          hiddenPreview: false,
        );
      case 'jadwal':
        final title = local['title']?.toString().trim() ?? '';
        final startAt = local['start_at']?.toString() ?? '';
        final location = local['location']?.toString().trim() ?? '';
        return (
          title: title.isNotEmpty ? title : 'Jadwal',
          subtitle: startAt.isNotEmpty ? startAt : 'Jadwal',
          detail: [
            if (startAt.isNotEmpty) startAt,
            if (location.isNotEmpty) location,
          ].join(' · '),
          hiddenPreview: false,
        );
      case 'reminder':
        final title = local['title']?.toString().trim() ?? '';
        final active = local['active'] == 1;
        final label = local['scheduled_label']?.toString() ?? '';
        final scheduled = label.isNotEmpty
            ? label
            : (local['scheduled_at']?.toString() ?? '');
        return (
          title: title.isNotEmpty ? title : 'Pengingat',
          subtitle: scheduled.isNotEmpty ? scheduled : 'Pengingat',
          detail: '${active ? 'Aktif' : 'Nonaktif'}${scheduled.isNotEmpty ? ' · $scheduled' : ''}',
          hiddenPreview: false,
        );
      default:
        return (
          title: 'Item lokal',
          subtitle: entityType,
          detail: '',
          hiddenPreview: false,
        );
    }
  }

  Future<void> _serialize(int userId, Future<void> Function() action) {
    if (userId <= 0) return Future<void>.value();
    final previous = _pendingSyncs[userId] ?? Future<void>.value();
    late final Future<void> next;
    next = previous
        .then(
          (_) => action(),
          onError: (Object error, StackTrace stack) => action(),
        )
        .whenComplete(() {
          if (identical(_pendingSyncs[userId], next)) {
            _pendingSyncs.remove(userId);
          }
          if (identical(_refreshes[userId], next)) {
            _refreshes.remove(userId);
          }
        });
    _pendingSyncs[userId] = next;
    return next;
  }

  Future<void> _pushPending(int userId) async {
    final db = await _database;

    for (var pass = 0; pass < _maxDrainPasses; pass++) {
      final rows = await db.query(
        'sync_outbox',
        where: 'user_id = ? AND status IN (?, ?)',
        whereArgs: [userId, 'pending', 'failed'],
        orderBy: 'created_at ASC',
      );

      if (rows.isEmpty) {
        return;
      }

      final pendingOpIds = rows
          .map((row) => row['operation_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();

      final now = DateTime.now();
      final eligible = <Map<String, Object?>>[];
      final seenEntities = <String>{};

      for (final row in rows) {
        final opId = row['operation_id']?.toString() ?? '';
        if (opId.isEmpty) continue;

        final dependsOn = row['depends_on_operation_id']?.toString() ?? '';
        if (dependsOn.isNotEmpty &&
            (pendingOpIds.contains(dependsOn) ||
                _inFlightOperationIds.contains(dependsOn) ||
                (await db.query(
                  'sync_outbox',
                  where: 'operation_id = ?',
                  whereArgs: [dependsOn],
                  limit: 1,
                )).isNotEmpty)) {
          continue;
        }

        final lockedUntilRaw = row['locked_until']?.toString() ?? '';
        if (lockedUntilRaw.isNotEmpty) {
          final lockedUntil = DateTime.tryParse(lockedUntilRaw);
          if (lockedUntil != null && lockedUntil.isAfter(now)) {
            continue;
          }
        }

        final entityKey =
            '${row['entity_type'] ?? ''}:${row['entity_local_uuid'] ?? opId}';
        if (!seenEntities.add(entityKey)) {
          continue;
        }

        eligible.add(row);
      }

      if (eligible.isEmpty) {
        return;
      }

      var madeProgress = false;
      var halted = false;

      for (var offset = 0; offset < eligible.length; offset += _pushBatchSize) {
        final end = offset + _pushBatchSize < eligible.length
            ? offset + _pushBatchSize
            : eligible.length;
        final result = await _pushBatch(userId, eligible.sublist(offset, end));
        if (result == _BatchOutcome.halted) {
          halted = true;
          break;
        }
        madeProgress = true;
      }

      if (halted || !madeProgress) {
        return;
      }

      // Continue only if remaining outbox rows (e.g. second op on same entity) exist.
      final remaining = await db.query(
        'sync_outbox',
        where: 'user_id = ? AND status IN (?, ?)',
        whereArgs: [userId, 'pending', 'failed'],
        limit: 1,
      );
      if (remaining.isEmpty) {
        return;
      }
    }
  }

  Future<_BatchOutcome> _pushBatch(
    int userId,
    List<Map<String, Object?>> candidates,
  ) async {
    final operations = <SyncOutboxOperation>[];
    final rowByOpId = <String, Map<String, Object?>>{};

    for (final row in candidates) {
      final operation = await _outboxFromRow(row);
      if (operation == null) {
        await _handleUnreadableOutboxRow(userId, row);
        continue;
      }
      operations.add(operation);
      rowByOpId[operation.operationId] = row;
    }

    // Persist the first attempt before I/O, including updates. A restart
    // must not make a committed write look safe to coalesce.
    final firstSends = operations.where((op) => op.attemptCount == 0);
    if (firstSends.isNotEmpty) {
      final superseded = <String>{};
      await (await _database).transaction((txn) async {
        for (final op in firstSends) {
          final changed = await txn.update(
            'sync_outbox',
            {'attempt_count': 1},
            where: 'operation_id = ?',
            whereArgs: [op.operationId],
          );
          if (changed == 0) superseded.add(op.operationId);
        }
      });
      operations.removeWhere((op) => superseded.contains(op.operationId));
    }

    if (operations.isEmpty) {
      return _BatchOutcome.progressed;
    }

    final batchOpIds = operations.map((op) => op.operationId).toList();
    // Validation errors refer to the indices of the transmitted operations.
    final rows = [for (final id in batchOpIds) rowByOpId[id]!];
    _inFlightOperationIds.addAll(batchOpIds);

    try {
      final response = await _client.post('/sync/push', {
        'operations': operations.map((item) => item.toApiPayload()).toList(),
      });

      if (response.statusCode == 401 || response.statusCode == 403) {
        await _markRowsAuthRequired(rows, 'Sesi perlu login ulang.');
        await _notifyAuthRequired(
          userId,
          response.statusCode,
          'Sesi berakhir. Silakan login kembali.',
        );
        return _BatchOutcome.halted;
      }

      if (response.statusCode == 422) {
        return await _handle422Batch(userId, rows, operations, response.body);
      }

      if (response.statusCode != 200) {
        await _markRowsFailedWithBackoff(
          rows,
          SyncStatus.failed.wireName,
          'Server menolak sinkronisasi.',
        );
        return _BatchOutcome.halted;
      }

      final decoded = _decodeMap(response.body);
      final rawOps = decoded['data'] is Map
          ? decoded['data']['operations']
          : null;
      final receipts = SyncReceipts(rawOps);

      var sawConflict = false;
      await (await _database).transaction((txn) async {
        for (final op in operations) {
          final operationId = op.operationId;
          final result = receipts.forOperation(op);
          if (result == null) {
            await _markOperationInTransaction(
              txn,
              operationId,
              SyncStatus.failed.wireName,
              'Konfirmasi operasi sinkronisasi tidak lengkap.',
              currentAttempts: op.attemptCount,
              applyBackoff: true,
            );
            continue;
          }

          final sentAction = op.action;
          final sentEntityType = op.entityType;
          final sentLocalUuid = op.entityLocalUuid;
          final currentAttempts = op.attemptCount;

          final status = result['status']?.toString() ?? 'failed';
          if (status == 'synced') {
            await _handleSyncedOperationResult(
              txn,
              userId: userId,
              operationId: operationId,
              entityType: sentEntityType,
              sentLocalUuid: sentLocalUuid,
              sentAction: sentAction,
              result: result,
            );
          } else if (status == 'conflict') {
            sawConflict = true;
            await _handleConflictOperationResult(
              txn,
              userId: userId,
              operationId: operationId,
              entityType: sentEntityType,
              sentLocalUuid: sentLocalUuid,
              sentAction: sentAction,
              currentAttempts: currentAttempts,
              result: result,
            );
          } else if (status == 'not_found') {
            if (sentAction == 'delete' || sentAction == 'purge') {
              await _finishMissingDelete(txn, op);
            } else {
              await _markOperationInTransaction(
                txn,
                operationId,
                SyncStatus.rejected.wireName,
                _extractErrorMessage(result, 'Record target tidak ditemukan.'),
                currentAttempts: currentAttempts,
                applyBackoff: false,
              );
            }
          } else {
            final retryable = result['retryable'] != false;
            if (!retryable) {
              await _rejectOperation(
                txn,
                op,
                _extractErrorMessage(result, 'Sync ditolak server.'),
              );
            } else {
              await _markOperationInTransaction(
                txn,
                operationId,
                SyncStatus.failed.wireName,
                _extractErrorMessage(result, 'Sync gagal.'),
                currentAttempts: currentAttempts,
                applyBackoff: true,
              );
            }
          }
        }
      });
      if (sawConflict) {
        notifyConflictsChanged(userId);
      }
      return _BatchOutcome.progressed;
    } catch (_) {
      await _markRowsFailedWithBackoff(
        rows,
        SyncStatus.failed.wireName,
        'Koneksi belum tersedia.',
      );
      return _BatchOutcome.halted;
    } finally {
      _inFlightOperationIds.removeAll(batchOpIds);
    }
  }

  Future<void> _finishMissingDelete(
    Transaction txn,
    SyncOutboxOperation op,
  ) async {
    final removed = await txn.delete(
      'sync_outbox',
      where: 'operation_id = ?',
      whereArgs: [op.operationId],
    );
    final table = _tableForEntity(op.entityType);
    if (removed == 0 || table == null) return;
    // A later mutation can have committed while the delete was in flight.
    final remaining = await txn.query(
      'sync_outbox',
      where: 'user_id = ? AND entity_type = ? AND entity_local_uuid = ?',
      whereArgs: [op.userId, op.entityType, op.entityLocalUuid],
      limit: 1,
    );
    if (remaining.isNotEmpty) return;
    await txn.delete(
      table,
      where:
          'user_id = ? AND local_uuid = ? AND sync_status = ? AND deleted_locally = 1',
      whereArgs: [
        op.userId,
        op.entityLocalUuid,
        SyncStatus.pendingDelete.wireName,
      ],
    );
  }

  Future<_BatchOutcome> _handle422Batch(
    int userId,
    List<Map<String, Object?>> rows,
    List<SyncOutboxOperation> operations,
    String responseBody,
  ) async {
    final decoded = _decodeMap(responseBody);
    final errors = decoded['errors'];
    final offendingIndices = <int>{};

    if (errors is Map) {
      final pattern = RegExp(r'^operations\.(\d+)(?:\.|$)');
      for (final key in errors.keys) {
        final match = pattern.firstMatch(key.toString());
        if (match != null) {
          final index = int.tryParse(match.group(1)!);
          if (index != null && index >= 0 && index < operations.length) {
            offendingIndices.add(index);
          }
        }
      }
    }

    if (operations.length == 1) offendingIndices.add(0);
    if (offendingIndices.isNotEmpty) {
      final message = _messageFrom422(decoded);
      await (await _database).transaction((txn) async {
        for (final index in offendingIndices) {
          await _rejectOperation(txn, operations[index], message);
        }
      });
      final goodRows = [
        for (var i = 0; i < rows.length; i++)
          if (!offendingIndices.contains(i)) rows[i],
      ];
      if (goodRows.isEmpty) {
        return _BatchOutcome.progressed;
      }
      return _pushBatch(userId, goodRows);
    }

    // Bisect batch when 422 errors do not carry per-index keys.
    final mid = rows.length ~/ 2;
    final leftOutcome = await _pushBatch(userId, rows.sublist(0, mid));
    if (leftOutcome == _BatchOutcome.halted) {
      return _BatchOutcome.halted;
    }
    return _pushBatch(userId, rows.sublist(mid));
  }

  Future<void> _handleSyncedOperationResult(
    Transaction txn, {
    required int userId,
    required String operationId,
    required String entityType,
    required String sentLocalUuid,
    required String sentAction,
    required Map<String, dynamic> result,
  }) async {
    final deletedCount = await txn.delete(
      'sync_outbox',
      where: 'operation_id = ?',
      whereArgs: [operationId],
    );

    final record = result['record'] as Map<String, dynamic>;
    final target = SyncTarget(userId, entityType, sentLocalUuid);
    final remainingOutbox = await target.outbox(txn);
    final serverId = record['id'] as int;
    final serverVersion = record['server_version'] as int;

    if (deletedCount > 0 && remainingOutbox.isEmpty) {
      // Older Flutter versions queued a generic delete for "hapus permanen".
      // Replay that exact operation first; its soft-delete receipt supplies
      // the version for a separate, idempotent purge.
      if (entityType == 'catatan' &&
          sentAction == 'delete' &&
          record['purged'] != true) {
        final local = await target.localRow(txn, 'catatan_local');
        if (local?['sync_status'] == SyncStatus.pendingDelete.wireName &&
            local?['deleted_locally'] == 1) {
          await enqueue(
            txn,
            operationId: SyncUuid.v4(),
            userId: userId,
            entityType: entityType,
            entityLocalUuid: sentLocalUuid,
            entityServerId: serverId,
            action: 'purge',
            payload: const {},
            baseServerVersion: serverVersion,
          );
          return;
        }
      }
      await _applyServerRecord(txn, userId, entityType, record, force: true);
      return;
    }

    // A newer local edit won while this operation was in flight.
    final resolvedLocalUuid = sentLocalUuid;

    final table = _tableForEntity(entityType);
    List<Map<String, Object?>> localRows = const <Map<String, Object?>>[];
    if (table != null && resolvedLocalUuid.isNotEmpty) {
      localRows = await txn.query(
        table,
        where: 'user_id = ? AND local_uuid = ?',
        whereArgs: [userId, resolvedLocalUuid],
        limit: 1,
      );
      if (localRows.isNotEmpty && serverId > 0) {
        await txn.update(
          table,
          {'server_id': serverId, 'server_version': serverVersion},
          where: 'user_id = ? AND local_uuid = ?',
          whereArgs: [userId, resolvedLocalUuid],
        );
      }
    }

    if (remainingOutbox.isNotEmpty && serverId > 0) {
      for (final op in remainingOutbox) {
        final nextOpId = op['operation_id']?.toString() ?? '';
        if (nextOpId.isEmpty) continue;
        await txn.update(
          'sync_outbox',
          {
            'entity_server_id': serverId,
            'base_server_version': serverVersion,
            'depends_on_operation_id': null,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'operation_id = ?',
          whereArgs: [nextOpId],
        );
      }
      return;
    }

    if (localRows.isEmpty &&
        deletedCount == 0 &&
        sentAction == 'create' &&
        remainingOutbox.isEmpty &&
        serverId > 0 &&
        resolvedLocalUuid.isNotEmpty) {
      final now = DateTime.now().toIso8601String();
      await txn.insert('sync_outbox', {
        'operation_id': SyncUuid.v4(),
        'user_id': userId,
        'entity_type': entityType,
        'entity_local_uuid': resolvedLocalUuid,
        'entity_server_id': serverId,
        'action': entityType == 'catatan' ? 'purge' : 'delete',
        'payload_json': '{}',
        'base_server_version': serverVersion,
        'depends_on_operation_id': null,
        'status': 'pending',
        'attempt_count': 0,
        'schema_version': 1,
        'created_at': now,
        'updated_at': now,
        'locked_until': null,
        'error_message': null,
      });
    }
  }

  Future<void> _handleConflictOperationResult(
    Transaction txn, {
    required int userId,
    required String operationId,
    required String entityType,
    required String sentLocalUuid,
    required String sentAction,
    required int currentAttempts,
    required Map<String, dynamic> result,
  }) async {
    final rawServerRecord = result['server_record'];
    final serverRecord = rawServerRecord is Map
        ? Map<String, dynamic>.from(rawServerRecord)
        : null;
    final serverDeleted =
        (serverRecord?['deleted_at']?.toString() ?? '').isNotEmpty;

    if (sentAction == 'delete' && serverDeleted && serverRecord != null) {
      await txn.delete(
        'sync_outbox',
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
      await _applyServerRecord(
        txn,
        userId,
        entityType,
        serverRecord,
        force: true,
      );
      return;
    }

    await _markOperationInTransaction(
      txn,
      operationId,
      SyncStatus.conflict.wireName,
      _extractErrorMessage(result, 'Konflik data.'),
      currentAttempts: currentAttempts,
      applyBackoff: false,
    );

    final table = _tableForEntity(entityType);
    final localUuid = result['client_uuid']?.toString().isNotEmpty == true
        ? result['client_uuid'].toString()
        : sentLocalUuid;
    if (table == null || localUuid.isEmpty) {
      return;
    }

    final latestVersion = _toInt(
      result['server_version'] ?? serverRecord?['server_version'],
    );
    final updates = <String, Object?>{
      'sync_status': SyncStatus.conflict.wireName,
      if (entityType == 'catatan' && sentAction == 'purge')
        'deleted_locally': 0,
    };
    if (latestVersion > 0) {
      updates['server_version'] = latestVersion;
    }
    await txn.update(
      table,
      updates,
      where: 'user_id = ? AND local_uuid = ?',
      whereArgs: [userId, localUuid],
    );
  }

  Future<void> _rejectOperation(
    Transaction txn,
    SyncOutboxOperation op,
    String message,
  ) async {
    final target = SyncTarget(op.userId, op.entityType, op.entityLocalUuid);
    final pending = await target.outbox(txn);
    final next = pending
        .where(
          (row) =>
              row['depends_on_operation_id'] == op.operationId &&
              row['status'] == 'pending' &&
              row['attempt_count'] == 0,
        )
        .firstOrNull;
    if (next == null || (op.action != 'create' && op.action != 'update')) {
      await _markOperationInTransaction(
        txn,
        op.operationId,
        SyncStatus.rejected.wireName,
        message,
        currentAttempts: op.attemptCount,
        applyBackoff: false,
      );
      if (op.entityType == 'catatan' && op.action == 'purge' && next == null) {
        // A definitive refusal must leave a visible note that can be retried.
        await txn.update(
          'catatan_local',
          {'deleted_locally': 0, 'sync_status': SyncStatus.rejected.wireName},
          where: 'user_id = ? AND local_uuid = ? AND sync_status = ?',
          whereArgs: [
            op.userId,
            op.entityLocalUuid,
            SyncStatus.pendingDelete.wireName,
          ],
        );
      }
      return;
    }

    // Only a definitive rejection allows a newer, unsent snapshot to replace
    // its predecessor. An update still targets the original server version.
    await txn.delete(
      'sync_outbox',
      where: 'operation_id = ?',
      whereArgs: [op.operationId],
    );
    await txn.update(
      'sync_outbox',
      {
        if (op.action == 'create') ...{
          if (next['action'] == 'update') 'action': 'create',
          'base_server_version': null,
        },
        'depends_on_operation_id': null,
        'locked_until': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'operation_id = ?',
      whereArgs: [next['operation_id']],
    );
  }

  Future<void> _pullChanges(int userId) async {
    var stage = 'cursor';
    if (userId > 0) _lastPullErrors.remove(userId);
    try {
      final db = await _database;
      final start = await _readCursor(db, userId);
      var cursor = start;
      var legacy = false;
      final seen = {start};
      for (var page = 0; page < _maxPullPages; page++) {
        stage = 'network';
        final limit = legacy ? '' : '&limit=$_pullPageSize';
        final response = await _client.get(
          '/sync/pull?cursor=${Uri.encodeQueryComponent(cursor)}&replay_boundary=1$limit',
        );
        if (response.statusCode == 401 || response.statusCode == 403) {
          stage = 'auth';
          if (userId > 0) _lastPullErrors[userId] = stage;
          await _notifyAuthRequired(
            userId,
            response.statusCode,
            'Sesi berakhir. Silakan login kembali.',
          );
          return;
        }
        if (response.statusCode != 200) {
          if (userId > 0) _lastPullErrors[userId] = 'http_${response.statusCode}';
          AppErrorReporter.recordError('sync.pull.http', response.statusCode);
          return;
        }

        stage = 'decode';
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final data = decoded['data'] as Map<String, dynamic>;
        final entities = data['entities'] as Map<String, dynamic>;
        final more = data['has_more'] as bool? ?? false;
        final next = data['cursor'] as String;
        final timestamp = DateTime.tryParse(next) != null;
        // Older servers truncate at a second, which cannot identify the next
        // row. Discard that partial response and replay the original range once.
        if (more && timestamp && !legacy) {
          legacy = true;
          cursor = start.startsWith(_pagePrefix) ? _epoch : start;
          continue;
        }
        final valid = more
            ? !legacy &&
                  next.startsWith(_pagePrefix) &&
                  next.length > _pagePrefix.length &&
                  seen.add(next)
            : timestamp;
        if (!valid) {
          if (userId > 0) _lastPullErrors[userId] = 'cursor';
          AppErrorReporter.recordError('sync.pull.cursor', 'Invalid cursor');
          return;
        }

        stage = 'commit';
        final commit = await _commitPage(db, userId, entities, next);
        stage = 'alarm';
        for (final reminder in commit.alarms) {
          await onTodoReminderChanged?.call(userId, reminder);
        }
        if (commit.remindersChanged) {
          await onRemindersSynced?.call(userId);
        }
        if (!more) return;
        cursor = next;
      }
      // The next refresh will continue at the last committed page.
      if (userId > 0) _lastPullErrors[userId] = 'cursor';
      AppErrorReporter.recordError('sync.pull.cursor', 'Page budget reached');
    } catch (error) {
      // Refresh is best-effort for offline readers. Do not log response text,
      // SQL, cursor values or user data embedded in an exception.
      if (userId > 0) _lastPullErrors[userId] = stage;
      AppErrorReporter.recordError('sync.pull.$stage', error.runtimeType);
    }
  }

  Future<({List<Map<String, dynamic>> alarms, bool remindersChanged})> _commitPage(
    Database db,
    int userId,
    Map<String, dynamic> entities,
    String cursor,
  ) {
    return db.transaction((txn) async {
      final changedAlarms = <Map<String, dynamic>>[];
      var remindersChanged = false;
      for (final entry in entities.entries) {
        if (_tableForEntity(entry.key) == null) continue;
        final list = entry.value as List;
        if (entry.key == 'reminder' && list.isNotEmpty) {
          remindersChanged = true;
        }
        for (final record in list) {
          if (record is! Map<String, dynamic> ||
              (record['sync_uuid'] as String?)?.isNotEmpty != true) {
            throw const FormatException('Missing sync record identity');
          }
          await _applyServerRecord(
            txn,
            userId,
            entry.key,
            record,
            onAlarmChanged: changedAlarms.add,
          );
        }
      }
      await txn.insert('sync_metadata', {
        'key': syncCursorKey(userId),
        'value': cursor,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return (alarms: changedAlarms, remindersChanged: remindersChanged);
    });
  }

  Future<void> _handleUnreadableOutboxRow(
    int userId,
    Map<String, Object?> row,
  ) async {
    final opId = row['operation_id']?.toString() ?? '';
    final entityType = row['entity_type']?.toString() ?? '';
    final localUuid = row['entity_local_uuid']?.toString() ?? '';
    final action = row['action']?.toString() ?? '';
    AppErrorReporter.recordError(
      'sync.push.decrypt',
      entityType.isEmpty ? 'unknown' : entityType,
    );
    if (opId.isEmpty) {
      return;
    }

    final db = await _database;
    final op = SyncOutboxOperation(
      operationId: opId,
      userId: userId,
      entityType: entityType,
      entityLocalUuid: localUuid,
      entityServerId: (row['entity_server_id'] as num?)?.toInt(),
      action: action,
      payload: const <String, dynamic>{},
      baseServerVersion: (row['base_server_version'] as num?)?.toInt(),
      status: row['status']?.toString() ?? 'pending',
      attemptCount: _toInt(row['attempt_count']),
    );

    await db.transaction((txn) async {
      await _rejectOperation(
        txn,
        op,
        'Cache lokal terenkripsi tidak bisa dibuka.',
      );
      if (entityType == 'catatan' && localUuid.isNotEmpty) {
        final remaining = await SyncTarget(
          userId,
          entityType,
          localUuid,
        ).outbox(txn);
        final hasQueued = remaining.any(
          (row) => row['status'] == 'pending' || row['status'] == 'failed',
        );
        if (!hasQueued) {
          await txn.update(
            'catatan_local',
            {'sync_status': SyncStatus.rejected.wireName},
            where: 'user_id = ? AND local_uuid = ?',
            whereArgs: [userId, localUuid],
          );
        }
      }
    });
  }

  static Future<void> enqueue(
    Transaction txn, {
    required String operationId,
    required int userId,
    required String entityType,
    required String entityLocalUuid,
    required int? entityServerId,
    required String action,
    required Map<String, dynamic> payload,
    required int? baseServerVersion,
  }) async {
    final now = DateTime.now().toIso8601String();
    final payloadJson = entityType == 'catatan'
        ? await LocalDataCrypto.encryptString(userId, jsonEncode(payload))
        : jsonEncode(payload);

    await txn.insert('sync_outbox', {
      'operation_id': operationId,
      'user_id': userId,
      'entity_type': entityType,
      'entity_local_uuid': entityLocalUuid,
      'entity_server_id': entityServerId,
      'action': action,
      'payload_json': payloadJson,
      'base_server_version':
          (baseServerVersion != null && baseServerVersion > 0)
          ? baseServerVersion
          : null,
      'status': 'pending',
      'attempt_count': 0,
      'schema_version': 1,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> _notifyAuthRequired(
    int userId,
    int statusCode,
    String message,
  ) async {
    final callback = _onAuthRequiredOverride ?? _globalAuthRequiredCallback;
    if (callback != null) {
      await callback(userId, statusCode, message);
    }
  }

  Future<String> _readCursor(Database db, int userId) async {
    final rows = await db.query(
      'sync_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [syncCursorKey(userId)],
      limit: 1,
    );

    if (rows.isEmpty) {
      return _epoch;
    }

    return rows.first['value']?.toString() ?? _epoch;
  }

  Future<void> _markRowsAuthRequired(
    List<Map<String, Object?>> rows,
    String message,
  ) async {
    final db = await _database;
    final now = DateTime.now().toIso8601String();
    final ids = rows
        .map((row) => row['operation_id']?.toString())
        .whereType<String>()
        .toList();
    if (ids.isEmpty) {
      return;
    }

    await db.update(
      'sync_outbox',
      {
        'status': SyncStatus.authRequired.wireName,
        'locked_until': null,
        'updated_at': now,
        'error_message': message,
      },
      where: 'operation_id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
    );
  }

  Future<void> _markRowsFailedWithBackoff(
    List<Map<String, Object?>> rows,
    String status,
    String message, {
    bool applyBackoff = true,
  }) async {
    final db = await _database;
    final now = DateTime.now();
    final nowIso = now.toIso8601String();

    for (final row in rows) {
      final id = row['operation_id']?.toString();
      if (id == null || id.isEmpty) continue;
      final nextAttempts = _toInt(row['attempt_count']) + 1;
      await db.update(
        'sync_outbox',
        {
          'status': status,
          'attempt_count': nextAttempts,
          'locked_until': applyBackoff
              ? _nextLockedUntil(now, nextAttempts)
              : null,
          'updated_at': nowIso,
          'error_message': message,
        },
        where: 'operation_id = ?',
        whereArgs: [id],
      );
    }
  }

  Future<void> _markOperationInTransaction(
    Transaction txn,
    String operationId,
    String status,
    String? message, {
    required int currentAttempts,
    required bool applyBackoff,
  }) async {
    final now = DateTime.now();
    final nextAttempts = currentAttempts + 1;
    await txn.update(
      'sync_outbox',
      {
        'status': status,
        'attempt_count': nextAttempts,
        'locked_until': applyBackoff
            ? _nextLockedUntil(now, nextAttempts)
            : null,
        'updated_at': now.toIso8601String(),
        'error_message': message,
      },
      where: 'operation_id = ?',
      whereArgs: [operationId],
    );
  }

  String _nextLockedUntil(DateTime now, int nextAttempts) {
    final exponent = math.min(6, math.max(0, nextAttempts - 1));
    final delaySeconds = math.min(300, 5 * (1 << exponent));
    return now.add(Duration(seconds: delaySeconds)).toIso8601String();
  }

  String _extractErrorMessage(Map<String, dynamic> result, String fallback) {
    final error = result['error'];
    if (error is Map && error['message'] != null) {
      return error['message'].toString();
    }
    return fallback;
  }

  String _messageFrom422(Map<String, dynamic> decoded) {
    final errors = decoded['errors'];
    if (errors is Map && errors.isNotEmpty) {
      final first = errors.values.first;
      if (first is List && first.isNotEmpty) {
        return first.first.toString();
      }
      return first.toString();
    }
    return decoded['message']?.toString() ??
        'Payload operasi sync tidak valid.';
  }

  Future<void> _applyServerRecord(
    Transaction txn,
    int userId,
    String entityType,
    Map<String, dynamic> record, {
    bool force = false,
    void Function(Map<String, dynamic>)? onAlarmChanged,
  }) async {
    final table = _tableForEntity(entityType);
    if (table == null) {
      return;
    }

    final localUuid = record['sync_uuid']?.toString();
    if (localUuid == null || localUuid.isEmpty) {
      return;
    }

    final existing = await txn.query(
      table,
      where: 'user_id = ? AND local_uuid = ?',
      whereArgs: [userId, localUuid],
      limit: 1,
    );

    if (!force && existing.isNotEmpty) {
      final status = existing.first['sync_status']?.toString();
      if (status != null && status != SyncStatus.synced.wireName) {
        // Recover a pending delete left by an older not_found handler, but
        // never consume a tombstone over a new edit or a queued operation.
        if (entityType != 'catatan' ||
            record['purged'] != true ||
            status != SyncStatus.pendingDelete.wireName ||
            existing.first['deleted_locally'] != 1) {
          return;
        }
        final queued = await txn.query(
          'sync_outbox',
          where: 'user_id = ? AND entity_type = ? AND entity_local_uuid = ?',
          whereArgs: [userId, entityType, localUuid],
          limit: 1,
        );
        if (queued.isNotEmpty) return;
      }
      // A replay must never regress a newer acknowledged server version.
      final localVersion = _toInt(existing.first['server_version']);
      if (localVersion > _toInt(record['server_version'], fallback: 1)) {
        return;
      }
    }

    // A permanent deletion has no note payload. Dirty rows and older
    // revisions have already been excluded by the replay checks above.
    if (entityType == 'catatan' && record['purged'] == true) {
      await txn.delete(
        table,
        where: 'user_id = ? AND local_uuid = ?',
        whereArgs: [userId, localUuid],
      );
      return;
    }

    final row = await _localRowFromServer(entityType, userId, record);
    if (row == null) {
      return;
    }

    final localId = existing.isEmpty ? null : existing.first['local_int_id'];
    if (localId is int && entityType != 'reminder') {
      // A visible offline draft can still be addressed by its original ID
      // after the server assigns an ID and before the next list refresh.
      row['local_int_id'] = localId;
    }
    await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
    if (entityType == 'reminder' &&
        row['target_type'] == 'todolist' &&
        existing.isNotEmpty) {
      final old = existing.first;
      final wasActive = old['active'] == 1 && old['deleted_locally'] != 1;
      final active = row['active'] == 1 && row['deleted_locally'] != 1;
      if (wasActive != active) {
        onAlarmChanged?.call({...record, 'active': active});
      }
    }
  }

  Future<SyncOutboxOperation?> _outboxFromRow(Map<String, Object?> row) async {
    final entityType = row['entity_type']?.toString() ?? '';
    final userId = (row['user_id'] as num?)?.toInt() ?? 0;
    final payloadJson = row['payload_json']?.toString() ?? '{}';
    final decodedPayload = await _decodePayload(
      userId: userId,
      entityType: entityType,
      payloadJson: payloadJson,
    );
    if (decodedPayload == null) {
      return null;
    }

    return SyncOutboxOperation(
      operationId: row['operation_id']?.toString() ?? '',
      userId: userId,
      entityType: entityType,
      entityLocalUuid: row['entity_local_uuid']?.toString() ?? '',
      entityServerId: (row['entity_server_id'] as num?)?.toInt(),
      action: row['action']?.toString() ?? '',
      payload: decodedPayload,
      baseServerVersion: (row['base_server_version'] as num?)?.toInt(),
      status: row['status']?.toString() ?? 'pending',
      attemptCount: (row['attempt_count'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Map<String, dynamic>?> _localRowFromServer(
    String entityType,
    int userId,
    Map<String, dynamic> json,
  ) async {
    final deleted = (json['deleted_at']?.toString() ?? '').isNotEmpty;
    final base = <String, dynamic>{
      'local_uuid': json['sync_uuid']?.toString() ?? '',
      'local_int_id': _toInt(json['id']) > 0
          ? _toInt(json['id'])
          : _localIntId(json['sync_uuid']?.toString() ?? ''),
      'user_id': userId,
      'server_id': _toInt(json['id']),
      'server_version': _toInt(json['server_version'], fallback: 1),
      'sync_status': SyncStatus.synced.wireName,
      'deleted_locally': deleted ? 1 : 0,
      'created_at': json['created_at']?.toString(),
      'updated_at': json['updated_at']?.toString(),
      'dirty_at': null,
    };

    switch (entityType) {
      case 'catatan':
        final showPreview = _toBool(json['show_preview']);
        final preview = json['preview_isi']?.toString() ?? '';
        return {
          ...base,
          'judul': json['judul']?.toString() ?? '',
          'isi': await LocalDataCrypto.encryptString(
            userId,
            json['isi']?.toString() ?? '',
          ),
          'preview_isi': await LocalDataCrypto.encryptString(
            userId,
            showPreview ? preview : '',
          ),
          'show_preview': showPreview ? 1 : 0,
          'has_full_isi': _toBool(json['has_full_isi']) ? 1 : 0,
          'tanggal': json['tanggal']?.toString() ?? '',
          'status_sampah': _toBool(json['status_sampah']) ? 1 : 0,
        };
      case 'keuangan':
        return {
          ...base,
          'jenis': json['jenis']?.toString() ?? 'pengeluaran',
          'kategori': json['kategori']?.toString() ?? '',
          'deskripsi': json['deskripsi']?.toString(),
          'nominal': _toDouble(json['nominal']),
          'tanggal': json['tanggal']?.toString() ?? '',
        };
      case 'todolist':
        final reminderAt = json['reminder_at']?.toString();
        return {
          ...base,
          'title': json['nama_item']?.toString() ?? '',
          'description': '',
          'completed': _toBool(json['status']) ? 1 : 0,
          'due_at': reminderAt == null || reminderAt.isEmpty
              ? null
              : reminderAt,
          'priority':
              _toBool(json['reminder_enabled']) || (reminderAt ?? '').isNotEmpty
              ? 'high'
              : 'normal',
        };
      case 'jadwal':
        return {
          ...base,
          'title': json['title']?.toString() ?? '',
          'type': json['type']?.toString() ?? 'personal',
          'start_at':
              json['start_at']?.toString() ?? DateTime.now().toIso8601String(),
          'end_at':
              json['end_at']?.toString() ??
              DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
          'location': json['location']?.toString() ?? '',
          'notes': json['notes']?.toString() ?? '',
          'completed': _toBool(json['completed']) ? 1 : 0,
          'matkul_names_json': _encodeList(json['matkul_names']),
          'primary_matkul_json': _encodeNullableMap(json['primary_matkul']),
          'matkul_previews_json': _encodeList(json['matkul_previews']),
        };
      case 'reminder':
        final targetType = json['target_type']?.toString() ?? 'todolist';
        final serverId = _toInt(json['id']);
        return {
          ...base,
          'local_int_id': serverId > 0
              ? serverId
              : _localIntId(json['sync_uuid']?.toString() ?? ''),
          'target_type': targetType,
          'target_server_id': null,
          'title': json['title']?.toString() ?? 'Reminder',
          'target_label': json['target_label']?.toString() ?? 'Reminder',
          'target_context': json['target_context']?.toString() ?? '',
          'destination':
              json['destination']?.toString() ??
              (targetType == 'jadwal' || targetType == 'kegiatan'
                  ? 'jadwal'
                  : 'todo'),
          'active': _toBool(json['active']) ? 1 : 0,
          'scheduled_at': json['scheduled_at']?.toString(),
          'scheduled_label': json['scheduled_label']?.toString() ?? '',
        };
      default:
        return null;
    }
  }

  static String? _tableForEntity(String entityType) =>
      syncEntityTables[entityType];

  static Map<String, dynamic> _decodeMap(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // fall through
    }
    return <String, dynamic>{};
  }

  static String _encodeList(Object? value) {
    if (value is List) {
      return jsonEncode(value);
    }

    return '[]';
  }

  static String? _encodeNullableMap(Object? value) {
    if (value is Map) {
      return jsonEncode(value);
    }

    return null;
  }

  Future<Map<String, dynamic>?> _decodePayload({
    required int userId,
    required String entityType,
    required String payloadJson,
  }) async {
    if (entityType != 'catatan') {
      return _decodeMap(payloadJson);
    }

    final decrypted = await LocalDataCrypto.tryDecryptString(
      userId,
      payloadJson,
    );
    if (decrypted == null) {
      return null;
    }

    return _decodeMap(decrypted);
  }

  static int _toInt(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse((value ?? '').toString()) ?? fallback;
  }

  static double _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse((value ?? '').toString()) ?? 0;
  }

  static bool _toBool(Object? value) {
    return value == true || value == 1 || value == '1' || value == 'true';
  }

  static int _localIntId(String value) {
    var hash = 0;
    for (final code in value.codeUnits) {
      hash = 0x1fffffff & (hash + code);
      hash = 0x1fffffff & (hash + ((0x0007ffff & hash) << 10));
      hash ^= hash >> 6;
    }
    return -hash.abs();
  }
}
