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

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'local_purchasing_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  test(
    'owner receipts never expose an auto-created default warehouse',
    () async {
      final data = await seedPurchasingData();
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-NO-DEFAULT',
        orderDate: DateTime.utc(2026, 2, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );
      await repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-NO-DEFAULT',
        receivedAt: DateTime.utc(2026, 2, 2),
        locationId: data.location.id,
        lines: [
          LocalPurchaseReceiptLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );

      final locations = await repository.listActiveLocations();
      expect(locations, hasLength(1));
      expect(locations.single['name'], 'Aisle 1');

      final defaultWarehouses = await localDatabase.database.query(
        'warehouses',
        where: 'code = ?',
        whereArgs: ['DEFAULT'],
      );
      expect(defaultWarehouses, isEmpty);
    },
  );

  test(
    'purchase orders expose ordered, received and remaining quantities',
    () async {
      final data = await seedPurchasingData();
      await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-1',
        orderDate: DateTime.utc(2026, 2, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      );

      final draft = (await repository.listPurchaseOrders()).single;
      expect(draft.reference, 'PO-1');
      expect(draft.status, 'OPEN');
      expect(draft.lines.single.quantity, Decimal.parse('10'));
      expect(draft.lines.single.received, Decimal.zero);
      expect(draft.lines.single.remaining, Decimal.parse('10'));

      await repository.recordPurchaseReceipt(
        purchaseOrderId: draft.id,
        reference: 'RCPT-1',
        receivedAt: DateTime.utc(2026, 2, 2),
        locationId: data.location.id,
        lines: [
          LocalPurchaseReceiptLine(
            productId: data.product.id,
            quantity: Decimal.parse('4'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      );

      final partial = (await repository.listPurchaseOrders()).single;
      expect(partial.status, 'PARTIALLY_RECEIVED');
      expect(partial.lines.single.received, Decimal.parse('4'));
      expect(partial.lines.single.remaining, Decimal.parse('6'));

      final balances = await repository.inventoryBalances();
      expect(balances.single.locationName, 'Aisle 1');
      expect(balances.single.warehouseName, 'Main warehouse');
      expect(balances.single.balance, Decimal.parse('4'));
      expect(balances.single.unitCost, Decimal.parse('5'));
      expect(balances.single.totalValue, Decimal.parse('20'));
      expect(balances.single.lastSupplierName, 'Roll supplier');

      await expectLater(
        repository.recordPurchaseReceipt(
          purchaseOrderId: draft.id,
          reference: 'RCPT-2',
          receivedAt: DateTime.utc(2026, 2, 3),
          locationId: data.location.id,
          lines: [
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: Decimal.parse('7'),
              unitPrice: Decimal.parse('5'),
            ),
          ],
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        (await repository.inventoryBalances()).single.balance,
        Decimal.parse('4'),
      );

      await repository.recordPurchaseReceipt(
        purchaseOrderId: draft.id,
        reference: 'RCPT-3',
        receivedAt: DateTime.utc(2026, 2, 4),
        locationId: data.location.id,
        lines: [
          LocalPurchaseReceiptLine(
            productId: data.product.id,
            quantity: Decimal.parse('6'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      );

      final closed = (await repository.listPurchaseOrders()).single;
      expect(closed.status, 'CLOSED');
      expect(closed.lines.single.remaining, Decimal.zero);
      expect(
        (await repository.inventoryBalances()).single.balance,
        Decimal.parse('10'),
      );
    },
  );

  test(
    'multiple partial receipts stay open until the balance is received',
    () async {
      final data = await seedPurchasingData();
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-MULTI',
        orderDate: DateTime.utc(2026, 3, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      );

      for (final (index, quantity) in ['3', '2', '4'].indexed) {
        final received = Decimal.parse(quantity);
        await repository.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-MULTI-$index',
          receivedAt: DateTime.utc(2026, 3, 2 + index),
          locationId: data.location.id,
          lines: [
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: received,
              unitPrice: Decimal.parse('5'),
            ),
          ],
        );
        final current = (await repository.listPurchaseOrders()).single;
        final totalReceived = ['3', '2', '4']
            .take(index + 1)
            .fold<Decimal>(
              Decimal.zero,
              (sum, value) => sum + Decimal.parse(value),
            );
        expect(current.lines.single.received, totalReceived);
        expect(
          current.status,
          totalReceived == Decimal.parse('10')
              ? 'CLOSED'
              : 'PARTIALLY_RECEIVED',
        );
      }

      expect(
        (await repository.inventoryBalances()).single.balance,
        Decimal.parse('9'),
      );
    },
  );

  test(
    'duplicate receipt references are rejected without posting twice',
    () async {
      final data = await seedPurchasingData();
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-DUP',
        orderDate: DateTime.utc(2026, 3, 5),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      );
      final receiptLines = [
        LocalPurchaseReceiptLine(
          productId: data.product.id,
          quantity: Decimal.parse('4'),
          unitPrice: Decimal.parse('5'),
        ),
      ];

      await repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-DUP',
        receivedAt: DateTime.utc(2026, 3, 6),
        locationId: data.location.id,
        lines: receiptLines,
      );

      await expectLater(
        repository.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-DUP',
          receivedAt: DateTime.utc(2026, 3, 7),
          locationId: data.location.id,
          lines: receiptLines,
        ),
        throwsA(isA<StateError>()),
      );

      expect(
        (await repository.inventoryBalances()).single.balance,
        Decimal.parse('4'),
      );
      expect(
        (await repository.listPurchaseOrders()).single.lines.single.received,
        Decimal.parse('4'),
      );

      final db = localDatabase.database;
      expect(
        (await db.query(
          'purchase_receipts',
          where: 'reference = ?',
          whereArgs: ['RCPT-DUP'],
        )).length,
        1,
      );
      expect(
        (await db.query(
          'audit_events',
          where: 'action = ?',
          whereArgs: ['PURCHASE_RECEIPT_POSTED'],
        )).length,
        1,
      );
      expect(
        (await db.query(
          'sync_journal',
          where: 'entity_type = ?',
          whereArgs: ['PURCHASE_RECEIPT'],
        )).length,
        1,
      );
    },
  );

  test(
    'a receipt with one invalid line rolls back every related write',
    () async {
      final data = await seedPurchasingData();
      final unit = await repository.listUnits();
      final category = await repository.listCategories();
      final secondProduct = await repository.upsertProduct(
        sku: 'INK-1',
        name: 'Printing ink',
        categoryId: category.single.id,
        baseUnitId: unit.single.id,
      );
      final order = await repository.createPurchaseOrder(
        supplierId: data.supplier.id,
        reference: 'PO-ROLLBACK',
        orderDate: DateTime.utc(2026, 3, 8),
        lines: [
          LocalPurchaseOrderLine(
            productId: data.product.id,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('5'),
          ),
          LocalPurchaseOrderLine(
            productId: secondProduct.id,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );

      await expectLater(
        repository.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-ROLLBACK',
          receivedAt: DateTime.utc(2026, 3, 9),
          locationId: data.location.id,
          lines: [
            LocalPurchaseReceiptLine(
              productId: data.product.id,
              quantity: Decimal.parse('5'),
              unitPrice: Decimal.parse('5'),
            ),
            LocalPurchaseReceiptLine(
              productId: secondProduct.id,
              quantity: Decimal.parse('6'),
              unitPrice: Decimal.parse('2'),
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
      expect((await db.query('last_purchase_cost_history')).length, 0);
      final stillOpen = (await repository.listPurchaseOrders()).single;
      expect(stillOpen.status, 'OPEN');
      expect(
        stillOpen.lines.every((line) => line.received == Decimal.zero),
        isTrue,
      );
      expect(await repository.inventoryBalances(), isEmpty);
    },
  );

  test('receipts reject an inactive or missing storage location', () async {
    final data = await seedPurchasingData();
    final order = await repository.createPurchaseOrder(
      supplierId: data.supplier.id,
      reference: 'PO-2',
      orderDate: DateTime.utc(2026, 2, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: data.product.id,
          quantity: Decimal.parse('2'),
          unitPrice: Decimal.parse('5'),
        ),
      ],
    );

    await expectLater(
      repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-MISSING',
        receivedAt: DateTime.utc(2026, 2, 2),
        locationId: 'does-not-exist',
        lines: [
          LocalPurchaseReceiptLine(
            productId: data.product.id,
            quantity: Decimal.parse('2'),
            unitPrice: Decimal.parse('5'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );

    expect(await repository.listPurchaseOrders(), hasLength(1));
    expect((await repository.listPurchaseOrders()).single.status, 'OPEN');
    expect(await repository.inventoryBalances(), isEmpty);
  });
}
