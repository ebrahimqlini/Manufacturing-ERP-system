import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'auto_sync_service.dart';
import 'license_revalidation.dart';

/// Schedules unattended encrypted snapshots after business events.
///
/// One scheduled snapshot runs every 24 hours, and another is requested after
/// every journaled business event. No network constraint is applied to these:
/// the local encrypted snapshot must work offline. Drive is only an optional
/// second step attempted when it is configured and connected. A failed Drive
/// upload keeps its journal row pending and queues [AutoSyncRetry], which waits
/// for any network (Wi-Fi or mobile data) and never overlaps a queued retry.
class AutoSyncScheduler {
  const AutoSyncScheduler._();

  static const String oneOffTask = 'factoryAutoBackupSyncNow';
  static const String periodicTask = 'factoryAutoBackupSyncPeriodic';
  static const Duration frequency = Duration(hours: 24);

  static Future<void> initialize() async {
    await Workmanager().initialize(_callbackDispatcher, isInDebugMode: false);
    await Workmanager().registerPeriodicTask(
      periodicTask,
      periodicTask,
      frequency: frequency,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
    // Separate unique task; the backup tasks above are unchanged.
    await LicenseRevalidationScheduler.register();
  }

  /// Safe to call from repositories: in widget tests, where no platform
  /// plugin is registered, the request is simply ignored.
  static Future<void> requestSync() async {
    try {
      await Workmanager().registerOneOffTask(
        oneOffTask,
        oneOffTask,
        existingWorkPolicy: ExistingWorkPolicy.keep,
      );
    } catch (_) {
      // No WorkManager channel in this isolate. Local writes remain valid.
    }
  }
}

@pragma('vm:entry-point')
void _callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    switch (routeBackgroundTask(taskName)) {
      case BackgroundTaskRoute.licenseRevalidation:
        final outcome = await LicenseRevalidationService().perform();
        return outcome.isWorkManagerSuccess;
      case BackgroundTaskRoute.autoSync:
        await const AutoSyncService().perform();
        return true;
    }
  });
}
