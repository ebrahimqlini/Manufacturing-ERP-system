import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/owner_session_provider.dart';
import '../../widgets/subscription_status_card.dart';
import '../license/lease_subscription_status_screen.dart';
import 'owner_home_screen.dart';
import 'owner_local_login_screen.dart';

/// Owner-facing subscription overview.
///
/// Subscription authority now comes from the server-issued Lease, so this
/// screen no longer imports or applies signed setup/renewal packages.
class OwnerSubscriptionScreen extends StatelessWidget {
  const OwnerSubscriptionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OwnerSessionProvider>();
    final session = provider.session;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('ownerHomeSubscription'))),
      body: session == null
          ? Center(
              child: FilledButton(
                onPressed: () {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => const OwnerLocalLoginScreen(),
                    ),
                  );
                },
                child: Text(context.tr('ownerLocalLogin')),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
              children: [
                SubscriptionStatusCard(
                  state: session.state,
                  startDate: session.subscriptionStart,
                  endDate: session.subscriptionEnd,
                  lastVerifiedAt: session.lastVerifiedAt,
                  revision: session.entitlementRevision,
                  daysRemaining: session.daysRemaining,
                  clockBackwardSuspected: session.clockBackwardSuspected,
                ),
                const SizedBox(height: 14),
                Card(
                  child: ListTile(
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary
                            .withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.verified_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    title: Text(context.tr('leaseStatusTitle')),
                    subtitle: Text(context.tr('offlinePolicyNote')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const LeaseSubscriptionStatusScreen(),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr('contactAdministrator'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.tr('offlinePolicyNote'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 12),
                        Divider(
                          height: 1,
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                        const SizedBox(height: 14),
                        _contactLine(
                          context,
                          Icons.person_outline,
                          context.tr('platformAdminName'),
                        ),
                        _contactLine(context, Icons.call_outlined, '01101751490'),
                        _contactLine(
                          context,
                          Icons.email_outlined,
                          'ebrahimkalliny4321@gmail.com',
                        ),
                      ],
                    ),
                  ),
                ),
                if (session.canUseProtectedFeatures) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: () {
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => const OwnerHomeScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.factory_outlined),
                    label: Text(context.tr('localOperations')),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _contactLine(BuildContext context, IconData icon, String value) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
