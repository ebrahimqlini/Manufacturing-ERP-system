import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/services/lease_activation_controller.dart';
import 'package:paper_factory_mobile/services/lease_activation_service.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/lease_revalidation_lock.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  LeaseActivationResult successResult() => LeaseActivationResult(
        lease: LicenseLeaseModel.fromJson(fixture.payload()),
        inGrace: false,
        effectiveExpiresAt: DateTime.utc(2026, 1, 5),
      );

  test('successful activation reaches the success state', () async {
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
    );

    await controller.activate('token');

    expect(controller.state.isSuccess, isTrue);
    expect(controller.state.result?.lease.kid, fixture.kid);
  });

  test('empty token fails without calling the service', () async {
    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) async {
        calls++;
        return successResult();
      },
    );

    await controller.activate('   ');

    expect(calls, 0);
    expect(controller.state.isFailure, isTrue);
    expect(
      controller.state.failure,
      LeaseOperationFailure.enrollmentTokenRejected,
    );
  });

  test('duplicate submissions are ignored while running', () async {
    final completer = Completer<LeaseActivationResult>();
    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) {
        calls++;
        return completer.future;
      },
    );

    final first = controller.activate('token');
    await controller.activate('token');

    expect(calls, 1);
    expect(controller.state.isRunning, isTrue);

    completer.complete(successResult());
    await first;
    expect(controller.state.isSuccess, isTrue);
  });

  test('ambiguous outcome preserves the consumed flags', () async {
    final controller = LeaseActivationController(
      activate: (_) async => throw const LeaseOperationException(
        LeaseOperationFailure.timeout,
        enrollmentTokenPossiblyConsumed: true,
        challengePossiblyConsumed: true,
      ),
    );

    await controller.activate('token');

    expect(controller.state.isFailure, isTrue);
    expect(controller.state.failure, LeaseOperationFailure.timeout);
    expect(controller.state.enrollmentTokenPossiblyConsumed, isTrue);
    expect(controller.state.challengePossiblyConsumed, isTrue);
  });

  test('unknown failures never become success and hide details', () async {
    final controller = LeaseActivationController(
      activate: (_) async => throw StateError('internal detail'),
    );

    await controller.activate('token');

    expect(controller.state.isFailure, isTrue);
    expect(controller.state.isSuccess, isFalse);
    expect(controller.state.failure, isNull);
    expect(controller.state.errorDetail, 'unexpected');
  });

  test('reset returns to idle after a failure', () async {
    final controller = LeaseActivationController(
      activate: (_) async => throw const LeaseOperationException(
        LeaseOperationFailure.networkUnavailable,
      ),
    );

    await controller.activate('token');
    controller.reset();

    expect(controller.state.phase, LeaseActivationPhase.idle);
  });

  test('revalidate runs once with a duplicate guard', () async {    final completer = Completer<LeaseActivationResult>();
    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
      revalidate: (_) {
        calls++;
        return completer.future;
      },
    );

    final first = controller.revalidate();
    await controller.revalidate();
    expect(calls, 1);

    completer.complete(successResult());
    await first;
    expect(controller.state.isSuccess, isTrue);
  });

  test('revalidate reports alreadyRunning while the lock is held', () async {
    final dir = await Directory.systemTemp.createTemp('controller_lock_');
    addTearDown(() => dir.delete(recursive: true));
    final lock = LeaseRevalidationLock(directoryProvider: () async => dir);
    final acquired = Completer<void>();
    final gate = Completer<void>();
    final holding = lock.runExclusive((ownership) async {
      acquired.complete();
      await gate.future;
      return 1;
    });
    await acquired.future;

    var calls = 0;
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
      revalidate: (_) async {
        calls++;
        return successResult();
      },
      lock: lock,
    );

    expect(
      await controller.revalidate(),
      LeaseRevalidationOutcome.alreadyRunning,
    );
    expect(calls, 0);

    gate.complete();
    await holding;
  });

  test('revalidate reports revoked only with verified local clearing',
      () async {
    final verified = LeaseActivationController(
      activate: (_) async => successResult(),
      revalidate: (_) async => throw const LeaseOperationException(
        LeaseOperationFailure.deviceRevoked,
        localStateCleared: true,
      ),
    );
    expect(await verified.revalidate(), LeaseRevalidationOutcome.revoked);

    final unverified = LeaseActivationController(
      activate: (_) async => successResult(),
      revalidate: (_) async => throw const LeaseOperationException(
        LeaseOperationFailure.deviceRevoked,
      ),
    );
    expect(
      await unverified.revalidate(),
      LeaseRevalidationOutcome.permanentFailure,
    );
  });

  test('a timeout is reported as retryable', () async {
    final controller = LeaseActivationController(
      activate: (_) async => successResult(),
      revalidate: (_) async => throw const LeaseOperationException(
        LeaseOperationFailure.timeout,
      ),
    );
    expect(
      await controller.revalidate(),
      LeaseRevalidationOutcome.retryableFailure,
    );
  });
}
