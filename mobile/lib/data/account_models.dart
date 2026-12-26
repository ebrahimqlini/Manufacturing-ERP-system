import '../services/clock.dart';
import '../services/subscription_policy.dart';

enum AccountActivationState { pendingActivation, active }

enum AccountSuspensionState { none, suspended }

enum EntitlementKind { provisioning, renewal, suspension, reactivation }

enum EntitlementState { active, suspended }

enum AppliedResult { applied, rejected }

AccountActivationState _activationFrom(String value) => value == 'ACTIVE'
    ? AccountActivationState.active
    : AccountActivationState.pendingActivation;

AccountSuspensionState _suspensionFrom(String value) => value == 'SUSPENDED'
    ? AccountSuspensionState.suspended
    : AccountSuspensionState.none;

EntitlementKind entitlementKindFrom(String value) {
  switch (value) {
    case 'RENEWAL':
      return EntitlementKind.renewal;
    case 'SUSPENSION':
      return EntitlementKind.suspension;
    case 'REACTIVATION':
      return EntitlementKind.reactivation;
    default:
      return EntitlementKind.provisioning;
  }
}

String entitlementKindValue(EntitlementKind kind) {
  switch (kind) {
    case EntitlementKind.provisioning:
      return 'PROVISIONING';
    case EntitlementKind.renewal:
      return 'RENEWAL';
    case EntitlementKind.suspension:
      return 'SUSPENSION';
    case EntitlementKind.reactivation:
      return 'REACTIVATION';
  }
}

String entitlementStateValue(EntitlementState state) =>
    state == EntitlementState.suspended ? 'SUSPENDED' : 'ACTIVE';

EntitlementState entitlementStateFrom(String value) =>
    value == 'SUSPENDED' ? EntitlementState.suspended : EntitlementState.active;

String formatDateOnly(DateTime value) {
  final date = utcDateOnly(value);
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

DateTime parseDateOnly(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw FormatException('Invalid date: $value');
  }
  return utcDateOnly(parsed);
}

class PlatformAccountRecord {
  const PlatformAccountRecord({
    required this.id,
    required this.factoryId,
    required this.ownerName,
    required this.ownerEmail,
    required this.factoryName,
    required this.activationState,
    required this.suspensionState,
    required this.createdAt,
    required this.createdBy,
    required this.activatedAt,
    required this.suspendedAt,
    required this.lastSyncAt,
    required this.lastSyncStatus,
    required this.lastDeviceRevision,
    required this.credentialSalt,
    required this.credentialHash,
    required this.credentialIterations,
    required this.updatedAt,
  });

  final String id;
  final String factoryId;
  final String ownerName;
  final String ownerEmail;
  final String factoryName;
  final AccountActivationState activationState;
  final AccountSuspensionState suspensionState;
  final DateTime createdAt;
  final String createdBy;
  final DateTime? activatedAt;
  final DateTime? suspendedAt;
  final DateTime? lastSyncAt;
  final String? lastSyncStatus;
  final int lastDeviceRevision;
  final String credentialSalt;
  final String credentialHash;
  final int credentialIterations;
  final DateTime updatedAt;

  bool get isActivated => activationState == AccountActivationState.active;
  bool get isSuspended => suspensionState == AccountSuspensionState.suspended;

  factory PlatformAccountRecord.fromRow(Map<String, Object?> row) {
    return PlatformAccountRecord(
      id: row['id']! as String,
      factoryId: row['factory_id']! as String,
      ownerName: row['owner_name']! as String,
      ownerEmail: row['owner_email']! as String,
      factoryName: row['factory_name']! as String,
      activationState: _activationFrom(row['activation_state']! as String),
      suspensionState: _suspensionFrom(row['suspension_state']! as String),
      createdAt: DateTime.parse(row['created_at']! as String),
      createdBy: row['created_by']! as String,
      activatedAt: _optionalDate(row['activated_at']),
      suspendedAt: _optionalDate(row['suspended_at']),
      lastSyncAt: _optionalDate(row['last_sync_at']),
      lastSyncStatus: row['last_sync_status'] as String?,
      lastDeviceRevision: (row['last_device_revision'] as int?) ?? 0,
      credentialSalt: row['credential_salt']! as String,
      credentialHash: row['credential_hash']! as String,
      credentialIterations: row['credential_iterations']! as int,
      updatedAt: DateTime.parse(row['updated_at']! as String),
    );
  }
}

