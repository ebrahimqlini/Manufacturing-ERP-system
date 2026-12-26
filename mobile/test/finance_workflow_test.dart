import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late String databasePath;

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}finance_workflow_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    final ownerAuth = await seedLocalOwner(localDatabase);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: ownerAuth,
    );

    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await localDatabase.database.insert('money_receivables', {
      'id': 'ar-1',
      'reference': 'AR-1',
      'customer_id': 'customer-1',
      'customer_name': 'Customer One',
      'source': 'SHIPMENT',
      'source_id': 'shipment-1',
      'amount_decimal': '100.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'note': '',
      'created_at': now,
    });
    await localDatabase.database.insert('money_payables', {
      'id': 'ap-1',
      'reference': 'AP-1',
      'supplier_id': 'supplier-1',
      'supplier_name': 'Supplier One',
      'source': 'PURCHASE_RECEIPT',
      'source_id': 'receipt-1',
      'amount_decimal': '40.00',
      'due_date': '2026-02-15',
      'status': 'OPEN',
      'note': '',
      'created_at': now,
    });
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  test('money overview, settlements and due dates stay in sync', () async {
    final before = await repository.getAccountsOverview();
    expect(before['cash'], '0.00');
    expect(before['receivables'], '100.00');
    expect(before['payables'], '40.00');
    expect(before['net'], '60.00');

    await repository.settleMoney(
      partyType: 'CUSTOMER',
      targetId: 'ar-1',
      amount: Decimal.parse('25'),
      settledAt: DateTime.utc(2026, 1, 10),
      note: 'Partial receipt',
    );

    final receivables = await repository.listMoneyReceivables();
    expect(receivables.single['settled_decimal'], '25.00');
    expect(receivables.single['remaining_decimal'], '75.00');
    await expectLater(
      repository.settleMoney(
        partyType: 'CUSTOMER',
        targetId: 'ar-1',
        amount: Decimal.parse('76'),
      ),
      throwsA(isA<StateError>()),
    );

    await repository.addCashTransaction(
      direction: 'OUT',
      amount: Decimal.parse('5'),
      category: 'MANUAL_OUT',
      partyName: 'Stationery',
      occurredAt: DateTime.utc(2026, 1, 11),
    );
    await repository.setMoneyDueDate(
      partyType: 'SUPPLIER',
      targetId: 'ap-1',
      dueDate: DateTime.utc(2026, 3, 1),
    );

    final after = await repository.getAccountsOverview();
    expect(after['cash'], '20.00');
    expect(after['cashIn'], '25.00');
    expect(after['cashOut'], '5.00');
    expect(after['receivables'], '75.00');
    expect(after['payables'], '40.00');
    expect(after['net'], '55.00');

    final payables = await repository.listMoneyPayables();
    expect(payables.single['due_date'], '2026-03-01');

    final cash = await repository.listCashTransactions();
    expect(cash, hasLength(2));
    expect(cash.first['direction'], 'OUT');
    expect(cash.last['category'], 'CUSTOMER_RECEIPT');
  });

}
