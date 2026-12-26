import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import 'account_models.dart';
import 'local_database.dart';

class AccountRepository {
  AccountRepository(this._localDatabase);

  static const String ownerPrincipalPermission = 'owner.full_access';
  static const String ownerSubscriptionPermission = 'owner.subscription';

  final LocalDatabase _localDatabase;

  Database get _db => _localDatabase.database;

  // ---------------------------------------------------------------------------
  // Platform administration settings and audit
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>?> readAdminSettings() async {
    final rows = await _db.query('platform_admin_settings', limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<bool> isAdminUsernameTaken(String username) async {
    final rows = await _db.query(
      'platform_admin_settings',
      columns: ['id'],
      where: 'lower(admin_username) = ?',
      whereArgs: [username.toLowerCase()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> writeAdminSettings({
    required String adminUsername,
    required CredentialVerifier credential,
    required String issuerPublicKey,
    required String now,
  }) async {
    await _db.insert('platform_admin_settings', {
      'id': 1,
      'admin_name': adminUsername,
      'admin_username': adminUsername,
      'credential_salt': credential.salt,
      'credential_hash': credential.hash,
      'credential_iterations': credential.iterations,
      'issuer_public_key': issuerPublicKey,
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> updateAdminPassphrase({
    required CredentialVerifier credential,
    required String now,
  }) async {
    await _db.update(
      'platform_admin_settings',
      {
        'credential_salt': credential.salt,
        'credential_hash': credential.hash,
        'credential_iterations': credential.iterations,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [1],
    );
  }

  Future<void> recordPlatformAudit({
    required String? accountId,
    required String actor,
    required String action,
    required bool success,
    String? failureReason,
    Map<String, Object?> details = const {},
    required String occurredAt,
  }) async {
    await _db.insert('platform_audit_events', {
      'id': _newId(),
      'account_id': accountId,
      'actor': actor,
      'action': action,
      'result': success ? 'SUCCESS' : 'FAILURE',
      'failure_reason': failureReason,
      'details_json': jsonEncode(details),
      'occurred_at': occurredAt,
    });
  }

  Future<List<PlatformAuditEvent>> platformAudit(String accountId) async {
    final rows = await _db.query(
      'platform_audit_events',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'occurred_at DESC, id DESC',
    );
    return rows.map((row) {
      final decoded = jsonDecode(row['details_json']! as String);
      final details = decoded is Map
          ? decoded.map((key, value) => MapEntry(key.toString(), value))
          : <String, Object?>{};
      return PlatformAuditEvent.fromRow(row, details);
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Platform accounts and subscription history
  // ---------------------------------------------------------------------------

  Future<void> createPlatformAccount({
    required PlatformAccountRecord account,
    required SubscriptionPeriodRecord period,
  }) async {
    await _db.transaction((txn) async {
      await txn.insert('platform_accounts', {
        'id': account.id,
        'factory_id': account.factoryId,
        'owner_name': account.ownerName,
        'owner_email': account.ownerEmail,
        'factory_name': account.factoryName,
        'activation_state': account.isActivated
            ? 'ACTIVE'
            : 'PENDING_ACTIVATION',
        'suspension_state': account.isSuspended ? 'SUSPENDED' : 'NONE',
        'created_at': account.createdAt.toUtc().toIso8601String(),
        'created_by': account.createdBy,
        'activated_at': account.activatedAt?.toUtc().toIso8601String(),
        'suspended_at': account.suspendedAt?.toUtc().toIso8601String(),
        'last_sync_at': account.lastSyncAt?.toUtc().toIso8601String(),
        'last_sync_status': account.lastSyncStatus,
        'last_device_revision': account.lastDeviceRevision,
        'credential_salt': account.credentialSalt,
        'credential_hash': account.credentialHash,
        'credential_iterations': account.credentialIterations,
        'updated_at': account.updatedAt.toUtc().toIso8601String(),
      });
      await _insertPeriod(txn, period);
    });
  }

  Future<PlatformAccountRecord?> platformAccountById(String id) async {
    final rows = await _db.query(
      'platform_accounts',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : PlatformAccountRecord.fromRow(rows.single);
  }

  Future<PlatformAccountRecord?> platformAccountByEmail(String email) async {
    final rows = await _db.query(
      'platform_accounts',
      where: 'lower(owner_email) = lower(?)',
      whereArgs: [email],
      limit: 1,
    );
    return rows.isEmpty ? null : PlatformAccountRecord.fromRow(rows.single);
  }

  Future<PlatformAccountRecord?> platformAccountByFactory(
    String factoryId,
  ) async {
    final rows = await _db.query(
      'platform_accounts',
      where: 'factory_id = ?',
      whereArgs: [factoryId],
      limit: 1,
    );
    return rows.isEmpty ? null : PlatformAccountRecord.fromRow(rows.single);
  }

  Future<PlatformAccountRecord?> platformAccountByFactoryName(
    String factoryName,
  ) async {
    final rows = await _db.query(
      'platform_accounts',
      where: 'lower(factory_name) = lower(?)',
      whereArgs: [factoryName.trim()],
      limit: 1,
    );
    return rows.isEmpty ? null : PlatformAccountRecord.fromRow(rows.single);
  }

  Future<List<PlatformAccountRecord>> platformAccounts() async {
    final rows = await _db.query(
      'platform_accounts',
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(PlatformAccountRecord.fromRow).toList();
  }

  Future<void> markAccountActivated({
    required String accountId,
    required String activatedAt,
    required String updatedAt,
  }) async {
    await _db.update(
      'platform_accounts',
      {
        'activation_state': 'ACTIVE',
        'activated_at': activatedAt,
        'updated_at': updatedAt,
      },
      where: 'id = ?',
      whereArgs: [accountId],
    );
  }

  Future<void> setAccountSuspended({
    required String accountId,
    required bool suspended,
    required String? suspendedAt,
    required String updatedAt,
  }) async {
    await _db.update(
      'platform_accounts',
      {
        'suspension_state': suspended ? 'SUSPENDED' : 'NONE',
        'suspended_at': suspendedAt,
        'updated_at': updatedAt,
      },
      where: 'id = ?',
      whereArgs: [accountId],
    );
  }

  Future<List<SubscriptionPeriodRecord>> subscriptionHistory(
    String accountId,
  ) async {
    final rows = await _db.query(
      'subscription_periods',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'sequence ASC',
    );
    return rows.map(SubscriptionPeriodRecord.fromRow).toList();
  }

  Future<SubscriptionPeriodRecord?> latestSubscriptionPeriod(
    String accountId,
  ) async {
    final rows = await _db.query(
      'subscription_periods',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'sequence DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : SubscriptionPeriodRecord.fromRow(rows.single);
  }

  Future<int> nextEntitlementRevision(String accountId) async {
    final result = await _db.rawQuery(
      'SELECT COALESCE(MAX(revision), 0) + 1 AS next FROM platform_entitlements WHERE account_id = ?',
      [accountId],
    );
    return (result.single['next'] as int?) ?? 1;
  }

  Future<void> insertPlatformEntitlement(
    PlatformEntitlementRecord record,
  ) async {
    await _db.insert('platform_entitlements', {
      'package_id': record.packageId,
      'account_id': record.accountId,
      'revision': record.revision,
      'kind': entitlementKindValue(record.kind),
      'status_snapshot': entitlementStateValue(record.statusSnapshot),
      'payload_json': record.payloadJson,
      'signature': record.signature,
      'issued_at': record.issuedAt.toUtc().toIso8601String(),
      'issued_by': record.issuedBy,
    });
  }

  Future<List<PlatformEntitlementRecord>> platformEntitlements(
    String accountId,
  ) async {
    final rows = await _db.query(
      'platform_entitlements',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'revision DESC',
    );
    return rows.map(PlatformEntitlementRecord.fromRow).toList();
  }

  Future<PlatformEntitlementRecord?> latestPlatformEntitlement(
    String accountId,
  ) async {
    final rows = await _db.query(
      'platform_entitlements',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'revision DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : PlatformEntitlementRecord.fromRow(rows.single);
  }

  Future<void> addRenewalPeriod({
    required SubscriptionPeriodRecord period,
    required bool clearSuspension,
    required String updatedAt,
  }) async {
    await _db.transaction((txn) async {
      await _insertPeriod(txn, period);
      final values = <String, Object?>{
        'activation_state': 'ACTIVE',
        'updated_at': updatedAt,
        if (clearSuspension) 'suspension_state': 'NONE',
        if (clearSuspension) 'suspended_at': null,
      };
      await txn.update(
        'platform_accounts',
        values,
        where: 'id = ?',
        whereArgs: [period.accountId],
      );
    });
  }

  Future<void> _insertPeriod(
    DatabaseExecutor txn,
    SubscriptionPeriodRecord period,
  ) async {
    await txn.insert('subscription_periods', {
      'id': period.id,
      'account_id': period.accountId,
      'sequence': period.sequence,
      'start_date': formatDateOnly(period.startDate),
      'end_date': formatDateOnly(period.endDate),
      'created_at': period.createdAt.toUtc().toIso8601String(),
      'created_by': period.createdBy,
      'reason': period.reason,
      'entitlement_revision': period.entitlementRevision,
    });
  }

  // ---------------------------------------------------------------------------
  // Owner-side account, entitlement application, session persistence
  // ---------------------------------------------------------------------------

  Future<bool> hasOwnerAccount() async {
    final rows = await _db.query('owner_accounts', limit: 1);
    return rows.isNotEmpty;
  }

  Future<OwnerAccountRecord?> ownerAccount() async {
    final rows = await _db.query('owner_accounts', limit: 1);
    return rows.isEmpty ? null : OwnerAccountRecord.fromRow(rows.single);
  }

  Future<void> provisionOwner({
    required OwnerAccountRecord account,
    required String principalId,
    required String packageId,
    required int revision,
    required String kind,
    required String payloadJson,
    required String signature,
    required String appliedAt,
  }) async {
    await _db.transaction((txn) async {
      final existingFactory = await txn.query(
        'factory_profile',
        columns: ['factory_id'],
        limit: 1,
      );
      if (existingFactory.isNotEmpty &&
          existingFactory.single['factory_id'] != account.factoryId) {
        throw StateError(
          'This device is already bound to another factory and cannot be '
          're-provisioned.',
        );
      }
      if (existingFactory.isEmpty) {
        await txn.insert('factory_profile', {
          'id': 1,
          'factory_id': account.factoryId,
          'factory_name': account.factoryName,
          'address': '',
          'phone': '',
          'timezone': 'UTC',
          'updated_at': account.provisionedAt.toUtc().toIso8601String(),
        });
      }
      await txn.insert('owner_accounts', {
        'account_id': account.accountId,
        'factory_id': account.factoryId,
        'owner_name': account.ownerName,
        'owner_email': account.ownerEmail,
        'factory_name': account.factoryName,
        'subscription_start': formatDateOnly(account.subscriptionStart),
        'subscription_end': formatDateOnly(account.subscriptionEnd),
        'entitlement_state': entitlementStateValue(account.entitlementState),
        'entitlement_revision': account.entitlementRevision,
        'last_entitlement_at': account.lastEntitlementAt
            .toUtc()
            .toIso8601String(),
        'last_verified_at': account.lastVerifiedAt.toUtc().toIso8601String(),
        'credential_salt': account.credentialSalt,
        'credential_hash': account.credentialHash,
        'credential_iterations': account.credentialIterations,
        'provisioned_at': account.provisionedAt.toUtc().toIso8601String(),
        'updated_at': account.updatedAt.toUtc().toIso8601String(),
      });
      await txn.insert('local_principals', {
        'id': principalId,
        'factory_id': account.factoryId,
        'subject': account.ownerEmail.toLowerCase(),
        'role': 'OWNER',
        'active': 1,
        'created_at': account.provisionedAt.toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final permission in [
        ownerPrincipalPermission,
        ownerSubscriptionPermission,
      ]) {
        await txn.insert('permission_grants', {
          'principal_id': principalId,
          'permission_code': permission,
          'granted_by': principalId,
          'granted_at': account.provisionedAt.toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await _insertApplied(txn, {
        'package_id': packageId,
        'account_id': account.accountId,
        'factory_id': account.factoryId,
        'revision': revision,
        'kind': kind,
        'payload_json': payloadJson,
        'signature': signature,
        'result': 'APPLIED',
        'applied_at': appliedAt,
      });
      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': principalId,
        'action': 'OWNER_PROVISIONED',
        'entity_type': 'owner_account',
        'entity_id': account.accountId,
        'details_json': jsonEncode({
          'factory_id': account.factoryId,
          'revision': revision,
          'package_id': packageId,
          'subscription_start': formatDateOnly(account.subscriptionStart),
          'subscription_end': formatDateOnly(account.subscriptionEnd),
        }),
        'occurred_at': appliedAt,
      });
    });
  }

  /// One-time local Owner bootstrap authorized by a verified Lease.
  ///
  /// The caller has already verified the Lease, Factory Binding and device
  /// identity. This method only enforces the local single-account invariant
  /// atomically; it stores no setup package.
  Future<void> bootstrapOwner({
    required OwnerAccountRecord account,
    required String principalId,
    required String appliedAt,
  }) async {
    await _db.transaction((txn) async {
      final existingOwner = await txn.query(
        'owner_accounts',
        columns: ['account_id'],
        limit: 1,
      );
      if (existingOwner.isNotEmpty) {
        throw StateError(
          'This device already contains a provisioned factory account.',
        );
      }
      final existingFactory = await txn.query(
        'factory_profile',
        columns: ['factory_id'],
        limit: 1,
      );
      if (existingFactory.isNotEmpty &&
          existingFactory.single['factory_id'] != account.factoryId) {
        throw StateError(
          'This device is already bound to another factory and cannot be '
          're-provisioned.',
        );
      }
      if (existingFactory.isEmpty) {
        await txn.insert('factory_profile', {
          'id': 1,
          'factory_id': account.factoryId,
          'factory_name': account.factoryName,
          'address': '',
          'phone': '',
          'timezone': 'UTC',
          'updated_at': account.provisionedAt.toUtc().toIso8601String(),
        });
      }
      await txn.insert('owner_accounts', {
        'account_id': account.accountId,
        'factory_id': account.factoryId,
        'owner_name': account.ownerName,
        'owner_email': account.ownerEmail,
        'factory_name': account.factoryName,
        'subscription_start': formatDateOnly(account.subscriptionStart),
        'subscription_end': formatDateOnly(account.subscriptionEnd),
        'entitlement_state': entitlementStateValue(account.entitlementState),
        'entitlement_revision': account.entitlementRevision,
        'last_entitlement_at': account.lastEntitlementAt
            .toUtc()
            .toIso8601String(),
        'last_verified_at': account.lastVerifiedAt.toUtc().toIso8601String(),
        'credential_salt': account.credentialSalt,
        'credential_hash': account.credentialHash,
        'credential_iterations': account.credentialIterations,
        'provisioned_at': account.provisionedAt.toUtc().toIso8601String(),
        'updated_at': account.updatedAt.toUtc().toIso8601String(),
      });
      await txn.insert('local_principals', {
        'id': principalId,
        'factory_id': account.factoryId,
        'subject': account.ownerEmail.toLowerCase(),
        'role': 'OWNER',
        'active': 1,
        'created_at': account.provisionedAt.toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final permission in [
        ownerPrincipalPermission,
        ownerSubscriptionPermission,
      ]) {
        await txn.insert('permission_grants', {
          'principal_id': principalId,
          'permission_code': permission,
          'granted_by': principalId,
          'granted_at': account.provisionedAt.toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': principalId,
        'action': 'OWNER_BOOTSTRAPPED',
        'entity_type': 'owner_account',
        'entity_id': account.accountId,
        'details_json': jsonEncode({
          'factory_id': account.factoryId,
          'subscription_start': formatDateOnly(account.subscriptionStart),
          'subscription_end': formatDateOnly(account.subscriptionEnd),
        }),
        'occurred_at': appliedAt,
      });
    });
  }

  Future<void> applyOwnerEntitlement({
    required String accountId,
    required DateTime subscriptionStart,
    required DateTime subscriptionEnd,
    required EntitlementState state,
    required int revision,
    required DateTime appliedAt,
    required String packageId,
    required String kind,
    required String payloadJson,
    required String signature,
    required String actorPrincipalId,
  }) async {
    final nowIso = appliedAt.toUtc().toIso8601String();
    await _db.transaction((txn) async {
      await txn.update(
        'owner_accounts',
        {
          'subscription_start': formatDateOnly(subscriptionStart),
          'subscription_end': formatDateOnly(subscriptionEnd),
          'entitlement_state': entitlementStateValue(state),
          'entitlement_revision': revision,
          'last_entitlement_at': nowIso,
          'last_verified_at': nowIso,
          'updated_at': nowIso,
        },
        where: 'account_id = ?',
        whereArgs: [accountId],
      );
      await _insertApplied(txn, {
        'package_id': packageId,
        'account_id': accountId,
        'factory_id': null,
        'revision': revision,
        'kind': kind,
        'payload_json': payloadJson,
        'signature': signature,
        'result': 'APPLIED',
        'applied_at': nowIso,
      });
      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': actorPrincipalId,
        'action': 'ENTITLEMENT_APPLIED',
        'entity_type': 'owner_account',
        'entity_id': accountId,
        'details_json': jsonEncode({
          'package_id': packageId,
          'revision': revision,
          'kind': kind,
          'state': entitlementStateValue(state),
          'subscription_start': formatDateOnly(subscriptionStart),
          'subscription_end': formatDateOnly(subscriptionEnd),
        }),
        'occurred_at': nowIso,
      });
    });
  }

  Future<void> recordOwnerAudit({
    required String? actorPrincipalId,
    required String action,
    required String entityId,
    required Map<String, Object?> details,
    required DateTime occurredAt,
  }) async {
    await _db.insert('audit_events', {
      'id': _newId(),
      'actor_id': actorPrincipalId,
      'action': action,
      'entity_type': 'owner_account',
      'entity_id': entityId,
      'details_json': jsonEncode(details),
      'occurred_at': occurredAt.toUtc().toIso8601String(),
    });
  }

  /// Replaces only the local password verifier. The salt/hash/iterations are
  /// regenerated by the caller, so the previous password stops working on the
  /// next offline sign-in while every other account field is preserved.
  Future<void> updateOwnerCredential({
    required String accountId,
    required CredentialVerifier credential,
    required String updatedAt,
  }) async {
    await _db.update(
      'owner_accounts',
      {
        'credential_salt': credential.salt,
        'credential_hash': credential.hash,
        'credential_iterations': credential.iterations,
        'updated_at': updatedAt,
      },
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
  }

  Future<void> touchOwnerVerification(
    String accountId,
    DateTime verifiedAt,
  ) async {
    await _db.update(
      'owner_accounts',
      {
        'last_verified_at': verifiedAt.toUtc().toIso8601String(),
        'updated_at': verifiedAt.toUtc().toIso8601String(),
      },
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
  }

  Future<void> recordRejectedEntitlement({
    required String? packageId,
    required String? accountId,
    required String? factoryId,
    required int? revision,
    required String? kind,
    required String? payloadJson,
    required String? signature,
    required String failureReason,
    required DateTime appliedAt,
  }) async {
    await _db.insert('applied_entitlements', {
      'id': _newId(),
      'package_id': packageId,
      'account_id': accountId,
      'factory_id': factoryId,
      'revision': revision,
      'kind': kind,
      'payload_json': payloadJson,
      'signature': signature,
      'result': 'REJECTED',
      'failure_reason': failureReason,
      'applied_at': appliedAt.toUtc().toIso8601String(),
    });
  }

  Future<void> _insertApplied(
    DatabaseExecutor txn,
    Map<String, Object?> values,
  ) async {
    await txn.insert('applied_entitlements', {'id': _newId(), ...values});
  }

  Future<List<AppliedEntitlementRecord>> appliedEntitlements() async {
    final rows = await _db.query(
      'applied_entitlements',
      orderBy: 'applied_at DESC, id DESC',
    );
    return rows.map(AppliedEntitlementRecord.fromRow).toList();
  }

  Future<bool> hasAppliedRevision(String accountId, int revision) async {
    final rows = await _db.query(
      'applied_entitlements',
      where: "account_id = ? AND revision = ? AND result = 'APPLIED'",
      whereArgs: [accountId, revision],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> hasAppliedPackage(String packageId) async {
    final rows = await _db.query(
      'applied_entitlements',
      where: "package_id = ? AND result = 'APPLIED'",
      whereArgs: [packageId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  // ---------------------------------------------------------------------------
  // Sessions
  // ---------------------------------------------------------------------------

  Future<void> insertSession({
    required String id,
    required String accountId,
    required String tokenHash,
    required String now,
  }) async {
    await _db.insert('auth_sessions', {
      'id': id,
      'account_id': accountId,
      'role': 'OWNER',
      'token_hash': tokenHash,
      'created_at': now,
      'last_seen_at': now,
    });
  }

  Future<Map<String, Object?>?> sessionByTokenHash(String tokenHash) async {
    final rows = await _db.query(
      'auth_sessions',
      where: 'token_hash = ? AND revoked_at IS NULL',
      whereArgs: [tokenHash],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> touchSession(String id, String now) async {
    await _db.update(
      'auth_sessions',
      {'last_seen_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> revokeSession(String id, String now) async {
    await _db.update(
      'auth_sessions',
      {'revoked_at': now},
      where: 'id = ? AND revoked_at IS NULL',
      whereArgs: [id],
    );
  }

  Future<void> revokeAllSessions(String accountId, String now) async {
    await _db.update(
      'auth_sessions',
      {'revoked_at': now},
      where: 'account_id = ? AND revoked_at IS NULL',
      whereArgs: [accountId],
    );
  }

  /// Keeps the session that is changing the password signed in while forcing
  /// every other device/session to sign in again with the new password.
  Future<void> revokeOtherSessions({
    required String accountId,
    required String keepSessionId,
    required String now,
  }) async {
    await _db.update(
      'auth_sessions',
      {'revoked_at': now},
      where: 'account_id = ? AND id <> ? AND revoked_at IS NULL',
      whereArgs: [accountId, keepSessionId],
    );
  }

  // ---------------------------------------------------------------------------
  // Metadata, factory, and owner audit
  // ---------------------------------------------------------------------------

  Future<String?> readMetadata(String key) async {
    final rows = await _db.query(
      'local_metadata',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String?;
  }

  Future<void> writeMetadata(String key, String value) async {
    await _db.insert('local_metadata', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, Object?>?> factoryProfile() async {
    final rows = await _db.query('factory_profile', limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<List<Map<String, Object?>>> ownerAuditEvents() async {
    return _db.query('audit_events', orderBy: 'occurred_at DESC, id DESC');
  }

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}
