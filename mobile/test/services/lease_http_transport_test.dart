import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paper_factory_mobile/services/lease_http_transport.dart';

void main() {
  group('HttpLeaseHttpTransport', () {
    test('posts JSON with explicit headers and disables redirects', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          '{"ok":true}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final transport = HttpLeaseHttpTransport(
        client: client,
        timeout: const Duration(seconds: 1),
      );

      final response = await transport.postJson(
        Uri.parse('https://lease.test.invalid/devices/enroll'),
        '{"a":1}',
      );

      expect(captured.method, 'POST');
      expect(captured.headers['content-type'], startsWith('application/json'));
      expect(captured.headers['accept'], 'application/json');
      // Documented zrok interstitial bypass for non-browser clients.
      expect(captured.headers['skip_zrok_interstitial'], '1');
      expect(captured.body, '{"a":1}');
      expect(captured.followRedirects, isFalse);
      expect(captured.maxRedirects, 0);
      expect(response.statusCode, 200);
      expect(response.contentType, startsWith('application/json'));
    });

    test('returns a redirect status without following it', () async {
      final client = MockClient(
        (_) async => http.Response(
          '',
          302,
          headers: {'location': 'https://evil.invalid'},
        ),
      );
      final transport = HttpLeaseHttpTransport(client: client);

      final response = await transport.postJson(
        Uri.parse('https://lease.test.invalid/x'),
        '{}',
      );

      expect(response.statusCode, 302);
    });

    test('maps timeouts', () async {
      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('{}', 200);
      });
      final transport = HttpLeaseHttpTransport(
        client: client,
        timeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        transport.postJson(Uri.parse('https://lease.test.invalid/x'), '{}'),
        throwsA(isA<LeaseTransportException>().having(
          (e) => e.failure,
          'failure',
          LeaseTransportFailure.timeout,
        )),
      );
    });

    test('maps socket failures to network unavailability', () async {
      final client = MockClient((_) async => throw const SocketException('offline'));
      final transport = HttpLeaseHttpTransport(client: client);

      await expectLater(
        transport.postJson(Uri.parse('https://lease.test.invalid/x'), '{}'),
        throwsA(isA<LeaseTransportException>().having(
          (e) => e.failure,
          'failure',
          LeaseTransportFailure.networkUnavailable,
        )),
      );
    });

    test('maps TLS failures', () async {
      final client = MockClient(
        (_) async => throw HandshakeException('bad certificate'),
      );
      final transport = HttpLeaseHttpTransport(client: client);

      await expectLater(
        transport.postJson(Uri.parse('https://lease.test.invalid/x'), '{}'),
        throwsA(isA<LeaseTransportException>().having(
          (e) => e.failure,
          'failure',
          LeaseTransportFailure.tlsFailure,
        )),
      );
    });

    test('maps http client failures to network unavailability', () async {
      final client = MockClient(
        (_) async => throw http.ClientException('connection refused'),
      );
      final transport = HttpLeaseHttpTransport(client: client);

      await expectLater(
        transport.postJson(Uri.parse('https://lease.test.invalid/x'), '{}'),
        throwsA(isA<LeaseTransportException>().having(
          (e) => e.failure,
          'failure',
          LeaseTransportFailure.networkUnavailable,
        )),
      );
    });
  });
}
