import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/data/local_database.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/entitlement_crypto.dart';
import 'package:paper_factory_mobile/services/local_authorization.dart';
import 'package:paper_factory_mobile/services/local_backup_service.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const password = 'phase12-portable-password';
const wrongPassword = 'phase12-wrong-password';
const factoryId = 'factory-v18-phase12';
const stamp = '2026-01-01T00:00:00Z';

Future<String> newPath(String label) async {
  final root = await getDatabasesPath();
  return '$root${Platform.pathSeparator}'
      '$label-${DateTime.now().microsecondsSinceEpoch}.sqlite';
}

Future<void> convertToV18(Database db) async {
  for (final name in const [
    'cash_transactions_no_update',
    'cash_transactions_no_delete',
    'money_settlements_no_update',
    'money_settlements_no_delete',
    'audit_events_no_update',
    'audit_events_no_delete',
  ]) {
    await db.execute('DROP TRIGGER IF EXISTS $name');
  }
  await db.execute('DROP INDEX IF EXISTS cash_transactions_submission_key');
  await db.execute('DROP INDEX IF EXISTS money_settlements_submission_key');
  await db.execute('DROP TABLE IF EXISTS cashbox');
  final columns = await db.rawQuery('PRAGMA table_info(cash_transactions)');
  if (columns.any((row) => row['name'] == 'submission_key')) {
    await db.execute(
      'ALTER TABLE cash_transactions DROP COLUMN submission_key',
    );
  }
  final settlementColumns = await db.rawQuery(
    'PRAGMA table_info(money_settlements)',
  );
  if (settlementColumns.any((row) => row['name'] == 'submission_key')) {
    await db.execute(
      'ALTER TABLE money_settlements DROP COLUMN submission_key',
    );
  }
  final orderColumns = await db.rawQuery(
    'PRAGMA table_info(production_orders)',
  );
  if (orderColumns.any((row) => row['name'] == 'production_line')) {
    await db.execute(
      'ALTER TABLE production_orders DROP COLUMN production_line',
    );
  }
  await db.execute('PRAGMA user_version = 18');
}

Future<LocalAuthorizationService> seedOwner(LocalDatabase database) async {
  await database.database.insert('factory_profile', {
    'id': 1,
    'factory_id': factoryId,
    'factory_name': 'Phase 12 Test Factory',
    'address': '1 Test Street',
    'phone': '000',
    'timezone': 'UTC',
    'updated_at': stamp,
  });
  await database.database.insert('local_principals', {
    'id': 'owner-v18',
    'factory_id': factoryId,
    'subject': 'owner',
    'role': 'OWNER',
    'active': 1,
    'created_at': stamp,
  });
  await database.database.insert('permission_grants', {
    'principal_id': 'owner-v18',
    'permission_code': 'owner.full_access',
    'granted_by': 'owner-v18',
    'granted_at': stamp,
  });
  return LocalAuthorizationService(
    database,
    fallbackActor: () => const ActorContext(principalId: 'owner-v18'),
  );
}

