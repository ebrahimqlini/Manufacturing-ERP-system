import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_customer_catalog_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/data/local_finance_repository.dart';
import 'package:paper_factory_mobile/data/local_inventory_repository.dart';
import 'package:paper_factory_mobile/l10n/ar.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';
import 'package:paper_factory_mobile/services/local_identity_service.dart';
import 'package:paper_factory_mobile/services/local_permissions.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _backupPassphrase = 'backup-passphrase-1';
const _now = '2026-03-01T00:00:00.000Z';

Future<LocalDatabase> _openDatabase(String name) async {
  final path =
      '${await getDatabasesPath()}${Platform.pathSeparator}'
      '${name}_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  final db = LocalDatabase();
  await db.open(path: path);
  addTearDown(() async {
    await db.close();
    await deleteDatabase(path);
  });
  return db;
}

Future<String> _seedPrincipal(
  LocalDatabase db, {
  required String id,
  required String subject,
  required String role,
  required List<String> permissions,
  String factoryId = 'factory-test',
  bool active = true,
}) async {
  await db.database.insert('local_principals', {
    'id': id,
    'factory_id': factoryId,
    'subject': subject,
    'role': role,
    'active': active ? 1 : 0,
    'created_at': _now,
  });
  for (final permission in permissions) {
    await db.database.insert('permission_grants', {
      'principal_id': id,
      'permission_code': permission,
      'granted_by': kTestOwnerPrincipalId,
      'granted_at': _now,
    });
  }
  return id;
}

ActorContext _actor(String id) => ActorContext(principalId: id);

