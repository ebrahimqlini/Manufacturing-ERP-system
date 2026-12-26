import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';

class LocalOperationsScreen extends StatefulWidget {
  const LocalOperationsScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<LocalOperationsScreen> createState() => _LocalOperationsScreenState();
}

/// Maps known repository rule violations to friendly localized messages.
String _localErrorText(Object error, String Function(String key) translate) {
  final message = error.toString();
  const knownErrors = <String, String>{
    'Progress exceeds the quantity completed by the preceding operation.':
        'progressExceedsCapacity',
    'Record a positive quantity before completing the operation.':
        'completeNeedsProgress',
    'Earlier operations must be completed or skipped first.':
        'earlierOperationsFirst',
    'Complete or skip earlier operations before recording progress.':
        'earlierOperationsFirst',
    'Only an optional operation with no progress can be skipped.':
        'skipOptionalOnly',
    'This operation has already been completed or skipped.':
        'operationAlreadyClosed',
    'This operation no longer accepts progress entries.':
        'operationAlreadyClosed',
    'Recorded waste cannot exceed the material issued to this order.':
        'wasteCannotExceedIssued',
    'Good and scrap production exceeds the order quantity.':
        'resultExceedsOrder',
    'A production order requires a saved production result before completion.':
        'completeNeedsResult',
    'Receive all good production before completing the order.':
        'receiveAllBeforeComplete',
    'Complete or skip every production operation before closing the order.':
        'completeAllOperations',
    'No valid last purchase cost exists for this material':
        'needPricedPurchase',
    'The same component cannot be added twice to one production order.':
        'componentDuplicate',
    'The production due date cannot be earlier than the scheduled start.':
        'productionDueBeforeStart',
    'Enter the approved production operations': 'productionOperationRequired',
    'Production operation names cannot be empty.':
        'productionOperationRequired',
    'Select an active product for production.': 'inactiveProductForProduction',
    'Select active raw materials for the components.':
        'inactiveComponentMaterial',
    'A production order already uses this reference.': 'duplicateReference',
    'An expense already uses this reference in the month.':
        'duplicateExpenseReference',
    'Insufficient stock for product': 'insufficientStock',
    'Invalid decimal:': 'invalidValue',
  };
  for (final entry in knownErrors.entries) {
    if (message.contains(entry.key)) return translate(entry.value);
  }
  return message
      .replaceFirst('Bad state: ', '')
      .replaceFirst('StateError: ', '');
}

class _LocalOperationsScreenState extends State<LocalOperationsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    )..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('localOperations')),
        bottom: TabBar(
          controller: _controller,
          isScrollable: true,
          tabs: [
            Tab(text: context.tr('localProduction')),
            Tab(text: context.tr('localSales')),
            Tab(text: context.tr('localExpenses')),
          ],
        ),
      ),
      body: switch (_controller.index) {
        0 => const _ProductionTab(),
        1 => const _SalesTab(),
        _ => const _ExpensesTab(),
      },
    );
  }
}

class _ProductionTab extends StatefulWidget {
  const _ProductionTab();

  @override
  State<_ProductionTab> createState() => _ProductionTabState();
}

class _ProductionTabState extends State<_ProductionTab> {
  List<Map<String, Object?>> _orders = [];
  List<LocalProduct> _products = [];
  List<LocalUnit> _units = [];
  List<Map<String, Object?>> _locations = [];
  // Keep an order open across refreshes/actions until it is fully closed.
  final Set<String> _pinnedOrders = <String>{};
  bool _loading = true;
  bool _busy = false;
  String? _error;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  /// Exactly the names added in Setup → Raw materials. Finished products,
  /// including legacy ones that still carry a yield, are never raw materials.
  List<LocalProduct> get _rawMaterials =>
      _products.where((product) => product.isRaw).toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await _repository.listProductionOrders();
      final products = await _repository.listProducts();
      final units = await _repository.listUnits();
      final locations = await _repository.listActiveLocations();
      if (!mounted) return;
      // Drop pins for orders that have finished; keep the rest open.
      _pinnedOrders.retainWhere(
        (id) => orders.any(
          (order) =>
              order['id'] == id &&
              order['status'] != 'COMPLETED' &&
              order['status'] != 'CANCELLED',
        ),
      );
      setState(() {
        _orders = orders;
        // Keep inactive products too: the component picker labels them so the
        // owner can see why a material such as fiber is not usable yet.
        _products = products;
        _units = units;
        _locations = locations;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _message(context.tr('saved'));
      await _load();
    } catch (error) {
      if (mounted) {
        _message(
          _localErrorText(error, (key) => context.tr(key)),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message, {bool isError = false}) {
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: isError
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: isError
            ? semantic.errorContainer
            : semantic.successContainer,
      ),
    );
  }

  Future<void> _createOrder() async {
    final hasFinished = _products.any((product) => !product.isRaw);
    if (!hasFinished || _rawMaterials.isEmpty || _locations.isEmpty) {
      _message(
        context.tr(
          !hasFinished
              ? 'noProductsAvailable'
              : _rawMaterials.isEmpty
              ? 'noRawMaterials'
              : 'noLocationsAvailable',
        ),
        isError: true,
      );
      return;
    }
    // The production reference is generated automatically and kept in the
    // database only; it is not shown or asked for on any screen.
    final generatedReference = _nextProductionReference();
    final quantity = TextEditingController();
    final productionLine = TextEditingController();
    final notes = TextEditingController();
    final controllers = <TextEditingController>[
      quantity,
      productionLine,
      notes,
    ];
    final components = <_ProductionComponentDraft>[];
    final operations = <_ProductionOperationDraft>[_ProductionOperationDraft()];
    controllers.add(operations.first.name);
    String? productId;
    String? locationId;
    DateTime? scheduledStart = DateTime.now();
    DateTime? dueAt;
    String? formError;
    final formKey = GlobalKey<FormState>();
    // A single controller keeps the scroll position when setDialogState adds a
    // component or an operation, so the form never jumps back a step.
    final dialogScrollController = ScrollController();

    final draft = await showDialog<Map<String, Object?>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: controllers,
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            Widget sectionTitle(IconData icon, String key) => Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 8),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr(key),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            );

