import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../data/account_models.dart';
import '../data/local_database.dart';
import 'clock.dart';
import 'entitlement_crypto.dart';
import 'local_authorization.dart';
import 'local_permissions.dart';

/// User-facing identity error with a stable code for localized presentation.
class LocalIdentityException implements Exception {
  const LocalIdentityException(this.code, this.message);

  final String code;
  final String message;

  /// Localization key for this error, resolved by the UI through `tr`.
  String get messageKey => 'identityError_$code';

  @override
  String toString() => message;
}

/// A local invitation. The plaintext code is returned only from
/// [LocalIdentityService.createInvitation] and is never stored.
class LocalInvitation {
  const LocalInvitation({
    required this.id,
    required this.role,
    required this.status,
    required this.permissions,
    required this.createdAt,
    required this.expiresAt,
    required this.revokedAt,
    required this.redeemedAt,
    this.code,
  });

  final String id;
  final String role;
  final String status;
  final List<String> permissions;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? revokedAt;
  final DateTime? redeemedAt;

  /// Present only on the result of `createInvitation`.
  final String? code;

  bool isExpiredAt(DateTime now) =>
      status == 'ACTIVE' && !now.isBefore(expiresAt);
}

/// An owner-managed local principal shown in the team management screen.
///
/// Deliberately excludes password verifiers and any secret material.
class LocalPrincipalSummary {
  const LocalPrincipalSummary({
    required this.id,
    required this.subject,
    required this.role,
    required this.active,
    required this.permissions,
    required this.createdAt,
  });

  final String id;
  final String subject;
  final String role;
  final bool active;
  final List<String> permissions;
  final DateTime createdAt;

  bool get isEmployee => role == 'EMPLOYEE';
  bool get isCustomer => role == 'CUSTOMER';
}

/// The signed-in local employee or customer principal.
class LocalPrincipalSession {
  const LocalPrincipalSession({
    required this.principalId,
    required this.subject,
    required this.role,
    required this.permissions,
  });

  final String principalId;
  final String subject;
  final String role;
  final Set<String> permissions;

  ActorContext get actor => ActorContext(principalId: principalId);
}

/// Local employee/customer identity built on the existing
/// `local_principals` and `permission_grants` tables.
///
/// Business rules implemented here:
/// - Only an actor holding [LocalPermissions.identityManage] (the owner
///   wildcard satisfies it) may create, list, or revoke invitations.
/// - Employee invitations may carry only codes from
///   [LocalPermissions.employeeAssignable]; customer invitations are pinned
///   to [LocalPermissions.customerAssignable]. Neither can ever grant the
///   owner wildcard, subscription management, or platform-administrator
///   authority.
/// - Invitations are single-use, expire exactly 24 hours after creation, and
///   can be revoked. Expired, revoked, and redeemed invitations are rejected.
/// - Passwords are stored as PBKDF2-HMAC-SHA256 verifiers through the existing
///   [EntitlementCrypto] implementation; plaintext passwords are never stored.
/// - Local login is rate-limited to 5 failed attempts per subject in a rolling
///   10-minute window. This is a best-effort local control: a device owner who
///   can modify the application or database can bypass it, and the
///   implementation does not claim otherwise.
class LocalIdentityService {
  LocalIdentityService({
    required LocalDatabase database,
    required EntitlementCrypto crypto,
    required Clock clock,
    LocalAuthorizationService? authorization,
    LocalActorHolder? holder,
  }) : _database = database,
       // ignore: prefer_initializing_formals
       _crypto = crypto,
       // ignore: prefer_initializing_formals
       _clock = clock,
       _authorization = authorization ?? LocalAuthorizationService(database),
       // ignore: prefer_initializing_formals
       _holder = holder;

  static const Duration invitationLifetime = Duration(hours: 24);
  static const int maxFailedAttempts = 5;
  static const Duration throttleWindow = Duration(minutes: 10);

  final LocalDatabase _database;
  final EntitlementCrypto _crypto;
  final Clock _clock;
  final LocalAuthorizationService _authorization;
  final LocalActorHolder? _holder;