class SubscriptionPeriodRecord {
  const SubscriptionPeriodRecord({
    required this.id,
    required this.accountId,
    required this.sequence,
    required this.startDate,
    required this.endDate,
    required this.createdAt,
    required this.createdBy,
    required this.reason,
    required this.entitlementRevision,
  });

  final String id;
  final String accountId;
  final int sequence;
  final DateTime startDate;
  final DateTime endDate;
  final DateTime createdAt;
  final String createdBy;
  final String reason;
  final int entitlementRevision;

  factory SubscriptionPeriodRecord.fromRow(Map<String, Object?> row) {
    return SubscriptionPeriodRecord(
      id: row['id']! as String,
      accountId: row['account_id']! as String,
      sequence: row['sequence']! as int,
      startDate: parseDateOnly(row['start_date']! as String),
      endDate: parseDateOnly(row['end_date']! as String),
      createdAt: DateTime.parse(row['created_at']! as String),
      createdBy: row['created_by']! as String,
      reason: (row['reason'] as String?) ?? '',
      entitlementRevision: row['entitlement_revision']! as int,
    );
  }
}

class PlatformEntitlementRecord {
  const PlatformEntitlementRecord({
    required this.packageId,
    required this.accountId,
    required this.revision,
    required this.kind,
    required this.statusSnapshot,
    required this.payloadJson,
    required this.signature,
    required this.issuedAt,
    required this.issuedBy,
  });

  final String packageId;
  final String accountId;
  final int revision;
  final EntitlementKind kind;
  final EntitlementState statusSnapshot;
  final String payloadJson;
  final String signature;
  final DateTime issuedAt;
  final String issuedBy;

  factory PlatformEntitlementRecord.fromRow(Map<String, Object?> row) {
    return PlatformEntitlementRecord(
      packageId: row['package_id']! as String,
      accountId: row['account_id']! as String,
      revision: row['revision']! as int,
      kind: entitlementKindFrom(row['kind']! as String),
      statusSnapshot: entitlementStateFrom(row['status_snapshot']! as String),
      payloadJson: row['payload_json']! as String,
      signature: row['signature']! as String,
      issuedAt: DateTime.parse(row['issued_at']! as String),
      issuedBy: row['issued_by']! as String,
    );
  }
}

class PlatformAuditEvent {
  const PlatformAuditEvent({
    required this.id,
    required this.accountId,
    required this.actor,
    required this.action,
    required this.result,
    required this.failureReason,
    required this.details,
    required this.occurredAt,
  });

  final String id;
  final String? accountId;
  final String actor;
  final String action;
  final String result;
  final String? failureReason;
  final Map<String, Object?> details;
  final DateTime occurredAt;

  factory PlatformAuditEvent.fromRow(
    Map<String, Object?> row,
    Map<String, Object?> details,
  ) {
    return PlatformAuditEvent(
      id: row['id']! as String,
      accountId: row['account_id'] as String?,
      actor: row['actor']! as String,
      action: row['action']! as String,
      result: row['result']! as String,
      failureReason: row['failure_reason'] as String?,
      details: details,
      occurredAt: DateTime.parse(row['occurred_at']! as String),
    );
  }
}

class OwnerAccountRecord {
  const OwnerAccountRecord({
    required this.accountId,
    required this.factoryId,
    required this.ownerName,
    required this.ownerEmail,
    required this.factoryName,
    required this.subscriptionStart,
    required this.subscriptionEnd,
    required this.entitlementState,
    required this.entitlementRevision,
    required this.lastEntitlementAt,
    required this.lastVerifiedAt,
    required this.credentialSalt,
    required this.credentialHash,
    required this.credentialIterations,
    required this.provisionedAt,
    required this.updatedAt,
  });

  final String accountId;
  final String factoryId;
  final String ownerName;
  final String ownerEmail;
  final String factoryName;
  final DateTime subscriptionStart;
  final DateTime subscriptionEnd;
  final EntitlementState entitlementState;
  final int entitlementRevision;
  final DateTime lastEntitlementAt;
  final DateTime lastVerifiedAt;
  final String credentialSalt;
  final String credentialHash;
  final int credentialIterations;
  final DateTime provisionedAt;
  final DateTime updatedAt;

  bool get isSuspended => entitlementState == EntitlementState.suspended;

