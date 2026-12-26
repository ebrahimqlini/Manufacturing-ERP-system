import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/data/local_inventory_repository.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  late LocalDatabase localDatabase;
  late LocalBusinessRepository repo;
  late String databasePath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<({String supplierId, String productId, String locationId})> seed({
    bool supplierActive = true,
    bool productActive = true,
  }) async {
    final db = localDatabase.database;
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await db.insert('suppliers', {
      'id': 'sup-1',
      'code': 'S1',
      'name': 'Supplier One',
      'phone': '',
      'email': '',
      'address': '',
      'active': supplierActive ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('product_categories', {
      'id': 'cat-1',
      'code': 'CAT1',
      'name': 'Cat',
      'active': 1,
    });
    await db.insert('units', {
      'id': 'u-1',
      'code': 'KG',
      'name': 'Kilogram',
      'dimension': 'MASS',
    });
    await db.insert('products', {
      'id': 'p1',
      'sku': 'RM-1',
      'name': 'Raw',
      'category_id': 'cat-1',
      'base_unit_id': 'u-1',
      'active': productActive ? 1 : 0,
      'is_raw': 1,
      'updated_at': now,
    });
    await db.insert('warehouses', {
      'id': 'wh-1',
      'code': 'WH1',
      'name': 'Main',
      'active': 1,
    });
    await db.insert('storage_locations', {
      'id': 'loc-1',
      'warehouse_id': 'wh-1',
      'code': 'L1',
      'name': 'Loc1',
      'active': 1,
    });
    await db.insert('storage_locations', {
      'id': 'loc-2',
      'warehouse_id': 'wh-1',
      'code': 'L2',
      'name': 'Loc2',
      'active': 1,
    });
    return (supplierId: 'sup-1', productId: 'p1', locationId: 'loc-1');
  }

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}exec2_gap_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    repo = LocalBusinessRepository(
      localDatabase,
      authorization: await seedLocalOwner(localDatabase),
    );
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test('supplier inactive before receipt is rejected and no side effects are written', () async {
    final d = await seed(supplierActive: true);
    final order = await repo.createPurchaseOrder(
      supplierId: d.supplierId,
      reference: 'PO-1',
      orderDate: DateTime.utc(2026, 1, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: d.productId,
          quantity: Decimal.parse('5'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    await localDatabase.database.update(
      'suppliers',
      {'active': 0},
      where: 'id = ?',
      whereArgs: [d.supplierId],
    );
    await expectLater(
      () => repo.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-1',
        receivedAt: DateTime.utc(2026, 1, 2),
        locationId: d.locationId,
        lines: [
          LocalPurchaseReceiptLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    final db = localDatabase.database;
    expect((await db.query('purchase_receipts')).length, 0);
    expect((await db.query('stock_movements')).length, 0);
    expect((await db.query('money_payables')).length, 0);
    final still = (await repo.listPurchaseOrders()).single;
    expect(still.status, 'OPEN');
    expect(still.lines.single.received, Decimal.zero);
  });

  test('missing supplier and missing/inactive product are rejected', () async {
    final d = await seed();
    await expectLater(
      () => repo.createPurchaseOrder(
        supplierId: 'missing',
        reference: 'PO-BAD',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('1'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      () => repo.createPurchaseOrder(
        supplierId: d.supplierId,
        reference: 'PO-BAD2',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: 'missing-product',
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('1'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    await localDatabase.database.update(
      'products',
      {'active': 0},
      where: 'id = ?',
      whereArgs: [d.productId],
    );
    await expectLater(
      () => repo.createPurchaseOrder(
        supplierId: d.supplierId,
        reference: 'PO-BAD3',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('1'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('inactive product is rejected at receipt time and rolls back', () async {
    final d = await seed();
    final order = await repo.createPurchaseOrder(
      supplierId: d.supplierId,
      reference: 'PO-1',
      orderDate: DateTime.utc(2026, 1, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: d.productId,
          quantity: Decimal.parse('5'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    await localDatabase.database.update(
      'products',
      {'active': 0},
      where: 'id = ?',
      whereArgs: [d.productId],
    );
    await expectLater(
      () => repo.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-1',
        receivedAt: DateTime.utc(2026, 1, 2),
        locationId: d.locationId,
        lines: [
          LocalPurchaseReceiptLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    final db = localDatabase.database;
    expect((await db.query('purchase_receipts')).length, 0);
    expect((await db.query('stock_movements')).length, 0);
  });

  test('duplicate receipt reference does not duplicate stock/payable/movement/audit effects', () async {
    final d = await seed();
    final order = await repo.createPurchaseOrder(
      supplierId: d.supplierId,
      reference: 'PO-1',
      orderDate: DateTime.utc(2026, 1, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: d.productId,
          quantity: Decimal.parse('5'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    await repo.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-1',
      receivedAt: DateTime.utc(2026, 1, 2),
      locationId: d.locationId,
      lines: [
        LocalPurchaseReceiptLine(
          productId: d.productId,
          quantity: Decimal.parse('2'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    await expectLater(
      () => repo.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-1',
        receivedAt: DateTime.utc(2026, 1, 2),
        locationId: d.locationId,
        lines: [
          LocalPurchaseReceiptLine(
            productId: d.productId,
            quantity: Decimal.parse('2'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    final db = localDatabase.database;
    expect((await db.query('purchase_receipts')).length, 1);
    expect((await db.query('stock_movements')).length, 1);
    expect((await db.query('money_payables')).length, 1);
    final bal = await db.rawQuery(
      "SELECT SUM(CAST(quantity_delta_decimal AS NUMERIC)) as bal FROM stock_ledger_entries WHERE product_id=?",
      [d.productId],
    );
    expect(bal.single['bal'].toString(), '2');
  });

  test(
    'inventory originEventId idempotency does not duplicate movement',
    () async {
      final d = await seed();
      final auth = await seedLocalOwner(localDatabase);
      final inv = LocalInventoryRepository(localDatabase, authorization: auth);
      final id1 = await inv.postMovement(
        reference: 'OPEN-1',
        movementType: 'OPENING',
        postedAt: DateTime.utc(2026, 1, 1),
        entries: [
          LocalStockEntry(
            productId: d.productId,
            locationId: d.locationId,
            baseUnitCode: 'KG',
            quantityDelta: Decimal.parse('5'),
          ),
        ],
        reason: 'seed',
        originEventId: 'evt-1',
      );
      final id2 = await inv.postMovement(
        reference: 'OPEN-1',
        movementType: 'OPENING',
        postedAt: DateTime.utc(2026, 1, 1),
        entries: [
          LocalStockEntry(
            productId: d.productId,
            locationId: d.locationId,
            baseUnitCode: 'KG',
            quantityDelta: Decimal.parse('5'),
          ),
        ],
        reason: 'seed',
        originEventId: 'evt-1',
      );
      expect(id2, id1);
      final db = localDatabase.database;
      expect((await db.query('stock_movements')).length, 1);
      expect((await db.query('stock_ledger_entries')).length, 1);
    },
  );
}
