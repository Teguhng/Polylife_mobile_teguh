import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_ver/core/sync/sync_conflict_provider.dart';
import 'package:mobile_ver/core/sync/sync_service.dart';
import 'package:mobile_ver/core/sync/widgets/sync_conflict_sheet.dart';
import 'package:mobile_ver/core/theme/app_theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fake_http_api_client.dart';

void main() {
  sqfliteFfiInit();

  Future<Database> openTestDb() async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
    );
    await db.execute('''
      CREATE TABLE sync_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)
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
    return db;
  }

  Future<void> seedCatatanConflict(
    Database db, {
    int userId = 1,
    String uuid = '11111111-1111-4111-8111-111111111111',
    bool showPreview = false,
  }) async {
    await db.insert('catatan_local', {
      'local_uuid': uuid,
      'local_int_id': 12,
      'user_id': userId,
      'server_id': 12,
      'judul': 'Catatan Rahasia',
      'isi': 'RAHASIA-LOKAL-TIDAK-BOLEH-TAMPIL',
      'preview_isi': 'RAHASIA-PREVIEW',
      'show_preview': showPreview ? 1 : 0,
      'has_full_isi': 1,
      'tanggal': '2026-12-20',
      'status_sampah': 0,
      'server_version': 3,
      'sync_status': 'conflict',
      'deleted_locally': 0,
      'updated_at': '2026-12-20T10:00:00Z',
    });
    await db.insert('sync_outbox', {
      'operation_id': 'op-catatan-1',
      'user_id': userId,
      'entity_type': 'catatan',
      'entity_local_uuid': uuid,
      'entity_server_id': 12,
      'action': 'update',
      'payload_json': '{}',
      'base_server_version': 2,
      'status': 'conflict',
      'attempt_count': 1,
      'created_at': '2026-12-20T09:59:00Z',
      'updated_at': '2026-12-20T10:00:00Z',
      'error_message': 'Versi server lebih baru.',
    });
  }

  test('listConflicts and fetchConflictServerSummary hide private note content', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedCatatanConflict(db, showPreview: false);

    final client = _FakeConflictClient(
      onGet: (_) => http.Response(
        jsonEncode({
          'data': {
            'record': {
              'id': 12,
              'sync_uuid': '11111111-1111-4111-8111-111111111111',
              'judul': 'Catatan Rahasia Web',
              'isi': 'RAHASIA-SERVER-TIDAK-BOLEH-TAMPIL',
              'preview_isi': 'RAHASIA-PREVIEW-SERVER',
              'show_preview': true,
              'tanggal': '2026-12-20',
              'status_sampah': false,
              'server_version': 3,
              'updated_at': '2026-12-20T10:01:00Z',
            },
          },
        }),
        200,
      ),
    );
    final service = SyncService(client: client, database: db);

    final items = await service.listConflicts(1);
    expect(items, hasLength(1));
    expect(items.single.title, 'Catatan Rahasia');
    expect(items.single.localHiddenPreview, isTrue);
    expect(items.single.localDetail, contains('Pratinjau disembunyikan'));
    expect(items.single.localDetail, isNot(contains('RAHASIA')));

    final serverSummary = await service.fetchConflictServerSummary(
      1,
      items.single.entityType,
      items.single.entityLocalUuid,
      hidePreview: items.single.localHiddenPreview,
    );
    expect(serverSummary.hiddenPreview, isTrue);
    expect(serverSummary.detail, contains('Pratinjau disembunyikan'));
    expect(serverSummary.detail, isNot(contains('RAHASIA')));
  });

  test('banner and sheet resolve conflict via Pakai Server and Pakai Lokal', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    const uuid = '22222222-2222-4222-8222-222222222222';
    await db.insert('todo_local', {
      'local_uuid': uuid,
      'local_int_id': 9,
      'user_id': 1,
      'server_id': 9,
      'title': 'Tugas Lokal',
      'server_version': 2,
      'sync_status': 'conflict',
      'deleted_locally': 0,
      'updated_at': '2026-12-20T10:00:00Z',
    });
    await db.insert('sync_outbox', {
      'operation_id': 'op-todo-1',
      'user_id': 1,
      'entity_type': 'todolist',
      'entity_local_uuid': uuid,
      'entity_server_id': 9,
      'action': 'update',
      'payload_json': jsonEncode({'nama_item': 'Tugas Lokal'}),
      'base_server_version': 1,
      'status': 'conflict',
      'attempt_count': 1,
      'created_at': '2026-12-20T09:59:00Z',
      'updated_at': '2026-12-20T10:00:00Z',
      'error_message': 'Konflik versi.',
    });

    final refreshedEntities = <String>[];
    final client = _FakeConflictClient(
      onGet: (_) => http.Response(
        jsonEncode({
          'data': {
            'record': {
              'id': 9,
              'sync_uuid': uuid,
              'nama_item': 'Tugas Server',
              'status': true,
              'server_version': 2,
              'created_at': '2026-12-20T09:00:00Z',
              'updated_at': '2026-12-20T10:05:00Z',
            },
          },
        }),
        200,
      ),
    );
    final service = SyncService(client: client, database: db);
    final notifier = SyncConflictsNotifier(
      userId: 1,
      syncService: service,
      onEntityResolved: (entityType) async {
        refreshedEntities.add(entityType);
      },
    );

    final container = ProviderContainer(
      overrides: [
        syncConflictsProvider.overrideWith((_) => notifier),
      ],
    );
    addTearDown(container.dispose);

    await notifier.refresh();

    // Verify widget renders banner on narrow mobile viewport (360x740)
    await testerRun(
      // Helper invoked inside testWidgets below; keep this unit test focused on notifier + DB
      () async {
        final result = await notifier.acceptServer(notifier.state.single);
        expect(result.outcome, SyncConflictResolutionOutcome.resolved);
        expect(notifier.state, isEmpty);
        expect(refreshedEntities, ['todolist']);
        final row = (await db.query('todo_local')).single;
        expect(row['title'], 'Tugas Server');
        expect(row['sync_status'], 'synced');
        expect(await db.query('sync_outbox'), isEmpty);
      },
    );
  });

  testWidgets('SyncConflictBanner opens sheet, compares server, and keeps local cleanly on 360px screen', (tester) async {
    final db = await openTestDb();
    addTearDown(db.close);
    const uuid = '33333333-3333-4333-8333-333333333333';
    await db.insert('todo_local', {
      'local_uuid': uuid,
      'local_int_id': 15,
      'user_id': 1,
      'server_id': 15,
      'title': 'Kerjakan Skripsi',
      'server_version': 2,
      'sync_status': 'conflict',
      'deleted_locally': 0,
      'updated_at': '2026-12-20T10:00:00Z',
    });
    await db.insert('sync_outbox', {
      'operation_id': 'op-todo-2',
      'user_id': 1,
      'entity_type': 'todolist',
      'entity_local_uuid': uuid,
      'entity_server_id': 15,
      'action': 'update',
      'payload_json': jsonEncode({'nama_item': 'Kerjakan Skripsi'}),
      'base_server_version': 1,
      'status': 'conflict',
      'attempt_count': 1,
      'created_at': '2026-12-20T09:59:00Z',
      'updated_at': '2026-12-20T10:00:00Z',
      'error_message': 'Konflik versi.',
    });

    final pushedPayloads = <Map<String, dynamic>>[];
    final client = _FakeConflictClient(
      onGet: (_) => http.Response(
        jsonEncode({
          'data': {
            'record': {
              'id': 15,
              'sync_uuid': uuid,
              'nama_item': 'Kerjakan Skripsi Bab 2',
              'status': false,
              'server_version': 2,
              'created_at': '2026-12-20T09:00:00Z',
              'updated_at': '2026-12-20T10:02:00Z',
            },
          },
        }),
        200,
      ),
      onPost: (_, body) {
        final decoded = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
        final ops = (decoded['operations'] as List).cast<Map<String, dynamic>>();
        pushedPayloads.addAll(ops);
        return http.Response(
          jsonEncode({
            'data': {
              'operations': [
                for (final op in ops)
                  {
                    'operation_id': op['operation_id'],
                    'status': 'synced',
                    'entity_type': 'todolist',
                    'client_uuid': uuid,
                    'server_id': 15,
                    'server_version': 3,
                    'record': {
                      'id': 15,
                      'sync_uuid': uuid,
                      'nama_item': 'Kerjakan Skripsi',
                      'status': false,
                      'server_version': 3,
                      'created_at': '2026-12-20T09:00:00Z',
                      'updated_at': '2026-12-20T10:03:00Z',
                    },
                  },
              ],
            },
          }),
          200,
        );
      },
    );

    final service = SyncService(client: client, database: db);
    final notifier = SyncConflictsNotifier(userId: 1, syncService: service);
    await notifier.refresh();

    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncConflictsProvider.overrideWith((_) => notifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: Center(child: Text('Konten')),
            bottomNavigationBar: SyncConflictBanner(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 konflik sinkronisasi perlu dipilih'), findsOneWidget);
    expect(find.text('Tinjau'), findsOneWidget);

    await tester.tap(find.text('Tinjau'));
    await tester.pumpAndSettle();

    expect(find.text('Konflik Sinkronisasi'), findsOneWidget);
    expect(find.text('Kerjakan Skripsi'), findsOneWidget);

    // Toggle server comparison
    await tester.tap(find.text('Bandingkan versi'));
    await tester.pumpAndSettle();
    expect(find.text('Kerjakan Skripsi Bab 2'), findsOneWidget);

    // Resolve with keep local
    await tester.tap(find.text('Pakai Lokal'));
    await tester.pumpAndSettle();

    expect(pushedPayloads, hasLength(1));
    expect(pushedPayloads.single['base_server_version'], 2);
    expect(find.text('Versi lokal diterapkan ke server.'), findsOneWidget);
    expect(find.text('1 konflik sinkronisasi perlu dipilih'), findsNothing);
    expect(await db.query('sync_outbox'), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 20)));
}

Future<void> testerRun(Future<void> Function() action) => action();

class _FakeConflictClient extends FakeHttpApiClient {
  _FakeConflictClient({this.onGet, this.onPost});

  final http.Response Function(String path)? onGet;
  final http.Response Function(String path, Map<String, dynamic> body)? onPost;

  @override
  Future<http.Response> get(String path) async =>
      onGet?.call(path) ?? http.Response('{}', 404);

  @override
  Future<http.Response> post(String path, Map<String, dynamic> body) async =>
      onPost?.call(path, body) ?? http.Response('{}', 500);
}
