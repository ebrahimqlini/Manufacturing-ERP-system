import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../data/local_database.dart';
import 'clock.dart';
import 'entitlement_crypto.dart';
import 'local_authorization.dart';
import 'local_permissions.dart';

/// User-facing backup error with a stable code. The UI maps
/// `backupError_<code>` through the existing localization maps so no SQL,
/// cipher, or file-path detail reaches the operator.
class LocalBackupException implements Exception {
  const LocalBackupException(this.code, this.message);

  final String code;
  final String message;

  String get messageKey => 'backupError_$code';

  @override
  String toString() => message;
}

/// Non-secret metadata read from a backup envelope without decrypting it.
class LocalBackupInfo {
  const LocalBackupInfo({
    required this.formatVersion,
    required this.factoryId,
    required this.createdAt,
    required this.schemaVersion,
    required this.envelopeVersion,
    required this.isPortable,
  });

  final int formatVersion;
  final String factoryId;
  final DateTime createdAt;
  final int schemaVersion;

  /// `1` is the legacy device-bound envelope; `2` is portable.
  final int envelopeVersion;

  /// False for legacy backups whose key was never portable. Such a file may
  /// still be restored on the device that created it, but never on a new one.
  final bool isPortable;
}

/// Encrypted, integrity-verified local factory backup and restore.
///
/// Design decisions:
/// - The payload is a JSON document of relational rows (not a raw file copy),
///   so relationships and history are preserved and the format can be
///   validated before anything is written.
/// - The payload is sealed with AES-256-GCM under a random DEK. The DEK is
///   wrapped with AES-256-GCM under a KEK derived from a dedicated backup
///   password with PBKDF2-HMAC-SHA256. The salt, nonces, algorithm identifiers
///   and wrapped DEK live in the envelope, so any device can restore with only
///   the file and the password. GCM tags reject wrong passwords or tampering
///   before the database is touched.
/// - Credentials, invitations, login attempts, sessions, platform/owner
///   account tables, subscription/entitlement tables, and sync tables are
///   never included. No plaintext password, private signing seed, or session
///   token exists in the exported payload.
/// - Restore validates format, version, factory identity, and decrypts first;
///   only then does it run a single transaction that drops the immutability
///   triggers for the affected tables, replaces rows children-first and
///   inserts them parents-first, and recreates the triggers. Foreign keys are
///   checked immediately (no deferred commit-time check), so an invalid row
///   fails inside the transaction and the rollback leaves the current database
///   untouched.
class LocalBackupService {
  LocalBackupService({
    required LocalDatabase database,
    required EntitlementCrypto crypto,
    required Clock clock,
    LocalAuthorizationService? authorization,
    ActorContext? Function()? fallbackActor,
  }) : _database = database,
       // ignore: prefer_initializing_formals
       _crypto = crypto,
       // ignore: prefer_initializing_formals
       _clock = clock,
       _authorization =
           authorization ??
           LocalAuthorizationService(database, fallbackActor: fallbackActor);

  static const String format = 'manufacturing-erp-local-backup';
  static const int formatVersion = 1;

