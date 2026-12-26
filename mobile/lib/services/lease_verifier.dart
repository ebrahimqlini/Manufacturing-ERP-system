import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../config/lease_trust_config.dart';
import '../models/license_lease.dart';
import 'clock.dart';
import 'device_key_service.dart';
import 'server_key_store.dart';

/// Outcome of offline verification of a server-issued lease.
enum LeaseVerificationStatus {
  /// Signature and all claims are valid and the subscription is in its
  /// inclusive active window.
  valid,

  /// Signature and all claims are valid, but the subscription is past its
  /// inclusive end date and still inside the signed grace window.
  grace,

  /// A signed expiry boundary (lease, 14-day offline limit, or grace) has been
  /// reached. Equality is always expired.
  expired,

  /// The signed device fingerprint does not match this device.
  wrongDevice,

  /// The signed factory account does not match the configured factory.
  wrongFactory,

  /// The Ed25519 signature over the canonical bytes is invalid.
  invalidSignature,

  /// The pinned server key (or `kid`) is missing, malformed or mismatched.
  invalidKey,

  /// The canonical payload could not be decoded, parsed or validated.
  malformedPayload,

  /// The verifier was not given enough trust configuration to decide
  /// (for example no expected factory account). Fails closed.
  configurationError,
}

/// Typed, immutable result of [LeaseVerifier.verify].
class LeaseVerificationResult {
  const LeaseVerificationResult(
    this.status, {
    this.lease,
    this.reason,
  });

  final LeaseVerificationStatus status;

  /// The parsed payload. Only present after the signature verified. It never
  /// replaces `canonicalPayloadB64` as the signed source of truth.
  final LicenseLeaseModel? lease;

  final String? reason;

  /// True only for [LeaseVerificationStatus.valid] and
  /// [LeaseVerificationStatus.grace]. Never true for an error state.
  bool get isValid =>
      status == LeaseVerificationStatus.valid ||
      status == LeaseVerificationStatus.grace;

  bool get inGrace => status == LeaseVerificationStatus.grace;

  @override
  String toString() => 'LeaseVerificationResult($status${reason == null ? '' : ': $reason'})';
}

/// Offline-only verifier for Phase 4B server leases.
///
/// The exact bytes inside `canonical_payload_b64` are the bytes that are
/// verified. JSON is only parsed *after* the Ed25519 signature over those bytes
/// succeeds, and the parsed map is never re-serialized for verification.
class LeaseVerifier {
  LeaseVerifier({
    required this.serverKeyStore,
    required this.clock,
    String? expectedIssuer,
    String? expectedKeyId,
    this.expectedFactoryAccountId,
    DeviceKeyService deviceKeyService = const DeviceKeyService(),
    Future<String> Function()? deviceFingerprint,
  })  : expectedIssuer = expectedIssuer ?? _environmentTrust.issuer,
        expectedKeyId = expectedKeyId ?? _environmentTrust.serverKeyId,
        _deviceFingerprint = deviceFingerprint ??
            (() async {
              final key = await deviceKeyService.ensureKey();
              return DeviceKeyService.computeDeviceFingerprint(key.pointBytes);
            });

  static final LeaseTrustConfiguration _environmentTrust =
      LeaseTrustConfig.fromEnvironment();

  static const String leaseSchema = 'manufacturing-erp-license-lease';
  static const int leaseSchemaVersion = 1;
  static const String leaseAlgorithm = 'Ed25519';
  static const int offlineLeaseDays = 14;

  final ServerKeyStore serverKeyStore;
  final Clock clock;

  /// The only accepted Lease issuer. Null or empty fails closed.
  final String? expectedIssuer;

  /// The only accepted server key id (`ed25519:` + 32 hex chars). Null or
  /// empty fails closed.
  final String? expectedKeyId;

  /// The factory account this device belongs to. When null verification fails
  /// closed with [LeaseVerificationStatus.configurationError]; it is never
  /// silently ignored.
  final int? expectedFactoryAccountId;

  final Future<String> Function() _deviceFingerprint;

