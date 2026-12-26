import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/auto_sync_retry.dart';
import 'package:paper_factory_mobile/services/auto_sync_scheduler.dart';

void main() {
  test('the scheduled automatic backup runs once every 24 hours', () {
    expect(AutoSyncScheduler.frequency, const Duration(hours: 24));
  });

  test('a failed upload uses one distinct delayed retry task', () {
    expect(AutoSyncRetry.delay, const Duration(minutes: 15));
    expect(AutoSyncRetry.taskName, isNot(AutoSyncScheduler.oneOffTask));
    expect(AutoSyncRetry.taskName, isNot(AutoSyncScheduler.periodicTask));
  });
}
