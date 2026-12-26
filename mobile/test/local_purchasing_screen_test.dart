import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/owner/local_purchasing_screen.dart';
import 'package:provider/provider.dart';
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
        'local_purchasing_ui_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  Future<void> pumpTransition(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() condition) async {
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (condition()) return;
    }
    fail('Condition was not met in time');
  }

  Future<void> pumpDatabaseWork(
    WidgetTester tester, {
    required Finder completed,
  }) async {
    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          find.byType(AlertDialog).evaluate().isEmpty &&
          completed.evaluate().isNotEmpty) {
        return;
      }
    }
    fail('Purchasing operation did not finish: $completed');
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      Provider<LocalBusinessRepository>.value(
        value: repository,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const LocalPurchasingScreen(),
        ),
      ),
    );
    await pumpDatabaseWork(tester, completed: find.text('New purchase order'));
  }

  testWidgets(
    'owner creates an order and receives part of it into a location',
    (tester) async {
      await tester.runAsync(() async {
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
          isRaw: true,
        );
        await repository.upsertSupplier(code: 'SUP-1', name: 'Roll supplier');
        final warehouse = await repository.upsertWarehouse(
          code: 'WH-1',
          name: 'Main warehouse',
        );
        await repository.upsertLocation(
          warehouseId: warehouse.id,
          code: 'A1',
          name: 'Aisle 1',
        );
        expect(product.sku, 'ROLL-1');
      });

      await pumpScreen(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'New purchase order'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await pumpTransition(tester);
      await tester.tap(find.text('Roll supplier').last);
      await pumpTransition(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'),
        '10',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Total price'),
        '5',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpTransition(tester);
      await pumpDatabaseWork(tester, completed: find.text('Receive'));

      final created = await tester.runAsync(
        () => repository.listPurchaseOrders(),
      );
      expect(created, hasLength(1));
      expect(created!.single.lines.single.quantity, Decimal.parse('10'));
      // 10 kilo for 5 is stored as 0.5 per kilo, not 5 per kilo.
      expect(created.single.lines.single.unitPrice, Decimal.parse('0.5'));

      await tester.tap(find.widgetWithText(TextButton, 'Receive'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpTransition(tester);
      await tester.tap(find.text('Main warehouse / Aisle 1').last);
      await pumpTransition(tester);
      await tester.enterText(find.byType(TextFormField).last, '4');
      await tester.tap(find.widgetWithText(FilledButton, 'Receive'));
      await pumpTransition(tester);
      await pumpDatabaseWork(
        tester,
        completed: find.textContaining('Partially received'),
      );

      final orders = await tester.runAsync(
        () => repository.listPurchaseOrders(),
      );
      final balances = await tester.runAsync(
        () => repository.inventoryBalances(),
      );
      expect(orders!.single.lines.single.received, Decimal.parse('4'));
      expect(orders.single.lines.single.remaining, Decimal.parse('6'));
      expect(balances!.single.balance, Decimal.parse('4'));
      expect(balances.single.locationName, 'Aisle 1');
    },
  );

  testWidgets(
    'owner enters a total and the kilo price is derived for costing',
    (tester) async {
      await tester.runAsync(() async {
        final category = await repository.upsertCategory(
          code: 'RAW',
          name: 'Raw materials',
        );
        final unit = await repository.upsertUnit(
          code: 'KG',
          name: 'Kilogram',
          dimension: 'MASS',
        );
        await repository.upsertProduct(
          sku: 'ROLL-1',
          name: 'Paper roll',
          categoryId: category.id,
          baseUnitId: unit.id,
          isRaw: true,
        );
        await repository.upsertSupplier(code: 'SUP-1', name: 'Roll supplier');
        final warehouse = await repository.upsertWarehouse(
          code: 'WH-1',
          name: 'Main warehouse',
        );
        await repository.upsertLocation(
          warehouseId: warehouse.id,
          code: 'A1',
          name: 'Aisle 1',
        );
      });

      await pumpScreen(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'New purchase order'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await pumpTransition(tester);
      await tester.tap(find.text('Roll supplier').last);
      await pumpTransition(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'),
        '1000',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Total price'),
        '2000',
      );
      await pumpTransition(tester);
      expect(
        find.textContaining('Calculated price per kilo: 2'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpTransition(tester);
      await pumpDatabaseWork(tester, completed: find.text('Receive'));

      final orders = await tester.runAsync(
        () => repository.listPurchaseOrders(),
      );
      expect(orders!.single.lines.single.unitPrice, Decimal.parse('2'));

      await tester.tap(find.widgetWithText(TextButton, 'Receive'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpTransition(tester);
      await tester.tap(find.text('Main warehouse / Aisle 1').last);
      await pumpTransition(tester);
      await tester.enterText(find.byType(TextFormField).last, '100');
      await tester.tap(find.widgetWithText(FilledButton, 'Receive'));
      await pumpTransition(tester);
      await pumpDatabaseWork(
        tester,
        completed: find.textContaining('Partially received'),
      );

      final balances = await tester.runAsync(
        () => repository.inventoryBalances(),
      );
      expect(balances!.single.balance, Decimal.parse('100'));
      expect(balances.single.unitCost, Decimal.parse('2'));
      expect(balances.single.totalValue, Decimal.parse('200'));
    },
  );

  testWidgets('owner adds a supplier inline when creating an order', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final category = await repository.upsertCategory(
        code: 'RAW',
        name: 'Raw materials',
      );
      final unit = await repository.upsertUnit(
        code: 'KG',
        name: 'Kilogram',
        dimension: 'MASS',
      );
      await repository.upsertProduct(
        sku: 'ROLL-1',
        name: 'Cup roll',
        categoryId: category.id,
        baseUnitId: unit.id,
        isRaw: true,
      );
      final warehouse = await repository.upsertWarehouse(
        code: 'WH-1',
        name: 'Main warehouse',
      );
      await repository.upsertLocation(
        warehouseId: warehouse.id,
        code: 'A1',
        name: 'Aisle 1',
      );
    });

    await pumpScreen(tester);
    expect(find.textContaining('Add supplier'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'New purchase order'));
    await pumpTransition(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await pumpTransition(tester);
    await tester.tap(find.text('Add supplier').last);
    await pumpTransition(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Supplier name'),
      'New vendor',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );

    for (var attempt = 0; attempt < 80; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find
          .widgetWithText(TextFormField, 'Supplier name')
          .evaluate()
          .isEmpty) {
        break;
      }
    }
    await pumpTransition(tester);
    expect(find.text('New vendor'), findsWidgets);

    final suppliers = await tester.runAsync(() => repository.listSuppliers());
    expect(suppliers, hasLength(1));
    expect(suppliers!.single.code, 'SUP-0001');

    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '3');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Total price'),
      '7',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);
    await pumpDatabaseWork(tester, completed: find.text('Receive'));

    final orders = await tester.runAsync(() => repository.listPurchaseOrders());
    expect(orders, hasLength(1));
    expect(orders!.single.supplierId, suppliers.single.id);
    expect(orders.single.lines.single.quantity, Decimal.parse('3'));
  });

  testWidgets('owner adds a raw material by name only inside an order', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await repository.upsertSupplier(code: 'SUP-1', name: 'Roll supplier');
    });

    await pumpScreen(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'New purchase order'));
    await pumpTransition(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await pumpTransition(tester);
    await tester.tap(find.text('Roll supplier').last);
    await pumpTransition(tester);

    await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await pumpTransition(tester);
    await tester.tap(find.text('Add raw material').last);
    await pumpTransition(tester);

    final nameField = find.widgetWithText(TextFormField, 'Raw material name');
    await tester.enterText(nameField, 'Kraft roll');
    final materialDialog = find.ancestor(
      of: nameField,
      matching: find.byType(AlertDialog),
    );
    // Only the name is asked for: no category, unit or yield fields.
    expect(
      find.descendant(
        of: materialDialog,
        matching: find.byType(DropdownButtonFormField<String>),
      ),
      findsNothing,
    );
    await tester.tap(
      find.descendant(
        of: materialDialog,
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    await waitUntil(
      tester,
      () =>
          nameField.evaluate().isEmpty &&
          find.text('Kraft roll').evaluate().isNotEmpty,
    );
    await pumpTransition(tester);

    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '1');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Total price'),
      '200',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);
    await pumpDatabaseWork(tester, completed: find.text('Receive'));

    final products = await tester.runAsync(() => repository.listProducts());
    final orders = await tester.runAsync(() => repository.listPurchaseOrders());
    expect(products, hasLength(1));
    expect(products!.single.name, 'Kraft roll');
    expect(products.single.isRaw, isTrue);
    expect(products.single.sku, 'RAW-0001');
    expect(orders, hasLength(1));
    expect(orders!.single.lines.single.quantity, Decimal.parse('1'));
    expect(orders.single.lines.single.unitPrice, Decimal.parse('200'));
  });

  testWidgets('purchase picker shows only raw materials by name', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final category = await repository.upsertCategory(
        code: 'RAW',
        name: 'Raw materials',
      );
      final unit = await repository.upsertUnit(
        code: 'KG',
        name: 'Kilogram',
        dimension: 'MASS',
      );
      await repository.upsertProduct(
        sku: 'ROLL-1',
        name: 'Cup roll',
        categoryId: category.id,
        baseUnitId: unit.id,
        isRaw: true,
      );
      await repository.upsertProduct(
        sku: 'FIN-1',
        name: 'Finished cup',
        categoryId: category.id,
        baseUnitId: unit.id,
        isRaw: false,
      );
      await repository.upsertSupplier(code: 'SUP-1', name: 'Roll supplier');
    });
    await pumpScreen(tester);
    await tester.tap(find.text('New purchase order'));
    await pumpTransition(tester);
    expect(find.textContaining('Cup roll'), findsWidgets);
    expect(find.textContaining('Finished cup'), findsNothing);
  });

  testWidgets('new purchase orders use the original open workflow', (
    tester,
  ) async {
    await tester.runAsync(() async {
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
        isRaw: true,
      );
      final supplier = await repository.upsertSupplier(
        code: 'SUP-1',
        name: 'Roll supplier',
      );
      await repository.createPurchaseOrder(
        supplierId: supplier.id,
        reference: 'PO-OPEN',
        orderDate: DateTime.utc(2026, 1, 1),
        lines: [
          LocalPurchaseOrderLine(
            productId: product.id,
            quantity: Decimal.parse('5'),
            unitPrice: Decimal.parse('2'),
          ),
        ],
      );
    });

    await pumpScreen(tester);
    await tester.tap(find.text('PO-OPEN'));
    await pumpTransition(tester);
    expect(find.widgetWithText(TextButton, 'Receive'), findsOneWidget);
    await tester.runAsync(() async {
      final order = (await repository.listPurchaseOrders()).single;
      expect(order.status, 'OPEN');
    });
  });
}
