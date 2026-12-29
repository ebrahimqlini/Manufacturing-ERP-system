import 'dart:async';

import 'package:flutter/foundation.dart';

import 'factory_subscription_access.dart';
import 'lease_activation_controller.dart';
import 'license_revalidation.dart';

/// Authoritative, application-lifetime subscription lock state.
///
/// This controller is derived only from [FactorySubscriptionAccess.isLocked].
/// It never caches a temporary UI decision or grants an operation a bypass.
class SubscriptionLockController extends ChangeNotifier {
  SubscriptionLockController({
    required this.access,
    this.revalidationTrigger,
    this.revalidationOperation,
    this.pollInterval = const Duration(seconds: 5),
  });

  final FactorySubscriptionAccess access;
  LicenseRevalidationTrigger? revalidationTrigger;
  Future<LeaseRevalidationOutcome> Function()? revalidationOperation;
  final Duration pollInterval;
  Timer? _timer;

  bool _initialized = false;
  bool _isLocked = true;
  bool _revalidating = false;
  bool _refreshing = false;
  bool _refreshQueued = false;

  bool get initialized => _initialized;
  bool get isLocked => _isLocked;
  bool get revalidating => _revalidating;

  void setRevalidationTrigger(LicenseRevalidationTrigger trigger) {
    revalidationTrigger = trigger;
  }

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
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshQueued = false;
        try {
          final locked = await access.isLocked();
          _isLocked = locked;
        } catch (_) {
          // Unknown or unreadable entitlement state fails closed.
          _isLocked = true;
        }
        _initialized = true;
        notifyListeners();
      } while (_refreshQueued);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> revalidate() async {
    if (_revalidating) return;
    _revalidating = true;
    notifyListeners();
    try {
      if (revalidationOperation != null) {
        await revalidationOperation!();
      } else {
        await revalidationTrigger?.onStartup();
      }
    } finally {
      await refresh();
      _revalidating = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
