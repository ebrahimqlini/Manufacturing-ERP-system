import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/revocation_proof_verifier.dart';
import 'package:paper_factory_mobile/services/server_key_store.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  RevocationProofVerifier verifier({
    String? pin,
    String? keyPem,
    String issuer = testIssuer,
  }) {
    return RevocationProofVerifier(
      serverKeyStore: ServerKeyStore(
        overridePem: keyPem ?? fixture.pem,
        overrideSha256: pin ?? fixture.fingerprintHex,
      ),
      expectedIssuer: issuer,
    );
  }

  DeviceRevocationProof proofFrom(Map<String, dynamic> json) {
    return DeviceRevocationProof(
      canonicalPayloadB64: json['canonical_payload_b64'] as String,
      signature: json['signature'] as String,
    );
  }

  Future<bool> check(
    DeviceRevocationProof proof, {
    String deviceFingerprint = testDeviceFingerprint,
    int factoryAccountId = testFactoryAccountId,
    RevocationProofVerifier? using,
  }) {
    return (using ?? verifier()).verify(
      proof,
      deviceFingerprint: deviceFingerprint,
      factoryAccountId: factoryAccountId,
    );
  }

  test('accepts a correctly signed proof', () async {
    final proof = proofFrom(await fixture.signedRevocationProof());
    expect(await check(proof), isTrue);
  });

  test('rejects a proof for another device or factory', () async {
    final proof = proofFrom(await fixture.signedRevocationProof());
    expect(
      await check(proof, deviceFingerprint: 'sha256:${'2' * 64}'),
      isFalse,
    );
    expect(await check(proof, factoryAccountId: 8), isFalse);
  });

  test('rejects a tampered signature', () async {
    final signed = await fixture.signedRevocationProof();
    final proof = DeviceRevocationProof(
      canonicalPayloadB64: signed['canonical_payload_b64'] as String,
      signature: fixture.b64url(List<int>.filled(64, 0)),
    );
    expect(await check(proof), isFalse);
  });

  test('rejects an unexpected issuer in the proof', () async {
    final proof = proofFrom(
      await fixture.signedRevocationProof(overrides: {'issuer': 'someone-else'}),
    );
    expect(await check(proof), isFalse);
  });

  test('rejects malformed base64 and a missing pin', () async {
    const malformed = DeviceRevocationProof(
      canonicalPayloadB64: '!!!',
      signature: '!!!',
    );
    expect(await check(malformed), isFalse);

    final proof = proofFrom(await fixture.signedRevocationProof());
    expect(await check(proof, using: verifier(pin: '', keyPem: '')), isFalse);
  });

  test('rejects a missing issuer configuration', () async {
    final proof = proofFrom(await fixture.signedRevocationProof());
    expect(await check(proof, using: verifier(issuer: '')), isFalse);
  });
}
