import '../models/license_lease.dart';
import 'clock.dart';
import 'factory_binding_store.dart';
import 'lease_authorization.dart';
import 'lease_clock.dart';
import 'lease_store.dart';
import 'lease_verifier.dart';

/// Presentation state of the server-issued subscription Lease.
///
/// This is a display classification only. It is not the final protected-access
/// gate, which belongs to Phase 5B-4.4.
enum LeasePresentationState {
  notActivated,
  active,
  grace,
  revalidationRequired,
  expired,
  invalidLease,
  clockError,
  storageError,
}

/// Snapshot shown by the subscription status UI.
///
/// Every field comes from the signed Lease (after signature verification) or
/// from the guarded clock observation. Legacy local entitlement dates and
/// `SubscriptionPolicy` are never consulted.
class LeaseSubscriptionStatus {
  const LeaseSubscriptionStatus({
    required this.state,
    this.factoryUsername,
    this.factoryAccountId,
    this.subscriptionStartsOn,
    this.subscriptionEndsOn,
    this.graceEndsAt,
    this.leaseExpiresAt,
    this.effectiveExpiresAt,
    this.offlineLimitAt,
    this.lastValidatedAt,
    this.evaluatedAt,
    this.subscriptionEndsAt,
    this.remainingSubscription,
    this.remainingEffective,
    this.remainingOffline,
    this.remainingGrace,
    this.backwardJumpSuspected = false,
    this.isOfflineValid = false,
    this.needsRevalidation = false,
    this.detail,
  });

  final LeasePresentationState state;
  final String? factoryUsername;
  final int? factoryAccountId;
  final String? subscriptionStartsOn;
  final String? subscriptionEndsOn;
  final DateTime? graceEndsAt;
  final DateTime? leaseExpiresAt;
  final DateTime? effectiveExpiresAt;
  final DateTime? offlineLimitAt;
  final DateTime? lastValidatedAt;

  /// The guarded decision instant used for every value below. Never the raw
  /// device wall clock.
  final DateTime? evaluatedAt;

  /// End of the subscription (00:00 UTC after the inclusive end date), which
  /// is also the start of grace.
  final DateTime? subscriptionEndsAt;

  /// Time left in the subscription, strictly from [subscriptionEndsAt].
  final Duration? remainingSubscription;

  final Duration? remainingEffective;
  final Duration? remainingOffline;
  final Duration? remainingGrace;
  final bool backwardJumpSuspected;
  final bool isOfflineValid;
  final bool needsRevalidation;
  final String? detail;

  bool get isAuthorized =>
      state == LeasePresentationState.active ||
      state == LeasePresentationState.grace ||
      state == LeasePresentationState.revalidationRequired;
}

/// Reads the stored Lease and derives a verified status snapshot.
abstract class LeaseStatusReader {
  Future<LeaseSubscriptionStatus> inspect();
}

class LeaseStatusService implements LeaseStatusReader {
  LeaseStatusService({
    required LeaseStore leaseStore,
    required FactoryBindingStore bindingStore,
    required LeaseDecisionTime decisionTime,
    required LeaseVerifier Function(Clock clock, int factoryAccountId)
        verifierFactory,
  })  : _leaseStore = leaseStore,
        _bindingStore = bindingStore,
        _decisionTime = decisionTime,
        _verifierFactory = verifierFactory;

  /// Presentation threshold for "revalidation recommended"; it never changes
  /// authorization or the signed expiry.
  static const Duration revalidationWindow = Duration(days: 3);

  final LeaseStore _leaseStore;
  final FactoryBindingStore _bindingStore;
  final LeaseDecisionTime _decisionTime;
  final LeaseVerifier Function(Clock clock, int factoryAccountId)
      _verifierFactory;

