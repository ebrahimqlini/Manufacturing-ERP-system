import 'package:workmanager/workmanager.dart';

/// Delayed retry for a failed Drive upload.
///
/// The scheduled snapshot itself has no network constraint, so the encrypted
/// local file is always written even offline. Only this retry waits for any
/// available network (`NetworkType.connected` accepts Wi-Fi and mobile data).
/// Repeated requests use [ExistingWorkPolicy.keep], so there is only ever one
/// queued retry and jobs cannot overlap.
class AutoSyncRetry {
  const AutoSyncRetry._();

  static const String taskName = 'factoryAutoBackupSyncRetry';
  static const Duration delay = Duration(minutes: 15);

  /// Safe to call from a background isolate where WorkManager is unavailable.
  static Future<void> request() async {
    try {
      await Workmanager().registerOneOffTask(
        taskName,
        taskName,
        initialDelay: delay,
        existingWorkPolicy: ExistingWorkPolicy.keep,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (_) {
      // No WorkManager channel: the next journaled event or the 24-hour task
      // still retries. Never crash the backup isolate over a scheduling error.
    }
  }
}
