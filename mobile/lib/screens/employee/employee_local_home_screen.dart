import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../services/factory_subscription_access.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/local_authorization.dart';
import '../../services/local_identity_service.dart';
import '../login_screen.dart';
import 'employee_local_order_screen.dart';

/// Offline employee workspace: production orders and permitted actions.
///
/// All reads and writes go through [LocalBusinessRepository], which enforces
/// granular permissions and the factory boundary. A denied action is rejected
/// by the repository even if this screen's controls were bypassed.
class EmployeeLocalHomeScreen extends StatefulWidget {
  const EmployeeLocalHomeScreen({super.key});

  @override
  State<EmployeeLocalHomeScreen> createState() =>
      _EmployeeLocalHomeScreenState();
}

class _EmployeeLocalHomeScreenState extends State<EmployeeLocalHomeScreen> {
  List<Map<String, Object?>> _orders = const [];
  bool _loading = true;
  bool _locked = false;
  String? _error;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  LocalActorHolder get _holder => context.read<LocalActorHolder>();

  FactorySubscriptionAccess get _access =>
      context.read<FactorySubscriptionAccess>();

  @override
  void initState() {
    super.initState();
    _checkLock();
  }

  Future<void> _checkLock() async {
    final locked = await _access.isLockedForEmployee();
    if (!mounted) return;
    if (locked) {
      setState(() {
        _locked = true;
        _loading = false;
      });
      return;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final actor = _holder.current;
      if (actor == null) {
        throw const LocalAuthorizationException(
          'Permission denied: no signed-in account.',
          code: 'authorization_context_missing',
        );
      }
      final orders = await _repository.listProductionOrders();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = localizedError(context, error);
        _loading = false;
      });
    }
  }

  Future<void> _signOut() async {
    await context.read<LocalIdentityService>().logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const _EmployeeSignedOutScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('employeeWorkspace')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: context.tr('signOut'),
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _locked
          ? _SubscriptionLockView(onSignOut: _signOut)
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _ErrorView(message: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text(
                    context.tr('employeeWorkspaceSubtitle'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_orders.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        context.tr('noProductionOrders'),
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ..._orders.map(_orderCard),
                ],
              ),
            ),
    );
  }

  Widget _orderCard(Map<String, Object?> order) {
    final status = order['status']?.toString() ?? '';
    final line = order['production_line']?.toString() ?? '';
    final operations =
        (order['operations'] as List?)?.cast<Map<String, Object?>>() ??
        const [];
    final completed = operations
        .where(
          (operation) =>
              operation['status'] == 'COMPLETED' ||
              operation['status'] == 'SKIPPED',
        )
        .length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: const Icon(Icons.precision_manufacturing_outlined),
        title: Text(order['reference']?.toString() ?? ''),
        subtitle: Text(
          '${order['product_name'] ?? ''}\n'
          '${line.isEmpty ? '' : '${context.tr('productionLine')}: $line\n'}'
          '${context.tr('planned')}: '
          '${order['planned_quantity_decimal'] ?? ''} · '
          '${context.tr('operations')}: $completed/${operations.length}',
        ),
        isThreeLine: true,
        trailing: Chip(
          label: Text(orderStatusLabel(context, status)),
          visualDensity: VisualDensity.compact,
        ),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EmployeeLocalOrderScreen(
                orderId: order['id']! as String,
                initialOrder: order,
              ),
            ),
          );
          if (mounted) _load();
        },
      ),
    );
  }
}

class _EmployeeSignedOutScreen extends StatelessWidget {
  const _EmployeeSignedOutScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('employeeWorkspace'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 12),
              Text(context.tr('localSessionNote'), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                ),
                child: Text(context.tr('close')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubscriptionLockView extends StatelessWidget {
  const _SubscriptionLockView({required this.onSignOut});

  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 56, color: context.appColors.error),
            const SizedBox(height: 12),
            Text(
              context.tr('subscriptionLockedTitle'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('subscriptionLockedBodyEmployee'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onSignOut,
              child: Text(context.tr('signOut')),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: context.appColors.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onRetry,
              child: Text(context.tr('refresh')),
            ),
          ],
        ),
      ),
    );
  }
}
