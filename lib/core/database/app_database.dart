import 'package:path/path.dart' as p;
import 'package:mobile_ver/core/security/local_data_crypto.dart';
import 'package:mobile_ver/core/sync/sync_models.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  static const int _version = 7;
  Database? _database;
  Future<Database>? _openingDatabase;

  Future<Database> get database async {
    final existing = _database;
    if (existing != null) {
      return existing;
    }

    final opening = _openingDatabase;
    if (opening != null) {
      return opening;
    }

    final future = _openDatabase();
    _openingDatabase = future;
    try {
      final db = await future;
      _database = db;
      return db;
    } finally {
      _openingDatabase = null;
    }
  }

  Future<Database> _openDatabase() async {
    final String dbPath;

    if (kIsWeb) {
      dbPath = 'polylife_mobile.db';
    } else {
      final root = await getDatabasesPath();
      dbPath = p.join(root, 'polylife_mobile.db');
    }

    return openDatabase(
      dbPath,
      version: _version,
      onConfigure: (db) async {
        if (!kIsWeb) {
          // journal_mode returns a row, which Android rejects through execute().
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.execute('PRAGMA synchronous=NORMAL');
          await db.execute('PRAGMA temp_store=MEMORY');
          await db.execute('PRAGMA foreign_keys=ON');
        }
      },
      onCreate: _create,
      onUpgrade: _upgrade,
    );
  }

  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) async {
    final db = await database;
    return db.transaction(action);
  }

  Future<bool> hasPendingOutbox(int userId) async {
    if (userId <= 0) return false;
    return _hasOutbox(await database, userId);
  }

  // Conflict and rejection still represent work owned only by this device.
  Future<bool> _hasOutbox(DatabaseExecutor db, int userId) async {
    final rows = await db.query(
      'sync_outbox',
      columns: ['operation_id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> clearOtherUsersData(int activeUserId) async {
    if (activeUserId <= 0) return;
    final unusedKeys = <int>{};
    await transaction((txn) async {
      final otherUserIds = <int>{};
      for (final table in [
        ...syncEntityTables.values,
        'pengumuman_local',
        'sync_outbox',
      ]) {
        final rows = await txn.query(
          table,
          distinct: true,
          columns: ['user_id'],
          where: 'user_id != ?',
          whereArgs: [activeUserId],
        );
        for (final row in rows) {
          final uid = (row['user_id'] as num?)?.toInt();
          if (uid != null && uid > 0) otherUserIds.add(uid);
        }
      }
      for (final otherId in otherUserIds) {
        if (await _clearCache(txn, otherId)) unusedKeys.add(otherId);
      }
    });
    for (final otherId in unusedKeys) {
      await LocalDataCrypto.deleteUserKey(otherId);
    }
  }

  Future<void> clearSyncedUserData(int userId) =>
      _clearUser(userId, discardOutbox: false);

  Future<void> clearUserData(int userId) =>
      _clearUser(userId, discardOutbox: true);

  Future<void> _clearUser(int userId, {required bool discardOutbox}) async {
    if (userId <= 0) return;
    final unused = await transaction((txn) async {
      if (discardOutbox) {
        await txn.delete(
          'sync_outbox',
          where: 'user_id = ?',
          whereArgs: [userId],
        );
      }
      return _clearCache(txn, userId);
    });
    if (unused) await LocalDataCrypto.deleteUserKey(userId);
  }

  // Check and prune in the same transaction. Keep only outstanding rows
  // and their encryption key. A fresh login must rebuild the clean cache.
  Future<bool> _clearCache(Transaction txn, int userId) async {
    final pending = await _hasOutbox(txn, userId);
    for (final entry in syncEntityTables.entries) {
      await txn.delete(
        entry.value,
        where: pending
            ? 'user_id = ? AND local_uuid NOT IN (SELECT entity_local_uuid '
                  'FROM sync_outbox WHERE user_id = ? AND entity_type = ?)'
            : 'user_id = ?',
        whereArgs: [
          userId,
          if (pending) ...[userId, entry.key],
        ],
      );
    }
    await txn.delete(
      'pengumuman_local',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    await txn.delete(
      'sync_metadata',
      where: 'key = ?',
      whereArgs: [syncCursorKey(userId)],
    );
    return !pending;
  }

  Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE sync_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE catatan_local (
        local_uuid TEXT PRIMARY KEY,
        local_int_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        server_id INTEGER,
        judul TEXT NOT NULL,
        isi TEXT NOT NULL,
        preview_isi TEXT NOT NULL,
        show_preview INTEGER NOT NULL DEFAULT 0,
        has_full_isi INTEGER NOT NULL DEFAULT 1,
        tanggal TEXT NOT NULL,
        status_sampah INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL,
        deleted_locally INTEGER NOT NULL DEFAULT 0,
        created_at TEXT,
        updated_at TEXT,
        dirty_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE keuangan_local (
        local_uuid TEXT PRIMARY KEY,
        local_int_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        server_id INTEGER,
        jenis TEXT NOT NULL,
        kategori TEXT NOT NULL,
        deskripsi TEXT,
        nominal REAL NOT NULL,
        tanggal TEXT NOT NULL,
        server_version INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL,
        deleted_locally INTEGER NOT NULL DEFAULT 0,
        created_at TEXT,
        updated_at TEXT,
        dirty_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE todo_local (
        local_uuid TEXT PRIMARY KEY,
        local_int_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        server_id INTEGER,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        completed INTEGER NOT NULL DEFAULT 0,
        due_at TEXT,
        priority TEXT NOT NULL DEFAULT 'normal',
        server_version INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL,
        deleted_locally INTEGER NOT NULL DEFAULT 0,
        created_at TEXT,
        updated_at TEXT,
        dirty_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE jadwal_local (
        local_uuid TEXT PRIMARY KEY,
        local_int_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        server_id INTEGER,
        title TEXT NOT NULL,
        type TEXT NOT NULL,
        start_at TEXT NOT NULL,
        end_at TEXT NOT NULL,
        location TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        completed INTEGER NOT NULL DEFAULT 0,
        matkul_names_json TEXT NOT NULL DEFAULT '[]',
        primary_matkul_json TEXT,
        matkul_previews_json TEXT NOT NULL DEFAULT '[]',
        server_version INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL,
        deleted_locally INTEGER NOT NULL DEFAULT 0,
        created_at TEXT,
        updated_at TEXT,
        dirty_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE pengumuman_local (
        user_id INTEGER NOT NULL,
        server_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        body TEXT,
        excerpt TEXT NOT NULL,
        image_url TEXT,
        target_mode TEXT NOT NULL,
        published_at TEXT NOT NULL,
        creator_json TEXT,
        updated_at TEXT,
        PRIMARY KEY (user_id, server_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE reminder_local (
        local_uuid TEXT PRIMARY KEY,
        local_int_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        server_id INTEGER,
        target_type TEXT NOT NULL,
        target_server_id INTEGER,
        title TEXT NOT NULL,
        target_label TEXT NOT NULL,
        target_context TEXT NOT NULL,
        destination TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1,
        scheduled_at TEXT,
        scheduled_label TEXT NOT NULL DEFAULT '',
        server_version INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL,
        deleted_locally INTEGER NOT NULL DEFAULT 0,
        created_at TEXT,
        updated_at TEXT,
        dirty_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_outbox (
        operation_id TEXT PRIMARY KEY,
        user_id INTEGER NOT NULL,
        entity_type TEXT NOT NULL,
        entity_local_uuid TEXT NOT NULL,
        entity_server_id INTEGER,
        action TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        base_server_version INTEGER,
        depends_on_operation_id TEXT,
        status TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        schema_version INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        locked_until TEXT,
        error_message TEXT
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_catatan_user ON catatan_local(user_id, deleted_locally, tanggal, server_id)',
    );
    await db.execute(
      'CREATE INDEX idx_keuangan_user ON keuangan_local(user_id, deleted_locally, tanggal, server_id)',
    );
    await db.execute(
      'CREATE INDEX idx_todo_user ON todo_local(user_id, deleted_locally, completed, server_id)',
    );
    await db.execute(
      'CREATE INDEX idx_jadwal_user ON jadwal_local(user_id, deleted_locally, start_at, server_id)',
    );
    await db.execute(
      'CREATE INDEX idx_reminder_user ON reminder_local(user_id, deleted_locally, scheduled_at, server_id)',
    );
    await db.execute(
      'CREATE INDEX idx_outbox_pending ON sync_outbox(user_id, status, created_at)',
    );
    await db.execute(
      'CREATE INDEX idx_pengumuman_user ON pengumuman_local(user_id, published_at)',
    );
    await _createPerformanceIndexes(db);
  }

  Future<void> _createPerformanceIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_outbox_pending ON sync_outbox(user_id, status, locked_until, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_catatan_user_trash_updated ON catatan_local(user_id, deleted_locally, status_sampah, updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_keuangan_user_del_date ON keuangan_local(user_id, deleted_locally, tanggal)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_todo_user_del_status ON todo_local(user_id, deleted_locally, completed, due_at)',
    );
  }

  Future<void> _upgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute(
        'ALTER TABLE catatan_local ADD COLUMN show_preview INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        "UPDATE catatan_local SET preview_isi = '' WHERE show_preview = 0",
      );
    }

    if (oldVersion < 3) {
      await _encryptExistingCatatanCache(db);
    }

    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS reminder_local (
          local_uuid TEXT PRIMARY KEY,
          local_int_id INTEGER NOT NULL,
          user_id INTEGER NOT NULL,
          server_id INTEGER,
          target_type TEXT NOT NULL,
          target_server_id INTEGER,
          title TEXT NOT NULL,
          target_label TEXT NOT NULL,
          target_context TEXT NOT NULL,
          destination TEXT NOT NULL,
          active INTEGER NOT NULL DEFAULT 1,
          scheduled_at TEXT,
          scheduled_label TEXT NOT NULL DEFAULT '',
          server_version INTEGER NOT NULL DEFAULT 0,
          sync_status TEXT NOT NULL,
          deleted_locally INTEGER NOT NULL DEFAULT 0,
          created_at TEXT,
          updated_at TEXT,
          dirty_at TEXT
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_reminder_user ON reminder_local(user_id, deleted_locally, scheduled_at, server_id)',
      );
    }

    if (oldVersion < 5) {
      await db.execute(
        "ALTER TABLE jadwal_local ADD COLUMN matkul_names_json TEXT NOT NULL DEFAULT '[]'",
      );
      await db.execute(
        'ALTER TABLE jadwal_local ADD COLUMN primary_matkul_json TEXT',
      );
      await db.execute(
        "ALTER TABLE jadwal_local ADD COLUMN matkul_previews_json TEXT NOT NULL DEFAULT '[]'",
      );
      await db.delete(
        'sync_metadata',
        where: 'key = ? OR key LIKE ?',
        whereArgs: ['sync_cursor', 'sync_cursor:%'],
      );
    }

    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS pengumuman_local_v6 (
          user_id INTEGER NOT NULL,
          server_id INTEGER NOT NULL,
          title TEXT NOT NULL,
          body TEXT,
          excerpt TEXT NOT NULL,
          image_url TEXT,
          target_mode TEXT NOT NULL,
          published_at TEXT NOT NULL,
          creator_json TEXT,
          updated_at TEXT,
          PRIMARY KEY (user_id, server_id)
        )
      ''');
      await db.execute('''
        INSERT OR REPLACE INTO pengumuman_local_v6 (
          user_id, server_id, title, body, excerpt, image_url, target_mode, published_at, creator_json, updated_at
        )
        SELECT user_id, server_id, title, body, excerpt, image_url, target_mode, published_at, creator_json, updated_at
        FROM pengumuman_local
      ''');
      await db.execute('DROP TABLE pengumuman_local');
      await db.execute(
        'ALTER TABLE pengumuman_local_v6 RENAME TO pengumuman_local',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_pengumuman_user ON pengumuman_local(user_id, published_at)',
      );
    }

    if (oldVersion < 7) {
      await _createPerformanceIndexes(db);
    }
  }

  Future<void> _encryptExistingCatatanCache(Database db) async {
    final rows = await db.query(
      'catatan_local',
      columns: ['local_uuid', 'user_id', 'isi', 'preview_isi'],
    );

    for (final row in rows) {
      final localUuid = row['local_uuid']?.toString() ?? '';
      final userId = (row['user_id'] as num?)?.toInt() ?? 0;
      if (localUuid.isEmpty || userId <= 0) {
        continue;
      }

      final isi = row['isi']?.toString() ?? '';
      final previewIsi = row['preview_isi']?.toString() ?? '';
      final encryptedIsi = await LocalDataCrypto.encryptString(
        userId,
        isi,
        skipIfEncrypted: true,
      );
      final encryptedPreview = await LocalDataCrypto.encryptString(
        userId,
        previewIsi,
        skipIfEncrypted: true,
      );

      if (encryptedIsi != isi || encryptedPreview != previewIsi) {
        await db.update(
          'catatan_local',
          {'isi': encryptedIsi, 'preview_isi': encryptedPreview},
          where: 'local_uuid = ?',
          whereArgs: [localUuid],
        );
      }
    }

    final outboxRows = await db.query(
      'sync_outbox',
      columns: ['operation_id', 'user_id', 'payload_json'],
      where: 'entity_type = ?',
      whereArgs: ['catatan'],
    );

    for (final row in outboxRows) {
      final operationId = row['operation_id']?.toString() ?? '';
      final userId = (row['user_id'] as num?)?.toInt() ?? 0;
      final payloadJson = row['payload_json']?.toString() ?? '';
      if (operationId.isEmpty ||
          userId <= 0 ||
          payloadJson.isEmpty ||
          LocalDataCrypto.isEncryptedString(payloadJson)) {
        continue;
      }

      final encryptedPayload = await LocalDataCrypto.encryptString(
        userId,
        payloadJson,
      );
      await db.update(
        'sync_outbox',
        {'payload_json': encryptedPayload},
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
    }
  }
}
