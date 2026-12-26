import 'package:workmanager/workmanager.dart';

import 'lease_activation_controller.dart';
import 'lease_runtime.dart';
import 'license_revocation_marker.dart';
import 'secret_store.dart';

export 'license_revocation_marker.dart';

/// Which background task a WorkManager callback should run.
enum BackgroundTaskRoute { autoSync, licenseRevalidation }

/// Routes a WorkManager task name to its handler.
///
/// Unknown names keep the historical behavior (auto-sync backup), so the
/// existing backup/Drive tasks are never disabled by the licensing task.
BackgroundTaskRoute routeBackgroundTask(String taskName) {
  if (taskName == LicenseRevalidationScheduler.taskName) {
    return BackgroundTaskRoute.licenseRevalidation;
  }
  return BackgroundTaskRoute.autoSync;
}

/// Registers the periodic license revalidation task.
///
/// Unique name + `keep` policy: re-running the app never creates duplicates,
/// and the existing backup tasks are untouched.
class LicenseRevalidationScheduler {
  const LicenseRevalidationScheduler._();

  static const String taskName = 'paperfactory_license_revalidation';
  static const Duration frequency = Duration(minutes: 15);
  static final Constraints constraints =
      Constraints(networkType: NetworkType.connected);

  static Future<void> register() async {
    await Workmanager().registerPeriodicTask(
      taskName,
      taskName,
      frequency: frequency,
      constraints: constraints,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }
}

/// Durable flag written after a verified device revocation.
///
/// Re-exported from `license_revocation_marker.dart`; kept here for existing
/// imports.

/// Runs one background license revalidation using the existing services.
///
/// The [LeaseActivationController] owns the cross-isolate lock; this service
/// does not acquire it again.
class LicenseRevalidationService {
  LicenseRevalidationService({
    Future<LeaseRevalidationOutcome> Function()? revalidate,
    LicenseRevocationMarker? marker,
  })  : _revalidate = revalidate ?? _productionRevalidate,
        _marker = marker ??
            LicenseRevocationMarker(secretStore: SecureSecretStore());

  final Future<LeaseRevalidationOutcome> Function() _revalidate;
  final LicenseRevocationMarker _marker;

  static Future<LeaseRevalidationOutcome> _productionRevalidate() {
    return LeaseRuntime.production()
        .activationController
        .revalidate(trigger: 'worker');
  }

  /// Returns the explicit outcome. Only `success` and `revoked` count as
  /// WorkManager success; a skipped or failed attempt is not reported as one.
  Future<LeaseRevalidationOutcome> perform() async {
    // A completed revocation is terminal: never contact the server again and
    // never touch the marker or any remaining state.
    if (await _marker.isRevoked()) {
      return LeaseRevalidationOutcome.skipped;
    }
    final outcome = await _revalidate();
    if (outcome == LeaseRevalidationOutcome.revoked) {
      await _marker.markRevoked();
    }
    return outcome;
  }
}

extension LeaseRevalidationOutcomeWorkManager on LeaseRevalidationOutcome {
  bool get isWorkManagerSuccess =>
      this == LeaseRevalidationOutcome.success ||
      this == LeaseRevalidationOutcome.revoked ||
      this == LeaseRevalidationOutcome.skipped;
}

/// Starts a non-blocking revalidation at startup and on resume.
///
/// The UI never waits for the network: the local Lease keeps working while the
/// attempt runs in the background under the shared lock.
class LicenseRevalidationTrigger {
  LicenseRevalidationTrigger({
    LeaseActivationController? controller,
    LicenseRevocationMarker? marker,
  })  : _controller =
            controller ?? LeaseRuntime.production().activationController,
        _marker = marker ??
            LicenseRevocationMarker(secretStore: SecureSecretStore());

  final LeaseActivationController _controller;
  final LicenseRevocationMarker _marker;
  bool _inFlight = false;

  Future<void> onStartup() => _attempt();

  Future<void> onResumed() => _attempt();

  Future<void> _attempt() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      if (await _marker.isRevoked()) return;
      final outcome = await _controller.revalidate(trigger: 'startup');
      if (outcome == LeaseRevalidationOutcome.revoked) {
        await _marker.markRevoked();
      }
    } finally {
      _inFlight = false;
    }
  }
}
