import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/account_models.dart';
import '../services/lease_status_service.dart';
import '../services/owner_subscription_status_controller.dart';
import '../services/subscription_policy.dart';
import '../screens/license/lease_time_format.dart';

/// Lease-backed presentation of the owner-facing subscription.
///
/// Every owner-facing subscription date is derived from the currently
/// verified signed Lease snapshot (`LeaseSubscriptionStatus.subscriptionEndsOn`
/// / `subscriptionStartsOn`). The stale local `OwnerSession` /
/// `OwnerAccountRecord` dates are never consulted here.
class OwnerLeasePresentation {
  const OwnerLeasePresentation._({
    required this.status,
    required this.display,
    required this.startDate,
    required this.endDate,
    required this.daysRemaining,
    required this.graceDaysLeft,
    required this.lastValidatedAt,
    required this.clockBackwardSuspected,
  });

  factory OwnerLeasePresentation.fromStatus({
    required LeaseSubscriptionStatus? status,
    required bool revoked,
    required bool suspended,
  }) {
    final display = mapOwnerSubscriptionStatus(
      status: status,
      revoked: revoked,
      suspended: suspended,
    );
    DateTime? start;
    DateTime? end;
    int? daysRemaining;
    int? graceDaysLeft;
    DateTime? lastValidatedAt;
    bool backward = false;
    if (status != null) {
      start = status.subscriptionStartsOn == null
          ? null
          : parseCalendarDate(status.subscriptionStartsOn!);
      end = status.subscriptionEndsOn == null
          ? null
          : parseCalendarDate(status.subscriptionEndsOn!);
      if (status.remainingSubscription != null) {
        final days = status.remainingSubscription!.inDays;
        daysRemaining = days < 0 ? 0 : days;
      }
      if (status.remainingGrace != null) {
        final days = status.remainingGrace!.inDays;
        graceDaysLeft = days < 0 ? 0 : days;
      }
      lastValidatedAt = status.lastValidatedAt;
      backward = status.backwardJumpSuspected;
    }
    return OwnerLeasePresentation._(
      status: status,
      display: display,
      startDate: start,
      endDate: end,
      daysRemaining: daysRemaining,
      graceDaysLeft: graceDaysLeft,
      lastValidatedAt: lastValidatedAt,
      clockBackwardSuspected: backward,
    );
  }

  /// Watches the authoritative [OwnerSubscriptionStatusController] when the
  /// screen has one, and never falls back to local session dates.
  factory OwnerLeasePresentation.from(
    BuildContext context, {
    required bool suspended,
  }) {
    OwnerSubscriptionStatusController? controller;
    try {
      controller = context.watch<OwnerSubscriptionStatusController>();
    } on ProviderNotFoundException {
      // No lease infrastructure (development fallback): no authoritative
      // snapshot exists, so no lease date may be presented.
    }
    return OwnerLeasePresentation.fromStatus(
      status: controller?.status,
      revoked: controller?.revoked ?? false,
      suspended: suspended,
    );
  }

  final LeaseSubscriptionStatus? status;
  final OwnerSubscriptionDisplayStatus display;
  final DateTime? startDate;
  final DateTime? endDate;
  final int? daysRemaining;
  final int? graceDaysLeft;
  final DateTime? lastValidatedAt;
  final bool clockBackwardSuspected;

  /// Dates are only presented for authorized/active subscription displays.
  /// Grace and terminal states show their own wording without dates.
  DateTime? get visibleStartDate =>
      (display == OwnerSubscriptionDisplayStatus.active ||
              display == OwnerSubscriptionDisplayStatus.revalidationRequired)
          ? startDate
          : null;

  DateTime? get visibleEndDate =>
      (display == OwnerSubscriptionDisplayStatus.active ||
              display == OwnerSubscriptionDisplayStatus.revalidationRequired)
          ? endDate
          : null;

