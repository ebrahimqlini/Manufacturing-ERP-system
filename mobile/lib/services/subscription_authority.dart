import 'lease_runtime.dart';
import 'lease_status_service.dart';

/// Outcome of the unified subscription authority.
enum SubscriptionAccessKind {
  allowed,
  allowedInGrace,
  allowedNeedsRevalidation,
  noLease,
  expired,
  invalidLease,
  clockError,
  storageError,
}

class SubscriptionAccessDecision {
  const SubscriptionAccessDecision(this.kind, {this.status});

  final SubscriptionAccessKind kind;

  /// Verified presentation snapshot when the Lease could be read.
  final LeaseSubscriptionStatus? status;

  bool get isAllowed =>
      kind == SubscriptionAccessKind.allowed ||
      kind == SubscriptionAccessKind.allowedInGrace ||
      kind == SubscriptionAccessKind.allowedNeedsRevalidation;

  bool get needsActivation => kind == SubscriptionAccessKind.noLease;

  bool get needsRecovery =>
      kind == SubscriptionAccessKind.expired ||
      kind == SubscriptionAccessKind.invalidLease ||
      kind == SubscriptionAccessKind.clockError ||
      kind == SubscriptionAccessKind.storageError;
}

/// Single policy layer over the verified server Lease.
///
/// It delegates every cryptographic, identity, expiry and clock check to the
/// accepted [LeaseStatusReader] (which uses `LeaseStore`, `LeaseVerifier` and
/// exactly one `LeaseDecisionTime` observation per call) and only classifies
/// the outcome. It never reads legacy local entitlement dates.
class SubscriptionAuthority {
  SubscriptionAuthority({required LeaseStatusReader leaseStatusReader})
      : _leaseStatusReader = leaseStatusReader;

  /// One shared production runtime, so every authority instance uses the same
  /// Lease store and the same clock-integrity instance instead of creating
  /// independent ones over the same secure-storage keys.
  static LeaseRuntime? _sharedRuntime;

  factory SubscriptionAuthority.production() {
    final runtime = _sharedRuntime ??= LeaseRuntime.production();
    return SubscriptionAuthority(leaseStatusReader: runtime.statusReader);
  }

  final LeaseStatusReader _leaseStatusReader;

  Future<SubscriptionAccessDecision> decide() async {
    try {
      final status = await _leaseStatusReader.inspect();
      final kind = switch (status.state) {
        LeasePresentationState.active => SubscriptionAccessKind.allowed,
        LeasePresentationState.grace => SubscriptionAccessKind.allowedInGrace,
        LeasePresentationState.revalidationRequired =>
          SubscriptionAccessKind.allowedNeedsRevalidation,
        LeasePresentationState.notActivated => SubscriptionAccessKind.noLease,
        LeasePresentationState.expired => SubscriptionAccessKind.expired,
        LeasePresentationState.invalidLease =>
          SubscriptionAccessKind.invalidLease,
        LeasePresentationState.clockError => SubscriptionAccessKind.clockError,
        LeasePresentationState.storageError =>
          SubscriptionAccessKind.storageError,
      };
      return SubscriptionAccessDecision(kind, status: status);
    } catch (_) {
      // Unknown failure is a denial, never an authorization.
      return const SubscriptionAccessDecision(
        SubscriptionAccessKind.invalidLease,
      );
    }
  }
}

/// The single migration rule for subscription locking.
///
/// In Lease-required builds the signed Lease is the only authority, so a
/// missing, expired, invalid or clock-untrusted Lease always locks and no
/// legacy local entitlement can grant or extend access.
///
/// Outside Lease-required builds (development builds without an injected
/// authority) the legacy local gate remains only while no Lease exists at
/// all. As soon as any Lease decision is available it takes precedence.
bool resolveSubscriptionLock({
  required bool leaseRequired,
  required SubscriptionAccessDecision leaseDecision,
  required bool legacyLocked,
}) {
  if (!leaseRequired && leaseDecision.kind == SubscriptionAccessKind.noLease) {
    return legacyLocked;
  }
  return !leaseDecision.isAllowed;
}
