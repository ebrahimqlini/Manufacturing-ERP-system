import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/screens/license/lease_activation_screen.dart';
import 'package:paper_factory_mobile/screens/license/lease_gate_routing.dart';
import 'package:paper_factory_mobile/screens/license/lease_subscription_status_screen.dart';
import 'package:paper_factory_mobile/services/subscription_authority.dart';

void main() {
  group('leaseGateDestinationFor', () {
    const noLease = SubscriptionAccessDecision(SubscriptionAccessKind.noLease);
    const allowed = SubscriptionAccessDecision(SubscriptionAccessKind.allowed);
    const grace = SubscriptionAccessDecision(SubscriptionAccessKind.allowedInGrace);
    const revalidate =
        SubscriptionAccessDecision(SubscriptionAccessKind.allowedNeedsRevalidation);
    const expired = SubscriptionAccessDecision(SubscriptionAccessKind.expired);
    const invalid = SubscriptionAccessDecision(SubscriptionAccessKind.invalidLease);
    const clockError = SubscriptionAccessDecision(SubscriptionAccessKind.clockError);
    const storageError =
        SubscriptionAccessDecision(SubscriptionAccessKind.storageError);

    test('no Lease routes to activation when enforcement is required', () {
      expect(
        leaseGateDestinationFor(noLease, leaseRequired: true),
        isA<LeaseActivationScreen>(),
      );
    });

    test('no Lease keeps the existing flow in development fallback', () {
      expect(leaseGateDestinationFor(noLease, leaseRequired: false), isNull);
    });

    test('authorized decisions continue the normal flow', () {
      for (final decision in [allowed, grace, revalidate]) {
        expect(
          leaseGateDestinationFor(decision, leaseRequired: true),
          isNull,
          reason: decision.kind.name,
        );
      }
    });

    test('recovery decisions route to subscription status', () {
      for (final decision in [expired, invalid, clockError, storageError]) {
        expect(
          leaseGateDestinationFor(decision, leaseRequired: true),
          isA<LeaseSubscriptionStatusScreen>(),
          reason: decision.kind.name,
        );
        expect(
          leaseGateDestinationFor(decision, leaseRequired: false),
          isA<LeaseSubscriptionStatusScreen>(),
          reason: '${decision.kind.name} must override legacy fallback',
        );
      }
    });
  });
}
