import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/owner_account_service.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LocalDatabase database;
  late OwnerAccountService service;
  late EntitlementCrypto crypto;

  setUp(() async {
    crypto = EntitlementCrypto(passwordIterations: 100, packageIterations: 100);
    database = LocalDatabase(factory: databaseFactoryFfi);
    await database.open(path: inMemoryDatabasePath);
    service = OwnerAccountService(
      database: database,
      secretStore: InMemorySecretStore(),
      crypto: crypto,
      clock: FixedClock(DateTime.utc(2026, 12, 18, 12)),
    );
  });

  tearDown(() async => database.close());

  Future<dynamic> bootstrap({
    String name = 'Owner Name',
    String email = 'owner@example.com',
    String password = 'password123',
    int factoryId = 7,
    String factoryUsername = 'factory-one',
    DateTime? start,
    DateTime? end,
  }) {
    return service.bootstrapOwner(
      ownerName: name,
      email: email,
      password: password,
      factoryAccountId: factoryId,
      factoryUsername: factoryUsername,
      subscriptionStart: start ?? DateTime.utc(2026, 12, 1),
      subscriptionEnd: end ?? DateTime.utc(2026, 12, 31),
    );
  }

  test('successful bootstrap persists exactly one consistent Owner',
      () async {
    final session = await bootstrap();

    expect(session.ownerEmail, 'owner@example.com');
    final db = database.database;
    final owners = await db.query('owner_accounts');
    expect(owners, hasLength(1));
    expect(owners.single['credential_hash'], isNot('password123'));
    expect(owners.single['factory_id'], 'factory-7');
    expect(await db.query('local_principals'), hasLength(1));
    expect(await db.query('permission_grants'), hasLength(2));
    expect((await db.query('factory_profile')).single['factory_id'], 'factory-7');
    expect(
      await db.query('audit_events', where: "action = 'OWNER_BOOTSTRAPPED'"),
      hasLength(1),
    );

    final login = await service.loginOffline(
      email: 'owner@example.com',
      password: 'password123',
    );
    expect(login.ownerEmail, 'owner@example.com');
    await expectLater(
      service.loginOffline(email: 'owner@example.com', password: 'wrong-pass'),
      throwsA(isA<Exception>()),
    );
  });

  test('a second bootstrap is rejected and never overwrites the Owner',
      () async {
    await bootstrap();
    final before = (await database.database.query('owner_accounts')).single;

    await expectLater(
      bootstrap(name: 'Other Owner', email: 'other@example.com'),
      throwsA(isA<OwnerAccountException>()),
    );

    final after = (await database.database.query('owner_accounts')).single;
    expect(after['account_id'], before['account_id']);
    expect(after['owner_email'], 'owner@example.com');
  });

  test('concurrent bootstraps create exactly one Owner', () async {
    final results = await Future.wait([
      bootstrap(email: 'a@example.com').then((_) => 'ok').catchError((_) => 'error'),
      bootstrap(email: 'b@example.com').then((_) => 'ok').catchError((_) => 'error'),
    ]);

    expect(results.where((r) => r == 'ok').length, 1);
    expect(await database.database.query('owner_accounts'), hasLength(1));
  });

  test('invalid name, email and password are rejected', () async {
    await expectLater(
      bootstrap(name: '   '),
      throwsA(isA<OwnerAccountException>()),
    );
    await expectLater(
      bootstrap(email: 'not-an-email'),
      throwsA(isA<OwnerAccountException>()),
    );
    await expectLater(
      bootstrap(password: 'short'),
      throwsA(isA<OwnerAccountException>()),
    );
    expect(await database.database.query('owner_accounts'), isEmpty);
  });

  test('an expired subscription cannot bootstrap an Owner', () async {
    await expectLater(
      bootstrap(
        start: DateTime.utc(2026, 1, 1),
        end: DateTime.utc(2026, 2, 1),
      ),
      throwsA(isA<OwnerAccountException>()),
    );
    expect(await database.database.query('owner_accounts'), isEmpty);
  });

  test('a conflicting factory profile leaves no Owner behind', () async {
    await database.database.insert('factory_profile', {
      'id': 1,
      'factory_id': 'factory-other',
      'factory_name': 'Other',
      'address': '',
      'phone': '',
      'timezone': 'UTC',
      'updated_at': DateTime.utc(2026, 12, 1).toIso8601String(),
    });

    await expectLater(
      bootstrap(),
      throwsA(isA<OwnerAccountException>()),
    );
    expect(await database.database.query('owner_accounts'), isEmpty);
    expect(await database.database.query('local_principals'), isEmpty);
    expect(await database.database.query('permission_grants'), isEmpty);
  });
}
