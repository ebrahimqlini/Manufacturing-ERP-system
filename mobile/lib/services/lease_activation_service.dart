import '../models/license_lease.dart';
import 'clock.dart';
import 'device_identity.dart';
import 'device_key_service.dart';
import 'factory_binding_store.dart';
import 'lease_authorization.dart';
import 'lease_clock.dart';
import 'lease_error.dart';
import 'lease_revalidation_lock.dart';
import 'lease_server_api.dart';
import 'lease_store.dart';
import 'lease_verifier.dart';
import 'license_revocation_marker.dart';
import 'revocation_proof_verifier.dart';

typedef LeaseVerifierFactory = LeaseVerifier Function(
  Clock clock,
  int factoryAccountId,
);

class LeaseActivationResult {
  const LeaseActivationResult({
    required this.lease,
    required this.inGrace,
    required this.effectiveExpiresAt,
  });

  final LicenseLeaseModel lease;
  final bool inGrace;
  final DateTime effectiveExpiresAt;
}

/// Orchestrates the implemented Phase 4B enrollment and Lease acquisition
/// sequence. It performs no retries: enrollment tokens and challenges are
/// single-use and may be consumed even when the response is lost.
class LeaseActivationService {
  LeaseActivationService({
    required LeaseServerApi api,
    required DeviceIdentity deviceIdentity,
    required LeaseVerifierFactory verifierFactory,
    required LeaseStore leaseStore,
    required FactoryBindingStore bindingStore,
    required LeaseDecisionTime decisionTime,
    required RevocationProofVerifier revocationProofVerifier,
    LicenseRevocationMarker? revocationMarker,
  })  : _api = api,
        _deviceIdentity = deviceIdentity,
        _verifierFactory = verifierFactory,
        _leaseStore = leaseStore,
        _bindingStore = bindingStore,
        _decisionTime = decisionTime,
        _revocationProofVerifier = revocationProofVerifier,
        _revocationMarker = revocationMarker;

  final LeaseServerApi _api;
  final DeviceIdentity _deviceIdentity;
  final LeaseVerifierFactory _verifierFactory;
  final LeaseStore _leaseStore;
  final FactoryBindingStore _bindingStore;
  final LeaseDecisionTime _decisionTime;
  final RevocationProofVerifier _revocationProofVerifier;
  final LicenseRevocationMarker? _revocationMarker;

  Future<LeaseActivationResult> activate({
    required String enrollmentToken,
    String? label,
    String? platform,
    String? appVersion,
    int? appVersionCode,
  }) async {
    if (enrollmentToken.trim().isEmpty) {
      throw const LeaseOperationException(
        LeaseOperationFailure.enrollmentTokenRejected,
      );
    }

    // A completed revocation means the old identity is dead: never reuse it
    // for a new enrollment. Delete it first and fail clearly if impossible.
    final marker = _revocationMarker;
    if (marker != null && await marker.isRevoked()) {
      final bool hasOldKey;
      try {
        hasOldKey = await _deviceIdentity.hasKey();
      } on DeviceKeyException catch (error) {
        throw _mapDeviceKey(error);
      }
      if (hasOldKey) {
        try {
          await _deviceIdentity.deleteKey();
        } on DeviceKeyException catch (error) {
          throw LeaseOperationException(
            LeaseOperationFailure.deviceKeyInvalidated,
            cause: error,
          );
        }
      }
    }

    // 1-2. Existing installation identity; never regenerate per attempt.
    final DevicePublicKey key;
    try {
      key = await _deviceIdentity.ensureKey();
    } on DeviceKeyException catch (error) {
      throw _mapDeviceKey(error);
    }

    // 3. Enrollment: this is where the single-use token is consumed.
    final EnrolledDevice enrollment;
    try {
      enrollment = await _api.enroll(
        enrollmentToken: enrollmentToken,
        publicKeyPem: key.pem,
        label: label,
        platform: platform,
        appVersion: appVersion,
      );
    } on LeaseOperationException catch (error) {
      throw _afterEnrollmentFailure(error);
    }

    // 4-11. Challenge, proof, verification and persistence. The factory is the
    // one the server resolved from the token; the client never supplies it.
    return _completeWithChallenge(
      factoryAccountId: enrollment.factoryAccountId,
      factoryUsername: enrollment.factoryUsername,
      deviceFingerprint: enrollment.deviceFingerprint,
      appVersionCode: appVersionCode,
    );
  }

