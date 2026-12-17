import 'package:sqflite/sqflite.dart';

/// The stable identity shared by the local row, outbox and server lookup.
class SyncTarget {
  const SyncTarget(this.userId, this.entityType, this.uuid);
  final int userId;
  final String entityType;
  final String uuid;

  static const outboxWhere =
      'user_id = ? AND entity_type = ? AND entity_local_uuid = ?';
  List<Object> get args => [userId, entityType, uuid];
  String get lookupPath => Uri(
    path: '/sync/pull',
    queryParameters: {'lookup_type': entityType, 'lookup_uuid': uuid},
  ).toString();

  Future<List<Map<String, Object?>>> outbox(DatabaseExecutor db) => db.query(
    'sync_outbox',
    where: outboxWhere,
    whereArgs: args,
    orderBy: 'created_at ASC',
  );

  Future<Map<String, Object?>?> localRow(
    DatabaseExecutor db,
    String table,
  ) async {
    final rows = await db.query(
      table,
      where: 'user_id = ? AND local_uuid = ?',
      whereArgs: [userId, uuid],
      limit: 1,
    );
    return rows.firstOrNull;
  }

  Future<bool> unchanged(
    DatabaseExecutor db,
    List<Map<String, Object?>> before,
  ) async {
    final after = await outbox(db);
    final statuses = {
      for (final row in before) row['operation_id']: row['status'],
    };
    return after.length == before.length &&
        after.every((row) => statuses[row['operation_id']] == row['status']);
  }
}
