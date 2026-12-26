import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String databasePath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'phone_baseline_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  });

  tearDown(() async {
    if (await databaseExists(databasePath)) await deleteDatabase(databasePath);
  });

  test(
    'fresh database has the V18 phone workflow without rejected tables',
    () async {
      final database = LocalDatabase();
      await database.open(path: databasePath);

      final version = (await database.database.rawQuery('PRAGMA user_version'))
          .single['user_version'];
      expect(version, LocalDatabase.schemaVersion);
      final tables = (await database.database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((row) => row['name'] as String).toSet();
      expect(
        tables,
        containsAll([
          'purchase_orders',
          'purchase_order_lines',
          'sales_orders',
          'shipments',
          'money_receivables',
          'money_payables',
          'production_orders',
          'production_order_components',
          'production_order_operations',
          'production_material_issues',
          'production_material_waste',
        ]),
      );
      expect(tables, isNot(contains('boms')));
      expect(tables, isNot(contains('production_lines')));
      await database.close();
    },
  );

  test(
    'opening a V20 database advances its marker without rewriting user data',
    () async {
      final legacy = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(version: 20),
      );
      await legacy.execute(
        'CREATE TABLE preserved_records (value TEXT NOT NULL)',
      );
      await legacy.insert('preserved_records', {'value': 'keep-me'});
      await legacy.execute('CREATE TABLE boms (id TEXT PRIMARY KEY)');
      await legacy.insert('boms', {'id': 'legacy-bom'});
      await legacy.execute(
        'CREATE TABLE production_lines (id TEXT PRIMARY KEY)',
      );
      await legacy.insert('production_lines', {'id': 'legacy-line'});
      await legacy.close();

      final database = LocalDatabase();
      await database.open(path: databasePath);
      final version = (await database.database.rawQuery('PRAGMA user_version'))
          .single['user_version'];
      expect(version, LocalDatabase.schemaVersion);
      expect(
        (await database.database.query('preserved_records')).single['value'],
        'keep-me',
      );
      expect(
        (await database.database.query('boms')).single['id'],
        'legacy-bom',
      );
      expect(
        (await database.database.query('production_lines')).single['id'],
        'legacy-line',
      );
      await database.close();
    },
  );
}
