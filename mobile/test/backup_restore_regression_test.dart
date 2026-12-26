import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/local_authorization_fixture.dart';

const _password = 'backup-regression-password';
final _clock = FixedClock(DateTime.utc(2026, 4, 1, 12));

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const financeTables = [
    'money_receivables',
    'money_payables',
    'money_settlements',
    'cash_transactions',
  ];

  Future<String> newPath(String label) async {
    final root = await getDatabasesPath();
    return '$root${Platform.pathSeparator}'
        '$label-${DateTime.now().microsecondsSinceEpoch}.sqlite';
  }

  Future<void> seedFinance(DatabaseExecutor db) async {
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
    await db.insert('money_settlements', {
      'id': 'set-1',
      'reference': 'SET-1',
      'party_type': 'CUSTOMER',
      'target_id': 'ar-1',
      'amount_decimal': '11.00',
      'settled_at': '2026-01-10',
      'note': 'first',
      'created_at': '2026-01-10',
    });
    await db.insert('money_settlements', {
      'id': 'set-2',
      'reference': 'SET-2',
      'party_type': 'SUPPLIER',
      'target_id': 'ap-1',
      'amount_decimal': '4.00',
      'settled_at': '2026-01-11',
      'note': 'supplier',
      'created_at': '2026-01-11',
    });
    await db.insert('cash_transactions', {
      'id': 'cash-1',
      'reference': 'CASH-1',
      'direction': 'IN',
      'amount_decimal': '21.00',
      'category': 'MANUAL_IN',
      'party_name': 'Walk-in',
      'note': 'float',
      'occurred_at': '2026-01-05',
      'created_at': '2026-01-05',
    });
    await db.insert('cash_transactions', {
      'id': 'cash-2',
      'reference': 'CASH-2',
      'direction': 'OUT',
      'amount_decimal': '5.00',
      'category': 'MANUAL_OUT',
      'party_name': 'Cleaning',
      'note': '',
      'occurred_at': '2026-01-06',
      'created_at': '2026-01-06',
    });
  }

  Future<Map<String, List<Map<String, Object?>>>> snapshotFinance(
    Database db,
  ) async {
    final result = <String, List<Map<String, Object?>>>{};
    for (final table in financeTables) {
      final rows = await db.query(table, orderBy: 'id');
      result[table] = rows
          .map(
            (row) => row.map(
              (key, value) => MapEntry(key.toString(), value as Object?),
            ),
          )
          .toList();
    }
    return result;
  }

  Future<LocalBackupService> serviceFor(LocalDatabase database) async {
    final authorization = await _seedOwner(database);
    final crypto = EntitlementCrypto(
      passwordIterations: 1000,
      packageIterations: 1000,
    );
    return LocalBackupService(
      database: database,
      crypto: crypto,
      clock: _clock,
      authorization: authorization,
    );
  }

  test(
    'restore replaces each prior ledger state and matches the backup exactly',
    () async {
      for (final prior in ['empty', 'cash', 'settlements', 'both']) {
        final path = await newPath('backup-regression-$prior');
        final database = LocalDatabase();
        await database.open(path: path);
        final backups = await serviceFor(database);
        final db = database.database;
        await seedFinance(db);
        // A record outside every backup payload: the restore must leave it.
        final stamp = DateTime.utc(2026, 1, 1).toIso8601String();
        await db.insert('owner_accounts', {
          'account_id': 'account-regression',
          'factory_id': 'factory-test',
          'owner_name': 'Test Owner',
          'owner_email': 'owner@example.com',
          'factory_name': 'Test Factory',
          'subscription_start': '2026-01-01',
          'subscription_end': '2026-12-31',
          'entitlement_state': 'ACTIVE',
          'entitlement_revision': 1,
          'last_entitlement_at': stamp,
          'last_verified_at': stamp,
          'credential_salt': 'salt',
          'credential_hash': 'hash',
          'credential_iterations': 1000,
          'provisioned_at': stamp,
          'updated_at': stamp,
        });
        final expected = await snapshotFinance(db);
        final text = await backups.createBackupWithPassword(
          backupPassword: _password,
        );

        await db.delete('money_settlements');
        await db.delete('cash_transactions');
        await db.delete('money_receivables');
        await db.delete('money_payables');
        if (prior == 'cash' || prior == 'both') {
          await db.insert('cash_transactions', {
            'id': 'old-cash',
            'reference': 'CASH-OLD',
            'direction': 'OUT',
            'amount_decimal': '999.00',
            'category': 'OTHER',
            'party_name': '',
            'note': '',
            'occurred_at': '2026-03-01',
            'created_at': '2026-03-01',
          });
        }
        if (prior == 'settlements' || prior == 'both') {
          await db.insert('money_settlements', {
            'id': 'old-settlement',
            'reference': 'SET-OLD',
            'party_type': 'CUSTOMER',
            'target_id': 'ar-old',
            'amount_decimal': '888.00',
            'settled_at': '2026-03-01',
            'note': '',
            'created_at': '2026-03-01',
          });
        }

        await backups.restoreBackup(
          backupText: text,
          backupPassword: _password,
        );

        expect(await snapshotFinance(db), equals(expected));
        // Records outside the backup payload stay untouched by the restore.
        expect(await db.query('owner_accounts'), hasLength(1));
        expect(await db.query('local_principals'), hasLength(1));
        await database.close();
        await deleteDatabase(path);
      }
    },
  );

  test(
    'restore after the V21-to-V22 upgrade keeps finance rows identical',
    () async {
      final path = await newPath('backup-regression-upgrade');
      final database = LocalDatabase();
      await database.open(path: path);
      final backups = await serviceFor(database);
      final db = database.database;
      await seedFinance(db);

      // Recreate the candidate-era finance restrictions exactly as V19 built
      // them, then roll the marker back to 21 to model a candidate database.
      for (final statement in [
        'CREATE UNIQUE INDEX cash_transactions_submission_key '
            'ON cash_transactions(submission_key) WHERE submission_key IS NOT NULL',
        'CREATE UNIQUE INDEX money_settlements_submission_key '
            'ON money_settlements(submission_key) WHERE submission_key IS NOT NULL',
        'CREATE TRIGGER cash_transactions_no_update BEFORE UPDATE ON '
            'cash_transactions BEGIN SELECT RAISE(ABORT, '
            "'Posted cash transactions are immutable'); END",
        'CREATE TRIGGER cash_transactions_no_delete BEFORE DELETE ON '
            'cash_transactions BEGIN SELECT RAISE(ABORT, '
            "'Posted cash transactions are immutable'); END",
        'CREATE TRIGGER money_settlements_no_update BEFORE UPDATE ON '
            'money_settlements BEGIN SELECT RAISE(ABORT, '
            "'Posted money settlements are immutable'); END",
        'CREATE TRIGGER money_settlements_no_delete BEFORE DELETE ON '
            'money_settlements BEGIN SELECT RAISE(ABORT, '
            "'Posted money settlements are immutable'); END",
      ]) {
        await db.execute(statement);
      }
      await db.execute('PRAGMA user_version = 21');
      await database.close();

      await database.open(path: path);
      final reopened = database.database;
      expect(
        (await reopened.rawQuery('PRAGMA user_version')).single['user_version'],
        LocalDatabase.schemaVersion,
      );
      final triggers = (await reopened.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'trigger'",
      )).map((row) => row['name']).toSet();
      expect(triggers, isNot(contains('cash_transactions_no_delete')));

      final upgradedBackups = await serviceFor(database);
      final expected = await snapshotFinance(reopened);
      final text = await upgradedBackups.createBackupWithPassword(
        backupPassword: _password,
      );
      await reopened.delete('money_settlements');
      await reopened.delete('cash_transactions');
      await reopened.insert('cash_transactions', {
        'id': 'divergent-cash',
        'reference': 'CASH-DIVERGENT',
        'direction': 'OUT',
        'amount_decimal': '777.00',
        'category': 'OTHER',
        'party_name': '',
        'note': '',
        'occurred_at': '2026-04-02',
        'created_at': '2026-04-02',
      });

      await upgradedBackups.restoreBackup(
        backupText: text,
        backupPassword: _password,
      );

      expect(await snapshotFinance(reopened), equals(expected));
      await database.close();
      await deleteDatabase(path);
    },
  );

  test('a failed restore rolls back and keeps the current data', () async {
    final path = await newPath('backup-regression-rollback');
    final database = LocalDatabase();
    await database.open(path: path);
    final backups = await serviceFor(database);
    final db = database.database;
    await seedFinance(db);
    final before = await snapshotFinance(db);
    final text = await backups.createBackupWithPassword(
      backupPassword: _password,
    );

    // Break the payload checksum so validation fails only at restore time.
    final tampered = text.replaceFirst(
      '"payloadSha256":"',
      '"payloadSha256":"0',
    );
    await expectLater(
      backups.restoreBackup(backupText: tampered, backupPassword: _password),
      throwsA(isA<LocalBackupException>()),
    );

    expect(await snapshotFinance(db), equals(before));
    await database.close();
    await deleteDatabase(path);
  });
}

/// Same shape as the shared fixture, inlined so this file only depends on the
/// service under test.
Future<LocalAuthorizationService> _seedOwner(LocalDatabase db) async {
  final now = DateTime.utc(2026, 1, 1).toIso8601String();
  await db.database.insert('factory_profile', {
    'id': 1,
    'factory_id': 'factory-test',
    'factory_name': 'Test Factory',
    'address': '',
    'phone': '',
    'timezone': 'UTC',
    'updated_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  await db.database.insert('local_principals', {
    'id': kTestOwnerPrincipalId,
    'factory_id': 'factory-test',
    'subject': 'owner',
    'role': 'OWNER',
    'active': 1,
    'created_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  await db.database.insert('permission_grants', {
    'principal_id': kTestOwnerPrincipalId,
    'permission_code': 'owner.full_access',
    'granted_by': kTestOwnerPrincipalId,
    'granted_at': now,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  return LocalAuthorizationService(
    db,
    fallbackActor: () => const ActorContext(principalId: kTestOwnerPrincipalId),
  );
}
