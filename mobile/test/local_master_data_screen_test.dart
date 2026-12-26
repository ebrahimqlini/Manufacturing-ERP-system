import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/product_image_service.dart';

import 'helpers/local_authorization_fixture.dart';

import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/screens/owner/local_master_data_screen.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeProductImageService extends ProductImageService {
  _FakeProductImageService(this.file);

  final File file;

  @override
  Future<File?> pick(ImageSource source) async => file;

  @override
  Future<String> persist(File source) async => source.path;
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase localDatabase;
  late LocalBusinessRepository repository;
  late String databasePath;

  setUp(() async {
    databasePath =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'local_master_ui_${DateTime.now().microsecondsSinceEpoch}.sqlite';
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

  /// Every pencil now asks for confirmation before opening its form.
  Future<void> tapPencil(WidgetTester tester, Finder pencil) async {
    await tester.tap(pencil);
    await pumpTransition(tester);
    expect(find.text('Do you want to edit?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await pumpTransition(tester);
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
    fail('Master-data operation did not finish: $completed');
  }

  /// Waits for an inline (nested-dialog) operation without requiring every
  /// dialog to be closed, as [pumpDatabaseWork] does.
  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Timed out waiting for $finder');
  }

  Future<void> selectTab(WidgetTester tester, int index) async {
    await tester.tap(find.byType(Tab).at(index));
    // Bounded pumping: a progress indicator must never make this test hang.
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    ProductImageService? imageService,
  }) async {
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
          home: LocalMasterDataScreen(imageService: imageService),
        ),
      ),
    );
    await pumpDatabaseWork(tester, completed: find.text('Master data'));
  }

  testWidgets(
    'owner can set up categories, units and a product from the local UI',
    (tester) async {
      await pumpScreen(tester);

      // Products cannot be created before their required reference data.
      await selectTab(tester, 0);
      expect(
        find.text(
          'Create at least one category and one unit before adding products.',
        ),
        findsOneWidget,
      );

      await selectTab(tester, 3);

      await tester.tap(find.widgetWithText(TextButton, 'Add category'));
      await pumpTransition(tester);
      // The owner enters the name only; the code is generated automatically.
      expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category name'),
        'Raw materials',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Raw materials'));

      await tester.ensureVisible(find.widgetWithText(TextButton, 'Add unit'));
      await tester.tap(find.widgetWithText(TextButton, 'Add unit'));
      await pumpTransition(tester);
      expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Unit name'),
        'Kilogram',
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpTransition(tester);
      await tester.tap(find.text('Mass / weight').last);
      await pumpTransition(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Kilogram'));

      await selectTab(tester, 0);
      await tester.tap(find.widgetWithText(FilledButton, 'Add product'));
      await pumpTransition(tester);
      // The SKU is generated automatically and no longer shown.
      expect(find.widgetWithText(TextFormField, 'SKU'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Product name'),
        'Cup roll',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Cup roll'));

      final products = await tester.runAsync(() => repository.listProducts());
      final categories = await tester.runAsync(
        () => repository.listCategories(),
      );
      final units = await tester.runAsync(() => repository.listUnits());
      expect(products, hasLength(1));
      expect(products!.single.sku, startsWith('PRD-'));
      expect(products.single.categoryId, isNotEmpty);
      expect(products.single.baseUnitId, isNotEmpty);
      expect(categories!.single.code, startsWith('CAT-'));
      expect(units!.single.code, startsWith('UOM-'));
      expect(units.single.dimension, 'mass');
    },
  );

  testWidgets('raw materials section starts empty and adds a name only', (
    tester,
  ) async {
    await pumpScreen(tester);
    await selectTab(tester, 3);

    expect(find.text('Raw materials'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Add raw material'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Add raw material'));
    await pumpTransition(tester);
    final nameField = find.widgetWithText(TextFormField, 'Raw material name');
    expect(
      find.descendant(
        of: find.ancestor(of: nameField, matching: find.byType(AlertDialog)),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
      findsNothing,
    );
    await tester.enterText(nameField, 'Kraft roll');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Kraft roll'));

    final products = await tester.runAsync(() => repository.listProducts());
    expect(products, hasLength(1));
    expect(products!.single.name, 'Kraft roll');
    expect(products.single.isRaw, isTrue);

    await selectTab(tester, 0);
    expect(find.text('Kraft roll'), findsNothing);
  });

  testWidgets(
    'products tab exposes category and unit setup while required data is missing',
    (tester) async {
      await pumpScreen(tester);
      await selectTab(tester, 0);

      expect(find.text('Categories (0)'), findsOneWidget);
      expect(find.text('Units (0)'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add product'),
            )
            .onPressed,
        isNull,
      );

      // The setup shortcuts must work from the products tab itself.
      await tester.tap(find.widgetWithText(TextButton, 'Add category'));
      await pumpTransition(tester);
      expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category name'),
        'Raw materials',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Categories (1)'));

      expect(find.text('Categories (1)'), findsOneWidget);
      expect(find.text('Units (0)'), findsOneWidget);
      // Product creation stays blocked until the unit exists too.
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add product'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('unit dimension is picked from a fixed list', (tester) async {
    await pumpScreen(tester);
    await selectTab(tester, 3);

    await tester.tap(find.widgetWithText(TextButton, 'Add unit'));
    await pumpTransition(tester);

    // The free-text dimension field is gone.
    expect(find.widgetWithText(TextFormField, 'Dimension'), findsNothing);
    final picker = find.byType(DropdownButtonFormField<String>);
    expect(picker, findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Unit name'),
      'Kilogram',
    );
    // Saving without choosing a dimension stays blocked.
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);
    expect(find.text('This field is required'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(picker);
    await pumpTransition(tester);
    for (final label in [
      'Mass / weight',
      'Count',
      'Length',
      'Volume',
      'Area',
      'Time',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('Mass / weight').last);
    await pumpTransition(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Kilogram'));

    final units = await tester.runAsync(() => repository.listUnits());
    expect(units!.single.dimension, 'mass');

    // Re-opening the editor preselects the stored dimension.
    await tapPencil(tester, find.byIcon(Icons.edit_outlined).first);
    final field = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>),
    );
    expect(field.initialValue, 'mass');
    expect(find.text('Mass / weight'), findsWidgets);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await pumpTransition(tester);
  });

  testWidgets(
    'product SKU is generated automatically and stays stable on edit',
    (tester) async {
      await pumpScreen(tester);
      await selectTab(tester, 3);

      // Required reference data first.
      await tester.tap(find.widgetWithText(TextButton, 'Add category'));
      await pumpTransition(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category name'),
        'Raw materials',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Raw materials'));

      await tester.ensureVisible(find.widgetWithText(TextButton, 'Add unit'));
      await tester.tap(find.widgetWithText(TextButton, 'Add unit'));
      await pumpTransition(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Unit name'),
        'Kilogram',
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await pumpTransition(tester);
      await tester.tap(find.text('Mass / weight').last);
      await pumpTransition(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Kilogram'));

      await selectTab(tester, 0);
      for (final name in ['Cup roll', 'Paper roll']) {
        await tester.tap(find.widgetWithText(FilledButton, 'Add product'));
        await pumpTransition(tester);
        expect(find.widgetWithText(TextFormField, 'SKU'), findsNothing);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Product name'),
          name,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await pumpDatabaseWork(tester, completed: find.text(name));
      }

      var products = await tester.runAsync(() => repository.listProducts());
      expect(products!.map((entry) => entry.sku).toSet(), {
        'PRD-0001',
        'PRD-0002',
      });

      // Editing only changes the name; the generated SKU is preserved.
      await tapPencil(tester, find.byIcon(Icons.edit_outlined).first);
      expect(find.widgetWithText(TextFormField, 'SKU'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Product name'),
        'Cup roll A',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text('Cup roll A'));

      products = await tester.runAsync(() => repository.listProducts());
      expect(products!.map((entry) => entry.sku).toSet(), {
        'PRD-0001',
        'PRD-0002',
      });
    },
  );

  testWidgets('product dialog can create a category and unit inline', (
    tester,
  ) async {
    await pumpScreen(tester);
    await selectTab(tester, 3);

    await tester.tap(find.widgetWithText(TextButton, 'Add category'));
    await pumpTransition(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Category name'),
      'Paper cups',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Paper cups'));

    await tester.ensureVisible(find.widgetWithText(TextButton, 'Add unit'));
    await tester.tap(find.widgetWithText(TextButton, 'Add unit'));
    await pumpTransition(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Unit name'),
      'Carton',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await pumpTransition(tester);
    await tester.tap(find.text('Count').last);
    await pumpTransition(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Carton'));

    await selectTab(tester, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Add product'));
    await pumpTransition(tester);

    // The category picker itself offers a "create new" option.
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await pumpTransition(tester);
    await tester.tap(find.text('Add category').last);
    await pumpTransition(tester);

    final categoryDialog = find.byType(AlertDialog).last;
    await tester.enterText(
      find.descendant(
        of: categoryDialog,
        matching: find.widgetWithText(TextFormField, 'Category name'),
      ),
      'Fiber boxes',
    );
    await tester.tap(
      find.descendant(
        of: categoryDialog,
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    // Wait for the dropdown itself to show the new category, not for the
    // closing dialog's text field.
    await pumpUntilFound(
      tester,
      find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.text('Fiber boxes'),
      ),
    );

    // The unit picker offers the same shortcut.
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await pumpTransition(tester);
    await tester.tap(find.text('Add unit').last);
    await pumpTransition(tester);

    final unitDialog = find.byType(AlertDialog).last;
    await tester.enterText(
      find.descendant(
        of: unitDialog,
        matching: find.widgetWithText(TextFormField, 'Unit name'),
      ),
      'Kilogram',
    );
    await tester.tap(
      find.descendant(
        of: unitDialog,
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await pumpTransition(tester);
    await tester.tap(find.text('Mass / weight').last);
    await pumpTransition(tester);
    await tester.tap(
      find.descendant(
        of: unitDialog,
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    await pumpUntilFound(
      tester,
      find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.text('Kilogram'),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Product name'),
      'Fiber box',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Fiber box'));

    final categories = await tester.runAsync(() => repository.listCategories());
    final units = await tester.runAsync(() => repository.listUnits());
    final products = await tester.runAsync(() => repository.listProducts());
    final fiber = categories!.firstWhere(
      (entry) => entry.name == 'Fiber boxes',
    );
    final kilogram = units!.firstWhere((entry) => entry.name == 'Kilogram');
    expect(products, hasLength(1));
    expect(products!.single.categoryId, fiber.id);
    expect(products.single.baseUnitId, kilogram.id);
  });

  testWidgets('generated master-data codes are unique and stable on edit', (
    tester,
  ) async {
    await pumpScreen(tester);
    await selectTab(tester, 3);

    for (final name in ['Raw materials', 'Packaging']) {
      await tester.tap(find.widgetWithText(TextButton, 'Add category'));
      await pumpTransition(tester);
      expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category name'),
        name,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await pumpDatabaseWork(tester, completed: find.text(name));
    }

    var categories = await tester.runAsync(() => repository.listCategories());
    expect(categories!.map((entry) => entry.code).toSet(), {
      'CAT-0001',
      'CAT-0002',
    });

    // Editing only changes the name; the generated code is preserved.
    await tapPencil(tester, find.byIcon(Icons.edit_outlined).first);
    expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Category name'),
      'Raw material',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Raw material'));

    categories = await tester.runAsync(() => repository.listCategories());
    expect(categories!.map((entry) => entry.code).toSet(), {
      'CAT-0001',
      'CAT-0002',
    });
  });

  testWidgets('master-data codes are generated and hidden for every record', (
    tester,
  ) async {
    await pumpScreen(tester);

    // Supplier: name only, code generated in the background.
    await selectTab(tester, 1);
    await tester.tap(find.widgetWithText(FilledButton, 'Add supplier'));
    await pumpTransition(tester);
    expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Supplier name'),
      'Roll supplier',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Roll supplier'));
    expect(find.text('SUP-0001'), findsNothing);

    // Customer: same treatment.
    await selectTab(tester, 2);
    await tester.tap(find.widgetWithText(FilledButton, 'Add customer'));
    await pumpTransition(tester);
    expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Customer name'),
      'Box customer',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Box customer'));
    expect(find.text('CUS-0001'), findsNothing);

    // Warehouse and its storage location are registered in one place.
    await selectTab(tester, 3);
    expect(find.widgetWithText(TextButton, 'Add location'), findsNothing);
    await tester.ensureVisible(
      find.widgetWithText(TextButton, 'Add warehouse'),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Add warehouse'));
    await pumpTransition(tester);
    expect(find.widgetWithText(TextFormField, 'Code'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Warehouse name'),
      'Main warehouse',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Warehouse location'),
      'Main location',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Main location'));
    expect(find.text('WH-0001'), findsNothing);
    expect(find.text('LOC-0001'), findsNothing);

    final suppliers = await tester.runAsync(() => repository.listSuppliers());
    final customers = await tester.runAsync(() => repository.listCustomers());
    final warehouses = await tester.runAsync(() => repository.listWarehouses());
    final locations = await tester.runAsync(() => repository.listLocations());
    expect(suppliers!.single.code, 'SUP-0001');
    expect(suppliers.single.name, 'Roll supplier');
    expect(customers!.single.code, 'CUS-0001');
    expect(warehouses!.single.code, 'WH-0001');
    expect(locations!.single.code, 'LOC-0001');
    // The generated codes stay in the data for reports, not on the screens.
    expect(suppliers.single.code, isNot(contains('Roll supplier')));
  });

  testWidgets('product photo is picked, stored and shown again on edit', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final category = await repository.upsertCategory(
        code: 'CAT-0001',
        name: 'Cups',
      );
      final unit = await repository.upsertUnit(
        code: 'UOM-0001',
        name: 'Carton',
        dimension: 'count',
      );
      await repository.upsertProduct(
        sku: 'PRD-0001',
        name: 'Existing cup',
        categoryId: category.id,
        baseUnitId: unit.id,
      );
    });

    final imageFile =
        File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'product_photo_${DateTime.now().microsecondsSinceEpoch}.png',
        )..writeAsBytesSync(const <int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
          0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
          0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
          0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
          0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
          0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
          0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
          0x42, 0x60, 0x82,
        ]);
    addTearDown(() {
      if (imageFile.existsSync()) imageFile.deleteSync();
    });

    await pumpScreen(tester, imageService: _FakeProductImageService(imageFile));
    await selectTab(tester, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Add product'));
    await pumpTransition(tester);

    // Both camera and gallery options are available at the bottom of the form.
    await tester.ensureVisible(find.text('Take photo'));
    await pumpTransition(tester);
    expect(find.text('Take photo'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Gallery'));
    await pumpUntilFound(tester, find.text('Remove image'));

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Product name'),
      'Photo cup',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Photo cup'));

    final products = await tester.runAsync(() => repository.listProducts());
    final photoProduct = products!.firstWhere(
      (entry) => entry.name == 'Photo cup',
    );
    expect(photoProduct.imagePath, imageFile.path);
    expect(ProductImageService.existingFile(photoProduct.imagePath), isNotNull);

    // Re-opening the editor keeps the stored photo visible.
    await tapPencil(
      tester,
      find.descendant(
        of: find.widgetWithText(Card, 'Photo cup'),
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    expect(find.text('Remove image'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await pumpTransition(tester);
  });

  testWidgets('customer form requires a two-word name and a full phone', (
    tester,
  ) async {
    await pumpScreen(tester);
    await selectTab(tester, 2);
    await tester.tap(find.widgetWithText(FilledButton, 'Add customer'));
    await pumpTransition(tester);

    // The email field is replaced by the customer's business/venue type.
    expect(find.widgetWithText(TextFormField, 'Email'), findsNothing);
    expect(
      find.widgetWithText(TextFormField, 'Business / venue type'),
      findsOneWidget,
    );
    expect(
      find.text('e.g. cafe, coffee shop, restaurant, retail shop'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Customer name'),
      'Cafe',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Phone'),
      '12345',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpTransition(tester);

    expect(
      find.text('Enter a full name (at least two words).'),
      findsOneWidget,
    );
    expect(
      find.text('Enter a complete phone number (11 digits).'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(await tester.runAsync(() => repository.listCustomers()), isEmpty);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Customer name'),
      'Cafe One',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Phone'),
      '01012345678',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Business / venue type'),
      'Coffee shop',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(tester, completed: find.text('Cafe One'));
    final customers = await tester.runAsync(() => repository.listCustomers());
    expect(customers!.single.name, 'Cafe One');
    expect(customers.single.phone, '01012345678');
    expect(customers.single.businessType, 'Coffee shop');
    // The owner sees the business type directly on the customer card.
    expect(find.textContaining('Coffee shop'), findsWidgets);

    // Editing pre-fills the stored business type and can change it.
    await tapPencil(
      tester,
      find.descendant(
        of: find.widgetWithText(Card, 'Cafe One'),
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Business / venue type'),
          )
          .controller!
          .text,
      'Coffee shop',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Business / venue type'),
      'Restaurant',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await pumpDatabaseWork(
      tester,
      completed: find.textContaining('Restaurant'),
    );
    final edited = await tester.runAsync(() => repository.listCustomers());
    expect(edited!.single.businessType, 'Restaurant');
  });

  testWidgets('answering No to the customer edit question changes nothing', (
    tester,
  ) async {
    await tester.runAsync(
      () => repository.upsertCustomer(
        code: 'CUS-0001',
        name: 'Cafe One',
        phone: '01012345678',
        businessType: 'Coffee shop',
      ),
    );
    await pumpScreen(tester);
    await selectTab(tester, 2);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(Card, 'Cafe One'),
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    await pumpTransition(tester);
    expect(find.text('Do you want to edit?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'No'));
    await pumpTransition(tester);

    expect(find.text('Edit customer details'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    final customers = await tester.runAsync(() => repository.listCustomers());
    expect(customers!.single.phone, '01012345678');
    expect(customers.single.businessType, 'Coffee shop');
  });
}
