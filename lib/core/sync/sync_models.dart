String syncCursorKey(int userId) => 'sync_cursor:$userId';

const syncEntityTables = <String, String>{
  'catatan': 'catatan_local',
  'keuangan': 'keuangan_local',
  'todolist': 'todo_local',
  'jadwal': 'jadwal_local',
  'reminder': 'reminder_local',
};

enum SyncStatus {
  synced,
  pendingCreate,
  pendingUpdate,
  pendingDelete,
  failed,
  rejected,
  conflict,
  authRequired,
}

extension SyncStatusWire on SyncStatus {
  String get wireName {
    switch (this) {
      case SyncStatus.synced:
        return 'synced';
      case SyncStatus.pendingCreate:
        return 'pending_create';
      case SyncStatus.pendingUpdate:
        return 'pending_update';
      case SyncStatus.pendingDelete:
        return 'pending_delete';
      case SyncStatus.failed:
        return 'failed';
      case SyncStatus.rejected:
        return 'rejected';
      case SyncStatus.conflict:
        return 'conflict';
      case SyncStatus.authRequired:
        return 'auth_required';
    }
  }
}

class SyncOutboxOperation {
  final String operationId;
  final int userId;
  final String entityType;
  final String entityLocalUuid;
  final int? entityServerId;
  final String action;
  final Map<String, dynamic> payload;
  final int? baseServerVersion;
  final String status;
  final int attemptCount;

  const SyncOutboxOperation({
    required this.operationId,
    required this.userId,
    required this.entityType,
    required this.entityLocalUuid,
    required this.entityServerId,
    required this.action,
    required this.payload,
    required this.baseServerVersion,
    required this.status,
    required this.attemptCount,
  });

  Map<String, dynamic> toApiPayload() {
    return {
      'operation_id': operationId,
      'entity_type': entityType,
      'action': action,
      'client_uuid': entityLocalUuid,
      'server_id': entityServerId,
      'base_server_version':
          (baseServerVersion != null && baseServerVersion! > 0)
          ? baseServerVersion
          : null,
      'payload': payload,
    };
  }
}

class SyncConflictItem {
  final String operationId;
  final String entityType;
  final String entityLocalUuid;
  final int? entityServerId;
  final String action;
  final int? baseServerVersion;
  final int serverVersion;
  final String title;
  final String subtitle;
  final String localDetail;
  final String? errorMessage;
  final String updatedAt;
  final bool localHiddenPreview;

  const SyncConflictItem({
    required this.operationId,
    required this.entityType,
    required this.entityLocalUuid,
    required this.entityServerId,
    required this.action,
    required this.baseServerVersion,
    required this.serverVersion,
    required this.title,
    required this.subtitle,
    this.localDetail = '',
    this.errorMessage,
    required this.updatedAt,
    this.localHiddenPreview = false,
  });

  String get entityLabel {
    switch (entityType) {
      case 'catatan':
        return 'Catatan';
      case 'keuangan':
        return 'Keuangan';
      case 'todolist':
        return 'To-Do';
      case 'jadwal':
        return 'Jadwal';
      case 'reminder':
        return 'Pengingat';
      default:
        return entityType;
    }
  }

  String get actionLabel {
    switch (action) {
      case 'delete':
      case 'purge':
        return 'Penghapusan';
      case 'create':
        return 'Pembuatan';
      default:
        return 'Perubahan';
    }
  }
}

class SyncConflictServerSummary {
  final String title;
  final String detail;
  final int serverVersion;
  final bool deleted;
  final bool hiddenPreview;
  final String updatedAt;

  const SyncConflictServerSummary({
    required this.title,
    required this.detail,
    required this.serverVersion,
    required this.deleted,
    this.hiddenPreview = false,
    required this.updatedAt,
  });
}
