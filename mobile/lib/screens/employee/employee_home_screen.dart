import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../models/employee_models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/employee_provider.dart';
import '../../services/employee_service.dart';
import '../../services/factory_subscription_access.dart';
import '../../widgets/subscription_lock_view.dart';
import '../login_screen.dart';
import '../settings_screen.dart';
import 'counter_management_screen.dart';
import 'finished_receipt_screen.dart';
import 'material_issue_screen.dart';
import 'order_detail_screen.dart';

class EmployeeHomeScreen extends StatefulWidget {
  const EmployeeHomeScreen({super.key});

  @override
  State<EmployeeHomeScreen> createState() => _EmployeeHomeScreenState();
}

class _EmployeeHomeScreenState extends State<EmployeeHomeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _checkingLock = true;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _initialize();
  }

  /// Gate the online employee workspace before any business request is made.
  /// Missing provider (unit tests, isolated widgets) keeps the pre-lock flow.
  FactorySubscriptionAccess? _maybeAccess() {
    try {
      return Provider.of<FactorySubscriptionAccess>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _initialize() async {
    final access = _maybeAccess();
    final locked = access == null ? false : await access.isLockedForEmployee();
    if (!mounted) return;
    if (locked) {
      setState(() {
        _locked = true;
        _checkingLock = false;
      });
      return;
    }
    setState(() => _checkingLock = false);
    // Let the first frame finish before the provider notifies listeners. This
    // keeps the initial employee fetch out of the widget tree's build phase.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    Provider.of<EmployeeProvider>(context, listen: false).fetchOrders();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);

    if (_checkingLock) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_locked) {
      return RoleSubscriptionLockView(
        messageKey: 'subscriptionLockedBodyEmployee',
        onSignOut: () async {
          await auth.logout();
          if (!context.mounted) return;
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const LoginScreen()),
            (route) => false,
          );
        },
      );
    }

    final employeeProvider = Provider.of<EmployeeProvider>(context);
    final appBarForeground =
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onPrimary;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('appName'), style: const TextStyle(fontSize: 16)),
            Text(
              '${context.tr('roleEmployee')} - ${auth.currentUser?.displayName ?? ''}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
                color: appBarForeground.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.tr('refresh'),
            onPressed: () => employeeProvider.fetchOrders(),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: context.tr('settings'),
            onPressed: () {
              Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: appBarForeground,
          labelColor: appBarForeground,
          unselectedLabelColor: appBarForeground.withValues(alpha: 0.72),
          tabs: [
            Tab(
              icon: const Icon(Icons.assignment_outlined),
              text: context.tr('productionOrders'),
            ),
            Tab(
              icon: const Icon(Icons.inventory_2_outlined),
              text: context.tr('materialStock'),
            ),
            Tab(
              icon: const Icon(Icons.flash_on_outlined),
              text: context.tr('operations'),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildOrdersTab(employeeProvider),
          _buildStockTab(),
          _buildQuickActionsTab(),
        ],
      ),
    );
  }

  Widget _buildOrdersTab(EmployeeProvider provider) {
    if (provider.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (provider.errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: context.appColors.error,
              ),
              const SizedBox(height: 12),
              Text(provider.errorMessage!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh),
                label: Text(context.tr('refresh')),
                onPressed: () => provider.fetchOrders(),
              ),
            ],
          ),
        ),
      );
    }

    if (provider.orders.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.done_all,
              size: 48,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              context.tr('noData'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => provider.fetchOrders(),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: provider.orders.length,
        itemBuilder: (context, index) {
          final order = provider.orders[index];
          return Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: order.isInProgress
                    ? context.appColors.warningContainer
                    : context.appColors.infoContainer,
                child: Icon(
                  order.isInProgress
                      ? Icons.precision_manufacturing
                      : Icons.pending_actions,
                  color: order.isInProgress
                      ? context.appColors.onWarningContainer
                      : context.appColors.onInfoContainer,
                ),
              ),
              title: Text(
                '${order.orderNumber} - ${order.product}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              subtitle: Text(
                '${context.tr('productionLine')}: ${order.productionLine} | '
                '${context.tr('quantity')}: ${order.plannedQuantity} ${order.unit} | '
                '${context.tr('status')}: ${order.status}',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.arrow_forward_ios, size: 14),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OrderDetailScreen(orderId: order.id),
                  ),
                );
                if (mounted) provider.fetchOrders();
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildStockTab() {
    final employeeService = Provider.of<EmployeeService>(
      context,
      listen: false,
    );

    return FutureBuilder<EmployeeMaterialsData>(
      future: employeeService.getMaterialsData(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('${context.tr('error')}: ${snapshot.error}'),
          );
        }
        final data = snapshot.data;
        if (data == null || data.stock.isEmpty) {
          return Center(child: Text(context.tr('noData')));
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: data.stock.length,
          itemBuilder: (context, index) {
            final item = data.stock[index];
            final material = data.materials.firstWhere(
              (m) => m.id == item.materialId,
              orElse: () => RawMaterialItem(
                id: item.materialId,
                sku: '?',
                name: '?',
                baseUnitId: 0,
                baseUnit: item.baseUnit,
              ),
            );
            final location = data.locations.firstWhere(
              (l) => l.id == item.locationId,
              orElse: () => StorageLocationItem(
                id: item.locationId,
                warehouse: '?',
                code: '?',
                name: '?',
              ),
            );

            return Card(
              child: ListTile(
                leading: Icon(
                  Icons.inventory,
                  color: context.appColors.primary,
                ),
                title: Text(material.name),
                subtitle: Text(
                  '${context.tr('location')}: ${location.displayName}',
                ),
                trailing: Text(
                  '${item.quantityBase} ${item.baseUnit}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildQuickActionsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildActionCard(
          icon: Icons.output,
          title: context.tr('materialIssues'),
          subtitle: context.tr('issueMaterialsSubtitle'),
          color: context.appColors.info,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MaterialIssueScreen()),
            );
          },
        ),
        const SizedBox(height: 12),
        _buildActionCard(
          icon: Icons.input,
          title: context.tr('finishedReceipts'),
          subtitle: context.tr('finishedReceiptsSubtitle'),
          color: context.appColors.success,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const FinishedReceiptScreen()),
            );
          },
        ),
        const SizedBox(height: 12),
        _buildActionCard(
          icon: Icons.speed,
          title: context.tr('counters'),
          subtitle: context.tr('countersSubtitle'),
          color: context.appColors.warning,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const CounterManagementScreen(),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildActionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.12),
                radius: 26,
                child: Icon(icon, color: color, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios,
                size: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
