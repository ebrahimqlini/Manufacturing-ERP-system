import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/owner/local_reports_screen.dart';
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
        'local_reports_ui_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  Future<void> pumpScreen(
    WidgetTester tester, {
    required Locale locale,
    required String title,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      Provider<LocalBusinessRepository>.value(
        value: repository,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const LocalReportsScreen(),
        ),
      ),
    );

    for (var attempt = 0; attempt < 60; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.text(title).evaluate().isNotEmpty) {
        return;
      }
    }
    fail('Reports screen did not finish loading: $title');
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(Tab, label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  testWidgets(
    'English reports show empty states and incomplete monthly result',
    (tester) async {
      await pumpScreen(tester, locale: const Locale('en'), title: 'Reports');

      await openTab(tester, 'Sales report');
      expect(find.text('No sales orders yet.'), findsOneWidget);

      await openTab(tester, 'Monthly report');
      expect(find.text('Month summary'), findsOneWidget);
      expect(find.text('Incomplete: no authoritative result'), findsOneWidget);
      expect(find.text('Missing expense records'), findsOneWidget);
      expect(find.text('No expenses recorded for this month.'), findsOneWidget);
      expect(find.text('Unavailable: incomplete data'), findsNWidgets(2));
    },
  );

  testWidgets('stock report reflects ledger balances for created products', (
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
            quantity: Decimal.parse('50'),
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
            quantity: Decimal.parse('50'),
            unitPrice: Decimal.parse('10'),
          ),
        ],
      );
    });

    await pumpScreen(tester, locale: const Locale('en'), title: 'Reports');

    expect(find.text('Cup roll'), findsOneWidget);
    expect(find.text('50 Kilogram'), findsOneWidget);
    expect(find.text('Default warehouse'), findsNWidgets(2));
    expect(find.text('Default location'), findsOneWidget);
    expect(find.text('Latest purchase price: '), findsOneWidget);
    expect(find.text('10.00'), findsOneWidget);
    expect(find.text('Total stock value'), findsOneWidget);
    expect(find.text('500.00'), findsNWidgets(2));
    expect(find.text('Roll supplier'), findsOneWidget);
  });

  testWidgets(
    'Arabic reports render localized labels and right-to-left layout',
    (tester) async {
      await pumpScreen(tester, locale: const Locale('ar'), title: 'التقارير');
      expect(
        Directionality.of(tester.element(find.byType(Scaffold))),
        TextDirection.rtl,
      );

      await openTab(tester, 'تقرير المبيعات');
      expect(find.text('لا توجد أوامر بيع بعد.'), findsOneWidget);

      await openTab(tester, 'التقرير الشهري');
      expect(find.text('ملخص الشهر'), findsOneWidget);
      expect(find.text('غير مكتمل: لا توجد نتيجة موثوقة'), findsOneWidget);
      expect(find.text('مصروفات غير مسجلة'), findsOneWidget);
      expect(find.text('لا توجد مصروفات مسجلة لهذا الشهر.'), findsOneWidget);
    },
  );
}
