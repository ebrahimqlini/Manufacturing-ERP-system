import 'package:flutter/widgets.dart';

import '../../services/subscription_authority.dart';
import 'lease_activation_screen.dart';
import 'lease_subscription_status_screen.dart';

/// Pure startup navigation policy for the Lease gate.
///
/// Returns the screen to show when access must be redirected, or null when the
/// existing startup flow must continue. It never grants access by itself; the
/// final protected-access decision stays in the subscription authority.
Widget? leaseGateDestinationFor(
  SubscriptionAccessDecision decision, {
  required bool leaseRequired,
}) {
  // Development fallback: no Lease configured and enforcement not required.
  if (!leaseRequired && decision.kind == SubscriptionAccessKind.noLease) {
    return null;
  }
  if (decision.isAllowed) return null;
  return decision.needsActivation
      ? const LeaseActivationScreen()
      : const LeaseSubscriptionStatusScreen();
}
