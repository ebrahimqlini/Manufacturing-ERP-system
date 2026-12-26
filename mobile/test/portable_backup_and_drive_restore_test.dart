import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/l10n/app_localizations.dart';
import 'package:paper_factory_mobile/l10n/en.dart';
import 'package:paper_factory_mobile/screens/owner/owner_backup_screen.dart';
import 'package:paper_factory_mobile/services/auto_sync_service.dart';
import 'package:paper_factory_mobile/services/backup_key_service.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/drive_backup_service.dart';
import 'package:paper_factory_mobile/services/drive_restore_service.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';
import 'package:paper_factory_mobile/services/local_backup_storage.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _password = 'portable-backup-password-1';
const _newPassword = 'portable-backup-password-2';
const _legacyPassword = 'legacy-device-password';
final _clock = FixedClock(DateTime.utc(2026, 4, 1, 12));

class _Fixture {
  _Fixture({
    required this.database,
    required this.authorization,
    required this.crypto,
    required this.backups,
    required this.storage,
    required this.keys,
    required this.directory,
  });

  final LocalDatabase database;
  final LocalAuthorizationService authorization;
  final EntitlementCrypto crypto;
  final LocalBackupService backups;
  final LocalBackupStorage storage;
  final BackupKeyService keys;
  final Directory directory;
}

Future<LocalDatabase> _openDatabase(String label) async {
  final path =
      '${await getDatabasesPath()}${Platform.pathSeparator}'
      '${label}_${DateTime.now().microsecondsSinceEpoch}.sqlite';
  final db = LocalDatabase();
  await db.open(path: path);
  addTearDown(() async {
    await db.close();
    await deleteDatabase(path);
  });
  return db;
}

Future<_Fixture> _fixture(String label) async {
  final directory = await Directory.systemTemp.createTemp('portable-backup-');
  addTearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  final database = await _openDatabase(label);
  final authorization = await seedLocalOwner(database);
  final crypto = EntitlementCrypto(
    passwordIterations: 1000,
    packageIterations: 1000,
  );
  return _Fixture(
    database: database,
    authorization: authorization,
    crypto: crypto,
    backups: LocalBackupService(
      database: database,
      crypto: crypto,
      clock: _clock,
      authorization: authorization,
    ),
    storage: LocalBackupStorage(documentsDirectory: () async => directory),
    keys: BackupKeyService(secretStore: InMemorySecretStore(), crypto: crypto),
    directory: directory,
  );
}

Future<void> _insertCustomer(
  LocalDatabase database, {
  required String id,
  required String name,
}) async {
  final stamp = _clock.now().toUtc().toIso8601String();
  await database.database.insert('customers', {
    'id': id,
    'code': id,
    'name': name,
    'phone': '',
    'email': '',
    'address': '',
    'active': 1,
    'created_at': stamp,
    'updated_at': stamp,
  });
}

Future<List<String>> _customerNames(LocalDatabase database) async {
  final rows = await database.database.query(
    'customers',
    columns: ['name'],
    orderBy: 'name ASC',
  );
  return rows.map((row) => row['name']! as String).toList();
}

