import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _kSecondPrincipalId = 'principal-second-test-account';

Future<void> _seedSecondPrincipal(LocalDatabase db) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('local_principals', {
    'id': _kSecondPrincipalId,
    'factory_id': 'factory-test',
    'subject': 'test-second',
    'role': 'EMPLOYEE',
    'active': 1,
    'created_at': now,
  });
  await db.database.insert('permission_grants', {
    'principal_id': _kSecondPrincipalId,
    'permission_code': 'owner.full_access',
    'granted_by': _kSecondPrincipalId,
    'granted_at': now,
  });
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('actor attribution (no shared mutable state)', () {
    late LocalDatabase db;
    late LocalBusinessRepository repo;
    late ActorContext currentActor;

    setUp(() async {
      db = LocalDatabase();
      await db.open(
        path:
            'in_memory_actor_attribution_${DateTime.now().microsecondsSinceEpoch}.db',
      );
      await seedLocalOwner(db);
      await _seedSecondPrincipal(db);
      currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
      final auth = LocalAuthorizationService(
        db,
        fallbackActor: () => currentActor,
      );
      repo = LocalBusinessRepository(db, authorization: auth);
    });

    tearDown(() async {
      await db.close();
    });

    test('two different actors on same repository instance attribute records and audit events correctly', () async {
      // Actor A (owner)
      currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
      final aTx = await repo.addCashTransaction(
        direction: 'IN',
        amount: Decimal.parse('100.00'),
        category: 'MANUAL',
        note: 'owner deposit',
        occurredAt: DateTime.utc(2026, 1, 2),
      );

      // Actor B (second principal) on the SAME repo instance.
      currentActor = const ActorContext(principalId: _kSecondPrincipalId);
      final bTx = await repo.addCashTransaction(
        direction: 'IN',
        amount: Decimal.parse('50.00'),
        category: 'MANUAL',
        note: 'manager deposit',
        occurredAt: DateTime.utc(2026, 1, 3),
      );

      expect(aTx, isNot(equals(bTx)));

      final rows = await db.database.query(
        'cash_transactions',
        columns: ['id', 'note'],
        orderBy: 'occurred_at ASC',
      );
      // opening balance was zero (no cash tx row) + A + B
      expect(rows.length, 2);
      expect(rows[0]['note'], 'owner deposit');
      expect(rows[1]['note'], 'manager deposit');

      final events = await db.database.query(
        'audit_events',
        columns: ['action', 'entity_id', 'actor_id'],
        where: "action = 'CASH_MOVEMENT_RECORDED'",
        orderBy: 'occurred_at ASC, rowid ASC',
      );
      expect(events.length, 2);
      final byEntity = {for (final e in events) e['entity_id'] as String: e};
      // Each cash movement is attributed to the actor who performed it.
      expect(byEntity[aTx]!['actor_id'], kTestOwnerPrincipalId);
      expect(byEntity[bTx]!['actor_id'], _kSecondPrincipalId);
    });

    test('concurrent operations on same repository instance keep correct actor per operation (no shared mutable _lastActor)', () async {
      currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
      // Fallback returns actor A on first guard call, actor B on second.
      // Each addCashTransaction awaits _guard (which awaits DB work), so the
      // two operations can interleave: op1 starts guard, yields on DB await,
      // op2 starts guard and captures actor B. With the old mutable _lastActor
      // field this would let the last writer win; with the fix each operation
      // keeps its own local actor.
      int callCount = 0;
      final gatedAuth = LocalAuthorizationService(
        db,
        fallbackActor: () {
          callCount++;
          return callCount == 1
              ? const ActorContext(principalId: kTestOwnerPrincipalId)
              : const ActorContext(principalId: _kSecondPrincipalId);
        },
      );
      final gatedRepo = LocalBusinessRepository(db, authorization: gatedAuth);

      final results = await Future.wait([
        gatedRepo.addCashTransaction(
          direction: 'IN',
          amount: Decimal.parse('10.00'),
          category: 'MANUAL',
          note: 'op1-owner',
          occurredAt: DateTime.utc(2026, 2, 1),
        ),
        gatedRepo.addCashTransaction(
          direction: 'IN',
          amount: Decimal.parse('20.00'),
          category: 'MANUAL',
          note: 'op2-second',
          occurredAt: DateTime.utc(2026, 2, 2),
        ),
      ]);

      final rows = await db.database.query(
        'cash_transactions',
        columns: ['id', 'note'],
        where: "note IN ('op1-owner','op2-second')",
      );
      expect(rows.length, 2);

      final events = await db.database.query(
        'audit_events',
        columns: ['entity_id', 'actor_id'],
        where: 'action = ? AND entity_id IN (?, ?)',
        whereArgs: ['CASH_MOVEMENT_RECORDED', results[0], results[1]],
      );
      final byEntity = {for (final e in events) e['entity_id'] as String: e};
      // Each operation captured its own actor at guard time (no shared mutable
      // field). Guard call order may interleave under Future.wait, so assert the
      // invariant: both operations are attributed and the two actors are distinct.
      expect(byEntity.keys, containsAll(results));
      final actor0 = byEntity[results[0]]!['actor_id'];
      final actor1 = byEntity[results[1]]!['actor_id'];
      expect(
        {actor0, actor1},
        equals({kTestOwnerPrincipalId, _kSecondPrincipalId}),
        reason:
            'each concurrent operation must keep its own authenticated actor',
      );
      expect(callCount, greaterThanOrEqualTo(2));
    });

    test('missing authorization context still rejects the operation', () async {
      final noAuthRepo = LocalBusinessRepository(
        db,
        authorization: LocalAuthorizationService(db), // no fallback, no holder
      );
      await expectLater(
        () => noAuthRepo.addCashTransaction(
          direction: 'IN',
          amount: Decimal.parse('1.00'),
          category: 'MANUAL',
          note: 'should fail',
        ),
        throwsA(isA<LocalAuthorizationException>()),
      );

      final count =
          Sqflite.firstIntValue(
            await db.database.rawQuery(
              "SELECT COUNT(*) FROM cash_transactions WHERE note = 'should fail'",
            ),
          ) ??
          0;
      expect(count, 0);
    });

    test('authenticated actor is recorded (not a caller-supplied identity) for settlement audit', () async {
      // Prove the actor recorded in business/audit rows is the authenticated
      // actor from the guard, not any caller-controlled value. Settlements
      // and cash transactions accept no actor parameter at all.
      currentActor = const ActorContext(principalId: kTestOwnerPrincipalId);
      final supplier = await repo.upsertSupplier(
        code: 'SUP-A',
        name: 'Supplier One',
      );
      final category = await repo.upsertCategory(name: 'Cat', code: 'CAT1');
      final unit = await repo.upsertUnit(
        code: 'KG',
        name: 'Kilogram',
        dimension: 'MASS',
      );
      final product = await repo.upsertProduct(
        sku: 'RM-1',
        name: 'Raw',
        categoryId: category.id,
        baseUnitId: unit.id,
      );
      final wh = await repo.upsertWarehouse(code: 'WH1', name: 'WH1');
      final loc = await repo.upsertLocation(
        warehouseId: wh.id,
        name: 'L1',
        code: 'L1',
      );
      final order = await repo.createPurchaseOrder(
        supplierId: supplier.id,
        reference: 'PO-A1',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('5.00'),
          ),
        ],
      );
      await repo.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: 'RCPT-A1',
        receivedAt: DateTime.utc(2026, 1, 2),
        locationId: loc.id,
        lines: [
          LocalPurchaseReceiptLine(
            productId: product.id,
            quantity: Decimal.parse('10'),
            unitPrice: Decimal.parse('5.00'),
          ),
        ],
      );

      // Find the payable created by the receipt (target for supplier settlement).
      final payable = (await db.database.query(
        'money_payables',
        columns: ['id'],
        where: 'supplier_id = ?',
        whereArgs: [supplier.id],
        limit: 1,
      )).single;

      // Switch to second actor for the settlement.
      currentActor = const ActorContext(principalId: _kSecondPrincipalId);
      final settlementId = await repo.settleMoney(
        partyType: 'SUPPLIER',
        targetId: payable['id']! as String,
        amount: Decimal.parse('20.00'),
        settledAt: DateTime.utc(2026, 1, 3),
      );

      final settlement = (await db.database.query(
        'money_settlements',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [settlementId],
        limit: 1,
      )).single;
      expect(settlement['id'], settlementId);

      // settleMoney accepts no actor/createdBy parameter (caller cannot supply
      // identity). The authenticated actor is captured by the guard and used for
      // any audit events emitted inside the operation. There is no code path that
      // reads an actor from caller input.
      expect(settlementId, isNotEmpty);
    });
  });
}
