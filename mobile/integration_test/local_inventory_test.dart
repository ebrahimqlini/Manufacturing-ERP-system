import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/data/local_inventory_repository.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('local database migrates and inventory postings are atomic', (
    tester,
  ) async {
    final path =
        '${await getDatabasesPath()}${Platform.pathSeparator}factory_local_test_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    final localDatabase = LocalDatabase();
    final database = await localDatabase.open(path: path);
    addTearDown(() async {
      await localDatabase.close();
      await deleteDatabase(path);
    });

    expect(await database.getVersion(), LocalDatabase.schemaVersion);
    for (final id in ['expense-1', 'expense-2']) {
      await database.insert('monthly_expenses', {
        'id': id,
        'year': 2025,
        'month': 1,
        'expense_type': 'LABOR',
        'expense_date': DateTime.utc(2025, 1, 1).toIso8601String(),
        'description': 'Payroll',
        'created_at': DateTime.utc(2025, 1, 1).toIso8601String(),
      });
    }
    await database.insert('factory_profile', {
      'id': 1,
      'factory_id': 'factory-1',
      'factory_name': 'Test factory',
      'address': '',
      'phone': '',
      'timezone': 'UTC',
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await database.insert('product_categories', {
      'id': 'category-1',
      'code': 'RAW',
      'name': 'Raw materials',
    });
    await database.insert('units', {
      'id': 'unit-1',
      'code': 'KG',
      'name': 'Kilogram',
      'dimension': 'MASS',
    });
    await database.insert('products', {
      'id': 'product-1',
      'sku': 'RM-1',
      'name': 'Paper stock',
      'category_id': 'category-1',
      'base_unit_id': 'unit-1',
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await database.insert('warehouses', {
      'id': 'warehouse-1',
      'code': 'MAIN',
      'name': 'Main warehouse',
    });
    await database.insert('storage_locations', {
      'id': 'location-1',
      'warehouse_id': 'warehouse-1',
      'code': 'A',
      'name': 'Location A',
    });
    await database.insert('storage_locations', {
      'id': 'location-2',
      'warehouse_id': 'warehouse-1',
      'code': 'B',
      'name': 'Location B',
    });

    final repository = LocalInventoryRepository(localDatabase);
    final postedAt = DateTime.utc(2025, 1, 1);
    final receipt = await repository.postMovement(
      reference: 'RCPT-1',
      movementType: 'RECEIPT',
      postedAt: postedAt,
      entries: [
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-1',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('10.125'),
        ),
      ],
      reason: '',
      originEventId: 'event-receipt',
    );
    expect(
      await repository.balanceFor(
        productId: 'product-1',
        locationId: 'location-1',
      ),
      Decimal.parse('10.125'),
    );

    final issueId = await repository.postMovement(
      reference: 'ISSUE-1',
      movementType: 'ISSUE',
      postedAt: postedAt,
      entries: [
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-1',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('-3.125'),
        ),
      ],
      reason: '',
    );
    await repository.postMovement(
      reference: 'REVERSAL-1',
      movementType: 'REVERSAL',
      postedAt: postedAt,
      entries: [
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-1',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('3.125'),
        ),
      ],
      reason: 'Correcting test issue',
      reversalOf: issueId,
    );

    await repository.postMovement(
      reference: 'TRANSFER-1',
      movementType: 'TRANSFER',
      postedAt: postedAt,
      entries: [
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-1',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('-2'),
        ),
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-2',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('2'),
        ),
      ],
      reason: '',
    );
    expect(
      await repository.balanceFor(
        productId: 'product-1',
        locationId: 'location-1',
      ),
      Decimal.parse('8.125'),
    );
    expect(
      await repository.balanceFor(
        productId: 'product-1',
        locationId: 'location-2',
      ),
      Decimal.parse('2'),
    );

    final replay = await repository.postMovement(
      reference: 'RCPT-1',
      movementType: 'RECEIPT',
      postedAt: postedAt,
      entries: [
        LocalStockEntry(
          productId: 'product-1',
          locationId: 'location-1',
          baseUnitCode: 'KG',
          quantityDelta: Decimal.parse('10.125'),
        ),
      ],
      reason: '',
      originEventId: 'event-receipt',
    );
    expect(replay, receipt);

    await expectLater(
      repository.postMovement(
        reference: 'ISSUE-TOO-MUCH',
        movementType: 'ISSUE',
        postedAt: postedAt,
        entries: [
          LocalStockEntry(
            productId: 'product-1',
            locationId: 'location-1',
            baseUnitCode: 'KG',
            quantityDelta: Decimal.parse('-11'),
          ),
        ],
        reason: '',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await repository.balanceFor(
        productId: 'product-1',
        locationId: 'location-1',
      ),
      Decimal.parse('8.125'),
    );
  });
}
