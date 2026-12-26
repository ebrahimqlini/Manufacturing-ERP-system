import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/lease_trust_config.dart';

import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  LeaseTrustConfiguration config({
    String? issuer = LeaseTrustConfig.approvedIssuer,
    String? serverBaseUrl = 'https://lease.test.invalid',
    String? serverPublicKeyPem,
    String? serverPublicKeySha256,
    String? serverKeyId,
  }) {
    return LeaseTrustConfiguration.fromRaw(
      issuer: issuer,
      serverBaseUrl: serverBaseUrl,
      serverPublicKeyPem: serverPublicKeyPem ?? fixture.pem,
      serverPublicKeySha256: serverPublicKeySha256 ?? fixture.fingerprintHex,
      serverKeyId: serverKeyId ?? fixture.kid,
    );
  }

  group('Lease trust configuration', () {
    test('canonical issuer is accepted', () {
      final trust = config();
      expect(trust.errors, isEmpty);
      expect(trust.isComplete, isTrue);
      expect(trust.issuer, 'manufacturing-erp-license-server');
      expect(trust.hasTrustedIssuer, isTrue);
    });

    test('legacy entitlement issuer is rejected', () {
      final trust = config(issuer: 'platform-admin');
      expect(trust.errors, contains(LeaseTrustError.unexpectedIssuer));
      expect(trust.isComplete, isFalse);
      expect(trust.hasTrustedIssuer, isFalse);
    });

    test('missing, empty and whitespace issuer are rejected', () {
      expect(config(issuer: null).errors, contains(LeaseTrustError.missingIssuer));
      expect(config(issuer: '').errors, contains(LeaseTrustError.missingIssuer));
      expect(
        config(issuer: '   ').errors,
        contains(LeaseTrustError.missingIssuer),
      );
    });

    test('unexpected issuer is rejected', () {
      expect(
        config(issuer: 'another-license-server').errors,
        contains(LeaseTrustError.unexpectedIssuer),
      );
    });

    test('missing server url is rejected', () {
      expect(
        config(serverBaseUrl: null).errors,
        contains(LeaseTrustError.missingServerUrl),
      );
      expect(
        config(serverBaseUrl: '   ').errors,
        contains(LeaseTrustError.missingServerUrl),
      );
    });

    test('invalid server url is rejected', () {
      for (final url in [
        'ftp://lease.test.invalid',
        'not a url',
        'https://',
        'https://user:pass@lease.test.invalid',
        'https://lease.test.invalid?token=x',
      ]) {
        expect(
          config(serverBaseUrl: url).errors,
          contains(LeaseTrustError.invalidServerUrl),
          reason: url,
        );
      }
    });

    test('missing or invalid public key is rejected', () {
      expect(
        config(serverPublicKeyPem: '').errors,
        contains(LeaseTrustError.missingServerPublicKey),
      );
      expect(
        config(
          serverPublicKeyPem:
              '-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----',
        ).errors,
        contains(LeaseTrustError.invalidServerPublicKey),
      );
    });

    test('missing or malformed key pin is rejected', () {
      expect(
        config(serverPublicKeySha256: '').errors,
        contains(LeaseTrustError.missingServerPublicKeyFingerprint),
      );
      for (final pin in ['abc', 'z' * 64, 'a' * 63]) {
        expect(
          config(serverPublicKeySha256: pin).errors,
          contains(LeaseTrustError.invalidServerPublicKeyFingerprint),
          reason: pin,
        );
      }
    });

    test('uppercase pin is normalized, not rejected', () {
      final trust = config(serverPublicKeySha256: fixture.fingerprintHex.toUpperCase());
      expect(trust.errors, isEmpty);
      expect(trust.serverPublicKeySha256, fixture.fingerprintHex);
    });

    test('missing or malformed key id is rejected', () {
      expect(
        config(serverKeyId: '').errors,
        contains(LeaseTrustError.missingServerKeyId),
      );
      for (final keyId in [
        'ed25519:xyz',
        'ed25519:${'a' * 31}',
        'ed25519:${'A' * 32}',
        'sha256:${'a' * 32}',
      ]) {
        expect(
          config(serverKeyId: keyId).errors,
          contains(LeaseTrustError.invalidServerKeyId),
          reason: keyId,
        );
      }
    });

    test('the test build has no production trust values compiled in', () {
      final environment = LeaseTrustConfig.fromEnvironment();
      expect(environment.issuer, isNull);
      expect(environment.serverBaseUrl, isNull);
      expect(environment.serverPublicKeyPem, isNull);
      expect(environment.serverPublicKeySha256, isNull);
      expect(environment.serverKeyId, isNull);
      expect(environment.isComplete, isFalse);
    });
  });
}