  factory OwnerAccountRecord.fromRow(Map<String, Object?> row) {
    return OwnerAccountRecord(
      accountId: row['account_id']! as String,
      factoryId: row['factory_id']! as String,
      ownerName: row['owner_name']! as String,
      ownerEmail: row['owner_email']! as String,
      factoryName: row['factory_name']! as String,
      subscriptionStart: parseDateOnly(row['subscription_start']! as String),
      subscriptionEnd: parseDateOnly(row['subscription_end']! as String),
      entitlementState: entitlementStateFrom(
        row['entitlement_state']! as String,
      ),
      entitlementRevision: row['entitlement_revision']! as int,
      lastEntitlementAt: DateTime.parse(row['last_entitlement_at']! as String),
      lastVerifiedAt: DateTime.parse(row['last_verified_at']! as String),
      credentialSalt: row['credential_salt']! as String,
      credentialHash: row['credential_hash']! as String,
      credentialIterations: row['credential_iterations']! as int,
      provisionedAt: DateTime.parse(row['provisioned_at']! as String),
      updatedAt: DateTime.parse(row['updated_at']! as String),
    );
  }

  SubscriptionState statusAt(SubscriptionPolicy policy, DateTime now) =>
      policy.evaluate(
        startDate: subscriptionStart,
        endDate: subscriptionEnd,
        activated: true,
        suspended: isSuspended,
        now: now,
      );
}

class AppliedEntitlementRecord {
  const AppliedEntitlementRecord({
    required this.id,
    required this.packageId,
    required this.accountId,
    required this.factoryId,
    required this.revision,
    required this.kind,
    required this.result,
    required this.failureReason,
    required this.appliedAt,
  });

  final String id;
  final String? packageId;
  final String? accountId;
  final String? factoryId;
  final int? revision;
  final String? kind;
  final AppliedResult result;
  final String? failureReason;
  final DateTime appliedAt;

  factory AppliedEntitlementRecord.fromRow(Map<String, Object?> row) {
    return AppliedEntitlementRecord(
      id: row['id']! as String,
      packageId: row['package_id'] as String?,
      accountId: row['account_id'] as String?,
      factoryId: row['factory_id'] as String?,
      revision: row['revision'] as int?,
      kind: row['kind'] as String?,
      result: row['result'] == 'APPLIED'
          ? AppliedResult.applied
          : AppliedResult.rejected,
      failureReason: row['failure_reason'] as String?,
      appliedAt: DateTime.parse(row['applied_at']! as String),
    );
  }
}

class CredentialVerifier {
  const CredentialVerifier({
    required this.salt,
    required this.hash,
    required this.iterations,
  });

  final String salt;
  final String hash;
  final int iterations;

  Map<String, Object?> toJson() => {
    'algorithm': 'PBKDF2-HMAC-SHA256',
    'salt': salt,
    'hash': hash,
    'iterations': iterations,
  };

  factory CredentialVerifier.fromJson(Map<String, Object?> json) {
    return CredentialVerifier(
      salt: json['salt']! as String,
      hash: json['hash']! as String,
      iterations: json['iterations']! as int,
    );
  }
}

class EntitlementPayload {
  const EntitlementPayload({
    required this.formatVersion,
    required this.packageId,
    required this.accountId,
    required this.factoryId,
    required this.ownerName,
    required this.ownerEmail,
    required this.factoryName,
    required this.subscriptionStart,
    required this.subscriptionEnd,
    required this.status,
    required this.revision,
    required this.kind,
    required this.issuedAt,
    required this.issuerId,
    required this.reason,
    this.credential,
    this.customData,
  });

  final int formatVersion;
  final String packageId;
  final String accountId;
  final String factoryId;
  final String ownerName;
  final String ownerEmail;
  final String factoryName;
  final DateTime subscriptionStart;
  final DateTime subscriptionEnd;
  final EntitlementState status;
  final int revision;
  final EntitlementKind kind;
  final DateTime issuedAt;
  final String issuerId;
  final String reason;
  final CredentialVerifier? credential;

  /// Administrator-defined free-form key/value data embedded inside the
  /// encrypted renewal package. The owner's business data (orders, inventory,
  /// production, etc.) is never touched by this field; it is only metadata the
  /// platform admin wants to deliver alongside the subscription renewal
  /// (for example a contact phone number, a version note, or feature flags).
  final Map<String, String>? customData;

