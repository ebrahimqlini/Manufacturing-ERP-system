import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/factory_binding_store.dart';
import 'package:paper_factory_mobile/services/lease_clock.dart';
import 'package:paper_factory_mobile/services/lease_status_service.dart';
import 'package:paper_factory_mobile/services/lease_store.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/subscription_clock_integrity.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();
  late InMemorySecretStore leaseSecrets;
  late InMemorySecretStore clockSecrets;
  late FixedClock wall;
  late LeaseStore leaseStore;
  late FactoryBindingStore bindingStore;
  late LeaseStatusService service;

  setUpAll(() async => fixture.initialize());

  setUp(() async {
    leaseSecrets = InMemorySecretStore();
    clockSecrets = InMemorySecretStore();
    wall = FixedClock(DateTime.utc(2025, 12, 31));
    leaseStore = LeaseStore(secretStore: leaseSecrets);
    bindingStore = FactoryBindingStore(secretStore: InMemorySecretStore());
    await bindingStore.save(
      factoryAccountId: testFactoryAccountId,
      factoryUsername: 'factory-one',
      deviceFingerprint: testDeviceFingerprint,
    );
    final decisionTime = LeaseDecisionTime(
      SubscriptionClockIntegrity(secretStore: clockSecrets, clock: wall),
    );
    service = LeaseStatusService(
      leaseStore: leaseStore,
      bindingStore: bindingStore,
      decisionTime: decisionTime,
      verifierFactory: (clock, factoryAccountId) =>
          fixture.verifier(clock: clock, factoryAccountId: factoryAccountId),
    );
  });

  test('no stored Lease is reported as not activated', () async {
    final status = await service.inspect();
    expect(status.state, LeasePresentationState.notActivated);
    expect(status.isAuthorized, isFalse);
  });

  test('active Lease exposes only verified signed data', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.active);
    expect(status.isOfflineValid, isTrue);
    expect(status.isAuthorized, isTrue);
    expect(status.factoryUsername, 'factory-one');
    expect(status.subscriptionStartsOn, '2025-12-01');
    expect(status.subscriptionEndsOn, '2026-01-01');
    expect(status.lastValidatedAt, DateTime.utc(2026, 1, 1));
    expect(status.effectiveExpiresAt, DateTime.utc(2026, 1, 5));
    expect(status.evaluatedAt, DateTime.utc(2025, 12, 31));
    expect(status.subscriptionEndsAt, DateTime.utc(2026, 1, 2));
    expect(
      status.remainingSubscription,
      DateTime.utc(2026, 1, 2).difference(DateTime.utc(2025, 12, 31)),
    );
    expect(status.needsRevalidation, isFalse);
  });

  test('grace-period Lease is distinct from active', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    wall.set(DateTime.utc(2026, 1, 3));
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.grace);
    expect(status.isAuthorized, isTrue);
    expect(status.needsRevalidation, isTrue);
    expect(status.remainingGrace, isNotNull);
  });

  test('near the offline limit the status requires revalidation', () async {
    await leaseStore.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'subscription_ends_on': '2026-02-01',
        'grace_ends_at': '2026-02-01T00:00:00Z',
        'lease_expires_at': '2026-02-01T00:00:00Z',
      }),
    );
    wall.set(DateTime.utc(2026, 1, 13));
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.revalidationRequired);
    expect(status.isOfflineValid, isTrue);
    expect(status.needsRevalidation, isTrue);
    expect(status.effectiveExpiresAt, DateTime.utc(2026, 1, 15));
  });

  test('backward suspicion flags revalidation without denying', () async {
    await leaseStore.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'subscription_ends_on': '2026-02-01',
        'grace_ends_at': '2026-02-01T00:00:00Z',
        'lease_expires_at': '2026-02-01T00:00:00Z',
      }),
    );
    wall.set(DateTime.utc(2026, 1, 13));
    await service.inspect(); // establishes the floor
    wall.set(DateTime.utc(2026, 1, 12));
    final status = await service.inspect();

    expect(status.backwardJumpSuspected, isTrue);
    expect(status.isAuthorized, isTrue);
    expect(status.needsRevalidation, isTrue);
  });

  test('expired Lease is reported as expired', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    wall.set(DateTime.utc(2026, 1, 6));
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.expired);
    expect(status.isAuthorized, isFalse);
    expect(status.needsRevalidation, isTrue);
    // No unverified signed data is exposed for an expired Lease.
    expect(status.factoryUsername, isNull);
  });

  test('corrupt Lease storage is reported as invalid', () async {
    await leaseSecrets.write(LeaseStore.storageKey, 'garbage');
    final status = await service.inspect();
    expect(status.state, LeasePresentationState.invalidLease);
  });

  test('secure storage failure is reported as a storage error', () async {
    final failing = LeaseStatusService(
      leaseStore: LeaseStore(secretStore: const FailingSecretStore()),
      bindingStore: bindingStore,
      decisionTime: LeaseDecisionTime(
        SubscriptionClockIntegrity(
          secretStore: clockSecrets,
          clock: wall,
        ),
      ),
      verifierFactory: (clock, factoryAccountId) =>
          fixture.verifier(clock: clock, factoryAccountId: factoryAccountId),
    );
    final status = await failing.inspect();
    expect(status.state, LeasePresentationState.storageError);
  });

  test('corrupt clock state is reported as a clock error', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    await clockSecrets.write(SubscriptionClockIntegrity.storageKey, '{broken');
    final status = await service.inspect();
    expect(status.state, LeasePresentationState.clockError);
  });

  test('a Lease without an activation binding is invalid', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    await bindingStore.clear();
    final status = await service.inspect();
    expect(status.state, LeasePresentationState.invalidLease);
    expect(status.detail, 'binding-missing');
  });

  test('subscription and grace countdowns are independent', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    wall.set(DateTime.utc(2026, 1, 3));
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.grace);
    expect(status.remainingSubscription, isNotNull);
    expect(status.remainingSubscription!.isNegative, isTrue);
    expect(status.remainingGrace, const Duration(days: 2));
    expect(status.remainingGrace, isNot(equals(status.remainingSubscription)));
  });

  test('the exact subscription end boundary starts grace', () async {
    await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    wall.set(DateTime.utc(2026, 1, 2));
    final status = await service.inspect();

    expect(status.state, LeasePresentationState.grace);
    expect(status.remainingSubscription, Duration.zero);
  });

  test('offline countdown is independent of grace', () async {
    await leaseStore.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'subscription_ends_on': '2026-02-01',
        'grace_ends_at': '2026-02-01T00:00:00Z',
        'lease_expires_at': '2026-02-01T00:00:00Z',
      }),
    );
    wall.set(DateTime.utc(2026, 1, 13));
    final status = await service.inspect();

    expect(status.offlineLimitAt, DateTime.utc(2026, 1, 15));
    expect(status.remainingOffline, const Duration(days: 2));
    expect(status.remainingGrace, greaterThan(status.remainingOffline!));
    expect(status.effectiveExpiresAt, DateTime.utc(2026, 1, 15));
  });
}
