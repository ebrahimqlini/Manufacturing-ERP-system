import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../config/lease_trust_config.dart';
import '../models/license_lease.dart';
import 'lease_error.dart';
import 'lease_http_transport.dart';

class EnrolledDevice {
  const EnrolledDevice({
    required this.deviceId,
    required this.deviceFingerprint,
    required this.factoryAccountId,
    required this.factoryUsername,
  });

  final int deviceId;
  final String deviceFingerprint;
  final int factoryAccountId;
  final String factoryUsername;
}

class DeviceChallenge {
  const DeviceChallenge({
    required this.challengeId,
    required this.messageToSign,
    required this.expiresAt,
  });

  final String challengeId;
  final String messageToSign;
  final DateTime expiresAt;
}

/// A validated Lease response. [rawEnvelopeJson] is the exact server text and
/// is the only value that may be persisted.
class ValidatedLease {
  const ValidatedLease({required this.lease, required this.rawEnvelopeJson});

  final LicenseLeaseResponse lease;
  final String rawEnvelopeJson;
}

enum _LeaseApiOperation { enroll, challenge, validate }

class _DecodedResponse {
  const _DecodedResponse(this.rawBody, this.json);

  final String rawBody;
  final Map<String, dynamic> json;
}

/// Typed client for the implemented Phase 4B device endpoints.
///
/// Endpoints (verified in `license_server_v2/app/routers/devices.py`):
/// `POST /devices/enroll`, `POST /devices/challenges`, `POST /devices/validate`.
class LeaseServerApi {
  LeaseServerApi({
    required this.trust,
    required this.transport,
    bool? requireHttps,
  }) : _requireHttps = requireHttps ?? kReleaseMode;

  /// Exact prefix the server uses for the challenge message
  /// (`license_server_v2/app/services/leases.py:30,39`).
  static const String challengePrefix =
      'manufacturing-erp-license-challenge:v1:';

  final LeaseTrustConfiguration trust;
  final LeaseHttpTransport transport;
  final bool _requireHttps;

  Future<EnrolledDevice> enroll({
    required String enrollmentToken,
    required String publicKeyPem,
    String? label,
    String? platform,
    String? appVersion,
  }) async {
    if (enrollmentToken.trim().isEmpty) {
      throw const LeaseOperationException(
        LeaseOperationFailure.enrollmentTokenRejected,
      );
    }
    if (publicKeyPem.trim().isEmpty) {
      throw const LeaseOperationException(
        LeaseOperationFailure.deviceKeyMissing,
      );
    }
    final response = await _post(
      '/devices/enroll',
      {
        'enrollment_token': enrollmentToken,
        'public_key_pem': publicKeyPem,
        if (label != null) 'label': label,
        if (platform != null) 'platform': platform,
        if (appVersion != null) 'app_version': appVersion,
      },
      operation: _LeaseApiOperation.enroll,
    );
    return EnrolledDevice(
      deviceId: _requireInt(response.json, 'device_id'),
      deviceFingerprint: _requireString(response.json, 'device_fingerprint'),
      factoryAccountId: _requireInt(response.json, 'factory_account_id'),
      factoryUsername: _requireString(response.json, 'factory_username'),
    );
  }

  Future<DeviceChallenge> createChallenge({
    required String deviceFingerprint,
  }) async {
    if (deviceFingerprint.trim().isEmpty) {
      throw const LeaseOperationException(
        LeaseOperationFailure.deviceRegistrationRejected,
      );
    }
    final response = await _post(
      '/devices/challenges',
      {'device_fingerprint': deviceFingerprint},
      operation: _LeaseApiOperation.challenge,
    );
    final message = _requireString(response.json, 'message_to_sign');
    if (!message.startsWith(challengePrefix)) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    return DeviceChallenge(
      challengeId: _requireString(response.json, 'challenge_id'),
      messageToSign: message,
      expiresAt: _requireUtcTimestamp(response.json, 'expires_at'),
    );
  }

  Future<ValidatedLease> validate({
    required String deviceFingerprint,
    required String challengeId,
    required String signature,
    int? appVersionCode,
  }) async {
    final response = await _post(
      '/devices/validate',
      {
        'device_fingerprint': deviceFingerprint,
        'challenge_id': challengeId,
        'signature': signature,
        if (appVersionCode != null) 'app_version_code': appVersionCode,
      },
      operation: _LeaseApiOperation.validate,
    );
    try {
      return ValidatedLease(
        lease: LicenseLeaseResponse.fromJson(response.json),
        rawEnvelopeJson: response.rawBody,
      );
    } catch (_) {
      throw const LeaseOperationException(
        LeaseOperationFailure.leaseResponseInvalid,
      );
    }
  }