  Map<String, Object?> toJson() => {
    'format': 'paper-erp-entitlement',
    'format_version': formatVersion,
    'package_id': packageId,
    'account_id': accountId,
    'factory_id': factoryId,
    'owner_name': ownerName,
    'owner_email': ownerEmail,
    'factory_name': factoryName,
    'subscription_start': formatDateOnly(subscriptionStart),
    'subscription_end': formatDateOnly(subscriptionEnd),
    'status': entitlementStateValue(status),
    'revision': revision,
    'kind': entitlementKindValue(kind),
    'issued_at': issuedAt.toUtc().toIso8601String(),
    'issuer_id': issuerId,
    'reason': reason,
    if (credential != null) 'credential': credential!.toJson(),
    if (customData != null && customData!.isNotEmpty)
      'custom_data': customData!.map((key, value) => MapEntry(key, value)),
  };

  factory EntitlementPayload.fromJson(Map<String, Object?> json) {
    if (json['format'] != 'paper-erp-entitlement') {
      throw const FormatException('Unsupported entitlement format.');
    }
    final credentialJson = json['credential'];
    final customDataJson = json['custom_data'];
    return EntitlementPayload(
      formatVersion: json['format_version']! as int,
      packageId: json['package_id']! as String,
      accountId: json['account_id']! as String,
      factoryId: json['factory_id']! as String,
      ownerName: json['owner_name']! as String,
      ownerEmail: json['owner_email']! as String,
      factoryName: json['factory_name']! as String,
      subscriptionStart: parseDateOnly(json['subscription_start']! as String),
      subscriptionEnd: parseDateOnly(json['subscription_end']! as String),
      status: entitlementStateFrom(json['status']! as String),
      revision: json['revision']! as int,
      kind: entitlementKindFrom(json['kind']! as String),
      issuedAt: DateTime.parse(json['issued_at']! as String).toUtc(),
      issuerId: json['issuer_id']! as String,
      reason: (json['reason'] as String?) ?? '',
      credential: credentialJson is Map
          ? CredentialVerifier.fromJson(
              credentialJson.map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : null,
      customData: customDataJson is Map
          ? customDataJson.map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : null,
    );
  }
}

class IssuedEntitlementPackage {
  const IssuedEntitlementPackage({
    required this.text,
    required this.payload,
    required this.revision,
    required this.kind,
    required this.expiresAt,
  });

  final String text;
  final EntitlementPayload payload;
  final int revision;
  final EntitlementKind kind;
  final DateTime? expiresAt;
}

class OwnerSession {
  OwnerSession({
    required this.accountId,
    required this.factoryId,
    required this.ownerName,
    required this.ownerEmail,
    required this.factoryName,
    required this.subscriptionStart,
    required this.subscriptionEnd,
    required this.entitlementState,
    required this.entitlementRevision,
    required this.state,
    required this.lastVerifiedAt,
    required this.role,
    this.clockBackwardSuspected = false,
    this.trustedClockFloorAt,
  });

  final String accountId;
  final String factoryId;
  final String ownerName;
  final String ownerEmail;
  final String factoryName;
  final DateTime subscriptionStart;
  final DateTime subscriptionEnd;
  final EntitlementState entitlementState;
  final int entitlementRevision;
  final SubscriptionState state;
  final DateTime lastVerifiedAt;
  final String role;

  /// Set when the guarded clock observed a suspicious backward jump. The
  /// display-only flag surfaces the "Suspected device clock manipulation"
  /// note; it never changes access itself.
  final bool clockBackwardSuspected;

  /// Newest trusted clock floor known on this device, if any.
  final DateTime? trustedClockFloorAt;

  bool get isOwner => role == 'OWNER';
  bool get canUseProtectedFeatures =>
      isOwner && state == SubscriptionState.active;
  bool get isSuspended => state == SubscriptionState.suspended;
  bool get isExpired => state == SubscriptionState.expired;

  /// Display-only count of whole calendar days through the inclusive end
  /// date; negative values inside the offline grace window. Expiry itself is
  /// authoritatively derived by [SubscriptionPolicy] with the injected clock,
  /// never from this getter.
  int get daysRemaining {
    final today = DateTime.now().toUtc();
    final todayDate = DateTime.utc(today.year, today.month, today.day);
    final end = DateTime.utc(
      subscriptionEnd.year,
      subscriptionEnd.month,
      subscriptionEnd.day,
    );
    return end.difference(todayDate).inDays;
  }
}

DateTime? _optionalDate(Object? value) =>
    value is String && value.isNotEmpty ? DateTime.parse(value) : null;
