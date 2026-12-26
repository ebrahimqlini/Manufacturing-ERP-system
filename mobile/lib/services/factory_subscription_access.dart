import 'package:flutter/foundation.dart' show kReleaseMode;

import '../data/account_repository.dart';
import 'clock.dart';
import 'secret_store.dart';
import 'subscription_authority.dart';
import 'subscription_clock_integrity.dart';
import 'subscription_policy.dart';

/// Factory-wide subscription access gate for the owner and employees.
///
/// The subscription is provisioned per factory on the owner device, and the
/// owner and all employees share that single factory subscription. Employees
/// never buy separate subscriptions. The factory's owner-account record (and its
/// guarded clock) is the single source of truth for whether the owner or any
/// employee may use normal application functionality.
///
/// Customers are deliberately outside this gate. A customer has no factory
/// subscription, payment, or internal-factory relationship, so customer access
/// to published catalog data is never blocked by expiry or suspension.
///
/// Phase 5B-4.4 adds the server Lease authority. In Lease-required builds
/// (release) the signed Lease is the only subscription authority and the local
/// dates below are never consulted for access. Outside those builds the legacy
/// local gate remains only while no Lease decision exists at all; this is a
/// development fallback, not production authorization.
class FactorySubscriptionAccess {
  FactorySubscriptionAccess({
    required this._repository,
    required Clock clock,
    required SecretStore secretStore,
    SubscriptionPolicy? policy,
    SubscriptionAuthority? leaseAuthority,
    bool? leaseRequired,
  })  : _policy = policy ?? SubscriptionPolicy(offlineGraceDays: 3),
        _clockIntegrity = SubscriptionClockIntegrity(
          secretStore: secretStore,
          clock: clock,
        ),
        _leaseAuthority = leaseAuthority,
        _leaseRequired = resolveLeaseRequired(
          releaseMode: kReleaseMode,
          forced: testVariant,
          requested: leaseRequired,
        );

  /// Build-time switch used only by the side-by-side `licensetest` variant.
  /// It never affects the normal debug build or release builds.
  static const bool testVariant =
      bool.fromEnvironment('LEASE_FORCE_REQUIRED');

  /// Effective Lease enforcement.
  ///
  /// Release builds can never disable it, even if a caller passes
  /// `leaseRequired: false`. The `licensetest` variant forces it in debug as
  /// well. Outside those cases the caller may opt in; the default remains the
  /// development fallback.
  static bool resolveLeaseRequired({
    required bool releaseMode,
    bool forced = false,
    bool? requested,
  }) =>
      releaseMode || forced || (requested ?? false);

  final AccountRepository _repository;
  final SubscriptionPolicy _policy;
  final SubscriptionClockIntegrity _clockIntegrity;
  SubscriptionAuthority? _leaseAuthority;
  final bool _leaseRequired;

  /// True when the signed server Lease is the only authority (release builds
  /// or an explicit override).
  bool get leaseRequired => _leaseRequired;

  /// Unified Lease decision. Without an injected authority it is only
  /// constructed when Lease enforcement is required, so development builds
  /// that still use the legacy gate never touch secure storage here.
  Future<SubscriptionAccessDecision> leaseDecision() {
    if (!_leaseRequired && _leaseAuthority == null) {
      return Future.value(
        const SubscriptionAccessDecision(SubscriptionAccessKind.noLease),
      );
    }
    final authority = _leaseAuthority ??= SubscriptionAuthority.production();
    return authority.decide();
  }

  /// Evaluates the factory subscription state using the guarded clock.
  /// Returns `null` when no owner account is provisioned on this device (the
  /// factory has not been activated; that is a separate "not provisioned"
  /// state, not a subscription lock).
  Future<SubscriptionState?> currentState() async {
    final account = await _repository.ownerAccount();
    if (account == null) return null;
    final observation = await _clockIntegrity.observe();
    return _policy.evaluate(
      startDate: account.subscriptionStart,
      endDate: account.subscriptionEnd,
      activated: true,
      suspended: account.isSuspended,
      now: observation.effectiveNow,
    );
  }

  /// True when normal application functionality must be blocked for the owner.
  /// Returns false when no owner account is provisioned on this device.
  Future<bool> isLocked() async {
    if (!_leaseRequired && _leaseAuthority == null) {
      return _legacyLocked();
    }
    final decision = await leaseDecision();
    return resolveSubscriptionLock(
      leaseRequired: _leaseRequired,
      leaseDecision: decision,
      legacyLocked: await _legacyLockedIfNeeded(decision),
    );
  }

  /// Employee gate that fails closed when this device has no verifiable
  /// factory subscription record.
  ///
  /// The owner device always has the factory's owner-account record. A separate
  /// employee-only device has no local subscription data until a trusted
  /// factory-level authority supplies it, so it must not assume the factory is
  /// active. This prevents an accidental offline grant; it does not replace the
  /// server-side authority that multi-device enforcement still requires.
  Future<bool> isLockedForEmployee() async {
    if (_leaseRequired || _leaseAuthority != null) {
      final decision = await leaseDecision();
      if (_leaseRequired ||
          decision.kind != SubscriptionAccessKind.noLease) {
        return !decision.isAllowed;
      }
    }
    final state = await currentState();
    if (state == null) return true;
    return state == SubscriptionState.expired ||
        state == SubscriptionState.suspended;
  }

  Future<bool> _legacyLocked() async {
    final state = await currentState();
    if (state == null) return false;
    return state == SubscriptionState.expired ||
        state == SubscriptionState.suspended;
  }

  Future<bool> _legacyLockedIfNeeded(
    SubscriptionAccessDecision decision,
  ) async {
    if (!_leaseRequired && decision.kind == SubscriptionAccessKind.noLease) {
      return _legacyLocked();
    }
    return false;
  }
}
