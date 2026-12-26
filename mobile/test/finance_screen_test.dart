import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/owner/finance_screen.dart';
import 'package:provider/provider.dart';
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
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'finance_screen_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  Future<void> seedFinanceRows() async {
    final db = localDatabase.database;
    await db.insert('money_receivables', {
      'id': 'ar-1',
      'reference': 'AR-1',
      'customer_name': 'Cafe One',
      'source': 'MANUAL',
      'source_id': 'ar-1',
      'amount_decimal': '140.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'note': '',
      'created_at': '2026-01-01T00:00:00Z',
    });
    await db.insert('money_payables', {
      'id': 'ap-1',
      'reference': 'AP-1',
      'supplier_name': 'Roll supplier',
      'source': 'MANUAL',
      'source_id': 'ap-1',
      'amount_decimal': '50.00',
      'due_date': '2026-02-01',
      'status': 'OPEN',
      'note': '',
      'created_at': '2026-01-01T00:00:00Z',
    });
  }

  /// Lets real sqflite/cryptography IO finish inside the fake-async widget
  /// environment, then pumps frames without waiting for the repeating snack
  /// bar and progress animations to settle on their own.
  Future<void> settle(
    WidgetTester tester,
    String untilText, {
    bool requireHitTestable = false,
  }) async {
    for (var attempt = 0; attempt < 160; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final textFinder = find.textContaining(untilText);
      final visible = requireHitTestable
          ? textFinder.hitTestable().evaluate().isNotEmpty
          : textFinder.evaluate().isNotEmpty;
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          visible) {
        return;
      }
    }
    fail('Finance screen did not reach the expected state: $untilText');
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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
          home: const FinanceScreen(),
        ),
      ),
    );
    await settle(tester, 'Cash on hand');
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(Tab, label).hitTestable().first);
    // Let the TabBarView page animation finish so the target widgets of the
    // next interaction are on the visible page, not beside it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openDialog(
    WidgetTester tester, {
    required String openLabel,
    IconData? icon,
  }) async {
    if (icon != null) {
      await tester.tap(find.byIcon(icon).hitTestable().first);
    } else {
      await tester.tap(find.text(openLabel).hitTestable().first);
    }
    await tester.pump();
    await settle(tester, 'Amount');
  }

  Future<void> submitDialog(WidgetTester tester) async {
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: dialog, matching: find.byType(FilledButton)),
    );
    await tester.pump();
  }

  Future<void> fillDialogFields(
    WidgetTester tester,
    List<String> values,
  ) async {
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    final count = fields.evaluate().length;
    expect(count, values.length);
    for (var index = 0; index < values.length; index++) {
      await tester.enterText(fields.at(index), values[index]);
      await tester.pump();
    }
  }

  testWidgets('manual cash transaction posts through the repository', (
    tester,
  ) async {
    await tester.runAsync(seedFinanceRows);
    await pumpScreen(tester);

    await openTab(tester, 'Cash');
    await settle(tester, 'Add cash');

    await openDialog(tester, openLabel: 'Add cash');
    await fillDialogFields(tester, ['5.25', 'Walk-in', 'opening float']);
    await submitDialog(tester);
    await settle(tester, '+5.25');

    expect(find.textContaining('+5.25'), findsOneWidget);

    await tester.runAsync(() async {
      final rows = await localDatabase.database.query('cash_transactions');
      expect(rows, hasLength(1));
      expect(rows.single['direction'], 'IN');
      expect(rows.single['amount_decimal'], '5.25');
      expect(rows.single['category'], 'MANUAL_IN');
      expect(rows.single['party_name'], 'Walk-in');
      final overview = await repository.getAccountsOverview();
      expect(overview['cashIn'], '5.25');
      expect(overview['cash'], '5.25');
    });
  });

  testWidgets('settlement above the outstanding amount is rejected', (
    tester,
  ) async {
    await tester.runAsync(seedFinanceRows);
    await pumpScreen(tester);

    await openTab(tester, 'Receivables');
    await settle(tester, 'Cafe One');

    await openDialog(tester, openLabel: '', icon: Icons.payments_outlined);
    await fillDialogFields(tester, ['999.00', 'typo']);
    await submitDialog(tester);
    await settle(tester, 'Cafe One');

    await tester.runAsync(() async {
      expect(await localDatabase.database.query('money_settlements'), isEmpty);
      expect(await localDatabase.database.query('cash_transactions'), isEmpty);
    });
  });

  testWidgets('receivable settlement posts cash and refreshes the list', (
    tester,
  ) async {
    await tester.runAsync(seedFinanceRows);
    await pumpScreen(tester);

    await openTab(tester, 'Receivables');
    await settle(tester, 'Cafe One');

    await openDialog(tester, openLabel: '', icon: Icons.payments_outlined);
    await fillDialogFields(tester, ['40.00', 'first payment']);
    await submitDialog(tester);
    await settle(tester, '100.00');

    expect(find.textContaining('100.00'), findsWidgets);

    await tester.runAsync(() async {
      final settlements = await localDatabase.database.query(
        'money_settlements',
      );
      expect(settlements, hasLength(1));
      expect(settlements.single['party_type'], 'CUSTOMER');
      expect(settlements.single['target_id'], 'ar-1');
      expect(settlements.single['amount_decimal'], '40.00');
      final cash = await localDatabase.database.query('cash_transactions');
      expect(cash, hasLength(1));
      expect(cash.single['direction'], 'IN');
      expect(cash.single['category'], 'CUSTOMER_RECEIPT');
      expect(cash.single['amount_decimal'], '40.00');
      final overview = await repository.getAccountsOverview();
      expect(overview['receivables'], '100.00');
      expect(overview['cash'], '40.00');
    });
  });

  testWidgets('payable settlement posts cash out and persists', (tester) async {
    await tester.runAsync(seedFinanceRows);
    await pumpScreen(tester);

    await openTab(tester, 'Payables');
    await settle(tester, 'Roll supplier');

    await openDialog(tester, openLabel: '', icon: Icons.payment);
    await fillDialogFields(tester, ['20.00', 'supplier transfer']);
    await submitDialog(tester);
    await settle(tester, '30.00');

    expect(find.textContaining('30.00'), findsWidgets);

    await tester.runAsync(() async {
      final settlements = await localDatabase.database.query(
        'money_settlements',
      );
      expect(settlements, hasLength(1));
      expect(settlements.single['party_type'], 'SUPPLIER');
      expect(settlements.single['target_id'], 'ap-1');
      expect(settlements.single['amount_decimal'], '20.00');
      final cash = await localDatabase.database.query('cash_transactions');
      expect(cash.single['direction'], 'OUT');
      expect(cash.single['category'], 'SUPPLIER_PAYMENT');
      expect(cash.single['amount_decimal'], '20.00');
      final overview = await repository.getAccountsOverview();
      expect(overview['payables'], '30.00');
      expect(overview['cash'], '-20.00');
    });
  });
}
