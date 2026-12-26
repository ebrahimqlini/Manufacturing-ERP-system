import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late String databasePath;
  late String rawId;
  late String finishedId;
  late String customerId;
  late String supplierId;
  var sequence = 0;

  setUp(() async {
    sequence = 0;
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'local_reports_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: await seedLocalOwner(localDatabase),
    );

    await localDatabase.database.insert('product_categories', {
      'id': 'category-raw',
      'code': 'RAW',
      'name': 'Raw materials',
      'active': 1,
    });
    await localDatabase.database.insert('product_categories', {
      'id': 'category-fg',
      'code': 'FG',
      'name': 'Finished goods',
      'active': 1,
    });
    await localDatabase.database.insert('units', {
      'id': 'unit-kg',
      'code': 'KG',
      'name': 'Kilogram',
      'dimension': 'MASS',
    });
    await localDatabase.database.insert('units', {
      'id': 'unit-each',
      'code': 'EA',
      'name': 'Each',
      'dimension': 'COUNT',
    });
    await localDatabase.database.insert('warehouses', {
      'id': 'warehouse-default',
      'code': 'DEFAULT',
      'name': 'Default warehouse',
      'active': 1,
    });
    await localDatabase.database.insert('storage_locations', {
      'id': 'default',
      'warehouse_id': 'warehouse-default',
      'code': 'DEFAULT',
      'name': 'Default location',
      'active': 1,
    });
    await localDatabase.database.insert('customers', {
      'id': 'customer-1',
      'code': 'CUS-1',
      'name': 'Customer One',
      'active': 1,
      'created_at': DateTime.utc(2025).toIso8601String(),
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    customerId = 'customer-1';

    rawId = (await repository.upsertProduct(
      sku: 'RM-1',
      name: 'Cup roll',
      categoryId: 'category-raw',
      baseUnitId: 'unit-kg',
    )).id;
    finishedId = (await repository.upsertProduct(
      sku: 'FG-1',
      name: 'Printed cup',
      categoryId: 'category-fg',
      baseUnitId: 'unit-each',
    )).id;
    supplierId = (await repository.upsertSupplier(
      code: 'SUP-1',
      name: 'Roll supplier',
    )).id;
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  Future<void> receiveRaw({
    required Decimal quantity,
    required Decimal unitPrice,
    required DateTime receivedAt,
  }) async {
    final order = await repository.createPurchaseOrder(
      supplierId: supplierId,
      reference: 'PO-${++sequence}',
      orderDate: receivedAt,
      lines: [
        LocalPurchaseOrderLine(
          productId: rawId,
          quantity: quantity,
          unitPrice: unitPrice,
        ),
      ],
    );
    await repository.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-${++sequence}',
      receivedAt: receivedAt,
      locationId: 'default',
      lines: [
        LocalPurchaseReceiptLine(
          productId: rawId,
          quantity: quantity,
          unitPrice: unitPrice,
        ),
      ],
    );
  }

  Future<String> produce({
    required DateTime at,
    required Decimal goodQuantity,
    Decimal? scrapQuantity,
    Decimal? issuedQuantity,
    Decimal? wasteQuantity,
    bool wasteQualifies = false,
    bool reverseWaste = false,
  }) async {
    final scrap = scrapQuantity ?? Decimal.zero;
    final waste = wasteQuantity ?? Decimal.zero;
    final orderId = await repository.createProductionOrder(
      reference: 'PROD-${++sequence}',
      productId: finishedId,
      sourceLocationId: 'default',
      plannedQuantity: goodQuantity + scrap + waste,
      operations: const [
        LocalProductionOperationSpec(name: 'Forming', optional: true),
      ],
    );
    await repository.releaseProductionOrder(orderId);
    if (issuedQuantity != null && issuedQuantity > Decimal.zero) {
      await repository.issueProductionMaterial(
        orderId: orderId,
        productId: rawId,
        quantity: issuedQuantity,
        occurredAt: at,
      );
    }
    if (waste > Decimal.zero) {
      final wasteId = await repository.recordProductionMaterialWaste(
        orderId: orderId,
        materialId: rawId,
        quantity: waste,
        occurredAt: at,
        qualifiesForProfit: wasteQualifies,
      );
      if (reverseWaste) {
        await repository.reverseProductionMaterialWaste(
          wasteId: wasteId,
          reason: 'Recorded against the wrong roll',
          reversedAt: at,
        );
      }
    }
    final operationRows = await localDatabase.database.query(
      'production_order_operations',
      columns: ['id'],
      where: 'order_id = ?',
      whereArgs: [orderId],
      limit: 1,
    );
    await repository.completeProductionOperation(
      orderId: orderId,
      operationId: operationRows.single['id']! as String,
      skip: true,
    );
    final resultId = await repository.recordProductionResult(
      orderId: orderId,
      goodQuantity: goodQuantity,
      scrapQuantity: scrap,
      occurredAt: at,
    );
    await repository.receiveFinishedGoods(
      productionResultId: resultId,
      reference: 'FG-${++sequence}',
      quantity: goodQuantity,
      destinationLocationId: 'default',
      receivedAt: at,
    );
    await repository.completeProductionOrder(orderId, completedAt: at);
    return orderId;
  }

  Future<void> ship({
    required DateTime at,
    required Decimal quantity,
    required Decimal unitPrice,
    Decimal? orderedQuantity,
  }) async {
    final orderId = await repository.createSalesOrder(
      reference: 'SO-${++sequence}',
      customerId: customerId,
      orderDate: at,
      lines: [
        LocalSalesOrderLine(
          productId: finishedId,
          quantity: orderedQuantity ?? quantity,
          unitPrice: unitPrice,
        ),
      ],
    );
    final line = (await localDatabase.database.query(
      'sales_order_lines',
      where: 'order_id = ?',
      whereArgs: [orderId],
      limit: 1,
    )).single;
    await repository.confirmSalesOrder(orderId);
    await repository.createShipment(
      orderId: orderId,
      reference: 'SHIP-${++sequence}',
      shipmentDate: at,
      sourceLocationId: 'default',
      lines: [
        LocalShipmentLine(
          orderLineId: line['id']! as String,
          quantity: quantity,
        ),
      ],
    );
  }

  Future<void> recordExpenses({required int year, required int month}) async {
    for (final type in const [
      'LABOR',
      'ELECTRICITY',
      'MAINTENANCE',
      'OTHER_INDUSTRIAL',
    ]) {
      await repository.recordMonthlyExpense(
        year: year,
        month: month,
        expenseType: type,
        amount: Decimal.zero,
        expenseDate: DateTime.utc(year, month, 10),
        description: '$type confirmed zero',
        reference: '$type-$year-$month',
      );
    }
  }

  test('empty reports are explicit and no profit is presented', () async {
    expect(await repository.productionReport(), isEmpty);
    expect(await repository.wasteReport(), isEmpty);
    expect(await repository.listSalesOrders(), isEmpty);
    expect(await repository.listMonthlyExpenses(year: 2026, month: 3), isEmpty);

    final summary = await repository.monthlyOperationsSummary(
      year: 2026,
      month: 3,
    );
    expect(
      (summary['missingExpenseTypes']! as List).cast<String>(),
      containsAll(['LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL']),
    );
    expect(summary['expensesComplete'], isFalse);
    expect(summary['isComplete'], isFalse);
    expect(summary['monthlyResult'], isNull);
    expect(summary['profitAfterLossRecovery'], isNull);
    expect((summary['profitBlockers']! as List), isNotEmpty);
  });

  test('inventory report balances come only from the posted ledger', () async {
    await receiveRaw(
      quantity: Decimal.parse('12'),
      unitPrice: Decimal.parse('4'),
      receivedAt: DateTime.utc(2026, 3, 2),
    );

    final balances = await repository.inventoryBalances();
    expect(balances, hasLength(1));
    expect(balances.single.balance, Decimal.parse('12'));
    expect(balances.single.productName, 'Cup roll');
    expect(balances.single.locationName, 'Default location');
  });

  test(
    'production scrap is never reported as measured raw-material waste',
    () async {
      await receiveRaw(
        quantity: Decimal.parse('20'),
        unitPrice: Decimal.parse('10'),
        receivedAt: DateTime.utc(2026, 3, 1),
      );
      await produce(
        at: DateTime.utc(2026, 3, 10),
        issuedQuantity: Decimal.parse('10'),
        goodQuantity: Decimal.parse('8'),
        scrapQuantity: Decimal.parse('2'),
        wasteQuantity: Decimal.parse('1'),
        wasteQualifies: true,
      );

      final production = (await repository.productionReport()).single;
      expect(production['good_quantity'], '8');
      expect(production['scrap_quantity'], '2');
      expect(production['waste_quantity'], '1');
      expect(
        Decimal.parse(production['waste_cost']! as String),
        Decimal.parse('10'),
      );
      expect(
        Decimal.parse(production['qualifying_waste_cost']! as String),
        Decimal.parse('10'),
      );
      expect(production['waste_valuation_missing'], isFalse);
      expect(
        Decimal.parse(production['snapshot_unit_cost']! as String),
        Decimal.parse('11.25'),
      );

      final waste = (await repository.wasteReport()).single;
      expect(waste['quantity_decimal'], '1');
      expect(waste['material_name'], 'Cup roll');
      expect(waste['qualifies_for_profit'], 1);
    },
  );

  test('production report exposes operation progress', () async {
    final orderId = await repository.createProductionOrder(
      reference: 'PROD-PROGRESS',
      productId: finishedId,
      sourceLocationId: 'default',
      plannedQuantity: Decimal.parse('5'),
      operations: const [LocalProductionOperationSpec(name: 'Forming')],
    );
    await repository.releaseProductionOrder(orderId);
    final operationId =
        (await localDatabase.database.query(
              'production_order_operations',
              columns: ['id'],
              where: 'order_id = ?',
              whereArgs: [orderId],
              limit: 1,
            )).single['id']!
            as String;
    await repository.recordProductionProgress(
      orderId: orderId,
      operationId: operationId,
      quantity: Decimal.parse('3'),
      occurredAt: DateTime.utc(2026, 3, 12),
    );

    final production = (await repository.productionReport()).single;
    final operation =
        (production['operations']! as List).single as Map<String, Object?>;
    expect(operation['operation_name'], 'Forming');
    expect(operation['status'], 'IN_PROGRESS');
    expect(operation['processed_quantity_decimal'], '3');
  });

  test('reversed waste disappears from active report totals', () async {
    await receiveRaw(
      quantity: Decimal.parse('10'),
      unitPrice: Decimal.parse('3'),
      receivedAt: DateTime.utc(2026, 3, 1),
    );
    await produce(
      at: DateTime.utc(2026, 3, 11),
      issuedQuantity: Decimal.parse('5'),
      goodQuantity: Decimal.parse('5'),
      wasteQuantity: Decimal.parse('1'),
      reverseWaste: true,
    );

    final production = (await repository.productionReport()).single;
    expect(production['waste_quantity'], '0');
    expect(Decimal.parse(production['waste_cost']! as String), Decimal.zero);
    expect(await repository.wasteReport(), isEmpty);
  });

  test('missing expenses stay distinct from confirmed zero expenses', () async {
    const year = 2026;
    const month = 4;
    final missing = await repository.monthlyOperationsSummary(
      year: year,
      month: month,
    );
    expect((missing['missingExpenseTypes']! as List), hasLength(4));
    expect(missing['expensesComplete'], isFalse);

    await recordExpenses(year: year, month: month);
    final confirmed = await repository.monthlyOperationsSummary(
      year: year,
      month: month,
    );
    expect(confirmed['recordedExpenseTypes'], hasLength(4));
    expect(confirmed['missingExpenseTypes'], isEmpty);
    expect(confirmed['expensesComplete'], isTrue);
    expect(confirmed['operatingExpenses'], '0.00');
    expect(confirmed['monthlyResult'], '0.00');

    final expenses = await repository.listMonthlyExpenses(
      year: year,
      month: month,
    );
    expect(expenses, hasLength(4));
    expect(
      expenses.map((row) => row['amount_decimal']),
      everyElement(
        predicate<Object?>(
          (value) => Decimal.parse(value! as String) == Decimal.zero,
        ),
      ),
    );
  });

  test(
    'incomplete shipped COGS keeps monthly result and profit unavailable',
    () async {
      await produce(
        at: DateTime.utc(2026, 5, 1),
        goodQuantity: Decimal.parse('5'),
      );
      await ship(
        at: DateTime.utc(2026, 5, 12),
        quantity: Decimal.parse('2'),
        unitPrice: Decimal.parse('30'),
        orderedQuantity: Decimal.parse('5'),
      );
      await recordExpenses(year: 2026, month: 5);

      final sales = (await repository.listSalesOrders()).single;
      expect((sales['lines']! as List).single['shipped_quantity_decimal'], '2');
      expect(
        (sales['lines']! as List).single['remaining_quantity_decimal'],
        '3',
      );
      final shipment = (sales['shipments']! as List).single;
      expect((shipment['lines']! as List).single['revenue_decimal'], '60.00');

      final summary = await repository.monthlyOperationsSummary(
        year: 2026,
        month: 5,
      );
      expect(summary['revenueFromShipments'], '60.00');
      expect(summary['cogsComplete'], isFalse);
      expect(summary['cogs'], isNull);
      expect(summary['isComplete'], isFalse);
      expect(summary['monthlyResult'], isNull);
      expect(summary['profitAfterLossRecovery'], isNull);
      expect(summary['wasteComplete'], isTrue);
      expect(
        (summary['profitBlockers']! as List).join(' '),
        contains('material-cost snapshots'),
      );
    },
  );
}