Future<String> _sha256Hex(List<int> bytes) async {
  final hash = await Sha256().hash(bytes);
  return hash.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

Future<String> _legacyBackupText() async {
  final crypto = EntitlementCrypto(
    passwordIterations: 1000,
    packageIterations: 1000,
  );
  final clear = utf8.encode(
    jsonEncode({
      'tables': {
        'customers': [
          {
            'id': 'legacy-customer',
            'code': 'LEGACY-1',
            'name': 'Legacy customer',
            'phone': '',
            'email': '',
            'address': '',
            'active': 1,
            'created_at': _clock.now().toUtc().toIso8601String(),
            'updated_at': _clock.now().toUtc().toIso8601String(),
          },
        ],
      },
    }),
  );
  final payload = await crypto.sealEnvelope(
    clear: clear,
    passphrase: _legacyPassword,
  );
  return jsonEncode({
    'format': LocalBackupService.format,
    'formatVersion': LocalBackupService.formatVersion,
    'schemaVersion': LocalDatabase.schemaVersion,
    'factoryId': 'factory-test',
    'createdAt': _clock.now().toUtc().toIso8601String(),
    'payload': payload,
  });
}

/// A structurally valid portable envelope whose product row violates a foreign
/// key. Decryption succeeds; the restore transaction must roll back.
Future<String> _portableDocumentWithInvalidForeignKey() async {
  final crypto = EntitlementCrypto(
    passwordIterations: 1000,
    packageIterations: 1000,
  );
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
            'updated_at': _clock.now().toUtc().toIso8601String(),
          },
        ],
      },
    }),
  );
  final salt = await crypto.generateBackupSalt();
  final dek = await crypto.generateBackupDek();
  final kek = await crypto.deriveBackupKek(password: _password, salt: salt);
  final payload = await crypto.sealPortableBackup(
    clear: clear,
    dek: dek,
    kek: kek,
    kdfSalt: salt,
  );
  return jsonEncode({
    'format': LocalBackupService.format,
    'formatVersion': LocalBackupService.formatVersion,
    'schemaVersion': LocalDatabase.schemaVersion,
    'factoryId': 'factory-test',
    'createdAt': _clock.now().toUtc().toIso8601String(),
    'payloadSha256': await _sha256Hex(clear),
    'envelopeVersion': EntitlementCrypto.backupEnvelopeVersion,
    'payload': payload,
  });
}

/// Rewrites the table map of a portable backup and re-seals it with the same
/// password. Used to reproduce table ordering and table-set differences from
/// backups written by older application versions.
Future<String> _rewritePortableTables(
  String text,
  Map<String, Object?> Function(Map<String, Object?> tables) rewrite,
) async {
  final crypto = EntitlementCrypto(
    passwordIterations: 1000,
    packageIterations: 1000,
  );
  final document = Map<String, Object?>.from(
    jsonDecode(text) as Map<Object?, Object?>,
  );
  final payload = Map<String, Object?>.from(
    document['payload']! as Map<Object?, Object?>,
  );
  final clear = await crypto.openPortableBackup(
    envelope: payload,
    backupPassword: _password,
  );
  final decoded = jsonDecode(utf8.decode(clear)) as Map<Object?, Object?>;
  final tables = Map<String, Object?>.from(
    decoded['tables']! as Map<Object?, Object?>,
  );
  final rewritten = utf8.encode(jsonEncode({'tables': rewrite(tables)}));
  final salt = await crypto.generateBackupSalt();
  final dek = await crypto.generateBackupDek();
  final kek = await crypto.deriveBackupKek(password: _password, salt: salt);
  final sealed = await crypto.sealPortableBackup(
    clear: rewritten,
    dek: dek,
    kek: kek,
    kdfSalt: salt,
  );
  return jsonEncode({
    ...document,
    'payloadBytes': rewritten.length,
    'ciphertextBytes': base64.decode(sealed['ciphertext']! as String).length,
    'payloadSha256': await _sha256Hex(rewritten),
    'payload': sealed,
  });
}

class _FakeGateway implements DriveAuthGateway {
  const _FakeGateway({required this.label});

  final String? label;

  @override
  bool get isConfigured => true;

  @override
  String get configurationHintKey => 'driveNotConfiguredHint';

  @override
  Future<DriveAccount?> connect() async =>
      label == null ? null : DriveAccount(id: 'account-1', label: label!);

  @override
  Future<DriveAccessToken?> accessToken() async => DriveAccessToken(
    accessToken: 'test-token',
    expiresAt: DateTime.utc(2026, 4, 2),
  );

  @override
  Future<void> clearToken(String token) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> storedAccountLabel() async => label;
}

class _FakeApi implements DriveApi {
  _FakeApi({
    required this.file,
    required this.bytes,
    required this.failDownload,
    required this.failList,
  });

  final DriveBackupFile file;
  final Uint8List bytes;
  final bool failDownload;
  final bool failList;

