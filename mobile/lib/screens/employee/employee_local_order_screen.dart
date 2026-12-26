import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/error_text.dart';
import '../../services/factory_subscription_access.dart';
import '../../services/local_authorization.dart';
import '../../services/local_permissions.dart';

/// Offline production-order detail for employees.
///
/// Every action is a repository call with its own permission guard, so hiding
/// a button is never the security boundary.
class EmployeeLocalOrderScreen extends StatefulWidget {
  const EmployeeLocalOrderScreen({
    super.key,
    required this.orderId,
    required this.initialOrder,
  });

  final String orderId;
  final Map<String, Object?> initialOrder;

  @override
  State<EmployeeLocalOrderScreen> createState() =>
      _EmployeeLocalOrderScreenState();
}

class _EmployeeLocalOrderScreenState extends State<EmployeeLocalOrderScreen> {
  late Map<String, Object?> _order;
  Set<String> _permissions = const {};
  bool _loading = false;
  bool _locked = false;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  FactorySubscriptionAccess get _access =>
      context.read<FactorySubscriptionAccess>();

  @override
  void initState() {
    super.initState();
    _order = widget.initialOrder;
    _checkLock();
  }

  Future<void> _checkLock() async {
    final locked = await _access.isLockedForEmployee();
    if (!mounted) return;
    if (locked) {
      setState(() => _locked = true);
      return;
    }
    _load();
  }

