import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String path;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    path =
        '${await getDatabasesPath()}${Platform.pathSeparator}phase8_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  });
  tearDown(() async {
    if (await databaseExists(path)) await deleteDatabase(path);
  });

  Future<void> seed(Database db) async {
    await db.insert('cash_transactions', {
      'id': 'cash-1',
      'reference': 'CASH-1',
      'direction': 'IN',
      'amount_decimal': '25.00',
      'category': 'OTHER',
      'occurred_at': '2026-01-01',
      'created_at': '2026-01-01',
    });
    await db.insert('money_receivables', {
      'id': 'ar-1',
      'reference': 'AR-1',
      'customer_name': 'Customer',
      'source': 'MANUAL',
      'source_id': 'ar-source',
      'amount_decimal': '140.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'created_at': '2026-01-01',
    });
    await db.insert('money_payables', {
      'id': 'ap-1',
      'reference': 'AP-1',
      'supplier_name': 'Supplier',
      'source': 'MANUAL',
      'source_id': 'ap-source',
      'amount_decimal': '50.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'created_at': '2026-01-01',
    });
    await db.insert('money_settlements', {
      'id': 'set-1',
      'reference': 'SET-1',
      'party_type': 'SUPPLIER',
      'target_id': 'ap-1',
      'amount_decimal': '10.00',
      'settled_at': '2026-01-01',
      'created_at': '2026-01-01',
    });
  }

  Future<void> stripCandidateFinance(Database db, int version) async {
    for (final name in [
      'cash_transactions_no_update',
      'cash_transactions_no_delete',
      'money_settlements_no_update',
      'money_settlements_no_delete',
    ]) {
      await db.execute('DROP TRIGGER IF EXISTS $name');
    }
    await db.execute('DROP INDEX IF EXISTS cash_transactions_submission_key');
    await db.execute('DROP INDEX IF EXISTS money_settlements_submission_key');
    await db.execute('DROP TABLE IF EXISTS cashbox');
    await db.execute(
      'ALTER TABLE cash_transactions DROP COLUMN submission_key',
    );
    await db.execute(
      'ALTER TABLE money_settlements DROP COLUMN submission_key',
    );
    await db.execute('PRAGMA user_version = $version');
  }

  test('fresh database creates final schema and legacy finance operations are available', () async {
    final db = LocalDatabase();
    await db.open(path: path);
    expect(
      (await db.database.rawQuery('PRAGMA user_version'))
          .single['user_version'],
      LocalDatabase.schemaVersion,
    );
    expect(await db.database.query('cashbox'), isEmpty);
    final triggers = (await db.database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='trigger'",
    )).map((r) => r['name']).toSet();
    expect(triggers, isNot(contains('cash_transactions_no_delete')));
    await db.close();
  });

  for (final version in [18, 20]) {
    test(
      'V$version -> V22 preserves finance records and OPEN purchasing',
      () async {
        final created = LocalDatabase();
        await created.open(path: path);
        await seed(created.database);
        await created.database.insert('suppliers', {
          'id': 'supplier-missing',
          'code': 'SUP-1',
          'name': 'Supplier',
          'created_at': '2026-01-01',
          'updated_at': '2026-01-01',
        });
        await created.database.insert('purchase_orders', {
          'id': 'po-1',
          'supplier_id': 'supplier-missing',
          'reference': 'PO-1',
          'order_date': '2026-01-01',
          'status': 'OPEN',
          'created_at': '2026-01-01',
          'updated_at': '2026-01-01',
        });
        await stripCandidateFinance(created.database, version);
        await created.close();
        final upgraded = LocalDatabase();
        await upgraded.open(path: path);
        final db = upgraded.database;
        expect(
          (await db.rawQuery('PRAGMA user_version')).single['user_version'],
          LocalDatabase.schemaVersion,
        );
        expect(
          (await db.query('cash_transactions')).single['amount_decimal'],
          '25.00',
        );
        expect(
          (await db.query('money_settlements')).single['amount_decimal'],
          '10.00',
        );
        expect((await db.query('money_receivables')).single['status'], 'OPEN');
        expect((await db.query('money_payables')).single['status'], 'OPEN');
        expect((await db.query('purchase_orders')).single['status'], 'OPEN');
        final indexes = (await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='index'",
        )).map((r) => r['name']).toSet();
        expect(indexes, isNot(contains('cash_transactions_submission_key')));
        expect(indexes, isNot(contains('money_settlements_submission_key')));
        final triggers = (await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='trigger'",
        )).map((r) => r['name']).toSet();
        expect(triggers, isNot(contains('cash_transactions_no_delete')));
        await upgraded.close();
      },
    );
  }

  test(
    'V21 candidate cashbox and retry-key data survive V22 neutralization',
    () async {
      final created = LocalDatabase();
      await created.open(path: path);
      await seed(created.database);
      await created.database.insert('cashbox', {
        'id': 1,
        'opening_balance_decimal': '75.00',
        'created_at': '2026-01-01',
      });
      await created.database.update(
        'cash_transactions',
        {'submission_key': 'legacy-key'},
        where: 'id = ?',
        whereArgs: ['cash-1'],
      );
      await created.database.execute('PRAGMA user_version = 21');
      await created.close();
      final upgraded = LocalDatabase();
      await upgraded.open(path: path);
      final db = upgraded.database;
      expect(
        (await db.query('cashbox')).single['opening_balance_decimal'],
        '75.00',
      );
      expect(
        (await db.query('cash_transactions')).single['submission_key'],
        'legacy-key',
      );
      expect(
        (await db.query('money_settlements')).single['amount_decimal'],
        '10.00',
      );
      final triggers = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='trigger'",
      )).map((r) => r['name']).toSet();
      expect(triggers, isNot(contains('cash_transactions_no_delete')));
      await upgraded.close();
    },
  );

  test(
    'V22 database gains the production-line column without losing orders',
    () async {
      final created = LocalDatabase();
      await created.open(path: path);
      final db = created.database;
      const stamp = '2026-01-01T00:00:00Z';
      await db.insert('product_categories', {
        'id': 'cat-1',
        'code': 'FG',
        'name': 'Finished',
        'active': 1,
      });
      await db.insert('units', {
        'id': 'unit-1',
        'code': 'EA',
        'name': 'Each',
        'dimension': 'COUNT',
      });
      await db.insert('products', {
        'id': 'prod-1',
        'sku': 'CUP-1',
        'name': 'Paper cups',
        'category_id': 'cat-1',
        'base_unit_id': 'unit-1',
        'description': '',
        'active': 1,
        'published': 0,
        'is_raw': 0,
        'updated_at': stamp,
      });
      await db.insert('warehouses', {
        'id': 'wh-1',
        'code': 'MAIN',
        'name': 'Main',
        'active': 1,
      });
      await db.insert('storage_locations', {
        'id': 'loc-1',
        'warehouse_id': 'wh-1',
        'code': 'A1',
        'name': 'Line A',
        'active': 1,
      });
      await db.insert('production_orders', {
        'id': 'po-legacy',
        'reference': 'PO-LEGACY',
        'product_id': 'prod-1',
        'source_location_id': 'loc-1',
        'planned_quantity_decimal': '12.00',
        'status': 'RELEASED',
        'notes': 'keep',
        'created_at': stamp,
        'updated_at': stamp,
      });
      // Model a real V22 database: the production-line column does not exist.
      await db.execute(
        'ALTER TABLE production_orders DROP COLUMN production_line',
      );
      await db.execute('PRAGMA user_version = 22');
      await created.close();

      final upgraded = LocalDatabase();
      await upgraded.open(path: path);
      final after = upgraded.database;
      expect(
        (await after.rawQuery('PRAGMA user_version')).single['user_version'],
        LocalDatabase.schemaVersion,
      );
      final columns = (await after.rawQuery(
        'PRAGMA table_info(production_orders)',
      )).map((row) => row['name']).toSet();
      expect(columns, contains('production_line'));
      final order = (await after.query('production_orders')).single;
      expect(order['reference'], 'PO-LEGACY');
      expect(order['status'], 'RELEASED');
      expect(order['planned_quantity_decimal'], '12.00');
      expect(order['notes'], 'keep');
      expect(order['production_line'], '');
      await upgraded.close();
    },
  );
}