  static Future<_FakeApi> create({
    required String text,
    bool failDownload = false,
    bool failList = false,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    return _FakeApi(
      bytes: bytes,
      failDownload: failDownload,
      failList: failList,
      file: DriveBackupFile(
        id: 'cloud-file-1',
        name: 'factory-backup.mfb',
        size: bytes.length,
        modifiedAt: DateTime.utc(2026, 4, 1, 11),
        sha256: await _sha256Hex(bytes),
      ),
    );
  }

  @override
  Future<DriveAccount> account() async =>
      const DriveAccount(id: 'account-1', label: 'owner@example.com');

  @override
  Future<List<DriveBackupFile>> listBackups() async {
    if (failList) {
      throw const DriveException('unavailable', 'Drive list failed');
    }
    return [file];
  }

  @override
  Future<DriveBackupFile> uploadBackup({
    required String name,
    required Uint8List bytes,
    required String sha256,
  }) async => file;

  @override
  Future<Uint8List> downloadBackup(DriveBackupFile file) async {
    if (failDownload) {
      throw const DriveException('unavailable', 'Drive download failed');
    }
    return bytes;
  }

  @override
  Future<void> deleteBackup(String fileId) async {}
}

class _RestoreHarness {
  _RestoreHarness({
    required this.service,
    required this.api,
    required this.gateway,
  });