  bool _can(String permission) =>
      _permissions.contains(LocalPermissions.ownerWildcard) ||
      _permissions.contains(permission);

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final actor = context.read<LocalActorHolder>().current;
      final permissions = actor == null
          ? <String>{}
          : await context.read<LocalAuthorizationService>().grantedPermissions(
              actor.principalId,
            );
      final orders = await _repository.listProductionOrders();
      final updated = orders.firstWhere(
        (order) => order['id'] == widget.orderId,
        orElse: () => _order,
      );
      if (!mounted) return;
      setState(() {
        _order = updated;
        _permissions = permissions;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError(error);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          localizedError(context, error),
          style: TextStyle(color: semantic.onErrorContainer),
        ),
        backgroundColor: semantic.errorContainer,
      ),
    );
  }

  void _showSuccess(String message) {
    if (!mounted) return;
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: semantic.onSuccessContainer),
        ),
        backgroundColor: semantic.successContainer,
      ),
    );
  }

  List<Map<String, Object?>> _list(String key) =>
      (_order[key] as List?)?.cast<Map<String, Object?>>() ?? const [];

  @override
  Widget build(BuildContext context) {
    if (_locked) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('employeeWorkspace'))),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 56,
                  color: context.appColors.error,
                ),
                const SizedBox(height: 12),
                Text(
                  context.tr('subscriptionLockedTitle'),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  context.tr('subscriptionLockedBodyEmployee'),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }
    final status = _order['status']?.toString() ?? '';
    final productionLine = _order['production_line']?.toString() ?? '';
    final operations = _list('operations');
    final results = _list('results');
    final receipts = _list('receipts');
    final progress = _list('progress');
    return Scaffold(
      appBar: AppBar(
        title: Text(_order['reference']?.toString() ?? ''),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _order['product_name']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${context.tr('status')}: '
                      '${orderStatusLabel(context, status)}',
                    ),
                    Text(
                      '${context.tr('planned')}: '
                      '${_order['planned_quantity_decimal'] ?? ''}',
                    ),
                    if (productionLine.isNotEmpty)
                      Text('${context.tr('productionLine')}: $productionLine'),
                    if ((_order['notes']?.toString() ?? '').isNotEmpty)
                      Text('${context.tr('notes')}: ${_order['notes']}'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (status == 'DRAFT' &&
                    _can(LocalPermissions.productionManage))
                  FilledButton.icon(
                    onPressed: _releaseOrder,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(context.tr('releaseOrder')),
                  ),
                if ((status == 'RELEASED' || status == 'IN_PROGRESS') &&
                    _can(LocalPermissions.productionManage))
                  FilledButton.icon(
                    onPressed: () => _recordResult(results),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(context.tr('recordProductionResult')),
                  ),
                if ((status == 'RELEASED' || status == 'IN_PROGRESS') &&
                    _can(LocalPermissions.productionMaterial))
                  OutlinedButton.icon(
                    onPressed: _issueMaterial,
                    icon: const Icon(Icons.outbox_outlined),
                    label: Text(context.tr('issueMaterial')),
                  ),
                if ((status == 'RELEASED' || status == 'IN_PROGRESS') &&
                    _can(LocalPermissions.productionWaste))
                  OutlinedButton.icon(
                    onPressed: _recordWaste,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(context.tr('recordWaste')),
                  ),
                if ((status == 'RELEASED' || status == 'IN_PROGRESS') &&
                    _can(LocalPermissions.productionManage))
                  OutlinedButton.icon(
                    onPressed: _completeOrder,
                    icon: const Icon(Icons.done_all),
                    label: Text(context.tr('completeProductionOrder')),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              context.tr('operations'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (operations.isEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(context.tr('noData')),
              )
            else
              ...operations.map(
                (operation) => _operationCard(operation, progress),
              ),
            const SizedBox(height: 8),
            Text(
              context.tr('productionResults'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (results.isEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(context.tr('noData')),
              )
            else
              ...results.map((result) => _resultCard(result)),
            if (receipts.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                context.tr('finishedReceipts'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              ...receipts.map(
                (receipt) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(
                    '${context.tr('quantity')}: '
                    '${receipt['quantity_decimal'] ?? ''}',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _operationCard(
    Map<String, Object?> operation,
    List<Map<String, Object?>> progress,
  ) {
    final operationId = operation['id']?.toString() ?? '';
    final done = Decimal.zero;
    final recorded = progress
        .where((row) => row['operation_id'] == operationId)
        .fold<Decimal>(
          done,
          (total, row) =>
              total +
              (Decimal.tryParse(row['quantity_decimal']?.toString() ?? '') ??
                  Decimal.zero),
        );
    final status = operation['status']?.toString() ?? '';
    final active = status == 'PENDING' || status == 'IN_PROGRESS';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: CircleAvatar(
              radius: 14,
              child: Text(operation['sequence']?.toString() ?? ''),
            ),
            title: Text(operation['operation_name']?.toString() ?? ''),
            subtitle: Text(
              '${operationStatusLabel(context, status)} · '
              '${context.tr('productionProgress')}: $recorded',
            ),
            trailing: (operation['is_optional'] == 1)
                ? Text(context.tr('optional'))
                : null,
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Wrap(
                spacing: 8,
                children: [
                  if (_can(LocalPermissions.productionProgress))
                    TextButton.icon(
                      onPressed: () => _recordProgress(operation),
                      icon: const Icon(Icons.trending_up),
                      label: Text(context.tr('recordProgress')),
                    ),
                  if (_can(LocalPermissions.productionManage))
                    TextButton.icon(
                      onPressed: () => _completeOperation(operation, false),
                      icon: const Icon(Icons.check),
                      label: Text(context.tr('completeOperation')),
                    ),
                  if (_can(LocalPermissions.productionManage) &&
                      operation['is_optional'] == 1)
                    TextButton.icon(
                      onPressed: () => _completeOperation(operation, true),
                      icon: const Icon(Icons.skip_next),
                      label: Text(context.tr('skipOperation')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _resultCard(Map<String, Object?> result) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.fact_check_outlined),
        title: Text(
          '${context.tr('good')}: ${result['good_quantity_decimal']} · '
          '${context.tr('scrap')}: ${result['scrap_quantity_decimal']}',
        ),
        subtitle: Text(
          '${context.tr('postedAt')}: ${result['posted_at'] ?? ''}',
        ),
        trailing: _can(LocalPermissions.finishedGoodsReceive)
            ? IconButton(
                tooltip: context.tr('receiveProduction'),
                icon: const Icon(Icons.move_to_inbox_outlined),
                onPressed: () => _receiveFinishedGoods(result),
              )
            : null,
      ),
    );
  }

  Future<void> _releaseOrder() async {
    try {
      await _repository.releaseProductionOrder(widget.orderId);
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _completeOrder() async {
    try {
      await _repository.completeProductionOrder(widget.orderId);
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _completeOperation(
    Map<String, Object?> operation,
    bool skip,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr(skip ? 'skipOperation' : 'completeOperation')),
        content: Text(operation['operation_name']?.toString() ?? ''),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _repository.completeProductionOperation(
        orderId: widget.orderId,
        operationId: operation['id']! as String,
        skip: skip,
      );
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _recordProgress(Map<String, Object?> operation) async {
    final quantity = TextEditingController();
    final notes = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('recordProgress')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(operation['operation_name']?.toString() ?? ''),
            const SizedBox(height: 12),
            TextField(
              controller: quantity,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: context.tr('quantity')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: notes,
              decoration: InputDecoration(labelText: context.tr('notes')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (result != true) return;
    final parsed = _decimal(quantity.text);
    if (parsed == null) {
      if (!mounted) return;
      _showError(context.tr('positiveNumberRequired'));
      return;
    }
    try {
      await _repository.recordProductionProgress(
        orderId: widget.orderId,
        operationId: operation['id']! as String,
        quantity: parsed,
        occurredAt: DateTime.now(),
        notes: notes.text.trim(),
      );
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _recordResult(List<Map<String, Object?>> results) async {
    final good = TextEditingController();
    final scrap = TextEditingController(text: '0');
    final notes = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('recordProductionResult')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: good,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: context.tr('goodQuantity'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: scrap,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: context.tr('scrapQuantity'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notes,
                decoration: InputDecoration(labelText: context.tr('notes')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final goodQuantity = _decimal(good.text);
    final scrapQuantity = _decimal(scrap.text, allowZero: true);
    if (goodQuantity == null || scrapQuantity == null) {
      if (!mounted) return;
      _showError(context.tr('positiveNumberRequired'));
      return;
    }
    try {
      await _repository.recordProductionResult(
        orderId: widget.orderId,
        goodQuantity: goodQuantity,
        scrapQuantity: scrapQuantity,
        occurredAt: DateTime.now(),
        notes: notes.text.trim(),
      );
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _issueMaterial() async {
    final products = await _loadProducts();
    if (products == null || !mounted) return;
    if (products.isEmpty) {
      _showError(context.tr('noData'));
      return;
    }
    String? productId = products.first.id;
    final quantity = TextEditingController();
    final notes = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('issueMaterial')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: productId,
                decoration: InputDecoration(
                  labelText: context.tr('selectMaterial'),
                ),
                items: products
                    .map(
                      (product) => DropdownMenuItem(
                        value: product.id,
                        child: Text(product.name),
                      ),
                    )
                    .toList(),
                onChanged: (value) => productId = value,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: quantity,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: context.tr('quantity')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notes,
                decoration: InputDecoration(labelText: context.tr('notes')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final parsed = _decimal(quantity.text);
    if (parsed == null || productId == null) {
      if (!mounted) return;
      _showError(context.tr('positiveNumberRequired'));
      return;
    }
    try {
      await _repository.issueProductionMaterial(
        orderId: widget.orderId,
        productId: productId!,
        quantity: parsed,
        occurredAt: DateTime.now(),
        notes: notes.text.trim(),
      );
      if (!mounted) return;
      _showSuccess(context.tr('materialIssueSuccess'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _receiveFinishedGoods(Map<String, Object?> result) async {
    final locations = await _loadLocations();
    if (locations == null || !mounted) return;
    if (locations.isEmpty) {
      _showError(context.tr('noLocationsAvailable'));
      return;
    }
    final quantity = TextEditingController(
      text: result['good_quantity_decimal']?.toString() ?? '',
    );
    String? locationId = locations.first['id']?.toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('receiveProduction')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: quantity,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: context.tr('quantity')),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: locationId,
                decoration: InputDecoration(
                  labelText: context.tr('selectLocation'),
                ),
                items: locations
                    .map(
                      (location) => DropdownMenuItem(
                        value: location['id']?.toString(),
                        child: Text(location['name']! as String),
                      ),
                    )
                    .toList(),
                onChanged: (value) => locationId = value,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final parsed = _decimal(quantity.text);
    if (parsed == null || locationId == null) {
      if (!mounted) return;
      _showError(context.tr('requiredField'));
      return;
    }
    try {
      await _repository.receiveFinishedGoods(
        productionResultId: result['id']! as String,
        quantity: parsed,
        destinationLocationId: locationId!,
      );
      if (!mounted) return;
      _showSuccess(context.tr('saved'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _recordWaste() async {
    final products = await _loadProducts();
    if (products == null || !mounted) return;
    if (products.isEmpty) {
      _showError(context.tr('noData'));
      return;
    }
    String? materialId = products.first.id;
    final quantity = TextEditingController();
    final expected = TextEditingController();
    final actual = TextEditingController();
    final target = TextEditingController();
    final roll = TextEditingController();
    var qualifies = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(context.tr('recordWaste')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: materialId,
                  decoration: InputDecoration(
                    labelText: context.tr('selectMaterial'),
                  ),
                  items: products
                      .map(
                        (product) => DropdownMenuItem(
                          value: product.id,
                          child: Text(product.name),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => materialId = value,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: quantity,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('wasteQuantity'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: expected,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('wasteExpectedCount'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: actual,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('wasteActualCount'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: target,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('wasteTargetPercent'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: roll,
                  decoration: InputDecoration(
                    labelText: context.tr('wasteRollReference'),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: qualifies,
                  title: Text(context.tr('wasteQualifies')),
                  subtitle: Text(context.tr('wasteQualifiesHint')),
                  onChanged: (value) => setDialogState(() => qualifies = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final wasteQuantity = _decimal(quantity.text);
    final expectedCount = _optionalDecimal(expected.text);
    final actualCount = _optionalDecimal(actual.text);
    final targetPercent = _optionalDecimal(target.text);
    if (wasteQuantity == null || materialId == null) {
      if (!mounted) return;
      _showError(context.tr('positiveNumberRequired'));
      return;
    }
    if ((expectedCount != null && actualCount == null) ||
        (expectedCount == null && actualCount != null)) {
      if (!mounted) return;
      _showError(context.tr('requiredField'));
      return;
    }
    try {
      await _repository.recordProductionMaterialWaste(
        orderId: widget.orderId,
        materialId: materialId!,
        quantity: wasteQuantity,
        occurredAt: DateTime.now(),
        expectedCount: expectedCount,
        actualCount: actualCount,
        targetPercent: targetPercent,
        qualifiesForProfit: qualifies,
        rollReference: roll.text.trim(),
      );
      if (!mounted) return;
      _showSuccess(context.tr('wasteRecorded'));
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<List<LocalProduct>?> _loadProducts() async {
    try {
      return await _repository.listProducts();
    } catch (error) {
      _showError(error);
      return null;
    }
  }

  Future<List<Map<String, Object?>>?> _loadLocations() async {
    try {
      return await _repository.listActiveLocations();
    } catch (error) {
      _showError(error);
      return null;
    }
  }

  Decimal? _decimal(String value, {bool allowZero = false}) {
    final parsed = Decimal.tryParse(value.trim());
    if (parsed == null || parsed < Decimal.zero) return null;
    if (!allowZero && parsed == Decimal.zero) return null;
    return parsed;
  }

  Decimal? _optionalDecimal(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return Decimal.tryParse(trimmed);
  }
}