  /// Revalidates an existing device registration without a new enrollment
  /// token.
  ///
  /// It reuses the existing Keystore identity and never enrolls a replacement
  /// device or revokes the registered one. A missing key is an explicit
  /// recovery failure, never a silent new identity.
  Future<LeaseActivationResult> revalidate({
    int? appVersionCode,
    LeaseRevalidationOwnership? ownership,
  }) async {
    final bool hasKey;
    try {
      hasKey = await _deviceIdentity.hasKey();
    } on DeviceKeyException catch (error) {
      throw _mapDeviceKey(error);
    }
    if (!hasKey) {
      throw const LeaseOperationException(
        LeaseOperationFailure.deviceKeyMissing,
      );
    }

    final DevicePublicKey key;
    try {
      key = await _deviceIdentity.ensureKey();
    } on DeviceKeyException catch (error) {
      throw _mapDeviceKey(error);
    }

    final String deviceFingerprint;
    try {
      deviceFingerprint =
          DeviceKeyService.computeDeviceFingerprint(key.pointBytes);
    } on DeviceKeyException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.deviceKeyMissing,
        cause: error,
      );
    }

    final FactoryBinding? binding;
    try {
      binding = await _bindingStore.read();
    } on FactoryBindingException catch (error) {
      throw LeaseOperationException(
        error.code == 'storage_failure'
            ? LeaseOperationFailure.secureStorageFailure
            : LeaseOperationFailure.factoryBindingMissing,
        cause: error,
      );
    }
    if (binding == null) {
      throw const LeaseOperationException(
        LeaseOperationFailure.factoryBindingMissing,
      );
    }

    try {
      return await _completeWithChallenge(
        factoryAccountId: binding.factoryAccountId,
        factoryUsername: binding.factoryUsername,
        deviceFingerprint: deviceFingerprint,
        appVersionCode: appVersionCode,
        ownership: ownership,
      );
    } on LeaseOperationException catch (error) {
      final proof = error.revocationProof;
      if (proof == null) rethrow;
      final verified = await _revocationProofVerifier.verify(
        proof,
        deviceFingerprint: deviceFingerprint,
        factoryAccountId: binding.factoryAccountId,
      );
      if (!verified) rethrow;
      await _invalidateRevokedDevice(ownership);
      throw LeaseOperationException(
        LeaseOperationFailure.deviceRevoked,
        localStateCleared: true,
        cause: error,
      );
    }
  }

  /// Stops authorization and removes the revoked identity.
  ///
  /// Only called after a verified revocation proof. The server rejects the old
  /// device identity even if the local key cannot be deleted.
  Future<void> _invalidateRevokedDevice(
    LeaseRevalidationOwnership? ownership,
  ) async {
    // Never clear state or rotate the key after losing the lock.
    await _requireOwnership(ownership);
    try {
      await _leaseStore.clear();
    } on LeaseStoreException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.secureStorageFailure,
        cause: error,
      );
    }
    try {
      await _bindingStore.clear();
    } on FactoryBindingException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.secureStorageFailure,
        cause: error,
      );
    }
    try {
      await _deviceIdentity.deleteKey();
    } on DeviceKeyException {
      // Server-side revocation still blocks this identity; the next
      // enrollment generates a fresh key once the old one is removed.
    }
  }

  Future<LeaseActivationResult> _completeWithChallenge({
    required int factoryAccountId,
    required String factoryUsername,
    required String deviceFingerprint,
    int? appVersionCode,
    LeaseRevalidationOwnership? ownership,
  }) async {
    // Challenge issuance (does not consume the challenge).
    final challenge = await _api.createChallenge(
      deviceFingerprint: deviceFingerprint,
    );

    // Sign the exact server-provided message with the Keystore key.
    final String signature;
    try {
      signature = await _deviceIdentity.sign(challenge.messageToSign);
    } on DeviceKeyException catch (error) {
      throw _mapDeviceKey(error);
    }

    // Submit proof; the challenge is consumed only after a valid proof.
    final ValidatedLease validated;
    try {
      validated = await _api.validate(
        deviceFingerprint: deviceFingerprint,
        challengeId: challenge.challengeId,
        signature: signature,
        appVersionCode: appVersionCode,
      );
    } on LeaseOperationException catch (error) {
      throw _afterValidationFailure(error);
    }

    // One guarded clock observation, shared by verification.
    final LeaseDecisionClock decisionClock;
    try {
      decisionClock = await _decisionTime.capture();
    } on LeaseClockException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.clockUnavailable,
        cause: error,
      );
    }

    final verification =
        await _verifierFactory(decisionClock, factoryAccountId)
            .verify(validated.lease);
    final lease = verification.lease;
    if (!verification.isValid || lease == null) {
      throw _mapVerification(verification);
    }

    // Trusted verification metadata is recorded only after signature, issuer,
    // KID, factory, device and expiry checks succeeded, and only while this
    // operation still owns the revalidation lock.
    await _requireOwnership(ownership);
    try {
      await decisionClock.noteVerifiedLeaseTimestamp(lease.validatedAt);
    } catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.clockUnavailable,
        cause: error,
      );
    }

    // The factory identity comes from the verified Lease (the server resolved
    // it from the enrollment token), never from the client. It is persisted
    // before the Lease so an offline decision never sees a Lease without it.
    final FactoryBinding? existing;
    await _requireOwnership(ownership);
    try {
      existing = await _bindingStore.read();
    } on FactoryBindingException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.secureStorageFailure,
        cause: error,
      );
    }
    final bindingIsNew = existing?.factoryAccountId != lease.factoryAccountId;
    try {
      await _bindingStore.save(
        factoryAccountId: lease.factoryAccountId,
        factoryUsername: lease.factoryUsername,
        deviceFingerprint: deviceFingerprint,
      );
    } on FactoryBindingException catch (error) {
      throw LeaseOperationException(
        LeaseOperationFailure.secureStorageFailure,
        cause: error,
      );
    }

    // Only a successfully verified Lease is persisted, using its exact signed
    // envelope text. Any failure above leaves a previous Lease untouched.
    await _requireOwnership(ownership);
    try {
      await _leaseStore.saveRawEnvelope(validated.rawEnvelopeJson);
    } on LeaseStoreException catch (error) {
      if (bindingIsNew) {
        try {
          await _bindingStore.clear();
        } catch (_) {
          // Best effort; no Lease was stored.
        }
      }
      throw LeaseOperationException(
        LeaseOperationFailure.secureStorageFailure,
        cause: error,
      );
    }

    // A verified, persisted Lease for a (possibly new) device identity
    // supersedes the previous revocation state; otherwise the marker would
    // block the freshly enrolled installation forever.
    await _revocationMarker?.clear();

    return LeaseActivationResult(
      lease: lease,
      inGrace: verification.inGrace,
      effectiveExpiresAt: LeaseAuthorization.effectiveExpiry(lease),
    );
  }

  /// Marks the enrollment token as possibly consumed for failures that can
  /// happen after the request reached the server.
  static LeaseOperationException _afterEnrollmentFailure(
    LeaseOperationException error,
  ) {
    if (!_outcomeUncertain(error)) return error;
    return LeaseOperationException(
      error.failure,
      statusCode: error.statusCode,
      serverReason: error.serverReason,
      enrollmentTokenPossiblyConsumed: true,
      cause: error,
    );
  }

  /// Marks the challenge as possibly consumed for failures that can happen
  /// after the server accepted the proof.
  static LeaseOperationException _afterValidationFailure(
    LeaseOperationException error,
  ) {
    if (!_outcomeUncertain(error)) return error;
    return LeaseOperationException(
      error.failure,
      statusCode: error.statusCode,
      serverReason: error.serverReason,
      challengePossiblyConsumed: true,
      cause: error,
    );
  }

  /// True only when the server may have processed the operation without the
  /// client seeing a conclusive answer.
  ///
  /// A clean 4xx response is a definitive rejection (the request did not
  /// commit), so it must not claim the token may have been consumed. A 5xx,
  /// a transport failure, or a 2xx with an unusable body remains uncertain.
  static bool _outcomeUncertain(LeaseOperationException error) {
    if (error.failure == LeaseOperationFailure.malformedResponse ||
        error.failure == LeaseOperationFailure.leaseResponseInvalid) {
      return true;
    }
    final status = error.statusCode;
    if (status == null) return true;
    return status >= 500;
  }

  static Future<void> _requireOwnership(
    LeaseRevalidationOwnership? ownership,
  ) async {
    if (ownership == null) return;
    if (!await ownership.isStillOwner()) {
      throw const LeaseOperationException(
        LeaseOperationFailure.revalidationLockLost,
      );
    }
  }

  static LeaseOperationException _mapDeviceKey(DeviceKeyException error) {
    final LeaseOperationFailure failure;
    switch (error.code) {
      case 'KEY_NOT_FOUND':
      case 'KEYGEN_FAILED':
      case 'UNSUPPORTED_DEVICE':
      case 'STRONGBOX_UNAVAILABLE':
        failure = LeaseOperationFailure.deviceKeyMissing;
        break;
      case 'KEY_INVALIDATED':
        failure = LeaseOperationFailure.deviceKeyInvalidated;
        break;
      case 'SIGN_FAILED':
        failure = LeaseOperationFailure.deviceSigningFailed;
        break;
      default:
        failure = LeaseOperationFailure.deviceSigningFailed;
    }
    return LeaseOperationException(failure, cause: error);
  }

  static LeaseOperationException _mapVerification(
    LeaseVerificationResult result,
  ) {
    switch (result.status) {
      case LeaseVerificationStatus.invalidSignature:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseSignatureInvalid,
        );
      case LeaseVerificationStatus.invalidKey:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseKidMismatch,
        );
      case LeaseVerificationStatus.wrongDevice:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseDeviceMismatch,
        );
      case LeaseVerificationStatus.wrongFactory:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseFactoryMismatch,
        );
      case LeaseVerificationStatus.expired:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseResponseInvalid,
        );
      case LeaseVerificationStatus.malformedPayload:
        if (result.reason?.contains('issuer') ?? false) {
          return const LeaseOperationException(
            LeaseOperationFailure.leaseIssuerMismatch,
          );
        }
        return const LeaseOperationException(
          LeaseOperationFailure.leaseResponseInvalid,
        );
      case LeaseVerificationStatus.configurationError:
        return const LeaseOperationException(
          LeaseOperationFailure.missingTrustConfiguration,
        );
      case LeaseVerificationStatus.valid:
      case LeaseVerificationStatus.grace:
        return const LeaseOperationException(
          LeaseOperationFailure.leaseResponseInvalid,
        );
    }
  }
}