  /// Creates a 24-hour single-use invitation. Returns the plaintext code so
  /// the owner can hand it to the employee/customer; only its SHA-256 hash is
  /// persisted.
  Future<LocalInvitation> createInvitation({
    required String role,
    List<String> permissions = const [],
  }) async {
    final normalizedRole = role.trim().toUpperCase();
    if (normalizedRole != 'EMPLOYEE' && normalizedRole != 'CUSTOMER') {
      throw const LocalIdentityException(
        'invalid_role',
        'Only employee or customer invitations can be created locally.',
      );
    }
    final actor = await _authorization.require(LocalPermissions.identityManage);
    final granted = normalizedRole == 'EMPLOYEE'
        ? [...permissions]
        : [...LocalPermissions.customerAssignable];
    if (normalizedRole == 'EMPLOYEE') {
      if (granted.isEmpty) {
        throw const LocalIdentityException(
          'permissions_required',
          'Select at least one permission for the employee.',
        );
      }
      for (final code in granted) {
        if (!LocalPermissions.isAssignableToEmployee(code)) {
          throw LocalIdentityException(
            'permission_not_assignable',
            'The permission "$code" cannot be assigned to an employee.',
          );
        }
      }
    }
    if (granted.any((code) => code == LocalPermissions.ownerWildcard)) {
      throw const LocalIdentityException(
        'permission_not_assignable',
        'The owner permission cannot be delegated.',
      );
    }

    final now = _clock.now();
    final expiresAt = now.add(invitationLifetime);
    final code = _randomCode();
    final codeHash = await _hashCode(code);
    final id = _newId('invitation');
    final factoryRow = await _database.database.query(
      'factory_profile',
      columns: ['factory_id'],
      limit: 1,
    );
    if (factoryRow.isEmpty) {
      throw const LocalIdentityException(
        'factory_not_provisioned',
        'Provision a factory account before creating invitations.',
      );
    }
    final factoryId = factoryRow.single['factory_id']! as String;
    await _database.database.insert('local_invitations', {
      'id': id,
      'factory_id': factoryId,
      'role': normalizedRole,
      'code_hash': codeHash,
      'status': 'ACTIVE',
      'permissions_json': jsonEncode(granted),
      'created_by': actor.principalId,
      'created_at': now.toIso8601String(),
      'expires_at': expiresAt.toIso8601String(),
    });
    await _recordAudit(
      actorId: actor.principalId,
      action: 'LOCAL_INVITATION_CREATED',
      entityId: id,
      details: {'role': normalizedRole, 'permissions': granted},
    );
    return LocalInvitation(
      id: id,
      role: normalizedRole,
      status: 'ACTIVE',
      permissions: granted,
      createdAt: now,
      expiresAt: expiresAt,
      revokedAt: null,
      redeemedAt: null,
      code: code,
    );
  }

  /// Lists invitations for the owner. Expiry is derived from the clock; the
  /// stored status is never rewritten merely because time passed.
  Future<List<LocalInvitation>> invitations() async {
    await _authorization.require(LocalPermissions.identityManage);
    final rows = await _database.database.query(
      'local_invitations',
      orderBy: 'created_at DESC',
    );
    return rows.map(_invitationFrom).toList();
  }

  /// Lists owner-managed employees and customers for this device/factory.
  ///
  /// The wildcard owner principal is intentionally excluded: it is managed by
  /// the provisioning/subscription flow, not by team management.
  Future<List<LocalPrincipalSummary>> principals() async {
    await _authorization.require(LocalPermissions.identityManage);
    final rows = await _database.database.query(
      'local_principals',
      where: "role IN ('EMPLOYEE', 'CUSTOMER')",
      orderBy: 'role ASC, subject ASC',
    );
    final result = <LocalPrincipalSummary>[];
    for (final row in rows) {
      final grants = await _authorization.grantedPermissions(
        row['id']! as String,
      );
      result.add(_principalFrom(row, grants.toList()..sort()));
    }
    return result;
  }

