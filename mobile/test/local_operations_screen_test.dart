import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/auto_sync_service.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/owner/local_operations_screen.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase database;
  late LocalBusinessRepository repository;
  late String path;

  Future<void> openDatabase() async {
    path =
        '${await getDatabasesPath()}${Platform.pathSeparator}local_operations_ui_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    database = LocalDatabase();
    await database.open(path: path);
    repository = LocalBusinessRepository(
      database,
      authorization: await seedLocalOwner(database),
    );
  }

  Future<void> addExpenseFixtures() async {
    await database.database.insert('product_categories', {
      'id': 'category',
      'code': 'FG',
      'name': 'Finished goods',
      'active': 1,
    });
    await database.database.insert('units', {
      'id': 'unit',
      'code': 'EA',
      'name': 'Each',
      'dimension': 'COUNT',
    });
    await database.database.insert('products', {
      'id': 'product',
      'sku': 'FG-UI',
      'name': 'Widget product',
      'category_id': 'category',
      'base_unit_id': 'unit',
      'description': '',
      'active': 1,
      'published': 0,
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await database.database.insert('products', {
      'id': 'raw',
      'sku': 'RAW-UI',
      'name': 'Raw roll',
      'category_id': 'category',
      'base_unit_id': 'unit',
      'description': '',
      'active': 1,
      'published': 0,
      'yield_output_decimal': '2',
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    // The only material registered in Setup → Raw materials. Legacy products
    // with a yield (Raw roll) stay finished goods and must not appear here.
    await database.database.insert('products', {
      'id': 'raw-material',
      'sku': 'RAW-UI-MATERIAL',
      'name': 'Paper pulp',
      'category_id': 'category',
      'base_unit_id': 'unit',
      'description': '',
      'active': 1,
      'published': 0,
      'yield_output_decimal': '2',
      'is_raw': 1,
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await database.database.insert('customers', {
      'id': 'customer',
      'code': 'CUS-UI',
      'name': 'UI Customer',
      'active': 1,
      'created_at': DateTime.utc(2025).toIso8601String(),
      'updated_at': DateTime.utc(2025).toIso8601String(),
    });
    await database.database.insert('warehouses', {
      'id': 'warehouse',
      'code': 'WH-UI',
      'name': 'UI warehouse',
      'active': 1,
    });
    await database.database.insert('storage_locations', {
      'id': 'location',
      'warehouse_id': 'warehouse',
      'code': 'LOC-UI',
      'name': 'UI location',
      'active': 1,
    });
  }

  Future<void> pumpTransition(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Centers a control inside the long production dialog before tapping it.
  /// Plain `ensureVisible` aligns the target with the viewport edge, where the
  /// dialog clip can swallow the tap.
  Future<void> revealInDialog(WidgetTester tester, Finder finder) async {
    await tester.pump();
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pump();
  }

  Future<void> pumpDatabaseWork(
    WidgetTester tester, {
    required Finder completed,
  }) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          find.byType(AlertDialog).evaluate().isEmpty &&
          completed.evaluate().isNotEmpty) {
        return;
      }
    }
    fail(
      'Local database operation did not finish and refresh the screen: '
      'loading=${find.byType(CircularProgressIndicator).evaluate().length}, '
      'busy=${find.byType(LinearProgressIndicator).evaluate().length}, '
      'dialogs=${find.byType(AlertDialog).evaluate().length}, '
      'completed=${completed.evaluate().length}, '
      'fields=${tester.widgetList<TextFormField>(find.byType(TextFormField)).map((field) => field.controller?.text).toList()}, '
      'errors=${tester.widgetList<InputDecorator>(find.byType(InputDecorator)).map((item) => item.decoration.errorText).toList()}, '
      'visible=${tester.widgetList<Text>(find.byType(Text)).map((item) => item.data).toList()}.',
    );
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    required String language,
    int initialTab = 2,
  }) async {
    await tester.pumpWidget(
      Provider<LocalBusinessRepository>.value(
        value: repository,
        child: MaterialApp(
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: LocalOperationsScreen(initialTab: initialTab),
        ),
      ),
    );
    await pumpDatabaseWork(
      tester,
      completed: find.text(
        language == 'ar'
            ? (initialTab == 0 ? 'إنشاء أمر إنتاج' : 'ملخص الشهر')
            : (initialTab == 0 ? 'Create production order' : 'Monthly summary'),
      ),
    );
  }

  Future<void> scrollExpenseActionIntoView(WidgetTester tester) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pump();
    }
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Record expense'),
    );
    await tester.pump();
  }

  setUp(openDatabase);
  tearDown(() async {
    await database.close();
    await deleteDatabase(path);
  });

  testWidgets(
    'screen stays usable across tabs, refreshes, navigation, and auto-sync',
    (tester) async {
      await tester.runAsync(() async {
        await addExpenseFixtures();
        await repository.createProductionOrder(
          reference: 'PRO-LIFECYCLE',
          productId: 'product',
          sourceLocationId: 'location',
          plannedQuantity: Decimal.parse('12'),
          operations: const [LocalProductionOperationSpec(name: 'Printing')],
        );
      });
      await pumpScreen(tester, language: 'en', initialTab: 0);
      expect(find.text('Widget product'), findsOneWidget);

      Future<void> selectTab(String tab, String landmark) async {
        await tester.tap(find.text(tab));
        await pumpDatabaseWork(tester, completed: find.text(landmark));
      }

      Future<void> refreshCurrentTab(String landmark) async {
        final indicator = tester.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        await tester.runAsync(indicator.onRefresh);
        await tester.pump();
        await pumpDatabaseWork(tester, completed: find.text(landmark));
      }

      for (var cycle = 0; cycle < 3; cycle++) {
        await selectTab('Sales & shipments', 'Create sales order');
        await selectTab('Expenses & summary', 'Monthly summary');
        await selectTab('Production', 'Create production order');
      }

      // Rapid switches dispose tabs while their loads are still in flight.
      for (final tab in [
        'Sales & shipments',
        'Expenses & summary',
        'Production',
        'Sales & shipments',
        'Production',
      ]) {
        await tester.tap(find.text(tab));
        await tester.pump();
      }
      await pumpDatabaseWork(
        tester,
        completed: find.text('Create production order'),
      );

      await refreshCurrentTab('Create production order');
      await refreshCurrentTab('Create production order');
      expect(find.text('Widget product'), findsOneWidget);

      // A background/manual sync run must not close the screen's connection.
      await tester.runAsync(
        () => AutoSyncService(database: database).perform(force: true),
      );
      await refreshCurrentTab('Create production order');

      await selectTab('Sales & shipments', 'Create sales order');
      await selectTab('Expenses & summary', 'Monthly summary');
      await selectTab('Production', 'Create production order');
      expect(find.text('Widget product'), findsOneWidget);

      // Navigate away and back while the database stays open.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Other screen'))),
      );
      await tester.pump();
      expect(find.text('Other screen'), findsOneWidget);
      await pumpScreen(tester, language: 'en', initialTab: 0);
      expect(find.text('Widget product'), findsOneWidget);

      final orders = await tester.runAsync(repository.listProductionOrders);
      expect(orders, hasLength(1));
      expect(orders!.single['reference'], 'PRO-LIFECYCLE');
    },
  );

  testWidgets(
    'empty expense list and unavailable profit are shown in English',
    (tester) async {
      await pumpScreen(tester, language: 'en');

      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pump();
      expect(find.text('No data available'), findsOneWidget);
      expect(find.text('Cost of goods sold'), findsOneWidget);
      expect(find.text('Monthly profit unavailable'), findsOneWidget);
      expect(find.textContaining('not calculated'), findsOneWidget);
      expect(find.text('Water'), findsNothing);
      expect(find.textContaining('Water ('), findsNothing);
      expect(
        Directionality.of(tester.element(find.byType(TabBar))),
        TextDirection.ltr,
      );
    },
  );

  testWidgets('expense form persists and refreshes a confirmed zero', (
    tester,
  ) async {
    await pumpScreen(tester, language: 'en');
    await scrollExpenseActionIntoView(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Record expense'));
    await pumpTransition(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount (enter 0 to confirm zero)'),
      '0',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description'),
      'No labor expense this month',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Saved'));
    await scrollExpenseActionIntoView(tester);

    expect(find.textContaining('No labor expense this month'), findsOneWidget);
    expect(find.textContaining('Confirmed zero'), findsOneWidget);
  });

  testWidgets('expenses get hidden auto references and keep both rows', (
    tester,
  ) async {
    await pumpScreen(tester, language: 'en');
    Future<void> submitExpense(String amount, String description) async {
      await scrollExpenseActionIntoView(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Record expense'));
      await pumpTransition(tester);
      // The technical reference is generated locally and never shown.
      expect(
        find.widgetWithText(TextFormField, 'Reference (Optional)'),
        findsNothing,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount (enter 0 to confirm zero)'),
        amount,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Description'),
        description,
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Saved'));
    }

    await submitExpense('25.50', 'First expense');
    await submitExpense('30.00', 'Second expense');
    final saved = await tester.runAsync(
      () => repository.listMonthlyExpenses(
        year: DateTime.now().year,
        month: DateTime.now().month,
      ),
    );
    expect(saved, hasLength(2));
    final now = DateTime.now();
    final prefix = 'EXP-${now.year}${now.month.toString().padLeft(2, '0')}-';
    final references = saved!
        .map((item) => item['reference']! as String)
        .toList();
    for (final reference in references) {
      expect(reference, startsWith(prefix));
    }
    expect(references.toSet(), hasLength(2));
    expect(
      saved.map((item) => item['description']).toList(),
      containsAll(['First expense', 'Second expense']),
    );
  });

  testWidgets('Arabic expense view uses RTL and translated summary', (
    tester,
  ) async {
    await pumpScreen(tester, language: 'ar');

    expect(find.text('ملخص الشهر'), findsOneWidget);
    expect(find.text('الربح الشهري غير متاح'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byType(TabBar))),
      TextDirection.rtl,
    );
  });

  testWidgets(
    'production form creates and refreshes a configured local order',
    (tester) async {
      await tester.runAsync(addExpenseFixtures);
      await pumpScreen(tester, language: 'en', initialTab: 0);
      await tester.tap(find.text('Create production order'));
      await pumpTransition(tester);
      // Order details: produced product and planned quantity.
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
      await pumpTransition(tester);
      await tester.tap(find.text('Widget product').last);
      await pumpTransition(tester);
      expect(
        find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
        '12',
      );
      // One component line: the yield (2 units per raw unit) suggests 0.5.
      await revealInDialog(
        tester,
        find.widgetWithText(TextButton, 'Add raw material'),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Add raw material'));
      await pumpTransition(tester);
      final componentDropdown = find
          .byType(DropdownButtonFormField<String>)
          .at(1);
      await revealInDialog(tester, componentDropdown);
      await tester.tap(componentDropdown);
      await pumpTransition(tester);
      await tester.tap(find.text('Paper pulp · Each · Raw').last);
      await pumpTransition(tester);
      expect(find.text('Total required: 6'), findsOneWidget);
      // Routing: one required operation.
      await revealInDialog(
        tester,
        find.widgetWithText(TextFormField, 'Operation name 1'),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Operation name 1'),
        'Printing',
      );
      // Storage: source location.
      final locationDropdown = find
          .byType(DropdownButtonFormField<String>)
          .at(2);
      await revealInDialog(tester, locationDropdown);
      await tester.tap(locationDropdown);
      await pumpTransition(tester);
      await tester.tap(find.text('UI warehouse - UI location').last);
      await pumpTransition(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Widget product'));

      // The order is titled by its product; the generated reference is kept
      // in the database only.
      expect(find.text('Widget product'), findsOneWidget);
      expect(
        find.textContaining('Planned quantity: 12 Each · Draft'),
        findsOneWidget,
      );
      expect(find.textContaining('Scheduled start:'), findsOneWidget);
      // Components live inside the expandable order card.
      await tester.tap(find.text('Widget product'));
      await pumpTransition(tester);
      expect(find.textContaining('Required: 6'), findsOneWidget);
      final orders = await tester.runAsync(repository.listProductionOrders);
      expect(orders, isNotNull);
      expect(orders, hasLength(1));
      final order = orders!.single;
      expect(order['reference'], 'PRO-0001');
      expect(order['status'], 'DRAFT');
      expect(order['scheduled_start_at'], isNotNull);
      expect(order['notes'], '');
      final components = order['components']! as List<Map<String, Object?>>;
      expect(components, hasLength(1));
      expect(components.single['product_id'], 'raw-material');
      expect(
        Decimal.parse('${components.single['required_quantity_decimal']}'),
        Decimal.parse('6'),
      );
      expect(
        Decimal.parse('${components.single['remaining_quantity_decimal']}'),
        Decimal.parse('6'),
      );
      final operations = order['operations']! as List<Map<String, Object?>>;
      expect(operations, hasLength(1));
      expect(operations.single['operation_name'], 'Printing');
    },
  );

  testWidgets('production card stays expanded after an action', (tester) async {
    await tester.runAsync(() async {
      await addExpenseFixtures();
      await repository.createProductionOrder(
        reference: 'PRO-PINNED',
        productId: 'product',
        sourceLocationId: 'location',
        plannedQuantity: Decimal.parse('12'),
        operations: const [
          LocalProductionOperationSpec(name: 'Printing', optional: true),
        ],
        components: const [],
      );
    });
    await pumpScreen(tester, language: 'en', initialTab: 0);
    await tester.tap(find.text('Widget product'));
    await pumpTransition(tester);
    expect(find.textContaining('1. Printing'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Release order'));
    await pumpDatabaseWork(tester, completed: find.text('Widget product'));
    expect(find.textContaining('1. Printing'), findsOneWidget);

    // Issuing stock sits above the operation rows, before any progress action.
    final issueButton = find.textContaining('Issue raw materials');
    expect(issueButton, findsOneWidget);
    expect(
      tester.getTopLeft(issueButton).dy,
      lessThan(tester.getTopLeft(find.textContaining('1. Printing')).dy),
    );
    expect(find.byType(PopupMenuButton), findsNothing);
    expect(
      find.widgetWithText(OutlinedButton, 'Record Progress'),
      findsWidgets,
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Complete Operation'),
      findsWidgets,
    );
    final skip = find.widgetWithText(
      OutlinedButton,
      'Skip Operation (Optional)',
    );
    expect(skip, findsWidgets);
    final recordTop = tester
        .getTopLeft(
          find.widgetWithText(OutlinedButton, 'Record Progress').first,
        )
        .dy;
    final completeTop = tester
        .getTopLeft(
          find.widgetWithText(OutlinedButton, 'Complete Operation').first,
        )
        .dy;
    final skipTop = tester.getTopLeft(skip.first).dy;
    expect((recordTop - completeTop).abs(), lessThan(2));
    expect((skipTop - completeTop).abs(), lessThan(2));
  });

  testWidgets('issue dialog lists only registered raw materials', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenseFixtures();
      await repository.createProductionOrder(
        reference: 'PRO-ISSUE',
        productId: 'product',
        sourceLocationId: 'location',
        plannedQuantity: Decimal.parse('12'),
        operations: const [LocalProductionOperationSpec(name: 'Printing')],
        components: [
          LocalProductionComponentSpec(
            productId: 'raw-material',
            quantityPerUnit: Decimal.parse('0.5'),
          ),
        ],
      );
    });
    await pumpScreen(tester, language: 'en', initialTab: 0);
    await tester.tap(find.text('Widget product'));
    await pumpTransition(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Release order'));
    await pumpDatabaseWork(tester, completed: find.text('Widget product'));

    final issue = find.ancestor(
      of: find.textContaining('Issue raw materials'),
      matching: find.byType(FilledButton),
    );
    await revealInDialog(tester, issue);
    await tester.tap(issue);
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(AlertDialog).evaluate().isNotEmpty) break;
    }
    expect(find.byType(AlertDialog), findsOneWidget);
    await revealInDialog(
      tester,
      find.byType(DropdownButtonFormField<String>).first,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await pumpTransition(tester);
    expect(find.textContaining('Paper pulp'), findsWidgets);
    expect(find.textContaining('Raw roll'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Widget product'),
      ),
      findsNothing,
    );
    expect(find.textContaining('Required:'), findsWidgets);
    expect(find.textContaining('Issued:'), findsWidgets);
    expect(find.textContaining('Remaining to issue:'), findsWidgets);
    expect(find.textContaining('Available at issue location:'), findsWidgets);
  });

  testWidgets('completion prompt is translated and offers bulk receiving', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenseFixtures();
      final orderId = await repository.createProductionOrder(
        reference: 'PRO-RECEIVE',
        productId: 'product',
        sourceLocationId: 'location',
        plannedQuantity: Decimal.parse('12'),
        operations: const [LocalProductionOperationSpec(name: 'Printing')],
        components: const [],
      );
      await repository.releaseProductionOrder(orderId);
      await repository.recordProductionResult(
        orderId: orderId,
        goodQuantity: Decimal.parse('6'),
        scrapQuantity: Decimal.zero,
        occurredAt: DateTime.now(),
      );
    });
    await pumpScreen(tester, language: 'ar', initialTab: 0);
    await tester.tap(find.text('Widget product'));
    await pumpTransition(tester);

    expect(find.textContaining('استلام كل الإنتاج الجيد'), findsNothing);
    final complete = find.widgetWithText(
      OutlinedButton,
      '٤. إكمال أمر الإنتاج',
    );
    tester.widget<OutlinedButton>(complete).onPressed!();
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find
          .textContaining('استلم كل الإنتاج الجيد في مخزن')
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    expect(
      find.textContaining('استلم كل الإنتاج الجيد في مخزن'),
      findsOneWidget,
    );

    // The download-style icon opens a receipt dialog without a reference
    // field; the repository generates and stores the reference itself.
    final receiveIcon = find.byTooltip('استلام المنتج التام');
    expect(receiveIcon, findsWidgets);
    await tester.tap(receiveIcon.first);
    await pumpTransition(tester);
    expect(find.textContaining('المرجع'), findsNothing);
    expect(find.text('reference'), findsNothing);
  });

  testWidgets(
    'production product picker hides raw materials and shows names only',
    (tester) async {
      await tester.runAsync(() async {
        await addExpenseFixtures();
        await repository.upsertProduct(
          sku: 'RAW-NEW',
          name: 'Kraft roll',
          categoryId: 'category',
          baseUnitId: 'unit',
          isRaw: true,
        );
      });
      await pumpScreen(tester, language: 'en', initialTab: 0);

      await tester.tap(find.text('Create production order'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
      await pumpTransition(tester);

      expect(find.text('Widget product'), findsOneWidget);
      expect(find.text('Raw roll'), findsOneWidget);
      expect(find.text('Kraft roll'), findsNothing);
      expect(find.text('Paper pulp'), findsNothing);
      expect(find.text('Widget product · Each'), findsNothing);

      // Selecting a product that has a legacy yield still shows it by name only.
      await tester.tap(find.text('Widget product').last);
      await pumpTransition(tester);
      expect(
        find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
        findsOneWidget,
      );
    },
  );

  testWidgets('inactive raw materials stay visible in the picker', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await addExpenseFixtures();
      // Fiber is stored as a normal product in master data: an active one
      // with a yield, and an older inactive one that used to vanish silently.
      await database.database.insert('products', {
        'id': 'fiber',
        'sku': 'RM-FIBER',
        'name': 'Fiber',
        'category_id': 'category',
        'base_unit_id': 'unit',
        'description': '',
        'active': 1,
        'published': 0,
        'yield_output_decimal': '3',
        'is_raw': 1,
        'updated_at': DateTime.utc(2025).toIso8601String(),
      });
      await database.database.insert('products', {
        'id': 'old-fiber',
        'sku': 'RM-OLD-FIBER',
        'name': 'Old fiber',
        'category_id': 'category',
        'base_unit_id': 'unit',
        'description': '',
        'active': 0,
        'published': 0,
        'is_raw': 1,
        'updated_at': DateTime.utc(2025).toIso8601String(),
      });
    });
    await pumpScreen(tester, language: 'en', initialTab: 0);

    await tester.tap(find.text('Create production order'));
    await pumpTransition(tester);
    // No search box: every product is offered directly in the dropdown.
    expect(
      find.widgetWithText(TextFormField, 'Search materials'),
      findsNothing,
    );

    await revealInDialog(
      tester,
      find.widgetWithText(TextButton, 'Add raw material'),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Add raw material'));
    await pumpTransition(tester);
    final componentDropdown = find
        .byType(DropdownButtonFormField<String>)
        .at(1);
    await revealInDialog(tester, componentDropdown);
    await tester.tap(componentDropdown);
    await pumpTransition(tester);

    // The picker lists only Setup raw materials: both fibers are here (the
    // inactive one is labelled), while the sellable legacy product is not.
    expect(find.text('Fiber · Each · Raw'), findsOneWidget);
    expect(find.text('Old fiber · Each · Inactive'), findsOneWidget);
    expect(find.text('Paper pulp · Each · Raw'), findsOneWidget);
    expect(find.text('Raw roll · Each · Raw'), findsNothing);
  });

  testWidgets(
    'production dialog stays put when components and steps are added',
    (tester) async {
      await tester.runAsync(addExpenseFixtures);
      await pumpScreen(tester, language: 'en', initialTab: 0);
      await tester.tap(find.text('Create production order'));
      await pumpTransition(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
      await pumpTransition(tester);
      await tester.tap(find.text('Widget product').last);
      await pumpTransition(tester);

      final initialQuantity = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
      );
      initialQuantity.controller!.text = '12';
      await pumpTransition(tester);
      await revealInDialog(
        tester,
        find.widgetWithText(TextButton, 'Add raw material'),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Add raw material'));
      await pumpTransition(tester);
      await revealInDialog(
        tester,
        find.widgetWithText(TextButton, 'Add operation'),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Add operation'));
      await pumpTransition(tester);

      // The dialog is still open and nothing typed earlier was lost.
      expect(find.byType(AlertDialog), findsOneWidget);
      final quantityField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
      );
      expect(quantityField.controller!.text, '12');
      expect(
        find.widgetWithText(TextFormField, 'Operation name 2'),
        findsOneWidget,
      );
    },
  );

  testWidgets('production form refuses to save without an operation', (
    tester,
  ) async {
    await tester.runAsync(addExpenseFixtures);
    await pumpScreen(tester, language: 'en', initialTab: 0);
    await tester.tap(find.text('Create production order'));
    await pumpTransition(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
    await pumpTransition(tester);
    await tester.tap(find.text('Widget product').last);
    await pumpTransition(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Planned quantity (in Each)'),
      '12',
    );
    // Remove the only routing row: the user must be told why saving fails.
    await revealInDialog(tester, find.byTooltip('Remove'));
    await tester.tap(find.byTooltip('Remove'));
    await pumpTransition(tester);
    final locationDropdown = find.byType(DropdownButtonFormField<String>).at(1);
    await revealInDialog(tester, locationDropdown);
    await tester.tap(locationDropdown);
    await pumpTransition(tester);
    await tester.tap(find.text('UI warehouse - UI location').last);
    await pumpTransition(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);

    expect(
      find.text('Add at least one manufacturing operation.'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    final orders = await tester.runAsync(repository.listProductionOrders);
    expect(orders, isEmpty);
  });
}