  /// The `SubscriptionState` used by shared subscription widgets.
  SubscriptionState get cardState => switch (display) {
    OwnerSubscriptionDisplayStatus.active ||
    OwnerSubscriptionDisplayStatus.revalidationRequired ||
    OwnerSubscriptionDisplayStatus.grace => SubscriptionState.active,
    OwnerSubscriptionDisplayStatus.expired => SubscriptionState.expired,
    OwnerSubscriptionDisplayStatus.suspended => SubscriptionState.suspended,
    OwnerSubscriptionDisplayStatus.notActivated =>
      SubscriptionState.pendingActivation,
    OwnerSubscriptionDisplayStatus.revoked ||
    OwnerSubscriptionDisplayStatus.invalidLease ||
    OwnerSubscriptionDisplayStatus.clockError ||
    OwnerSubscriptionDisplayStatus.storageError => SubscriptionState.noEntitlement,
  };

  /// Optional label override for shared widgets, for states that have no
  /// matching `SubscriptionState`.
  String? get statusLabelKey => switch (display) {
    OwnerSubscriptionDisplayStatus.revoked => 'subscriptionRevoked',
    OwnerSubscriptionDisplayStatus.notActivated =>
      'leaseStatusNotActivated',
    OwnerSubscriptionDisplayStatus.invalidLease => 'leaseStatusInvalidLease',
    OwnerSubscriptionDisplayStatus.clockError => 'leaseStatusClockError',
    OwnerSubscriptionDisplayStatus.storageError =>
      'leaseStatusStorageError',
    OwnerSubscriptionDisplayStatus.revalidationRequired =>
      'leaseStatusRevalidationRequired',
    _ => null,
  };

  /// Optional message override for shared widgets, for states that have no
  /// matching status message.
  String? get statusMessageKey => switch (display) {
    OwnerSubscriptionDisplayStatus.revoked ||
    OwnerSubscriptionDisplayStatus.invalidLease ||
    OwnerSubscriptionDisplayStatus.clockError ||
    OwnerSubscriptionDisplayStatus.storageError ||
    OwnerSubscriptionDisplayStatus.revalidationRequired =>
      'leaseStatusRevalidationNote',
    _ => null,
  };

  /// Status label key for detail rows (Owner Account screen).
  String statusKey(BuildContext context) {
    switch (display) {
      case OwnerSubscriptionDisplayStatus.active:
        return subscriptionStateKey(cardState);
      case OwnerSubscriptionDisplayStatus.revalidationRequired:
        return 'leaseStatusRevalidationRequired';
      case OwnerSubscriptionDisplayStatus.grace:
        return 'subscriptionHomeGraceBanner';
      case OwnerSubscriptionDisplayStatus.expired:
        return 'subscriptionExpired';
      case OwnerSubscriptionDisplayStatus.suspended:
        return 'subscriptionSuspended';
      case OwnerSubscriptionDisplayStatus.revoked:
        return 'subscriptionRevoked';
      case OwnerSubscriptionDisplayStatus.notActivated:
        return 'subscriptionPendingActivation';
      case OwnerSubscriptionDisplayStatus.invalidLease:
        return 'leaseStatusInvalidLease';
      case OwnerSubscriptionDisplayStatus.clockError:
        return 'leaseStatusClockError';
      case OwnerSubscriptionDisplayStatus.storageError:
        return 'leaseStatusStorageError';
    }
  }

  /// Start date text from the verified lease snapshot, or null when the
  /// snapshot has no start date (never falls back to local session dates).
  String? leaseStartDateText() {
    final raw = status?.subscriptionStartsOn;
    if (raw == null) return null;
    final date = parseCalendarDate(raw);
    if (date == null) return null;
    return formatDateOnly(date);
  }

  /// End date text from the verified lease snapshot, or null when the
  /// snapshot has no end date (never falls back to local session dates).
  String? leaseEndDateText() {
    final raw = status?.subscriptionEndsOn;
    if (raw == null) return null;
    final date = parseCalendarDate(raw);
    if (date == null) return null;
    return formatDateOnly(date);
  }
}
