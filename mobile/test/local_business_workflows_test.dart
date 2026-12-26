import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/data/local_inventory_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late LocalInventoryRepository inventory;
  late String databasePath;
  const productId = 'product-fg';
  const customerId = 'customer-1';
  const locationId = 'location-1';

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}local_business_workflows_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    final ownerAuth = await seedLocalOwner(localDatabase);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: ownerAuth,
    );
    inventory = LocalInventoryRepository(
      localDatabase,
      authorization: ownerAuth,
    );
    await localDatabase.database.insert('product_categories', {
      'id': 'category-fg',
      'code': 'FG',
      'name': 'Finished goods',
      'active': 1,
    });
    await localDatabase.database.insert('units', {
      'id': 'unit-each',
      'code': 'EA',
      'name': 'Each',
      'dimension': 'COUNT',
    });
    await localDatabase.database.insert('products', {
      'id': productId,
      'sku': 'FG-1',
      'name': 'Finished product',
      'category_id': 'category-fg',
      'base_unit_id': 'unit-each',
      'description': '',
      'active': 1,
      'published': 0,
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await localDatabase.database.insert('customers', {
      'id': customerId,
      'code': 'CUS-1',
      'name': 'Customer One',
      'active': 1,
      'created_at': DateTime.utc(2025).toIso8601String(),
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await localDatabase.database.insert('warehouses', {
      'id': 'warehouse-1',
      'code': 'WH-1',
      'name': 'Warehouse',
      'active': 1,
    });
    await localDatabase.database.insert('storage_locations', {
      'id': locationId,
      'warehouse_id': 'warehouse-1',
      'code': 'LOC-1',
      'name': 'Main',
      'active': 1,
    });
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test('production progress and finished receipts post atomically', () async {
    final orderId = await repository.createProductionOrder(
      reference: 'PROD-100',
      productId: productId,
      sourceLocationId: locationId,
      plannedQuantity: Decimal.parse('20'),
      operations: const [
        LocalProductionOperationSpec(name: 'Press'),
        LocalProductionOperationSpec(name: 'Pack', optional: true),
      ],
    );
    expect((await repository.listProductionOrders()).single['status'], 'DRAFT');
    await repository.releaseProductionOrder(orderId);
    final listedOrder = (await repository.listProductionOrders()).single;
    final operations = listedOrder['operations']! as List<Map<String, Object?>>;
    final pressId = operations[0]['id']! as String;
    final packId = operations[1]['id']! as String;

    await expectLater(
      repository.recordProductionProgress(
        orderId: orderId,
        operationId: packId,
        quantity: Decimal.parse('2'),
        occurredAt: DateTime.utc(2025, 1, 2),
      ),
      throwsA(isA<StateError>()),
    );
    final progressId = await repository.recordProductionProgress(
      orderId: orderId,
      operationId: pressId,
      quantity: Decimal.parse('10.125'),
      occurredAt: DateTime.utc(2025, 1, 2),
      submissionKey: 'progress-once',
    );
    expect(
      await repository.recordProductionProgress(
        orderId: orderId,
        operationId: pressId,
        quantity: Decimal.parse('10.125'),
        occurredAt: DateTime.utc(2025, 1, 2),
        submissionKey: 'progress-once',
      ),
      progressId,
    );
    await repository.completeProductionOperation(
      orderId: orderId,
      operationId: pressId,
    );
    await repository.recordProductionProgress(
      orderId: orderId,
      operationId: packId,
      quantity: Decimal.parse('10'),
      occurredAt: DateTime.utc(2025, 1, 3),
    );
    await repository.completeProductionOperation(
      orderId: orderId,
      operationId: packId,
    );
    final resultId = await repository.recordProductionResult(
      orderId: orderId,
      goodQuantity: Decimal.parse('8.5'),
      scrapQuantity: Decimal.parse('1'),
      occurredAt: DateTime.utc(2025, 1, 3),
      submissionKey: 'result-once',
    );
    final receiptId = await repository.receiveFinishedGoods(
      productionResultId: resultId,
      reference: 'FG-RCPT-1',
      quantity: Decimal.parse('5.25'),
      destinationLocationId: locationId,
      receivedAt: DateTime.utc(2025, 1, 4),
    );
    expect(receiptId, isNotEmpty);
    expect(
      await inventory.balanceFor(productId: productId, locationId: locationId),
      Decimal.parse('5.25'),
    );
    await expectLater(
      repository.completeProductionOrder(orderId),
      throwsA(isA<StateError>()),
    );
    await repository.receiveFinishedGoods(
      productionResultId: resultId,
      reference: 'FG-RCPT-2',
      quantity: Decimal.parse('3.25'),
      destinationLocationId: locationId,
      receivedAt: DateTime.utc(2025, 1, 5),
    );
    await repository.completeProductionOrder(orderId);
    expect(
      (await repository.listProductionOrders()).single['status'],
      'COMPLETED',
    );

    await expectLater(
      repository.receiveFinishedGoods(
        productionResultId: resultId,
        reference: 'FG-RCPT-OVER',
        quantity: Decimal.parse('1'),
        destinationLocationId: locationId,
        receivedAt: DateTime.utc(2025, 1, 6),
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await localDatabase.database.query('finished_goods_receipts'),
      hasLength(2),
    );
    expect(await localDatabase.database.query('stock_movements'), hasLength(2));
    expect(
      await inventory.balanceFor(productId: productId, locationId: locationId),
      Decimal.parse('8.5'),
    );
  });

  test(
    'shipments support partial delivery and rollback over-shipment or shortage',
    () async {
      await inventory.postMovement(
        reference: 'OPEN-1',
        movementType: 'OPENING',
        postedAt: DateTime.utc(2025, 1, 1),
        entries: [
          LocalStockEntry(
            productId: productId,
            locationId: locationId,
            baseUnitCode: 'EA',
            quantityDelta: Decimal.parse('7'),
          ),
        ],
        reason: '',
      );
      final orderId = await repository.createSalesOrder(
        reference: 'SO-100',
        customerId: customerId,
        orderDate: DateTime.utc(2025, 1, 1),
        lines: [
          LocalSalesOrderLine(
            productId: productId,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('3.2'),
          ),
        ],
      );
      final orderLine = (await localDatabase.database.query(
        'sales_order_lines',
      )).single;
      final orderLineId = orderLine['id']! as String;
      expect((await repository.listSalesOrders()).single['status'], 'DRAFT');
      await repository.confirmSalesOrder(orderId);

      await repository.createShipment(
        orderId: orderId,
        reference: 'SHIP-1',
        shipmentDate: DateTime.utc(2025, 1, 10),
        sourceLocationId: locationId,
        lines: [
          LocalShipmentLine(
            orderLineId: orderLineId,
            quantity: Decimal.parse('4'),
          ),
        ],
      );
      await expectLater(
        repository.createShipment(
          orderId: orderId,
          reference: 'SHIP-1',
          shipmentDate: DateTime.utc(2025, 1, 10),
          sourceLocationId: locationId,
          lines: [
            LocalShipmentLine(
              orderLineId: orderLineId,
              quantity: Decimal.parse('1'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        repository.createShipment(
          orderId: orderId,
          reference: 'SHIP-SHORT',
          shipmentDate: DateTime.utc(2025, 1, 11),
          sourceLocationId: locationId,
          lines: [
            LocalShipmentLine(
              orderLineId: orderLineId,
              quantity: Decimal.parse('4'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      expect(await localDatabase.database.query('shipments'), hasLength(1));
      expect(
        await inventory.balanceFor(
          productId: productId,
          locationId: locationId,
        ),
        Decimal.parse('3'),
      );

      await inventory.postMovement(
        reference: 'RECEIPT-2',
        movementType: 'RECEIPT',
        postedAt: DateTime.utc(2025, 1, 12),
        entries: [
          LocalStockEntry(
            productId: productId,
            locationId: locationId,
            baseUnitCode: 'EA',
            quantityDelta: Decimal.parse('3'),
          ),
        ],
        reason: 'test restock',
      );
      await repository.createShipment(
        orderId: orderId,
        reference: 'SHIP-2',
        shipmentDate: DateTime.utc(2025, 1, 13),
        sourceLocationId: locationId,
        lines: [
          LocalShipmentLine(
            orderLineId: orderLineId,
            quantity: Decimal.parse('6'),
          ),
        ],
      );
      expect(
        (await repository.listSalesOrders()).single['status'],
        'COMPLETED',
      );
      expect(
        await inventory.balanceFor(
          productId: productId,
          locationId: locationId,
        ),
        Decimal.zero,
      );
      await expectLater(
        repository.createShipment(
          orderId: orderId,
          reference: 'SHIP-OVER',
          shipmentDate: DateTime.utc(2025, 1, 14),
          sourceLocationId: locationId,
          lines: [
            LocalShipmentLine(
              orderLineId: orderLineId,
              quantity: Decimal.parse('0.1'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      expect(await localDatabase.database.query('shipments'), hasLength(2));
    },
  );

  test(
    'monthly expenses preserve missing versus confirmed zero and reject water',
    () async {
      final month = DateTime.utc(2025, 3, 5);
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 3,
        expenseType: 'LABOR',
        amount: Decimal.zero,
        expenseDate: month,
        description: 'Confirmed no labor expense',
        reference: 'EXP-LABOR',
      );
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 3,
        expenseType: 'ELECTRICITY',
        amount: Decimal.parse('100.25'),
        expenseDate: month,
        description: 'Electricity',
      );
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 3,
        expenseType: 'MAINTENANCE',
        amount: Decimal.parse('10'),
        expenseDate: month,
        description: 'Maintenance',
      );
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 3,
        expenseType: 'OTHER_INDUSTRIAL',
        amount: Decimal.parse('2'),
        expenseDate: month,
        description: 'Other approved operating expense',
      );
      await expectLater(
        repository.recordMonthlyExpense(
          year: 2025,
          month: 3,
          expenseType: 'WATER',
          amount: Decimal.parse('40'),
          expenseDate: month,
          description: 'Water is not a supported expense category',
        ),
        throwsA(isA<StateError>()),
      );
      final march = await repository.monthlyOperationsSummary(
        year: 2025,
        month: 3,
      );
      expect(march['missingExpenseTypes'], isEmpty);
      expect(march['operatingExpenses'], '112.25');
      expect(march, isNot(contains('waterExcludedFromProfit')));
      expect(march['taxExpense'], '0.00');
      expect(march['monthlyResult'], '-112.25');
      expect(march['isComplete'], isTrue);
      expect(march['profitBlockers'], isEmpty);

      final april = await repository.monthlyOperationsSummary(
        year: 2025,
        month: 4,
      );
      expect(april['missingExpenseTypes'], contains('LABOR'));
      expect(april['recordedExpenseTypes'], isEmpty);
      expect(april['operatingExpenses'], '0.00');
    },
  );

  test(
    'expense references are generated per month and explicit ones are kept',
    () async {
      final date = DateTime.utc(2025, 7, 10);
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 7,
        expenseType: 'LABOR',
        amount: Decimal.parse('10'),
        expenseDate: date,
        description: 'First',
      );
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 7,
        expenseType: 'ELECTRICITY',
        amount: Decimal.parse('20'),
        expenseDate: date,
        description: 'Second',
        reference: 'INVOICE-42',
      );
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 7,
        expenseType: 'MAINTENANCE',
        amount: Decimal.parse('30'),
        expenseDate: date,
        description: 'Third',
      );
      final rows = await repository.listMonthlyExpenses(year: 2025, month: 7);
      final refs = rows
          .map((row) => row['reference']! as String)
          .toSet()
          .toList();
      expect(refs, containsAll({'EXP-202507-0001', 'EXP-202507-0002'}));
      expect(refs, contains('INVOICE-42'));

      final augustDate = DateTime.utc(2025, 8, 10);
      await repository.recordMonthlyExpense(
        year: 2025,
        month: 8,
        expenseType: 'LABOR',
        amount: Decimal.parse('10'),
        expenseDate: augustDate,
        description: 'August',
      );
      final august = await repository.listMonthlyExpenses(year: 2025, month: 8);
      expect(august.single['reference'], 'EXP-202508-0001');
    },
  );

  test('shipped revenue is attributed to shipment month but COGS remains unavailable', () async {
    await inventory.postMovement(
      reference: 'OPEN-REVENUE',
      movementType: 'OPENING',
      postedAt: DateTime.utc(2025, 2, 1),
      entries: [
        LocalStockEntry(
          productId: productId,
          locationId: locationId,
          baseUnitCode: 'EA',
          quantityDelta: Decimal.parse('2'),
        ),
      ],
      reason: '',
    );
    final orderId = await repository.createSalesOrder(
      reference: 'SO-REVENUE',
      customerId: customerId,
      orderDate: DateTime.utc(2025, 2, 1),
      lines: [
        LocalSalesOrderLine(
          productId: productId,
          quantity: Decimal.parse('1.25'),
          unitPrice: Decimal.parse('3.2'),
        ),
      ],
    );
    final orderLineId =
        (await localDatabase.database.query('sales_order_lines')).single['id']!
            as String;
    await repository.confirmSalesOrder(orderId);
    await repository.createShipment(
      orderId: orderId,
      reference: 'SHIP-REVENUE',
      shipmentDate: DateTime.utc(2025, 2, 15),
      sourceLocationId: locationId,
      lines: [
        LocalShipmentLine(
          orderLineId: orderLineId,
          quantity: Decimal.parse('1.25'),
        ),
      ],
    );

    final summary = await repository.monthlyOperationsSummary(
      year: 2025,
      month: 2,
    );
    expect(summary['revenueFromShipments'], '4.00');
    expect(summary['cogs'], isNull);
    expect(summary['monthlyResult'], isNull);
    expect(
      summary['profitBlockers'],
      contains(
        'No local authoritative product material-cost snapshots exist; shipped COGS and profit cannot be calculated.',
      ),
    );
  });

  test(
    'v3 database migration preserves expenses and rejects water records',
    () async {
      final db = localDatabase.database;
      await downgradeToVersionFive(db);
      await db.execute('''
      CREATE TABLE monthly_expenses_v3 (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
        month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
        expense_type TEXT NOT NULL CHECK (
          expense_type IN ('LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL', 'TAX')
        ),
        profit_treatment TEXT NOT NULL DEFAULT 'INCLUDED' CHECK (
          profit_treatment IN ('INCLUDED', 'EXCLUDED', 'REVIEW')
        ),
        amount_decimal TEXT NOT NULL DEFAULT '0.00',
        status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
        expense_date TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL,
        reversal_reason TEXT NOT NULL DEFAULT '',
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
      await db.insert('monthly_expenses_v3', {
        'id': 'legacy-expense',
        'year': 2024,
        'month': 12,
        'expense_type': 'LABOR',
        'profit_treatment': 'INCLUDED',
        'amount_decimal': '0.00',
        'status': 'ACTIVE',
        'expense_date': '2024-12-01',
        'reference': 'LEGACY-ZERO',
        'description': 'Confirmed historical zero',
        'reversal_reason': '',
        'created_at': DateTime.utc(2024, 12).toIso8601String(),
      });
      await db.execute('DROP TABLE monthly_expenses');
      await db.execute(
        'ALTER TABLE monthly_expenses_v3 RENAME TO monthly_expenses',
      );
      for (final table in [
        'shipment_lines',
        'shipments',
        'sales_order_lines',
        'sales_orders',
        'finished_goods_receipts',
        'production_results',
        'production_progress',
        'production_order_operations',
        'production_orders',
      ]) {
        await db.execute('DROP TABLE $table');
      }
      await db.execute('DROP TABLE excluded_legacy_expenses');
      await db.execute('PRAGMA user_version = 3');
      await localDatabase.close();

      localDatabase = LocalDatabase();
      await localDatabase.open(path: databasePath);
      repository = LocalBusinessRepository(
        localDatabase,
        authorization: await seedLocalOwner(localDatabase),
      );
      final preserved = await localDatabase.database.query(
        'monthly_expenses',
        where: 'id = ?',
        whereArgs: ['legacy-expense'],
      );
      expect(preserved.single['amount_decimal'], '0.00');
      expect(preserved.single['description'], 'Confirmed historical zero');
      await expectLater(
        repository.recordMonthlyExpense(
          year: 2025,
          month: 1,
          expenseType: 'WATER',
          amount: Decimal.parse('1.5'),
          expenseDate: DateTime.utc(2025, 1, 5),
          description: 'Water after migration is unsupported',
        ),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('production order stores components and planned dates', () async {
    await localDatabase.database.insert('products', {
      'id': 'product-raw',
      'sku': 'RAW-1',
      'name': 'Raw roll',
      'category_id': 'category-fg',
      'base_unit_id': 'unit-each',
      'description': '',
      'active': 1,
      'published': 0,
      'yield_output_decimal': '2',
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    final scheduledStart = DateTime.utc(2025, 3, 1, 8);
    final dueAt = DateTime.utc(2025, 3, 5, 17);

    final orderId = await repository.createProductionOrder(
      reference: 'PROD-COMPONENTS',
      productId: productId,
      sourceLocationId: locationId,
      plannedQuantity: Decimal.parse('12'),
      operations: const [LocalProductionOperationSpec(name: 'Printing')],
      components: [
        LocalProductionComponentSpec(
          productId: 'product-raw',
          quantityPerUnit: Decimal.parse('0.5'),
        ),
      ],
      scheduledStartAt: scheduledStart,
      dueAt: dueAt,
      notes: 'Scheduled run',
    );

    final orders = await repository.listProductionOrders();
    final order = orders.singleWhere((item) => item['id'] == orderId);
    expect(order['scheduled_start_at'], scheduledStart.toIso8601String());
    expect(order['due_at'], dueAt.toIso8601String());
    expect(order['notes'], 'Scheduled run');

    final components = order['components']! as List<Map<String, Object?>>;
    expect(components, hasLength(1));
    final component = components.single;
    expect(component['product_id'], 'product-raw');
    expect(component['product_name'], 'Raw roll');
    expect(
      Decimal.parse('${component['quantity_per_unit_decimal']}'),
      Decimal.parse('0.5'),
    );
    expect(
      Decimal.parse('${component['required_quantity_decimal']}'),
      Decimal.parse('6'),
    );
    expect(
      Decimal.parse('${component['issued_quantity_decimal']}'),
      Decimal.zero,
    );
    expect(
      Decimal.parse('${component['remaining_quantity_decimal']}'),
      Decimal.parse('6'),
    );
  });

  test('production order rejects duplicate components and bad dates', () async {
    final scheduledStart = DateTime.utc(2025, 4, 10);
    final dueAt = DateTime.utc(2025, 4, 1);

    await expectLater(
      repository.createProductionOrder(
        reference: 'PROD-BAD-DATE',
        productId: productId,
        sourceLocationId: locationId,
        plannedQuantity: Decimal.parse('5'),
        operations: const [LocalProductionOperationSpec(name: 'Printing')],
        scheduledStartAt: scheduledStart,
        dueAt: dueAt,
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      repository.createProductionOrder(
        reference: 'PROD-DUPLICATE',
        productId: productId,
        sourceLocationId: locationId,
        plannedQuantity: Decimal.parse('5'),
        operations: const [LocalProductionOperationSpec(name: 'Printing')],
        components: [
          LocalProductionComponentSpec(
            productId: productId,
            quantityPerUnit: Decimal.parse('1'),
          ),
          LocalProductionComponentSpec(
            productId: productId,
            quantityPerUnit: Decimal.parse('2'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );

    expect(await repository.listProductionOrders(), isEmpty);
  });

  test(
    'v5 migration preserves legacy water expense in excluded archive',
    () async {
      final db = localDatabase.database;
      await downgradeToVersionFive(db);
      await db.execute('DROP INDEX monthly_expense_nonempty_reference');
      await db.execute('DROP INDEX monthly_expense_period_lookup');
      await db.execute('DROP TABLE monthly_expenses');
      await db.execute('''
        CREATE TABLE monthly_expenses (
          id TEXT PRIMARY KEY,
          year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
          month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
          expense_type TEXT NOT NULL CHECK (
            expense_type IN ('LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL', 'TAX', 'WATER')
          ),
          profit_treatment TEXT NOT NULL DEFAULT 'INCLUDED' CHECK (
            profit_treatment IN ('INCLUDED', 'EXCLUDED', 'REVIEW')
          ),
          amount_decimal TEXT NOT NULL DEFAULT '0.00',
          status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
          expense_date TEXT NOT NULL,
          reference TEXT NOT NULL DEFAULT '',
          description TEXT NOT NULL,
          reversal_reason TEXT NOT NULL DEFAULT '',
          created_by TEXT,
          created_at TEXT NOT NULL,
          FOREIGN KEY (created_by) REFERENCES local_principals(id)
            ON UPDATE RESTRICT ON DELETE RESTRICT
        )
      ''');
      await db.insert('monthly_expenses', {
        'id': 'legacy-water',
        'year': 2025,
        'month': 1,
        'expense_type': 'WATER',
        'profit_treatment': 'EXCLUDED',
        'amount_decimal': '12.34',
        'status': 'ACTIVE',
        'expense_date': '2025-01-05',
        'reference': 'WATER-LEGACY',
        'description': 'Legacy water utility record',
        'reversal_reason': '',
        'created_at': DateTime.utc(2025, 1, 5).toIso8601String(),
      });
      await db.insert('monthly_expenses', {
        'id': 'legacy-labor',
        'year': 2025,
        'month': 1,
        'expense_type': 'LABOR',
        'profit_treatment': 'INCLUDED',
        'amount_decimal': '0.00',
        'status': 'ACTIVE',
        'expense_date': '2025-01-05',
        'reference': 'LABOR-LEGACY',
        'description': 'Confirmed zero preserved',
        'reversal_reason': '',
        'created_at': DateTime.utc(2025, 1, 5).toIso8601String(),
      });
      await db.execute('DROP TABLE excluded_legacy_expenses');
      await db.execute('PRAGMA user_version = 4');
      await localDatabase.close();

      localDatabase = LocalDatabase();
      await localDatabase.open(path: databasePath);
      repository = LocalBusinessRepository(
        localDatabase,
        authorization: await seedLocalOwner(localDatabase),
      );

      final archived = await localDatabase.database.query(
        'excluded_legacy_expenses',
        where: 'id = ?',
        whereArgs: ['legacy-water'],
      );
      expect(archived, hasLength(1));
      expect(archived.single['amount_decimal'], '12.34');
      expect(archived.single['reference'], 'WATER-LEGACY');
      expect(
        archived.single['exclusion_reason'],
        'Water utility expenses are excluded by current policy.',
      );
      final visible = await repository.listMonthlyExpenses(
        year: 2025,
        month: 1,
      );
      expect(visible, hasLength(1));
      expect(visible.single['id'], 'legacy-labor');
      final summary = await repository.monthlyOperationsSummary(
        year: 2025,
        month: 1,
      );
      expect(summary['expenseTotals'], isNot(contains('WATER')));
    },
  );
}

/// Rewinds the current schema to its v5 shape so the real v6 migration runs
/// when the database is reopened.
Future<void> downgradeToVersionFive(Database db) async {
  await db.execute('DROP TABLE IF EXISTS production_cost_snapshots');
  await db.execute('DROP TABLE IF EXISTS production_material_waste');
  await db.execute('DROP TABLE IF EXISTS production_material_issues');
  await db.execute('DROP TABLE IF EXISTS last_purchase_cost_history');
  await db.execute('DROP TABLE IF EXISTS last_purchase_costs');
  await db.execute('''
    CREATE TABLE monthly_profit_periods_v5 (
      id TEXT PRIMARY KEY,
      year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
      month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
      status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'FINALIZED')),
      revenue_decimal TEXT NOT NULL DEFAULT '0.00',
      cogs_decimal TEXT NOT NULL DEFAULT '0.00',
      operating_expenses_decimal TEXT NOT NULL DEFAULT '0.00',
      tax_decimal TEXT NOT NULL DEFAULT '0.00',
      qualifying_scrap_decimal TEXT NOT NULL DEFAULT '0.00',
      monthly_result_decimal TEXT NOT NULL DEFAULT '0.00',
      opening_accumulated_loss_decimal TEXT NOT NULL DEFAULT '0.00',
      closing_accumulated_loss_decimal TEXT NOT NULL DEFAULT '0.00',
      is_complete INTEGER NOT NULL DEFAULT 0 CHECK (is_complete IN (0, 1)),
      finalized_at TEXT,
      finalized_by TEXT,
      UNIQUE (year, month),
      FOREIGN KEY (finalized_by) REFERENCES local_principals(id)
        ON UPDATE RESTRICT ON DELETE RESTRICT
    )
  ''');
  await db.execute('''
    INSERT INTO monthly_profit_periods_v5 (
      id, year, month, status, revenue_decimal, cogs_decimal,
      operating_expenses_decimal, tax_decimal, qualifying_scrap_decimal,
      monthly_result_decimal, opening_accumulated_loss_decimal,
      closing_accumulated_loss_decimal, is_complete, finalized_at, finalized_by
    )
    SELECT
      id, year, month, status, revenue_decimal, cogs_decimal,
      operating_expenses_decimal, tax_decimal, qualifying_scrap_decimal,
      monthly_result_decimal, opening_accumulated_loss_decimal,
      closing_accumulated_loss_decimal, is_complete, finalized_at, finalized_by
    FROM monthly_profit_periods
  ''');
  await db.execute('DROP TABLE monthly_profit_periods');
  await db.execute(
    'ALTER TABLE monthly_profit_periods_v5 RENAME TO monthly_profit_periods',
  );
  await db.execute('PRAGMA user_version = 5');
}
