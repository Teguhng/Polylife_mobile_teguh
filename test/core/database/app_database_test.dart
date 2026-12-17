import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/core/database/app_database.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('opens SQLite with a query for the journal mode result', () async {
    databaseFactory = databaseFactorySqflitePlugin;
    const channel = MethodChannel('com.tekartik.sqflite');
    var journalModeRead = false;
    final statements = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?) ?? {};
      final sql = args['sql'];
      switch (call.method) {
        case 'getDatabasesPath':
          return '/test/databases';
        case 'openDatabase':
          return {'id': 1};
        case 'execute':
          statements.add(sql as String);
          if (sql == 'PRAGMA journal_mode=WAL') {
            throw PlatformException(
              code: 'sqlite_error',
              message:
                  'Queries can be performed using SQLiteDatabase query '
                  'or rawQuery methods only.',
            );
          }
          return null;
        case 'query':
          if (sql == 'PRAGMA journal_mode=WAL') {
            journalModeRead = true;
            return [
              {'journal_mode': 'wal'},
            ];
          }
          if (sql == 'PRAGMA user_version') {
            return [
              {'user_version': 0},
            ];
          }
          throw StateError('Unexpected database query');
        case 'closeDatabase':
          return null;
        default:
          throw StateError('Unexpected database operation ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final db = await AppDatabase.instance.database;
    addTearDown(db.close);
    expect(db.isOpen, isTrue);
    expect(journalModeRead, isTrue);

    // Match indexes against the schema produced by the real creation callback.
    final tables = <String, Set<String>>{};
    final tablePattern = RegExp(r'CREATE TABLE (\w+)\s*\(([\s\S]+)\)');
    for (final sql in statements) {
      final table = tablePattern.firstMatch(sql);
      if (table != null) {
        tables[table[1]!] = table[2]!
            .split(',')
            .map((column) => column.trim().split(RegExp(r'\s+')).first)
            .toSet();
      }
    }
    expect(tables, isNotEmpty);
    final indexPattern = RegExp(
      r'CREATE INDEX (?:IF NOT EXISTS )?(\w+) ON (\w+)\(([^)]+)\)',
    );
    final indexes = statements.where((sql) => sql.startsWith('CREATE INDEX'));
    expect(indexes, isNotEmpty);
    for (final sql in indexes) {
      final index = indexPattern.firstMatch(sql)!;
      expect(tables, contains(index[2]!), reason: index[1]);
      expect(
        tables[index[2]],
        containsAll(index[3]!.split(',').map((column) => column.trim())),
        reason: index[1],
      );
    }
  });
}
