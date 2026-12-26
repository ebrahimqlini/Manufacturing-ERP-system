import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/auto_sync_service.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempDir;
  late LocalDatabase primary;
  late LocalAuthorizationService authorization;
  late LocalBusinessRepository repository;
  late String databasePath;

  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('erp_auto_sync_');
    await databaseFactory.setDatabasesPath(tempDir.path);
    databasePath =
        '${tempDir.path}${Platform.pathSeparator}${LocalDatabase.fileName}';
    primary = LocalDatabase();
    await primary.open();
    authorization = await seedLocalOwner(primary);
    repository = LocalBusinessRepository(
      primary,
      authorization: authorization,
    );
  });

  tearDown(() async {
    await primary.close();
    await deleteDatabase(databasePath);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'background auto-sync run does not close the primary database connection',
    () async {
      await primary.database.insert('customers', {
        'id': 'customer-before-sync',
        'code': 'CUS-SYNC',
        'name': 'Preserved customer',
        'active': 1,
        'created_at': DateTime.utc(2026).toIso8601String(),
        'updated_at': DateTime.utc(2026).toIso8601String(),
      });

      // This models the WorkManager callback: it has no provider tree and
      // opens the same database path through LocalDatabase().
      await const AutoSyncService().perform(force: true);
      await const AutoSyncService().perform(force: true);

      final customers = await primary.database.query('customers');
      expect(customers, hasLength(1));
      expect(customers.single['id'], 'customer-before-sync');
      final principals = await primary.database.query('local_principals');
      expect(principals, hasLength(1));

      // A local write still succeeds after repeated auto-sync attempts.
      await repository.upsertCustomer(
        code: 'CUS-AFTER-SYNC',
        name: 'After sync customer',
      );
      final afterWrite = await repository.listCustomers();
      expect(afterWrite.map((customer) => customer.name), containsAll([
        'Preserved customer',
        'After sync customer',
      ]));
    },
  );

  test(
    'UI-injected auto-sync keeps the primary connection usable after errors',
    () async {
      final service = AutoSyncService(database: primary);

      await expectLater(
        service.perform(force: true, rethrowErrors: true),
        throwsA(anything),
      );

      final principals = await primary.database.query('local_principals');
      expect(principals, hasLength(1));
    },
  );

  test(
    'concurrent local reads and auto-sync keep the connection open and data intact',
    () async {
      final now = DateTime.now();
      await primary.database.insert('customers', {
        'id': 'customer-concurrent',
        'code': 'CUS-CONCURRENT',
        'name': 'Concurrent customer',
        'active': 1,
        'created_at': DateTime.utc(2026).toIso8601String(),
        'updated_at': DateTime.utc(2026).toIso8601String(),
      });

      final results = await Future.wait<Object?>([
        repository.listProductionOrders(),
        repository.listProducts(),
        repository.listUnits(),
        repository.listActiveLocations(),
        repository.listSalesOrders(),
        repository.listCustomers(),
        repository.listMonthlyExpenses(year: now.year, month: now.month),
        repository.monthlyOperationsSummary(year: now.year, month: now.month),
        const AutoSyncService().perform(force: true),
      ]);

      expect(results[0], isEmpty);
      expect(results[1], isEmpty);
      expect(results[2], isEmpty);
      expect(results[3], isEmpty);
      expect(results[4], isEmpty);
      expect(results[5], isNotEmpty);
      expect(results[6], isEmpty);
      expect(results[7], isA<Map<String, Object?>>());

      // Concurrent work did not close the connection or remove the row.
      final customers = await repository.listCustomers();
      expect(customers.single.id, 'customer-concurrent');
    },
  );
}
