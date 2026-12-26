import '../config/lease_trust_config.dart';
import 'clock.dart';
import 'device_identity.dart';
import 'factory_binding_store.dart';
import 'lease_activation_controller.dart';
import 'lease_activation_service.dart';
import 'lease_clock.dart';
import 'lease_http_transport.dart';
import 'lease_revalidation_lock.dart';
import 'lease_server_api.dart';
import 'lease_status_service.dart';
import 'lease_store.dart';
import 'lease_verifier.dart';
import 'license_revocation_marker.dart';
import 'revocation_proof_verifier.dart';
import 'secret_store.dart';
import 'server_key_store.dart';
import 'subscription_clock_integrity.dart';

/// Production wiring for the Lease activation and status presentation.
///
/// Every trust value comes from the Lease-specific build configuration; when a
/// value is missing the services fail closed. Nothing here changes the
/// application subscription gate or the legacy licensing services.
class LeaseRuntime {
  LeaseRuntime._({
    required this.activationController,
    required this.statusReader,
  });

  factory LeaseRuntime.production() {
    final trust = LeaseTrustConfig.fromEnvironment();
    final secretStore = SecureSecretStore();
    final clockIntegrity = SubscriptionClockIntegrity(
      secretStore: secretStore,
      clock: const SystemClock(),
    );
    final decisionTime = LeaseDecisionTime(clockIntegrity);
    final leaseStore = LeaseStore(secretStore: secretStore);
    final bindingStore = FactoryBindingStore(secretStore: secretStore);

    LeaseVerifier verifierFor(Clock clock, int factoryAccountId) =>
        LeaseVerifier(
          serverKeyStore: const ServerKeyStore(),
          clock: clock,
          expectedIssuer: trust.issuer,
          expectedKeyId: trust.serverKeyId,
          expectedFactoryAccountId: factoryAccountId,
        );

    final activationService = LeaseActivationService(
      api: LeaseServerApi(
        trust: trust,
        transport: HttpLeaseHttpTransport(),
      ),
      deviceIdentity: const KeystoreDeviceIdentity(),
      verifierFactory: verifierFor,
      leaseStore: leaseStore,
      bindingStore: bindingStore,
      decisionTime: decisionTime,
      revocationProofVerifier: RevocationProofVerifier(
        serverKeyStore: const ServerKeyStore(),
        expectedIssuer: trust.issuer,
      ),
      revocationMarker: LicenseRevocationMarker(secretStore: secretStore),
    );

    return LeaseRuntime._(
      activationController: LeaseActivationController(
        activate: (token) =>
            activationService.activate(enrollmentToken: token),
        revalidate: (ownership) =>
            activationService.revalidate(ownership: ownership),
        lock: LeaseRevalidationLock(),
      ),
      statusReader: LeaseStatusService(
        leaseStore: leaseStore,
        bindingStore: bindingStore,
        decisionTime: decisionTime,
        verifierFactory: verifierFor,
      ),
    );
  }

  final LeaseActivationController activationController;
  final LeaseStatusReader statusReader;
}
