import 'dart:async';

import 'package:flutter/foundation.dart';

import 'lease_status_service.dart';
import 'license_revocation_marker.dart';

enum OwnerSubscriptionDisplayStatus {
  active,
  grace,
  revalidationRequired,
  expired,
  suspended,
  revoked,
  notActivated,
  invalidLease,
  clockError,
  storageError,
}

OwnerSubscriptionDisplayStatus mapOwnerSubscriptionStatus({
  required LeaseSubscriptionStatus? status,
  required bool revoked,
  required bool suspended,
}) {
  if (revoked) {
    return OwnerSubscriptionDisplayStatus.revoked;
  }
  if (status == null) {
    return OwnerSubscriptionDisplayStatus.revalidationRequired;
  }
  switch (status.state) {
    case LeasePresentationState.active:
      return OwnerSubscriptionDisplayStatus.active;
    case LeasePresentationState.grace:
      return OwnerSubscriptionDisplayStatus.grace;
    case LeasePresentationState.revalidationRequired:
      return OwnerSubscriptionDisplayStatus.active;
    case LeasePresentationState.expired:
      return suspended
          ? OwnerSubscriptionDisplayStatus.suspended
          : OwnerSubscriptionDisplayStatus.expired;
    case LeasePresentationState.notActivated:
      return suspended
          ? OwnerSubscriptionDisplayStatus.suspended
          : OwnerSubscriptionDisplayStatus.notActivated;
    case LeasePresentationState.invalidLease:
      return suspended
          ? OwnerSubscriptionDisplayStatus.suspended
          : OwnerSubscriptionDisplayStatus.invalidLease;
    case LeasePresentationState.clockError:
      return OwnerSubscriptionDisplayStatus.clockError;
    case LeasePresentationState.storageError:
      return OwnerSubscriptionDisplayStatus.storageError;
  }
}

/// Application-lifetime presentation state for the Factory Owner account.
///
/// The [LeaseStatusReader] performs cryptographic and guarded-clock validation.
/// This controller only polls and exposes that authoritative snapshot.
class OwnerSubscriptionStatusController extends ChangeNotifier {
  OwnerSubscriptionStatusController({
    required this.statusReader,
    required this.revocationMarker,
    this.pollInterval = const Duration(seconds: 30),
  });

  final LeaseStatusReader statusReader;
  final LicenseRevocationMarker revocationMarker;
  final Duration pollInterval;
  Timer? _timer;
  bool _refreshing = false;

  LeaseSubscriptionStatus? _status;
  bool _revoked = false;
  bool _initialized = false;

  LeaseSubscriptionStatus? get status => _status;
  bool get revoked => _revoked;
  bool get initialized => _initialized;

  Future<void> start() async {
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) {
      refresh();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      _revoked = await revocationMarker.isRevoked();
      _status = await statusReader.inspect();
      _initialized = true;
      notifyListeners();
    } catch (_) {
      _status = const LeaseSubscriptionStatus(
        state: LeasePresentationState.storageError,
        detail: 'status-refresh',
      );
      _initialized = true;
      notifyListeners();
    } finally {
      _refreshing = false;
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
