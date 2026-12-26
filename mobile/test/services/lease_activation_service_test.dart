import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/lease_trust_config.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/device_key_service.dart';
import 'package:paper_factory_mobile/services/factory_binding_store.dart';
import 'package:paper_factory_mobile/services/lease_activation_service.dart';
import 'package:paper_factory_mobile/services/lease_clock.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/lease_http_transport.dart';
import 'package:paper_factory_mobile/services/lease_server_api.dart';
import 'package:paper_factory_mobile/services/lease_store.dart';
import 'package:paper_factory_mobile/services/license_revocation_marker.dart';
import 'package:paper_factory_mobile/services/revocation_proof_verifier.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/server_key_store.dart';
import 'package:paper_factory_mobile/services/subscription_clock_integrity.dart';

import 'lease_network_test_support.dart';
import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();
  late FakeLeaseHttpTransport transport;
  late FakeDeviceIdentity device;
  late InMemorySecretStore leaseSecrets;
  late LeaseStore leaseStore;
  late FactoryBindingStore bindingStore;
  late LicenseRevocationMarker revocationMarker;
  late LeaseActivationService service;

  const challengeMessage =
      'manufacturing-erp-license-challenge:v1:challenge-value';

  setUpAll(() async => fixture.initialize());

  LeaseTrustConfiguration trustConfig() => LeaseTrustConfiguration.fromRaw(
        issuer: LeaseTrustConfig.approvedIssuer,
        serverBaseUrl: 'https://lease.test.invalid',
        serverPublicKeyPem: fixture.pem,
        serverPublicKeySha256: fixture.fingerprintHex,
        serverKeyId: fixture.kid,
      );

  LeaseActivationService buildService({LeaseStore? store}) {
    final integrity = SubscriptionClockIntegrity(
      secretStore: InMemorySecretStore(),
      clock: FixedClock(DateTime.utc(2025, 12, 31)),
    );
    return LeaseActivationService(
      api: LeaseServerApi(
        trust: trustConfig(),
        transport: transport,
        requireHttps: true,
      ),
      deviceIdentity: device,
      verifierFactory: (clock, factoryAccountId) =>
          fixture.verifier(clock: clock, factoryAccountId: factoryAccountId),
      leaseStore: store ?? leaseStore,
      bindingStore: bindingStore,
      decisionTime: LeaseDecisionTime(integrity),
      revocationProofVerifier: RevocationProofVerifier(
        serverKeyStore: ServerKeyStore(
          overridePem: fixture.pem,
          overrideSha256: fixture.fingerprintHex,
        ),
        expectedIssuer: testIssuer,
      ),
      revocationMarker: revocationMarker,
    );
  }

  void enqueueEnrollment({
    int factoryId = testFactoryAccountId,
    String factoryUsername = 'factory-one',
  }) {
    transport.enqueueJson(201, {
      'device_id': 1,
      'device_fingerprint': testDeviceFingerprint,
      'factory_account_id': factoryId,
      'factory_username': factoryUsername,
      'status': 'active',
      'registered_at': '2026-01-01T00:00:00Z',
    });
  }

  void enqueueChallenge() {
    transport.enqueueJson(201, {
      'challenge_id': 'challenge-1',
      'message_to_sign': challengeMessage,
      'expires_at': '2026-01-01T00:02:00Z',
      'device_algorithm': 'ECDSA-P256-SHA256',
      'signature_encoding': 'DER',
    });
  }

  Matcher operationFailure(LeaseOperationFailure failure) =>
      throwsA(isA<LeaseOperationException>()
          .having((e) => e.failure, 'failure', failure));

  setUp(() {
    transport = FakeLeaseHttpTransport();
    device = FakeDeviceIdentity(
      pointBytes: Uint8List.fromList([0x04, ...List<int>.filled(64, 1)]),
    );
    leaseSecrets = InMemorySecretStore();
    leaseStore = LeaseStore(secretStore: leaseSecrets);
    bindingStore = FactoryBindingStore(secretStore: InMemorySecretStore());
    revocationMarker = LicenseRevocationMarker(
      secretStore: InMemorySecretStore(),
    );
    service = buildService();
  });

  Future<void> seedBinding() => bindingStore.save(
        factoryAccountId: testFactoryAccountId,
        factoryUsername: 'factory-one',
        deviceFingerprint:
            DeviceKeyService.computeDeviceFingerprint(device.pointBytes),
      );

  group('LeaseActivationService', () {
    test('completes the exact enroll, challenge, sign and validate sequence',
        () async {
      final raw = await fixture.signedEnvelopeJson();
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, raw);

      final result = await service.activate(
        enrollmentToken: 'token-1',
        appVersionCode: 5,
      );

      expect(result.inGrace, isFalse);
      expect(result.lease.kid, fixture.kid);
      expect(transport.requests, hasLength(3));
      expect(transport.requests[0].uri.path, '/api/v1/devices/enroll');
      expect(transport.requests[0].json['enrollment_token'], 'token-1');
      expect(transport.requests[0].json['public_key_pem'], device.pem);
      expect(transport.requests[1].uri.path, '/api/v1/devices/challenges');
      expect(
        transport.requests[1].json['device_fingerprint'],
        testDeviceFingerprint,
      );
      expect(transport.requests[2].uri.path, '/api/v1/devices/validate');
      expect(transport.requests[2].json['challenge_id'], 'challenge-1');
      expect(transport.requests[2].json['signature'], device.signature);
      expect(transport.requests[2].json['app_version_code'], 5);

      // Signed bytes are exactly the server-provided message.
      expect(device.lastSignedPayload, challengeMessage);

      final stored = await leaseStore.read();
      expect(stored!.rawEnvelopeJson, raw);
      // Only the Lease is persisted: no token, challenge or signature.
      expect(leaseSecrets.debugValues.keys, [LeaseStore.storageKey]);
    });

    test('rejected enrollment token is not marked consumed', () async {
      transport.enqueueJson(401, {
        'detail': {'reason': 'invalid_enrollment_token', 'message': 'bad'},
      });

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure',
                LeaseOperationFailure.enrollmentTokenRejected)
            .having((e) => e.enrollmentTokenPossiblyConsumed, 'consumed',
                isFalse)),
      );
      expect(transport.requests, hasLength(1));
      expect(device.signCalls, 0);
    });

    test('expired challenge is reported and never replayed', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueJson(401, {
        'detail': {'reason': 'challenge_expired', 'message': 'gone'},
      });

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.challengeExpired),
      );
      expect(transport.requests, hasLength(3));
    });

    test('missing device key is an explicit failure before any request',
        () async {
      device.ensureKeyError = const DeviceKeyException(
        'KEY_NOT_FOUND',
        'no key',
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.deviceKeyMissing),
      );
      expect(transport.requests, isEmpty);
    });

    test('device signing failure stops before validation', () async {
      enqueueEnrollment();
      enqueueChallenge();
      device.signError = const DeviceKeyException('SIGN_FAILED', 'nope');

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.deviceSigningFailed),
      );
      expect(transport.requests, hasLength(2));
    });

    test('network failure after enrollment marks the token possibly consumed',
        () async {      transport.enqueueError(
        const LeaseTransportException(LeaseTransportFailure.timeout),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure', LeaseOperationFailure.timeout)
            .having((e) => e.enrollmentTokenPossiblyConsumed, 'consumed',
                isTrue)),
      );
      // No automatic replay of a single-use operation.
      expect(transport.requests, hasLength(1));
    });

    test('a definitive 4xx rejection is not reported as possibly consumed',
        () async {
      transport.enqueueJson(404, {'detail': 'Not Found'});

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure',
                LeaseOperationFailure.unexpectedStatus)
            .having((e) => e.enrollmentTokenPossiblyConsumed, 'consumed',
                isFalse)),
      );
    });

    test('network failure after validation marks the challenge possibly consumed',
        () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueError(
        const LeaseTransportException(LeaseTransportFailure.timeout),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure', LeaseOperationFailure.timeout)
            .having((e) => e.challengePossiblyConsumed, 'consumed', isTrue)),
      );
      expect(transport.requests, hasLength(3));
    });

    test('invalid Lease signature does not overwrite an existing Lease',
        () async {
      final existing = await fixture.signedEnvelopeJson();
      await leaseStore.saveRawEnvelope(existing);

      final tampered = jsonDecode(await fixture.signedEnvelopeJson())
          as Map<String, dynamic>;
      final evilPayload = fixture.payload({'factory_username': 'evil'});
      tampered['canonical_payload_b64'] =
          fixture.b64url(utf8.encode(fixture.canonicalJson(evilPayload)));

      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, jsonEncode(tampered));

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseSignatureInvalid),
      );
      expect((await leaseStore.read())!.rawEnvelopeJson, existing);
    });

    test('wrong issuer is rejected', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {'issuer': 'platform-admin'},
        ),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseIssuerMismatch),
      );
      expect(await leaseStore.read(), isNull);
    });

    test('wrong KID is rejected', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {'kid': 'ed25519:${'0' * 32}'},
        ),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseKidMismatch),
      );
      expect(await leaseStore.read(), isNull);
    });

    test('wrong factory is rejected', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {'factory_account_id': 8},
        ),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseFactoryMismatch),
      );
      expect(await leaseStore.read(), isNull);
    });

    test('wrong device fingerprint is rejected', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {'device_fingerprint': 'sha256:${'2' * 64}'},
        ),
      );

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseDeviceMismatch),
      );
      expect(await leaseStore.read(), isNull);
    });

    test('malformed Lease envelope is rejected', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, '{"not":"a lease"}');

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.leaseResponseInvalid),
      );
      expect(await leaseStore.read(), isNull);
    });

    test('secure storage write failure is reported', () async {
      final failingStore = LeaseStore(secretStore: const FailingSecretStore());
      final failingService = buildService(store: failingStore);

      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      await expectLater(
        failingService.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.secureStorageFailure),
      );
    });

    test('server rejection never grants a Lease', () async {
      transport.enqueueJson(403, {
        'detail': {'reason': 'factory_suspended', 'message': 'suspended'},
      });

      await expectLater(
        service.activate(enrollmentToken: 'token-1'),
        operationFailure(LeaseOperationFailure.deviceRegistrationRejected),
      );
      expect(await leaseStore.read(), isNull);
    });
  });

  group('LeaseActivationService revalidation', () {
    test('reuses the existing device identity without enrollment', () async {
      await seedBinding();
      final existing = await fixture.signedEnvelopeJson();
      await leaseStore.saveRawEnvelope(existing);
      final renewed = await fixture.signedEnvelopeJson(
        overrides: {'factory_username': 'renewed-factory'},
      );
      enqueueChallenge();
      transport.enqueueRaw(200, renewed);

      final result = await service.revalidate();

      expect(result.lease.factoryUsername, 'renewed-factory');
      expect(transport.requests, hasLength(2));
      expect(transport.requests[0].uri.path, '/api/v1/devices/challenges');
      expect(
        transport.requests[0].json['device_fingerprint'],
        DeviceKeyService.computeDeviceFingerprint(device.pointBytes),
      );
      expect(transport.requests[1].uri.path, '/api/v1/devices/validate');
      expect(device.ensureKeyCalls, 1);
      expect((await leaseStore.read())!.rawEnvelopeJson, renewed);
    });

    test('a failed revalidation preserves the previous Lease', () async {
      await seedBinding();
      final existing = await fixture.signedEnvelopeJson();
      await leaseStore.saveRawEnvelope(existing);
      enqueueChallenge();
      transport.enqueueError(
        const LeaseTransportException(LeaseTransportFailure.timeout),
      );

      await expectLater(
        service.revalidate(),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure', LeaseOperationFailure.timeout)
            .having((e) => e.challengePossiblyConsumed, 'consumed', isTrue)),
      );
      // No automatic retry of a possibly consumed challenge.
      expect(transport.requests, hasLength(2));
      expect((await leaseStore.read())!.rawEnvelopeJson, existing);
    });

    test('a missing device key requires recovery and creates no new identity',
        () async {
      device.hasKeyValue = false;

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.deviceKeyMissing),
      );
      expect(device.ensureKeyCalls, 0);
      expect(transport.requests, isEmpty);
    });

    test('an invalidated device key is a distinct recovery failure', () async {
      device.hasKeyError = const DeviceKeyException(
        'KEY_INVALIDATED',
        'invalidated',
      );

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.deviceKeyInvalidated),
      );
      expect(transport.requests, isEmpty);
    });

    test('an invalid signature does not replace the stored Lease', () async {
      await seedBinding();
      final existing = await fixture.signedEnvelopeJson();
      await leaseStore.saveRawEnvelope(existing);
      final tampered = jsonDecode(await fixture.signedEnvelopeJson())
          as Map<String, dynamic>;
      final evil = fixture.payload({'factory_username': 'evil'});
      tampered['canonical_payload_b64'] =
          fixture.b64url(utf8.encode(fixture.canonicalJson(evil)));
      enqueueChallenge();
      transport.enqueueRaw(200, jsonEncode(tampered));

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.leaseSignatureInvalid),
      );
      expect((await leaseStore.read())!.rawEnvelopeJson, existing);
    });

    test('a Lease bound to another device is rejected and not stored',
        () async {
      await seedBinding();
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {'device_fingerprint': 'sha256:${'2' * 64}'},
        ),
      );

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.leaseDeviceMismatch),
      );
      expect(await leaseStore.read(), isNull);
    });
  });

  group('Factory-agnostic activation', () {
    test('a token for factory A activates factory A', () async {      enqueueEnrollment(factoryId: 11, factoryUsername: 'factory-a');
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {
            'factory_account_id': 11,
            'factory_username': 'factory-a',
          },
        ),
      );

      final result = await service.activate(enrollmentToken: 'token-a');

      expect(result.lease.factoryAccountId, 11);
      final binding = await bindingStore.read();
      expect(binding!.factoryAccountId, 11);
      expect(binding.factoryUsername, 'factory-a');
    });

    test('the same build activates factory B from its own token', () async {
      enqueueEnrollment(factoryId: 12, factoryUsername: 'factory-b');
      enqueueChallenge();
      transport.enqueueRaw(
        200,
        await fixture.signedEnvelopeJson(
          overrides: {
            'factory_account_id': 12,
            'factory_username': 'factory-b',
          },
        ),
      );

      final result = await service.activate(enrollmentToken: 'token-b');

      expect(result.lease.factoryAccountId, 12);
      expect((await bindingStore.read())!.factoryAccountId, 12);
    });

    test('the client never sends a factory id', () async {
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      await service.activate(enrollmentToken: 'token');

      expect(transport.requests, isNotEmpty);
      for (final request in transport.requests) {
        expect(request.json.containsKey('factory_account_id'), isFalse);
      }
    });

    test('invalid, expired, revoked and used tokens are rejected', () async {
      final cases = {
        'invalid_enrollment_token':
            LeaseOperationFailure.enrollmentTokenRejected,
        'enrollment_token_expired':
            LeaseOperationFailure.enrollmentTokenExpired,
        'enrollment_token_revoked':
            LeaseOperationFailure.enrollmentTokenRejected,
        'enrollment_token_used':
            LeaseOperationFailure.enrollmentTokenRejected,
      };
      for (final entry in cases.entries) {
        transport.enqueueJson(401, {
          'detail': {'reason': entry.key, 'message': 'rejected'},
        });
        await expectLater(
          service.activate(enrollmentToken: 'token'),
          operationFailure(entry.value),
          reason: entry.key,
        );
      }
    });

    test('revalidation without a binding requires recovery', () async {
      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.factoryBindingMissing),
      );
    });

    test('a successful activation clears the previous revocation marker',
        () async {
      await revocationMarker.markRevoked();
      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      await service.activate(enrollmentToken: 'token');

      expect(await revocationMarker.isRevoked(), isFalse);
    });

    test('a failed activation keeps the revocation marker', () async {
      await revocationMarker.markRevoked();
      transport.enqueueJson(401, {
        'detail': {'reason': 'invalid_enrollment_token', 'message': 'bad'},
      });

      await expectLater(
        service.activate(enrollmentToken: 'token'),
        operationFailure(LeaseOperationFailure.enrollmentTokenRejected),
      );
      expect(await revocationMarker.isRevoked(), isTrue);
    });
  });

  group('Device revocation', () {
    Future<Map<String, dynamic>> enqueueRevocation({
      Map<String, dynamic>? proofOverrides,
      Object? rawProof,
    }) async {
      final localFingerprint =
          DeviceKeyService.computeDeviceFingerprint(device.pointBytes);
      final proof = rawProof ??
          await fixture.signedRevocationProof(
            overrides: {
              'device_fingerprint': localFingerprint,
              ...?proofOverrides,
            },
          );
      transport.enqueueJson(403, {
        'detail': {
          'reason': 'device_revoked',
          'message': 'The device has been revoked.',
          'revocation_proof': proof,
        },
      });
      return proof is Map<String, dynamic> ? proof : <String, dynamic>{};
    }

    Future<void> seedAuthorizedDevice() async {
      await seedBinding();
      await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
    }

    test('a verified revocation clears Lease and binding and deletes the key',
        () async {
      await seedAuthorizedDevice();
      await enqueueRevocation();

      await expectLater(
        service.revalidate(),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure',
                LeaseOperationFailure.deviceRevoked)
            .having((e) => e.localStateCleared, 'cleared', isTrue)),
      );

      expect(await leaseStore.read(), isNull);
      expect(await bindingStore.read(), isNull);
      expect(device.deleteKeyCalls, 1);
    });

    test('a proof for another device cannot erase local state', () async {
      await seedAuthorizedDevice();
      await enqueueRevocation(
        proofOverrides: {'device_fingerprint': 'sha256:${'2' * 64}'},
      );

      await expectLater(
        service.revalidate(),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.failure, 'failure',
                LeaseOperationFailure.deviceRevoked)
            .having((e) => e.localStateCleared, 'cleared', isFalse)),
      );

      expect(await leaseStore.read(), isNotNull);
      expect(await bindingStore.read(), isNotNull);
      expect(device.deleteKeyCalls, 0);
    });

    test('a malformed proof cannot erase local state', () async {
      await seedAuthorizedDevice();
      await enqueueRevocation(rawProof: {'signature': 'abc'});

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.deviceRevoked),
      );

      expect(await leaseStore.read(), isNotNull);
      expect(await bindingStore.read(), isNotNull);
      expect(device.deleteKeyCalls, 0);
    });

    test('a server error is not treated as revocation', () async {
      await seedAuthorizedDevice();
      transport.enqueueJson(503, {'detail': 'busy'});

      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.unexpectedStatus),
      );

      expect(await leaseStore.read(), isNotNull);
      expect(await bindingStore.read(), isNotNull);
      expect(device.deleteKeyCalls, 0);
    });

    test('a fresh enrollment succeeds after a verified revocation', () async {
      await seedAuthorizedDevice();
      await enqueueRevocation();
      await expectLater(
        service.revalidate(),
        operationFailure(LeaseOperationFailure.deviceRevoked),
      );

      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      final result = await service.activate(enrollmentToken: 'fresh-token');

      expect(result.lease.factoryAccountId, testFactoryAccountId);
      expect(await bindingStore.read(), isNotNull);
      expect(await leaseStore.read(), isNotNull);
    });
  });

  group('Re-enrollment after revocation', () {
    test('a new enrollment replaces the revoked identity', () async {
      await revocationMarker.markRevoked();
      device.pointBytesAfterDelete = Uint8List.fromList(
        [0x04, ...List<int>.filled(64, 2)],
      );
      device.pemAfterDelete =
          '-----BEGIN PUBLIC KEY-----\nNEW-IDENTITY\n-----END PUBLIC KEY-----';
      final oldFingerprint =
          DeviceKeyService.computeDeviceFingerprint(device.pointBytes);
      final newFingerprint = DeviceKeyService.computeDeviceFingerprint(
        device.pointBytesAfterDelete!,
      );
      expect(newFingerprint, isNot(oldFingerprint));

      enqueueEnrollment();
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      await service.activate(enrollmentToken: 'new-token');

      expect(device.deleteKeyCalls, 1);
      expect(
        transport.requests[0].json['public_key_pem'],
        device.pemAfterDelete,
      );
      expect(await revocationMarker.isRevoked(), isFalse);
      expect(await bindingStore.read(), isNotNull);
      expect(await leaseStore.read(), isNotNull);
    });

    test('key deletion failure stops enrollment and keeps the marker',
        () async {
      await revocationMarker.markRevoked();
      device.deleteKeyError = const DeviceKeyException(
        'KEY_INVALIDATED',
        'cannot delete',
      );

      await expectLater(
        service.activate(enrollmentToken: 'new-token'),
        operationFailure(LeaseOperationFailure.deviceKeyInvalidated),
      );

      expect(transport.requests, isEmpty);
      expect(await revocationMarker.isRevoked(), isTrue);
    });

    test('ordinary revalidation never rotates the key', () async {
      await seedBinding();
      await leaseStore.saveRawEnvelope(await fixture.signedEnvelopeJson());
      enqueueChallenge();
      transport.enqueueRaw(200, await fixture.signedEnvelopeJson());

      await service.revalidate();

      expect(device.deleteKeyCalls, 0);
    });
  });
}
