import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_repository.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/employee/employee_local_home_screen.dart';
import 'package:paper_factory_mobile/screens/employee/employee_local_order_screen.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/factory_subscription_access.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

final _clock = FixedClock(DateTime.utc(2026, 2, 1, 12));

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late LocalActorHolder holder;
  late FactorySubscriptionAccess access;
  late String databasePath;

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'production_line_parity_${DateTime.now().microsecondsSinceEpoch}'
        '.sqlite';
    localDatabase = LocalDatabase();
    await localDatabase.open(path: databasePath);
    final authorization = await seedLocalOwner(localDatabase);
    repository = LocalBusinessRepository(
      localDatabase,
      authorization: authorization,
    );
    holder = LocalActorHolder()
      ..update(const ActorContext(principalId: kTestOwnerPrincipalId));
    // An active factory subscription keeps the employee gate unlocked for the
    // widget tests; the employee screen fails closed without it by design.
    final now = DateTime.utc(2026, 1, 1).toIso8601String();
    await localDatabase.database.insert('owner_accounts', {
      'account_id': 'account-parity',
      'factory_id': 'factory-test',
      'owner_name': 'Test Owner',
      'owner_email': 'owner@example.com',
      'factory_name': 'Test Factory',
      'subscription_start': '2026-01-01',
      'subscription_end': '2026-12-31',
      'entitlement_state': 'ACTIVE',
      'entitlement_revision': 1,
      'last_entitlement_at': now,
      'last_verified_at': now,
      'credential_salt': 'salt',
      'credential_hash': 'hash',
      'credential_iterations': 1000,
      'provisioned_at': now,
      'updated_at': now,
    });
    access = FactorySubscriptionAccess(
      repository: AccountRepository(localDatabase),
      clock: _clock,
      secretStore: InMemorySecretStore(),
    );
  });

  tearDown(() async {
    await localDatabase.close();
    await deleteDatabase(databasePath);
  });

  Future<Map<String, String>> seedMasterData() async {
    final category = await repository.upsertCategory(
      code: 'FG',
      name: 'Finished goods',
    );
    final unit = await repository.upsertUnit(
      code: 'CTN',
      name: 'Carton',
      dimension: 'COUNT',
    );
    final product = await repository.upsertProduct(
      sku: 'CUP-1',
      name: 'Paper cups',
      categoryId: category.id,
      baseUnitId: unit.id,
    );
    final warehouse = await repository.upsertWarehouse(
      code: 'MAIN',
      name: 'Main warehouse',
    );
    final location = await repository.upsertLocation(
      warehouseId: warehouse.id,
      code: 'A1',
      name: 'Line A storage',
    );
    return {'productId': product.id, 'locationId': location.id};
  }

  Future<String> createOrder(String line) async {
    final master = await seedMasterData();
    return repository.createProductionOrder(
      reference: 'PO-${DateTime.now().microsecondsSinceEpoch}',
      productId: master['productId']!,
      sourceLocationId: master['locationId']!,
      plannedQuantity: Decimal.parse('10'),
      operations: const [
        LocalProductionOperationSpec(name: 'Forming', optional: false),
      ],
      productionLine: line,
      notes: 'parity',
    );
  }

  test(
    'assigned production line persists across a full database restart',
    () async {
      final id = await createOrder('Cup forming');
      // A restart must re-read the value from disk, not from cached state.
      await localDatabase.close();
      await localDatabase.open(path: databasePath);
      final authorization = await seedLocalOwner(localDatabase);
      repository = LocalBusinessRepository(
        localDatabase,
        authorization: authorization,
      );

      final orders = await repository.listProductionOrders();
      final order = orders.singleWhere((row) => row['id'] == id);
      expect(order['production_line'], 'Cup forming');
      expect(order['reference'], isNotNull);
      expect(order['status'], 'DRAFT');

      final report = await repository.productionReport();
      final reportOrder = report.singleWhere((row) => row['id'] == id);
      expect(reportOrder['production_line'], 'Cup forming');
    },
  );

  test('missing, null-like, and whitespace-only lines stay safe', () async {
    final master = await seedMasterData();
    final plain = await repository.createProductionOrder(
      reference: 'PO-PLAIN',
      productId: master['productId']!,
      sourceLocationId: master['locationId']!,
      plannedQuantity: Decimal.parse('3'),
      operations: const [
        LocalProductionOperationSpec(name: 'Cutting', optional: false),
      ],
    );
    final padded = await repository.createProductionOrder(
      reference: 'PO-PADDED',
      productId: master['productId']!,
      sourceLocationId: master['locationId']!,
      plannedQuantity: Decimal.parse('4'),
      operations: const [
        LocalProductionOperationSpec(name: 'Cutting', optional: false),
      ],
      productionLine: '   ',
    );
    final orders = await repository.listProductionOrders();
    expect(
      orders.singleWhere((row) => row['id'] == plain)['production_line'],
      '',
    );
    expect(
      orders.singleWhere((row) => row['id'] == padded)['production_line'],
      '',
    );
  });

  Future<void> pumpLocalized(
    WidgetTester tester, {
    required Locale locale,
    required Widget child,
    required String settleText,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<LocalBusinessRepository>.value(value: repository),
          Provider<LocalActorHolder>.value(value: holder),
          Provider<FactorySubscriptionAccess>.value(value: access),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: child,
        ),
      ),
    );
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.textContaining(settleText).evaluate().isNotEmpty) {
        return;
      }
    }
    fail('Employee screen did not finish loading.');
  }

  testWidgets('offline employee order card shows the assigned line', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await createOrder('Cup forming');
    });
    await pumpLocalized(
      tester,
      locale: const Locale('en'),
      child: const EmployeeLocalHomeScreen(),
      settleText: 'Paper cups',
    );
    expect(find.textContaining('Production line: Cup forming'), findsOneWidget);
  });

  testWidgets('offline employee order card handles an empty line', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await createOrder('');
    });
    await pumpLocalized(
      tester,
      locale: const Locale('en'),
      child: const EmployeeLocalHomeScreen(),
      settleText: 'Paper cups',
    );
    expect(find.textContaining('Production line:'), findsNothing);
  });

  testWidgets('offline order details show the assigned line in Arabic', (
    tester,
  ) async {
    late final String id;
    late final Map<String, Object?> order;
    await tester.runAsync(() async {
      id = await createOrder('خط التشكيل');
      order = (await repository.listProductionOrders()).singleWhere(
        (row) => row['id'] == id,
      );
    });
    await pumpLocalized(
      tester,
      locale: const Locale('ar'),
      child: EmployeeLocalOrderScreen(orderId: id, initialOrder: order),
      settleText: 'خط التشكيل',
    );
    expect(find.textContaining('خط الإنتاج: خط التشكيل'), findsOneWidget);
  });

  testWidgets('offline order details show the assigned line in English', (
    tester,
  ) async {
    late final String id;
    late final Map<String, Object?> order;
    await tester.runAsync(() async {
      id = await createOrder('Cup forming');
      order = (await repository.listProductionOrders()).singleWhere(
        (row) => row['id'] == id,
      );
    });
    await pumpLocalized(
      tester,
      locale: const Locale('en'),
      child: EmployeeLocalOrderScreen(orderId: id, initialOrder: order),
      settleText: 'Cup forming',
    );
    expect(find.textContaining('Production line: Cup forming'), findsOneWidget);
  });
}
