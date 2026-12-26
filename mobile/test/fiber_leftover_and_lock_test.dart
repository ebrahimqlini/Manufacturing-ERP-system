import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late LocalAuthorizationService ownerAuth;
  late String rawId;
  late String finishedId;
  late String orderIdHandle;

  setUp(() async {
    final path =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'leftover_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: path);
    final ownerAuthValue = await seedLocalOwner(localDatabase);
    ownerAuth = ownerAuthValue;
    repository = LocalBusinessRepository(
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
      'id': 'unit-ea',
      'code': 'EA',
      'name': 'Each',
      'dimension': 'COUNT',
    });
    await localDatabase.database.insert('warehouses', {
      'id': 'wh-1',
      'code': 'MAIN',
      'name': 'Main',
      'active': 1,
    });
    await localDatabase.database.insert('storage_locations', {
      'id': 'default',
      'warehouse_id': 'wh-1',
      'code': 'DEFAULT',
      'name': 'Default',
      'active': 1,
    });

    rawId = (await repository.upsertProduct(
      sku: 'FIBER-BOARD',
      name: 'Fiber board',
      categoryId: 'category-raw',
      baseUnitId: 'unit-kg',
    )).id;
    finishedId = (await repository.upsertProduct(
      sku: 'FIBER-TRAY',
      name: 'Fiber tray',
      categoryId: 'category-fg',
      baseUnitId: 'unit-ea',
    )).id;

    final supplierId = (await repository.upsertSupplier(
      code: 'SUP-1',
      name: 'Board supplier',
    )).id;
    await repository.createPurchaseOrder(
      supplierId: supplierId,
      reference: 'PO-LEFTOVER',
      orderDate: DateTime.utc(2025, 1, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: rawId,
          quantity: Decimal.parse('10'),
          unitPrice: Decimal.parse('5'),
        ),
      ],
    );
    final pos = await localDatabase.database.query('purchase_orders');
    final poId = pos.first['id']! as String;
    await repository.recordPurchaseReceipt(
      purchaseOrderId: poId,
      reference: 'RCPT-LEFTOVER',
      receivedAt: DateTime.utc(2025, 1, 5),
      lines: [
        LocalPurchaseReceiptLine(
          productId: rawId,
          quantity: Decimal.parse('10'),
          unitPrice: Decimal.parse('5'),
        ),
      ],
    );

    final orderId = await repository.createProductionOrder(
      reference: 'PROD-LEFTOVER',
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
    // Keep a handle to the order id for the test body via a closure variable.
    // (Stored on the repository is not possible; use a global-ish field.)
    orderIdHandle = orderId;
  });

  tearDown(() async {
    await localDatabase.close();
  });

  test(
    'usable leftover fiber boards return to raw-material inventory',
    () async {
      final orderId = orderIdHandle;
      // Damaged material is waste, bounded by issued quantity.
      await repository.recordProductionMaterialWaste(
        orderId: orderId,
        materialId: rawId,
        quantity: Decimal.parse('1'),
        occurredAt: DateTime.utc(2025, 3, 3),
        qualifiesForProfit: true,
      );

      // Usable leftover returns to inventory (not waste).
      final returnId = await repository.returnProductionMaterial(
        orderId: orderId,
        productId: rawId,
        quantity: Decimal.parse('2'),
        occurredAt: DateTime.utc(2025, 3, 4),
      );
      expect(returnId, isNotEmpty);

      // Leftover beyond issued - waste - returned is rejected.
      await expectLater(
        repository.returnProductionMaterial(
          orderId: orderId,
          productId: rawId,
          quantity: Decimal.parse('8'),
          occurredAt: DateTime.utc(2025, 3, 4),
        ),
        throwsA(isA<StateError>()),
      );

      // Waste accounting unchanged: only 1 unit is waste.
      final wasteRows = await localDatabase.database.query(
        'production_material_waste',
        where: 'order_id = ? AND reversal_of IS NULL',
        whereArgs: [orderId],
      );
      expect(wasteRows, hasLength(1));
      expect(wasteRows.first['quantity_decimal'], '1');

      // Returned leftover posted a receipt movement, restoring stock.
      final returnRows = await localDatabase.database.query(
        'production_material_returns',
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      expect(returnRows, hasLength(1));
      expect(returnRows.first['quantity_decimal'], '2');

      // Idempotent replay returns the same id.
      final replayId = await repository.returnProductionMaterial(
        orderId: orderId,
        productId: rawId,
        quantity: Decimal.parse('2'),
        occurredAt: DateTime.utc(2025, 3, 4),
        submissionKey: returnRows.first['submission_key'] as String,
      );
      expect(replayId, returnId);
    },
  );

  test(
    'fiber product uses a single forming operation (no extra stages)',
    () async {
      // The production order created above carries exactly one operation.
      final ops = await localDatabase.database.query(
        'production_order_operations',
        where: 'order_id = ?',
        whereArgs: [orderIdHandle],
      );
      expect(ops, hasLength(1));
      expect(ops.first['operation_name'], 'Forming');
    },
  );

  test('returned leftover keeps the original issue cost after a price rise', () async {
    final orderId = orderIdHandle;
    final supplierId = (await repository.upsertSupplier(
      code: 'SUP-HIGHER',
      name: 'Higher price supplier',
    )).id;
    await repository.createPurchaseOrder(
      supplierId: supplierId,
      reference: 'PO-HIGHER',
      orderDate: DateTime.utc(2025, 3, 1),
      lines: [
        LocalPurchaseOrderLine(
          productId: rawId,
          quantity: Decimal.parse('5'),
          unitPrice: Decimal.parse('9'),
        ),
      ],
    );
    final pos = await localDatabase.database.query(
      'purchase_orders',
      where: 'reference = ?',
      whereArgs: ['PO-HIGHER'],
    );
    await repository.recordPurchaseReceipt(
      purchaseOrderId: pos.single['id']! as String,
      reference: 'RCPT-HIGHER',
      receivedAt: DateTime.utc(2025, 3, 5),
      lines: [
        LocalPurchaseReceiptLine(
          productId: rawId,
          quantity: Decimal.parse('5'),
          unitPrice: Decimal.parse('9'),
        ),
      ],
    );

    // The material was issued at the original cost of 5 before the price rise.
    final returnId = await repository.returnProductionMaterial(
      orderId: orderId,
      productId: rawId,
      quantity: Decimal.parse('2'),
      occurredAt: DateTime.utc(2025, 3, 6),
    );
    final row = (await localDatabase.database.query(
      'production_material_returns',
      where: 'id = ?',
      whereArgs: [returnId],
    )).single;
    expect(row['unit_cost_decimal'], '5');
    expect(row['total_cost_decimal'], '10.00');
  });

  test('leftover returns survive encrypted backup and restore', () async {
    final orderId = orderIdHandle;
    final returnId = await repository.returnProductionMaterial(
      orderId: orderId,
      productId: rawId,
      quantity: Decimal.parse('2'),
      occurredAt: DateTime.utc(2025, 3, 4),
    );
    final backup = LocalBackupService(
      database: localDatabase,
      crypto: EntitlementCrypto(
        passwordIterations: 100,
        packageIterations: 100,
      ),
      clock: FixedClock(DateTime.utc(2025, 3, 10)),
      authorization: ownerAuth,
    );
    const passphrase = 'leftover-backup-passphrase';
    final text = await backup.createBackupWithPassword(
      backupPassword: passphrase,
    );

    await localDatabase.database.delete(
      'production_material_returns',
      where: 'id = ?',
      whereArgs: [returnId],
    );
    expect(
      await localDatabase.database.query(
        'production_material_returns',
        where: 'id = ?',
        whereArgs: [returnId],
      ),
      isEmpty,
    );

    await backup.restoreBackup(backupText: text, backupPassword: passphrase);

    final restored = await localDatabase.database.query(
      'production_material_returns',
      where: 'id = ?',
      whereArgs: [returnId],
    );
    expect(restored, hasLength(1));
    expect(restored.single['quantity_decimal'], '2');
    expect(restored.single['unit_cost_decimal'], '5');
  });
}