Future<void> seedV18Business(Database db) async {
  await db.insert('product_categories', {
    'id': 'category-finished',
    'code': 'FG',
    'name': 'Finished goods',
    'active': 1,
  });
  await db.insert('units', {
    'id': 'unit-piece',
    'code': 'EA',
    'name': 'Each',
    'dimension': 'COUNT',
  });
  await db.insert('products', {
    'id': 'product-1',
    'source_id': null,
    'sku': 'FG-1',
    'name': 'Test carton',
    'category_id': 'category-finished',
    'base_unit_id': 'unit-piece',
    'description': 'Representative V18 product',
    'active': 1,
    'published': 1,
    'published_price': '12.50',
    'updated_at': stamp,
  });
  await db.insert('warehouses', {
    'id': 'warehouse-1',
    'code': 'MAIN',
    'name': 'Main warehouse',
    'active': 1,
  });
  await db.insert('storage_locations', {
    'id': 'location-1',
    'warehouse_id': 'warehouse-1',
    'code': 'A1',
    'name': 'A1',
    'active': 1,
  });
  await db.insert('suppliers', {
    'id': 'supplier-1',
    'code': 'SUP-1',
    'name': 'Test supplier',
    'phone': '',
    'email': '',
    'address': '',
    'active': 1,
    'created_at': stamp,
    'updated_at': stamp,
  });
  await db.insert('customers', {
    'id': 'customer-1',
    'code': 'CUS-1',
    'name': 'Cafe One',
    'phone': '111',
    'email': '',
    'address': 'Main street',
    'active': 1,
    'created_at': stamp,
    'updated_at': stamp,
  });

  await db.insert('stock_movements', {
    'id': 'movement-1',
    'reference': 'OPEN-1',
    'movement_type': 'OPENING',
    'posted_at': stamp,
    'actor_id': 'owner-v18',
    'origin_event_id': null,
    'reversal_of': null,
    'reason': 'V18 fixture',
    'payload_json': '{}',
  });
  await db.insert('stock_ledger_entries', {
    'id': 'ledger-1',
    'movement_id': 'movement-1',
    'sequence': 1,
    'product_id': 'product-1',
    'location_id': 'location-1',
    'base_unit_code': 'EA',
    'quantity_delta_decimal': '100.00',
  });

  await db.insert('purchase_orders', {
    'id': 'po-1',
    'supplier_id': 'supplier-1',
    'reference': 'PO-1',
    'order_date': '2026-01-01',
    'status': 'OPEN',
    'notes': '',
    'created_at': stamp,
    'updated_at': stamp,
  });
  await db.insert('purchase_order_lines', {
    'id': 'po-line-1',
    'order_id': 'po-1',
    'product_id': 'product-1',
    'quantity_decimal': '20.00',
    'unit_price_decimal': '8.00',
    'received_quantity_decimal': '10.00',
  });
  await db.insert('purchase_receipts', {
    'id': 'receipt-1',
    'order_id': 'po-1',
    'reference': 'PR-1',
    'received_at': stamp,
    'created_by': 'owner-v18',
  });
  await db.insert('purchase_receipt_lines', {
    'id': 'receipt-line-1',
    'receipt_id': 'receipt-1',
    'order_line_id': 'po-line-1',
    'product_id': 'product-1',
    'quantity_decimal': '10.00',
    'unit_price_decimal': '8.00',
  });

  await db.insert('production_orders', {
    'id': 'production-1',
    'reference': 'MO-1',
    'product_id': 'product-1',
    'source_location_id': 'location-1',
    'planned_quantity_decimal': '50.00',
    'status': 'IN_PROGRESS',
    'notes': 'V18 production',
    'created_at': stamp,
    'updated_at': stamp,
  });
  await db.insert('production_order_operations', {
    'id': 'operation-1',
    'order_id': 'production-1',
    'sequence': 1,
    'operation_name': 'Press',
    'instructions': '',
    'is_optional': 0,
    'status': 'IN_PROGRESS',
  });

  await db.insert('sales_orders', {
    'id': 'sales-1',
    'reference': 'SO-1',
    'customer_id': 'customer-1',
    'order_date': '2026-01-01',
    'status': 'CONFIRMED',
    'notes': '',
    'created_at': stamp,
    'updated_at': stamp,
  });
  await db.insert('sales_order_lines', {
    'id': 'sales-line-1',
    'order_id': 'sales-1',
    'product_id': 'product-1',
    'quantity_decimal': '5.00',
    'unit_price_decimal': '12.50',
  });
  await db.insert('money_receivables', {
    'id': 'receivable-1',
    'reference': 'AR-1',
    'customer_id': 'customer-1',
    'customer_name': 'Cafe One',
    'source': 'SHIPMENT',
    'source_id': 'sales-1',
    'amount_decimal': '62.50',
    'due_date': '2026-02-01',
    'status': 'OPEN',
    'note': '',
    'created_at': stamp,
  });
  await db.insert('money_payables', {
    'id': 'payable-1',
    'reference': 'AP-1',
    'supplier_id': 'supplier-1',
    'supplier_name': 'Test supplier',
    'source': 'PURCHASE_RECEIPT',
    'source_id': 'receipt-1',
    'amount_decimal': '80.00',
    'due_date': '2026-02-01',
    'status': 'OPEN',
    'note': '',
    'created_at': stamp,
  });
  await db.insert('cash_transactions', {
    'id': 'cash-1',
    'reference': 'CASH-1',
    'direction': 'IN',
    'amount_decimal': '62.50',
    'category': 'SALES',
    'party_name': 'Cafe One',
    'note': '',
    'occurred_at': '2026-01-01',
    'created_at': stamp,
  });
}

