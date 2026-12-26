import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/lease_authorization.dart';
import 'package:paper_factory_mobile/services/lease_clock.dart';
import 'package:paper_factory_mobile/services/lease_store.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/subscription_clock_integrity.dart';

import 'lease_test_support.dart';

class _CountingClock implements Clock {
  _CountingClock(this._inner);

  final Clock _inner;
  int reads = 0;

  @override
  DateTime now() {
    reads++;
    return _inner.now();
  }
}

class _CountingClockIntegrity extends SubscriptionClockIntegrity {
  _CountingClockIntegrity({required super.secretStore, required super.clock});

  int observations = 0;
  ClockObservation? last;

  @override
  Future<ClockObservation> observe() async {
    observations++;
    final observation = await super.observe();
    last = observation;
    return observation;
  }
}

void main() {
  final fixture = LeaseTestFixture();
  late InMemorySecretStore clockSecrets;
  late InMemorySecretStore leaseSecrets;
  late FixedClock wall;
  late _CountingClock countingWall;
  late _CountingClockIntegrity clockIntegrity;
  late LeaseDecisionTime decisionTime;
  late LeaseStore leaseStore;

  setUpAll(() async => fixture.initialize());

  setUp(() {
    clockSecrets = InMemorySecretStore();
    leaseSecrets = InMemorySecretStore();
    wall = FixedClock(DateTime.utc(2025, 12, 31));
    countingWall = _CountingClock(wall);
    clockIntegrity = _CountingClockIntegrity(
      secretStore: clockSecrets,
      clock: countingWall,
    );
    decisionTime = LeaseDecisionTime(clockIntegrity);
    leaseStore = LeaseStore(secretStore: leaseSecrets);
  });

  LeaseAuthorization authorizationFor(LeaseDecisionClock clock) {
    return LeaseAuthorization(
      leaseStore: leaseStore,
      leaseVerifier: fixture.verifier(clock: clock),
      clock: clock,
      expectedFactoryAccountId: testFactoryAccountId,
    );
  }

  group('Lease decision clock', () {
    test('exactly one clock observation per decision', () async {
      final clock = await decisionTime.capture();
      expect(clockIntegrity.observations, 1);

      await authorizationFor(clock).authorize();
      expect(clockIntegrity.observations, 1);

      await decisionTime.capture();
      expect(clockIntegrity.observations, 2);
    });

    test('the captured instant is the one exposed to the decision', () async {
      final clock = await decisionTime.capture();
      expect(clock.now(), clockIntegrity.last!.effectiveNow);
      expect(clock.capturedNow, clock.now());
      expect(clock.now().isUtc, isTrue);
    });

    test('no additional wall-clock read during a decision', () async {
      final raw = await fixture.signedEnvelopeJson();
      await leaseStore.saveRawEnvelope(raw);
      final clock = await decisionTime.capture();
      final readsAfterCapture = countingWall.reads;

      final response = LicenseLeaseResponse.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      await fixture.verifier(clock: clock).verify(response);
      await authorizationFor(clock).authorize();

      expect(countingWall.reads, readsAfterCapture);
    });

    test('backward suspicion does not deny a valid lease', () async {
      await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
      wall.set(DateTime.utc(2026, 1, 3));
      await decisionTime.capture(); // establishes the floor
      wall.set(DateTime.utc(2025, 12, 31));

      final clock = await decisionTime.capture();
      expect(clock.backwardJumpSuspected, isTrue);
      expect(clock.now(), DateTime.utc(2026, 1, 3));

      final result = await authorizationFor(clock).authorize();
      expect(result.isAuthorized, isTrue);
      expect(result.decision, LeaseAuthorizationDecision.authorizedInGrace);
    });

    test('expired lease is denied despite backward suspicion', () async {
      await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
      wall.set(DateTime.utc(2026, 1, 6));
      await decisionTime.capture(); // floor is already past grace
      wall.set(DateTime.utc(2025, 12, 31));

      final clock = await decisionTime.capture();
      expect(clock.backwardJumpSuspected, isTrue);
      expect(clock.now(), DateTime.utc(2026, 1, 6));

      final result = await authorizationFor(clock).authorize();
      expect(result.decision, LeaseAuthorizationDecision.deniedExpired);
    });

    test('a forward jump can never be reversed', () async {
      wall.set(DateTime.utc(2026, 1, 1));
      await decisionTime.capture();
      wall.set(DateTime.utc(2026, 2, 1));
      await decisionTime.capture();
      wall.set(DateTime.utc(2026, 1, 1));

      final clock = await decisionTime.capture();
      expect(clock.now(), DateTime.utc(2026, 2, 1));
    });

    test('corrupt clock storage fails closed and is not overwritten', () async {
      await clockSecrets.write(SubscriptionClockIntegrity.storageKey, '{broken');

      await expectLater(
        decisionTime.capture(),
        throwsA(isA<LeaseClockException>().having(
          (e) => e.failure,
          'failure',
          LeaseClockFailure.corruptedState,
        )),
      );
      expect(
        await clockSecrets.read(SubscriptionClockIntegrity.storageKey),
        '{broken',
      );
    });

    test('missing clock state is a legitimate first run', () async {
      final clock = await decisionTime.capture();
      expect(clock.now(), DateTime.utc(2025, 12, 31));
    });

    test('clock storage failure fails closed', () async {
      final failing = LeaseDecisionTime(
        SubscriptionClockIntegrity(
          secretStore: const FailingSecretStore(),
          clock: FixedClock(DateTime.utc(2026, 1, 1)),
        ),
      );
      await expectLater(
        failing.capture(),
        throwsA(isA<LeaseClockException>().having(
          (e) => e.failure,
          'failure',
          LeaseClockFailure.storageFailure,
        )),
      );
    });

    test('verified timestamp update cannot extend validity', () async {
      final clock = await decisionTime.capture();
      final before = clock.now();

      await clock.noteVerifiedLeaseTimestamp(DateTime.utc(2027, 6, 1));

      expect(clock.now(), before);
    });

    test('missing lease remains denied', () async {
      final clock = await decisionTime.capture();
      final result = await authorizationFor(clock).authorize();
      expect(result.decision, LeaseAuthorizationDecision.deniedNoLease);
    });

    test('corrupt lease remains denied', () async {
      await leaseSecrets.write(LeaseStore.storageKey, 'garbage');
      final clock = await decisionTime.capture();
      final result = await authorizationFor(clock).authorize();
      expect(result.decision, LeaseAuthorizationDecision.deniedMalformed);
    });

    test('signed boundaries with the decision clock', () async {
      await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());

      // Inclusive subscription end date.
      wall.set(DateTime.utc(2026, 1, 1, 23, 59));
      var clock = await decisionTime.capture();
      expect(
        (await authorizationFor(clock).authorize()).decision,
        LeaseAuthorizationDecision.authorized,
      );

      // Inside the 3-day grace.
      wall.set(DateTime.utc(2026, 1, 4, 23, 59));
      clock = await decisionTime.capture();
      expect(
        (await authorizationFor(clock).authorize()).decision,
        LeaseAuthorizationDecision.authorizedInGrace,
      );

      // Exclusive grace end boundary.
      wall.set(DateTime.utc(2026, 1, 5));
      clock = await decisionTime.capture();
      expect(
        (await authorizationFor(clock).authorize()).decision,
        LeaseAuthorizationDecision.deniedExpired,
      );
    });

    test('14-day maximum enforced with the decision clock', () async {
      await leaseStore.saveRawEnvelope(
        await fixture.signedEnvelopeJson(overrides: {
          'grace_ends_at': '2026-02-01T00:00:00Z',
          'lease_expires_at': '2026-02-01T00:00:00Z',
        }),
      );
      wall.set(DateTime.utc(2026, 1, 15));
      final clock = await decisionTime.capture();
      expect(
        (await authorizationFor(clock).authorize()).decision,
        LeaseAuthorizationDecision.deniedExpired,
      );
    });
  });
}