Future<void> _seedCatalog(
  LocalDatabase db,
  LocalBusinessRepository owner,
) async {
  final category = await owner.upsertCategory(code: 'FG', name: 'Finished');
  final unit = await owner.upsertUnit(
    code: 'PCS',
    name: 'Piece',
    dimension: 'COUNT',
  );
  await owner.upsertProduct(
    sku: 'PUB-1',
    name: 'Published product',
    categoryId: category.id,
    baseUnitId: unit.id,
    published: true,
    publishedPrice: '12.50',
  );
  await owner.upsertProduct(
    sku: 'HIDDEN-1',
    name: 'Unpublished product',
    categoryId: category.id,
    baseUnitId: unit.id,
    description: 'Internal note only',
  );
  await owner.upsertProduct(
    sku: 'OLD-1',
    name: 'Inactive published product',
    categoryId: category.id,
    baseUnitId: unit.id,
    active: false,
    published: true,
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('repository-level authorization', () {
    late LocalDatabase db;
    late LocalAuthorizationService ownerAuth;

    setUp(() async {
      db = await _openDatabase('auth');
      ownerAuth = await seedLocalOwner(db);
    });

    test('a provisioned owner can use business operations', () async {
      final repository = LocalBusinessRepository(db, authorization: ownerAuth);
      await _seedCatalog(db, repository);
      final products = await repository.listProducts();
      expect(products, hasLength(3));
      final inventory = LocalInventoryRepository(db, authorization: ownerAuth);
      expect(
        await inventory.balanceFor(
          productId: products.first.id,
          locationId: 'missing',
        ),
        isNotNull,
      );
    });

    test('a direct call with no actor context is rejected', () async {
      final repository = LocalBusinessRepository(db);
      await expectLater(
        repository.listProducts(),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'authorization_context_missing',
          ),
        ),
      );
      final inventory = LocalInventoryRepository(db);
      await expectLater(
        inventory.balanceFor(productId: 'p', locationId: 'l'),
        throwsA(isA<LocalAuthorizationException>()),
      );
    });

    test('an employee gets exactly the granted permission', () async {
      final employeeId = await _seedPrincipal(
        db,
        id: 'principal-employee-read',
        subject: 'employee-read',
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      final inventory = LocalInventoryRepository(
        db,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(employeeId),
        ),
      );
      expect(
        await inventory.balanceFor(productId: 'p', locationId: 'l'),
        isNotNull,
      );
      final repository = LocalBusinessRepository(
        db,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(employeeId),
        ),
      );
      await expectLater(
        repository.listCustomers(),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'authorization_permission_denied',
          ),
        ),
      );
      await expectLater(
        repository.createPurchaseOrder(
          supplierId: 's',
          reference: 'PO-1',
          orderDate: DateTime.utc(2026, 1, 1),
          lines: const [],
        ),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'authorization_permission_denied',
          ),
        ),
      );
    });

    test(
      'an employee with sales access cannot read finance or costs',
      () async {
        final employeeId = await _seedPrincipal(
          db,
          id: 'principal-employee-sales',
          subject: 'employee-sales',
          role: 'EMPLOYEE',
          permissions: [LocalPermissions.salesView],
        );
        final auth = LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(employeeId),
        );
        final finance = LocalFinanceRepository(db, authorization: auth);
        await expectLater(
          finance.calculateMonthlyProfit(year: 2026, month: 1),
          throwsA(isA<LocalAuthorizationException>()),
        );
        final repository = LocalBusinessRepository(db, authorization: auth);
        await expectLater(
          repository.lastPurchaseCostAsOf(
            productId: 'p',
            asOf: DateTime.utc(2026, 1, 1),
          ),
          throwsA(isA<LocalAuthorizationException>()),
        );
      },
    );

    test('a customer cannot read internal master data or inventory', () async {
      final customerId = await _seedPrincipal(
        db,
        id: 'principal-customer-internal',
        subject: 'customer-internal',
        role: 'CUSTOMER',
        permissions: LocalPermissions.customerAssignable,
      );
      final auth = LocalAuthorizationService(
        db,
        fallbackActor: () => _actor(customerId),
      );
      final repository = LocalBusinessRepository(db, authorization: auth);
      final catalog = LocalCustomerCatalogRepository(db, authorization: auth);
      // A customer may read the published catalog...
      expect(await catalog.listPublishedProducts(), isEmpty);
      // ...but never the internal projections behind it.
      await expectLater(
        repository.listProducts(),
        throwsA(isA<LocalAuthorizationException>()),
      );
      await expectLater(
        repository.listSuppliers(),
        throwsA(isA<LocalAuthorizationException>()),
      );
      await expectLater(
        repository.inventorySummary(),
        throwsA(isA<LocalAuthorizationException>()),
      );
      await expectLater(
        repository.productionReport(),
        throwsA(isA<LocalAuthorizationException>()),
      );
    });

    test('a principal from another factory is rejected', () async {
      // Simulate imported/copied rows from a different device factory. The FK
      // is temporarily disabled only to create the cross-factory row.
      await db.database.execute('PRAGMA foreign_keys = OFF');
      final foreignId = await _seedPrincipal(
        db,
        id: 'principal-foreign-owner',
        subject: 'foreign-owner',
        role: 'OWNER',
        permissions: [LocalPermissions.ownerWildcard],
        factoryId: 'factory-other',
      );
      await db.database.execute('PRAGMA foreign_keys = ON');
      final repository = LocalBusinessRepository(
        db,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(foreignId),
        ),
      );
      await expectLater(
        repository.listProducts(),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'authorization_factory_mismatch',
          ),
        ),
      );
    });

    test('an inactive principal is rejected', () async {
      final inactiveId = await _seedPrincipal(
        db,
        id: 'principal-inactive',
        subject: 'inactive',
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.masterDataView],
        active: false,
      );
      final repository = LocalBusinessRepository(
        db,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(inactiveId),
        ),
      );
      await expectLater(
        repository.listProducts(),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'authorization_unknown_principal',
          ),
        ),
      );
    });
  });

  group('local identity and invitations', () {
    late LocalDatabase db;
    late EntitlementCrypto crypto;
    late FixedClock clock;
    late LocalActorHolder holder;
    late LocalIdentityService identity;
    late LocalAuthorizationService ownerAuth;

    setUp(() async {
      db = await _openDatabase('identity');
      ownerAuth = await seedLocalOwner(db);
      crypto = EntitlementCrypto(
        passwordIterations: 1000,
        packageIterations: 1000,
      );
      clock = FixedClock(DateTime.utc(2026, 3, 1));
      holder = LocalActorHolder();
      identity = LocalIdentityService(
        database: db,
        crypto: crypto,
        clock: clock,
        authorization: ownerAuth,
        holder: holder,
      );
    });

    test('a valid invitation can be redeemed exactly once', () async {
      final invitation = await identity.createInvitation(
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      expect(invitation.code, isNotNull);
      expect(
        invitation.expiresAt.difference(invitation.createdAt),
        const Duration(hours: 24),
      );
      final session = await identity.redeemInvitation(
        code: invitation.code!,
        subject: 'Worker One',
        password: 'worker-password-1',
      );
      expect(session.role, 'EMPLOYEE');
      expect(session.permissions, {LocalPermissions.inventoryRead});

      final stored = await db.database.query(
        'local_credentials',
        where: 'principal_id = ?',
        whereArgs: [session.principalId],
      );
      expect(stored, hasLength(1));
      expect(stored.single['hash'], isNot('worker-password-1'));

      final loggedIn = await identity.login(
        subject: 'worker one',
        password: 'worker-password-1',
      );
      expect(loggedIn.principalId, session.principalId);
      expect(holder.current?.principalId, session.principalId);

      await expectLater(
        identity.redeemInvitation(
          code: invitation.code!,
          subject: 'Worker Two',
          password: 'worker-password-2',
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'invitation_redeemed',
          ),
        ),
      );
    });

    test('an expired invitation is rejected', () async {
      final invitation = await identity.createInvitation(
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      clock.set(DateTime.utc(2026, 3, 2));
      await expectLater(
        identity.redeemInvitation(
          code: invitation.code!,
          subject: 'worker',
          password: 'worker-password-1',
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'invitation_expired',
          ),
        ),
      );
    });

    test('a revoked invitation is rejected', () async {
      final invitation = await identity.createInvitation(
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      await identity.revokeInvitation(invitation.id);
      final listed = await identity.invitations();
      expect(listed.single.status, 'REVOKED');
      await expectLater(
        identity.redeemInvitation(
          code: invitation.code!,
          subject: 'worker',
          password: 'worker-password-1',
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'invitation_revoked',
          ),
        ),
      );
    });

    test('permission escalation is rejected at invitation creation', () async {
      await expectLater(
        identity.createInvitation(
          role: 'EMPLOYEE',
          permissions: [LocalPermissions.ownerWildcard],
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'permission_not_assignable',
          ),
        ),
      );
      await expectLater(
        identity.createInvitation(
          role: 'EMPLOYEE',
          permissions: [LocalPermissions.identityManage],
        ),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'permission_not_assignable',
          ),
        ),
      );
      await expectLater(
        identity.createInvitation(role: 'ADMIN', permissions: const []),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'invalid_role',
          ),
        ),
      );
    });

    test('customer invitations are pinned to the published catalog', () async {
      final invitation = await identity.createInvitation(
        role: 'CUSTOMER',
        permissions: [
          LocalPermissions.financeView,
          LocalPermissions.ownerWildcard,
        ],
      );
      expect(invitation.permissions, LocalPermissions.customerAssignable);
      final session = await identity.redeemInvitation(
        code: invitation.code!,
        subject: 'customer one',
        password: 'customer-password-1',
      );
      expect(session.permissions, {LocalPermissions.catalogView});
    });

    test('an employee cannot create invitations', () async {
      final employeeId = await _seedPrincipal(
        db,
        id: 'principal-employee-inviter',
        subject: 'employee-inviter',
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      holder.update(_actor(employeeId));
      final employeeIdentity = LocalIdentityService(
        database: db,
        crypto: crypto,
        clock: clock,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(employeeId),
        ),
        holder: holder,
      );
      await expectLater(
        employeeIdentity.createInvitation(
          role: 'EMPLOYEE',
          permissions: [LocalPermissions.inventoryRead],
        ),
        throwsA(isA<LocalAuthorizationException>()),
      );
    });

    test('local login is throttled after five failures', () async {
      final invitation = await identity.createInvitation(
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      await identity.redeemInvitation(
        code: invitation.code!,
        subject: 'worker',
        password: 'worker-password-1',
      );
      for (var attempt = 0; attempt < 5; attempt++) {
        await expectLater(
          identity.login(subject: 'worker', password: 'wrong-password'),
          throwsA(
            isA<LocalIdentityException>().having(
              (error) => error.code,
              'code',
              'invalid_credentials',
            ),
          ),
        );
      }
      await expectLater(
        identity.login(subject: 'worker', password: 'worker-password-1'),
        throwsA(
          isA<LocalIdentityException>().having(
            (error) => error.code,
            'code',
            'login_throttled',
          ),
        ),
      );
      clock.advance(const Duration(minutes: 11));
      final session = await identity.login(
        subject: 'worker',
        password: 'worker-password-1',
      );
      expect(session.role, 'EMPLOYEE');
    });

    test('identity and backup errors have English and Arabic messages', () {
      for (final code in const [
        'invalid_role',
        'permissions_required',
        'permission_not_assignable',
        'factory_not_provisioned',
        'invitation_not_found',
        'invitation_expired',
        'invitation_revoked',
        'invitation_redeemed',
        'invalid_subject',
        'weak_password',
        'subject_taken',
        'login_throttled',
        'invalid_credentials',
      ]) {
        final key = 'identityError_$code';
        expect(enTranslations[key], isNotNull, reason: 'en $key');
        expect(arTranslations[key], isNotNull, reason: 'ar $key');
      }
      for (final code in const [
        'invalidFormat',
        'unsupportedVersion',
        'incompatibleSchema',
        'wrongFactory',
        'wrongFactoryConfirmation',
        'corrupt',
        'decryptFailed',
        'unsupportedTable',
        'weakPassphrase',
        'factoryNotProvisioned',
        'restoreFailed',
      ]) {
        final key = 'backupError_$code';
        expect(enTranslations[key], isNotNull, reason: 'en $key');
        expect(arTranslations[key], isNotNull, reason: 'ar $key');
      }
      for (final key in const [
        'authorizationDenied',
        'authorizationContextMissing',
        'authorizationPermissionDenied',
        'authorizationFactoryMismatch',
        'authorizationUnknownPrincipal',
      ]) {
        expect(enTranslations[key], isNotNull, reason: 'en $key');
        expect(arTranslations[key], isNotNull, reason: 'ar $key');
      }
    });
  });

  group('customer catalog isolation', () {
    late LocalDatabase db;
    late LocalAuthorizationService ownerAuth;

    setUp(() async {
      db = await _openDatabase('catalog');
      ownerAuth = await seedLocalOwner(db);
      await _seedCatalog(
        db,
        LocalBusinessRepository(db, authorization: ownerAuth),
      );
    });

    test('customers only see published, active, safe fields', () async {
      final customerId = await _seedPrincipal(
        db,
        id: 'principal-customer-catalog',
        subject: 'customer-catalog',
        role: 'CUSTOMER',
        permissions: LocalPermissions.customerAssignable,
      );
      final catalog = LocalCustomerCatalogRepository(
        db,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(customerId),
        ),
      );
      final items = await catalog.listPublishedProducts();
      expect(items, hasLength(1));
      expect(items.single.sku, 'PUB-1');
      expect(items.single.publishedPrice, '12.50');
      final keys = items.single.toJson().keys.toSet();
      expect(keys, {
        'productId',
        'sku',
        'name',
        'categoryName',
        'baseUnitCode',
        'baseUnitName',
        'imagePath',
        'publishedPrice',
      });
      for (final forbidden in const [
        'cost',
        'stock',
        'supplier',
        'description',
        'published',
      ]) {
        expect(keys, isNot(contains(forbidden)));
      }
    });

    test(
      'customers are rejected from unpublished internal projections',
      () async {
        final customerId = await _seedPrincipal(
          db,
          id: 'principal-customer-denied',
          subject: 'customer-denied',
          role: 'CUSTOMER',
          permissions: LocalPermissions.customerAssignable,
        );
        final auth = LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(customerId),
        );
        final repository = LocalBusinessRepository(db, authorization: auth);
        await expectLater(
          repository.listProducts(),
          throwsA(isA<LocalAuthorizationException>()),
        );
        await expectLater(
          repository.listCustomers(),
          throwsA(isA<LocalAuthorizationException>()),
        );
        await expectLater(
          LocalFinanceRepository(
            db,
            authorization: auth,
          ).calculateMonthlyProfit(year: 2026, month: 1),
          throwsA(isA<LocalAuthorizationException>()),
        );
        await expectLater(
          repository.inventorySummary(),
          throwsA(isA<LocalAuthorizationException>()),
        );
      },
    );
  });

  group('encrypted backup and restore', () {
    late LocalDatabase db;
    late EntitlementCrypto crypto;
    late FixedClock clock;
    late LocalAuthorizationService ownerAuth;
    late LocalBusinessRepository repository;
    late LocalBackupService backup;

    setUp(() async {
      db = await _openDatabase('backup');
      ownerAuth = await seedLocalOwner(db);
      crypto = EntitlementCrypto(
        passwordIterations: 1000,
        packageIterations: 1000,
      );
      clock = FixedClock(DateTime.utc(2026, 3, 1, 12));
      repository = LocalBusinessRepository(db, authorization: ownerAuth);
      backup = LocalBackupService(
        database: db,
        crypto: crypto,
        clock: clock,
        authorization: ownerAuth,
      );
      await _seedCatalog(db, repository);
      await repository.upsertCustomer(
        code: 'CUST-1',
        name: 'Original customer',
      );
    });

    test('backup is encrypted, versioned, and free of secrets', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final info = await backup.inspectBackup(text);
      expect(info.factoryId, 'factory-test');
      expect(info.formatVersion, LocalBackupService.formatVersion);
      expect(info.schemaVersion, LocalDatabase.schemaVersion);
      expect(text.contains(_backupPassphrase), isFalse);

      final header = jsonDecode(text) as Map<String, Object?>;
      final clear = await crypto.openPortableBackup(
        envelope: (header['payload']! as Map).cast<String, Object?>(),
        backupPassword: _backupPassphrase,
      );
      final payload = jsonDecode(utf8.decode(clear)) as Map<String, Object?>;
      final tables = (payload['tables']! as Map).keys.cast<String>().toSet();
      expect(tables, containsAll(['products', 'customers', 'factory_profile']));
      for (final secretTable in const [
        'local_credentials',
        'local_invitations',
        'local_login_attempts',
        'auth_sessions',
        'owner_accounts',
      ]) {
        expect(tables, isNot(contains(secretTable)));
        expect(text, isNot(contains(secretTable)));
      }
      expect(utf8.decode(clear), isNot(contains('password')));
      expect(utf8.decode(clear), isNot(contains('privateKey')));
    });

    test('backup manifest records sizes, checksum, and app version', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final header = jsonDecode(text) as Map<String, Object?>;
      expect(header['appVersion'], LocalBackupService.appVersion);
      expect(header['payloadBytes'], isA<int>());
      expect(header['ciphertextBytes'], isA<int>());
      expect(header['payloadSha256'], matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('manifest checksum mismatch is rejected before restoring', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final header = jsonDecode(text) as Map<String, Object?>;
      header['payloadSha256'] = '0' * 64;
      await expectLater(
        backup.restoreBackup(
          backupText: jsonEncode(header),
          backupPassword: _backupPassphrase,
        ),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'corrupt',
          ),
        ),
      );
      expect(await repository.listCustomers(), hasLength(1));
    });

    test('older backups without manifest metadata still restore', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final header = jsonDecode(text) as Map<String, Object?>;
      for (final key in const [
        'appVersion',
        'payloadBytes',
        'ciphertextBytes',
        'payloadSha256',
      ]) {
        header.remove(key);
      }
      await repository.upsertCustomer(code: 'CUST-2', name: 'After backup');
      await backup.restoreBackup(
        backupText: jsonEncode(header),
        backupPassword: _backupPassphrase,
      );
      expect(
        (await repository.listCustomers()).map((customer) => customer.name),
        contains('Original customer'),
      );
    });

    test(
      'successful restore replaces business data and keeps relations',
      () async {
        final text = await backup.createBackupWithPassword(
          backupPassword: _backupPassphrase,
        );
        await repository.upsertCustomer(
          code: 'CUST-2',
          name: 'Added after backup',
        );
        var customers = await repository.listCustomers();
        expect(customers.map((c) => c.name), contains('Added after backup'));

        await backup.restoreBackup(
          backupText: text,
          backupPassword: _backupPassphrase,
        );

        customers = await repository.listCustomers();
        expect(customers.map((c) => c.name), contains('Original customer'));
        expect(
          customers.map((c) => c.name),
          isNot(contains('Added after backup')),
        );
        final products = await repository.listProducts();
        expect(products, hasLength(3));
        final joined = await db.database.rawQuery(
          'SELECT p.sku, c.name AS category FROM products p '
          'JOIN product_categories c ON c.id = p.category_id',
        );
        expect(joined, hasLength(3));
        expect(joined.every((row) => row['category'] == 'Finished'), isTrue);
      },
    );

    test('a corrupt backup is rejected without modifying data', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final corrupted = '${text.substring(0, text.length - 12)}AAAAAAAAAAAA';
      await expectLater(
        backup.restoreBackup(
          backupText: corrupted,
          backupPassword: _backupPassphrase,
        ),
        throwsA(isA<LocalBackupException>()),
      );
      expect(await repository.listCustomers(), hasLength(1));
      expect(await repository.listProducts(), hasLength(3));
    });

    test('a wrong passphrase is rejected without modifying data', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      await expectLater(
        backup.restoreBackup(
          backupText: text,
          backupPassword: 'wrong-passphrase',
        ),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'decryptFailed',
          ),
        ),
      );
      expect(await repository.listCustomers(), hasLength(1));
    });

    test('an unsupported format version is rejected', () async {
      final text = await backup.createBackupWithPassword(
        backupPassword: _backupPassphrase,
      );
      final decoded = jsonDecode(text) as Map<String, Object?>;
      decoded['formatVersion'] = 99;
      final modified = jsonEncode(decoded);
      await expectLater(
        backup.inspectBackup(modified),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'unsupportedVersion',
          ),
        ),
      );
      await expectLater(
        backup.restoreBackup(
          backupText: modified,
          backupPassword: _backupPassphrase,
        ),
        throwsA(isA<LocalBackupException>()),
      );
    });

    test(
      'another factory backup is rejected unless explicitly confirmed',
      () async {
        final text = await backup.createBackupWithPassword(
          backupPassword: _backupPassphrase,
        );
        final otherDb = await _openDatabase('backup_other');
        await otherDb.database.insert('factory_profile', {
          'id': 1,
          'factory_id': 'factory-other',
          'factory_name': 'Other Factory',
          'address': '',
          'phone': '',
          'timezone': 'UTC',
          'updated_at': _now,
        });
        await otherDb.database.insert('local_principals', {
          'id': 'principal-owner-other',
          'factory_id': 'factory-other',
          'subject': 'other-owner',
          'role': 'OWNER',
          'active': 1,
          'created_at': _now,
        });
        await otherDb.database.insert('permission_grants', {
          'principal_id': 'principal-owner-other',
          'permission_code': LocalPermissions.ownerWildcard,
          'granted_by': 'principal-owner-other',
          'granted_at': _now,
        });
        final otherAuth = LocalAuthorizationService(
          otherDb,
          fallbackActor: () =>
              const ActorContext(principalId: 'principal-owner-other'),
        );
        final otherBackup = LocalBackupService(
          database: otherDb,
          crypto: crypto,
          clock: clock,
          authorization: otherAuth,
        );
        await expectLater(
          otherBackup.restoreBackup(
            backupText: text,
            backupPassword: _backupPassphrase,
          ),
          throwsA(
            isA<LocalBackupException>().having(
              (error) => error.code,
              'code',
              'wrongFactory',
            ),
          ),
        );
        expect(
          (await otherDb.database.query('factory_profile'))
              .single['factory_id'],
          'factory-other',
        );

        await otherBackup.restoreBackup(
          backupText: text,
          backupPassword: _backupPassphrase,
          allowFactoryMismatch: true,
          expectedFactoryId: 'factory-test',
        );
        expect(
          (await otherDb.database.query('factory_profile'))
              .single['factory_id'],
          'factory-test',
        );
      },
    );

    test('an interrupted restore rolls back and leaves data intact', () async {
      // A structurally valid envelope whose product row violates the category
      // foreign key: decryption succeeds, the transaction fails, and the
      // existing database must remain unchanged.
      final clear = utf8.encode(
        jsonEncode({
          'tables': {
            'products': [
              {
                'id': 'broken-product',
                'source_id': null,
                'sku': 'BROKEN',
                'name': 'Broken',
                'category_id': 'no-such-category',
                'base_unit_id': 'no-such-unit',
                'description': '',
                'active': 1,
                'published': 0,
                'published_price': null,
                'updated_at': _now,
              },
            ],
          },
        }),
      );
      final payload = await crypto.sealEnvelope(
        clear: clear,
        passphrase: _backupPassphrase,
      );
      final text = jsonEncode({
        'format': LocalBackupService.format,
        'formatVersion': LocalBackupService.formatVersion,
        'schemaVersion': LocalDatabase.schemaVersion,
        'factoryId': 'factory-test',
        'createdAt': _now,
        'payload': payload,
      });
      await expectLater(
        backup.restoreBackup(
          backupText: text,
          legacyPassphrase: _backupPassphrase,
        ),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'restoreFailed',
          ),
        ),
      );
      expect(await repository.listProducts(), hasLength(3));
      expect(await repository.listCustomers(), hasLength(1));
    });

    test(
      'restore clears local sign-in secrets excluded from the backup',
      () async {
        final holder = LocalActorHolder();
        final identity = LocalIdentityService(
          database: db,
          crypto: crypto,
          clock: clock,
          authorization: ownerAuth,
          holder: holder,
        );
        final invitation = await identity.createInvitation(
          role: 'EMPLOYEE',
          permissions: [LocalPermissions.inventoryRead],
        );
        final session = await identity.redeemInvitation(
          code: invitation.code!,
          subject: 'worker',
          password: 'worker-password-1',
        );
        final text = await backup.createBackupWithPassword(
          backupPassword: _backupPassphrase,
        );
        await backup.restoreBackup(
          backupText: text,
          backupPassword: _backupPassphrase,
        );
        expect(
          await db.database.query(
            'local_credentials',
            where: 'principal_id = ?',
            whereArgs: [session.principalId],
          ),
          isEmpty,
        );
      },
    );

    test('backup uses one canonical file name for the latest copy', () {
      expect(backup.backupFileName(), 'factory-backup.mfb');
      clock.advance(const Duration(seconds: 1));
      expect(backup.backupFileName(), 'factory-backup.mfb');
    });

    test('a caller without backup permission is rejected', () async {
      final employeeId = await _seedPrincipal(
        db,
        id: 'principal-employee-nobackup',
        subject: 'employee-nobackup',
        role: 'EMPLOYEE',
        permissions: [LocalPermissions.inventoryRead],
      );
      final restricted = LocalBackupService(
        database: db,
        crypto: crypto,
        clock: clock,
        authorization: LocalAuthorizationService(
          db,
          fallbackActor: () => _actor(employeeId),
        ),
      );
      await expectLater(
        restricted.createBackupWithPassword(backupPassword: _backupPassphrase),
        throwsA(isA<LocalAuthorizationException>()),
      );
    });
  });

}
