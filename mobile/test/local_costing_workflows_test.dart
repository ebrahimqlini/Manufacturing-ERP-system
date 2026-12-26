import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/data/local_finance_repository.dart';
import 'package:paper_factory_mobile/data/local_inventory_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late LocalFinanceRepository finance;
  late LocalInventoryRepository inventory;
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
        'local_costing_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    final ownerAuth = await seedLocalOwner(localDatabase);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: ownerAuth,
    );
    finance = LocalFinanceRepository(localDatabase, authorization: ownerAuth);
    inventory = LocalInventoryRepository(
      localDatabase,
      authorization: ownerAuth,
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
    String? productId,
  }) async {
    final order = await repository.createPurchaseOrder(
      supplierId: supplierId,
      reference: 'PO-${++sequence}',
      orderDate: receivedAt,
      lines: [
        LocalPurchaseOrderLine(
          productId: productId ?? rawId,
          quantity: quantity,
          unitPrice: unitPrice,
        ),
      ],
    );
    await repository.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-${++sequence}',
      receivedAt: receivedAt,
      lines: [
        LocalPurchaseReceiptLine(
          productId: productId ?? rawId,
          quantity: quantity,
          unitPrice: unitPrice,
        ),
      ],
    );
  }

  Future<String> startOrder({
    required DateTime at,
    required Decimal issuedQuantity,
    required Decimal goodQuantity,
    Decimal? wasteQuantity,
    bool wasteQualifies = false,
    Decimal? expectedCount,
    Decimal? actualCount,
    Decimal? targetPercent,
    bool reverseWaste = false,
  }) async {
    final waste = wasteQuantity ?? Decimal.zero;
    final orderId = await repository.createProductionOrder(
      reference: 'PROD-${++sequence}',
      productId: finishedId,
      sourceLocationId: 'default',
      plannedQuantity: goodQuantity + waste,
      operations: const [
        LocalProductionOperationSpec(name: 'Forming', optional: true),
      ],
    );
    await repository.releaseProductionOrder(orderId);
    if (issuedQuantity > Decimal.zero) {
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
        expectedCount: expectedCount,
        actualCount: actualCount,
        targetPercent: targetPercent,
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
      scrapQuantity: Decimal.zero,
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
  }) async {
    final orderId = await repository.createSalesOrder(
      reference: 'SO-${++sequence}',
      customerId: customerId,
      orderDate: at,
      lines: [
        LocalSalesOrderLine(
          productId: finishedId,
          quantity: quantity,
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

  Future<void> recordExpense(
    String type,
    int year,
    int month,
    String amount,
  ) async {
    await repository.recordMonthlyExpense(
      year: year,
      month: month,
      expenseType: type,
      amount: Decimal.parse(amount),
      expenseDate: DateTime.utc(year, month, 10),
      description: '$type for $year-$month',
      reference: '$type-$year-$month',
    );
  }

  Future<void> recordExpenses({
    required int year,
    required int month,
    Map<String, String> amounts = const {},
  }) async {
    for (final type in const [
      'LABOR',
      'ELECTRICITY',
      'MAINTENANCE',
      'OTHER_INDUSTRIAL',
    ]) {
      await recordExpense(type, year, month, amounts[type] ?? '0');
    }
  }

  test(
    'last purchase cost is historical and never uses a future price',
    () async {
      await receiveRaw(
        quantity: Decimal.parse('100'),
        unitPrice: Decimal.parse('10'),
        receivedAt: DateTime.utc(2025, 1, 5),
      );
      expect(
        await repository.lastPurchaseCostAsOf(
          productId: rawId,
          asOf: DateTime.utc(2025, 1, 6),
        ),
        Decimal.parse('10'),
      );

      await receiveRaw(
        quantity: Decimal.parse('100'),
        unitPrice: Decimal.parse('12'),
        receivedAt: DateTime.utc(2025, 2, 5),
      );
      expect(
        await repository.lastPurchaseCostAsOf(
          productId: rawId,
          asOf: DateTime.utc(2025, 1, 20),
        ),
        Decimal.parse('10'),
      );
      expect(
        await repository.lastPurchaseCostAsOf(
          productId: rawId,
          asOf: DateTime.utc(2025, 2, 6),
        ),
        Decimal.parse('12'),
      );

      final orderId = await repository.createProductionOrder(
        reference: 'PROD-LPC',
        productId: finishedId,
        sourceLocationId: 'default',
        plannedQuantity: Decimal.parse('10'),
        operations: const [LocalProductionOperationSpec(name: 'Forming')],
      );
      await repository.releaseProductionOrder(orderId);
      await repository.issueProductionMaterial(
        orderId: orderId,
        productId: rawId,
        quantity: Decimal.parse('10'),
        occurredAt: DateTime.utc(2025, 1, 15),
      );
      final issue = (await localDatabase.database.query(
        'production_material_issues',
        where: 'order_id = ?',
        whereArgs: [orderId],
      )).single;
      expect(issue['unit_cost_decimal'], '10');
      expect(issue['total_cost_decimal'], '100.00');
      expect(
        await inventory.balanceFor(productId: rawId, locationId: 'default'),
        Decimal.parse('190'),
      );
    },
  );

  test('material issue fails when no earlier purchase price exists', () async {
    final unreceived = await repository.upsertProduct(
      sku: 'RM-2',
      name: 'Unpriced roll',
      categoryId: 'category-raw',
      baseUnitId: 'unit-kg',
    );
    final orderId = await repository.createProductionOrder(
      reference: 'PROD-NO-LPC',
      productId: finishedId,
      sourceLocationId: 'default',
      plannedQuantity: Decimal.parse('5'),
      operations: const [LocalProductionOperationSpec(name: 'Forming')],
    );
    await repository.releaseProductionOrder(orderId);
    await expectLater(
      repository.issueProductionMaterial(
        orderId: orderId,
        productId: unreceived.id,
        quantity: Decimal.parse('1'),
        occurredAt: DateTime.utc(2025, 1, 15),
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await localDatabase.database.query('production_material_issues'),
      isEmpty,
    );
    expect(await localDatabase.database.query('stock_movements'), isEmpty);
  });

  test(
    'qualifying waste is excluded from unit cost and deducted once from profit',
    () async {
      await receiveRaw(
        quantity: Decimal.parse('100'),
        unitPrice: Decimal.parse('10'),
        receivedAt: DateTime.utc(2025, 1, 5),
      );
      await startOrder(
        at: DateTime.utc(2025, 2, 3),
        issuedQuantity: Decimal.parse('10'),
        goodQuantity: Decimal.parse('8'),
        wasteQuantity: Decimal.parse('2'),
        wasteQualifies: true,
        expectedCount: Decimal.parse('100'),
        actualCount: Decimal.parse('80'),
        targetPercent: Decimal.parse('5'),
      );

      final snapshot = (await localDatabase.database.query(
        'production_cost_snapshots',
      )).single;
      expect(snapshot['good_quantity_decimal'], '8');
      expect(snapshot['total_material_cost_decimal'], '80.00');
      expect(snapshot['qualifying_waste_cost_decimal'], '20.00');
      expect(snapshot['unit_cost_decimal'], '10');
      final waste = (await localDatabase.database.query(
        'production_material_waste',
      )).single;
      expect(waste['difference_count_decimal'], '20');
      expect(waste['waste_percent_decimal'], '20');
      expect(waste['valuation_status'], 'VALUED');
      // Waste is part of the already-issued material; it must not move stock again.
      expect(
        await inventory.balanceFor(productId: rawId, locationId: 'default'),
        Decimal.parse('90'),
      );

      await recordExpenses(
        year: 2025,
        month: 2,
        amounts: {
          'ELECTRICITY': '10',
          'MAINTENANCE': '5',
          'OTHER_INDUSTRIAL': '2.5',
        },
      );
      await ship(
        at: DateTime.utc(2025, 2, 10),
        quantity: Decimal.parse('5'),
        unitPrice: Decimal.parse('20'),
      );

      final result = await finance.calculateMonthlyProfit(year: 2025, month: 2);
      expect(result.revenue, Decimal.parse('100.00'));
      expect(result.cogs, Decimal.parse('50.00'));
      expect(result.operatingExpenses, Decimal.parse('17.50'));
      expect(result.qualifyingWaste, Decimal.parse('20.00'));
      expect(result.monthlyResult, Decimal.parse('12.50'));
      expect(result.cogsComplete, isTrue);
      expect(result.expensesComplete, isTrue);
      expect(result.wasteComplete, isTrue);
      expect(result.isComplete, isTrue);
      expect(result.missingExpenseTypes, isEmpty);
      expect(result.cogsLines.single['shipped_quantity_decimal'], '5');

      final unsold = await inventory.balanceFor(
        productId: finishedId,
        locationId: 'default',
      );
      expect(unsold, Decimal.parse('3'));

      final stored = await finance.calculateMonthlyProfit(
        year: 2025,
        month: 2,
        persist: true,
      );
      expect(stored.status, 'DRAFT');
      final persisted = (await localDatabase.database.query(
        'monthly_profit_periods',
        where: 'year = ? AND month = ?',
        whereArgs: [2025, 2],
      )).single;
      expect(persisted['cogs_decimal'], '50.00');
      expect(persisted['qualifying_scrap_decimal'], '20.00');
      expect(persisted['monthly_result_decimal'], '12.50');
      expect(
        await localDatabase.database.query('monthly_profit_cogs_lines'),
        hasLength(1),
      );
    },
  );

  test(
    'waste is bounded by issued material and can be reversed while active',
    () async {
      await receiveRaw(
        quantity: Decimal.parse('100'),
        unitPrice: Decimal.parse('10'),
        receivedAt: DateTime.utc(2025, 1, 5),
      );
      final orderId = await repository.createProductionOrder(
        reference: 'PROD-WASTE',
        productId: finishedId,
        sourceLocationId: 'default',
        plannedQuantity: Decimal.parse('8'),
        operations: const [LocalProductionOperationSpec(name: 'Forming')],
      );
      await repository.releaseProductionOrder(orderId);
      await repository.issueProductionMaterial(
        orderId: orderId,
        productId: rawId,
        quantity: Decimal.parse('10'),
        occurredAt: DateTime.utc(2025, 3, 3),
      );
      await expectLater(
        repository.recordProductionMaterialWaste(
          orderId: orderId,
          materialId: rawId,
          quantity: Decimal.parse('11'),
          occurredAt: DateTime.utc(2025, 3, 3),
          qualifiesForProfit: true,
        ),
        throwsA(isA<StateError>()),
      );
      final wasteId = await repository.recordProductionMaterialWaste(
        orderId: orderId,
        materialId: rawId,
        quantity: Decimal.parse('2'),
        occurredAt: DateTime.utc(2025, 3, 3),
        qualifiesForProfit: true,
      );
      await repository.reverseProductionMaterialWaste(
        wasteId: wasteId,
        reason: 'Roll was usable',
        reversedAt: DateTime.utc(2025, 3, 3),
      );
      await expectLater(
        repository.reverseProductionMaterialWaste(
          wasteId: wasteId,
          reason: 'Second reversal',
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        await localDatabase.database.query('stock_movements'),
        hasLength(2),
      );
      expect(
        await localDatabase.database.query(
          'production_material_waste',
          where: 'reversal_of IS NULL',
        ),
        hasLength(1),
      );
    },
  );

  test('missing and explicitly zero expenses are different', () async {
    await recordExpense('LABOR', 2025, 4, '0');
    var april = await finance.calculateMonthlyProfit(year: 2025, month: 4);
    expect(april.recordedExpenseTypes, contains('LABOR'));
    expect(
      april.missingExpenseTypes,
      containsAll(['ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL']),
    );
    expect(april.isComplete, isFalse);
    expect(april.blockers, isNotEmpty);
    await expectLater(
      finance.finalizeMonthlyProfit(year: 2025, month: 4),
      throwsA(isA<StateError>()),
    );

    await recordExpense('ELECTRICITY', 2025, 4, '0');
    await recordExpense('MAINTENANCE', 2025, 4, '0');
    await recordExpense('OTHER_INDUSTRIAL', 2025, 4, '0');
    april = await finance.calculateMonthlyProfit(year: 2025, month: 4);
    expect(april.missingExpenseTypes, isEmpty);
    expect(april.operatingExpenses, Decimal.zero);
    expect(april.monthlyResult, Decimal.zero);
    expect(april.isComplete, isTrue);
  });

  test(
    'cost of goods sold is unavailable without a production cost snapshot',
    () async {
      await startOrder(
        at: DateTime.utc(2025, 5, 3),
        issuedQuantity: Decimal.zero,
        goodQuantity: Decimal.parse('2'),
      );
      await recordExpenses(year: 2025, month: 5);
      await ship(
        at: DateTime.utc(2025, 5, 10),
        quantity: Decimal.parse('1'),
        unitPrice: Decimal.parse('20'),
      );
      final may = await finance.calculateMonthlyProfit(year: 2025, month: 5);
      expect(may.revenue, Decimal.parse('20.00'));
      expect(may.cogsComplete, isFalse);
      expect(may.isComplete, isFalse);
      expect(may.blockers, isNotEmpty);
      await expectLater(
        finance.finalizeMonthlyProfit(year: 2025, month: 5),
        throwsA(isA<StateError>()),
      );
      final summary = await repository.monthlyOperationsSummary(
        year: 2025,
        month: 5,
      );
      expect(summary['cogs'], isNull);
      expect(summary['monthlyResult'], isNull);
      expect(summary['profitBlockers'], isNotEmpty);
    },
  );

  test('losses carry forward across consecutive finalized periods', () async {
    await recordExpenses(year: 2025, month: 1, amounts: {'LABOR': '100'});
    final january = await finance.finalizeMonthlyProfit(year: 2025, month: 1);
    expect(january.status, 'FINALIZED');
    expect(january.monthlyResult, Decimal.parse('-100.00'));
    expect(january.openingAccumulatedLoss, Decimal.zero);
    expect(january.closingAccumulatedLoss, Decimal.parse('100.00'));
    expect(january.profitAfterLossRecovery, Decimal.zero);

    await receiveRaw(
      quantity: Decimal.parse('100'),
      unitPrice: Decimal.parse('10'),
      receivedAt: DateTime.utc(2025, 1, 5),
    );
    await startOrder(
      at: DateTime.utc(2025, 2, 3),
      issuedQuantity: Decimal.parse('10'),
      goodQuantity: Decimal.parse('10'),
    );
    await recordExpenses(year: 2025, month: 2);
    await ship(
      at: DateTime.utc(2025, 2, 10),
      quantity: Decimal.parse('5'),
      unitPrice: Decimal.parse('20'),
    );

    final februaryDraft = await finance.calculateMonthlyProfit(
      year: 2025,
      month: 2,
      persist: true,
    );
    expect(februaryDraft.monthlyResult, Decimal.parse('50.00'));
    expect(februaryDraft.openingAccumulatedLoss, Decimal.parse('100.00'));
    expect(februaryDraft.lossRecovered, Decimal.parse('50.00'));
    expect(februaryDraft.closingAccumulatedLoss, Decimal.parse('50.00'));
    expect(februaryDraft.profitAfterLossRecovery, Decimal.zero);
    // Recalculating a draft must not consume the carried loss twice.
    final repeated = await finance.calculateMonthlyProfit(
      year: 2025,
      month: 2,
      persist: true,
    );
    expect(repeated.openingAccumulatedLoss, Decimal.parse('100.00'));
    expect(repeated.lossRecovered, Decimal.parse('50.00'));

    final february = await finance.finalizeMonthlyProfit(year: 2025, month: 2);
    expect(february.status, 'FINALIZED');
    expect(february.closingAccumulatedLoss, Decimal.parse('50.00'));

    await recordExpenses(year: 2025, month: 3, amounts: {'LABOR': '20'});
    final march = await finance.finalizeMonthlyProfit(year: 2025, month: 3);
    expect(march.monthlyResult, Decimal.parse('-20.00'));
    expect(march.openingAccumulatedLoss, Decimal.parse('50.00'));
    expect(march.closingAccumulatedLoss, Decimal.parse('70.00'));

    await expectLater(
      finance.calculateMonthlyProfit(year: 2025, month: 2, persist: true),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      finance.reopenMonthlyProfit(
        year: 2025,
        month: 2,
        reason: 'Close March first',
      ),
      throwsA(isA<StateError>()),
    );
    await finance.reopenMonthlyProfit(
      year: 2025,
      month: 3,
      reason: 'Correction',
    );
    final marchDraft = await finance.calculateMonthlyProfit(
      year: 2025,
      month: 3,
    );
    expect(marchDraft.status, 'DRAFT');
    expect(marchDraft.openingAccumulatedLoss, Decimal.parse('50.00'));
  });
}
