import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late String databasePath;

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'cashbox_settlements_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: await seedLocalOwner(localDatabase),
    );
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  Future<
    ({
      LocalProduct product,
      LocalSupplier supplier,
      LocalWarehouse warehouse,
      LocalLocation location,
    })
  >
  seedPurchasingData() async {
    final category = await repository.upsertCategory(
      code: 'RAW',
      name: 'Raw materials',
    );
    final unit = await repository.upsertUnit(
      code: 'KG',
      name: 'Kilogram',
      dimension: 'MASS',
    );
    final product = await repository.upsertProduct(
      sku: 'ROLL-1',
      name: 'Cup roll',
      categoryId: category.id,
      baseUnitId: unit.id,
    );
    final supplier = await repository.upsertSupplier(
      code: 'SUP-1',
      name: 'Roll supplier',
    );
    final warehouse = await repository.upsertWarehouse(
      code: 'WH-1',
      name: 'Main warehouse',
    );
    final location = await repository.upsertLocation(
      warehouseId: warehouse.id,
      code: 'A1',
      name: 'Aisle 1',
    );
    return (
      product: product,
      supplier: supplier,
      warehouse: warehouse,
      location: location,
    );
  }

  Future<void> seedPartyRows() async {
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await localDatabase.database.insert('money_receivables', {
      'id': 'ar-1',
      'reference': 'AR-1',
      'customer_id': 'customer-1',
      'customer_name': 'Customer One',
      'source': 'SHIPMENT',
      'source_id': 'ship-1',
      'amount_decimal': '100.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'note': '',
      'created_at': now,
    });
    await localDatabase.database.insert('money_payables', {
      'id': 'ap-1',
      'reference': 'AP-1',
      'supplier_id': 'supplier-1',
      'supplier_name': 'Supplier One',
      'source': 'PURCHASE_RECEIPT',
      'source_id': 'receipt-1',
      'amount_decimal': '40.00',
      'due_date': '2026-02-15',
      'status': 'OPEN',
      'note': '',
      'created_at': now,
    });
  }

  Future<void> expectSqlRejected(Future<void> Function() action) async {
    var rejected = false;
    try {
      await action();
    } catch (_) {
      rejected = true;
    }
    expect(
      rejected,
      isTrue,
      reason: 'The SQL statement should have been rejected.',
    );
  }

  test(
    'manual cash movements do not require cashbox initialization',
    () async {
      await repository.addCashTransaction(
        direction: 'IN',
        amount: Decimal.parse('50.00'),
        category: 'DEPOSIT',
      );
      final rows = await repository.listCashTransactions();
      expect(rows, hasLength(1));
      expect(rows.single['amount_decimal'], '50.00');
    },
  );

  test(
    'manual cash out records without an opening balance restriction',
    () async {
      await repository.addCashTransaction(
        direction: 'OUT',
        amount: Decimal.parse('150.00'),
        category: 'WITHDRAWAL',
        partyName: 'Test',
      );
      final rows = await repository.listCashTransactions();
      expect(rows, hasLength(1));
      expect(rows.single['direction'], 'OUT');
      expect(rows.single['amount_decimal'], '150.00');
    },
  );

  test('manual deposits and withdrawals create separate ledger rows', () async {
    await repository.addCashTransaction(
      direction: 'IN',
      amount: Decimal.parse('50.00'),
      category: 'DEPOSIT',
    );
    await repository.addCashTransaction(
      direction: 'OUT',
      amount: Decimal.parse('150.00'),
      category: 'WITHDRAWAL',
    );
    final txns = await repository.listCashTransactions();
    expect(txns, hasLength(2));
    expect(txns.map((t) => t['direction']), containsAll(['IN', 'OUT']));
  });

  test('a credit purchase without cash payment stays a payable only', () async {
    final data = await seedPurchasingData();
    final order = await repository.createPurchaseOrder(
      supplierId: data.supplier.id,
      reference: 'PO-CREDIT',
      orderDate: DateTime.utc(2026, 2, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: data.product.id,
          quantity: Decimal.parse('4'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    await repository.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-CREDIT',
      receivedAt: DateTime.utc(2026, 2, 2),
      locationId: data.location.id,
      lines: [
        LocalPurchaseReceiptLine(
          productId: data.product.id,
          quantity: Decimal.parse('4'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    expect(await repository.listCashTransactions(), isEmpty);
    final payables = await repository.listMoneyPayables();
    expect(payables, hasLength(1));
    expect(payables.single['status'], 'OPEN');
    expect(payables.single['amount_decimal'], '8.00');
    expect(payables.single['remaining_decimal'], '8.00');
    expect(await repository.listMoneyReceivables(), isEmpty);
  });

  test(
    'duplicate product lines in one purchase receipt are rejected',
    () async {
      final data = await seedPurchasingData();
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-DUP-PRODUCT',
        orderDate: DateTime.utc(2026, 2, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('1'),
          ),
        ],
      );
      await expectLater(
        repository.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-DUP-PRODUCT',
          receivedAt: DateTime.utc(2026, 2, 2),
          locationId: data.location.id,
          lines: [
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: Decimal.parse('1'),
              unitPrice: Decimal.parse('1'),
            ),
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: Decimal.parse('1'),
              unitPrice: Decimal.parse('1'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      expect((await repository.listPurchaseOrders()).single.status, 'OPEN');
      expect(
        (await localDatabase.database.query('purchase_receipts')).length,
        0,
      );
    },
  );

  test(
    'a receipt with one invalid line rolls back every related write',
    () async {
      final data = await seedPurchasingData();
      final categories = await repository.listCategories();
      final units = await repository.listUnits();
      final secondProduct = await repository.upsertProduct(
        sku: 'INK-1',
        name: 'Printing ink',
        categoryId: categories.single.id,
        baseUnitId: units.single.id,
      );
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-ROLLBACK',
        orderDate: DateTime.utc(2026, 2, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('1'),
          ),
          LocalPurchaseOrderLine(
            productId: secondProduct.id,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('1'),
          ),
        ],
      );
      await expectLater(
        repository.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-ROLLBACK',
          receivedAt: DateTime.utc(2026, 2, 2),
          locationId: data.location.id,
          lines: [
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: Decimal.parse('3'),
              unitPrice: Decimal.parse('1'),
            ),
            LocalPurchaseReceiptLine(
              productId: secondProduct.id,
              quantity: Decimal.parse('6'),
              unitPrice: Decimal.parse('1'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      final db = localDatabase.database;
      expect((await db.query('purchase_receipts')).length, 0);
      expect((await db.query('purchase_receipt_lines')).length, 0);
      expect((await db.query('stock_movements')).length, 0);
      expect((await db.query('stock_ledger_entries')).length, 0);
      expect((await db.query('money_payables')).length, 0);
      final stillOpen = (await repository.listPurchaseOrders()).single;
      expect(stillOpen.status, 'OPEN');
      expect(await repository.inventoryBalances(), isEmpty);
    },
  );

  test('receivable settlement records cash and enforces outstanding amount', () async {
    await seedPartyRows();
    await repository.settleMoney(
      partyType: 'CUSTOMER',
      targetId: 'ar-1',
      amount: Decimal.parse('30.00'),
    );
    expect((await repository.listMoneyReceivables()).single['remaining_decimal'], '70.00');
    expect((await repository.listCashTransactions()).single['direction'], 'IN');
    await expectLater(
      repository.settleMoney(
        partyType: 'CUSTOMER',
        targetId: 'ar-1',
        amount: Decimal.parse('71.00'),
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('payable settlement records cash out without cashbox restrictions', () async {
    await seedPartyRows();
    await repository.settleMoney(
      partyType: 'SUPPLIER',
      targetId: 'ap-1',
      amount: Decimal.parse('40.00'),
    );
    expect((await repository.listMoneyPayables()).single['remaining_decimal'], '0.00');
    expect((await repository.listCashTransactions()).single['direction'], 'OUT');
  });

  test('settlements leave source status and ledger rows editable like V18', () async {
    await seedPartyRows();
    await repository.settleMoney(
      partyType: 'CUSTOMER', targetId: 'ar-1', amount: Decimal.parse('10.00'),
    );
    final db = localDatabase.database;
    await db.update('cash_transactions', {'note': 'edited'});
    await db.update('money_settlements', {'note': 'edited'});
    expect((await db.query('money_receivables')).single['status'], 'OPEN');
    expect((await db.query('cash_transactions')).single['note'], 'edited');
    expect((await db.query('money_settlements')).single['note'], 'edited');
  });

  test('settlement audit keeps authenticated actor attribution', () async {
    await seedPartyRows();
    final id = await repository.settleMoney(
      partyType: 'CUSTOMER',
      targetId: 'ar-1',
      amount: Decimal.parse('10.00'),
      settledAt: DateTime.utc(2026, 2, 3),
    );
    final events = await localDatabase.database.query(
      'audit_events',
      where: "entity_type = 'MONEY_SETTLEMENT' AND entity_id = ?",
      whereArgs: [id],
    );
    expect(events, hasLength(1));
    expect(events.single['actor_id'], kTestOwnerPrincipalId);
  });

  test('invalid settlement and cash precision are rejected', () async {
    await seedPartyRows();
    await expectLater(
      repository.settleMoney(
        partyType: 'CUSTOMER', targetId: 'ar-1', amount: Decimal.parse('101.00'),
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repository.addCashTransaction(
        direction: 'IN', amount: Decimal.parse('1.234'), category: 'DEPOSIT',
      ),
      throwsA(isA<StateError>()),
    );
  });
}