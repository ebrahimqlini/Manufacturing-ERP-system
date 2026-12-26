import '../services/server_key_store.dart';

/// Lease-specific (Phase 4B) trust configuration.
///
/// Deliberately separate from the legacy entitlement configuration
/// (`ENTITLEMENT_*`). The legacy `platform-admin` issuer belongs to the local
/// manual entitlement subsystem and must never be used for a server Lease.
///
/// No production value has a fallback: a missing value is reported as an
/// error, never replaced by a plausible default.
class LeaseTrustConfig {
  const LeaseTrustConfig._();

  /// The only issuer approved for Phase 4B server Leases.
  static const String approvedIssuer = 'manufacturing-erp-license-server';

  static const String issuerDefine = 'LEASE_ISSUER';
  static const String serverUrlDefine = 'LEASE_SERVER_URL';
  static const String serverKeyIdDefine = 'LEASE_SERVER_KEY_ID';

  /// Resolves the build-time trust configuration.
  ///
  /// The factory identity is NOT part of this configuration: it is resolved by
  /// the server from the enrollment token at activation and persisted securely.
  /// The Ed25519 public key and its SHA-256 pin reuse the existing
  /// `SERVER_PUBLIC_KEY_PEM` / `SERVER_PUBLIC_KEY_SHA256` build defines owned by
  /// [ServerKeyStore], so there is exactly one pin source.
  static LeaseTrustConfiguration fromEnvironment() {
    return LeaseTrustConfiguration.fromRaw(
      issuer: const String.fromEnvironment(issuerDefine),
      serverBaseUrl: const String.fromEnvironment(serverUrlDefine),
      serverPublicKeyPem: ServerKeyStore.pinnedPublicKeyPem,
      serverPublicKeySha256: ServerKeyStore.pinnedPublicKeySha256,
      serverKeyId: const String.fromEnvironment(serverKeyIdDefine),
    );
  }
}

/// Why a [LeaseTrustConfiguration] is not usable.
enum LeaseTrustError {
  missingIssuer,
  unexpectedIssuer,
  missingServerUrl,
  invalidServerUrl,
  missingServerPublicKey,
  invalidServerPublicKey,
  missingServerPublicKeyFingerprint,
  invalidServerPublicKeyFingerprint,
  missingServerKeyId,
  invalidServerKeyId,
}

/// Immutable, validated Lease trust configuration.
///
/// [errors] is empty only when every trust value is present and well formed.
/// [isComplete] must be checked before any authorization decision; the Lease
/// verifier fails closed on missing values.
class LeaseTrustConfiguration {
  LeaseTrustConfiguration._({
    required this.issuer,
    required this.serverBaseUrl,
    required this.serverPublicKeyPem,
    required this.serverPublicKeySha256,
    required this.serverKeyId,
    required this.errors,
  });

  factory LeaseTrustConfiguration.fromRaw({
    String? issuer,
    String? serverBaseUrl,
    String? serverPublicKeyPem,
    String? serverPublicKeySha256,
    String? serverKeyId,
  }) {
    final errors = <LeaseTrustError>[];

    final normalizedIssuer = _normalize(issuer);
    if (normalizedIssuer == null) {
      errors.add(LeaseTrustError.missingIssuer);
    } else if (normalizedIssuer != LeaseTrustConfig.approvedIssuer) {
      errors.add(LeaseTrustError.unexpectedIssuer);
    }

    final rawUrl = _normalize(serverBaseUrl);
    Uri? normalizedUrl;
    if (rawUrl == null) {
      errors.add(LeaseTrustError.missingServerUrl);
    } else {
      normalizedUrl = _parseBaseUrl(rawUrl);
      if (normalizedUrl == null) {
        errors.add(LeaseTrustError.invalidServerUrl);
      }
    }

    final normalizedPem = serverPublicKeyPem?.trim();
    final hasPem = normalizedPem != null && normalizedPem.isNotEmpty;
    if (!hasPem) {
      errors.add(LeaseTrustError.missingServerPublicKey);
    } else if (!_isPublicKeyPem(normalizedPem)) {
      errors.add(LeaseTrustError.invalidServerPublicKey);
    }

    final normalizedPin = _normalize(serverPublicKeySha256)?.toLowerCase();
    if (normalizedPin == null) {
      errors.add(LeaseTrustError.missingServerPublicKeyFingerprint);
    } else if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalizedPin)) {
      errors.add(LeaseTrustError.invalidServerPublicKeyFingerprint);
    }

    final normalizedKid = _normalize(serverKeyId);
    if (normalizedKid == null) {
      errors.add(LeaseTrustError.missingServerKeyId);
    } else if (!RegExp(r'^ed25519:[0-9a-f]{32}$').hasMatch(normalizedKid)) {
      errors.add(LeaseTrustError.invalidServerKeyId);
    }

    return LeaseTrustConfiguration._(
      issuer: normalizedIssuer,
      serverBaseUrl: normalizedUrl,
      serverPublicKeyPem: hasPem ? normalizedPem : null,
      serverPublicKeySha256: normalizedPin,
      serverKeyId: normalizedKid,
      errors: List.unmodifiable(errors),
    );
  }

  final String? issuer;
  final Uri? serverBaseUrl;
  final String? serverPublicKeyPem;
  final String? serverPublicKeySha256;
  final String? serverKeyId;
  final List<LeaseTrustError> errors;

  bool get isComplete => errors.isEmpty;

  bool get hasTrustedIssuer => issuer == LeaseTrustConfig.approvedIssuer;

  static String? _normalize(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static Uri? _parseBaseUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    if (uri.hasQuery || uri.hasFragment) return null;
    return uri;
  }

  static bool _isPublicKeyPem(String pem) =>
      pem.startsWith('-----BEGIN PUBLIC KEY-----') &&
      pem.endsWith('-----END PUBLIC KEY-----') &&
      !pem.contains('PRIVATE KEY');
}
