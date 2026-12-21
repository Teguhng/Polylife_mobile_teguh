import 'dart:convert';

import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/sync/sync_uuid.dart';
import 'package:sqflite/sqflite.dart';

class SyncOutboxManager {
  const SyncOutboxManager._();

  /// An attempted write may already have advanced the server version.
  /// Keep its exact ID and payload until replay yields the receipt.
  static Future<String?> _retainPredecessor(
    Transaction txn, {
    required int userId,
    required String entityType,
    required String entityLocalUuid,
  }) async {
    final existing = await txn.query(
      'sync_outbox',
      where: 'user_id = ? AND entity_type = ? AND entity_local_uuid = ?',
      whereArgs: [userId, entityType, entityLocalUuid],
      orderBy: 'created_at ASC',
    );

    String? predecessor;
    for (final row in existing) {
      final opId = row['operation_id']?.toString() ?? '';
      if (opId.isEmpty) continue;
      final awaitingReceipt =
          (row['attempt_count'] as num? ?? 0) > 0 &&
          const {'pending', 'failed', 'auth_required'}.contains(row['status']);
      if (SyncService.isOperationInFlight(opId) || awaitingReceipt) {
        predecessor = opId;
        continue;
      }
      await txn.delete(
        'sync_outbox',
        where: 'operation_id = ?',
        whereArgs: [opId],
      );
      if (row['status'] == SyncStatus.conflict.wireName) {
        SyncService.notifyConflictsChanged(userId);
      }
    }
    return predecessor;
  }

  static Future<void> enqueueUpsert(
    Transaction txn, {
    required int userId,
    required String entityType,
    required String entityLocalUuid,
    required int? entityServerId,
    required String currentSyncStatus,
    required String requestedAction,
    required Map<String, dynamic> payload,
    required int? baseServerVersion,
    required String now,
  }) async {
    final predecessor = await _retainPredecessor(
      txn,
      userId: userId,
      entityType: entityType,
      entityLocalUuid: entityLocalUuid,
    );

    final normalizedServerId =
        (entityServerId != null && entityServerId > 0) ? entityServerId : null;
    final normalizedBaseVersion =
        (normalizedServerId != null &&
            baseServerVersion != null &&
            baseServerVersion > 0)
        ? baseServerVersion
        : null;

    final String nextAction;
    final String? dependsOnOperationId;
    final int? effectiveBaseVersion;

    if (predecessor != null) {
      nextAction = 'update';
      dependsOnOperationId = predecessor;
      effectiveBaseVersion = normalizedBaseVersion;
    } else if (currentSyncStatus == SyncStatus.pendingCreate.wireName ||
        requestedAction == 'create' ||
        normalizedServerId == null) {
      nextAction = 'create';
      dependsOnOperationId = null;
      effectiveBaseVersion = null;
    } else {
      nextAction = 'update';
      dependsOnOperationId = null;
      effectiveBaseVersion = normalizedBaseVersion;
    }

    final payloadJson = entityType == 'catatan'
        ? await LocalDataCrypto.encryptString(userId, jsonEncode(payload))
        : jsonEncode(payload);

    await txn.insert('sync_outbox', {
      'operation_id': SyncUuid.v4(),
      'user_id': userId,
      'entity_type': entityType,
      'entity_local_uuid': entityLocalUuid,
      'entity_server_id': normalizedServerId,
      'action': nextAction,
      'payload_json': payloadJson,
      'base_server_version': effectiveBaseVersion,
      'depends_on_operation_id': dependsOnOperationId,
      'status': 'pending',
      'attempt_count': 0,
      'schema_version': 1,
      'created_at': now,
      'updated_at': now,
      'locked_until': null,
      'error_message': null,
    });
  }

  /// Only a known unsent draft can be removed without a server delete.
  static Future<bool> enqueueDelete(
    Transaction txn, {
    required int userId,
    required String entityType,
    required String entityLocalUuid,
    required int? entityServerId,
    required String currentSyncStatus,
    required int? baseServerVersion,
    required String now,
  }) async {
    final predecessor = await _retainPredecessor(
      txn,
      userId: userId,
      entityType: entityType,
      entityLocalUuid: entityLocalUuid,
    );

    final normalizedServerId =
        (entityServerId != null && entityServerId > 0) ? entityServerId : null;

    if (currentSyncStatus == SyncStatus.pendingCreate.wireName &&
        normalizedServerId == null &&
        predecessor == null) {
      return true;
    }

    final normalizedBaseVersion =
        (normalizedServerId != null &&
            baseServerVersion != null &&
            baseServerVersion > 0)
        ? baseServerVersion
        : null;

    await txn.insert('sync_outbox', {
      'operation_id': SyncUuid.v4(),
      'user_id': userId,
      'entity_type': entityType,
      'entity_local_uuid': entityLocalUuid,
      'entity_server_id': normalizedServerId,
      'action': entityType == 'catatan' ? 'purge' : 'delete',
      'payload_json': '{}',
      'base_server_version': normalizedBaseVersion,
      'depends_on_operation_id': predecessor,
      'status': 'pending',
      'attempt_count': 0,
      'schema_version': 1,
      'created_at': now,
      'updated_at': now,
      'locked_until': null,
      'error_message': null,
    });

    return false;
  }
}
