import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/account_models.dart';
import '../../l10n/app_localizations.dart';
import '../../models/owner_models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/owner_session_provider.dart';
import '../../services/owner_service.dart';
import '../../widgets/subscription_status_card.dart';
import '../settings_screen.dart';
import 'owner_costing_screen.dart';
import 'owner_employees_screen.dart';
import 'owner_factory_profile_screen.dart';
import 'owner_inventory_screen.dart';
import 'owner_team_screen.dart';
import 'owner_backup_screen.dart';
import '../license/lease_subscription_status_screen.dart';
import 'finance_screen.dart';
import 'local_master_data_screen.dart';
import 'local_operations_screen.dart';
import 'local_purchasing_screen.dart';
import 'local_reports_screen.dart';

OwnerSessionProvider? _maybeOwnerSession(BuildContext context) {
  try {
    return Provider.of<OwnerSessionProvider>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

class OwnerHomeScreen extends StatefulWidget {
  const OwnerHomeScreen({super.key});

  @override
  State<OwnerHomeScreen> createState() => _OwnerHomeScreenState();
}

class _OwnerHomeScreenState extends State<OwnerHomeScreen>
    with WidgetsBindingObserver {
  OwnerDashboardSummary? _summary;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchDashboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshOwnerStatus();
    }
  }

  Future<void> _refreshOwnerStatus() async {
    final owner = _maybeOwnerSession(context);
    if (owner?.session == null) return;
    await owner!.refreshStatus();
    if (mounted) setState(() {});
  }

  Future<void> _fetchDashboard() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final localOwner = _maybeOwnerSession(context)?.session;
    if (localOwner != null && !localOwner.canUseProtectedFeatures) {
      // Complete lock: no dashboard fetch while expired/suspended.
      setState(() {
        _summary = null;
        _error = null;
        _isLoading = false;
      });
      return;
    }
    if (localOwner != null) {
      setState(() {
        _summary = null;
        _error = null;
        _isLoading = false;
      });
      return;
    }
    if (auth.isOfflineSession) {
      // Do not wait for a network timeout while offline; local operations stay
      // available and the remote dashboard is intentionally marked unavailable.
      setState(() {
        _summary = null;
        _error = null;
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final service = Provider.of<OwnerService>(context, listen: false);

    try {
      final summary = await service.getDashboardSummary();
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '${context.tr('error')}: $e';
        _isLoading = false;
      });
    }
  }

  /// Pull-to-refresh (Facebook/Instagram style) replaces the old top-bar
  /// circular arrow. It refreshes both the remote dashboard and, for a local
  /// owner session, the signed entitlement status.
  Future<void> _onRefresh() async {
    await _fetchDashboard();
    await _refreshOwnerStatus();
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final owner = _maybeOwnerSession(context);
    final ownerSession = owner?.session;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('appName'), style: const TextStyle(fontSize: 16)),
            Text(
              ownerSession == null
                  ? '${context.tr('roleOwner')} - ${auth.currentUser?.displayName ?? ''}'
                  : '${ownerSession.factoryName} - ${ownerSession.ownerName}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
                color:
                    Theme.of(context).appBarTheme.foregroundColor ??
                    Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
            },
          ),
        ],
      ),
      body: ownerSession != null && !ownerSession.canUseProtectedFeatures
          ? _buildSubscriptionGate(ownerSession)
          : _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _summary == null
          ? _buildLocalFallback()
          : _buildDashboardContent(),
    );
  }

  Widget _buildSubscriptionGate(OwnerSession ownerSession) {
    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
          SubscriptionStatusCard(
            state: ownerSession.state,
            startDate: ownerSession.subscriptionStart,
            endDate: ownerSession.subscriptionEnd,
            lastVerifiedAt: ownerSession.lastVerifiedAt,
            revision: ownerSession.entitlementRevision,
            daysRemaining: ownerSession.daysRemaining,
            clockBackwardSuspected: ownerSession.clockBackwardSuspected,
            onManage: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const LeaseSubscriptionStatusScreen(),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Card(
            color: context.appColors.infoContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('protectedAccessSuspended'),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: context.appColors.onInfoContainer,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('contactAdministrator'),
                    style: TextStyle(color: context.appColors.onInfoContainer),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('offlinePolicyNote'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  const SizedBox(height: 8),
                  _contactLine(
                    Icons.person_outline,
                    context.tr('platformAdminName'),
                  ),
                  _contactLine(Icons.call_outlined, '01101751490'),
                  _contactLine(
                    Icons.email_outlined,
                    'ebrahimkalliny4321@gmail.com',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalFallback() {
    final auth = Provider.of<AuthProvider>(context);
    final ownerSession = _maybeOwnerSession(context)?.session;
    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
          if (ownerSession != null) ...[
            _buildSubscriptionBar(ownerSession),
            const SizedBox(height: 10),
          ] else ...[
            Card(
              color: auth.isOfflineSession
                  ? context.appColors.warningContainer
                  : context.appColors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(
                      auth.isOfflineSession
                          ? Icons.cloud_off
                          : Icons.error_outline,
                      size: 42,
                      color: auth.isOfflineSession
                          ? context.appColors.onWarningContainer
                          : context.appColors.onErrorContainer,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _error ?? context.tr('remoteDashboardUnavailable'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: auth.isOfflineSession
                            ? context.appColors.onWarningContainer
                            : context.appColors.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _onRefresh,
                      child: Text(context.tr('refresh')),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Card(
            child: ListTile(
              leading: Icon(
                Icons.factory_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('localOperations')),
              subtitle: Text(
                '${context.tr('localProduction')} · '
                '${context.tr('localSales')} · '
                '${context.tr('localExpenses')}',
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalOperationsScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.inventory_2_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('masterData')),
              subtitle: Text(context.tr('masterDataHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalMasterDataScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.local_shipping_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('purchasing')),
              subtitle: Text(context.tr('purchasingHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalPurchasingScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.bar_chart_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('reports')),
              subtitle: Text(context.tr('reportsHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LocalReportsScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.payments_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('finance')),
              subtitle: Text(context.tr('financeHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const FinanceScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.groups_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('ownerTeam')),
              subtitle: Text(context.tr('ownerTeamSubtitle')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OwnerTeamScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.backup_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('backupRestore')),
              subtitle: Text(context.tr('backupRestoreSubtitle')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OwnerBackupScreen()),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Compact status line instead of the full subscription card: the owner
  /// sees at a glance that the subscription is active and when it ends, while
  /// every detail stays inside the subscription screen.
  Widget _buildSubscriptionBar(OwnerSession session) {
    final inGrace = session.daysRemaining < 0;
    final color = inGrace
        ? context.appColors.warning
        : context.appColors.success;
    final container = inGrace
        ? context.appColors.warningContainer
        : context.appColors.successContainer;
    final onContainer = inGrace
        ? context.appColors.onWarningContainer
        : context.appColors.onSuccessContainer;
    return Card(
      // Keep the same default margin/width as every other card in the app.
      color: container,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(
              inGrace ? Icons.hourglass_bottom : Icons.check_circle_outline,
              color: color,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${context.tr(inGrace ? 'subscriptionInGrace' : 'subscriptionActiveUntil')} '
                '${formatDateOnly(session.subscriptionEnd)}',
                style: TextStyle(
                  color: onContainer,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardContent() {
    final s = _summary!;
    final ownerSession = _maybeOwnerSession(context)?.session;

    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
          if (ownerSession != null) ...[
            _buildSubscriptionBar(ownerSession),
            const SizedBox(height: 10),
          ],
          // Commercial KPI Cards
          Row(
            children: [
              Expanded(
                child: _buildMetricCard(
                  title: context.tr('netSalesValue'),
                  value: s.netSalesValue,
                  subtitle:
                      '${context.tr('ordersTotal')}: ${s.totalSalesOrders}',
                  icon: Icons.trending_up,
                  color: context.appColors.success,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetricCard(
                  title: context.tr('netPurchasesValue'),
                  value: s.netPurchasesValue,
                  subtitle: context.tr('purchasesOverview'),
                  icon: Icons.shopping_bag_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Inventory & Low Stock
          Card(
            child: ListTile(
              leading: Icon(
                Icons.inventory_2_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('inventoryOverview')),
              subtitle: Text(
                '${context.tr('lowStockAlerts')}: ${s.lowStockCount}',
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const OwnerInventoryScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.factory_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('localOperations')),
              subtitle: Text(
                '${context.tr('localProduction')} · ${context.tr('localSales')} · '
                '${context.tr('localExpenses')}',
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalOperationsScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          Card(
            child: ListTile(
              leading: Icon(
                Icons.inventory_2_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('masterData')),
              subtitle: Text(context.tr('masterDataHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalMasterDataScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          Card(
            child: ListTile(
              leading: Icon(
                Icons.local_shipping_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('purchasing')),
              subtitle: Text(context.tr('purchasingHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalPurchasingScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          Card(
            child: ListTile(
              leading: Icon(
                Icons.bar_chart_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('reports')),
              subtitle: Text(context.tr('reportsHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LocalReportsScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.payments_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('finance')),
              subtitle: Text(context.tr('financeHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const FinanceScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          Card(
            child: ListTile(
              leading: Icon(
                Icons.groups_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('ownerTeam')),
              subtitle: Text(context.tr('ownerTeamSubtitle')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OwnerTeamScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          Card(
            child: ListTile(
              leading: Icon(
                Icons.backup_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('backupRestore')),
              subtitle: Text(context.tr('backupRestoreSubtitle')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OwnerBackupScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          // Monthly Profit & Management Result
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        context.tr('profitOverview'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _buildProfitRow(
                    context.tr('grossProfit'),
                    s.grossProfit ?? '0.00',
                  ),
                  _buildProfitRow(
                    context.tr('operatingExpenses'),
                    s.operatingExpensesTotal ?? '0.00',
                  ),
                  _buildProfitRow(
                    context.tr('monthlyResult'),
                    s.monthlyResult ?? '0.00',
                    isHighlight: true,
                  ),
                  _buildProfitRow(
                    context.tr('accumulatedLoss'),
                    s.closingAccumulatedLoss ?? '0.00',
                    isWarning: true,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    context.tr('nonAccountingNote'),
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Monthly Costing Navigation Card
          Card(
            child: ListTile(
              leading: Icon(
                Icons.calculate_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('costingOverview')),
              subtitle: Text(context.tr('costingPeriods')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OwnerCostingScreen()),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          // Factory business profile (owner-only commercial data).
          Card(
            child: ListTile(
              leading: Icon(
                Icons.factory_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('factoryProfile')),
              subtitle: Text(context.tr('factoryProfileNavHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const OwnerFactoryProfileScreen(),
                  ),
                );
              },
            ),
          ),
          // Operational employee info (no payroll data).
          Card(
            child: ListTile(
              leading: Icon(
                Icons.badge_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(context.tr('employees')),
              subtitle: Text(context.tr('employeesNavHint')),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const OwnerEmployeesScreen(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(icon, color: color, size: 20),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfitRow(
    String label,
    String value, {
    bool isHighlight = false,
    bool isWarning = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: isHighlight ? 14 : 13,
              fontWeight: isHighlight ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: isHighlight ? 14 : 13,
              fontWeight: FontWeight.bold,
              color: isWarning
                  ? context.appColors.error
                  : (isHighlight
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  Widget _contactLine(IconData icon, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