String reencodeAsV18(String text) {
  final decoded = jsonDecode(text) as Map<String, Object?>;
  decoded['schemaVersion'] = 18;
  decoded['appVersion'] = '1.0.2+3';
  return jsonEncode(decoded);
}

Future<String> sha256Hex(List<int> bytes) async => sha256
    .convert(bytes)
    .bytes
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test(
    'portable V18 payload imports into V23 and preserves relationships',
    () async {
      final sourcePath = await newPath('phase12-v18-source');
      final targetPath = await newPath('phase12-v23-target');
      final source = LocalDatabase();
      await source.open(path: sourcePath);
      await convertToV18(source.database);
      final sourceAuthorization = await seedOwner(source);
      await seedV18Business(source.database);
      expect(
        (await source.database.rawQuery('PRAGMA user_version'))
            .single['user_version'],
        18,
      );

      final crypto = EntitlementCrypto(
        passwordIterations: 1000,
        packageIterations: 1000,
      );
      final sourceBackups = LocalBackupService(
        database: source,
        crypto: crypto,
        clock: FixedClock(DateTime.utc(2026, 1, 2, 12)),
        authorization: sourceAuthorization,
      );
      final portableText = reencodeAsV18(
        await sourceBackups.createBackupWithPassword(backupPassword: password),
      );

      final header = jsonDecode(portableText) as Map<String, Object?>;
      expect(header['format'], LocalBackupService.format);
      expect(header['formatVersion'], 1);
      expect(header['schemaVersion'], 18);
      expect(header['factoryId'], factoryId);
      expect(
        header['envelopeVersion'],
        EntitlementCrypto.backupEnvelopeVersion,
      );
      expect(header['appVersion'], '1.0.2+3');
      final envelope = header['payload']! as Map<String, Object?>;
      expect(envelope['cipher'], 'AES-256-GCM');
      expect(envelope['kdf'], 'PBKDF2-HMAC-SHA256');
      expect(envelope['dek_wrap'], 'AES-256-GCM');

      final clear = await crypto.openPortableBackup(
        envelope: envelope,
        backupPassword: password,
      );
      final clearJson = jsonDecode(utf8.decode(clear)) as Map;
      final tables = clearJson['tables'] as Map;
      expect(tables['customers'], isNotEmpty);
      expect(tables['suppliers'], isNotEmpty);
      expect(tables['production_orders'], isNotEmpty);

      final target = LocalDatabase();
      await target.open(path: targetPath);
      final targetAuthorization = await seedOwner(target);
      final targetBackups = LocalBackupService(
        database: target,
        crypto: crypto,
        clock: FixedClock(DateTime.utc(2026, 1, 2, 12)),
        authorization: targetAuthorization,
      );

      await target.database.insert('customers', {
        'id': 'dirty-customer',
        'code': 'DIRTY',
        'name': 'Dirty target',
        'active': 1,
        'created_at': stamp,
        'updated_at': stamp,
      });
      await target.database.insert('owner_accounts', {
        'account_id': 'owner-account-sentinel',
        'factory_id': 'factory-v23-sentinel',
        'owner_name': 'Sentinel',
        'owner_email': 'sentinel@example.invalid',
        'factory_name': 'Sentinel Factory',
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
      final targetBefore = (await target.database.query('customers'))
          .single['name'];

      expect(
        targetBackups.validateBackup(
          backupText: portableText,
          backupPassword: wrongPassword,
        ),
        throwsA(isA<LocalBackupException>()),
      );
      expect(
        (await target.database.query('customers')).single['name'],
        targetBefore,
      );

      final corrupted = jsonDecode(portableText) as Map<String, Object?>;
      final corruptedEnvelope = (corrupted['payload']! as Map)
          .cast<String, Object?>();
      final ciphertext = base64.decode(
        corruptedEnvelope['ciphertext']! as String,
      );
      ciphertext[ciphertext.length - 1] ^= 1;
      corruptedEnvelope['ciphertext'] = base64Encode(ciphertext);
      corrupted['payload'] = corruptedEnvelope;
      final corruptedText = jsonEncode(corrupted);
      expect(
        targetBackups.validateBackup(
          backupText: corruptedText,
          backupPassword: password,
        ),
        throwsA(isA<LocalBackupException>()),
      );
      expect(
        (await target.database.query('customers')).single['name'],
        targetBefore,
      );

      await targetBackups.restoreBackup(
        backupText: portableText,
        backupPassword: password,
      );

      expect(
        (await target.database.rawQuery('PRAGMA user_version'))
            .single['user_version'],
        LocalDatabase.schemaVersion,
      );
      expect(
        (await target.database.query('customers')).single['name'],
        'Cafe One',
      );
      expect(
        (await target.database.query('suppliers')).single['code'],
        'SUP-1',
      );
      expect(
        (await target.database.query('production_orders')).single['reference'],
        'MO-1',
      );
      expect(
        (await target.database.query(
          'production_orders',
          where: 'id = ?',
          whereArgs: ['production-1'],
        )).single['production_line'],
        '',
      );
      expect(
        (await target.database.query(
          'cash_transactions',
          where: 'id = ?',
          whereArgs: ['cash-1'],
        )).single['submission_key'],
        isNull,
      );
      expect(await target.database.query('owner_accounts'), hasLength(1));
      expect(
        await target.database.rawQuery('PRAGMA foreign_key_check'),
        isEmpty,
      );
      expect(
        (await target.database.rawQuery('PRAGMA integrity_check'))
            .single
            .values
            .first,
        'ok',
      );

      await source.close();
      await target.close();
      await deleteDatabase(sourcePath);
      await deleteDatabase(targetPath);
    },
  );

  test('invalid foreign-key restore rolls back and can be retried', () async {
    final targetPath = await newPath('phase12-invalid-retry');
    final target = LocalDatabase();
    await target.open(path: targetPath);
    final authorization = await seedOwner(target);
    await target.database.insert('customers', {
      'id': 'before-retry',
      'code': 'BEFORE',
      'name': 'Before retry',
      'active': 1,
      'created_at': stamp,
      'updated_at': stamp,
    });
    final crypto = EntitlementCrypto(
      passwordIterations: 1000,
      packageIterations: 1000,
    );
    final backups = LocalBackupService(
      database: target,
      crypto: crypto,
      clock: FixedClock(DateTime.utc(2026, 1, 2, 12)),
      authorization: authorization,
    );

    final clear = jsonEncode({
      'tables': {
        'products': [
          {
            'id': 'broken-product',
            'source_id': null,
            'sku': 'BROKEN',
            'name': 'Broken',
            'category_id': 'missing-category',
            'base_unit_id': 'missing-unit',
            'description': '',
            'active': 1,
            'published': 0,
            'published_price': null,
            'updated_at': stamp,
          },
        ],
      },
    });
    final salt = await crypto.generateBackupSalt();
    final dek = await crypto.generateBackupDek();
    final kek = await crypto.deriveBackupKek(password: password, salt: salt);
    final payload = await crypto.sealPortableBackup(
      clear: utf8.encode(clear),
      dek: dek,
      kek: kek,
      kdfSalt: salt,
    );
    final clearBytes = utf8.encode(clear);
    final invalidText = jsonEncode({
      'format': LocalBackupService.format,
      'formatVersion': 1,
      'schemaVersion': 18,
      'factoryId': factoryId,
      'createdAt': stamp,
      'appVersion': '1.0.2+3',
      'payloadBytes': clearBytes.length,
      'payloadSha256': await sha256Hex(clearBytes),
      'envelopeVersion': EntitlementCrypto.backupEnvelopeVersion,
      'payload': payload,
    });

    await expectLater(
      backups.validateBackup(backupText: invalidText, backupPassword: password),
      completes,
    );
    await expectLater(
      backups.restoreBackup(backupText: invalidText, backupPassword: password),
      throwsA(isA<LocalBackupException>()),
    );
    expect(
      (await target.database.query('customers')).single['name'],
      'Before retry',
    );
    expect(await target.database.query('products'), isEmpty);

    final retryText = await backups.createBackupWithPassword(
      backupPassword: password,
    );
    await backups.restoreBackup(
      backupText: retryText,
      backupPassword: password,
    );
    expect(
      (await target.database.query('customers')).single['name'],
      'Before retry',
    );

    await target.close();
    await deleteDatabase(targetPath);
  });
}