            Widget hint(String key) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                context.tr(key),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            );

            Widget dateField(
              String labelKey,
              DateTime? value,
              ValueChanged<DateTime> onPicked,
            ) {
              return InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: value ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (picked == null) return;
                  setDialogState(() => onPicked(picked));
                },
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: context.tr(labelKey),
                    suffixIcon: const Icon(Icons.event_outlined),
                  ),
                  child: Text(
                    value == null ? context.tr('notSet') : _formatDate(value),
                  ),
                ),
              );
            }

            Widget componentRow(int index) {
              final component = components[index];
              final material = component.productId == null
                  ? null
                  : _products
                        .where((item) => item.id == component.productId)
                        .firstOrNull;
              final parsedPerUnit = _tryParseDecimal(
                component.quantityPerUnit.text,
              );
              final planned = _tryParseDecimal(quantity.text);
              final total = parsedPerUnit == null || planned == null
                  ? null
                  : parsedPerUnit * planned;
              // Each material gets a full-width row: the label and helper text
              // must stay readable inside the narrow production dialog.
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: component.productId,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: context.tr('componentMaterial'),
                            ),
                            items: [
                              for (final item in _rawMaterials)
                                DropdownMenuItem(
                                  value: item.id,
                                  enabled: item.active,
                                  child: Text(
                                    '${item.name} · ${_unitNameFor(item.id)}'
                                    '${item.yieldOutput == null ? '' : ' · ${context.tr('rawMaterialAnnotation')}'}'
                                    '${item.active ? '' : ' · ${context.tr('inactiveProductSuffix')}'}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) => setDialogState(() {
                              component.productId = value;
                              final selected = _products
                                  .where((item) => item.id == value)
                                  .firstOrNull;
                              final yieldRate = selected?.yieldOutput;
                              if (yieldRate != null &&
                                  yieldRate > Decimal.zero) {
                                component.quantityPerUnit.text = _scaleDiv(
                                  Decimal.one,
                                  yieldRate,
                                ).toString();
                              }
                            }),
                            validator: (value) => value == null
                                ? context.tr('requiredField')
                                : null,
                          ),
                        ),
                        IconButton(
                          tooltip: context.tr('remove'),
                          onPressed: () =>
                              setDialogState(() => components.removeAt(index)),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextFormField(
                      controller: component.quantityPerUnit,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr('quantityPerUnit'),
                        suffixText: material == null
                            ? null
                            : _unitNameFor(material.id),
                        helperText: total == null
                            ? null
                            : '${context.tr('totalRequired')}: $total',
                        helperMaxLines: 2,
                      ),
                      onChanged: (_) => setDialogState(() {}),
                      validator: (value) {
                        final parsed = _tryParseDecimal(value ?? '');
                        return parsed == null || parsed <= Decimal.zero
                            ? context.tr('positiveNumber')
                            : null;
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        context.tr('quantityPerCartonHint'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            Widget operationRow(int index) {
              final operation = operations[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: operation.name,
                        decoration: InputDecoration(
                          labelText:
                              '${context.tr('operationName')} ${index + 1}',
                        ),
                        validator: (value) => (value ?? '').trim().isEmpty
                            ? context.tr('requiredField')
                            : null,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Column(
                      children: [
                        Checkbox(
                          value: operation.optional,
                          onChanged: (value) => setDialogState(
                            () => operation.optional = value ?? false,
                          ),
                        ),
                        Text(
                          context.tr('optional'),
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: context.tr('remove'),
                      onPressed: () =>
                          setDialogState(() => operations.removeAt(index)),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              );
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(context.tr('createProductionOrder')),
              content: SizedBox(
                width: 520,
                child: Theme(
                  data: Theme.of(context).copyWith(
                    inputDecorationTheme: InputDecorationTheme(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      isDense: true,
                    ),
                  ),
                  child: Form(
                    key: formKey,
                    child: SingleChildScrollView(
                      controller: dialogScrollController,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (formError != null) ...[
                            Text(
                              formError!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          sectionTitle(
                            Icons.receipt_long,
                            'productionDetailsSection',
                          ),
                          DropdownButtonFormField<String>(
                            value: productId,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: context.tr('selectProduct'),
                            ),
                            items: [
                              // Every finished product the owner added is
                              // selectable, even when it has a production yield.
                              // Only raw materials stay in the component list.
                              for (final item in _products)
                                if (!item.isRaw)
                                  DropdownMenuItem(
                                    value: item.id,
                                    child: Text(item.name),
                                  ),
                            ],
                            onChanged: (value) =>
                                setDialogState(() => productId = value),
                            validator: (value) => value == null
                                ? context.tr('requiredField')
                                : null,
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: quantity,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: _plannedQuantityLabel(productId),
                            ),
                            validator: _positiveValidator(context),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: productionLine,
                            decoration: InputDecoration(
                              labelText: context.tr('productionLine'),
                              helperText: context.tr('productionLineHint'),
                              helperMaxLines: 2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: dateField(
                                  'scheduledStart',
                                  scheduledStart,
                                  (value) => scheduledStart = value,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: dateField(
                                  'dueDate',
                                  dueAt,
                                  (value) => dueAt = value,
                                ),
                              ),
                            ],
                          ),
                          sectionTitle(
                            Icons.inventory_2_outlined,
                            'productionComponentsSection',
                          ),
                          hint('productionComponentsHint'),
                          for (
                            var index = 0;
                            index < components.length;
                            index++
                          )
                            componentRow(index),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: () => setDialogState(() {
                                final component = _ProductionComponentDraft();
                                controllers.add(component.quantityPerUnit);
                                components.add(component);
                              }),
                              icon: const Icon(Icons.add),
                              label: Text(context.tr('addComponent')),
                            ),
                          ),
                          sectionTitle(
                            Icons.account_tree_outlined,
                            'productionRoutingSection',
                          ),
                          hint('productionRoutingHint'),
                          for (
                            var index = 0;
                            index < operations.length;
                            index++
                          )
                            operationRow(index),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: () => setDialogState(() {
                                final operation = _ProductionOperationDraft();
                                controllers.add(operation.name);
                                operations.add(operation);
                              }),
                              icon: const Icon(Icons.add),
                              label: Text(context.tr('addOperation')),
                            ),
                          ),
                          sectionTitle(
                            Icons.warehouse_outlined,
                            'productionStorageSection',
                          ),
                          DropdownButtonFormField<String>(
                            value: locationId,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: context.tr('productionSourceLocation'),
                              helperText: context.tr(
                                'productionSourceLocationHint',
                              ),
                              helperMaxLines: 1,
                            ),
                            items: _locations
                                .map(
                                  (item) => DropdownMenuItem(
                                    value: item['id']! as String,
                                    child: Text(
                                      '${item['warehouse_name']} - ${item['name']}',
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(fontSize: 13),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setDialogState(() => locationId = value),
                            validator: (value) => value == null
                                ? context.tr('requiredField')
                                : null,
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: notes,
                            decoration: InputDecoration(
                              labelText: context.tr('notes'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(context.tr('cancel')),
                ),
                FilledButton(
                  onPressed: () {
                    setDialogState(() => formError = null);
                    if (!formKey.currentState!.validate()) return;
                    if (operations.isEmpty) {
                      setDialogState(
                        () => formError = context.tr(
                          'productionOperationRequired',
                        ),
                      );
                      return;
                    }
                    if (scheduledStart != null &&
                        dueAt != null &&
                        dueAt!.isBefore(scheduledStart!)) {
                      setDialogState(
                        () =>
                            formError = context.tr('productionDueBeforeStart'),
                      );
                      return;
                    }
                    final selectedIds = <String>{};
                    for (final component in components) {
                      if (!selectedIds.add(component.productId!)) {
                        setDialogState(
                          () => formError = context.tr('componentDuplicate'),
                        );
                        return;
                      }
                    }
                    Navigator.pop(dialogContext, {
                      'reference': generatedReference,
                      'productId': productId!,
                      'locationId': locationId!,
                      'quantity': quantity.text.trim(),
                      'components': [
                        for (final component in components)
                          LocalProductionComponentSpec(
                            productId: component.productId!,
                            quantityPerUnit: _tryParseDecimal(
                              component.quantityPerUnit.text,
                            )!,
                          ),
                      ],
                      'operations': [
                        for (final operation in operations)
                          LocalProductionOperationSpec(
                            name: operation.name.text.trim(),
                            optional: operation.optional,
                          ),
                      ],
                      'scheduledStartAt': scheduledStart,
                      'dueAt': dueAt,
                      'productionLine': productionLine.text.trim(),
                      'notes': notes.text.trim(),
                    });
                  },
                  child: Text(context.tr('save')),
                ),
              ],
            );
          },
        ),
      ),
    );
    dialogScrollController.dispose();
    if (draft == null || !mounted) return;
    await _run(() async {
      await _repository.createProductionOrder(
        reference: draft['reference']! as String,
        productId: draft['productId']! as String,
        sourceLocationId: draft['locationId']! as String,
        plannedQuantity: _parseDecimal(draft['quantity']! as String),
        operations: draft['operations']! as List<LocalProductionOperationSpec>,
        components: draft['components']! as List<LocalProductionComponentSpec>,
        scheduledStartAt: draft['scheduledStartAt'] as DateTime?,
        dueAt: draft['dueAt'] as DateTime?,
        productionLine: draft['productionLine']! as String,
        notes: draft['notes']! as String,
      );
    });
  }

  Future<String?> _askText({
    required String title,
    required String label,
    bool requiredValue = true,
    bool numeric = false,
    String? suffixText,
  }) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [controller],
        child: AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: numeric
                ? const TextInputType.numberWithOptions(decimal: true)
                : TextInputType.text,
            decoration: InputDecoration(
              labelText: label,
              suffixText: suffixText,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (requiredValue && controller.text.trim().isEmpty) return;
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
    return value;
  }

  Future<void> _recordProgress(
    Map<String, Object?> order,
    Map<String, Object?> operation,
  ) async {
    final quantity = await _askText(
      title: context.tr('recordProgress'),
      label: context.tr('progressQuantity'),
      numeric: true,
      suffixText: _unitNameFor(order['product_id']! as String),
    );
    if (quantity == null || !mounted) return;
    await _run(() async {
      await _repository.recordProductionProgress(
        orderId: order['id']! as String,
        operationId: operation['id']! as String,
        quantity: _parseDecimal(quantity),
        occurredAt: DateTime.now(),
      );
    });
  }

  Future<void> _recordResult(Map<String, Object?> order) async {
    final good = TextEditingController();
    final scrap = TextEditingController(text: '0');
    final key = GlobalKey<FormState>();
    final values = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [good, scrap],
        child: AlertDialog(
          title: Text(context.tr('recordProductionResult')),
          content: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: good,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('goodQuantity'),
                    suffixText: _unitNameFor(order['product_id']! as String),
                  ),
                  validator: _nonNegativeValidator(context),
                ),
                TextFormField(
                  controller: scrap,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: context.tr('scrapQuantity'),
                    suffixText: _unitNameFor(order['product_id']! as String),
                  ),
                  validator: _nonNegativeValidator(context),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) {
                  Navigator.pop(dialogContext, (good.text, scrap.text));
                }
              },
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
    if (values == null || !mounted) return;
    await _run(() async {
      await _repository.recordProductionResult(
        orderId: order['id']! as String,
        goodQuantity: _parseDecimal(values.$1),
        scrapQuantity: _parseDecimal(values.$2),
        occurredAt: DateTime.now(),
      );
    });
  }

  Future<void> _receiveResult(
    Map<String, Object?> order,
    Map<String, Object?> result,
  ) async {
    if (_locations.isEmpty) {
      _message(context.tr('noLocationsAvailable'), isError: true);
      return;
    }
    final quantity = TextEditingController();
    String? locationId;
    final formKey = GlobalKey<FormState>();
    final draft = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [quantity],
        // reference is generated in the repository and kept in the database.
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(context.tr('receiveProduction')),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('quantity'),
                      suffixText: _unitNameFor(order['product_id']! as String),
                    ),
                    validator: _positiveValidator(context),
                  ),
                  DropdownButtonFormField<String>(
                    value: locationId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: context.tr('destinationLocation'),
                    ),
                    items: _locations
                        .map(
                          (item) => DropdownMenuItem(
                            value: item['id']! as String,
                            child: Text(
                              '${item['warehouse_name']} - ${item['name']}',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontSize: 13),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => locationId = value),
                    validator: (value) =>
                        value == null ? context.tr('requiredField') : null,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  Navigator.pop(dialogContext, (
                    quantity.text.trim(),
                    locationId!,
                  ));
                },
                child: Text(context.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (draft == null || !mounted) return;
    await _run(() async {
      await _repository.receiveFinishedGoods(
        productionResultId: result['id']! as String,
        quantity: _parseDecimal(draft.$1),
        destinationLocationId: draft.$2,
      );
    });
  }

  /// Keeps the unit next to the quantity label, so the owner knows whether the
  /// number means cartons, kilos, or another base unit before typing it.
  String _plannedQuantityLabel(String? productId) {
    final base = context.tr('plannedQuantity');
    if (productId == null) return base;
    final unit = _unitNameFor(productId);
    if (unit.isEmpty) return base;
    return context.l10n.locale.languageCode == 'ar'
        ? '$base (بال$unit)'
        : '$base (in $unit)';
  }

  String _unitNameFor(String productId) {
    final product = _products.where((item) => item.id == productId).firstOrNull;
    if (product == null) return '';
    for (final unit in _units) {
      if (unit.id == product.baseUnitId) return unit.name;
    }
    return '';
  }

  /// Step numbers follow the workflow, and the page direction decides which
  /// side the first step appears on: right in Arabic, left in English.
  String _productionStepLabel(BuildContext context, int step) {
    const arabicDigits = ['١', '٢', '٣', '٤'];
    return context.l10n.locale.languageCode == 'ar'
        ? '${arabicDigits[step - 1]}.'
        : '$step.';
  }

  String _formatDate(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _formatDateValue(Object? raw) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse('$raw');
    if (parsed == null) return '$raw';
    return _formatDate(parsed.toLocal());
  }

  String _nextProductionReference() {
    final used = _orders
        .map((order) => '${order['reference']}')
        .map((reference) => reference.toUpperCase())
        .toSet();
    final pattern = RegExp(r'^PRO-(\d+)$');
    var next = 1;
    for (final reference in used) {
      final match = pattern.firstMatch(reference);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = 'PRO-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = 'PRO-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  String _productionStatusLabel(String status) {
    return switch (status) {
      'DRAFT' => context.tr('productionStatusDraft'),
      'RELEASED' => context.tr('productionStatusReleased'),
      'IN_PROGRESS' => context.tr('productionStatusInProgress'),
      'COMPLETED' => context.tr('productionStatusCompleted'),
      'CANCELLED' => context.tr('productionStatusCancelled'),
      _ => status,
    };
  }

  String _operationStatusLabel(String status) {
    return switch (status) {
      'PENDING' => context.tr('operationStatusPending'),
      'IN_PROGRESS' => context.tr('operationStatusInProgress'),
      'COMPLETED' => context.tr('operationStatusCompleted'),
      'SKIPPED' => context.tr('operationStatusSkipped'),
      _ => status,
    };
  }

  /// Only the raw materials registered in Settings → Master data may be
  /// issued. Legacy finished goods with a yield are never candidates here.
  List<LocalProduct> get _rawCandidates => _rawMaterials;

  /// Decimal-safe division mirroring the repository's `_divide` scale so
  /// fractions like 30/250 display as 0.12 instead of a Rational string.
  Decimal _scaleDiv(Decimal numerator, Decimal denominator) =>
      (numerator / denominator).toDecimal(scaleOnInfinitePrecision: 6);

  Future<void> _issueMaterials(Map<String, Object?> order) async {
    final orderId = order['id']! as String;
    final issued = await _repository.productionOrderIssuedQuantities(orderId);
    final balances = await _repository.inventoryBalances();
    if (!mounted) return;
    final orderComponents = (order['components'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>();
    final componentById = <String, Map<String, Object?>>{
      for (final component in orderComponents)
        '${component['product_id']}': component,
    };
    // Planned components come first; other materials remain available for
    // manual issue when the order has no bill of materials.
    final candidates = <LocalProduct>[
      for (final product in _products)
        if (componentById.containsKey(product.id)) product,
      for (final product in _rawCandidates)
        if (!componentById.containsKey(product.id)) product,
    ];
    if (candidates.isEmpty) {
      _message(context.tr('noRawMaterials'), isError: true);
      return;
    }
    final planned = Decimal.parse('${order['planned_quantity_decimal']}');
    final output = TextEditingController();
    final quantity = TextEditingController();

    Decimal? componentRequired(LocalProduct product) {
      final component = componentById[product.id];
      if (component == null) return null;
      return Decimal.parse('${component['required_quantity_decimal']}');
    }

    Decimal? componentRemaining(LocalProduct product) {
      final required = componentRequired(product);
      if (required == null) return null;
      final remaining = required - (issued[product.id] ?? Decimal.zero);
      return remaining > Decimal.zero ? remaining : Decimal.zero;
    }

    var material = candidates.firstWhere(
      (item) {
        final remaining = componentRemaining(item);
        return remaining != null && remaining > Decimal.zero;
      },
      orElse: () => candidates.firstWhere(
        (item) => item.yieldOutput != null,
        orElse: () => candidates.first,
      ),
    );
    final formKey = GlobalKey<FormState>();

    String? suggestion() {
      final remaining = componentRemaining(material);
      if (remaining != null) return remaining.toString();
      final yieldRate = material.yieldOutput;
      if (yieldRate == null || yieldRate <= Decimal.zero) return null;
      final issuedEquivalent =
          (issued[material.id] ?? Decimal.zero) * yieldRate;
      var planRemaining = planned - issuedEquivalent;
      if (planRemaining < Decimal.zero) planRemaining = Decimal.zero;
      return _scaleDiv(planRemaining, yieldRate).toString();
    }

    String helperText(LocalProduct product, String unit) {
      final required = componentRequired(product);
      final remaining = componentRemaining(product);
      if (required == null || remaining == null) {
        return context.tr('issueYieldMissing');
      }
      final issuedQuantity = issued[product.id] ?? Decimal.zero;
      final sourceId = order['source_location_id']! as String;
      final available = balances
          .where(
            (balance) =>
                balance.productId == product.id &&
                balance.locationId == sourceId,
          )
          .fold<Decimal>(Decimal.zero, (sum, balance) => sum + balance.balance);
      return '${context.tr('requiredQuantity')}: $required $unit · '
          '${context.tr('issuedQuantity')}: $issuedQuantity $unit · '
          '${context.tr('remainingToIssue')}: $remaining $unit · '
          '${context.tr('availableInSourceLocation')}: $available $unit';
    }

    final draft = await showDialog<(String, Decimal)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [output, quantity],
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            final unit = _unitNameFor(material.id);
            final isPlanned = componentById.containsKey(material.id);
            if (quantity.text.isEmpty) {
              final suggested = suggestion();
              if (suggested != null) quantity.text = suggested;
            }
            return AlertDialog(
              title: Text(context.tr('issueMaterials')),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: material.id,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.tr('componentMaterial'),
                      ),
                      items: [
                        for (final candidate in candidates)
                          DropdownMenuItem(
                            value: candidate.id,
                            child: Text(
                              componentById[candidate.id] == null
                                  ? candidate.yieldOutput == null
                                        ? candidate.name
                                        : '${candidate.name} · '
                                              '${context.tr('yieldAnnotation')} '
                                              '${candidate.yieldOutput}'
                                  : '${candidate.name} · '
                                        '${context.tr('remainingToIssue')}: '
                                        '${componentRemaining(candidate)} '
                                        '${_unitNameFor(candidate.id)}',
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() {
                          material = candidates
                              .where((item) => item.id == value)
                              .first;
                          output.clear();
                          quantity.clear();
                          final nextSuggestion = suggestion();
                          if (nextSuggestion != null) {
                            quantity.text = nextSuggestion;
                          }
                        });
                      },
                    ),
                    if (!isPlanned)
                      TextFormField(
                        controller: output,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: context.tr('issueMaterialOutput'),
                          suffixText: _unitNameFor(
                            order['product_id']! as String,
                          ),
                          helperText: context.tr('issueYieldMissing'),
                          helperMaxLines: 3,
                        ),
                        onChanged: (value) {
                          final parsed = Decimal.tryParse(value);
                          final yieldRate = material.yieldOutput;
                          if (parsed == null ||
                              yieldRate == null ||
                              yieldRate <= Decimal.zero) {
                            return;
                          }
                          setDialogState(
                            () => quantity.text = _scaleDiv(
                              parsed,
                              yieldRate,
                            ).toString(),
                          );
                        },
                      ),
                    TextFormField(
                      controller: quantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr('issueMaterialQuantity'),
                        suffixText: unit,
                        helperText: isPlanned
                            ? helperText(material, unit)
                            : '${context.tr('issueSuggestionPrefix')} '
                                  '${quantity.text} $unit',
                        helperMaxLines: 3,
                      ),
                      validator: (value) {
                        final parsed = _tryParseDecimal(value ?? '');
                        if (parsed == null || parsed <= Decimal.zero) {
                          return context.tr('positiveNumber');
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(context.tr('cancel')),
                ),
                FilledButton(
                  onPressed: () {
                    if (!formKey.currentState!.validate()) return;
                    final parsed = _tryParseDecimal(quantity.text.trim());
                    if (parsed == null || parsed <= Decimal.zero) return;
                    Navigator.pop(dialogContext, (material.id, parsed));
                  },
                  child: Text(context.tr('save')),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (draft == null) return;
    if (!mounted) return;
    await _run(() async {
      await _repository.issueProductionMaterial(
        orderId: orderId,
        productId: draft.$1,
        quantity: draft.$2,
        occurredAt: DateTime.now(),
      );
    });
  }

  Future<void> _recordWaste(Map<String, Object?> order) async {
    final orderId = order['id']! as String;
    final issued = await _repository.productionOrderIssuedQuantities(orderId);
    if (!mounted) return;
    final candidates = _rawCandidates;
    if (candidates.isEmpty) {
      _message(context.tr('noRawMaterials'), isError: true);
      return;
    }
    LocalProduct material = candidates.firstWhere(
      (item) => (issued[item.id] ?? Decimal.zero) > Decimal.zero,
      orElse: () => candidates.firstWhere(
        (item) => item.yieldOutput != null,
        orElse: () => candidates.first,
      ),
    );
    var entryUnit = 'raw';
    final quantity = TextEditingController();
    final qualifies = TextEditingController(text: 'true');
    final formKey = GlobalKey<FormState>();
    final finishedProduct = _products
        .where((item) => item.id == order['product_id'])
        .firstOrNull;
    final packagePieces = finishedProduct?.packagePieces;
    final draft = await showDialog<(String, Decimal, bool)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [quantity, qualifies],
        child: StatefulBuilder(
          builder: (context, setDialogState) {
            final rawUnit = _unitNameFor(material.id);
            final yieldRate = material.yieldOutput;
            final parsedQuantity = _tryParseDecimal(quantity.text);
            final finishedUnit = _unitNameFor(order['product_id']! as String);
            String? preview;
            if (parsedQuantity != null) {
              Decimal? cartons = parsedQuantity;
              if (entryUnit == 'pieces') {
                if (packagePieces == null || packagePieces <= Decimal.zero) {
                  cartons = null;
                } else {
                  cartons = _scaleDiv(parsedQuantity, packagePieces);
                }
              }
              if (cartons != null &&
                  yieldRate != null &&
                  yieldRate > Decimal.zero) {
                preview =
                    '$cartons $finishedUnit = '
                    '${_scaleDiv(cartons, yieldRate)} $rawUnit';
              } else if (entryUnit == 'pieces' &&
                  (packagePieces == null || packagePieces <= Decimal.zero)) {
                preview = context.tr('issueYieldMissing');
              } else if (entryUnit != 'raw' &&
                  (yieldRate == null || yieldRate <= Decimal.zero)) {
                preview = context.tr('issueYieldMissing');
              }
            }
            return AlertDialog(
              title: Text(context.tr('wasteProduction')),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        value: material.id,
                        decoration: InputDecoration(
                          labelText: context.tr('wasteMaterial'),
                        ),
                        items: [
                          for (final candidate in candidates)
                            DropdownMenuItem(
                              value: candidate.id,
                              child: Text(
                                (issued[candidate.id] ?? Decimal.zero) >
                                        Decimal.zero
                                    ? '${candidate.name} · '
                                          '${issued[candidate.id]} ${_unitNameFor(candidate.id)}'
                                    : candidate.name,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setDialogState(
                            () => material = candidates
                                .where((item) => item.id == value)
                                .first,
                          );
                        },
                      ),
                      DropdownButtonFormField<String>(
                        value: entryUnit,
                        decoration: InputDecoration(
                          labelText: context.tr('wasteEntryUnit'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'raw',
                            child: Text(
                              '${context.tr('wasteBaseUnit')} ($rawUnit)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'finished',
                            child: Text(
                              '${context.tr('wasteQuantity')} · $finishedUnit',
                            ),
                          ),
                          if (packagePieces != null &&
                              packagePieces > Decimal.zero)
                            DropdownMenuItem(
                              value: 'pieces',
                              child: Text(context.tr('wastePieceUnit')),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => entryUnit = value);
                          }
                        },
                      ),
                      TextFormField(
                        controller: quantity,
                        autofocus: true,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: context.tr('wasteQuantity'),
                          suffixText: entryUnit == 'raw'
                              ? rawUnit
                              : entryUnit == 'pieces'
                              ? context.tr('wastePieceUnit')
                              : finishedUnit,
                        ),
                        onChanged: (_) => setDialogState(() {}),
                        validator: (value) {
                          final parsed = _tryParseDecimal(value ?? '');
                          if (parsed == null || parsed <= Decimal.zero) {
                            return context.tr('positiveNumber');
                          }
                          return null;
                        },
                      ),
                      if (preview != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            preview,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(context.tr('wasteWithinTarget')),
                        value: qualifies.text == 'true',
                        onChanged: (value) => setDialogState(
                          () =>
                              qualifies.text = value == true ? 'true' : 'false',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(context.tr('cancel')),
                ),
                FilledButton(
                  onPressed: () {
                    if (!formKey.currentState!.validate()) return;
                    final entered = _tryParseDecimal(quantity.text.trim());
                    if (entered == null || entered <= Decimal.zero) return;
                    final yieldRate = material.yieldOutput;
                    if (entryUnit != 'raw') {
                      if (packagePieces == null ||
                          packagePieces <= Decimal.zero ||
                          yieldRate == null ||
                          yieldRate <= Decimal.zero) {
                        _message(
                          context.tr('issueYieldMissing'),
                          isError: true,
                        );
                        return;
                      }
                      final cartons = entryUnit == 'pieces'
                          ? _scaleDiv(entered, packagePieces)
                          : entered;
                      final rawQuantity = _scaleDiv(cartons, yieldRate);
                      if (rawQuantity <= Decimal.zero) {
                        _message(
                          context.tr('issueYieldMissing'),
                          isError: true,
                        );
                        return;
                      }
                      Navigator.pop(dialogContext, (
                        material.id,
                        rawQuantity,
                        qualifies.text == 'true',
                      ));
                      return;
                    }
                    Navigator.pop(dialogContext, (
                      material.id,
                      entered,
                      qualifies.text == 'true',
                    ));
                  },
                  child: Text(context.tr('save')),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (draft == null || !mounted) return;
    await _run(() async {
      await _repository.recordProductionMaterialWaste(
        orderId: orderId,
        materialId: draft.$1,
        quantity: draft.$2,
        occurredAt: DateTime.now(),
        qualifiesForProfit: draft.$3,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return _ErrorPanel(message: _error!, onRetry: _load);
    }
    return Stack(
      children: [
        _orders.isEmpty
            ? Center(child: Text(context.tr('noData')))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final order in _orders) _productionOrderCard(order),
                  ],
                ),
              ),
        PositionedDirectional(
          end: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            onPressed: _busy ? null : _createOrder,
            icon: const Icon(Icons.add),
            label: Text(context.tr('createProductionOrder')),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _miniAction({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      height: 30,
      child: OutlinedButton.icon(
        onPressed: _busy ? null : onPressed,
        icon: Icon(icon, size: 13),
        label: Text(label, style: const TextStyle(fontSize: 11)),
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  Widget _productionOrderCard(Map<String, Object?> order) {
    final operations = order['operations']! as List<Map<String, Object?>>;
    final components = (order['components'] as List<Object?>? ?? const [])
        .cast<Map<String, Object?>>();
    final progress = order['progress']! as List<Map<String, Object?>>;
    final results = order['results']! as List<Map<String, Object?>>;
    final receipts = order['receipts']! as List<Map<String, Object?>>;
    final status = order['status']! as String;
    final productId = order['product_id']! as String;
    final unitName = _unitNameFor(productId);
    final plannedQuantity = Decimal.parse(
      '${order['planned_quantity_decimal']}',
    );
    final scheduledStart = _formatDateValue(order['scheduled_start_at']);
    final dueAt = _formatDateValue(order['due_at']);
    final scheduleLine = [
      if (scheduledStart.isNotEmpty)
        '${context.tr('scheduledStart')}: $scheduledStart',
      if (dueAt.isNotEmpty) '${context.tr('dueDate')}: $dueAt',
    ].join(' · ');
    // Total processed quantity per operation across all progress records.
    final processedByOperation = <String, Decimal>{};
    for (final row in progress) {
      final operationId = '${row['operation_id']}';
      processedByOperation[operationId] =
          (processedByOperation[operationId] ?? Decimal.zero) +
          Decimal.parse('${row['quantity_decimal']}');
    }
    // Each step can process at most what the previous non-skipped step
    // produced; the first step is capped by the planned quantity.
    final availableByOperation = <String, Decimal>{};
    var available = plannedQuantity;
    String? previousId;
    for (final operation in operations) {
      final operationId = '${operation['id']}';
      if (previousId != null) {
        available = processedByOperation[previousId] ?? Decimal.zero;
      }
      availableByOperation[operationId] = available;
      if (operation['status'] != 'SKIPPED') previousId = operationId;
    }
    final orderId = order['id']! as String;
    // Once opened, keep the arrow expanded while the order still has work.
    final keepOpen =
        _pinnedOrders.contains(orderId) &&
        status != 'COMPLETED' &&
        status != 'CANCELLED';
    return Card(
      child: ExpansionTile(
        initiallyExpanded: keepOpen,
        onExpansionChanged: (expanded) => setState(() {
          if (expanded) {
            _pinnedOrders.add(orderId);
          } else {
            _pinnedOrders.remove(orderId);
          }
        }),
        title: Text(order['product_name']! as String),
        subtitle: Text(
          '${context.tr('plannedQuantity')}: '
          '${order['planned_quantity_decimal']} $unitName · '
          '${_productionStatusLabel(status)}'
          '${scheduleLine.isEmpty ? '' : '\n$scheduleLine'}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (components.isNotEmpty) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(context.tr('productionComponentsSection')),
            ),
            for (final component in components)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${component['product_name']}'),
                subtitle: Text(
                  '${context.tr('requiredQuantity')}: '
                  '${component['required_quantity_decimal']} '
                  '${component['unit_code']} · '
                  '${context.tr('issuedQuantity')}: '
                  '${component['issued_quantity_decimal']} '
                  '${component['unit_code']} · '
                  '${context.tr('remainingToIssue')}: '
                  '${component['remaining_quantity_decimal']} '
                  '${component['unit_code']}',
                ),
              ),
          ],
          // Issue materials first: progress/complete actions on each operation
          // must not be reachable before stock has been deducted.
          if (status == 'RELEASED' || status == 'IN_PROGRESS')
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _issueMaterials(order),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: Text(
                    '${_productionStepLabel(context, 1)} ${context.tr('issueMaterials')}',
                  ),
                ),
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.tr('operations')),
          ),
          for (final operation in operations)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${operation['sequence']}. ${operation['operation_name']}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_operationStatusLabel('${operation['status']}')}'
                    '${operation['is_optional'] == 1 ? ' · ${context.tr('optional')}' : ''}\n'
                    '${context.tr('opProcessed')}: '
                    '${processedByOperation['${operation['id']}'] ?? Decimal.zero} $unitName · '
                    '${context.tr('remainingQuantity')}: '
                    '${availableByOperation['${operation['id']}']! - (processedByOperation['${operation['id']}'] ?? Decimal.zero)} $unitName · '
                    '${context.tr('opAvailable')}: '
                    '${availableByOperation['${operation['id']}']} $unitName',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (operation['status'] == 'PENDING' ||
                      operation['status'] == 'IN_PROGRESS')
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      // One row only: FittedBox shrinks the three actions
                      // together instead of letting the last one wrap.
                      child: FittedBox(
                        alignment: AlignmentDirectional.centerStart,
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _miniAction(
                              label: context.tr('recordProgress'),
                              icon: Icons.trending_up,
                              onPressed: () =>
                                  _recordProgress(order, operation),
                            ),
                            _miniAction(
                              label: context.tr('completeOperation'),
                              icon: Icons.check_circle_outline,
                              onPressed: () => _run(
                                () => _repository.completeProductionOperation(
                                  orderId: order['id']! as String,
                                  operationId: operation['id']! as String,
                                ),
                              ),
                            ),
                            if (operation['is_optional'] == 1)
                              _miniAction(
                                label: context.tr('skipOperation'),
                                icon: Icons.skip_next,
                                onPressed: () => _run(
                                  () => _repository.completeProductionOperation(
                                    orderId: order['id']! as String,
                                    operationId: operation['id']! as String,
                                    skip: true,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (progress.isNotEmpty)
            Text('${context.tr('productionProgress')}: ${progress.length}'),
          if (results.isNotEmpty) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(context.tr('productionResults')),
            ),
            for (final result in results)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${context.tr('good')}: ${result['good_quantity_decimal']} $unitName · '
                  '${context.tr('scrap')}: ${result['scrap_quantity_decimal']} $unitName',
                ),
                subtitle: Text(
                  '${context.tr('postedAt')}: ${result['posted_at']}',
                ),
                trailing: IconButton(
                  tooltip: context.tr('receiveProduction'),
                  onPressed: status == 'CANCELLED'
                      ? null
                      : () => _receiveResult(order, result),
                  icon: const Icon(Icons.move_to_inbox_outlined),
                ),
              ),
          ],
          if (receipts.isNotEmpty)
            Text('تم استلام منتج تام للمخزن :${receipts.length}'),
          const SizedBox(height: 8),
          // Ordered by the real workflow, not by the old layout. Wrap follows
          // Directionality: right-to-left in Arabic, left-to-right in English.
          Wrap(
            spacing: 8,
            children: [
              if (status == 'DRAFT')
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => _repository.releaseProductionOrder(
                            order['id']! as String,
                          ),
                        ),
                  child: Text(context.tr('releaseOrder')),
                ),
              if (status == 'RELEASED' || status == 'IN_PROGRESS')
                OutlinedButton(
                  onPressed: _busy ? null : () => _recordWaste(order),
                  child: Text(
                    '${_productionStepLabel(context, 2)} ${context.tr('wasteProduction')}',
                  ),
                ),
              if (status == 'RELEASED' || status == 'IN_PROGRESS')
                OutlinedButton(
                  onPressed: _busy ? null : () => _recordResult(order),
                  child: Text(
                    '${_productionStepLabel(context, 3)} ${context.tr('recordProductionResult')}',
                  ),
                ),
              if (status == 'RELEASED' || status == 'IN_PROGRESS')
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => _repository.completeProductionOrder(
                            order['id']! as String,
                          ),
                        ),
                  child: Text(
                    '${_productionStepLabel(context, 4)} ${context.tr('completeProductionOrder')}',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SalesTab extends StatefulWidget {
  const _SalesTab();

  @override
  State<_SalesTab> createState() => _SalesTabState();
}

class _SalesTabState extends State<_SalesTab> {
  List<Map<String, Object?>> _orders = [];
  List<LocalProduct> _products = [];
  List<LocalUnit> _units = [];
  List<LocalCustomer> _customers = [];
  List<Map<String, Object?>> _locations = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await _repository.listSalesOrders();
      final products = await _repository.listProducts();
      final customers = await _repository.listCustomers();
      final units = await _repository.listUnits();
      final locations = await _repository.listActiveLocations();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _products = products.where((product) => product.active).toList();
        _customers = customers.where((customer) => customer.active).toList();
        _units = units;
        _locations = locations;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _message(String value, {bool isError = false}) {
    final semantic = context.appColors;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          value,
          style: TextStyle(
            color: isError
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: isError
            ? semantic.errorContainer
            : semantic.successContainer,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _message(context.tr('saved'));
      await _load();
    } catch (error) {
      if (mounted) {
        _message(
          _localErrorText(error, (key) => context.tr(key)),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createOrder() async {
    if (_products.isEmpty || _customers.isEmpty) {
      _message(
        context.tr(
          _products.isEmpty ? 'noProductsAvailable' : 'noCustomersAvailable',
        ),
        isError: true,
      );
      return;
    }
    // The sales order reference is generated automatically and kept in the
    // database only; it is not shown or asked for on any screen.
    final generatedReference = _nextSalesReference();
    final quantity = TextEditingController();
    final price = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String? customerId;
    String? productId;
    final values = await showDialog<(String, String, String, String)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [quantity, price],
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(context.tr('createSalesOrder')),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: customerId,
                    decoration: InputDecoration(
                      labelText: context.tr('roleCustomer'),
                    ),
                    items: _customers
                        .map(
                          (item) => DropdownMenuItem(
                            value: item.id,
                            child: Text(item.name),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => customerId = value),
                    validator: (value) =>
                        value == null ? context.tr('requiredField') : null,
                  ),
                  DropdownButtonFormField<String>(
                    value: productId,
                    decoration: InputDecoration(
                      labelText: context.tr('selectProduct'),
                    ),
                    items: _products
                        .map(
                          (item) => DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              '${item.name} · ${_unitNameFor(item.id)}',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => productId = value),
                    validator: (value) =>
                        value == null ? context.tr('requiredField') : null,
                  ),
                  TextFormField(
                    controller: quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('quantity'),
                      suffixText: productId == null
                          ? null
                          : _unitNameFor(productId!),
                    ),
                    validator: _positiveValidator(context),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  TextFormField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('referencePrice'),
                      suffixText: productId == null
                          ? null
                          : 'جنية / ${_unitNameFor(productId!)}',
                    ),
                    validator: _nonNegativeValidator(context),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      'الإجمالي: ${_salesLineTotal(quantity.text, price.text)} جنية',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  Navigator.pop(dialogContext, (
                    generatedReference,
                    customerId!,
                    productId!,
                    '${quantity.text.trim()}\u0000${price.text.trim()}',
                  ));
                },
                child: Text(context.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (values == null || !mounted) return;
    final entry = values.$4.split('\u0000');
    await _run(() async {
      await _repository.createSalesOrder(
        reference: values.$1,
        customerId: values.$2,
        orderDate: DateTime.now(),
        lines: [
          LocalSalesOrderLine(
            productId: values.$3,
            quantity: _parseDecimal(entry[0]),
            unitPrice: _parseDecimal(entry[1]),
          ),
        ],
      );
    });
  }

  Future<void> _createShipment(
    Map<String, Object?> order,
    Map<String, Object?> line,
  ) async {
    if (_locations.isEmpty) {
      _message(context.tr('noLocationsAvailable'), isError: true);
      return;
    }
    final quantity = TextEditingController();
    String? locationId;
    final formKey = GlobalKey<FormState>();
    final values = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [quantity],
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(context.tr('recordShipment')),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${context.tr('remainingQuantity')}: '
                    '${line['remaining_quantity_decimal']} '
                    '${_unitNameFor('${line['product_id']}')}',
                  ),
                  TextFormField(
                    controller: quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('quantity'),
                      suffixText: _unitNameFor('${line['product_id']}'),
                    ),
                    validator: _positiveValidator(context),
                  ),
                  DropdownButtonFormField<String>(
                    value: locationId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: context.tr('location'),
                    ),
                    items: _locations
                        .map(
                          (item) => DropdownMenuItem(
                            value: item['id']! as String,
                            child: Text(
                              '${item['warehouse_name']} - ${item['name']}',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontSize: 13),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => locationId = value),
                    validator: (value) =>
                        value == null ? context.tr('requiredField') : null,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  Navigator.pop(dialogContext, (
                    quantity.text.trim(),
                    locationId!,
                  ));
                },
                child: Text(context.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (values == null || !mounted) return;
    await _run(() async {
      await _repository.createShipment(
        orderId: order['id']! as String,
        shipmentDate: DateTime.now(),
        sourceLocationId: values.$2,
        lines: [
          LocalShipmentLine(
            orderLineId: line['id']! as String,
            quantity: _parseDecimal(values.$1),
          ),
        ],
      );
    });
  }

  String _nextSalesReference() {
    final used = _orders
        .map((order) => '${order['reference']}')
        .map((reference) => reference.toUpperCase())
        .toSet();
    final pattern = RegExp(r'^SO-(\d+)$');
    var next = 1;
    for (final reference in used) {
      final match = pattern.firstMatch(reference);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = 'SO-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = 'SO-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  String _unitNameFor(String productId) {
    final product = _products.where((item) => item.id == productId).firstOrNull;
    if (product == null) return '';
    for (final unit in _units) {
      if (unit.id == product.baseUnitId) return unit.name;
    }
    return '';
  }

  String _salesStatusLabel(String status) {
    return switch (status) {
      'DRAFT' => context.tr('salesStatusDraft'),
      'CONFIRMED' => context.tr('salesStatusConfirmed'),
      'COMPLETED' => context.tr('salesStatusCompleted'),
      _ => status,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _ErrorPanel(message: _error!, onRetry: _load);
    return Stack(
      children: [
        _orders.isEmpty
            ? Center(child: Text(context.tr('noData')))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final order in _orders) _salesOrderCard(order),
                  ],
                ),
              ),
        PositionedDirectional(
          end: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            onPressed: _busy ? null : _createOrder,
            icon: const Icon(Icons.add),
            label: Text(context.tr('createSalesOrder')),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _salesOrderCard(Map<String, Object?> order) {
    final lines = order['lines']! as List<Map<String, Object?>>;
    final shipments = order['shipments']! as List<Map<String, Object?>>;
    final status = order['status']! as String;
    final customerNames = {
      for (final customer in _customers) customer.id: customer.name,
    };
    final orderTotal = lines.fold<Decimal>(
      Decimal.zero,
      (sum, line) => sum + _salesLineAmount(line),
    );
    return Card(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExpansionTile(
            title: Text(
              customerNames[order['customer_id']] ?? '${order['customer_id']}',
            ),
            subtitle: Text(
              '${_salesStatusLabel(status)} · ${order['order_date']}',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'الإجمالي: ${orderTotal.toStringAsFixed(2)} جنية',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 4),
              for (final line in lines)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line['product_name']! as String),
                  subtitle: Text(
                    '${context.tr('quantity')}: ${line['quantity_decimal']} '
                    '${_unitNameFor('${line['product_id']}')} · '
                    '${context.tr('remainingQuantity')}: '
                    '${line['remaining_quantity_decimal']} '
                    '${_unitNameFor('${line['product_id']}')} · '
                    'الإجمالي: ${_salesLineAmount(line).toStringAsFixed(2)} جنية',
                  ),
                  trailing:
                      status == 'CONFIRMED' &&
                          _parseDecimal(
                                line['remaining_quantity_decimal']! as String,
                              ) >
                              Decimal.zero
                      ? IconButton(
                          tooltip: context.tr('recordShipment'),
                          icon: const Icon(Icons.local_shipping_outlined),
                          onPressed: _busy
                              ? null
                              : () => _createShipment(order, line),
                        )
                      : null,
                ),
              if (shipments.isNotEmpty) ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(context.tr('shipmentHistory')),
                ),
                for (final shipment in shipments)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${shipment['shipment_date']}'),
                    subtitle: Text(
                      (shipment['lines']! as List<Map<String, Object?>>)
                          .map((item) => item['quantity_decimal'])
                          .join(', '),
                    ),
                  ),
              ],
            ],
          ),
          if (status == 'DRAFT')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => _repository.confirmSalesOrder(
                            order['id']! as String,
                          ),
                        ),
                  child: Text(context.tr('confirmSalesOrder')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ExpensesTab extends StatefulWidget {
  const _ExpensesTab();

  @override
  State<_ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends State<_ExpensesTab> {
  late int _year;
  late int _month;
  List<Map<String, Object?>> _expenses = [];
  Map<String, Object?>? _summary;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final expenses = await _repository.listMonthlyExpenses(
        year: _year,
        month: _month,
      );
      final summary = await _repository.monthlyOperationsSummary(
        year: _year,
        month: _month,
      );
      if (!mounted) return;
      setState(() {
        _expenses = expenses;
        _summary = summary;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _message(String value, {bool isError = false}) {
    final semantic = context.appColors;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          value,
          style: TextStyle(
            color: isError
                ? semantic.onErrorContainer
                : semantic.onSuccessContainer,
          ),
        ),
        backgroundColor: isError
            ? semantic.errorContainer
            : semantic.successContainer,
      ),
    );
  }

  Future<void> _createExpense() async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final amount = TextEditingController();
    final description = TextEditingController();
    final formKey = GlobalKey<FormState>();
    const types = [
      'LABOR',
      'ELECTRICITY',
      'MAINTENANCE',
      'OTHER_INDUSTRIAL',
      'TAX',
    ];
    String type = types.first;
    final values = await showDialog<(String, String, String)>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [amount, description],
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(context.tr('createExpense')),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: type,
                    decoration: InputDecoration(
                      labelText: context.tr('expenseType'),
                    ),
                    items: types
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(context.tr(_expenseLabelKey(value))),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setDialogState(() => type = value ?? type),
                  ),
                  TextFormField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('expenseAmount'),
                    ),
                    validator: _nonNegativeValidator(context),
                  ),
                  TextFormField(
                    controller: description,
                    decoration: InputDecoration(
                      labelText: context.tr('expenseDescription'),
                    ),
                    validator: _requiredValidator(context),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(context.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  Navigator.pop(dialogContext, (
                    type,
                    amount.text.trim(),
                    description.text.trim(),
                  ));
                },
                child: Text(context.tr('save')),
              ),
            ],
          ),
        ),
      ),
    );
    if (values == null || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await _repository.recordMonthlyExpense(
        year: _year,
        month: _month,
        expenseType: values.$1,
        amount: _parseDecimal(values.$2),
        expenseDate: DateTime(_year, _month, 1),
        description: values.$3,
      );
      if (!mounted) return;
      _message(context.tr('saved'));
      await _load();
    } catch (error) {
      if (mounted) {
        _message(
          _localErrorText(error, (key) => context.tr(key)),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finalizeMonth() async {
    if (_busy || _summary == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('finalizeMonth')),
        content: Text(context.tr('finalizeMonthConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final summary = await _repository.finalizeMonthlyProfit(
        year: _year,
        month: _month,
      );
      if (!mounted) return;
      setState(() => _summary = summary);
      _message(context.tr('monthFinalized'));
    } catch (error) {
      if (mounted) _message(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reopenMonth() async {
    if (_busy || _summary == null) return;
    final reason = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _DialogControllerOwner(
        controllers: [reason],
        child: AlertDialog(
          title: Text(context.tr('reopenMonth')),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: reason,
              decoration: InputDecoration(
                labelText: context.tr('reopenReason'),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? context.tr('requiredField')
                  : null,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() == true) {
                  Navigator.pop(dialogContext, true);
                }
              },
              child: Text(context.tr('confirm')),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final summary = await _repository.reopenMonthlyProfit(
        year: _year,
        month: _month,
        reason: reason.text,
      );
      if (!mounted) return;
      setState(() => _summary = summary);
      _message(context.tr('monthReopened'));
    } catch (error) {
      if (mounted) _message(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changeMonth(int delta) {
    final next = DateTime(_year, _month + delta);
    setState(() {
      _year = next.year;
      _month = next.month;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _ErrorPanel(message: _error!, onRetry: _load);
    final summary = _summary!;
    final expenseTotals = summary['expenseTotals']! as Map<String, String>;
    final recorded = summary['recordedExpenseTypes']! as List<String>;
    final missing = summary['missingExpenseTypes']! as List<String>;
    final blockers = summary['profitBlockers']! as List<String>;
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: context.tr('monthPrevious'),
                    onPressed: () => _changeMonth(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('$_year-${_month.toString().padLeft(2, '0')}'),
                  IconButton(
                    tooltip: context.tr('monthNext'),
                    onPressed: () => _changeMonth(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('monthlySummary'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      _summaryRow(
                        context.tr('operatingExpenses'),
                        summary['operatingExpenses']! as String,
                      ),
                      _summaryRow(
                        context.tr('taxExpense'),
                        summary['taxExpense']! as String,
                      ),
                      _summaryRow(
                        context.tr('revenueFromShipments'),
                        summary['revenueFromShipments']! as String,
                      ),
                      const Divider(),
                      _summaryRow(
                        context.tr('costOfGoodsSold'),
                        (summary['cogs'] as String?) ??
                            context.tr('cogsUnavailable'),
                      ),
                      _summaryRow(
                        context.tr('qualifyingWaste'),
                        summary['qualifyingWaste']! as String,
                      ),
                      _summaryRow(
                        context.tr('monthlyResult'),
                        (summary['monthlyResult'] as String?) ??
                            context.tr('profitUnavailable'),
                      ),
                      if ((summary['lossCarryForward']! as String) != '0.00')
                        _summaryRow(
                          context.tr('openingAccumulatedLoss'),
                          summary['lossCarryForward']! as String,
                        ),
                      if ((summary['lossRecovered']! as String) != '0.00')
                        _summaryRow(
                          context.tr('lossRecovered'),
                          summary['lossRecovered']! as String,
                        ),
                      if ((summary['closingAccumulatedLoss']! as String) !=
                          '0.00')
                        _summaryRow(
                          context.tr('closingAccumulatedLoss'),
                          summary['closingAccumulatedLoss']! as String,
                        ),
                      if (summary['profitAfterLossRecovery'] != null)
                        _summaryRow(
                          context.tr('profitAfterRecovery'),
                          summary['profitAfterLossRecovery']! as String,
                        ),
                      _summaryRow(
                        context.tr('status'),
                        summary['status'] == 'FINALIZED'
                            ? context.tr('periodFinalized')
                            : context.tr('periodDraft'),
                      ),
                      if (!(summary['isComplete']! as bool)) ...[
                        const SizedBox(height: 8),
                        Text(
                          context.tr('unavailableCostingNote'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      for (final blocker in blockers)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            blocker,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: summary['status'] == 'FINALIZED'
                            ? OutlinedButton.icon(
                                onPressed: _busy ? null : _reopenMonth,
                                icon: const Icon(Icons.lock_open),
                                label: Text(context.tr('reopenMonth')),
                              )
                            : FilledButton.icon(
                                onPressed: _busy ? null : _finalizeMonth,
                                icon: const Icon(Icons.lock),
                                label: Text(context.tr('finalizeMonth')),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.tr('missingExpenses')),
                      if (missing.isEmpty)
                        Text(context.tr('success'))
                      else
                        for (final type in missing)
                          Text(
                            '${context.tr(_expenseLabelKey(type))}: ${context.tr('missingExpenses')}',
                          ),
                      const Divider(),
                      for (final type in [
                        'LABOR',
                        'ELECTRICITY',
                        'MAINTENANCE',
                        'OTHER_INDUSTRIAL',
                      ])
                        if (recorded.contains(type) &&
                            expenseTotals[type] == '0.00')
                          Text(
                            '${context.tr(_expenseLabelKey(type))}: ${context.tr('confirmedZero')}',
                          ),
                    ],
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(context.tr('localExpenses')),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createExpense,
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('createExpense')),
                  ),
                ],
              ),
              if (_expenses.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Center(child: Text(context.tr('noData'))),
                )
              else
                for (final expense in _expenses)
                  Card(
                    child: ListTile(
                      title: Text(
                        context.tr(
                          _expenseLabelKey(expense['expense_type']! as String),
                        ),
                      ),
                      subtitle: Text('${expense['description']}'),
                      trailing: Text(
                        expense['amount_decimal']! as String,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
            ],
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _summaryRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: context.appColors.error, size: 40),
          const SizedBox(height: 8),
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

class _ProductionComponentDraft {
  String? productId;
  final TextEditingController quantityPerUnit = TextEditingController();
}

class _ProductionOperationDraft {
  _ProductionOperationDraft();

  final TextEditingController name = TextEditingController();
  bool optional = false;
}

class _DialogControllerOwner extends StatefulWidget {
  const _DialogControllerOwner({
    required this.controllers,
    required this.child,
  });

  final List<TextEditingController> controllers;
  final Widget child;

  @override
  State<_DialogControllerOwner> createState() => _DialogControllerOwnerState();
}

class _DialogControllerOwnerState extends State<_DialogControllerOwner> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

FormFieldValidator<String> _requiredValidator(BuildContext context) =>
    (value) =>
        (value ?? '').trim().isEmpty ? context.tr('requiredField') : null;

FormFieldValidator<String> _positiveValidator(BuildContext context) => (value) {
  final parsed = _tryParseDecimal(value ?? '');
  return parsed == null || parsed <= Decimal.zero
      ? context.tr('positiveNumberRequired')
      : null;
};

FormFieldValidator<String> _nonNegativeValidator(BuildContext context) =>
    (value) {
      final parsed = _tryParseDecimal(value ?? '');
      return parsed == null || parsed < Decimal.zero
          ? context.tr('invalidValue')
          : null;
    };

Decimal _salesLineAmount(Map<String, Object?> line) {
  final quantity =
      _tryParseDecimal('${line['quantity_decimal']}') ?? Decimal.zero;
  final unitPrice =
      _tryParseDecimal('${line['unit_price_decimal']}') ?? Decimal.zero;
  return quantity * unitPrice;
}

String _salesLineTotal(String quantity, String price) {
  final parsedQuantity = _tryParseDecimal(quantity.trim());
  final parsedPrice = _tryParseDecimal(price.trim());
  if (parsedQuantity == null || parsedPrice == null) return '0.00';
  return (parsedQuantity * parsedPrice).toStringAsFixed(2);
}

Decimal _parseDecimal(String value) {
  final parsed = _tryParseDecimal(value);
  if (parsed == null) throw FormatException('Invalid decimal: $value');
  return parsed;
}

Decimal? _tryParseDecimal(String value) {
  try {
    if (value.trim().isEmpty) return null;
    final result = Decimal.parse(value.trim());
    return result;
  } on FormatException {
    return null;
  }
}

String _expenseLabelKey(String type) => switch (type) {
  'LABOR' => 'laborExpense',
  'ELECTRICITY' => 'electricityExpense',
  'MAINTENANCE' => 'maintenanceExpense',
  'OTHER_INDUSTRIAL' => 'otherIndustrialExpense',
  'TAX' => 'taxExpenseType',
  _ => type,
};