  @override
  Future<LeaseSubscriptionStatus> inspect() async {    final StoredLease? stored;
    try {
      stored = await _leaseStore.read();
    } on LeaseStoreException catch (error) {
      return LeaseSubscriptionStatus(
        state: error.code == 'storage_failure'
            ? LeasePresentationState.storageError
            : LeasePresentationState.invalidLease,
        detail: error.code,
      );
    }
    if (stored == null) {
      return const LeaseSubscriptionStatus(
        state: LeasePresentationState.notActivated,
      );
    }

    final FactoryBinding? binding;
    try {
      binding = await _bindingStore.read();
    } on FactoryBindingException catch (error) {
      return LeaseSubscriptionStatus(
        state: error.code == 'storage_failure'
            ? LeasePresentationState.storageError
            : LeasePresentationState.invalidLease,
        detail: 'binding:${error.code}',
      );
    }
    if (binding == null) {
      // A Lease whose activation binding is missing cannot be trusted for
      // offline authorization.
      return const LeaseSubscriptionStatus(
        state: LeasePresentationState.invalidLease,
        detail: 'binding-missing',
      );
    }

    final LeaseDecisionClock clock;
    try {
      clock = await _decisionTime.capture();
    } on LeaseClockException catch (error) {
      return LeaseSubscriptionStatus(
        state: LeasePresentationState.clockError,
        detail: error.failure.name,
      );
    }

    final LicenseLeaseResponse response;
    try {
      response = stored.toResponse();
    } catch (_) {
      return const LeaseSubscriptionStatus(
        state: LeasePresentationState.invalidLease,
        detail: 'envelope',
      );
    }

    final verification = await _verifierFactory(
      clock,
      binding.factoryAccountId,
    ).verify(response);
    switch (verification.status) {
      case LeaseVerificationStatus.valid:
      case LeaseVerificationStatus.grace:
        final lease = verification.lease;
        if (lease == null) {
          return const LeaseSubscriptionStatus(
            state: LeasePresentationState.invalidLease,
            detail: 'missing-payload',
          );
        }
        final now = clock.now();
        final effective = LeaseAuthorization.effectiveExpiry(lease);
        final offlineLimit = lease.validatedAt.add(
          LeaseAuthorization.offlineLeaseLimit,
        );
        final subscriptionEndsAt =
            _subscriptionEndInstant(lease.subscriptionEndsOn);
        final remaining = effective.difference(now);
        final needsRevalidation =
            verification.status == LeaseVerificationStatus.grace ||
                remaining <= revalidationWindow ||
                clock.backwardJumpSuspected;
        final state = verification.status == LeaseVerificationStatus.grace
            ? LeasePresentationState.grace
            : needsRevalidation
                ? LeasePresentationState.revalidationRequired
                : LeasePresentationState.active;
        return LeaseSubscriptionStatus(
          state: state,
          factoryUsername: lease.factoryUsername,
          factoryAccountId: binding.factoryAccountId,
          subscriptionStartsOn: lease.subscriptionStartsOn,
          subscriptionEndsOn: lease.subscriptionEndsOn,
          graceEndsAt: lease.graceEndsAt,
          leaseExpiresAt: lease.leaseExpiresAt,
          effectiveExpiresAt: effective,
          offlineLimitAt: offlineLimit,
          lastValidatedAt: lease.validatedAt,
          evaluatedAt: now,
          subscriptionEndsAt: subscriptionEndsAt,
          remainingSubscription: subscriptionEndsAt?.difference(now),
          remainingEffective: remaining,
          remainingOffline: offlineLimit.difference(now),
          remainingGrace: lease.graceEndsAt.difference(now),
          backwardJumpSuspected: clock.backwardJumpSuspected,
          isOfflineValid: true,
          needsRevalidation: needsRevalidation,
        );
      case LeaseVerificationStatus.expired:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.expired,
          needsRevalidation: true,
        );
      case LeaseVerificationStatus.invalidSignature:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'signature',
        );
      case LeaseVerificationStatus.invalidKey:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'key',
        );
      case LeaseVerificationStatus.wrongDevice:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'device',
        );
      case LeaseVerificationStatus.wrongFactory:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'factory',
        );
      case LeaseVerificationStatus.malformedPayload:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'payload',
        );
      case LeaseVerificationStatus.configurationError:
        return const LeaseSubscriptionStatus(
          state: LeasePresentationState.invalidLease,
          detail: 'trust',
        );
    }
  }

  /// 00:00 UTC after the inclusive subscription end date (grace start).
  static DateTime? _subscriptionEndInstant(String endsOn) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(endsOn.trim());
    if (match == null) return null;
    return DateTime.utc(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    ).add(const Duration(days: 1));
  }
}
