import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  late LocalDatabase localDatabase;
  late LocalBusinessRepository authed;
  late LocalBusinessRepository unauth;
  late String databasePath;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<({String supplierId, String productId, String locationId})>
  seed() async {
    final db = localDatabase.database;
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await db.insert('suppliers', {
      'id': 'sup-1',
      'code': 'S1',
      'name': 'Supplier One',
      'phone': '',
      'email': '',
      'address': '',
      'active': 1,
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
      'active': 1,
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
    return (supplierId: 'sup-1', productId: 'p1', locationId: 'loc-1');
  }

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}purch_auth_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    authed = LocalBusinessRepository(
      localDatabase,
      authorization: await seedLocalOwner(localDatabase),
    );
    unauth = LocalBusinessRepository(
      localDatabase,
      authorization: LocalAuthorizationService(localDatabase),
    );
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test(
    'unauthorized actors cannot create or receive purchase orders',
    () async {
      final d = await seed();
      final order = await authed.createPurchaseOrder(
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

      await expectLater(
        () => unauth.createPurchaseOrder(
          supplierId: d.supplierId,
          reference: 'PO-X',
          orderDate: DateTime.utc(2026, 1, 1),
          lines: [
            LocalPurchaseOrderLine(
              productId: d.productId,
              quantity: Decimal.one,
              unitPrice: Decimal.one,
            ),
          ],
        ),
        throwsA(anything),
      );
      await expectLater(
        () => unauth.recordPurchaseReceipt(
          purchaseOrderId: order.id,
          reference: 'RCPT-X',
          receivedAt: DateTime.utc(2026, 1, 2),
          locationId: d.locationId,
          lines: [
            LocalPurchaseReceiptLine(
              productId: d.productId,
              quantity: Decimal.one,
              unitPrice: Decimal.parse('2'),
            ),
          ],
        ),
        throwsA(anything),
      );
      await authed.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-1',
        receivedAt: DateTime.utc(2026, 1, 2),
        locationId: d.locationId,
        lines: [
          LocalPurchaseReceiptLine(
            productId: d.productId,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );

      final db = localDatabase.database;
      expect((await db.query('purchase_orders')).length, 1);
      expect((await db.query('purchase_receipts')).length, 1);
    },
  );
}
