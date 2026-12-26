import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/account_repository.dart';
import 'package:paper_factory_mobile/data/local_business_repository.dart';
import 'package:paper_factory_mobile/data/local_customer_catalog_repository.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/factory_subscription_access.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_identity_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _employeePrincipalId = 'principal-employee-lock-test';
const _customerPrincipalId = 'principal-customer-lock-test';
const _accountId = 'owner-account-lock-test';

Future<void> _seedExtraPrincipal(
  LocalDatabase db, {
  required String id,
  required String role,
  required String permission,
}) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('local_principals', {
    'id': id,
    'factory_id': 'factory-test',
    'subject': '$id-subject',
    'role': role,
    'active': 1,
    'created_at': now,
  });
  await db.database.insert('permission_grants', {
    'principal_id': id,
    'permission_code': permission,
    'granted_by': kTestOwnerPrincipalId,
    'granted_at': now,
  });
}

Future<void> _seedOwnerAccount(
  LocalDatabase db, {
  required String endDate,
  String entitlementState = 'ACTIVE',
}) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('owner_accounts', {
    'account_id': _accountId,
    'factory_id': 'factory-test',
    'owner_name': 'Test Owner',
    'owner_email': 'owner@example.com',
    'factory_name': 'Test Factory',
    'subscription_start': '2026-01-01',
    'subscription_end': endDate,
    'entitlement_state': entitlementState,
    'entitlement_revision': 1,
    'last_entitlement_at': now,
    'last_verified_at': now,
    'credential_salt': 'salt',
    'credential_hash': 'hash',
    'credential_iterations': 1000,
    'provisioned_at': now,
    'updated_at': now,
  });
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late LocalDatabase db;
  late LocalAuthorizationService baseAuthorization;
  late LocalActorHolder holder;
  late FixedClock clock;
  late FactorySubscriptionAccess access;
  late LocalBusinessRepository repository;
  late LocalCustomerCatalogRepository catalog;
  late LocalAuthorizationService guarded;

  setUp(() async {
    final path =
        '${await getDatabasesPath()}${Platform.pathSeparator}'
        'subscription_lock_${DateTime.now().microsecondsSinceEpoch}.sqlite';
    db = LocalDatabase();
    await db.open(path: path);
    baseAuthorization = await seedLocalOwner(db);
    await _seedExtraPrincipal(
      db,
      id: _employeePrincipalId,
      role: 'EMPLOYEE',
      permission: 'production.view',
    );
    await _seedExtraPrincipal(
      db,
      id: _customerPrincipalId,
      role: 'CUSTOMER',
      permission: 'catalog.view',
    );

    holder = LocalActorHolder()
      ..update(const ActorContext(principalId: kTestOwnerPrincipalId));
    clock = FixedClock(DateTime.utc(2026, 2, 1, 12));
    access = FactorySubscriptionAccess(
      repository: AccountRepository(db),
      clock: clock,
      secretStore: InMemorySecretStore(),
    );
    guarded = LocalAuthorizationService(
      db,
      holder: holder,
      subscriptionLocked: access.isLocked,
    );
    repository = LocalBusinessRepository(db, authorization: guarded);
    catalog = LocalCustomerCatalogRepository(db, authorization: guarded);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> expectFactoryLocked() async {
    holder.update(const ActorContext(principalId: kTestOwnerPrincipalId));
    await expectLater(
      repository.listProducts(),
      throwsA(
        isA<LocalAuthorizationException>().having(
          (error) => error.code,
          'code',
          'subscription_locked',
        ),
      ),
    );

    holder.update(const ActorContext(principalId: _employeePrincipalId));
    await expectLater(
      repository.listProductionOrders(),
      throwsA(
        isA<LocalAuthorizationException>().having(
          (error) => error.code,
          'code',
          'subscription_locked',
        ),
      ),
    );
  }

  Future<void> expectFactoryAllowed() async {
    holder.update(const ActorContext(principalId: kTestOwnerPrincipalId));
    await repository.listProducts();

    holder.update(const ActorContext(principalId: _employeePrincipalId));
    await repository.listProductionOrders();
  }

  /// Customers have no factory subscription. Published catalog access must
  /// remain available in every factory subscription state.
  Future<void> expectCustomerAlwaysAllowed() async {
    holder.update(const ActorContext(principalId: _customerPrincipalId));
    await catalog.listPublishedProducts();
    final info = await catalog.factoryInfo();
    expect(info.name, 'Test Factory');
  }

  test(
    'expired subscription blocks owner and employee but not customers',
    () async {
      await _seedOwnerAccount(db, endDate: '2026-01-10');
      expect(await access.isLocked(), isTrue);
      await expectFactoryLocked();
      await expectCustomerAlwaysAllowed();
    },
  );

  test(
    'the inclusive three-day grace still allows owner and employee access',
    () async {
      await _seedOwnerAccount(db, endDate: '2026-01-10');
      clock.set(DateTime.utc(2026, 1, 13, 12));
      expect(await access.isLocked(), isFalse);
      await expectFactoryAllowed();
      await expectCustomerAlwaysAllowed();

      // One calendar day later the grace is over and the lock applies.
      clock.set(DateTime.utc(2026, 1, 14, 0));
      expect(await access.isLocked(), isTrue);
      await expectFactoryLocked();
      await expectCustomerAlwaysAllowed();
    },
  );

  test(
    'suspension overrides the grace window for owner and employee',
    () async {
      await _seedOwnerAccount(
        db,
        endDate: '2026-01-10',
        entitlementState: 'SUSPENDED',
      );
      clock.set(DateTime.utc(2026, 1, 11, 12));
      expect(await access.isLocked(), isTrue);
      await expectFactoryLocked();
      await expectCustomerAlwaysAllowed();
    },
  );

  test('a valid renewal restores factory access', () async {
    await _seedOwnerAccount(db, endDate: '2026-01-10');
    expect(await access.isLocked(), isTrue);
    await expectFactoryLocked();
    await expectCustomerAlwaysAllowed();

    await db.database.update(
      'owner_accounts',
      {
        'subscription_end': '2027-01-01',
        'entitlement_state': 'ACTIVE',
        'entitlement_revision': 2,
        'updated_at': DateTime.utc(2026, 2, 1).toIso8601String(),
      },
      where: 'account_id = ?',
      whereArgs: [_accountId],
    );

    expect(await access.isLocked(), isFalse);
    await expectFactoryAllowed();
    await expectCustomerAlwaysAllowed();
  });

  test(
    'employee gate fails closed when the device has no factory entitlement',
    () async {
      // No owner account is seeded here. An employee-only device cannot prove
      // that the factory subscription is active, so it must not assume access.
      expect(await access.currentState(), isNull);
      expect(await access.isLocked(), isFalse);
      expect(await access.isLockedForEmployee(), isTrue);

      // Customer public access is still independent and available.
      await expectCustomerAlwaysAllowed();
    },
  );

  test(
    'backup creation is blocked at the service boundary while locked',
    () async {
      await _seedOwnerAccount(db, endDate: '2026-01-10');
      final backup = LocalBackupService(
        database: db,
        crypto: EntitlementCrypto(
          passwordIterations: 100,
          packageIterations: 100,
        ),
        clock: clock,
        authorization: guarded,
      );

      await expectLater(
        backup.createBackupWithPassword(
          backupPassword: 'correct-horse-battery',
        ),
        throwsA(
          isA<LocalAuthorizationException>().having(
            (error) => error.code,
            'code',
            'subscription_locked',
          ),
        ),
      );
    },
  );

  test('invitation redemption is blocked while locked', () async {
    await _seedOwnerAccount(db, endDate: '2026-01-10');
    final identity = LocalIdentityService(
      database: db,
      crypto: EntitlementCrypto(
        passwordIterations: 100,
        packageIterations: 100,
      ),
      clock: clock,
      authorization: guarded,
      holder: holder,
    );

    await expectLater(
      identity.redeemInvitation(
        code: 'any-code',
        subject: 'new-user',
        password: 'password-123',
      ),
      throwsA(
        isA<LocalAuthorizationException>().having(
          (error) => error.code,
          'code',
          'subscription_locked',
        ),
      ),
    );
  });

  test(
    'an unguarded authorization service keeps the legacy behavior',
    () async {
      // Existing tests and non-production harnesses construct the service
      // without the lock callback; the optional enforcement must not change
      // them.
      await _seedOwnerAccount(db, endDate: '2026-01-10');
      final legacy = LocalBusinessRepository(
        db,
        authorization: baseAuthorization,
      );
      expect(await legacy.listProducts(), isA<List>());
    },
  );
}
