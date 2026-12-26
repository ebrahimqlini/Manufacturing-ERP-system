import '../../services/lease_error.dart';

/// Maps a typed Lease failure to a localization key.
///
/// Never returns server messages, tokens, signatures or Lease contents.
String leaseFailureTextKey(LeaseOperationFailure? failure) {
  if (failure == null) return 'leaseErrorUnexpected';
  switch (failure) {
    case LeaseOperationFailure.missingTrustConfiguration:
      return 'leaseErrorInvalidTrust';
    case LeaseOperationFailure.factoryBindingMissing:
      return 'leaseErrorBindingMissing';
    case LeaseOperationFailure.revalidationLockLost:
      return 'leaseErrorLockLost';
    case LeaseOperationFailure.insecureHttpRejected:
      return 'leaseErrorInsecureHttp';
    case LeaseOperationFailure.networkUnavailable:
      return 'leaseErrorNetwork';
    case LeaseOperationFailure.timeout:
      return 'leaseErrorTimeout';
    case LeaseOperationFailure.tlsFailure:
      return 'leaseErrorTls';
    case LeaseOperationFailure.serverUnavailable:
      return 'leaseErrorServerUnavailable';
    case LeaseOperationFailure.rateLimited:
      return 'leaseErrorRateLimited';
    case LeaseOperationFailure.unexpectedStatus:
      return 'leaseErrorUnexpectedStatus';
    case LeaseOperationFailure.malformedResponse:
      return 'leaseErrorMalformedResponse';
    case LeaseOperationFailure.enrollmentTokenRejected:
      return 'leaseErrorTokenRejected';
    case LeaseOperationFailure.enrollmentTokenExpired:
      return 'leaseErrorTokenExpired';
    case LeaseOperationFailure.enrollmentTokenPossiblyConsumed:
      return 'leaseTokenPossiblyConsumed';
    case LeaseOperationFailure.challengeRejected:
      return 'leaseErrorChallengeRejected';
    case LeaseOperationFailure.challengeExpired:
      return 'leaseErrorChallengeExpired';
    case LeaseOperationFailure.challengeAlreadyConsumed:
      return 'leaseErrorChallengeConsumed';
    case LeaseOperationFailure.deviceKeyMissing:
      return 'leaseErrorDeviceKeyMissing';
    case LeaseOperationFailure.deviceKeyInvalidated:
      return 'leaseErrorDeviceKeyInvalidated';
    case LeaseOperationFailure.deviceSigningFailed:
      return 'leaseErrorDeviceSigning';
    case LeaseOperationFailure.deviceRegistrationRejected:
      return 'leaseErrorDeviceRegistration';
    case LeaseOperationFailure.deviceRevoked:
      return 'leaseErrorDeviceRevoked';
    case LeaseOperationFailure.deviceLimitReached:
      return 'leaseErrorDeviceLimit';
    case LeaseOperationFailure.leaseIssuanceRejected:
      return 'leaseErrorLeaseRejected';
    case LeaseOperationFailure.leaseResponseInvalid:
      return 'leaseErrorLeaseInvalid';
    case LeaseOperationFailure.leaseSignatureInvalid:
      return 'leaseErrorLeaseSignature';
    case LeaseOperationFailure.leaseIssuerMismatch:
      return 'leaseErrorLeaseIssuer';
    case LeaseOperationFailure.leaseKidMismatch:
      return 'leaseErrorLeaseKid';
    case LeaseOperationFailure.leaseFactoryMismatch:
      return 'leaseErrorLeaseFactory';
    case LeaseOperationFailure.leaseDeviceMismatch:
      return 'leaseErrorLeaseDevice';
    case LeaseOperationFailure.secureStorageFailure:
      return 'leaseErrorStorage';
    case LeaseOperationFailure.clockUnavailable:
      return 'leaseErrorClock';
  }
}
