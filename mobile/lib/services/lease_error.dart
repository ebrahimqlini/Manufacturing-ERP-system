/// Typed failures for Lease network operations.
///
/// No raw exception, server message, token, signature or Lease content is ever
/// placed in [LeaseOperationException.toString]; diagnostics stay structured.
enum LeaseOperationFailure {
  missingTrustConfiguration,
  factoryBindingMissing,
  revalidationLockLost,
  insecureHttpRejected,
  networkUnavailable,
  timeout,
  tlsFailure,
  serverUnavailable,
  rateLimited,
  unexpectedStatus,
  malformedResponse,
  enrollmentTokenRejected,
  enrollmentTokenExpired,
  enrollmentTokenPossiblyConsumed,
  challengeRejected,
  challengeExpired,
  challengeAlreadyConsumed,
  deviceKeyMissing,
  deviceKeyInvalidated,
  deviceSigningFailed,
  deviceRegistrationRejected,
  deviceRevoked,
  deviceLimitReached,
  leaseIssuanceRejected,
  leaseResponseInvalid,
  leaseSignatureInvalid,
  leaseIssuerMismatch,
  leaseKidMismatch,
  leaseFactoryMismatch,
  leaseDeviceMismatch,
  secureStorageFailure,
  clockUnavailable,
}

/// A signed statement that the server revoked this device.
///
/// It is untrusted until [RevocationProofVerifier] checks it against the
/// pinned server key, issuer, KID, device fingerprint and factory binding.
class DeviceRevocationProof {
  const DeviceRevocationProof({
    required this.canonicalPayloadB64,
    required this.signature,
  });

  final String canonicalPayloadB64;
  final String signature;
}

class LeaseOperationException implements Exception {
  const LeaseOperationException(
    this.failure, {
    this.statusCode,
    this.serverReason,
    this.enrollmentTokenPossiblyConsumed = false,
    this.challengePossiblyConsumed = false,
    this.revocationProof,
    this.localStateCleared = false,
    this.cause,
  });

  final LeaseOperationFailure failure;

  /// HTTP status when the failure came from a server response.
  final int? statusCode;

  /// Safe machine-readable server reason code, never the human message.
  final String? serverReason;

  /// The enrollment token may have been consumed server-side even though the
  /// client did not receive a conclusive response. Never retry automatically.
  final bool enrollmentTokenPossiblyConsumed;

  /// The challenge may have been consumed server-side. Never retry
  /// automatically.
  final bool challengePossiblyConsumed;

  /// Untrusted revocation proof attached to a `device_revoked` response.
  final DeviceRevocationProof? revocationProof;

  /// True only after a verified revocation proof cleared the stored Lease and
  /// factory binding. Never inferred from HTTP status or the reason string.
  final bool localStateCleared;

  /// Internal diagnostic cause. Never rendered to the user.
  final Object? cause;

  @override
  String toString() {
    final details = <String>[
      if (statusCode != null) 'status $statusCode',
      if (serverReason != null) 'reason $serverReason',
      if (enrollmentTokenPossiblyConsumed) 'enrollment token possibly consumed',
      if (challengePossiblyConsumed) 'challenge possibly consumed',
    ];
    return 'LeaseOperationException($failure${details.isEmpty ? '' : ', ${details.join(', ')})'}';
  }
}
