import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Isolated Phase 10 migration evidence.
///
/// This test never touches the production database or source. It builds
/// temporary SQLite fixtures, exercises the real [LocalDatabase] upgrade
/// callbacks, records structural/data snapshots, and writes a JSON evidence
/// report next to this test file.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  final report = <String, dynamic>{
    'generatedAtUtc': DateTime.now().toUtc().toIso8601String(),
    'schemaVersion': LocalDatabase.schemaVersion,
    'scenarios': <Map<String, dynamic>>[],
  };

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('phase10_migration_');
  });

  tearDownAll(() async {
    final evidence = File(
      'artifacts/phase10/evidence/migration_verification_results.json',
    );
    await evidence.parent.create(recursive: true);
    await evidence.writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
    );
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {
        // Best effort for temporary test fixtures only.
      }
    }
  });

  var sequence = 0;
  String nextPath(String label) {
    sequence += 1;
    final safe = label.replaceAll(RegExp(r'[^a-zA-Z0-9_]+'), '_');
    return '${tempDir.path}${Platform.pathSeparator}${sequence}_$safe.sqlite';
  }

  Future<void> seedFixture(Database db) async {
    const stamp = '2026-01-01T00:00:00Z';
    await db.insert('local_metadata', {
      'key': 'phase10_fixture',
      'value': 'seeded-before-upgrade',
    });
    await db.insert('cash_transactions', {
      'id': 'cash-1',
      'reference': 'CASH-1',
      'direction': 'IN',
      'amount_decimal': '25.00',
      'category': 'OTHER',
      'party_name': 'Walk-in customer',
      'note': 'keep cash row',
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
      'note': 'keep receivable',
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
      'note': 'keep payable',
      'created_at': '2026-01-01',
    });
    await db.insert('money_settlements', {
      'id': 'set-1',
      'reference': 'SET-1',
      'party_type': 'SUPPLIER',
      'target_id': 'ap-1',
      'amount_decimal': '10.00',
      'settled_at': '2026-01-01',
      'note': 'keep settlement',
      'created_at': '2026-01-01',
    });
    await db.insert('suppliers', {
      'id': 'supplier-1',
      'code': 'SUP-1',
      'name': 'Supplier',
      'created_at': stamp,
      'updated_at': stamp,
    });
    await db.insert('purchase_orders', {
      'id': 'po-1',
      'supplier_id': 'supplier-1',
      'reference': 'PO-1',
      'order_date': '2026-01-01',
      'status': 'OPEN',
      'created_at': stamp,
      'updated_at': stamp,
    });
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
      'id': 'prod-order-1',
      'reference': 'MO-1',
      'product_id': 'prod-1',
      'source_location_id': 'loc-1',
      'planned_quantity_decimal': '12.00',
      'status': 'RELEASED',
      'notes': 'keep production order',
      'created_at': stamp,
      'updated_at': stamp,
    });
  }

  Future<bool> hasTable(Database db, String name) async {
    final rows = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [name],
    );
    return rows.isNotEmpty;
  }

  Future<Set<String>> columnNames(Database db, String table) async {
    if (!await hasTable(db, table)) return <String>{};
    return (await db.rawQuery('PRAGMA table_info($table)'))
        .map((row) => row['name']! as String)
        .toSet();
  }

  Future<Set<String>> objectNames(Database db, String type) async {
    return (await db.rawQuery(
      'SELECT name FROM sqlite_master WHERE type = ?',
      [type],
    )).map((row) => row['name']! as String).toSet();
  }

  Future<List<Map<String, Object?>>> schemaRows(Database db) async {
    return db.rawQuery('''
      SELECT type, name, tbl_name, sql
      FROM sqlite_master
      WHERE name NOT LIKE 'sqlite_%'
      ORDER BY type, name
    ''');
  }

  Future<int> userVersion(Database db) async {
    return (await db.rawQuery('PRAGMA user_version')).single['user_version']!
        as int;
  }

  Future<Map<String, dynamic>> fixtureData(Database db) async {
    final cashColumns = await columnNames(db, 'cash_transactions');
    final settlementColumns = await columnNames(db, 'money_settlements');
    final productionColumns = await columnNames(db, 'production_orders');
    final cashRows = await db.query('cash_transactions', orderBy: 'id');
    final settlementRows = await db.query('money_settlements', orderBy: 'id');
    final productionRows = await db.query('production_orders', orderBy: 'id');
    Map<String, Object?> withoutSubmissionKey(Map<String, Object?> row) {
      final copy = Map<String, Object?>.from(row);
      copy.remove('submission_key');
      return copy;
    }

    return {
      'local_metadata': await db.query('local_metadata', orderBy: 'key'),
      'cash_transactions': cashRows,
      'cash_transactions_core': cashRows.map(withoutSubmissionKey).toList(),
      'money_receivables': await db.query(
        'money_receivables',
        orderBy: 'id',
      ),
      'money_payables': await db.query('money_payables', orderBy: 'id'),
      'money_settlements': settlementRows,
      'money_settlements_core': settlementRows
          .map(withoutSubmissionKey)
          .toList(),
      'suppliers': await db.query('suppliers', orderBy: 'id'),
      'purchase_orders': await db.query('purchase_orders', orderBy: 'id'),
      'production_orders': productionRows,
      'cashbox': await hasTable(db, 'cashbox')
          ? await db.query('cashbox', orderBy: 'id')
          : null,
      'columns': {
        'cash_transactions_has_submission_key': cashColumns.contains(
          'submission_key',
        ),
        'money_settlements_has_submission_key': settlementColumns.contains(
          'submission_key',
        ),
        'production_orders_has_production_line': productionColumns.contains(
          'production_line',
        ),
      },
      'cash_transaction_submission_key': cashRows.isEmpty
          ? null
          : cashRows.single['submission_key'],
      'money_settlement_submission_key': settlementRows.isEmpty
          ? null
          : settlementRows.single['submission_key'],
      'production_order_production_line': productionRows.isEmpty
          ? null
          : productionRows.single['production_line'],
    };
  }

  Future<Map<String, dynamic>> schemaState(Database db) async {
    final tables = await objectNames(db, 'table');
    final indexes = await objectNames(db, 'index');
    final triggers = await objectNames(db, 'trigger');
    final cashColumns = await columnNames(db, 'cash_transactions');
    final settlementColumns = await columnNames(db, 'money_settlements');
    final productionColumns = await columnNames(db, 'production_orders');
    return {
      'userVersion': await userVersion(db),
      'tables': tables.toList()..sort(),
      'indexes': indexes.toList()..sort(),
      'triggers': triggers.toList()..sort(),
      'hasCashbox': tables.contains('cashbox'),
      'cashTransactionsHasSubmissionKey': cashColumns.contains(
        'submission_key',
      ),
      'moneySettlementsHasSubmissionKey': settlementColumns.contains(
        'submission_key',
      ),
      'productionOrdersHasProductionLine': productionColumns.contains(
        'production_line',
      ),
      'hasCashTransactionsSubmissionIndex': indexes.contains(
        'cash_transactions_submission_key',
      ),
      'hasMoneySettlementsSubmissionIndex': indexes.contains(
        'money_settlements_submission_key',
      ),
      'hasCashTransactionsNoUpdateTrigger': triggers.contains(
        'cash_transactions_no_update',
      ),
      'hasCashTransactionsNoDeleteTrigger': triggers.contains(
        'cash_transactions_no_delete',
      ),
      'hasMoneySettlementsNoUpdateTrigger': triggers.contains(
        'money_settlements_no_update',
      ),
      'hasMoneySettlementsNoDeleteTrigger': triggers.contains(
        'money_settlements_no_delete',
      ),
      'hasAuditEventsNoUpdateTrigger': triggers.contains(
        'audit_events_no_update',
      ),
      'hasAuditEventsNoDeleteTrigger': triggers.contains(
        'audit_events_no_delete',
      ),
    };
  }

  Future<void> dropColumnIfPresent(
    Database db,
    String table,
    String column,
  ) async {
    final columns = await columnNames(db, table);
    if (columns.contains(column)) {
      await db.execute('ALTER TABLE $table DROP COLUMN $column');
    }
  }

  Future<void> dropCandidateFinanceArtifacts(Database db) async {
    for (final trigger in const [
      'cash_transactions_no_update',
      'cash_transactions_no_delete',
      'money_settlements_no_update',
      'money_settlements_no_delete',
    ]) {
      await db.execute('DROP TRIGGER IF EXISTS $trigger');
    }
    await db.execute(
      'DROP INDEX IF EXISTS cash_transactions_submission_key',
    );
    await db.execute(
      'DROP INDEX IF EXISTS money_settlements_submission_key',
    );
  }

  Future<void> dropAuditTriggers(Database db) async {
    await db.execute('DROP TRIGGER IF EXISTS audit_events_no_update');
    await db.execute('DROP TRIGGER IF EXISTS audit_events_no_delete');
  }

  Future<void> convertToV18Fixture(Database db) async {
    await dropCandidateFinanceArtifacts(db);
    await dropAuditTriggers(db);
    await db.execute('DROP TABLE IF EXISTS cashbox');
    await dropColumnIfPresent(db, 'cash_transactions', 'submission_key');
    await dropColumnIfPresent(db, 'money_settlements', 'submission_key');
    await dropColumnIfPresent(db, 'production_orders', 'production_line');
    await db.execute('PRAGMA user_version = 18');
  }

  Future<Database> openRaw(String path) {
    return databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
  }

  Future<Database> createFreshV23Schema() async {
    final path = nextPath('fresh_v23');
    final db = LocalDatabase();
    await db.open(path: path);
    final freshSchema = await schemaRows(db.database);
    await db.close();
    // Return a raw connection to the same fresh schema for comparison.
    final raw = await openRaw(path);
    expect(await schemaRows(raw), freshSchema);
    return raw;
  }

  Future<void> createCandidateTrigger(Database db, String name) async {
    if (name.startsWith('cash_transactions_')) {
      if (name.endsWith('no_update')) {
        await db.execute('''
          CREATE TRIGGER IF NOT EXISTS cash_transactions_no_update
          BEFORE UPDATE ON cash_transactions
          BEGIN SELECT RAISE(ABORT, 'Posted cash transactions are immutable'); END
        ''');
      } else {
        await db.execute('''
          CREATE TRIGGER IF NOT EXISTS cash_transactions_no_delete
          BEFORE DELETE ON cash_transactions
          BEGIN SELECT RAISE(ABORT, 'Posted cash transactions are immutable'); END
        ''');
      }
    } else {
      if (name.endsWith('no_update')) {
        await db.execute('''
          CREATE TRIGGER IF NOT EXISTS money_settlements_no_update
          BEFORE UPDATE ON money_settlements
          BEGIN SELECT RAISE(ABORT, 'Posted money settlements are immutable'); END
        ''');
      } else {
        await db.execute('''
          CREATE TRIGGER IF NOT EXISTS money_settlements_no_delete
          BEFORE DELETE ON money_settlements
          BEGIN SELECT RAISE(ABORT, 'Posted money settlements are immutable'); END
        ''');
      }
    }
  }

  Future<void> createCandidateIndex(Database db, String name) async {
    if (name == 'cash_transactions_submission_key') {
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS cash_transactions_submission_key
        ON cash_transactions(submission_key) WHERE submission_key IS NOT NULL
      ''');
    } else {
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS money_settlements_submission_key
        ON money_settlements(submission_key) WHERE submission_key IS NOT NULL
      ''');
    }
  }

  test(
    'V18 -> V23 preserves seeded rows and produces the fresh V23 schema',
    () async {
      final path = nextPath('v18_to_v23');
      final created = LocalDatabase();
      await created.open(path: path);
      await seedFixture(created.database);
      await convertToV18Fixture(created.database);
      final beforeData = await fixtureData(created.database);
      final beforeSchema = await schemaState(created.database);
      final beforeSchemaRows = await schemaRows(created.database);
      await created.close();

      final upgraded = LocalDatabase();
      await upgraded.open(path: path);
      final afterData = await fixtureData(upgraded.database);
      final afterSchema = await schemaState(upgraded.database);
      final afterSchemaRows = await schemaRows(upgraded.database);

      final fresh = await createFreshV23Schema();
      final freshSchemaRows = await schemaRows(fresh);
      await fresh.close();

      expect(beforeSchema['userVersion'], 18);
      expect(beforeSchema['hasCashbox'], isFalse);
      expect(beforeSchema['cashTransactionsHasSubmissionKey'], isFalse);
      expect(beforeSchema['moneySettlementsHasSubmissionKey'], isFalse);
      expect(beforeSchema['productionOrdersHasProductionLine'], isFalse);
      expect(beforeSchema['hasCashTransactionsSubmissionIndex'], isFalse);
      expect(beforeSchema['hasMoneySettlementsSubmissionIndex'], isFalse);
      expect(beforeSchema['hasCashTransactionsNoUpdateTrigger'], isFalse);
      expect(beforeSchema['hasCashTransactionsNoDeleteTrigger'], isFalse);
      expect(beforeSchema['hasMoneySettlementsNoUpdateTrigger'], isFalse);
      expect(beforeSchema['hasMoneySettlementsNoDeleteTrigger'], isFalse);
      expect(beforeSchema['hasAuditEventsNoUpdateTrigger'], isFalse);
      expect(beforeSchema['hasAuditEventsNoDeleteTrigger'], isFalse);

      expect(afterSchema['userVersion'], LocalDatabase.schemaVersion);
      expect(afterSchema['hasCashbox'], isTrue);
      expect(afterSchema['cashTransactionsHasSubmissionKey'], isTrue);
      expect(afterSchema['moneySettlementsHasSubmissionKey'], isTrue);
      expect(afterSchema['productionOrdersHasProductionLine'], isTrue);
      expect(afterSchema['hasCashTransactionsSubmissionIndex'], isFalse);
      expect(afterSchema['hasMoneySettlementsSubmissionIndex'], isFalse);
      expect(afterSchema['hasCashTransactionsNoUpdateTrigger'], isFalse);
      expect(afterSchema['hasCashTransactionsNoDeleteTrigger'], isFalse);
      expect(afterSchema['hasMoneySettlementsNoUpdateTrigger'], isFalse);
      expect(afterSchema['hasMoneySettlementsNoDeleteTrigger'], isFalse);
      expect(afterSchema['hasAuditEventsNoUpdateTrigger'], isTrue);
      expect(afterSchema['hasAuditEventsNoDeleteTrigger'], isTrue);
      expect(afterSchemaRows, freshSchemaRows);

      expect(afterData['local_metadata'], beforeData['local_metadata']);
      expect(
        afterData['cash_transactions_core'],
        beforeData['cash_transactions_core'],
      );
      expect(afterData['money_receivables'], beforeData['money_receivables']);
      expect(afterData['money_payables'], beforeData['money_payables']);
      expect(
        afterData['money_settlements_core'],
        beforeData['money_settlements_core'],
      );
      expect(afterData['suppliers'], beforeData['suppliers']);
      expect(afterData['purchase_orders'], beforeData['purchase_orders']);
      expect(afterData['cashbox'], isEmpty);
      expect(
        (afterData['production_orders'] as List).single['reference'],
        'MO-1',
      );
      expect(
        (afterData['production_orders'] as List).single['status'],
        'RELEASED',
      );
      expect(
        (afterData['production_orders'] as List).single['planned_quantity_decimal'],
        '12.00',
      );
      expect(
        (afterData['production_orders'] as List).single['notes'],
        'keep production order',
      );
      expect(afterData['production_order_production_line'], '');
      expect(afterData['cash_transaction_submission_key'], isNull);
      expect(afterData['money_settlement_submission_key'], isNull);
      await upgraded.close();

      // Reopening an already-V23 database performs no further migration.
      final reopened = LocalDatabase();
      await reopened.open(path: path);
      expect(await schemaState(reopened.database), afterSchema);
      expect(await fixtureData(reopened.database), afterData);
      expect(await schemaRows(reopened.database), afterSchemaRows);
      await reopened.close();

      report['scenarios'].add({
        'name': 'v18_to_v23_and_reopen',
        'beforeSchema': beforeSchema,
        'afterSchema': afterSchema,
        'freshSchemaMatched': true,
        'beforeSchemaRowCount': beforeSchemaRows.length,
        'afterSchemaRowCount': afterSchemaRows.length,
        'preserved': {
          'localMetadata': afterData['local_metadata'] == beforeData['local_metadata'],
          'cashTransactions':
              afterData['cash_transactions_core'] ==
              beforeData['cash_transactions_core'],
          'moneyReceivables': afterData['money_receivables'] == beforeData['money_receivables'],
          'moneyPayables': afterData['money_payables'] == beforeData['money_payables'],
          'moneySettlements':
              afterData['money_settlements_core'] ==
              beforeData['money_settlements_core'],
          'suppliers': afterData['suppliers'] == beforeData['suppliers'],
          'purchaseOrders': afterData['purchase_orders'] == beforeData['purchase_orders'],
          'productionOrderCoreFields': true,
          'productionLineDefault': afterData['production_order_production_line'],
        },
        'reopenStable': true,
      });
    },
  );

  test(
    'mid-migration failure rolls back to exact V18 state and retry succeeds',
    () async {
      final path = nextPath('v18_failure_retry');
      final created = LocalDatabase();
      await created.open(path: path);
      await seedFixture(created.database);
      await convertToV18Fixture(created.database);
      await created.close();

      // Inject a schema-name conflict that fails V19 at
      // CREATE UNIQUE INDEX cash_transactions_submission_key, after V19's
      // ensure-finance-storage step has already created cashbox and columns.
      final conflict = await openRaw(path);
      await conflict.execute(
        'CREATE TABLE cash_transactions_submission_key (marker TEXT NOT NULL)',
      );
      await conflict.insert('cash_transactions_submission_key', {
        'marker': 'induced-conflict',
      });
      await conflict.execute('PRAGMA user_version = 18');
      final beforeFailureSchema = await schemaState(conflict);
      final beforeFailureRows = await schemaRows(conflict);
      final beforeFailureData = await fixtureData(conflict);
      await conflict.close();

      var failed = false;
      String failureMessage = '';
      final failedOpen = LocalDatabase();
      try {
        await failedOpen.open(path: path);
      } catch (error) {
        failed = true;
        failureMessage = error.toString();
      } finally {
        await failedOpen.close();
      }
      expect(failed, isTrue);
      expect(failureMessage, isNotEmpty);

      final afterFailure = await openRaw(path);
      final afterFailureSchema = await schemaState(afterFailure);
      final afterFailureRows = await schemaRows(afterFailure);
      final afterFailureData = await fixtureData(afterFailure);
      expect(afterFailureSchema, beforeFailureSchema);
      expect(afterFailureRows, beforeFailureRows);
      expect(afterFailureData, beforeFailureData);
      expect(afterFailureSchema['userVersion'], 18);
      expect(afterFailureSchema['hasCashbox'], isFalse);
      expect(afterFailureSchema['cashTransactionsHasSubmissionKey'], isFalse);
      expect(afterFailureSchema['moneySettlementsHasSubmissionKey'], isFalse);
      expect(afterFailureSchema['productionOrdersHasProductionLine'], isFalse);
      expect(
        (await afterFailure.query('cash_transactions_submission_key')).single['marker'],
        'induced-conflict',
      );
      // Remove the injected conflict and retry the same upgrade.
      await afterFailure.execute('DROP TABLE cash_transactions_submission_key');
      await afterFailure.close();

      final retried = LocalDatabase();
      await retried.open(path: path);
      final retrySchema = await schemaState(retried.database);
      final retrySchemaRows = await schemaRows(retried.database);
      final retryData = await fixtureData(retried.database);
      expect(retrySchema['userVersion'], LocalDatabase.schemaVersion);
      expect(retrySchema['hasCashbox'], isTrue);
      expect(retrySchema['cashTransactionsHasSubmissionKey'], isTrue);
      expect(retrySchema['moneySettlementsHasSubmissionKey'], isTrue);
      expect(retrySchema['productionOrdersHasProductionLine'], isTrue);
      expect(retrySchema['hasCashTransactionsSubmissionIndex'], isFalse);
      expect(retrySchema['hasMoneySettlementsSubmissionIndex'], isFalse);
      expect(retrySchema['hasCashTransactionsNoUpdateTrigger'], isFalse);
      expect(retrySchema['hasCashTransactionsNoDeleteTrigger'], isFalse);
      expect(retrySchema['hasMoneySettlementsNoUpdateTrigger'], isFalse);
      expect(retrySchema['hasMoneySettlementsNoDeleteTrigger'], isFalse);
      expect(retrySchema['hasAuditEventsNoUpdateTrigger'], isTrue);
      expect(retrySchema['hasAuditEventsNoDeleteTrigger'], isTrue);
      expect(
        retryData['cash_transactions_core'],
        beforeFailureData['cash_transactions_core'],
      );
      expect(retryData['money_receivables'], beforeFailureData['money_receivables']);
      expect(retryData['money_payables'], beforeFailureData['money_payables']);
      expect(
        retryData['money_settlements_core'],
        beforeFailureData['money_settlements_core'],
      );
      expect(retryData['purchase_orders'], beforeFailureData['purchase_orders']);
      expect(retryData['cashbox'], isEmpty);
      expect(retryData['production_order_production_line'], '');

      final fresh = await createFreshV23Schema();
      final freshSchemaRows = await schemaRows(fresh);
      await fresh.close();
      expect(retrySchemaRows, freshSchemaRows);
      await retried.close();

      report['scenarios'].add({
        'name': 'mid_migration_failure_rollback_and_retry',
        'injectedFailure': 'V19 unique-index name conflict after cashbox/columns step',
        'failedAsExpected': failed,
        'failureMessage': failureMessage,
        'rollbackExactSchema': true,
        'rollbackExactData': true,
        'postFailureUserVersion': afterFailureSchema['userVersion'],
        'postFailureHasCashbox': afterFailureSchema['hasCashbox'],
        'postFailureHasSubmissionKeys':
            afterFailureSchema['cashTransactionsHasSubmissionKey'] ||
            afterFailureSchema['moneySettlementsHasSubmissionKey'],
        'retryUserVersion': retrySchema['userVersion'],
        'retryMatchesFreshV23Schema': true,
        'retryPreservedRows': true,
      });
    },
  );

  final partialScenarios = <Map<String, dynamic>>[
    {
      'name': 'partial_none',
      'cashbox': false,
      'cashKey': false,
      'settlementKey': false,
      'cashIndex': false,
      'settlementIndex': false,
      'triggers': <String>[],
    },
    {
      'name': 'partial_cashbox_only',
      'cashbox': true,
      'cashKey': false,
      'settlementKey': false,
      'cashIndex': false,
      'settlementIndex': false,
      'triggers': <String>[],
    },
    {
      'name': 'partial_cash_key_index_and_triggers',
      'cashbox': false,
      'cashKey': true,
      'settlementKey': false,
      'cashKeyValue': 'legacy-cash-key',
      'cashIndex': true,
      'settlementIndex': false,
      'triggers': <String>[
        'cash_transactions_no_update',
        'cash_transactions_no_delete',
        'money_settlements_no_update',
        'money_settlements_no_delete',
      ],
    },
    {
      'name': 'partial_settlement_key_index_and_triggers',
      'cashbox': true,
      'cashKey': false,
      'settlementKey': true,
      'settlementKeyValue': 'legacy-settlement-key',
      'cashIndex': false,
      'settlementIndex': true,
      'triggers': <String>[
        'cash_transactions_no_update',
        'money_settlements_no_delete',
      ],
    },
    {
      'name': 'all_v21_candidate_artifacts',
      'cashbox': true,
      'cashKey': true,
      'settlementKey': true,
      'cashKeyValue': 'all-cash-key',
      'settlementKeyValue': 'all-settlement-key',
      'cashIndex': true,
      'settlementIndex': true,
      'triggers': <String>[
        'cash_transactions_no_update',
        'cash_transactions_no_delete',
        'money_settlements_no_update',
        'money_settlements_no_delete',
      ],
    },
  ];

  test('partial V21 fixtures normalize, preserve data, and are idempotent', () async {
    final fresh = await createFreshV23Schema();
    final freshSchemaRows = await schemaRows(fresh);
    await fresh.close();

    for (final scenario in partialScenarios) {
      final name = scenario['name']! as String;
      final basePath = nextPath('v21_base_$name');
      final created = LocalDatabase();
      await created.open(path: basePath);
      final db = created.database;
      await seedFixture(db);
      await dropCandidateFinanceArtifacts(db);
      await dropColumnIfPresent(db, 'production_orders', 'production_line');

      final hasCashbox = scenario['cashbox']! as bool;
      if (hasCashbox) {
        await db.insert('cashbox', {
          'id': 1,
          'opening_balance_decimal': '75.00',
          'created_at': '2026-01-01',
        });
      } else {
        await db.execute('DROP TABLE IF EXISTS cashbox');
      }

      final cashKey = scenario['cashKey']! as bool;
      if (!cashKey) {
        await dropColumnIfPresent(db, 'cash_transactions', 'submission_key');
      } else if (scenario['cashKeyValue'] != null) {
        await db.update(
          'cash_transactions',
          {'submission_key': scenario['cashKeyValue']},
          where: 'id = ?',
          whereArgs: ['cash-1'],
        );
      }

      final settlementKey = scenario['settlementKey']! as bool;
      if (!settlementKey) {
        await dropColumnIfPresent(db, 'money_settlements', 'submission_key');
      } else if (scenario['settlementKeyValue'] != null) {
        await db.update(
          'money_settlements',
          {'submission_key': scenario['settlementKeyValue']},
          where: 'id = ?',
          whereArgs: ['set-1'],
        );
      }

      if (scenario['cashIndex']! as bool) {
        await createCandidateIndex(db, 'cash_transactions_submission_key');
      }
      if (scenario['settlementIndex']! as bool) {
        await createCandidateIndex(db, 'money_settlements_submission_key');
      }
      for (final trigger in scenario['triggers']! as List<String>) {
        await createCandidateTrigger(db, trigger);
      }
      await db.execute('PRAGMA user_version = 21');
      final beforeSchema = await schemaState(db);
      final beforeData = await fixtureData(db);
      await created.close();

      final pathA = nextPath('v21_a_$name');
      final pathB = nextPath('v21_b_$name');
      await File(basePath).copy(pathA);
      await File(basePath).copy(pathB);

      Future<Map<String, dynamic>> upgradeAndReopen(String path) async {
        final upgraded = LocalDatabase();
        await upgraded.open(path: path);
        final firstSchema = await schemaState(upgraded.database);
        final firstRows = await schemaRows(upgraded.database);
        final firstData = await fixtureData(upgraded.database);
        expect(firstRows, freshSchemaRows);
        await upgraded.close();

        final reopened = LocalDatabase();
        await reopened.open(path: path);
        expect(await schemaState(reopened.database), firstSchema);
        expect(await schemaRows(reopened.database), firstRows);
        expect(await fixtureData(reopened.database), firstData);
        await reopened.close();
        return {
          'schema': firstSchema,
          'schemaRows': firstRows,
          'data': firstData,
        };
      }

      final first = await upgradeAndReopen(pathA);
      final second = await upgradeAndReopen(pathB);

      final schema = first['schema']! as Map<String, dynamic>;
      final data = first['data']! as Map<String, dynamic>;
      expect(schema, second['schema']);
      expect(first['schemaRows'], second['schemaRows']);
      expect(data, second['data']);
      expect(schema['userVersion'], LocalDatabase.schemaVersion);
      expect(schema['hasCashbox'], isTrue);
      expect(schema['cashTransactionsHasSubmissionKey'], isTrue);
      expect(schema['moneySettlementsHasSubmissionKey'], isTrue);
      expect(schema['productionOrdersHasProductionLine'], isTrue);
      expect(schema['hasCashTransactionsSubmissionIndex'], isFalse);
      expect(schema['hasMoneySettlementsSubmissionIndex'], isFalse);
      expect(schema['hasCashTransactionsNoUpdateTrigger'], isFalse);
      expect(schema['hasCashTransactionsNoDeleteTrigger'], isFalse);
      expect(schema['hasMoneySettlementsNoUpdateTrigger'], isFalse);
      expect(schema['hasMoneySettlementsNoDeleteTrigger'], isFalse);
      expect(schema['hasAuditEventsNoUpdateTrigger'], isTrue);
      expect(schema['hasAuditEventsNoDeleteTrigger'], isTrue);
      expect(
        data['cash_transactions_core'],
        beforeData['cash_transactions_core'],
      );
      expect(data['money_receivables'], beforeData['money_receivables']);
      expect(data['money_payables'], beforeData['money_payables']);
      expect(
        data['money_settlements_core'],
        beforeData['money_settlements_core'],
      );
      expect(data['purchase_orders'], beforeData['purchase_orders']);
      expect(data['production_order_production_line'], '');

      if (hasCashbox) {
        expect(
          (data['cashbox'] as List).single['opening_balance_decimal'],
          '75.00',
        );
      } else {
        expect(data['cashbox'], isEmpty);
      }
      if (cashKey) {
        expect(
          data['cash_transaction_submission_key'],
          scenario['cashKeyValue'],
        );
      } else {
        expect(data['cash_transaction_submission_key'], isNull);
      }
      if (settlementKey) {
        expect(
          data['money_settlement_submission_key'],
          scenario['settlementKeyValue'],
        );
      } else {
        expect(data['money_settlement_submission_key'], isNull);
      }

      report['scenarios'].add({
        'name': 'v21_$name',
        'beforeSchema': beforeSchema,
        'beforeDataSummary': {
          'cashboxRows': beforeData['cashbox'],
          'cashKeyValue': beforeData['cash_transaction_submission_key'],
          'settlementKeyValue':
              beforeData['money_settlement_submission_key'],
        },
        'afterSchema': schema,
        'afterMatchesFreshV23Schema': true,
        'preservedDataChecks': {
          'cashTransactions':
              data['cash_transactions_core'] ==
              beforeData['cash_transactions_core'],
          'moneyReceivables': data['money_receivables'] == beforeData['money_receivables'],
          'moneyPayables': data['money_payables'] == beforeData['money_payables'],
          'moneySettlements':
              data['money_settlements_core'] ==
              beforeData['money_settlements_core'],
          'purchaseOrders': data['purchase_orders'] == beforeData['purchase_orders'],
          'productionOrder': true,
          'cashboxRows': data['cashbox'],
          'cashKeyValue': data['cash_transaction_submission_key'],
          'settlementKeyValue': data['money_settlement_submission_key'],
          'productionLineDefault': data['production_order_production_line'],
        },
        'twoIndependentUpgradesEqual': true,
        'sameFileReopenStable': true,
      });

      await File(basePath).delete();
      await File(pathA).delete();
      await File(pathB).delete();
    }
  });
}
