import 'package:flutter_test/flutter_test.dart';
import 'package:paper_factory_mobile/services/factory_subscription_access.dart';
import 'package:paper_factory_mobile/services/lease_status_service.dart';
import 'package:paper_factory_mobile/services/subscription_authority.dart';

class _FakeStatusReader implements LeaseStatusReader {
  _FakeStatusReader(this.status);

  final LeaseSubscriptionStatus status;
  int calls = 0;

  @override
  Future<LeaseSubscriptionStatus> inspect() async {
    calls++;
    return status;
  }
}

void main() {
  group('SubscriptionAuthority', () {
    Future<SubscriptionAccessDecision> decide(LeasePresentationState state) {
      return SubscriptionAuthority(
        leaseStatusReader: _FakeStatusReader(LeaseSubscriptionStatus(state: state)),
      ).decide();
    }

    test('active Lease is allowed', () async {
      final decision = await decide(LeasePresentationState.active);
      expect(decision.kind, SubscriptionAccessKind.allowed);
      expect(decision.isAllowed, isTrue);
    });

    test('grace Lease is allowed in grace', () async {
      final decision = await decide(LeasePresentationState.grace);
      expect(decision.kind, SubscriptionAccessKind.allowedInGrace);
      expect(decision.isAllowed, isTrue);
    });

    test('revalidation-required Lease keeps access', () async {
      final decision = await decide(LeasePresentationState.revalidationRequired);
      expect(decision.kind, SubscriptionAccessKind.allowedNeedsRevalidation);
      expect(decision.isAllowed, isTrue);
    });

    test('every non-authorized state is denied', () async {
      final cases = {
        LeasePresentationState.notActivated: SubscriptionAccessKind.noLease,
        LeasePresentationState.expired: SubscriptionAccessKind.expired,
        LeasePresentationState.invalidLease: SubscriptionAccessKind.invalidLease,
        LeasePresentationState.clockError: SubscriptionAccessKind.clockError,
        LeasePresentationState.storageError: SubscriptionAccessKind.storageError,
      };
      for (final entry in cases.entries) {
        final decision = await decide(entry.key);
        expect(decision.kind, entry.value, reason: entry.key.name);
        expect(decision.isAllowed, isFalse, reason: entry.key.name);
      }
    });

    test('a reader failure is a denial', () async {
      final authority = SubscriptionAuthority(
        leaseStatusReader: _ThrowingReader(),
      );
      final decision = await authority.decide();
      expect(decision.kind, SubscriptionAccessKind.invalidLease);
      expect(decision.isAllowed, isFalse);
    });
  });

  group('resolveSubscriptionLock migration rule', () {
    SubscriptionAccessDecision decision(SubscriptionAccessKind kind) =>
        SubscriptionAccessDecision(kind);

    test('Lease-required builds never fall back to legacy authority', () {
      expect(
        resolveSubscriptionLock(
          leaseRequired: true,
          leaseDecision: decision(SubscriptionAccessKind.noLease),
          legacyLocked: false,
        ),
        isTrue,
      );
      expect(
        resolveSubscriptionLock(
          leaseRequired: true,
          leaseDecision: decision(SubscriptionAccessKind.allowed),
          legacyLocked: true,
        ),
        isFalse,
      );
    });

    test('legacy local entitlement cannot grant when Lease is expired', () {
      for (final kind in [
        SubscriptionAccessKind.expired,
        SubscriptionAccessKind.invalidLease,
        SubscriptionAccessKind.clockError,
        SubscriptionAccessKind.storageError,
      ]) {
        expect(
          resolveSubscriptionLock(
            leaseRequired: false,
            leaseDecision: decision(kind),
            legacyLocked: false,
          ),
          isTrue,
          reason: kind.name,
        );
      }
    });

    test('development fallback applies only when no Lease exists', () {
      expect(
        resolveSubscriptionLock(
          leaseRequired: false,
          leaseDecision: decision(SubscriptionAccessKind.noLease),
          legacyLocked: false,
        ),
        isFalse,
      );
      expect(
        resolveSubscriptionLock(
          leaseRequired: false,
          leaseDecision: decision(SubscriptionAccessKind.noLease),
          legacyLocked: true,
        ),
        isTrue,
      );
    });

    test('release builds cannot disable Lease enforcement', () {
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(
          releaseMode: true,
          requested: false,
        ),
        isTrue,
      );
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(releaseMode: true),
        isTrue,
      );
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(
          releaseMode: false,
          requested: false,
        ),
        isFalse,
      );
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(
          releaseMode: false,
          requested: true,
        ),
        isTrue,
      );
      // The licensetest variant forces enforcement in a debug build.
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(
          releaseMode: false,
          forced: true,
          requested: false,
        ),
        isTrue,
      );
      expect(
        FactorySubscriptionAccess.resolveLeaseRequired(
          releaseMode: false,
          forced: false,
          requested: false,
        ),
        isFalse,
      );
    });
  });
}

class _ThrowingReader implements LeaseStatusReader {
  @override
  Future<LeaseSubscriptionStatus> inspect() async =>
      throw StateError('unexpected');
}
