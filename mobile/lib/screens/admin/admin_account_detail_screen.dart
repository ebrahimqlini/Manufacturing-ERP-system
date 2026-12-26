import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/admin_provider.dart';
import '../../services/platform_admin_service.dart';
import '../../widgets/subscription_status_card.dart';

class AdminAccountDetailScreen extends StatefulWidget {
  const AdminAccountDetailScreen({super.key, required this.accountId});

  final String accountId;

  @override
  State<AdminAccountDetailScreen> createState() =>
      _AdminAccountDetailScreenState();
}

class _AdminAccountDetailScreenState extends State<AdminAccountDetailScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final admin = context.read<AdminProvider>();
      if (admin.details?.view.account.id != widget.accountId) {
        admin.openAccount(widget.accountId);
      }
    });
  }



  /// Parses free-form "key=value" lines (one per line) into a map. Empty lines
  /// and lines without "=" are ignored. This lets the administrator embed any
  /// free-form metadata (phone number, notes, feature flags) inside the
  /// encrypted renewal package without touching the owner's business data.





  @override
  Widget build(BuildContext context) {
    final admin = context.watch<AdminProvider>();
    final semantic = context.appColors;
    final details = admin.details;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('accountDetails'))),
      body: details == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => admin.openAccount(widget.accountId),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (admin.error != null)
                    Card(
                      color: semantic.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          admin.error!,
                          style: TextStyle(color: semantic.onErrorContainer),
                        ),
                      ),
                    ),
                  _identity(details.view),
                  const SizedBox(height: 8),
                  _status(details.view),
                  const SizedBox(height: 8),
                  _provisioning(details.view),
                  const SizedBox(height: 8),
                  _history(details),
                  const SizedBox(height: 8),
                  _audit(details),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }

  Widget _identity(PlatformAccountView view) {
    final account = view.account;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              account.factoryName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text('${context.tr('factoryOwner')}: ${account.ownerName}'),
            Text('${context.tr('emailAddress')}: ${account.ownerEmail}'),
            Text(
              '${context.tr('createdAt')}: '
              '${formatDateOnly(account.createdAt)}',
            ),
            Text(
              '${context.tr('accountStatus')}: '
              '${account.isActivated ? context.tr('active') : context.tr('pending')}',
            ),
          ],
        ),
      ),
    );
  }

  Widget _status(PlatformAccountView view) {
    final period = view.period;
    if (period == null) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.error_outline, color: context.appColors.error),
          title: Text(context.tr('subscriptionNoEntitlement')),
        ),
      );
    }
    return SubscriptionStatusCard(
      state: view.state,
      startDate: period.startDate,
      endDate: period.endDate,
      lastVerifiedAt: view.account.updatedAt,
      revision: view.revision,
      daysRemaining: view.daysRemaining,
    );
  }

  Widget _provisioning(PlatformAccountView view) {
    final account = view.account;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('provisioningStatus'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              account.lastSyncAt == null
                  ? context.tr('neverSynchronized')
                  : '${context.tr('lastSuccessfulSync')}: '
                        '${formatDateOnly(account.lastSyncAt!)}',
            ),
            Text(
              context.tr('syncStatusNever'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${context.tr('entitlementRevision')}: ${view.revision}',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }


  Widget _history(PlatformAccountDetails details) {
    return Card(
      child: ExpansionTile(
        title: Text(context.tr('subscriptionHistory')),
        children: details.history
            .map(
              (period) => ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 14,
                  child: Text('${period.sequence}'),
                ),
                title: Text(
                  '${formatDateOnly(period.startDate)} → '
                  '${formatDateOnly(period.endDate)}',
                ),
                subtitle: Text(
                  '${period.reason} · ${period.createdBy} · '
                  '${context.tr('entitlementRevision')} '
                  '${period.entitlementRevision}',
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _audit(PlatformAccountDetails details) {
    return Card(
      child: ExpansionTile(
        title: Text(context.tr('auditHistory')),
        children: details.audit
            .map(
              (event) => ListTile(
                dense: true,
                leading: Icon(
                  event.result == 'SUCCESS'
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  color: event.result == 'SUCCESS'
                      ? context.appColors.success
                      : context.appColors.error,
                ),
                title: Text(_auditLabel(event.action)),
                subtitle: Text(
                  '${event.actor} · ${event.occurredAt.toLocal()}'
                  '${event.failureReason == null ? '' : ' · ${event.failureReason}'}',
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  String _auditLabel(String action) {
    switch (action) {
      case 'ACCOUNT_CREATED':
        return context.tr('auditAccountCreated');
      case 'ACCOUNT_ACTIVATED':
        return context.tr('auditAccountActivated');
      case 'ACCOUNT_SUSPENDED':
        return context.tr('auditAccountSuspended');
      case 'SUBSCRIPTION_RENEWED':
        return context.tr('auditSubscriptionRenewed');
      case 'ENTITLEMENT_ISSUED':
        return context.tr('auditEntitlementIssued');
      case 'SUBSCRIPTION_AUTO_EXPIRED':
        return context.tr('auditAutomaticExpiration');
      case 'ADMIN_UNLOCKED':
      case 'ADMIN_PROVISIONED':
        return context.tr('auditAdminUnlocked');
      default:
        return action;
    }
  }
}
