import '../models/license_lease.dart';
import 'clock.dart';
import 'lease_store.dart';
import 'lease_verifier.dart';

/// Authorization outcome for a stored server Lease.
///
/// Only [authorized] and [authorizedInGrace] permit protected access. Every
/// other value is a fail-closed denial.
enum LeaseAuthorizationDecision {
  authorized,
  authorizedInGrace,
  deniedNoLease,
  deniedExpired,
  deniedInvalidSignature,
  deniedInvalidKey,
  deniedWrongDevice,
  deniedWrongFactory,
  deniedMalformed,
  deniedConfiguration,
  deniedStorageFailure,
}

/// Typed result of [LeaseAuthorization.authorize].
class LeaseAuthorizationResult {
  const LeaseAuthorizationResult(
    this.decision, {
    this.reason,
    this.effectiveExpiresAt,
    this.lease,
  });

  final LeaseAuthorizationDecision decision;
  final String? reason;

  /// The earlier of the signed grace end and `validated_at + 14 days`, when a
  /// Lease was parsed. It is derived from signed timestamps only and is never
  /// extended locally.
  final DateTime? effectiveExpiresAt;

  final LicenseLeaseModel? lease;

  bool get isAuthorized =>
      decision == LeaseAuthorizationDecision.authorized ||
      decision == LeaseAuthorizationDecision.authorizedInGrace;

  bool get inGrace => decision == LeaseAuthorizationDecision.authorizedInGrace;

  @override
  String toString() =>
      'LeaseAuthorizationResult($decision${reason == null ? '' : ': $reason'})';
}

/// Standalone offline authorization based on a stored, signed server Lease.
///
/// This service is deliberately **not** connected to the application
/// subscription gate in Phase 5B-3. It does not replace, weaken or bypass
/// `SubscriptionClockIntegrity`; the final production policy that combines
/// Lease validity with local clock-integrity evidence remains an explicit,
/// approved decision for a later integration phase.
///
/// Trust dependencies are all injected:
/// - [LeaseStore] (secure storage of the exact signed envelope),
/// - [LeaseVerifier] (pinned server key, issuer, device fingerprint),
/// - [Clock] (shared with the verifier so time is consistent),
/// - the immutable expected factory account id.
///
/// When any trust configuration is missing the result is a denial, never an
/// authorization.
class LeaseAuthorization {
  LeaseAuthorization({
    required LeaseStore leaseStore,
    required LeaseVerifier leaseVerifier,
    required Clock clock,
    required int? expectedFactoryAccountId,
  })  : _leaseStore = leaseStore,
        _leaseVerifier = leaseVerifier,
        _clock = clock,
        _expectedFactoryAccountId = expectedFactoryAccountId;

  /// Maximum offline validity since the last successful server validation.
  static const Duration offlineLeaseLimit = Duration(days: 14);

  final LeaseStore _leaseStore;
  final LeaseVerifier _leaseVerifier;
  final Clock _clock;
  final int? _expectedFactoryAccountId;

  /// Effective expiry of a Lease: the earlier of the signed grace end and
  /// `validated_at + 14 days`. The server contract additionally caps the
  /// Lease by `lease_expires_at`, which [LeaseVerifier] enforces separately.
  static DateTime effectiveExpiry(LicenseLeaseModel lease) {
    final offlineLimit = lease.validatedAt.add(offlineLeaseLimit);
    return lease.graceEndsAt.isBefore(offlineLimit)
        ? lease.graceEndsAt
        : offlineLimit;
  }

  Future<LeaseAuthorizationResult> authorize() async {
    final StoredLease? stored;
    try {
      stored = await _leaseStore.read();
    } on LeaseStoreException catch (error) {
      if (error.code == 'storage_failure') {
        return LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedStorageFailure,
          reason: error.message,
        );
      }
      return LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedMalformed,
        reason: error.message,
      );
    }
    if (stored == null) {
      return const LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedNoLease,
      );
    }

    final expectedFactory = _expectedFactoryAccountId;
    if (expectedFactory == null) {
      return const LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedConfiguration,
        reason: 'expected factory account id is not configured',
      );
    }

    final LicenseLeaseResponse response;
    try {
      response = stored.toResponse();
    } catch (error) {
      return LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedMalformed,
        reason: error.toString(),
      );
    }

    final verification = await _leaseVerifier.verify(response);
    switch (verification.status) {
      case LeaseVerificationStatus.valid:
      case LeaseVerificationStatus.grace:
        break;
      case LeaseVerificationStatus.expired:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedExpired,
        );
      case LeaseVerificationStatus.invalidSignature:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedInvalidSignature,
        );
      case LeaseVerificationStatus.invalidKey:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedInvalidKey,
        );
      case LeaseVerificationStatus.wrongDevice:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedWrongDevice,
        );
      case LeaseVerificationStatus.wrongFactory:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedWrongFactory,
        );
      case LeaseVerificationStatus.malformedPayload:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedMalformed,
        );
      case LeaseVerificationStatus.configurationError:
        return const LeaseAuthorizationResult(
          LeaseAuthorizationDecision.deniedConfiguration,
        );
    }

    final lease = verification.lease;
    if (lease == null) {
      return const LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedMalformed,
        reason: 'verified Lease payload is missing',
      );
    }

    // Defense in depth: the verifier already checks this, but authorization
    // never relies on a single check for factory identity.
    if (lease.factoryAccountId != expectedFactory) {
      return const LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedWrongFactory,
      );
    }

    final effective = effectiveExpiry(lease);
    final now = _clock.now().toUtc();
    if (!now.isBefore(effective)) {
      return LeaseAuthorizationResult(
        LeaseAuthorizationDecision.deniedExpired,
        effectiveExpiresAt: effective,
        lease: lease,
      );
    }

    if (verification.status == LeaseVerificationStatus.grace) {
      return LeaseAuthorizationResult(
        LeaseAuthorizationDecision.authorizedInGrace,
        effectiveExpiresAt: effective,
        lease: lease,
      );
    }
    return LeaseAuthorizationResult(
      LeaseAuthorizationDecision.authorized,
      effectiveExpiresAt: effective,
      lease: lease,
    );
  }
}