  Future<_DecodedResponse> _post(
    String path,
    Map<String, dynamic> body, {
    required _LeaseApiOperation operation,
  }) async {
    final uri = _endpoint(path);
    final LeaseHttpResponse response;
    try {
      response = await transport.postJson(uri, jsonEncode(body));
    } on LeaseTransportException catch (error) {
      throw LeaseOperationException(
        _mapTransport(error.failure),
        cause: error,
      );
    }

    if (response.statusCode == 429) {
      throw const LeaseOperationException(
        LeaseOperationFailure.rateLimited,
        statusCode: 429,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final reason = _serverReason(response.body);
      throw LeaseOperationException(
        _mapServerReason(reason, operation),
        statusCode: response.statusCode,
        serverReason: reason,
        revocationProof: _revocationProof(response.body),
      );
    }

    final contentType = response.contentType?.toLowerCase();
    if (contentType != null && !contentType.startsWith('application/json')) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    return _DecodedResponse(response.body, decoded);
  }

  /// Every server route is mounted under this prefix (`license_server_v2/app/main.py`).
  static const String apiPrefix = '/api/v1';

  Uri _endpoint(String path) {
    final base = trust.serverBaseUrl;
    if (base == null) {
      throw const LeaseOperationException(
        LeaseOperationFailure.missingTrustConfiguration,
      );
    }
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final uri = base.replace(
      path: '$basePath$apiPrefix$path',
      query: null,
      fragment: null,
    );
    if (uri.scheme == 'https') return uri;
    if (uri.scheme == 'http') {
      if (_requireHttps || !_isLoopback(uri.host)) {
        throw const LeaseOperationException(
          LeaseOperationFailure.insecureHttpRejected,
        );
      }
      return uri;
    }
    throw const LeaseOperationException(
      LeaseOperationFailure.insecureHttpRejected,
    );
  }

  static bool _isLoopback(String host) =>
      host == 'localhost' || host == '127.0.0.1' || host == '::1';

  static LeaseOperationFailure _mapTransport(LeaseTransportFailure failure) {
    switch (failure) {
      case LeaseTransportFailure.networkUnavailable:
        return LeaseOperationFailure.networkUnavailable;
      case LeaseTransportFailure.timeout:
        return LeaseOperationFailure.timeout;
      case LeaseTransportFailure.tlsFailure:
        return LeaseOperationFailure.tlsFailure;
    }
  }

  static LeaseOperationFailure _mapServerReason(
    String? reason,
    _LeaseApiOperation operation,
  ) {
    switch (reason) {
      case 'invalid_enrollment_token':
      case 'enrollment_token_revoked':
      case 'enrollment_token_used':
        return LeaseOperationFailure.enrollmentTokenRejected;
      case 'enrollment_token_expired':
        return LeaseOperationFailure.enrollmentTokenExpired;
      case 'device_already_registered':
      case 'device_conflict':
        return LeaseOperationFailure.deviceRegistrationRejected;
      case 'device_limit_reached':
        return LeaseOperationFailure.deviceLimitReached;
      case 'unknown_device':
        return LeaseOperationFailure.deviceRegistrationRejected;
      case 'device_revoked':
        return LeaseOperationFailure.deviceRevoked;
      case 'factory_pending':
      case 'factory_suspended':
      case 'factory_expired':
      case 'factory_closed':
      case 'factory_unavailable':
        return operation == _LeaseApiOperation.validate
            ? LeaseOperationFailure.leaseIssuanceRejected
            : LeaseOperationFailure.deviceRegistrationRejected;
      case 'subscription_cancelled':
      case 'no_subscription':
      case 'subscription_not_started':
      case 'subscription_expired':
        return LeaseOperationFailure.leaseIssuanceRejected;
      case 'invalid_challenge':
        return LeaseOperationFailure.challengeRejected;
      case 'challenge_reused':
        return LeaseOperationFailure.challengeAlreadyConsumed;
      case 'challenge_expired':
        return LeaseOperationFailure.challengeExpired;
      case 'invalid_proof':
        return LeaseOperationFailure.challengeRejected;
      case 'signing_not_configured':
      case 'write_conflict':
        return LeaseOperationFailure.serverUnavailable;
      default:
        return LeaseOperationFailure.unexpectedStatus;
    }
  }

  static String? _serverReason(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] is Map) {
        final reason = (decoded['detail'] as Map)['reason'];
        if (reason is String && reason.isNotEmpty) return reason;
      }
    } catch (_) {
      // Fall through: no safe reason available.
    }
    return null;
  }

  /// Extracts an untrusted revocation proof. It is verified later.
  static DeviceRevocationProof? _revocationProof(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['detail'] is! Map) return null;
      final proof = (decoded['detail'] as Map)['revocation_proof'];
      if (proof is! Map) return null;
      final canonical = proof['canonical_payload_b64'];
      final signature = proof['signature'];
      if (canonical is! String ||
          canonical.isEmpty ||
          signature is! String ||
          signature.isEmpty) {
        return null;
      }
      return DeviceRevocationProof(
        canonicalPayloadB64: canonical,
        signature: signature,
      );
    } catch (_) {
      return null;
    }
  }

  static String _requireString(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String || value.isEmpty) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    return value;
  }

  static int _requireInt(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! int) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    return value;
  }

  static DateTime _requireUtcTimestamp(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String || !value.endsWith('Z')) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
    try {
      return DateTime.parse(value).toUtc();
    } catch (_) {
      throw const LeaseOperationException(
        LeaseOperationFailure.malformedResponse,
      );
    }
  }
}
