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
        'local_master_data_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  test(
    'categories, units, warehouses and locations can be created and edited',
    () async {
      final category = await repository.upsertCategory(
        code: 'RAW',
        name: 'Raw materials',
      );
      final unit = await repository.upsertUnit(
        code: 'KG',
        name: 'Kilogram',
        dimension: 'MASS',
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

      expect((await repository.listCategories()).single.name, 'Raw materials');
      expect((await repository.listUnits()).single.dimension, 'MASS');
      expect((await repository.listWarehouses()).single.code, 'WH-1');
      final locations = await repository.listLocations();
      expect(locations.single.warehouseName, 'Main warehouse');

      final edited = await repository.upsertCategory(
        id: category.id,
        code: 'RAW',
        name: 'Raw and packing materials',
      );
      expect(edited.id, category.id);
      expect(
        (await repository.listCategories()).single.name,
        'Raw and packing materials',
      );

      final editedUnit = await repository.upsertUnit(
        id: unit.id,
        code: 'KG',
        name: 'Kilogram (net)',
        dimension: 'MASS',
      );
      expect(editedUnit.id, unit.id);
      expect((await repository.listUnits()).single.name, 'Kilogram (net)');

      final editedLocation = await repository.upsertLocation(
        id: location.id,
        warehouseId: warehouse.id,
        code: 'A1',
        name: 'Aisle one',
      );
      expect(editedLocation.id, location.id);
      expect((await repository.listLocations()).single.name, 'Aisle one');
    },
  );

  test(
    'a warehouse registration creates and renames its own location',
    () async {
      final warehouse = await repository.upsertWarehouseWithLocation(
        code: 'WH-1',
        name: 'Main warehouse',
        locationName: 'Aisle 1',
      );
      var locations = await repository.listLocations();
      expect(locations, hasLength(1));
      expect(locations.single.warehouseId, warehouse.id);
      expect(locations.single.name, 'Aisle 1');
      expect(locations.single.code, 'LOC-0001');
      final locationId = locations.single.id;

      await repository.upsertWarehouseWithLocation(
        id: warehouse.id,
        code: 'WH-1',
        name: 'Main store',
        locationName: 'Aisle 2',
      );
      locations = await repository.listLocations();
      expect(locations, hasLength(1));
      expect(locations.single.id, locationId);
      expect(locations.single.name, 'Aisle 2');
      expect((await repository.listWarehouses()).single.name, 'Main store');

      await repository.upsertWarehouseWithLocation(
        id: warehouse.id,
        code: 'WH-1',
        name: 'Main store',
        locationName: 'Aisle 2',
        active: false,
      );
      expect(await repository.listActiveLocations(), isEmpty);
    },
  );

  test('products, suppliers and customers are persisted and listed', () async {
    final category = await repository.upsertCategory(
      code: 'FG',
      name: 'Finished goods',
    );
    final unit = await repository.upsertUnit(
      code: 'EA',
      name: 'Each',
      dimension: 'COUNT',
    );

    final product = await repository.upsertProduct(
      sku: 'CUP-8',
      name: '8oz printed cup',
      categoryId: category.id,
      baseUnitId: unit.id,
      description: 'Single wall',
    );
    final supplier = await repository.upsertSupplier(
      code: 'SUP-1',
      name: 'Board supplier',
      phone: '01000000000',
    );
    final customer = await repository.upsertCustomer(
      code: 'CUS-1',
      name: 'Cafe One',
      businessType: 'Coffee shop',
      address: 'Cairo',
    );

    expect((await repository.listProducts()).single.sku, 'CUP-8');
    expect((await repository.listSuppliers()).single.phone, '01000000000');
    expect((await repository.listCustomers()).single.address, 'Cairo');
    expect(customer.businessType, 'Coffee shop');

    // Stored in its own column, while the legacy email column stays empty so
    // older backup files can still be restored.
    final raw = await localDatabase.database.query(
      'customers',
      where: 'id = ?',
      whereArgs: [customer.id],
    );
    expect(raw.single['business_type'], 'Coffee shop');
    expect(raw.single['email'], '');

    final updatedProduct = await repository.upsertProduct(
      id: product.id,
      sku: 'CUP-8',
      name: '8oz printed cup (new print)',
      categoryId: category.id,
      baseUnitId: unit.id,
    );
    expect(updatedProduct.id, product.id);
    expect(
      (await repository.listProducts()).single.name,
      '8oz printed cup (new print)',
    );

    expect(
      (await repository.upsertSupplier(
        id: supplier.id,
        code: 'SUP-1',
        name: 'Board supplier',
        phone: '01111111111',
      )).id,
      supplier.id,
    );
    expect((await repository.listSuppliers()).single.phone, '01111111111');
    expect(
      (await repository.upsertCustomer(
        id: customer.id,
        code: 'CUS-1',
        name: 'Cafe One',
        address: 'Giza',
      )).id,
      customer.id,
    );
    expect((await repository.listCustomers()).single.address, 'Giza');
  });

  test('inventory balances are derived from posted ledger entries', () async {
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

    final order = await repository.createPurchaseOrder(
      supplierId: supplier.id,
      reference: 'PO-1',
      orderDate: DateTime.utc(2026, 1, 5),
      lines: [
        LocalPurchaseOrderLine(
          productId: product.id,
          quantity: Decimal.parse('100'),
          unitPrice: Decimal.parse('10'),
        ),
      ],
    );
    await repository.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-1',
      receivedAt: DateTime.utc(2026, 1, 6),
      lines: [
        LocalPurchaseReceiptLine(
          productId: product.id,
          quantity: Decimal.parse('100'),
          unitPrice: Decimal.parse('10'),
        ),
      ],
    );

    final balances = await repository.inventoryBalances();
    expect(balances, hasLength(1));
    expect(balances.single.sku, 'ROLL-1');
    expect(balances.single.baseUnitCode, 'KG');
    expect(balances.single.balance, Decimal.parse('100'));
    expect(balances.single.locationName, 'Default location');
    expect(balances.single.warehouseName, 'Default warehouse');
  });

  test(
    'blank master-data values are rejected before any row is written',
    () async {
      await expectLater(
        repository.upsertCategory(code: '  ', name: 'Raw'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        repository.upsertUnit(code: 'KG', name: 'Kilogram', dimension: ''),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        repository.upsertWarehouse(code: 'WH', name: ''),
        throwsA(isA<StateError>()),
      );
      expect(await repository.listCategories(), isEmpty);
      expect(await repository.listUnits(), isEmpty);
      expect(await repository.listWarehouses(), isEmpty);
    },
  );
}
