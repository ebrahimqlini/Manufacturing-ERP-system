import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  databaseFactory = databaseFactoryFfi;
  sqfliteFfiInit();
  test('local business repository persists products, suppliers and purchase receipts', () async {
    final dbPath =
        '${await getDatabasesPath()}${Platform.pathSeparator}local_business_repository_test.sqlite';
    final localDatabase = LocalDatabase();
    await localDatabase.open(path: dbPath);
    addTearDown(() async {
      await localDatabase.close();
      await deleteDatabase(dbPath);
    });

    final repository = LocalBusinessRepository(
      localDatabase,
      authorization: await seedLocalOwner(localDatabase),
    );

    final category = await localDatabase.database.insert('product_categories', {
      'id': 'cat-1',
      'code': 'RAW',
      'name': 'Raw materials',
      'active': 1,
    });
    expect(category, isNotNull);

    final unit = await localDatabase.database.insert('units', {
      'id': 'unit-1',
      'code': 'KG',
      'name': 'Kilogram',
      'dimension': 'MASS',
    });
    expect(unit, isNotNull);

    final product = await repository.upsertProduct(
      sku: 'RM-100',
      name: 'Pulp',
      categoryId: 'cat-1',
      baseUnitId: 'unit-1',
      description: 'Paper pulp',
      active: true,
    );
    expect(product.sku, 'RM-100');
    expect((await repository.listProducts()).length, 1);

    final supplier = await repository.upsertSupplier(
      code: 'SUP-1',
      name: 'North Paper',
      phone: '01012345678',
      email: 'north@test.local',
      address: 'Main street',
    );
    expect(supplier.code, 'SUP-1');

    final order = await repository.createPurchaseOrder(
      supplierId: supplier.id,
      reference: 'PO-100',
      orderDate: DateTime.utc(2025, 1, 10),
      lines: [
        LocalPurchaseOrderLine(
          productId: product.id,
          quantity: Decimal.parse('25.5'),
          unitPrice: Decimal.parse('9.25'),
        ),
      ],
    );
    expect(order.reference, 'PO-100');

    final receiptId = await repository.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-100',
      receivedAt: DateTime.utc(2025, 1, 12),
      lines: [
        LocalPurchaseReceiptLine(
          productId: product.id,
          quantity: Decimal.parse('20.0'),
          unitPrice: Decimal.parse('9.25'),
        ),
      ],
    );
    expect(receiptId, isNotEmpty);

    expect(
      () => repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-100',
        receivedAt: DateTime.utc(2025, 1, 12),
        lines: [
          LocalPurchaseReceiptLine(
            productId: product.id,
            quantity: Decimal.parse('1.0'),
            unitPrice: Decimal.parse('9.25'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );

    expect(
      () => repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-200',
        receivedAt: DateTime.utc(2025, 1, 13),
        lines: [
          LocalPurchaseReceiptLine(
            productId: product.id,
            quantity: Decimal.parse('40.0'),
            unitPrice: Decimal.parse('9.25'),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
  });
}