  /// Application version recorded in the backup manifest. It is metadata only:
  /// restore compatibility is decided by [formatVersion] and schema version.
  static const String appVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.0.0+1',
  );

  /// Optional caller-supplied actor for direct non-UI use.
  ActorContext? actor;

  /// Business data included in a backup, in dependency order. The order is
  /// used for inserts on restore; deletes run in reverse.
  static const List<String> includedTables = [
    'factory_profile',
    'local_principals',
    'permission_grants',
    'product_categories',
    'units',
    'products',
    'product_unit_conversions',
    'warehouses',
    'storage_locations',
    'suppliers',
    'customers',
    'stock_movements',
    'stock_ledger_entries',
    'purchase_orders',
    'purchase_order_lines',
    'purchase_receipts',
    'purchase_receipt_lines',
    'last_purchase_costs',
    'last_purchase_cost_history',
    'production_orders',
    'production_order_components',
    'production_order_operations',
    'production_progress',
    'production_results',
    'finished_goods_receipts',
    'production_material_issues',
    'production_material_waste',
    'production_material_returns',
    'production_cost_snapshots',
    'sales_orders',
    'sales_order_lines',
    'shipments',
    'shipment_lines',
    'money_receivables',
    'money_payables',
    'money_settlements',
    'cash_transactions',
    'cashbox',
    'monthly_expenses',
    'monthly_profit_periods',
    'monthly_profit_cogs_lines',
    'excluded_legacy_expenses',
    'audit_events',
  ];

  /// Tables that must never appear in a backup payload even if a future schema
  /// adds them to [includedTables] by mistake.
  static const List<String> excludedTables = [
    'local_metadata',
    'local_credentials',
    'local_invitations',
    'local_login_attempts',
    'auth_sessions',
    'owner_accounts',
    'applied_entitlements',
    'subscription_periods',
    'platform_accounts',
    'platform_entitlements',
    'platform_audit_events',
    'platform_admin_settings',
    'sync_journal',
    'sync_state',
  ];

  final LocalDatabase _database;
  final EntitlementCrypto _crypto;
  final Clock _clock;
  final LocalAuthorizationService _authorization;

  /// Creates a portable encrypted backup document. Never deletes or overwrites
  /// an existing file: the caller writes the returned text to a new path.
  Future<String> createBackup({
    required BackupEncryptionContext encryption,
  }) async {
    await _authorization.require(LocalPermissions.backupManage, actor: actor);
    final factoryId = await _currentFactoryId();
    if (factoryId == null) {
      throw const LocalBackupException(
        'factoryNotProvisioned',
        'Provision this device before creating a backup.',
      );
    }
    final existing = await _existingTables();
    final tables = <String, Object?>{};
    // One read transaction gives a consistent snapshot: a business write
    // cannot land between two table queries and tear the backup in half.
    await _database.database.transaction((txn) async {
      for (final table in includedTables) {
        if (!existing.contains(table)) continue;
        final rows = await txn.query(table);
        tables[table] = rows.map(_encodeRow).toList();
      }
    });
    final clear = utf8.encode(jsonEncode({'tables': tables}));
    final payload = await _crypto.sealPortableBackup(
      clear: clear,
      dek: encryption.dek,
      kek: encryption.kek,
      kdfSalt: encryption.kdfSalt,
    );
    final ciphertext = payload['ciphertext'];
    return jsonEncode({
      'format': format,
      'formatVersion': formatVersion,
      'schemaVersion': LocalDatabase.schemaVersion,
      'factoryId': factoryId,
      'createdAt': _clock.now().toUtc().toIso8601String(),
      'appVersion': appVersion,
      'payloadBytes': clear.length,
      'ciphertextBytes': ciphertext is String
          ? base64.decode(ciphertext).length
          : 0,
      'payloadSha256': await _sha256Hex(clear),
      'envelopeVersion': EntitlementCrypto.backupEnvelopeVersion,
      'payload': payload,
    });
  }

  /// Convenience for tests and first-time setup: derives a KEK from a backup
  /// password without persisting any key material. Production automatic
  /// backups use [createBackup] with the local cached [BackupEncryptionContext].
  Future<String> createBackupWithPassword({
    required String backupPassword,
    List<int>? dek,
  }) async {
    final salt = await _crypto.generateBackupSalt();
    final generatedDek = dek ?? await _crypto.generateBackupDek();
    List<int>? kek;
    try {
      kek = await _crypto.deriveBackupKek(password: backupPassword, salt: salt);
      return await createBackup(
        encryption: BackupEncryptionContext(
          dek: generatedDek,
          kek: kek,
          kdfSalt: salt,
        ),
      );
    } finally {
      if (dek == null) {
        for (var i = 0; i < generatedDek.length; i++) {
          generatedDek[i] = 0;
        }
      }
      if (kek != null) {
        for (var i = 0; i < kek.length; i++) {
          kek[i] = 0;
        }
      }
      for (var i = 0; i < salt.length; i++) {
        salt[i] = 0;
      }
    }
  }

  /// One canonical file name: a newer backup replaces the previous encrypted
  /// document in place, so only the latest snapshot occupies space.
  String backupFileName() => 'factory-backup.mfb';

  /// Reads and checks non-secret header/envelope metadata without decrypting
  /// the payload. Used before asking for a password so an invalid file is
  /// rejected without prompting or touching the database.
  Future<LocalBackupInfo> inspectBackup(
    String backupText, {
    bool allowFactoryMismatch = false,
    String? expectedFactoryId,
  }) async {
    await _authorization.require(LocalPermissions.backupManage, actor: actor);
    final header = _parseHeader(backupText);
    await _checkFactory(
      header,
      allowFactoryMismatch: allowFactoryMismatch,
      expectedFactoryId: expectedFactoryId,
    );
    _checkPortableEnvelopeShape(header);
    return LocalBackupInfo(
      formatVersion: header.formatVersion,
      factoryId: header.factoryId,
      createdAt: header.createdAt,
      schemaVersion: header.schemaVersion,
      envelopeVersion: header.envelopeVersion,
      isPortable: header.isPortable,
    );
  }

  /// Decrypts and validates a backup without writing anything. Throws the
  /// same errors a restore would so a caller can verify before applying.
  Future<void> validateBackup({
    required String backupText,
    String? backupPassword,
    String? legacyPassphrase,
    bool allowFactoryMismatch = false,
    String? expectedFactoryId,
  }) async {
    await _authorization.require(LocalPermissions.backupManage, actor: actor);
    await _prepare(
      backupText: backupText,
      backupPassword: backupPassword,
      legacyPassphrase: legacyPassphrase,
      allowFactoryMismatch: allowFactoryMismatch,
      expectedFactoryId: expectedFactoryId,
    );
  }

  /// Restores validated backup rows inside one transaction.
  ///
  /// The current database is never modified before the header, version,
  /// factory identity, and decrypted payload have all been validated.
  Future<void> restoreBackup({
    required String backupText,
    String? backupPassword,
    String? legacyPassphrase,
    bool allowFactoryMismatch = false,
    String? expectedFactoryId,
  }) async {
    await _authorization.require(LocalPermissions.backupManage, actor: actor);
    final prepared = await _prepare(
      backupText: backupText,
      backupPassword: backupPassword,
      legacyPassphrase: legacyPassphrase,
      allowFactoryMismatch: allowFactoryMismatch,
      expectedFactoryId: expectedFactoryId,
    );
    final existing = await _existingTables();
    // Inserts must follow the current dependency order, never the order that
    // happened to be serialized in an older backup. A legacy backup can list a
    // child table before its parent, which would trip a foreign key and fail
    // the whole restore transaction.
    final tables = [
      for (final table in includedTables)
        if (existing.contains(table) && prepared.tables[table] != null)
          MapEntry(table, prepared.tables[table]!),
    ];
    // Every included table is cleared below, including tables that an older
    // backup does not contain. Their immutability triggers must be dropped too;
    // otherwise DELETE aborts even though the payload itself is valid.
    final clearedTables = [
      for (final table in includedTables)
        if (existing.contains(table)) table,
    ];
    final db = _database.database;
    try {
      await db.transaction((txn) async {
        final triggerRows = await txn.query(
          'sqlite_master',
          columns: ['name', 'sql'],
          where:
              "type = 'trigger' AND tbl_name IN "
              "(${List.filled(clearedTables.length, '?').join(', ')})",
          whereArgs: clearedTables,
        );
        for (final trigger in triggerRows) {
          await txn.execute('DROP TRIGGER ${trigger['name']}');
        }
        // Local sign-in secrets are deliberately excluded from backups, so a
        // restore clears them rather than leaving credentials attached to
        // principals that no longer exist. Employees sign in again through a
        // fresh owner-issued invitation.
        for (final identityTable in const [
          'local_login_attempts',
          'local_invitations',
          'local_credentials',
        ]) {
          if (existing.contains(identityTable)) {
            await txn.delete(identityTable);
          }
        }
        for (final table in includedTables.reversed) {
          if (!existing.contains(table)) continue;
          await txn.delete(table);
        }
        for (final entry in tables) {
          for (final row in entry.value) {
            await txn.insert(entry.key, _decodeRow(row));
          }
        }
        for (final trigger in triggerRows) {
          final sql = trigger['sql'] as String?;
          if (sql != null) await txn.execute(sql);
        }
      });
    } catch (error, stack) {
      // The transaction rolled back; the pre-existing database is unchanged.
      // Log only the technical failure (SQLite constraint/message and stack).
      // No backup payload, password, key material, or row values are logged.
      debugPrint(
        '[LocalBackupService] restore transaction failed: '
        '${error.runtimeType}: $error',
      );
      debugPrintStack(stackTrace: stack);
      throw const LocalBackupException(
        'restoreFailed',
        'Restore failed and the current data was left unchanged.',
      );
    }
  }

  Future<_PreparedBackup> _prepare({
    required String backupText,
    String? backupPassword,
    String? legacyPassphrase,
    required bool allowFactoryMismatch,
    required String? expectedFactoryId,
  }) async {
    final header = _parseHeader(backupText);
    if (header.schemaVersion > LocalDatabase.schemaVersion) {
      throw const LocalBackupException(
        'incompatibleSchema',
        'This backup was created by a newer application version.',
      );
    }
    await _checkFactory(
      header,
      allowFactoryMismatch: allowFactoryMismatch,
      expectedFactoryId: expectedFactoryId,
    );
    final payload = header.raw['payload'];
    if (payload is! Map) {
      throw const LocalBackupException(
        'corrupt',
        'The backup is damaged or incomplete.',
      );
    }
    final envelope = payload.map(
      (key, value) => MapEntry(key.toString(), value as Object?),
    );
    List<int> clear;
    try {
      if (header.isPortable) {
        if (backupPassword == null || backupPassword.isEmpty) {
          throw const LocalBackupException(
            'backupPasswordRequired',
            'Enter the backup password to open this backup.',
          );
        }
        clear = await _crypto.openPortableBackup(
          envelope: envelope,
          backupPassword: backupPassword,
        );
      } else {
        if (legacyPassphrase == null || legacyPassphrase.isEmpty) {
          throw const LocalBackupException(
            'legacyNotPortable',
            'This old backup was encrypted with a device-local key and cannot be restored on a new device.',
          );
        }
        clear = await _crypto.openEnvelope(
          envelope: envelope,
          passphrase: legacyPassphrase,
        );
      }
    } on LocalBackupException {
      rethrow;
    } catch (_) {
      throw const LocalBackupException(
        'decryptFailed',
        'The backup password is incorrect or the backup is damaged.',
      );
    }
    // Optional manifest checks: newer backups record sizes and a checksum.
    // Older backups without these fields remain restorable.
    final expectedBytes = header.raw['payloadBytes'];
    if (expectedBytes is int && expectedBytes != clear.length) {
      throw const LocalBackupException(
        'corrupt',
        'The backup payload size does not match its manifest.',
      );
    }
    final expectedCiphertextBytes = header.raw['ciphertextBytes'];
    final ciphertext = payload['ciphertext'];
    if (expectedCiphertextBytes is int &&
        ciphertext is String &&
        base64.decode(ciphertext).length != expectedCiphertextBytes) {
      throw const LocalBackupException(
        'corrupt',
        'The backup ciphertext size does not match its manifest.',
      );
    }
    final expectedSha256 = header.raw['payloadSha256'];
    if (expectedSha256 is String &&
        (await _sha256Hex(clear)) != expectedSha256.toLowerCase()) {
      throw const LocalBackupException(
        'corrupt',
        'The backup checksum does not match its manifest.',
      );
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(clear));
    } catch (_) {
      throw const LocalBackupException(
        'corrupt',
        'The backup contents are not readable.',
      );
    }
    if (decoded is! Map || decoded['tables'] is! Map) {
      throw const LocalBackupException(
        'corrupt',
        'The backup contents are missing factory data.',
      );
    }
    final tables = <String, List<Map<String, Object?>>>{};
    for (final entry in (decoded['tables'] as Map).entries) {
      final name = entry.key.toString();
      if (!includedTables.contains(name) || excludedTables.contains(name)) {
        throw const LocalBackupException(
          'unsupportedTable',
          'The backup contains data this application cannot restore.',
        );
      }
      final rows = entry.value;
      if (rows is! List) {
        throw const LocalBackupException(
          'corrupt',
          'The backup contents are damaged.',
        );
      }
      tables[name] = rows.map((row) {
        if (row is! Map) {
          throw const LocalBackupException(
            'corrupt',
            'The backup contents are damaged.',
          );
        }
        return row.map(
          (key, value) => MapEntry(key.toString(), value as Object?),
        );
      }).toList();
    }
    return _PreparedBackup(tables);
  }

  Future<void> _checkFactory(
    _BackupHeader header, {
    required bool allowFactoryMismatch,
    required String? expectedFactoryId,
  }) async {
    final localFactoryId = await _currentFactoryId();
    if (localFactoryId == null || localFactoryId == header.factoryId) return;
    if (!allowFactoryMismatch) {
      throw const LocalBackupException(
        'wrongFactory',
        'This backup belongs to a different factory.',
      );
    }
    if (expectedFactoryId != header.factoryId) {
      throw const LocalBackupException(
        'wrongFactoryConfirmation',
        'Confirm the backup factory identifier to restore across factories.',
      );
    }
  }

  /// Checks that a portable envelope carries every field a second device needs
  /// before the backup password is requested. Nothing here is decrypted.
  void _checkPortableEnvelopeShape(_BackupHeader header) {
    if (!header.isPortable) return;
    final payload = header.raw['payload'];
    if (payload is! Map) {
      throw const LocalBackupException(
        'corruptEnvelope',
        'The backup file is missing its encryption envelope.',
      );
    }
    final envelope = payload.map(
      (key, value) => MapEntry(key.toString(), value as Object?),
    );
    if (envelope['format'] != EntitlementCrypto.backupEnvelopeFormat ||
        envelope['envelopeVersion'] !=
            EntitlementCrypto.backupEnvelopeVersion ||
        envelope['cipher'] != 'AES-256-GCM' ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['dek_wrap'] != 'AES-256-GCM') {
      throw const LocalBackupException(
        'unsupportedEnvelope',
        'This backup uses an unsupported encryption envelope.',
      );
    }
    final iterations = envelope['kdf_iterations'];
    if (iterations is! int || iterations <= 0) {
      throw const LocalBackupException(
        'corruptEnvelope',
        'The backup envelope has invalid key-derivation settings.',
      );
    }
    List<int> decoded(String key, String error) {
      final value = envelope[key];
      if (value is! String) {
        throw LocalBackupException('corruptEnvelope', error);
      }
      try {
        return base64.decode(value);
      } catch (_) {
        throw LocalBackupException('corruptEnvelope', error);
      }
    }

    try {
      if (decoded(
            'kdf_salt',
            'The backup key-derivation salt is missing.',
          ).length !=
          EntitlementCrypto.backupSaltBytes) {
        throw const LocalBackupException(
          'corruptEnvelope',
          'The backup key-derivation salt is invalid.',
        );
      }
      for (final key in const ['dek_wrap_nonce', 'nonce']) {
        if (decoded(key, 'The backup envelope is missing a nonce.').length !=
            EntitlementCrypto.backupNonceBytes) {
          throw const LocalBackupException(
            'corruptEnvelope',
            'The backup envelope has an invalid nonce.',
          );
        }
      }
      if (decoded('wrapped_dek', 'The backup DEK is missing.').length !=
          EntitlementCrypto.backupNonceBytes +
              EntitlementCrypto.backupDekBytes +
              EntitlementCrypto.backupTagBytes) {
        throw const LocalBackupException(
          'corruptEnvelope',
          'The wrapped backup key is invalid.',
        );
      }
      if (decoded('ciphertext', 'The backup payload is missing.').length <
          EntitlementCrypto.backupTagBytes) {
        throw const LocalBackupException(
          'corruptEnvelope',
          'The encrypted backup payload is invalid.',
        );
      }
    } on FormatException {
      throw const LocalBackupException(
        'corruptEnvelope',
        'The backup envelope is damaged.',
      );
    }
  }

  _BackupHeader _parseHeader(String backupText) {
    Object? decoded;
    try {
      decoded = jsonDecode(backupText);
    } catch (_) {
      throw const LocalBackupException(
        'invalidFormat',
        'This file is not a valid factory backup.',
      );
    }
    if (decoded is! Map || decoded['format'] != format) {
      throw const LocalBackupException(
        'invalidFormat',
        'This file is not a valid factory backup.',
      );
    }
    final version = decoded['formatVersion'];
    if (version is! int) {
      throw const LocalBackupException(
        'invalidFormat',
        'This file is not a valid factory backup.',
      );
    }
    if (version != formatVersion) {
      throw const LocalBackupException(
        'unsupportedVersion',
        'This backup format version is not supported.',
      );
    }
    final factoryId = decoded['factoryId'];
    if (factoryId is! String || factoryId.isEmpty) {
      throw const LocalBackupException(
        'invalidFormat',
        'This file is not a valid factory backup.',
      );
    }
    final schemaVersion = decoded['schemaVersion'];
    if (schemaVersion is! int) {
      throw const LocalBackupException(
        'invalidFormat',
        'This file is not a valid factory backup.',
      );
    }
    final createdAt = DateTime.tryParse(
      decoded['createdAt'] is String ? decoded['createdAt']! as String : '',
    );
    final payload = decoded['payload'];
    final declaredVersion = decoded['envelopeVersion'];
    final payloadVersion = payload is Map ? payload['envelopeVersion'] : null;
    final envelopeVersion = payloadVersion is int
        ? payloadVersion
        : declaredVersion is int
        ? declaredVersion
        : EntitlementCrypto.legacyBackupEnvelopeVersion;
    if (envelopeVersion != EntitlementCrypto.legacyBackupEnvelopeVersion &&
        envelopeVersion != EntitlementCrypto.backupEnvelopeVersion) {
      throw const LocalBackupException(
        'unsupportedEnvelope',
        'This backup envelope version is not supported.',
      );
    }
    return _BackupHeader(
      formatVersion: version,
      schemaVersion: schemaVersion,
      factoryId: factoryId,
      createdAt:
          createdAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      envelopeVersion: envelopeVersion,
      isPortable: envelopeVersion == EntitlementCrypto.backupEnvelopeVersion,
      raw: decoded,
    );
  }

  Future<String?> _currentFactoryId() async {
    final rows = await _database.database.query(
      'factory_profile',
      columns: ['factory_id'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.single['factory_id'] as String?;
  }

  Future<Set<String>> _existingTables() async {
    final rows = await _database.database.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table'",
    );
    return rows.map((row) => row['name']! as String).toSet();
  }

  Map<String, Object?> _encodeRow(Map<String, Object?> row) {
    return row.map((key, value) {
      if (value is List<int>) {
        return MapEntry(key, {'__blob__': base64Encode(value)});
      }
      return MapEntry(key, value);
    });
  }

  Map<String, Object?> _decodeRow(Map<String, Object?> row) {
    return row.map((key, value) {
      if (value is Map && value['__blob__'] is String) {
        return MapEntry(key, base64Decode(value['__blob__']! as String));
      }
      return MapEntry(key, value);
    });
  }

  Future<String> _sha256Hex(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return hash.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

class _BackupHeader {
  const _BackupHeader({
    required this.formatVersion,
    required this.schemaVersion,
    required this.factoryId,
    required this.createdAt,
    required this.envelopeVersion,
    required this.isPortable,
    required this.raw,
  });

  final int formatVersion;
  final int schemaVersion;
  final String factoryId;
  final DateTime createdAt;
  final int envelopeVersion;
  final bool isPortable;
  final Map raw;
}

class _PreparedBackup {
  const _PreparedBackup(this.tables);

  final Map<String, List<Map<String, Object?>>> tables;
}
