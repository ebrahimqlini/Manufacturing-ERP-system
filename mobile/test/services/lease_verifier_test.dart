import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paper_factory_mobile/models/license_lease.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/device_key_service.dart';
import 'package:paper_factory_mobile/services/lease_verifier.dart';
import 'package:paper_factory_mobile/services/server_key_store.dart';

const _issuer = 'manufacturing-erp-license-server';
const _factoryAccountId = 7;
const _deviceFingerprint =
    'sha256:1111111111111111111111111111111111111111111111111111111111111111';
const _spkiPrefix = [
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00, //
];

void main() {
  final algorithm = Ed25519();
  late SimpleKeyPair keyPair;
  late SimplePublicKey publicKey;
  late Uint8List rawPublicKey;
  late String fingerprintHex;
  late String kid;
  late String pem;

  setUpAll(() async {
    // Deterministic test-only seed. Never a production key.
    keyPair = await algorithm.newKeyPairFromSeed(
      List<int>.generate(32, (i) => (i * 7 + 1) & 0xff),
    );
    publicKey = await keyPair.extractPublicKey();
    rawPublicKey = Uint8List.fromList(publicKey.bytes);
    fingerprintHex = crypto.sha256.convert(rawPublicKey).toString();
    kid = 'ed25519:${fingerprintHex.substring(0, 32)}';
    final der = <int>[..._spkiPrefix, ...rawPublicKey];
    pem =
        '-----BEGIN PUBLIC KEY-----\n${base64.encode(der)}\n-----END PUBLIC KEY-----';
  });

  Map<String, dynamic> payload([Map<String, dynamic> overrides = const {}]) => {
        'algorithm': 'Ed25519',
        'device_fingerprint': _deviceFingerprint,
        'factory_account_id': _factoryAccountId,
        'factory_username': 'factory-one',
        'grace_ends_at': '2026-01-05T00:00:00Z',
        'issued_at': '2026-01-01T00:00:00Z',
        'issuer': _issuer,
        'kid': kid,
        'lease_expires_at': '2026-01-05T00:00:00Z',
        'schema': 'manufacturing-erp-license-lease',
        'schema_version': 1,
        'subscription_ends_on': '2026-01-01',
        'subscription_period_id': 3,
        'subscription_starts_on': '2025-12-01',
        'validated_at': '2026-01-01T00:00:00Z',
        ...overrides,
      };

  String canonicalJson(Map<String, dynamic> value) {
    final sorted = <String, dynamic>{};
    for (final key in value.keys.toList()..sort()) {
      sorted[key] = value[key];
    }
    return jsonEncode(sorted);
  }

  String b64url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  Future<LicenseLeaseResponse> signedResponse(
    Map<String, dynamic> value, {
    SimpleKeyPair? signer,
    String? canonicalOverride,
    String? signatureOverride,
    LicenseLeaseModel? leaseModelOverride,
    DateTime? envelopeLeaseExpiresAt,
  }) async {
    final canonical = canonicalOverride == null
        ? utf8.encode(canonicalJson(value))
        : base64Url.decode('$canonicalOverride${'=' * ((4 - canonicalOverride.length % 4) % 4)}');
    final signature = signatureOverride == null
        ? (await algorithm.sign(canonical, keyPair: signer ?? keyPair)).bytes
        : base64Url.decode('$signatureOverride${'=' * ((4 - signatureOverride.length % 4) % 4)}');
    return LicenseLeaseResponse(
      schemaVersion: 1,
      algorithm: 'Ed25519',
      keyId: value['kid'] as String? ?? kid,
      payload: value,
      canonicalPayloadB64: b64url(canonical),
      signature: b64url(signature),
      leaseExpiresAt: envelopeLeaseExpiresAt ??
          DateTime.parse(value['lease_expires_at'] as String).toUtc(),
      leaseModel: leaseModelOverride ?? LicenseLeaseModel.fromJson(payload()),
    );
  }

  LeaseVerifier verifier({
    Clock? clock,
    String? pin,
    String? keyPem,
    int? factoryAccountId = _factoryAccountId,
    String issuer = _issuer,
    String? keyId,
    String deviceFingerprint = _deviceFingerprint,
  }) {
    return LeaseVerifier(
      serverKeyStore: ServerKeyStore(
        overridePem: keyPem ?? pem,
        overrideSha256: pin ?? fingerprintHex,
      ),
      clock: clock ?? FixedClock(DateTime.utc(2025, 12, 31)),
      expectedIssuer: issuer,
      expectedKeyId: keyId ?? kid,
      expectedFactoryAccountId: factoryAccountId,
      deviceFingerprint: () async => deviceFingerprint,
    );
  }

  group('LeaseVerifier', () {
    test('valid signed lease', () async {
      final result = await verifier().verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.valid);
      expect(result.isValid, isTrue);
      expect(result.lease?.kid, kid);
    });

    test('modified payload with original signature is rejected', () async {
      final original = payload();
      final response = await signedResponse(original);
      final tampered = payload({'factory_username': 'evil'});
      final tamperedResponse = LicenseLeaseResponse(
        schemaVersion: response.schemaVersion,
        algorithm: response.algorithm,
        keyId: response.keyId,
        payload: tampered,
        canonicalPayloadB64: b64url(utf8.encode(canonicalJson(tampered))),
        signature: response.signature,
        leaseExpiresAt: response.leaseExpiresAt,
        leaseModel: response.leaseModel,
      );
      final result = await verifier().verify(tamperedResponse);
      expect(result.status, LeaseVerificationStatus.invalidSignature);
    });

    test('wrong public key is rejected', () async {
      final otherKeyPair =
          await algorithm.newKeyPairFromSeed(List<int>.filled(32, 9));
      final result =
          await verifier().verify(await signedResponse(payload(), signer: otherKeyPair));
      expect(result.status, LeaseVerificationStatus.invalidSignature);
    });

    test('wrong kid is rejected', () async {
      final result = await verifier().verify(
        await signedResponse(payload({'kid': 'ed25519:${'0' * 32}'})),
      );
      expect(result.status, LeaseVerificationStatus.invalidKey);
    });

    test('wrong issuer is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'issuer': 'someone-else'})));
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('legacy entitlement issuer is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'issuer': 'platform-admin'})));
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('missing issuer configuration fails closed', () async {
      final result = await verifier(issuer: '')
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.configurationError);
    });

    test('missing KID pin fails closed', () async {
      final result =
          await verifier(keyId: '').verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.configurationError);
      expect(result.isValid, isFalse);
    });

    test('KID pin mismatch is rejected', () async {
      final result = await verifier(keyId: 'ed25519:${'0' * 32}')
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.invalidKey);
      expect(result.isValid, isFalse);
    });

    test('wrong schema is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'schema': 'other-schema'})));
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('unsupported schema version is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'schema_version': 2})));
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('wrong algorithm is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'algorithm': 'RSA'})));
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('wrong device fingerprint is rejected', () async {
      final result = await verifier().verify(
        await signedResponse(payload({'device_fingerprint': 'sha256:${'2' * 64}'})),
      );
      expect(result.status, LeaseVerificationStatus.wrongDevice);
    });

    test('wrong factory identity is rejected', () async {
      final result = await verifier()
          .verify(await signedResponse(payload({'factory_account_id': 8})));
      expect(result.status, LeaseVerificationStatus.wrongFactory);
    });

    test('malformed base64url is rejected', () async {
      final response = await signedResponse(payload());
      final broken = LicenseLeaseResponse(
        schemaVersion: response.schemaVersion,
        algorithm: response.algorithm,
        keyId: response.keyId,
        payload: response.payload,
        canonicalPayloadB64: '!!!not-base64!!!',
        signature: response.signature,
        leaseExpiresAt: response.leaseExpiresAt,
        leaseModel: response.leaseModel,
      );
      final result = await verifier().verify(broken);
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('base64url without padding is accepted', () async {
      final response = await signedResponse(payload());
      expect(response.signature.contains('='), isFalse);
      expect(response.canonicalPayloadB64.contains('='), isFalse);
      final result = await verifier().verify(response);
      expect(result.status, LeaseVerificationStatus.valid);
    });

    test('non-ASCII JSON content is verified over exact bytes', () async {
      final result = await verifier().verify(
        await signedResponse(payload({'factory_username': 'مصنع الورق'})),
      );
      expect(result.status, LeaseVerificationStatus.valid);
      expect(result.lease?.factoryUsername, 'مصنع الورق');
    });

    test('malformed JSON after signature verification is rejected', () async {
      final garbage = utf8.encode('this is not json');
      final signature = (await algorithm.sign(garbage, keyPair: keyPair)).bytes;
      final response = LicenseLeaseResponse(
        schemaVersion: 1,
        algorithm: 'Ed25519',
        keyId: kid,
        payload: const {},
        canonicalPayloadB64: b64url(garbage),
        signature: b64url(signature),
        leaseExpiresAt: DateTime.utc(2026, 1, 5),
        leaseModel: LicenseLeaseModel.fromJson(payload()),
      );
      final result = await verifier().verify(response);
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('expired lease', () async {
      final result = await verifier(clock: FixedClock(DateTime.utc(2026, 1, 6)))
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.expired);
    });

    test('exact lease_expires_at boundary is expired', () async {
      final result = await verifier(clock: FixedClock(DateTime.utc(2026, 1, 5)))
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.expired);
    });

    test('exact 14-day offline boundary is expired', () async {
      final response = await signedResponse(
        payload({
          'grace_ends_at': '2026-02-01T00:00:00Z',
          'lease_expires_at': '2026-02-01T00:00:00Z',
        }),
      );
      final result =
          await verifier(clock: FixedClock(DateTime.utc(2026, 1, 15)))
              .verify(response);
      expect(result.status, LeaseVerificationStatus.expired);
    });

    test('exact grace_ends_at boundary is expired', () async {
      final result = await verifier(clock: FixedClock(DateTime.utc(2026, 1, 5)))
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.expired);
    });

    test('grace-period lease is valid while inside grace', () async {
      final result = await verifier(clock: FixedClock(DateTime.utc(2026, 1, 3)))
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.grace);
      expect(result.inGrace, isTrue);
      expect(result.isValid, isTrue);
    });

    test('missing required field is rejected', () async {
      final broken = payload()..remove('device_fingerprint');
      final canonical = utf8.encode(canonicalJson(broken));
      final signature = (await algorithm.sign(canonical, keyPair: keyPair)).bytes;
      final response = LicenseLeaseResponse(
        schemaVersion: 1,
        algorithm: 'Ed25519',
        keyId: kid,
        payload: broken,
        canonicalPayloadB64: b64url(canonical),
        signature: b64url(signature),
        leaseExpiresAt: DateTime.utc(2026, 1, 5),
        leaseModel: LicenseLeaseModel.fromJson(payload()),
      );
      final result = await verifier().verify(response);
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('malformed timestamp is rejected', () async {
      final broken = payload({'validated_at': 'not-a-timestamp'});
      final canonical = utf8.encode(canonicalJson(broken));
      final signature = (await algorithm.sign(canonical, keyPair: keyPair)).bytes;
      final response = LicenseLeaseResponse(
        schemaVersion: 1,
        algorithm: 'Ed25519',
        keyId: kid,
        payload: broken,
        canonicalPayloadB64: b64url(canonical),
        signature: b64url(signature),
        leaseExpiresAt: DateTime.utc(2026, 1, 5),
        leaseModel: LicenseLeaseModel.fromJson(payload()),
      );
      final result = await verifier().verify(response);
      expect(result.status, LeaseVerificationStatus.malformedPayload);
    });

    test('invalid or missing pinned key fails closed', () async {
      final response = await signedResponse(payload());

      final missing = await verifier(pin: '', keyPem: '').verify(response);
      expect(missing.status, LeaseVerificationStatus.invalidKey);
      expect(missing.isValid, isFalse);

      final mismatched = await verifier(pin: 'deadbeef').verify(response);
      expect(mismatched.status, LeaseVerificationStatus.invalidKey);
      expect(mismatched.isValid, isFalse);
    });

    test('missing factory configuration fails closed', () async {
      final result = await verifier(factoryAccountId: null)
          .verify(await signedResponse(payload()));
      expect(result.status, LeaseVerificationStatus.configurationError);
      expect(result.isValid, isFalse);
    });
  });

  group('Device fingerprint', () {
    test('is sha256 of the 65-byte uncompressed point', () {
      final point = Uint8List(65);
      point[0] = 0x04;
      for (var i = 1; i < 65; i++) {
        point[i] = i & 0xff;
      }
      final expected = 'sha256:${crypto.sha256.convert(point)}';
      expect(DeviceKeyService.computeDeviceFingerprint(point), expected);
    });

    test('rejects wrong length and wrong prefix', () {
      expect(
        () => DeviceKeyService.computeDeviceFingerprint(Uint8List(64)),
        throwsA(isA<DeviceKeyException>()),
      );
      final wrongPrefix = Uint8List(65)..[0] = 0x02;
      expect(
        () => DeviceKeyService.computeDeviceFingerprint(wrongPrefix),
        throwsA(isA<DeviceKeyException>()),
      );
    });
  });
}
