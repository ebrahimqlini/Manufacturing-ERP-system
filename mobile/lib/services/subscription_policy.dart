import 'clock.dart';

/// Authoritative subscription state derived from account records plus the
/// current date. `SUSPENDED` is an explicit administrator action; `EXPIRED` is
/// date-derived and needs no administrator button.
enum SubscriptionState {
  pendingActivation,
  pendingStart,
  active,
  expired,
  suspended,
  noEntitlement,
}

class SubscriptionPolicy {
  /// Number of whole calendar days after the inclusive subscription end date
  /// during which protected access is still allowed. The owner explicitly
  /// approved 3 days as the production default. It can be overridden at build
  /// time through `SUBSCRIPTION_OFFLINE_GRACE_DAYS` or an explicit service
  /// constructor value; tests may also pass 0 to exercise the old boundary.
  static const int defaultOfflineGraceDays = 3;

  const SubscriptionPolicy({this.offlineGraceDays = defaultOfflineGraceDays});

  final int offlineGraceDays;

  SubscriptionState evaluate({
    required DateTime startDate,
    required DateTime endDate,
    required bool activated,
    required bool suspended,
    required DateTime now,
  }) {
    if (!activated) return SubscriptionState.pendingActivation;
    if (suspended) return SubscriptionState.suspended;

    final today = utcDateOnly(now);
    final start = utcDateOnly(startDate);
    final end = utcDateOnly(endDate);

    if (today.isBefore(start)) return SubscriptionState.pendingStart;

    // The end date itself is included. Protection then continues through the
    // inclusive end date plus the approved offline grace days, and expires at
    // 00:00 UTC on the following calendar day. Suspension always takes
    // precedence over an active date window.
    final lastAllowed = end.add(Duration(days: offlineGraceDays));
    if (today.isAfter(lastAllowed)) return SubscriptionState.expired;
    return SubscriptionState.active;
  }

  /// Whole calendar days remaining through the inclusive end date, or a
  /// negative count once the end date has passed. Grace days are not included.
  int daysRemaining(DateTime endDate, DateTime now) {
    final end = utcDateOnly(endDate);
    final today = utcDateOnly(now);
    return end.difference(today).inDays;
  }

  /// Calendar days of offline grace still available including today, counted
  /// through the inclusive end date plus [offlineGraceDays]. Returns zero when
  /// today is on or before the end date, or once the grace window has passed.
  int graceDaysRemaining(DateTime endDate, DateTime now) {
    final end = utcDateOnly(endDate);
    final today = utcDateOnly(now);
    final afterEnd = end.difference(today).inDays;
    if (afterEnd >= 0) return 0;
    final remaining = offlineGraceDays + 1 + afterEnd;
    return remaining < 0 ? 0 : remaining;
  }

  bool allowsProtectedAccess(SubscriptionState state) =>
      state == SubscriptionState.active;
}

String subscriptionStateKey(SubscriptionState state) {
  switch (state) {
    case SubscriptionState.pendingActivation:
      return 'subscriptionPendingActivation';
    case SubscriptionState.pendingStart:
      return 'subscriptionPendingStart';
    case SubscriptionState.active:
      return 'subscriptionActive';
    case SubscriptionState.expired:
      return 'subscriptionExpired';
    case SubscriptionState.suspended:
      return 'subscriptionSuspended';
    case SubscriptionState.noEntitlement:
      return 'subscriptionNoEntitlement';
  }
}