  Future<LeaseVerificationResult> verify(LicenseLeaseResponse response) async {
    // 1. Pinned server key. Never trust a key merely because a server sent it.
    final ValidatedServerKey serverKey;
    try {
      serverKey = serverKeyStore.validateAndGetPinnedKey();
    } catch (error) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.invalidKey,
        reason: error.toString(),
      );
    }

    // 1b. The pinned key must also match the trusted key id. A trusted key
    // without its expected KID is a configuration error, never a pass.
    final expectedKey = expectedKeyId;
    if (expectedKey == null || expectedKey.isEmpty) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.configurationError,
        reason: 'server key id is not configured',
      );
    }
    if (serverKey.kid != expectedKey) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.invalidKey,
        reason: 'pinned server key id does not match the trusted key id',
      );
    }

    // 2. Decode the exact signed bytes and the signature.
    final Uint8List canonicalBytes;
    final Uint8List signatureBytes;
    try {
      canonicalBytes = _decodeBase64Url(response.canonicalPayloadB64);
      signatureBytes = _decodeBase64Url(response.signature);
    } catch (error) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'base64url: $error',
      );
    }

    // 3. Verify Ed25519 over the exact decoded bytes, before any JSON work.
    bool signatureValid;
    try {
      signatureValid = await Ed25519().verify(
        canonicalBytes,
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(
            serverKey.rawBytes,
            type: KeyPairType.ed25519,
          ),
        ),
      );
    } catch (_) {
      signatureValid = false;
    }
    if (!signatureValid) {
      return const LeaseVerificationResult(LeaseVerificationStatus.invalidSignature);
    }

    // 4. Only now parse the signed bytes.
    final LicenseLeaseModel lease;
    try {
      final decoded = jsonDecode(utf8.decode(canonicalBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Signed payload is not a JSON object.');
      }
      lease = LicenseLeaseModel.fromJson(decoded);
    } catch (error) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'json: $error',
      );
    }

    // 5. Schema, version, algorithm, issuer and key identity.
    if (lease.schema != leaseSchema || lease.schemaVersion != leaseSchemaVersion) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'unsupported schema or schema version',
      );
    }
    if (lease.algorithm != leaseAlgorithm || response.algorithm != leaseAlgorithm) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'unsupported algorithm',
      );
    }
    final issuer = expectedIssuer;
    if (issuer == null || issuer.isEmpty) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.configurationError,
        reason: 'lease issuer is not configured',
      );
    }
    if (lease.issuer != issuer) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'unexpected issuer "${lease.issuer}"',
      );
    }
    if (lease.kid != serverKey.kid || response.keyId != serverKey.kid) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.invalidKey,
        reason: 'kid does not match the pinned server key',
      );
    }

    // 6. Timestamp sanity before using them.
    if (lease.issuedAt.isAfter(lease.validatedAt) ||
        lease.validatedAt.isAfter(lease.graceEndsAt) ||
        lease.validatedAt.isAfter(lease.leaseExpiresAt) ||
        !lease.leaseExpiresAt.isAtSameMomentAs(response.leaseExpiresAt)) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'inconsistent timestamps',
      );
    }

    // 7. Device binding.
    String deviceFingerprint;
    try {
      deviceFingerprint = await _deviceFingerprint();
    } catch (error) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.wrongDevice,
        reason: 'device fingerprint unavailable: $error',
      );
    }
    if (lease.deviceFingerprint != deviceFingerprint) {
      return const LeaseVerificationResult(LeaseVerificationStatus.wrongDevice);
    }

    // 8. Factory identity. Missing configuration fails closed.
    final expectedFactory = expectedFactoryAccountId;
    if (expectedFactory == null) {
      return const LeaseVerificationResult(
        LeaseVerificationStatus.configurationError,
        reason: 'expected factory account is not configured',
      );
    }
    if (lease.factoryAccountId != expectedFactory) {
      return const LeaseVerificationResult(LeaseVerificationStatus.wrongFactory);
    }

    // 9. Expiry. Equality at any boundary means expired.
    final now = clock.now().toUtc();
    final offlineLimit = lease.validatedAt.add(const Duration(days: offlineLeaseDays));
    if (!now.isBefore(lease.leaseExpiresAt) ||
        !now.isBefore(offlineLimit) ||
        !now.isBefore(lease.graceEndsAt)) {
      return const LeaseVerificationResult(LeaseVerificationStatus.expired);
    }

    // 10. Grace starts at 00:00 UTC the day after the inclusive end date.
    final DateTime graceStartsAt;
    try {
      graceStartsAt = _graceStartsAt(lease.subscriptionEndsOn);
    } catch (error) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.malformedPayload,
        reason: 'subscription end date: $error',
      );
    }
    if (!now.isBefore(graceStartsAt)) {
      return LeaseVerificationResult(
        LeaseVerificationStatus.grace,
        lease: lease,
        reason: 'subscription grace period',
      );
    }

    return LeaseVerificationResult(LeaseVerificationStatus.valid, lease: lease);
  }

  static DateTime _graceStartsAt(String subscriptionEndsOn) {
    final datePart = subscriptionEndsOn.length >= 10
        ? subscriptionEndsOn.substring(0, 10)
        : subscriptionEndsOn;
    final end = DateTime.parse('${datePart}T00:00:00Z').toUtc();
    return end.add(const Duration(days: 1));
  }

  /// Base64URL decoding with padding normalization (server omits padding).
  static Uint8List _decodeBase64Url(String value) {
    final text = value.trim();
    if (text.isEmpty) {
      throw const FormatException('empty base64url value');
    }
    final padding = (4 - text.length % 4) % 4;
    return Uint8List.fromList(base64Url.decode(text + '=' * padding));
  }
}
