import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:paper_factory_mobile/services/clock.dart';
import 'package:paper_factory_mobile/services/lease_verifier.dart';
import 'package:paper_factory_mobile/services/secret_store.dart';
import 'package:paper_factory_mobile/services/server_key_store.dart';

/// Secret store whose every operation fails, for fail-closed tests.
class FailingSecretStore implements SecretStore {
  const FailingSecretStore();

  @override
  Future<String?> read(String key) async => throw StateError('read failed');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('write failed');

  @override
  Future<void> delete(String key) async => throw StateError('delete failed');
}

/// Shared deterministic fixtures for Lease tests.
///
/// The Ed25519 key pair is derived from a fixed test-only seed. It is never a
/// production key and must never become a trust anchor outside tests.
const String testIssuer = 'manufacturing-erp-license-server';
const int testFactoryAccountId = 7;
const String testDeviceFingerprint =
    'sha256:1111111111111111111111111111111111111111111111111111111111111111';

const List<int> _spkiPrefix = [
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00, //
];

/// Formats a timestamp exactly like the server: `YYYY-MM-DDTHH:MM:SSZ`.
String utcTimestamp(DateTime value) => value
    .toUtc()
    .toIso8601String()
    .replaceAll(RegExp(r'\.\d+Z$'), 'Z');

class LeaseTestFixture {
  final Ed25519 _algorithm = Ed25519();

  late SimpleKeyPair keyPair;
  late Uint8List rawPublicKey;
  late String fingerprintHex;
  late String kid;
  late String pem;

  Future<void> initialize() async {
    keyPair = await _algorithm.newKeyPairFromSeed(
      List<int>.generate(32, (i) => (i * 7 + 1) & 0xff),
    );
    final publicKey = await keyPair.extractPublicKey();
    rawPublicKey = Uint8List.fromList(publicKey.bytes);
    fingerprintHex = crypto.sha256.convert(rawPublicKey).toString();
    kid = 'ed25519:${fingerprintHex.substring(0, 32)}';
    pem =
        '-----BEGIN PUBLIC KEY-----\n${base64.encode([..._spkiPrefix, ...rawPublicKey])}\n-----END PUBLIC KEY-----';
  }

  Map<String, dynamic> payload([Map<String, dynamic> overrides = const {}]) => {
        'algorithm': 'Ed25519',
        'device_fingerprint': testDeviceFingerprint,
        'factory_account_id': testFactoryAccountId,
        'factory_username': 'factory-one',
        'grace_ends_at': '2026-01-05T00:00:00Z',
        'issued_at': '2026-01-01T00:00:00Z',
        'issuer': testIssuer,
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

  /// Canonical JSON matching the server: sorted keys, compact separators.
  String canonicalJson(Map<String, dynamic> value) {
    final sorted = <String, dynamic>{};
    for (final key in value.keys.toList()..sort()) {
      sorted[key] = value[key];
    }
    return jsonEncode(sorted);
  }

  String b64url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  /// Builds a signed server-style envelope. Overrides are applied before
  /// signing so the signature stays valid.
  Future<Map<String, dynamic>> signedEnvelope({
    Map<String, dynamic> overrides = const {},
    SimpleKeyPair? signer,
    String? leaseExpiresAtEnvelope,
  }) async {
    final signedPayload = payload(overrides);
    final canonical = utf8.encode(canonicalJson(signedPayload));
    final signature =
        await _algorithm.sign(canonical, keyPair: signer ?? keyPair);
    return {
      'schema_version': 1,
      'algorithm': 'Ed25519',
      'key_id': signedPayload['kid'],
      'payload': signedPayload,
      'canonical_payload_b64': b64url(canonical),
      'signature': b64url(signature.bytes),
      'lease_expires_at':
          leaseExpiresAtEnvelope ?? signedPayload['lease_expires_at'],
    };
  }

  Future<String> signedEnvelopeJson({
    Map<String, dynamic> overrides = const {},
    SimpleKeyPair? signer,
    String? leaseExpiresAtEnvelope,
  }) async =>
      jsonEncode(await signedEnvelope(
        overrides: overrides,
        signer: signer,
        leaseExpiresAtEnvelope: leaseExpiresAtEnvelope,
      ));

  Future<Map<String, dynamic>> signedRevocationProof({
    Map<String, dynamic> overrides = const {},
  }) async {
    final signedPayload = {
      'algorithm': 'Ed25519',
      'device_fingerprint': testDeviceFingerprint,
      'factory_account_id': testFactoryAccountId,
      'issuer': testIssuer,
      'kid': kid,
      'revoked_at': '2026-01-02T00:00:00Z',
      'schema': 'manufacturing-erp-device-revocation',
      'schema_version': 1,
      ...overrides,
    };
    final canonical = utf8.encode(canonicalJson(signedPayload));
    final signature = await _algorithm.sign(canonical, keyPair: keyPair);
    return {
      'payload': signedPayload,
      'canonical_payload_b64': b64url(canonical),
      'signature': b64url(signature.bytes),
    };
  }

  LeaseVerifier verifier({
    Clock? clock,
    String? pin,
    String? keyPem,
    int? factoryAccountId = testFactoryAccountId,
    String issuer = testIssuer,
    String? keyId,
    String deviceFingerprint = testDeviceFingerprint,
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
}
