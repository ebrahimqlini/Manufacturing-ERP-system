import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Transport-level failure classes (before any server semantics).
enum LeaseTransportFailure {
  networkUnavailable,
  timeout,
  tlsFailure,
}

class LeaseTransportException implements Exception {
  const LeaseTransportException(this.failure, [this.cause]);

  final LeaseTransportFailure failure;
  final Object? cause;

  @override
  String toString() => 'LeaseTransportException($failure)';
}

/// Raw HTTP response. Semantic validation is the API layer's job.
class LeaseHttpResponse {
  const LeaseHttpResponse({
    required this.statusCode,
    required this.body,
    this.contentType,
  });

  final int statusCode;
  final String body;
  final String? contentType;
}

/// Injectable transport so unit tests never need a real server.
abstract class LeaseHttpTransport {
  Future<LeaseHttpResponse> postJson(
    Uri uri,
    String body, {
    Map<String, String> headers = const {},
  });
}

/// Real transport using the project's existing `http` dependency.
///
/// Redirects are disabled at the request level, TLS validation is left at the
/// platform default (never disabled), and every call has an explicit timeout.
class HttpLeaseHttpTransport implements LeaseHttpTransport {
  HttpLeaseHttpTransport({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  @override
  Future<LeaseHttpResponse> postJson(
    Uri uri,
    String body, {
    Map<String, String> headers = const {},
  }) async {
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers.addAll({
        'content-type': 'application/json; charset=utf-8',
        'accept': 'application/json',
        // zrok's abuse-prevention interstitial documents this header for
        // non-interactive clients. It bypasses only the warning page, never
        // authentication, and is ignored by non-zrok servers.
        'skip_zrok_interstitial': '1',
        ...headers,
      })
      ..body = body;

    try {
      final streamed = await _client.send(request).timeout(timeout);
      final response =
          await http.Response.fromStream(streamed).timeout(timeout);
      return LeaseHttpResponse(
        statusCode: response.statusCode,
        body: response.body,
        contentType: response.headers['content-type'],
      );
    } on TimeoutException catch (error) {
      throw LeaseTransportException(LeaseTransportFailure.timeout, error);
    } on HandshakeException catch (error) {
      throw LeaseTransportException(LeaseTransportFailure.tlsFailure, error);
    } on TlsException catch (error) {
      throw LeaseTransportException(LeaseTransportFailure.tlsFailure, error);
    } on SocketException catch (error) {
      throw LeaseTransportException(
        LeaseTransportFailure.networkUnavailable,
        error,
      );
    } on http.ClientException catch (error) {
      throw LeaseTransportException(
        LeaseTransportFailure.networkUnavailable,
        error,
      );
    }
  }
}
