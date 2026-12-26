import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _kSecond = 'principal-second-purch';

Future<void> _seedSecond(LocalDatabase db) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('local_principals', {
    'id': _kSecond,
    'factory_id': 'factory-test',
    'subject': 'test-second',
    'role': 'OWNER',
    'active': 1,
    'created_at': now,
  });
  for (final code in ['owner.full_access', 'owner.subscription']) {
    await db.database.insert('permission_grants', {
      'principal_id': _kSecond,
      'permission_code': code,
      'granted_by': _kSecond,
      'granted_at': now,
    });
  }
}

void main() {
  late LocalDatabase localDatabase;
  late LocalBusinessRepository repo;
  late String databasePath;
  late ActorContext currentActor;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<({String supplierId, String productId})> seedData() async {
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
    return (supplierId: 'sup-1', productId: 'p1');
  }

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}purch_audit_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    await seedLocalOwner(localDatabase);
    await _seedSecond(localDatabase);
    currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
    repo = LocalBusinessRepository(
      localDatabase,
      authorization: LocalAuthorizationService(
        localDatabase,
        fallbackActor: () => currentActor,
      ),
    );
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test('purchase and receipt audits use authenticated actors', () async {
    final d = await seedData();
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

    final db = localDatabase.database;
    final createEvents = await db.query(
      'audit_events',
      where: "action = 'PURCHASE_ORDER_CREATED' AND entity_id = ?",
      whereArgs: [order.id],
    );
    expect(createEvents.single['actor_id'], kTestOwnerPrincipalId);

    final unauth = LocalBusinessRepository(
      localDatabase,
      authorization: LocalAuthorizationService(localDatabase),
    );
    await expectLater(
      () => unauth.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-X',
        receivedAt: DateTime.utc(2026, 1, 2),
        lines: [
          LocalPurchaseReceiptLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      ),
      throwsA(anything),
    );
    expect(
      await db.query(
        'audit_events',
        where: "action = 'PURCHASE_RECEIPT_POSTED'",
      ),
      isEmpty,
    );
    await repo.recordPurchaseReceipt(
      purchaseOrderId: order.id,
      reference: 'RCPT-1',
      receivedAt: DateTime.utc(2026, 1, 2),
      lines: [
        LocalPurchaseReceiptLine(
          productId: d.productId,
          quantity: Decimal.parse('1'),
          unitPrice: Decimal.parse('2'),
        ),
      ],
    );
    final receiptEvents = await db.query(
      'audit_events',
      where: "action = 'PURCHASE_RECEIPT_POSTED'",
    );
    expect(receiptEvents.single['actor_id'], kTestOwnerPrincipalId);
  });

  test(
    'independent purchase orders record the actor active for each operation',
    () async {
      final d = await seedData();
      currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
      final order1 = await repo.createPurchaseOrder(
        supplierId: d.supplierId,
        reference: 'PO-A',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );
      currentActor = const ActorContext(principalId: _kSecond);
      final order2 = await repo.createPurchaseOrder(
        supplierId: d.supplierId,
        reference: 'PO-B',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: d.productId,
            quantity: Decimal.parse('1'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );

      final db = localDatabase.database;
      final ev1 = (await db.query(
        'audit_events',
        where: "action = 'PURCHASE_ORDER_CREATED' AND entity_id = ?",
        whereArgs: [order1.id],
      )).single;
      final ev2 = (await db.query(
        'audit_events',
        where: "action = 'PURCHASE_ORDER_CREATED' AND entity_id = ?",
        whereArgs: [order2.id],
      )).single;
      expect(ev1['actor_id'], kTestOwnerPrincipalId);
      expect(ev2['actor_id'], _kSecond);
    },
  );
}
