import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/lease_activation_controller.dart';
import 'package:paper_factory_mobile/services/lease_revalidation_lock.dart';
import 'package:paper_factory_mobile/services/license_revalidation.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:workmanager/workmanager.dart';

import 'lease_test_support.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lease_revalidation_');
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // Best effort.
    }
  });

  LeaseRevalidationLock testLock({
    Duration staleAfter = const Duration(minutes: 10),
  }) {
    return LeaseRevalidationLock(
      directoryProvider: () async => tempDir,
      staleAfter: staleAfter,
    );
  }

  group('background task routing', () {
    test('the license task routes to licensing only', () {
      expect(
        routeBackgroundTask(LicenseRevalidationScheduler.taskName),
        BackgroundTaskRoute.licenseRevalidation,
      );
    });

    test('existing backup tasks keep their behavior', () {
      for (final name in [
        'factoryAutoBackupSyncPeriodic',
        'factoryAutoBackupSyncNow',
        'factoryAutoBackupSyncRetry',
        'anythingElse',
      ]) {
        expect(routeBackgroundTask(name), BackgroundTaskRoute.autoSync,
            reason: name);
      }
    });
  });

  group('scheduler configuration', () {
    test('15 minutes with a connected network constraint', () {
      expect(
        LicenseRevalidationScheduler.taskName,
        'paperfactory_license_revalidation',
      );
      expect(
        LicenseRevalidationScheduler.frequency,
        const Duration(minutes: 15),
      );
      expect(
        LicenseRevalidationScheduler.constraints.networkType,
        NetworkType.connected,
      );
    });
  });

  group('revocation marker', () {
    test('persists across instances and clears', () async {
      final secrets = InMemorySecretStore();
      final marker = LicenseRevocationMarker(secretStore: secrets);

      expect(await marker.isRevoked(), isFalse);
      await marker.markRevoked(DateTime.utc(2026, 1, 1));
      expect(await marker.isRevoked(), isTrue);
      expect(
        await LicenseRevocationMarker(secretStore: secrets).isRevoked(),
        isTrue,
      );

      await marker.clear();
      expect(await marker.isRevoked(), isFalse);
    });

    test('storage errors are treated as absent', () async {
      final marker = LicenseRevocationMarker(
        secretStore: const FailingSecretStore(),
      );
      expect(await marker.isRevoked(), isFalse);
    });
  });

  group('shared revalidation lock', () {
    test('only one holder runs at a time', () async {
      final acquired = Completer<void>();
      final gate = Completer<void>();
      final lock = testLock();

      final first = lock.runExclusive((ownership) async {
        acquired.complete();
        await gate.future;
        return 1;
      });
      await acquired.future;
      expect(await lock.runExclusive((ownership) async => 2), isNull);

      gate.complete();
      expect(await first, 1);
      expect(await lock.runExclusive((ownership) async => 3), 3);
    });

    test('a stale lock is reclaimed after a crash', () async {
      final lockFile = File(
        '${tempDir.path}${Platform.pathSeparator}${LeaseRevalidationLock.lockName}',
      );
      await lockFile.create();

      var ran = false;
      final result = await testLock(
        staleAfter: Duration.zero,
      ).runExclusive((ownership) async {
        ran = true;
        return 1;
      });

      expect(result, 1);
      expect(ran, isTrue);
    });

    test('an old owner cannot commit after the lock was reclaimed', () async {
      final lock = testLock(staleAfter: Duration.zero);
      final acquired = Completer<void>();
      final gate = Completer<void>();
      var committed = false;

      final pending = lock.runExclusive((ownership) async {
        acquired.complete();
        await gate.future;
        // A stale process must re-check ownership before committing.
        if (await ownership.isStillOwner()) committed = true;
      });
      await acquired.future;

      final lockFile = File(
        '${tempDir.path}${Platform.pathSeparator}${LeaseRevalidationLock.lockName}',
      );
      // Simulate a second process reclaiming the lock after the TTL.
      await lockFile.delete();
      await lockFile.create();
      await lockFile.writeAsString('{"owner":"newer-owner"}');

      gate.complete();
      await pending;

      expect(committed, isFalse);
    });
  });

  group('revalidation service', () {
    test('marks revocation for a revoked outcome', () async {
      final marker = LicenseRevocationMarker(
        secretStore: InMemorySecretStore(),
      );
      final service = LicenseRevalidationService(
        revalidate: () async => LeaseRevalidationOutcome.revoked,
        marker: marker,
      );

      expect(await service.perform(), LeaseRevalidationOutcome.revoked);
      expect(await marker.isRevoked(), isTrue);
    });

    test('a non-revoked failure does not mark revocation', () async {
      final marker = LicenseRevocationMarker(
        secretStore: InMemorySecretStore(),
      );
      final service = LicenseRevalidationService(
        revalidate: () async => LeaseRevalidationOutcome.permanentFailure,
        marker: marker,
      );

      await service.perform();
      expect(await marker.isRevoked(), isFalse);
    });

    test('a network failure does not mark revocation', () async {
      final marker = LicenseRevocationMarker(
        secretStore: InMemorySecretStore(),
      );
      final service = LicenseRevalidationService(
        revalidate: () async => LeaseRevalidationOutcome.retryableFailure,
        marker: marker,
      );

      await service.perform();
      expect(await marker.isRevoked(), isFalse);
    });

    test('a successful revalidation does not mark revocation', () async {
      final marker = LicenseRevocationMarker(
        secretStore: InMemorySecretStore(),
      );
      final service = LicenseRevalidationService(
        revalidate: () async => LeaseRevalidationOutcome.success,
        marker: marker,
      );

      await service.perform();
      expect(await marker.isRevoked(), isFalse);
    });
  });

  group('post-revocation worker', () {
    test('a present marker skips without any server attempt', () async {
      final secrets = InMemorySecretStore();
      final marker = LicenseRevocationMarker(secretStore: secrets);
      await marker.markRevoked(DateTime.utc(2026, 1, 1));
      final markerValueBefore =
          secrets.debugValues[LicenseRevocationMarker.storageKey];

      var calls = 0;
      final service = LicenseRevalidationService(
        revalidate: () async {
          calls++;
          return LeaseRevalidationOutcome.success;
        },
        marker: marker,
      );

      final outcome = await service.perform();

      expect(outcome, LeaseRevalidationOutcome.skipped);
      expect(outcome.isWorkManagerSuccess, isTrue);
      expect(calls, 0);
      expect(
        secrets.debugValues[LicenseRevocationMarker.storageKey],
        markerValueBefore,
      );
    });

    test('a missing Lease without a marker is not skipped', () async {
      final marker = LicenseRevocationMarker(
        secretStore: InMemorySecretStore(),
      );
      final service = LicenseRevalidationService(
        revalidate: () async => LeaseRevalidationOutcome.permanentFailure,
        marker: marker,
      );

      expect(
        await service.perform(),
        LeaseRevalidationOutcome.permanentFailure,
      );
    });

    test('outcomes map to WorkManager results explicitly', () {
      expect(LeaseRevalidationOutcome.success.isWorkManagerSuccess, isTrue);
      expect(LeaseRevalidationOutcome.revoked.isWorkManagerSuccess, isTrue);
      expect(LeaseRevalidationOutcome.skipped.isWorkManagerSuccess, isTrue);
      expect(
        LeaseRevalidationOutcome.alreadyRunning.isWorkManagerSuccess,
        isFalse,
      );
      expect(
        LeaseRevalidationOutcome.retryableFailure.isWorkManagerSuccess,
        isFalse,
      );
      expect(
        LeaseRevalidationOutcome.permanentFailure.isWorkManagerSuccess,
        isFalse,
      );
    });
  });
}
