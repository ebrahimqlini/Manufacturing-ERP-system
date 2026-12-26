import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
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

  setUp(() async {
    databasePath = '${await getDatabasesPath()}${Platform.pathSeparator}purch_conc_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    repo = LocalBusinessRepository(localDatabase, authorization: await seedLocalOwner(localDatabase));
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test('concurrent receipt submissions cannot over-receive or duplicate side effects', () async {
    final db = localDatabase.database;
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await db.insert('suppliers', {'id': 'sup-1', 'code': 'S1', 'name': 'Supplier One', 'phone': '', 'email': '', 'address': '', 'active': 1, 'created_at': now, 'updated_at': now});
    await db.insert('product_categories', {'id': 'cat-1', 'code': 'CAT1', 'name': 'Cat', 'active': 1});
    await db.insert('units', {'id': 'u-1', 'code': 'KG', 'name': 'Kilogram', 'dimension': 'MASS'});
    await db.insert('products', {'id': 'p1', 'sku': 'RM-1', 'name': 'Raw', 'category_id': 'cat-1', 'base_unit_id': 'u-1', 'active': 1, 'is_raw': 1, 'updated_at': now});
    await db.insert('warehouses', {'id': 'wh-1', 'code': 'WH1', 'name': 'Main', 'active': 1});
    await db.insert('storage_locations', {'id': 'loc-1', 'warehouse_id': 'wh-1', 'code': 'L1', 'name': 'Loc1', 'active': 1});

    final order = await repo.createPurchaseOrder(
      supplierId: 'sup-1',
      reference: 'PO-1',
      orderDate: DateTime.utc(2026, 1, 1),
      lines: [LocalPurchaseOrderLine(productId: 'p1', quantity: Decimal.parse('5'), unitPrice: Decimal.parse('2'))],
    );

    final results = await Future.wait([
      repo.recordPurchaseReceipt(purchaseOrderId: order.id, reference: 'RCPT-A', receivedAt: DateTime.utc(2026,1,2), locationId: 'loc-1', lines: [LocalPurchaseReceiptLine(productId: 'p1', quantity: Decimal.parse('5'), unitPrice: Decimal.parse('2'))]).then((_) => 'ok').catchError((_) => 'err'),
      repo.recordPurchaseReceipt(purchaseOrderId: order.id, reference: 'RCPT-B', receivedAt: DateTime.utc(2026,1,2), locationId: 'loc-1', lines: [LocalPurchaseReceiptLine(productId: 'p1', quantity: Decimal.parse('5'), unitPrice: Decimal.parse('2'))]).then((_) => 'ok').catchError((_) => 'err'),
    ]);

    expect(results.where((r) => r == 'ok').length, 1);
    expect(results.where((r) => r == 'err').length, 1);

    expect((await db.query('purchase_receipts')).length, 1);
    expect((await db.query('stock_movements', where: "movement_type = 'RECEIPT'")).length, 1);
    expect((await db.query('money_payables')).length, 1);

    final bal = await db.rawQuery("SELECT SUM(CAST(quantity_delta_decimal AS NUMERIC)) as bal FROM stock_ledger_entries WHERE product_id='p1'");
    expect(Decimal.parse(bal.single['bal'].toString()), Decimal.parse('5'));

    final refreshed = (await repo.listPurchaseOrders()).single;
    expect(refreshed.status, 'CLOSED');
    expect(refreshed.lines.single.received, Decimal.parse('5'));
    expect(refreshed.lines.single.remaining, Decimal.zero);
  });
}