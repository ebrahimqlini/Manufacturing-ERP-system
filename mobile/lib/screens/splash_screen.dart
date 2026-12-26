import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/owner_session_provider.dart';
import '../services/factory_subscription_access.dart';
import '../services/license_revalidation.dart';
import '../services/secret_store.dart';
import '../services/subscription_authority.dart';
import 'customer/customer_home_screen.dart';
import 'employee/employee_home_screen.dart';
import 'license/lease_activation_screen.dart';
import 'license/lease_gate_routing.dart';
import 'login_screen.dart';
import 'owner/owner_home_screen.dart';
import 'owner/owner_account_creation_screen.dart';
import 'owner/owner_local_login_screen.dart';

/// First-launch startup destination for the local Owner.
///
/// Never the legacy factory-password login: `license_server_v2` has no
/// factory-owner password authentication.
Widget ownerStartupDestination({required bool ownerSignedIn}) =>
    ownerSignedIn ? const OwnerHomeScreen() : const OwnerLocalLoginScreen();

OwnerSessionProvider? _maybeOwnerSession(BuildContext context) {
  try {
    return Provider.of<OwnerSessionProvider>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

FactorySubscriptionAccess? _maybeFactoryAccess(BuildContext context) {
  try {
    return Provider.of<FactorySubscriptionAccess>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAuthAndNavigate();
    });
  }

  Future<void> _checkAuthAndNavigate() async {
    // A verified revocation performed by the background worker is durable:
    // the next launch must go straight to activation, never to a stale session.
    final revocationMarker = LicenseRevocationMarker(
      secretStore: SecureSecretStore(),
    );
    if (await revocationMarker.isRevoked()) {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const LeaseActivationScreen()),
      );
      return;
    }

    // The licensetest variant is Lease-only: it never falls back to legacy
    // local entitlement and always presents activation/status first.
    final earlyAccess = _maybeFactoryAccess(context);
    if (kDebugMode) {
      debugPrint(
        '[lease-startup] variant=${FactorySubscriptionAccess.testVariant} '
        'access=${earlyAccess != null}',
      );
    }
    if (earlyAccess != null && earlyAccess.leaseRequired) {
      final decision = await earlyAccess.leaseDecision();
      if (!mounted) return;
      final destination = leaseGateDestinationFor(
        decision,
        leaseRequired: true,
      );
      if (kDebugMode) {
        debugPrint(
          '[lease-startup] decision=${decision.kind.name} '
          'destination=${destination?.runtimeType.toString() ?? 'continue'}',
        );
      }
      if (destination != null) {
        Navigator.of(context)
            .pushReplacement(MaterialPageRoute(builder: (_) => destination));
        return;
      }
      // The Lease is valid: choose the local Owner entry (home/login/create).
      final entry = await _ownerEntryDestination();
      if (!mounted) return;
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute(builder: (_) => entry));
      return;
    }

    final owner = _maybeOwnerSession(context);
    if (owner != null) {
      await owner.restore();
      if (!mounted) return;
      if (owner.session != null) {
        final access = _maybeFactoryAccess(context);
        if (access != null) {
          final decision = await access.leaseDecision();
          if (!mounted) return;
          final destination = leaseGateDestinationFor(
            decision,
            leaseRequired: access.leaseRequired,
          );
          if (destination != null) {
            Navigator.of(
              context,
            ).pushReplacement(MaterialPageRoute(builder: (_) => destination));
            return;
          }
          if (access.leaseRequired ||
              decision.kind != SubscriptionAccessKind.noLease) {
            // The signed Lease authorized this session. The legacy central
            // license path is retired from production execution.
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const OwnerHomeScreen()),
            );
            return;
          }
        }
        // Development fallback only (no Lease configured). The local Owner
        // session is the authority; the legacy factory-password login is no
        // longer part of the startup path.
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const OwnerHomeScreen()),
        );
        return;
      }
    }
    final auth = Provider.of<AuthProvider>(context, listen: false);
    await auth.checkAuthStatus();

    if (!mounted) return;

    if (auth.isAuthenticated && auth.currentUser != null) {
      await _navigateForRole(auth.currentUser!.role);
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => ownerStartupDestination(ownerSignedIn: false),
        ),
      );
    }
  }

  /// Entry after the License Gate allowed access: home, login or one-time
  /// account creation. Never reached without a verified Lease.
  Future<Widget> _ownerEntryDestination() async {
    final owner = _maybeOwnerSession(context);
    if (owner == null) return const OwnerLocalLoginScreen();
    if (owner.session == null && !owner.isLoading) {
      try {
        await owner.restore();
      } catch (_) {
        // A failed restore means "not signed in", never an activation loop.
      }
    }
    if (owner.session != null) return const OwnerHomeScreen();
    if (await owner.hasLocalAccount()) return const OwnerLocalLoginScreen();
    return const OwnerAccountCreationScreen();
  }

  Future<void> _navigateForRole(UserRole role) async {
    if (role == UserRole.owner || role == UserRole.employee) {
      final access = _maybeFactoryAccess(context);
      if (access != null) {
        final decision = await access.leaseDecision();
        if (!mounted) return;
        final destination = leaseGateDestinationFor(
          decision,
          leaseRequired: access.leaseRequired,
        );
        if (destination != null) {
          Navigator.of(context)
              .pushReplacement(MaterialPageRoute(builder: (_) => destination));
          return;
        }
      }
    }
    Widget destination;
    switch (role) {
      case UserRole.owner:
        destination = const OwnerHomeScreen();
        break;
      case UserRole.employee:
        destination = const EmployeeHomeScreen();
        break;
      case UserRole.customer:
        destination = const CustomerHomeScreen();
        break;
      case UserRole.none:
        destination = LoginScreen(
          unauthorizedMessage: context.tr('unauthorizedRole'),
        );
    }

    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => destination));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.surface, colors.primary.withValues(alpha: 0.06)],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Spacer(),
                Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: colors.primary.withValues(alpha: 0.25),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.factory_outlined,
                    size: 52,
                    color: colors.onPrimary,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  context.tr('appName').toUpperCase(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.secondary,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Manufacturing ERP',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium,
                ),
                const Spacer(),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: colors.secondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