  /// Activates or deactivates an employee/customer principal.
  ///
  /// Deactivation is immediate at the repository boundary because every
  /// guarded call re-reads the principal's `active` flag. No business data is
  /// deleted; history and audit records remain intact.
  Future<void> setPrincipalActive({
    required String principalId,
    required bool active,
  }) async {
    final actor = await _authorization.require(LocalPermissions.identityManage);
    final rows = await _database.database.query(
      'local_principals',
      where: 'id = ?',
      whereArgs: [principalId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const LocalIdentityException(
        'principal_not_found',
        'The account was not found on this device.',
      );
    }
    final role = rows.single['role']! as String;
    if (role == 'OWNER') {
      throw const LocalIdentityException(
        'owner_not_manageable',
        'The factory owner account cannot be changed here.',
      );
    }
    final updated = await _database.database.update(
      'local_principals',
      {'active': active ? 1 : 0},
      where: 'id = ?',
      whereArgs: [principalId],
    );
    if (updated != 1) {
      throw const LocalIdentityException(
        'principal_not_found',
        'The account was not found on this device.',
      );
    }
    await _recordAudit(
      actorId: actor.principalId,
      action: active
          ? 'LOCAL_PRINCIPAL_ACTIVATED'
          : 'LOCAL_PRINCIPAL_DEACTIVATED',
      entityId: principalId,
      details: {'role': role},
    );
  }

  /// Replaces the granular permission grants of an employee principal.
  ///
  /// Customers keep their pinned catalog-only grants; the owner wildcard,
  /// subscription management, and platform-administrator authority can never
  /// be granted here.
  Future<void> updatePrincipalPermissions({
    required String principalId,
    required List<String> permissions,
  }) async {
    final actor = await _authorization.require(LocalPermissions.identityManage);
    final rows = await _database.database.query(
      'local_principals',
      where: 'id = ?',
      whereArgs: [principalId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const LocalIdentityException(
        'principal_not_found',
        'The account was not found on this device.',
      );
    }
    final role = rows.single['role']! as String;
    if (role != 'EMPLOYEE') {
      throw const LocalIdentityException(
        'role_not_permission_managed',
        'Only employee permissions can be changed here.',
      );
    }
    final granted = permissions.toSet().toList();
    if (granted.isEmpty) {
      throw const LocalIdentityException(
        'permissions_required',
        'Select at least one permission for the employee.',
      );
    }
    for (final code in granted) {
      if (!LocalPermissions.isAssignableToEmployee(code)) {
        throw LocalIdentityException(
          'permission_not_assignable',
          'The permission "$code" cannot be assigned to an employee.',
        );
      }
    }
    final now = _clock.now();
    await _database.database.transaction((txn) async {
      await txn.delete(
        'permission_grants',
        where: 'principal_id = ?',
        whereArgs: [principalId],
      );
      for (final code in granted) {
        await txn.insert('permission_grants', {
          'principal_id': principalId,
          'permission_code': code,
          'granted_by': actor.principalId,
          'granted_at': now.toIso8601String(),
        });
      }
    });
    await _recordAudit(
      actorId: actor.principalId,
      action: 'LOCAL_PRINCIPAL_PERMISSIONS_UPDATED',
      entityId: principalId,
      details: {'permissions': granted..sort()},
    );
  }

  /// Revokes an active invitation. Redeemed invitations are never revoked
  /// (the principal already exists); a reason is recorded in the audit log.
  Future<void> revokeInvitation(String invitationId) async {
    final actor = await _authorization.require(LocalPermissions.identityManage);
    final rows = await _database.database.query(
      'local_invitations',
      where: 'id = ?',
      whereArgs: [invitationId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const LocalIdentityException(
        'invitation_not_found',
        'The invitation was not found on this device.',
      );
    }
    final status = rows.single['status']! as String;
    if (status != 'ACTIVE') {
      throw LocalIdentityException(
        status == 'REDEEMED' ? 'invitation_redeemed' : 'invitation_revoked',
        status == 'REDEEMED'
            ? 'A redeemed invitation cannot be revoked.'
            : 'The invitation is already revoked.',
      );
    }
    final now = _clock.now();
    final updated = await _database.database.update(
      'local_invitations',
      {'status': 'REVOKED', 'revoked_at': now.toIso8601String()},
      where: 'id = ? AND status = ?',
      whereArgs: [invitationId, 'ACTIVE'],
    );
    if (updated != 1) {
      throw const LocalIdentityException(
        'invitation_revoked',
        'The invitation is already revoked.',
      );
    }
    await _recordAudit(
      actorId: actor.principalId,
      action: 'LOCAL_INVITATION_REVOKED',
      entityId: invitationId,
      details: const {},
    );
  }

  /// Redeems an invitation exactly once, creating the local principal,
  /// permission grants, and password verifier inside a single transaction.
  Future<LocalPrincipalSession> redeemInvitation({
    required String code,
    required String subject,
    required String password,
  }) async {
    await _authorization.requireSubscriptionAccess();
    final normalizedSubject = subject.trim().toLowerCase();
    if (normalizedSubject.length < 3) {
      throw const LocalIdentityException(
        'invalid_subject',
        'Enter a valid sign-in name.',
      );
    }
    if (password.length < 8) {
      throw const LocalIdentityException(
        'weak_password',
        'Use at least 8 characters for the password.',
      );
    }
    final codeHash = await _hashCode(code.trim());
    final now = _clock.now();
    final verifier = await _crypto.createPasswordVerifier(password);
    final principalId = _newId('principal');

    return _database.database.transaction((txn) async {
      final rows = await txn.query(
        'local_invitations',
        where: 'code_hash = ?',
        whereArgs: [codeHash],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const LocalIdentityException(
          'invitation_not_found',
          'The invitation code is not valid on this device.',
        );
      }
      final invitation = _invitationFrom(rows.single);
      if (invitation.status == 'REVOKED') {
        throw const LocalIdentityException(
          'invitation_revoked',
          'This invitation was revoked.',
        );
      }
      if (invitation.status == 'REDEEMED') {
        throw const LocalIdentityException(
          'invitation_redeemed',
          'This invitation has already been used.',
        );
      }
      if (!now.isBefore(invitation.expiresAt)) {
        throw const LocalIdentityException(
          'invitation_expired',
          'This invitation expired after 24 hours.',
        );
      }
      final existing = await txn.query(
        'local_principals',
        where: 'factory_id = ? AND subject = ?',
        whereArgs: [rows.single['factory_id'], normalizedSubject],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        throw const LocalIdentityException(
          'subject_taken',
          'That sign-in name is already in use on this device.',
        );
      }
      final role = invitation.role;
      await txn.insert('local_principals', {
        'id': principalId,
        'factory_id': rows.single['factory_id'],
        'subject': normalizedSubject,
        'role': role,
        'active': 1,
        'created_at': now.toIso8601String(),
      });
      for (final permission in invitation.permissions) {
        await txn.insert('permission_grants', {
          'principal_id': principalId,
          'permission_code': permission,
          'granted_by': rows.single['created_by'],
          'granted_at': now.toIso8601String(),
        });
      }
      await txn.insert('local_credentials', {
        'principal_id': principalId,
        'salt': verifier.salt,
        'hash': verifier.hash,
        'iterations': verifier.iterations,
        'updated_at': now.toIso8601String(),
      });
      final updated = await txn.update(
        'local_invitations',
        {
          'status': 'REDEEMED',
          'redeemed_principal_id': principalId,
          'redeemed_at': now.toIso8601String(),
        },
        where: 'id = ? AND status = ?',
        whereArgs: [invitation.id, 'ACTIVE'],
      );
      if (updated != 1) {
        throw const LocalIdentityException(
          'invitation_redeemed',
          'This invitation has already been used.',
        );
      }
      await txn.insert('audit_events', {
        'id': _newId('audit'),
        'actor_id': principalId,
        'action': 'LOCAL_INVITATION_REDEEMED',
        'entity_type': 'LOCAL_PRINCIPAL',
        'entity_id': principalId,
        'details_json': jsonEncode({'invitation': invitation.id, 'role': role}),
        'occurred_at': now.toIso8601String(),
      });
      return LocalPrincipalSession(
        principalId: principalId,
        subject: normalizedSubject,
        role: role,
        permissions: {...invitation.permissions},
      );
    });
  }

  /// Local password sign-in with persistent failure throttling.
  Future<LocalPrincipalSession> login({
    required String subject,
    required String password,
  }) async {
    final normalizedSubject = subject.trim().toLowerCase();
    final now = _clock.now();
    final failures = await _recentFailureCount(normalizedSubject, now);
    if (failures >= maxFailedAttempts) {
      throw LocalIdentityException(
        'login_throttled',
        'Too many failed sign-in attempts. Try again in '
            '${throttleWindow.inMinutes} minutes.',
      );
    }

    final rows = await _database.database.query(
      'local_principals',
      where: 'subject = ? AND active = 1',
      whereArgs: [normalizedSubject],
      limit: 1,
    );
    if (rows.isEmpty) {
      await _recordLoginAttempt(normalizedSubject, false, now);
      throw const LocalIdentityException(
        'invalid_credentials',
        'The sign-in name or password is incorrect.',
      );
    }
    final principal = rows.single;
    final principalId = principal['id']! as String;
    final credentialRows = await _database.database.query(
      'local_credentials',
      where: 'principal_id = ?',
      whereArgs: [principalId],
      limit: 1,
    );
    var valid = false;
    if (credentialRows.isNotEmpty) {
      final row = credentialRows.single;
      valid = await _crypto.verifyPassword(
        password,
        CredentialVerifier(
          salt: row['salt']! as String,
          hash: row['hash']! as String,
          iterations: row['iterations']! as int,
        ),
      );
    }
    if (!valid) {
      await _recordLoginAttempt(normalizedSubject, false, now);
      await _recordAudit(
        actorId: principalId,
        action: 'LOCAL_LOGIN_FAILED',
        entityId: principalId,
        details: const {'subject': 'redacted'},
      );
      throw const LocalIdentityException(
        'invalid_credentials',
        'The sign-in name or password is incorrect.',
      );
    }
    await _recordLoginAttempt(normalizedSubject, true, now);
    if (principal['role'] == 'OWNER') {
      // The owner session requires the subscription/entitlement flow; the
      // employee/customer sign-in must not create an ungated owner session.
      throw const LocalIdentityException(
        'owner_login_required',
        'Use the factory owner sign-in to manage this device.',
      );
    }
    final permissions = await _authorization.grantedPermissions(principalId);
    final session = LocalPrincipalSession(
      principalId: principalId,
      subject: normalizedSubject,
      role: principal['role']! as String,
      permissions: permissions,
    );
    _holder?.update(session.actor);
    await _recordAudit(
      actorId: principalId,
      action: 'LOCAL_LOGIN_SUCCEEDED',
      entityId: principalId,
      details: const {},
    );
    return session;
  }

  /// Clears the interactive actor; the owner flow uses its own session
  /// revocation in addition to this.
  Future<void> logout() async {
    _holder?.clear();
  }

  Future<int> _recentFailureCount(String subject, DateTime now) async {
    final since = now.subtract(throttleWindow).toIso8601String();
    final rows = await _database.database.rawQuery(
      'SELECT COUNT(*) AS count FROM local_login_attempts '
      'WHERE subject = ? AND success = 0 AND occurred_at >= ?',
      [subject, since],
    );
    return rows.single['count']! as int;
  }

  Future<void> _recordLoginAttempt(
    String subject,
    bool success,
    DateTime now,
  ) async {
    await _database.database.insert('local_login_attempts', {
      'id': _newId('attempt'),
      'subject': subject,
      'occurred_at': now.toIso8601String(),
      'success': success ? 1 : 0,
    });
  }

  Future<String> _hashCode(String code) async {
    final hash = await Sha256().hash(utf8.encode(code));
    return hash.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  String _randomCode() {
    final random = Random.secure();
    final bytes = List<int>.generate(9, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  String _newId(String prefix) {
    final random = Random.secure();
    final value = List<int>.generate(12, (_) => random.nextInt(256));
    return '$prefix-${base64Url.encode(value).replaceAll('=', '')}';
  }

  LocalPrincipalSummary _principalFrom(
    Map<String, Object?> row,
    List<String> permissions,
  ) {
    return LocalPrincipalSummary(
      id: row['id']! as String,
      subject: row['subject']! as String,
      role: row['role']! as String,
      active: row['active'] == 1,
      permissions: permissions,
      createdAt: DateTime.parse(row['created_at']! as String),
    );
  }

  LocalInvitation _invitationFrom(Map<String, Object?> row) {
    final permissions = (jsonDecode(row['permissions_json']! as String) as List)
        .cast<String>();
    return LocalInvitation(
      id: row['id']! as String,
      role: row['role']! as String,
      status: row['status']! as String,
      permissions: permissions,
      createdAt: DateTime.parse(row['created_at']! as String),
      expiresAt: DateTime.parse(row['expires_at']! as String),
      revokedAt: row['revoked_at'] == null
          ? null
          : DateTime.parse(row['revoked_at']! as String),
      redeemedAt: row['redeemed_at'] == null
          ? null
          : DateTime.parse(row['redeemed_at']! as String),
    );
  }

  Future<void> _recordAudit({
    required String actorId,
    required String action,
    required String entityId,
    required Map<String, Object?> details,
  }) async {
    await _database.database.insert('audit_events', {
      'id': _newId('audit'),
      'actor_id': actorId,
      'action': action,
      'entity_type': 'LOCAL_PRINCIPAL',
      'entity_id': entityId,
      'details_json': jsonEncode(details),
      'occurred_at': _clock.now().toIso8601String(),
    });
  }
}
