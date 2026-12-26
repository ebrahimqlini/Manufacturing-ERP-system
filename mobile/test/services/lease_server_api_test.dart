import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/config/lease_trust_config.dart';
import 'package:paper_factory_mobile/services/lease_error.dart';
import 'package:paper_factory_mobile/services/lease_http_transport.dart';
import 'package:paper_factory_mobile/services/lease_server_api.dart';

import 'lease_network_test_support.dart';
import 'lease_test_support.dart';

void main() {
  final fixture = LeaseTestFixture();

  setUpAll(() async => fixture.initialize());

  LeaseTrustConfiguration trustConfig({
    String url = 'https://lease.test.invalid',
    String? issuer,
    String? keyId,
  }) {
    return LeaseTrustConfiguration.fromRaw(
      issuer: issuer ?? LeaseTrustConfig.approvedIssuer,
      serverBaseUrl: url,
      serverPublicKeyPem: fixture.pem,
      serverPublicKeySha256: fixture.fingerprintHex,
      serverKeyId: keyId ?? fixture.kid,
    );
  }

  LeaseServerApi api(
    FakeLeaseHttpTransport transport, {
    LeaseTrustConfiguration? trust,
    bool? requireHttps,
  }) {
    return LeaseServerApi(
      trust: trust ?? trustConfig(),
      transport: transport,
      requireHttps: requireHttps,
    );
  }

  void enqueueEnrollment(FakeLeaseHttpTransport transport) {
    transport.enqueueJson(201, {
      'device_id': 1,
      'device_fingerprint': testDeviceFingerprint,
      'factory_account_id': testFactoryAccountId,
      'factory_username': 'factory-one',
      'status': 'active',
      'registered_at': '2026-01-01T00:00:00Z',
    });
  }

  Matcher leaseFailure(LeaseOperationFailure failure) =>
      throwsA(isA<LeaseOperationException>()
          .having((e) => e.failure, 'failure', failure));

  group('LeaseServerApi', () {
    test('builds the exact endpoint and enrollment body', () async {
      final transport = FakeLeaseHttpTransport();
      enqueueEnrollment(transport);

      await api(transport).enroll(
        enrollmentToken: 'token-1',
        publicKeyPem: 'PEM-KEY',
        label: 'phone',
        platform: 'android',
        appVersion: '1.0.0',
      );

      final request = transport.requests.single;
      expect(request.uri.toString(), 'https://lease.test.invalid/api/v1/devices/enroll');
      expect(request.json['enrollment_token'], 'token-1');
      expect(request.json['public_key_pem'], 'PEM-KEY');
      expect(request.json['label'], 'phone');
      expect(request.json['platform'], 'android');
      expect(request.json['app_version'], '1.0.0');

      // Every device endpoint is mounted under the server's API prefix.
      transport.enqueueJson(201, {
        'challenge_id': 'c',
        'message_to_sign':
            'manufacturing-erp-license-challenge:v1:value',
        'expires_at': '2026-01-01T00:02:00Z',
      });
      transport.enqueueRaw(200, '{"schema_version":1}');
      final client = api(transport);
      await client.createChallenge(deviceFingerprint: testDeviceFingerprint);
      try {
        await client.validate(
          deviceFingerprint: testDeviceFingerprint,
          challengeId: 'c',
          signature: 's',
        );
      } on Object {
        // The response is intentionally unusable; the request URL is what
        // this test checks.
      }
      expect(
        transport.requests.map((r) => r.uri.toString()).toList(),
        [
          'https://lease.test.invalid/api/v1/devices/enroll',
          'https://lease.test.invalid/api/v1/devices/challenges',
          'https://lease.test.invalid/api/v1/devices/validate',
        ],
      );
    });

    test('HTTPS is accepted when HTTPS is required', () async {
      final transport = FakeLeaseHttpTransport();
      enqueueEnrollment(transport);
      await api(transport, requireHttps: true)
          .enroll(enrollmentToken: 't', publicKeyPem: 'P');
      expect(transport.requests, hasLength(1));
    });

    test('HTTP is rejected in release configuration, even for localhost', () async {
      final transport = FakeLeaseHttpTransport();
      await expectLater(
        api(
          transport,
          trust: trustConfig(url: 'http://localhost:8000'),
          requireHttps: true,
        ).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.insecureHttpRejected),
      );
      expect(transport.requests, isEmpty);
    });

    test('HTTP loopback is accepted only for explicit local development', () async {
      final transport = FakeLeaseHttpTransport();
      enqueueEnrollment(transport);
      await api(
        transport,
        trust: trustConfig(url: 'http://127.0.0.1:8000'),
        requireHttps: false,
      ).enroll(enrollmentToken: 't', publicKeyPem: 'P');
      expect(transport.requests.single.uri.scheme, 'http');
    });

    test('HTTP non-loopback is rejected even outside release mode', () async {
      final transport = FakeLeaseHttpTransport();
      await expectLater(
        api(
          transport,
          trust: trustConfig(url: 'http://192.168.1.10:8000'),
          requireHttps: false,
        ).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.insecureHttpRejected),
      );
      expect(transport.requests, isEmpty);
    });

    test('missing server URL fails closed', () async {
      final transport = FakeLeaseHttpTransport();
      await expectLater(
        api(transport, trust: trustConfig(url: ''))
            .enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.missingTrustConfiguration),
      );
    });

    test('transport failures are mapped', () async {
      final cases = {
        LeaseTransportFailure.networkUnavailable:
            LeaseOperationFailure.networkUnavailable,
        LeaseTransportFailure.timeout: LeaseOperationFailure.timeout,
        LeaseTransportFailure.tlsFailure: LeaseOperationFailure.tlsFailure,
      };
      for (final entry in cases.entries) {
        final transport = FakeLeaseHttpTransport()
          ..enqueueError(LeaseTransportException(entry.key));
        await expectLater(
          api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
          leaseFailure(entry.value),
        );
      }
    });

    test('redirects are rejected', () async {
      final transport = FakeLeaseHttpTransport()..enqueueRaw(302, '');
      await expectLater(
        api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.unexpectedStatus),
      );
    });

    test('unexpected status is preserved', () async {
      final transport = FakeLeaseHttpTransport()..enqueueRaw(500, 'boom');
      await expectLater(
        api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        throwsA(isA<LeaseOperationException>()
            .having((e) => e.statusCode, 'status', 500)
            .having((e) => e.failure, 'failure',
                LeaseOperationFailure.unexpectedStatus)),
      );
    });

    test('invalid JSON is rejected', () async {
      final transport = FakeLeaseHttpTransport()..enqueueRaw(200, 'not json');
      await expectLater(
        api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.malformedResponse),
      );
    });

    test('unexpected content type is rejected', () async {
      final transport = FakeLeaseHttpTransport()
        ..enqueueRaw(200, '{"device_id":1}', contentType: 'text/html');
      await expectLater(
        api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.malformedResponse),
      );
    });

    test('server reason codes are mapped', () async {
      final cases = <Map<String, Object>, LeaseOperationFailure>{
        {
          'status': 401,
          'reason': 'invalid_enrollment_token',
        }: LeaseOperationFailure.enrollmentTokenRejected,
        {
          'status': 409,
          'reason': 'device_limit_reached',
        }: LeaseOperationFailure.deviceLimitReached,
        {
          'status': 429,
          'reason': 'rate_limited',
        }: LeaseOperationFailure.rateLimited,
        {
          'status': 503,
          'reason': 'signing_not_configured',
        }: LeaseOperationFailure.serverUnavailable,
      };
      for (final entry in cases.entries) {
        final transport = FakeLeaseHttpTransport()
          ..enqueueJson(entry.key['status']! as int, {
            'detail': {
              'reason': entry.key['reason'],
              'message': 'server detail',
            },
          });
        await expectLater(
          api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
          leaseFailure(entry.value),
        );
      }
    });

    test('challenge message must use the server prefix', () async {
      final transport = FakeLeaseHttpTransport()
        ..enqueueJson(201, {
          'challenge_id': 'c',
          'message_to_sign': 'not-the-server-message',
          'expires_at': '2026-01-01T00:02:00Z',
        });
      await expectLater(
        api(transport).createChallenge(deviceFingerprint: testDeviceFingerprint),
        leaseFailure(LeaseOperationFailure.malformedResponse),
      );
    });

    test('enrollment response missing fields is rejected', () async {
      final transport = FakeLeaseHttpTransport()
        ..enqueueJson(201, {'device_id': 1});
      await expectLater(
        api(transport).enroll(enrollmentToken: 't', publicKeyPem: 'P'),
        leaseFailure(LeaseOperationFailure.malformedResponse),
      );
    });

    test('malformed Lease response is rejected', () async {
      final transport = FakeLeaseHttpTransport()
        ..enqueueRaw(200, '{"schema_version":"1"}');
      await expectLater(
        api(transport).validate(
          deviceFingerprint: testDeviceFingerprint,
          challengeId: 'c',
          signature: 's',
        ),
        leaseFailure(LeaseOperationFailure.leaseResponseInvalid),
      );
    });

    test('errors never expose secrets or server messages', () async {
      final transport = FakeLeaseHttpTransport()
        ..enqueueJson(401, {
          'detail': {
            'reason': 'invalid_enrollment_token',
            'message': 'token SECRET-TOKEN is invalid',
          },
        });
      try {
        await api(transport).enroll(
          enrollmentToken: 'SECRET-TOKEN',
          publicKeyPem: 'P',
        );
        fail('expected a failure');
      } on LeaseOperationException catch (error) {
        expect(error.toString(), isNot(contains('SECRET-TOKEN')));
        expect(error.toString(), isNot(contains('is invalid')));
        expect(error.serverReason, 'invalid_enrollment_token');
      }
    });
  });
}
