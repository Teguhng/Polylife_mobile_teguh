import 'package:mobile_ver/core/sync/sync_models.dart';

/// A batch may be reordered or partially acknowledged. Only a unique reply
/// matching a sent operation can advance that operation's local state.
class SyncReceipts {
  final _results = <String, Map<String, dynamic>?>{};

  SyncReceipts(Object? results) {
    if (results is! List) return;
    for (final item in results.whereType<Map<String, dynamic>>()) {
      final id = item['operation_id'];
      if (id is! String || id.isEmpty) continue;
      _results[id] = _results.containsKey(id) ? null : item;
    }
  }

  Map<String, dynamic>? forOperation(SyncOutboxOperation op) {
    final result = _results[op.operationId];
    if (result == null ||
        (result['entity_type'] != null &&
            result['entity_type'] != op.entityType) ||
        (result['client_uuid'] != null &&
            result['client_uuid'] != op.entityLocalUuid)) {
      return null;
    }
    final status = result['status'];
    if (status == 'failed' || status == 'not_found') return result;
    if (status != 'synced' && status != 'conflict') return null;

    final record = result[status == 'conflict' ? 'server_record' : 'record'];
    if (record is! Map<String, dynamic> ||
        !matchesRecord(
          record,
          op.entityType,
          op.entityLocalUuid,
          op.entityServerId,
        ) ||
        (result['server_id'] != null && result['server_id'] != record['id']) ||
        (result['server_version'] != null &&
            result['server_version'] != record['server_version'])) {
      return null;
    }
    if (status == 'synced' &&
        op.action == 'purge' &&
        record['purged'] != true) {
      return null;
    }
    if (status == 'synced' &&
        op.action == 'delete' &&
        record['deleted_at'] == null) {
      return null;
    }
    return result;
  }

  static bool matchesRecord(
    Map<String, dynamic> record,
    String entityType,
    String uuid,
    int? serverId,
  ) {
    final version = record['server_version'];
    if (uuid.isEmpty ||
        record['sync_uuid'] != uuid ||
        record['id'] is! int ||
        (serverId != null && record['id'] != serverId) ||
        version is! int ||
        version <= 0) {
      return false;
    }
    if (record['purged'] == true) {
      return entityType == 'catatan' &&
          record['deleted_at'] is String &&
          DateTime.tryParse(record['deleted_at']) != null;
    }
    // A receipt replaces the local row. Never let missing business fields
    // become an apparently synced blank/default record.
    return switch (entityType) {
      'catatan' =>
        record['judul'] is String &&
            record['isi'] is String &&
            record['tanggal'] is String,
      'keuangan' =>
        record['jenis'] is String &&
            record['kategori'] is String &&
            record['nominal'] is num &&
            record['tanggal'] is String,
      'todolist' =>
        record['nama_item'] is String && record.containsKey('status'),
      'jadwal' =>
        record['title'] is String &&
            record['start_at'] is String &&
            record['end_at'] is String,
      'reminder' =>
        record['target_type'] is String && record.containsKey('active'),
      _ => false,
    };
  }
}
