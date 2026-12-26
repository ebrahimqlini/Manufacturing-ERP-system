import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/admin_provider.dart';
import '../../services/platform_admin_service.dart';
import '../../services/subscription_policy.dart';
import '../../widgets/subscription_status_card.dart';
import 'admin_account_detail_screen.dart';
import 'admin_create_account_screen.dart';
import 'admin_passphrase_change_screen.dart';
import 'admin_unlock_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<AdminProvider>();
    if (!admin.isUnlocked) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('platformAdministration'))),
        body: Center(
          child: FilledButton(
            onPressed: () {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const AdminUnlockScreen()),
              );
            },
            child: Text(context.tr('adminUnlock')),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('adminDashboard')),
        actions: [
          IconButton(
            tooltip: context.tr('adminPassphraseReset'),
            onPressed: admin.isLoading
                ? null
                : () async {
                    await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => const AdminPassphraseChangeScreen(),
                      ),
                    );
                  },
            icon: const Icon(Icons.lock_reset_outlined),
          ),
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: admin.isLoading ? null : admin.reload,
            icon: admin.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Theme.of(context).appBarTheme.foregroundColor ??
                          Theme.of(context).colorScheme.onSurface,
                    ),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final created = await Navigator.of(context).push<bool>(
            MaterialPageRoute(builder: (_) => const AdminCreateAccountScreen()),
          );
          if (created == true) await admin.reload();
        },
        icon: const Icon(Icons.add),
        label: Text(context.tr('newAccount')),
      ),
      body: RefreshIndicator(
        onRefresh: admin.reload,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (admin.error != null)
              Card(
                color: context.appColors.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    admin.error!,
                    style: TextStyle(color: context.appColors.onErrorContainer),
                  ),
                ),
              ),
            _summary(admin.summary),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: context.tr('searchAccounts'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchController.clear();
                    admin.setQuery('');
                  },
                ),
              ),
              onSubmitted: admin.setQuery,
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final filter in AccountFilter.values) ...[
                    ChoiceChip(
                      label: Text(_filterLabel(context, filter)),
                      selected: admin.filter == filter,
                      onSelected: (_) => admin.setFilter(filter),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (admin.accounts.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(child: Text(context.tr('noAccountsYet'))),
              )
            else
              ...admin.accounts.map((view) => _accountTile(context, view)),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }

  Widget _summary(PlatformDashboardSummary? summary) {
    if (summary == null) return const SizedBox.shrink();
    final semantic = context.appColors;
    final items = <(String, int, Color)>[
      (context.tr('totalAccounts'), summary.total, semantic.primary),
      (context.tr('activeSubscriptions'), summary.active, semantic.success),
      (context.tr('expiredSubscriptions'), summary.expired, semantic.error),
      (context.tr('suspendedAccounts'), summary.suspended, semantic.warning),
      (context.tr('pendingAccounts'), summary.pending, semantic.info),
      (
        context.tr('expiringSoonAccounts'),
        summary.expiringSoon,
        semantic.accentText,
      ),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: items
          .map(
            (item) => SizedBox(
              width: 155,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.$1,
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${item.$2}',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: item.$3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _accountTile(BuildContext context, PlatformAccountView view) {
    final semantic = context.appColors;
    final color = subscriptionStateColor(view.state, semantic);
    final containerColor = subscriptionStateContainerColor(view.state, semantic);
    final inkColor = subscriptionStateInk(view.state, semantic);
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: containerColor,
          child: Icon(subscriptionStateIcon(view.state), color: inkColor),
        ),
        title: Text(view.account.factoryName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${context.tr('factoryOwner')}: ${view.account.ownerName}'),
            Text(view.account.ownerEmail),
            Text(
              view.period == null
                  ? '-'
                  : '${formatDateOnly(view.period!.startDate)} → '
                        '${formatDateOnly(view.period!.endDate)}',
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: containerColor,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                context.tr(subscriptionStateKey(view.state)),
                style: TextStyle(
                  color: inkColor,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${context.tr('entitlementRevision')} ${view.revision}',
              style: TextStyle(
                fontSize: 10,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        onTap: () {
          context.read<AdminProvider>().openAccount(view.account.id);
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  AdminAccountDetailScreen(accountId: view.account.id),
            ),
          );
        },
      ),
    );
  }

  String _filterLabel(BuildContext context, AccountFilter filter) {
    switch (filter) {
      case AccountFilter.all:
        return context.tr('filterAll');
      case AccountFilter.active:
        return context.tr('filterActive');
      case AccountFilter.expired:
        return context.tr('filterExpired');
      case AccountFilter.suspended:
        return context.tr('filterSuspended');
      case AccountFilter.pending:
        return context.tr('filterPending');
      case AccountFilter.expiringSoon:
        return context.tr('filterExpiringSoon');
    }
  }
}