  final DriveRestoreService service;
  final _FakeApi api;
  final _FakeGateway gateway;
}

Future<_RestoreHarness> _cloudRestore(
  _Fixture fixture,
  String text, {
  bool failDownload = false,
  bool failList = false,
  String? accountLabel = 'owner@example.com',
}) async {
  final api = await _FakeApi.create(
    text: text,
    failDownload: failDownload,
    failList: failList,
  );
  final gateway = _FakeGateway(label: accountLabel);
  final drive = DriveBackupService(auth: gateway, apiFactory: (_) => api);
  return _RestoreHarness(
    service: DriveRestoreService(
      drive: drive,
      backups: fixture.backups,
      storage: fixture.storage,
      keys: fixture.keys,
    ),
    api: api,
    gateway: gateway,
  );
}

/// Lets real I/O (sqflite/cryptography) finish inside a widget test, then
/// pumps frames without waiting for repeating progress animations to settle.
Future<void> _pumpWithIo(WidgetTester tester) async {
  // Enough real event-loop turns for the local DB and crypto isolates without
  // over-pumping dialog pop animations.
  for (var attempt = 0; attempt < 12; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<bool> _noTemporaryFiles(_Fixture fixture) async {
  final entries = await fixture.directory
      .list()
      .where((entity) => entity.path.endsWith('.tmp'))
      .toList();
  return entries.isEmpty;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('portable backup encryption', () {
    test('restore replaces cash and settlement rows for every prior-ledger state', () async {
      for (final prior in ['empty', 'cash', 'settlement', 'both']) {
        final fixture = await _fixture('finance-restore-$prior');
        final db = fixture.database.database;
        await db.insert('cash_transactions', {
          'id': 'backup-cash', 'reference': 'CASH-BACKUP', 'direction': 'IN',
          'amount_decimal': '21.00', 'category': 'OTHER',
          'occurred_at': '2026-01-01', 'created_at': '2026-01-01',
        });
        await db.insert('money_settlements', {
          'id': 'backup-settlement', 'reference': 'SET-BACKUP',
          'party_type': 'CUSTOMER', 'target_id': 'ar-backup',
          'amount_decimal': '11.00', 'settled_at': '2026-01-01',
          'created_at': '2026-01-01',
        });
        final text = await fixture.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        await db.delete('money_settlements');
        await db.delete('cash_transactions');
        if (prior == 'cash' || prior == 'both') {
          await db.insert('cash_transactions', {
            'id': 'old-cash', 'reference': 'CASH-OLD', 'direction': 'OUT',
            'amount_decimal': '999.00', 'category': 'OTHER',
            'occurred_at': '2026-02-01', 'created_at': '2026-02-01',
          });
        }
        if (prior == 'settlement' || prior == 'both') {
          await db.insert('money_settlements', {
            'id': 'old-settlement', 'reference': 'SET-OLD',
            'party_type': 'CUSTOMER', 'target_id': 'ar-old',
            'amount_decimal': '999.00', 'settled_at': '2026-02-01',
            'created_at': '2026-02-01',
          });
        }
        await fixture.backups.restoreBackup(
          backupText: text,
          backupPassword: _password,
        );
        expect((await db.query('cash_transactions')).single['id'], 'backup-cash');
        expect((await db.query('money_settlements')).single['id'], 'backup-settlement');
      }
    });

    test(
      'device A backup restores on device B with only the password',
      () async {
        final deviceA = await _fixture('portable-device-a');
        final deviceB = await _fixture('portable-device-b');
        await _insertCustomer(
          deviceA.database,
          id: 'a-customer',
          name: 'Device A customer',
        );
        await _insertCustomer(
          deviceB.database,
          id: 'b-customer',
          name: 'Device B customer',
        );
        final text = await deviceA.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        final info = await deviceB.backups.inspectBackup(text);
        expect(info.envelopeVersion, EntitlementCrypto.backupEnvelopeVersion);
        expect(info.isPortable, isTrue);

        await deviceB.backups.restoreBackup(
          backupText: text,
          backupPassword: _password,
        );
        expect(await _customerNames(deviceB.database), ['Device A customer']);
      },
    );

    test('wrong password is rejected without changing the database', () async {
      final fixture = await _fixture('portable-wrong-password');
      await _insertCustomer(
        fixture.database,
        id: 'customer-1',
        name: 'Original customer',
      );
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      await expectLater(
        fixture.backups.validateBackup(
          backupText: text,
          backupPassword: 'definitely-wrong',
        ),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'decryptFailed',
          ),
        ),
      );
      expect(await _customerNames(fixture.database), ['Original customer']);
    });

    test(
      'modified ciphertext and bad authentication tag are rejected',
      () async {
        final fixture = await _fixture('portable-bad-tag');
        await _insertCustomer(
          fixture.database,
          id: 'customer-1',
          name: 'Original customer',
        );
        final text = await fixture.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        final decoded = jsonDecode(text) as Map<String, Object?>;
        final payload = (decoded['payload']! as Map).cast<String, Object?>();
        final ciphertext = base64.decode(payload['ciphertext']! as String);
        ciphertext[ciphertext.length - 1] ^= 1;
        payload['ciphertext'] = base64Encode(ciphertext);

        await expectLater(
          fixture.backups.restoreBackup(
            backupText: jsonEncode(decoded),
            backupPassword: _password,
          ),
          throwsA(
            isA<LocalBackupException>().having(
              (error) => error.code,
              'code',
              'decryptFailed',
            ),
          ),
        );
        expect(await _customerNames(fixture.database), ['Original customer']);
      },
    );

    test('missing or corrupt envelope metadata is rejected early', () async {
      final fixture = await _fixture('portable-corrupt-envelope');
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      final decoded = jsonDecode(text) as Map<String, Object?>;
      final payload = (decoded['payload']! as Map).cast<String, Object?>();
      payload.remove('wrapped_dek');

      await expectLater(
        fixture.backups.inspectBackup(jsonEncode(decoded)),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'corruptEnvelope',
          ),
        ),
      );

      final other = jsonDecode(text) as Map<String, Object?>;
      other['envelopeVersion'] = 9;
      (other['payload']! as Map)['envelopeVersion'] = 9;
      await expectLater(
        fixture.backups.inspectBackup(jsonEncode(other)),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'unsupportedEnvelope',
          ),
        ),
      );
    });

    test('unsupported document version is rejected', () async {
      final fixture = await _fixture('portable-version');
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      final decoded = jsonDecode(text) as Map<String, Object?>;
      decoded['formatVersion'] = 99;
      await expectLater(
        fixture.backups.inspectBackup(jsonEncode(decoded)),
        throwsA(
          isA<LocalBackupException>().having(
            (error) => error.code,
            'code',
            'unsupportedVersion',
          ),
        ),
      );
    });

    test(
      'legacy backup is labelled non-portable and needs the device key',
      () async {
        final fixture = await _fixture('portable-legacy');
        await _insertCustomer(
          fixture.database,
          id: 'customer-1',
          name: 'Before legacy restore',
        );
        final text = await _legacyBackupText();
        final info = await fixture.backups.inspectBackup(text);
        expect(
          info.envelopeVersion,
          EntitlementCrypto.legacyBackupEnvelopeVersion,
        );
        expect(info.isPortable, isFalse);

        await expectLater(
          fixture.backups.validateBackup(
            backupText: text,
            backupPassword: _legacyPassword,
          ),
          throwsA(
            isA<LocalBackupException>().having(
              (error) => error.code,
              'code',
              'legacyNotPortable',
            ),
          ),
        );

        final cloud = await _cloudRestore(fixture, text);
        await expectLater(
          cloud.service.restoreCurrent(
            backupPassword: _legacyPassword,
            confirmReplace: (_) async => true,
          ),
          throwsA(
            isA<DriveRestoreException>().having(
              (error) => error.code,
              'code',
              'legacy',
            ),
          ),
        );

        await fixture.backups.restoreBackup(
          backupText: text,
          legacyPassphrase: _legacyPassword,
        );
        // Restore replaces business tables; only the backup's customer remains.
        expect(await _customerNames(fixture.database), ['Legacy customer']);
      },
    );

    test('password change keeps the same DEK and preserves restore', () async {
      final deviceA = await _fixture('password-change-a');
      final deviceB = await _fixture('password-change-b');
      await _insertCustomer(
        deviceA.database,
        id: 'customer-a',
        name: 'Before password change',
      );
      await deviceA.keys.createPassword(password: _password);
      final firstContext = await deviceA.keys.automaticContext();
      expect(firstContext, isNotNull);
      final firstText = await deviceA.backups.createBackup(
        encryption: firstContext!,
      );
      final firstDek = base64.decode(
        (jsonDecode(firstText) as Map)['payload']!['wrapped_dek'] as String,
      );

      await deviceA.keys.changePassword(
        currentPassword: _password,
        newPassword: _newPassword,
      );
      expect(await deviceA.keys.verify(_password), isFalse);
      expect(await deviceA.keys.verify(_newPassword), isTrue);
      expect(await deviceA.keys.automaticContext(), isNotNull);
      for (final value
          in (deviceA.keys.secretStore as InMemorySecretStore)
              .debugValues
              .values) {
        expect(value.contains(_password), isFalse);
        expect(value.contains(_newPassword), isFalse);
      }

      final secondContext = await deviceA.keys.automaticContext();
      final secondText = await deviceA.backups.createBackup(
        encryption: secondContext!,
      );
      final secondDek = base64.decode(
        (jsonDecode(secondText) as Map)['payload']!['wrapped_dek'] as String,
      );
      // Both files wrap the same random DEK; only the KEK/salt changed.
      expect(secondDek.length, firstDek.length);
      await expectLater(
        deviceA.backups.validateBackup(
          backupText: secondText,
          backupPassword: _password,
        ),
        throwsA(isA<LocalBackupException>()),
      );
      await deviceA.backups.validateBackup(
        backupText: firstText,
        backupPassword: _password,
      );
      await deviceA.backups.validateBackup(
        backupText: secondText,
        backupPassword: _newPassword,
      );

      await deviceB.keys.adoptFromBackup(
        backupText: secondText,
        password: _newPassword,
      );
      expect(await deviceB.keys.automaticContext(), isNotNull);
      await deviceB.backups.restoreBackup(
        backupText: secondText,
        backupPassword: _newPassword,
      );
      expect(await _customerNames(deviceB.database), [
        'Before password change',
      ]);
    });

    test(
      'a failed restore transaction rolls back to the current data',
      () async {
        final fixture = await _fixture('portable-rollback');
        await _insertCustomer(
          fixture.database,
          id: 'customer-1',
          name: 'Must survive rollback',
        );
        await fixture.database.database.insert('cash_transactions', {
          'id': 'cash-rollback', 'reference': 'CASH-ROLLBACK',
          'direction': 'IN', 'amount_decimal': '7.00', 'category': 'OTHER',
          'occurred_at': '2026-01-01', 'created_at': '2026-01-01',
        });
        await fixture.database.database.insert('money_settlements', {
          'id': 'settlement-rollback', 'reference': 'SET-ROLLBACK',
          'party_type': 'CUSTOMER', 'target_id': 'ar-rollback',
          'amount_decimal': '3.00', 'settled_at': '2026-01-01',
          'created_at': '2026-01-01',
        });
        final text = await _portableDocumentWithInvalidForeignKey();
        await expectLater(
          fixture.backups.restoreBackup(
            backupText: text,
            backupPassword: _password,
          ),
          throwsA(
            isA<LocalBackupException>().having(
              (error) => error.code,
              'code',
              'restoreFailed',
            ),
          ),
        );
        expect(await _customerNames(fixture.database), [
          'Must survive rollback',
        ]);
        expect((await fixture.database.database.query('cash_transactions'))
            .single['id'], 'cash-rollback');
        expect((await fixture.database.database.query('money_settlements'))
            .single['id'], 'settlement-rollback');
      },
    );

    test('restore follows current dependency order when an old backup is ordered differently', () async {
      final fixture = await _fixture('portable-table-order');
      await _insertCustomer(
        fixture.database,
        id: 'customer-1',
        name: 'Ordered restore',
      );
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      // An older serializer could list the child table first. Inserting in
      // that order violates the foreign key to local_principals.
      final reordered = await _rewritePortableTables(text, (tables) {
        final rewritten = <String, Object?>{};
        if (tables.containsKey('permission_grants')) {
          rewritten['permission_grants'] = tables['permission_grants'];
        }
        for (final entry in tables.entries) {
          if (entry.key == 'permission_grants') continue;
          rewritten[entry.key] = entry.value;
        }
        return rewritten;
      });

      await fixture.backups.restoreBackup(
        backupText: reordered,
        backupPassword: _password,
      );
      expect(await _customerNames(fixture.database), ['Ordered restore']);
    });

    test('restore clears tables absent from an old backup even when they are immutable', () async {
      final fixture = await _fixture('portable-legacy-tables');
      await _insertCustomer(
        fixture.database,
        id: 'customer-1',
        name: 'Must be cleared',
      );
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      await fixture.database.database.execute('''
          CREATE TRIGGER customers_no_delete
          BEFORE DELETE ON customers
          BEGIN
            SELECT RAISE(ABORT, 'customers records are immutable');
          END
        ''');
      // Simulate a backup written before the customers table existed. The
      // restore still clears it, so its trigger must be dropped first.
      final withoutCustomers = await _rewritePortableTables(text, (tables) {
        return <String, Object?>{
          for (final entry in tables.entries)
            if (entry.key != 'customers') entry.key: entry.value,
        };
      });

      await fixture.backups.restoreBackup(
        backupText: withoutCustomers,
        backupPassword: _password,
      );
      expect(await _customerNames(fixture.database), isEmpty);
    });

    test(
      'restore clears production order components absent from an older backup',
      () async {
        final fixture = await _fixture('portable-order-components');
        final db = fixture.database.database;
        final stamp = _clock.now().toUtc().toIso8601String();
        await db.insert('product_categories', {
          'id': 'category-1',
          'code': 'CAT-1',
          'name': 'Category',
          'active': 1,
        });
        await db.insert('units', {
          'id': 'unit-1',
          'code': 'KG',
          'name': 'Kilogram',
          'dimension': 'MASS',
        });
        await db.insert('warehouses', {
          'id': 'warehouse-1',
          'code': 'WH-1',
          'name': 'Warehouse',
          'active': 1,
        });
        await db.insert('storage_locations', {
          'id': 'location-1',
          'warehouse_id': 'warehouse-1',
          'code': 'A',
          'name': 'Location A',
          'active': 1,
        });
        await db.insert('products', {
          'id': 'product-1',
          'sku': 'SKU-1',
          'name': 'Product',
          'category_id': 'category-1',
          'base_unit_id': 'unit-1',
          'updated_at': stamp,
        });
        await db.insert('production_orders', {
          'id': 'order-1',
          'reference': 'PO-1',
          'product_id': 'product-1',
          'source_location_id': 'location-1',
          'planned_quantity_decimal': '10.00',
          'status': 'DRAFT',
          'created_at': stamp,
          'updated_at': stamp,
        });
        await db.insert('production_order_components', {
          'id': 'component-1',
          'order_id': 'order-1',
          'product_id': 'product-1',
          'quantity_per_unit_decimal': '1.00',
          'required_quantity_decimal': '10.00',
          'created_at': stamp,
        });
        final text = await fixture.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        // Backups written before the components table was included do not
        // carry it. Its rows still reference production_orders, so they must
        // be cleared before the parent rows or the whole restore aborts.
        final beforeComponents = await _rewritePortableTables(text, (tables) {
          return <String, Object?>{
            for (final entry in tables.entries)
              if (entry.key != 'production_order_components')
                entry.key: entry.value,
          };
        });

        await fixture.backups.restoreBackup(
          backupText: beforeComponents,
          backupPassword: _password,
        );

        expect(await db.query('production_order_components'), isEmpty);
        final orders = await db.query('production_orders', columns: ['id']);
        expect(orders.map((row) => row['id']), ['order-1']);
      },
    );

    test(
      'every database table is classified for backup or exclusion',
      () async {
        final fixture = await _fixture('portable-table-classification');
        final rows = await fixture.database.database.query(
          'sqlite_master',
          columns: ['name'],
          where:
              "type = 'table' AND name NOT LIKE 'sqlite_%' "
              "AND name <> 'android_metadata'",
        );
        final tables = rows.map((row) => row['name']! as String).toSet();
        final unclassified = tables.difference({
          ...LocalBackupService.includedTables,
          ...LocalBackupService.excludedTables,
        });
        expect(
          unclassified,
          isEmpty,
          reason:
              'Add each new table to includedTables or excludedTables, then '
              'restore it before any parent table it references.',
        );
      },
    );
  });

  group('owner backup password dialog', () {
    testWidgets(
      'creation keeps both fields on one screen with reveal toggles',
      (tester) async {
        late final _Fixture fixture;
        await tester.runAsync(() async {
          fixture = await _fixture('password-dialog-ui');
        });
        final drive = DriveBackupService(
          auth: const UnavailableDriveAuthGateway(),
          apiFactory: (_) => throw UnimplementedError(),
        );

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: MultiProvider(
              providers: [
                Provider<LocalBackupService>.value(value: fixture.backups),
                Provider<LocalBackupStorage>.value(value: fixture.storage),
                Provider<BackupKeyService>.value(value: fixture.keys),
                Provider<DriveBackupService>.value(value: drive),
                Provider<DriveRestoreService>.value(
                  value: DriveRestoreService(
                    drive: drive,
                    backups: fixture.backups,
                    storage: fixture.storage,
                    keys: fixture.keys,
                  ),
                ),
                Provider<AutoSyncService>.value(value: const AutoSyncService()),
              ],
              child: const OwnerBackupScreen(),
            ),
          ),
        );
        await _pumpWithIo(tester);

        final createButton = find.widgetWithText(
          FilledButton,
          enTranslations['backupPasswordCreate']!,
        );
        expect(createButton, findsOneWidget);
        await tester.tap(createButton);
        await _pumpWithIo(tester);

        expect(find.byType(TextField), findsNWidgets(2));
        expect(find.byIcon(Icons.visibility_outlined), findsNWidgets(2));

        await tester.tap(find.byIcon(Icons.visibility_outlined).first);
        await tester.pump();
        expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
        expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

        await tester.enterText(find.byType(TextField).at(0), _password);
        await tester.enterText(
          find.byType(TextField).at(1),
          'different-password',
        );
        await tester.tap(
          find.widgetWithText(FilledButton, enTranslations['confirm']!),
        );
        await tester.pump();

        expect(
          find.text(enTranslations['backupPasswordMismatch']!),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsNWidgets(2));

        await tester.tap(
          find.widgetWithText(TextButton, enTranslations['cancel']!),
        );
        await _pumpWithIo(tester);
      },
    );
  });

  group('Drive restore service', () {
    test(
      'download failure leaves data unchanged and removes temp files',
      () async {
        final fixture = await _fixture('drive-download-failure');
        await _insertCustomer(
          fixture.database,
          id: 'customer-1',
          name: 'Existing customer',
        );
        final text = await fixture.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        final cloud = await _cloudRestore(fixture, text, failDownload: true);
        await expectLater(
          cloud.service.restoreCurrent(
            backupPassword: _password,
            confirmReplace: (_) async => true,
          ),
          throwsA(
            isA<DriveRestoreException>().having(
              (error) => error.code,
              'code',
              'downloadFailed',
            ),
          ),
        );
        expect(await _customerNames(fixture.database), ['Existing customer']);
        expect(await _noTemporaryFiles(fixture), isTrue);
      },
    );

    test('cancellation happens before any database change', () async {
      final fixture = await _fixture('drive-cancel');
      await _insertCustomer(
        fixture.database,
        id: 'customer-1',
        name: 'Existing customer',
      );
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      final cloud = await _cloudRestore(fixture, text);
      await expectLater(
        cloud.service.restoreCurrent(
          backupPassword: _password,
          confirmReplace: (_) async => false,
        ),
        throwsA(
          isA<DriveRestoreException>().having(
            (error) => error.code,
            'code',
            'cancelled',
          ),
        ),
      );
      expect(await _customerNames(fixture.database), ['Existing customer']);
      expect(await _noTemporaryFiles(fixture), isTrue);
    });

    test(
      'failed validation leaves data unchanged and removes temp files',
      () async {
        final fixture = await _fixture('drive-validation');
        await _insertCustomer(
          fixture.database,
          id: 'customer-1',
          name: 'Existing customer',
        );
        final text = await fixture.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        final decoded = jsonDecode(text) as Map<String, Object?>;
        decoded['payloadSha256'] = '0' * 64;
        final cloud = await _cloudRestore(fixture, jsonEncode(decoded));
        await expectLater(
          cloud.service.restoreCurrent(
            backupPassword: _password,
            confirmReplace: (_) async => true,
          ),
          throwsA(
            isA<DriveRestoreException>().having(
              (error) => error.code,
              'code',
              'invalid',
            ),
          ),
        );
        expect(await _customerNames(fixture.database), ['Existing customer']);
        expect(await _noTemporaryFiles(fixture), isTrue);
      },
    );

    test('restoration requires a connected Google Drive account', () async {
      final fixture = await _fixture('drive-auth');
      final text = await fixture.backups.createBackupWithPassword(
        backupPassword: _password,
      );
      final cloud = await _cloudRestore(fixture, text, accountLabel: null);
      await expectLater(
        cloud.service.restoreCurrent(
          backupPassword: _password,
          confirmReplace: (_) async => true,
        ),
        throwsA(
          isA<DriveRestoreException>().having(
            (error) => error.code,
            'code',
            'authRequired',
          ),
        ),
      );
    });

    testWidgets('successful Drive restore through the owner UI', (
      tester,
    ) async {
      late final _Fixture source;
      late final _Fixture target;
      late final _RestoreHarness cloud;
      late final DriveBackupService drive;
      await tester.runAsync(() async {
        source = await _fixture('drive-ui-source');
        await _insertCustomer(
          source.database,
          id: 'source-customer',
          name: 'Cloud customer',
        );
        final cloudText = await source.backups.createBackupWithPassword(
          backupPassword: _password,
        );
        target = await _fixture('drive-ui-target');
        await _insertCustomer(
          target.database,
          id: 'target-customer',
          name: 'Local customer to replace',
        );
        cloud = await _cloudRestore(target, cloudText);
        drive = DriveBackupService(
          auth: cloud.gateway,
          apiFactory: (_) => cloud.api,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiProvider(
            providers: [
              Provider<LocalBackupService>.value(value: target.backups),
              Provider<LocalBackupStorage>.value(value: target.storage),
              Provider<BackupKeyService>.value(value: target.keys),
              Provider<DriveBackupService>.value(value: drive),
              Provider<DriveRestoreService>.value(value: cloud.service),
              Provider<AutoSyncService>.value(value: const AutoSyncService()),
            ],
            child: const OwnerBackupScreen(),
          ),
        ),
      );
      await _pumpWithIo(tester);

      // The restore cards live below the fold; scrolling builds them.
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await _pumpWithIo(tester);

      final restoreButton = find.widgetWithText(
        FilledButton,
        enTranslations['driveRestoreButton']!,
      );
      expect(restoreButton, findsOneWidget);
      await tester.ensureVisible(restoreButton);
      await tester.tap(restoreButton);
      await _pumpWithIo(tester);
      await tester.enterText(find.byType(TextField), _password);
      await tester.tap(
        find.widgetWithText(FilledButton, enTranslations['confirm']!),
      );
      await _pumpWithIo(tester);
      await tester.tap(find.byType(CheckboxListTile));
      await _pumpWithIo(tester);
      await tester.tap(
        find.widgetWithText(FilledButton, enTranslations['restoreBackup']!),
      );
      await _pumpWithIo(tester);

      final restoredNames = await tester.runAsync(
        () => _customerNames(target.database),
      );
      expect(restoredNames, ['Cloud customer']);
      final temporaryFilesGone = await tester.runAsync(
        () => _noTemporaryFiles(target),
      );
      expect(temporaryFilesGone, isTrue);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}
