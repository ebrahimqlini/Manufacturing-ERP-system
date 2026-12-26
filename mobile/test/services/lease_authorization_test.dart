import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/lease_authorization.dart';
import 'package:paper_factory_mobile/services/lease_store.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();
  late InMemorySecretStore secrets;
  late LeaseStore store;

  setUpAll(() async => fixture.initialize());

  setUp(() {
    secrets = InMemorySecretStore();
    store = LeaseStore(secretStore: secrets);
  });

  LeaseAuthorization buildAuthorization({
    required Clock clock,
    int? factoryAccountId = testFactoryAccountId,
    String? pin,
    String? keyPem,
    LeaseStore? leaseStore,
  }) {
    return LeaseAuthorization(
      leaseStore: leaseStore ?? store,
      leaseVerifier: fixture.verifier(
        clock: clock,
        factoryAccountId: factoryAccountId,
        pin: pin,
        keyPem: keyPem,
      ),
      clock: clock,
      expectedFactoryAccountId: factoryAccountId,
    );
  }

  test('no stored lease is denied', () async {
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedNoLease);
    expect(result.isAuthorized, isFalse);
  });

  test('valid signed lease is authorized', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();

    expect(result.decision, LeaseAuthorizationDecision.authorized);
    expect(result.isAuthorized, isTrue);
    expect(result.effectiveExpiresAt, DateTime.utc(2026, 1, 5));
  });

  test('grace-period lease is authorized in grace', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 3)))
            .authorize();

    expect(result.decision, LeaseAuthorizationDecision.authorizedInGrace);
    expect(result.inGrace, isTrue);
    expect(result.isAuthorized, isTrue);
  });

  test('expired lease is denied', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 6)))
            .authorize();

    expect(result.decision, LeaseAuthorizationDecision.deniedExpired);
    expect(result.isAuthorized, isFalse);
  });

  test('exact expiry boundary is denied', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 5)))
            .authorize();

    expect(result.decision, LeaseAuthorizationDecision.deniedExpired);
  });

  test('14-day validation limit is enforced', () async {
    await store.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'grace_ends_at': '2026-02-01T00:00:00Z',
        'lease_expires_at': '2026-02-01T00:00:00Z',
      }),
    );

    final before =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 14, 23, 59)))
            .authorize();
    expect(before.decision, LeaseAuthorizationDecision.authorizedInGrace);
    expect(before.effectiveExpiresAt, DateTime.utc(2026, 1, 15));

    final atLimit =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 15)))
            .authorize();
    expect(atLimit.decision, LeaseAuthorizationDecision.deniedExpired);
  });

  test('grace-end limit is enforced', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());

    final before =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 4, 23, 59)))
            .authorize();
    expect(before.decision, LeaseAuthorizationDecision.authorizedInGrace);
    expect(before.effectiveExpiresAt, DateTime.utc(2026, 1, 5));

    final atLimit =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2026, 1, 5)))
            .authorize();
    expect(atLimit.decision, LeaseAuthorizationDecision.deniedExpired);
  });

  test('the earlier of grace and the 14-day limit is authoritative', () {
    final graceEarlier = LicenseLeaseModel.fromJson(fixture.payload());
    expect(LeaseAuthorization.effectiveExpiry(graceEarlier), DateTime.utc(2026, 1, 5));

    final fourteenEarlier = LicenseLeaseModel.fromJson(
      fixture.payload({
        'grace_ends_at': '2026-02-01T00:00:00Z',
        'lease_expires_at': '2026-02-01T00:00:00Z',
      }),
    );
    expect(LeaseAuthorization.effectiveExpiry(fourteenEarlier), DateTime.utc(2026, 1, 15));
  });

  test('wrong KID is denied', () async {
    await store.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'kid': 'ed25519:${'0' * 32}',
      }),
    );
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedInvalidKey);
  });

  test('wrong factory account id is denied', () async {
    await store.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {'factory_account_id': 8}),
    );
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedWrongFactory);
  });

  test('wrong device fingerprint is denied', () async {
    await store.saveRawEnvelope(
      await fixture.signedEnvelopeJson(overrides: {
        'device_fingerprint': 'sha256:${'2' * 64}',
      }),
    );
    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedWrongDevice);
  });

  test('missing trusted public-key configuration is denied', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result = await buildAuthorization(
      clock: FixedClock(DateTime.utc(2025, 12, 31)),
      pin: '',
      keyPem: '',
    ).authorize();

    expect(result.decision, LeaseAuthorizationDecision.deniedInvalidKey);
    expect(result.isAuthorized, isFalse);
  });

  test('missing expected factory id is denied', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final result = await buildAuthorization(
      clock: FixedClock(DateTime.utc(2025, 12, 31)),
      factoryAccountId: null,
    ).authorize();

    expect(result.decision, LeaseAuthorizationDecision.deniedConfiguration);
    expect(result.isAuthorized, isFalse);
  });

  test('malformed stored lease is denied', () async {
    final envelope = await fixture.signedEnvelope();
    (envelope['payload'] as Map<String, dynamic>).remove('device_fingerprint');
    await secrets.write(
      LeaseStore.storageKey,
      jsonEncode({
        'format': LeaseStore.storageFormat,
        'version': 1,
        'raw_envelope': jsonEncode(envelope),
      }),
    );

    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedMalformed);
  });

  test('invalid signature is denied', () async {
    final envelope = await fixture.signedEnvelope();
    // Replace the signed bytes but keep the original signature. The parsed
    // `payload` field is deliberately left untouched: the verifier must rely
    // on the canonical bytes, never on the parsed map.
    final tampered = Map<String, dynamic>.from(
      envelope['payload'] as Map<String, dynamic>,
    );
    tampered['factory_username'] = 'evil';
    envelope['canonical_payload_b64'] =
        fixture.b64url(utf8.encode(fixture.canonicalJson(tampered)));
    await store.saveRawEnvelope(jsonEncode(envelope));

    final result =
        await buildAuthorization(clock: FixedClock(DateTime.utc(2025, 12, 31)))
            .authorize();
    expect(result.decision, LeaseAuthorizationDecision.deniedInvalidSignature);
  });

  test('storage failure fails closed', () async {
    final failingStore = LeaseStore(secretStore: const FailingSecretStore());
    final result = await buildAuthorization(
      clock: FixedClock(DateTime.utc(2025, 12, 31)),
      leaseStore: failingStore,
    ).authorize();

    expect(result.decision, LeaseAuthorizationDecision.deniedStorageFailure);
    expect(result.isAuthorized, isFalse);
  });

  test('clock is used consistently and expiry is never extended', () async {
    await store.saveRawEnvelope(await fixture.signedEnvelopeJson());
    final clock = FixedClock(DateTime.utc(2025, 12, 31));
    final authorization = buildAuthorization(clock: clock);

    final model = LicenseLeaseModel.fromJson(fixture.payload());
    expect((await authorization.authorize()).decision,
        LeaseAuthorizationDecision.authorized);
    expect(LeaseAuthorization.effectiveExpiry(model), DateTime.utc(2026, 1, 5));

    clock.set(DateTime.utc(2026, 1, 6));
    expect((await authorization.authorize()).decision,
        LeaseAuthorizationDecision.deniedExpired);
    // The signed expiry did not move with the local clock.
    expect(LeaseAuthorization.effectiveExpiry(model), DateTime.utc(2026, 1, 5));
  });
}
