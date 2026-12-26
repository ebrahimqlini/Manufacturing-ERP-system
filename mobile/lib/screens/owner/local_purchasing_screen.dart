import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../validation/contact_validation.dart';

/// Owner-only local purchasing: purchase orders and stock receipts backed by
/// SQLite. Receipts post once through the shared ledger and select a real
/// active storage location instead of assuming the default one.
class LocalPurchasingScreen extends StatefulWidget {
  const LocalPurchasingScreen({super.key});

  @override
  State<LocalPurchasingScreen> createState() => _LocalPurchasingScreenState();
}

class _LocalPurchasingScreenState extends State<LocalPurchasingScreen> {
  /// Sentinel used by master-data dropdowns to open the inline create dialog.
  static const String _createNewValue = '__create_new__';

  List<LocalPurchaseOrder> _orders = [];
  List<LocalProduct> _products = [];
  List<LocalSupplier> _suppliers = [];
  List<LocalUnit> _units = [];
  List<Map<String, Object?>> _locations = [];
  bool _loading = true;
  bool _busy = false;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  /// Only names added in Setup → Raw materials are offered on purchase orders.
  List<LocalProduct> get _rawProducts =>
      _products.where((product) => product.isRaw).toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>([
        _repository.listPurchaseOrders(),
        _repository.listProducts(),
        _repository.listSuppliers(),
        _repository.listActiveLocations(),
        _repository.listUnits(),
      ]);
      if (!mounted) return;
      setState(() {
        _orders = results[0] as List<LocalPurchaseOrder>;
        _products = results[1] as List<LocalProduct>;
        _suppliers = results[2] as List<LocalSupplier>;
        _locations = results[3] as List<Map<String, Object?>>;
        _units = results[4] as List<LocalUnit>;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      _message(error.toString(), isError: true);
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
      if (mounted) _message(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value, {bool isError = false}) {
    final semantic = context.appColors;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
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

  @override
  Widget build(BuildContext context) {
    final supplierNames = {
      for (final supplier in _suppliers) supplier.id: supplier.name,
    };
    final productNames = {
      for (final product in _products) product.id: product.name,
    };
    final productUnits = {
      for (final product in _products) product.id: _unitNameFor(product.id),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('purchasing')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _createOrder,
                          icon: const Icon(Icons.add_shopping_cart, size: 18),
                          label: Text(context.tr('addPurchaseOrder')),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_orders.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            context.tr('noPurchaseOrders'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final order in _orders)
                          Card(
                            child: ExpansionTile(
                              title: Text(order.reference),
                              subtitle: Text(
                                '${supplierNames[order.supplierId] ?? order.supplierId} · '
                                '${_statusLabel(order.status)}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  if ((order.status == 'OPEN' ||
                                          order.status ==
                                              'PARTIALLY_RECEIVED') &&
                                      order.lines.any(
                                        (line) => line.remaining > Decimal.zero,
                                      ))
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _receiveOrder(order),
                                      child: Text(context.tr('receive')),
                                    ),
                                ],
                              ),
                              children: [
                                for (final line in order.lines)
                                  ListTile(
                                    dense: true,
                                    title: Text(
                                      productNames[line.productId] ??
                                          line.productId,
                                    ),
                                    subtitle: Text(
                                      '${context.tr('orderedQuantity')}: '
                                      '${line.quantity} ${productUnits[line.productId] ?? ''} · '
                                      '${context.tr('receivedQuantity')}: '
                                      '${line.received} ${productUnits[line.productId] ?? ''} · '
                                      '${context.tr('remainingQuantity')}: '
                                      '${line.remaining} ${productUnits[line.productId] ?? ''}',
                                    ),
                                    trailing: Text(
                                      '${line.unitPrice} / '
                                      '${productUnits[line.productId] ?? context.tr('unitPrice')}',
                                    ),
                                  ),
                                if (order.notes.trim().isNotEmpty)
                                  ListTile(
                                    dense: true,
                                    title: Text(context.tr('notes')),
                                    subtitle: Text(order.notes),
                                  ),
                              ],
                            ),
                          ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  String _statusLabel(String status) => switch (status) {
    'OPEN' => context.tr('purchaseStatusOpen'),
    'PARTIALLY_RECEIVED' => context.tr('purchaseStatusPartiallyReceived'),
    'CLOSED' => context.tr('purchaseStatusClosed'),
    _ => status,
  };

  Future<void> _createOrder() async {
    final reference = TextEditingController(
      text: 'PO-${DateTime.now().millisecondsSinceEpoch}',
    );
    final notes = TextEditingController();
    String? supplierId;
    final supplierFieldKey = GlobalKey<FormFieldState<String>>();
    final drafts = <_PurchaseLineDraft>[
      _PurchaseLineDraft(
        productId: _rawProducts.isEmpty ? '' : _rawProducts.first.id,
      ),
    ];
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(context.tr('addPurchaseOrder')),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    key: supplierFieldKey,
                    initialValue: supplierId,
                    decoration: InputDecoration(
                      labelText: context.tr('supplier'),
                      hintText: context.tr('selectSupplier'),
                    ),
                    items: [
                      for (final supplier in _suppliers)
                        DropdownMenuItem(
                          value: supplier.id,
                          child: Text(supplier.name),
                        ),
                      DropdownMenuItem(
                        value: _createNewValue,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add, size: 18),
                            const SizedBox(width: 6),
                            Text(context.tr('addSupplier')),
                          ],
                        ),
                      ),
                    ],
                    onChanged: (value) async {
                      if (value == _createNewValue) {
                        final previous = supplierId;
                        final created = await _promptSupplier();
                        if (!dialogContext.mounted) return;
                        if (created == null) {
                          if (previous == null) {
                            supplierFieldKey.currentState?.reset();
                          } else {
                            supplierFieldKey.currentState?.didChange(previous);
                          }
                          return;
                        }
                        setDialogState(() => supplierId = created.id);
                        supplierFieldKey.currentState?.didChange(created.id);
                        return;
                      }
                      if (value != null) {
                        setDialogState(() => supplierId = value);
                      }
                    },
                    validator: (value) =>
                        value == null ? context.tr('requiredField') : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: reference,
                    decoration: InputDecoration(
                      labelText: context.tr('purchaseReference'),
                    ),
                    validator: _requiredValidator,
                  ),
                  const SizedBox(height: 10),
                  for (var index = 0; index < drafts.length; index++)
                    Padding(
                      key: drafts[index].key,
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  key: drafts[index].productFieldKey,
                                  initialValue: drafts[index].productId.isEmpty
                                      ? null
                                      : drafts[index].productId,
                                  decoration: InputDecoration(
                                    labelText: context.tr('rawMaterials'),
                                    hintText: context.tr('selectRawMaterial'),
                                  ),
                                  items: [
                                    for (final product in _rawProducts)
                                      DropdownMenuItem(
                                        value: product.id,
                                        child: Text(product.name),
                                      ),
                                    DropdownMenuItem(
                                      value: _createNewValue,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.add, size: 18),
                                          const SizedBox(width: 6),
                                          Text(context.tr('addRawMaterial')),
                                        ],
                                      ),
                                    ),
                                  ],
                                  onChanged: (value) async {
                                    if (value == _createNewValue) {
                                      final previous = drafts[index].productId;
                                      final created =
                                          await _promptRawMaterial();
                                      if (!dialogContext.mounted) return;
                                      if (created == null) {
                                        if (previous.isEmpty) {
                                          drafts[index]
                                              .productFieldKey
                                              .currentState
                                              ?.reset();
                                        } else {
                                          drafts[index]
                                              .productFieldKey
                                              .currentState
                                              ?.didChange(previous);
                                        }
                                        return;
                                      }
                                      setDialogState(
                                        () => drafts[index].productId =
                                            created.id,
                                      );
                                      drafts[index].productFieldKey.currentState
                                          ?.didChange(created.id);
                                      return;
                                    }
                                    if (value != null) {
                                      setDialogState(
                                        () => drafts[index].productId = value,
                                      );
                                    }
                                  },
                                  validator: (value) => value == null
                                      ? context.tr('requiredField')
                                      : null,
                                ),
                              ),
                              if (drafts.length > 1)
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  tooltip: context.tr('removeLine'),
                                  onPressed: () => setDialogState(
                                    () => drafts.removeAt(index),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: drafts[index].quantity,
                                  decoration: InputDecoration(
                                    labelText: context.tr('quantity'),
                                    suffixText: drafts[index].productId.isEmpty
                                        ? null
                                        : _unitNameFor(drafts[index].productId),
                                  ),
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  validator: _positiveDecimalValidator,
                                  onChanged: (_) => setDialogState(() {}),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  controller: drafts[index].price,
                                  decoration: InputDecoration(
                                    labelText: context.tr('totalPrice'),
                                    helperText: _unitPriceHelper(drafts[index]),
                                    helperMaxLines: 2,
                                  ),
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  validator: _nonNegativeDecimalValidator,
                                  onChanged: (_) => setDialogState(() {}),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => setDialogState(
                        () => drafts.add(
                          _PurchaseLineDraft(
                            productId: _rawProducts.isEmpty
                                ? ''
                                : _rawProducts.first.id,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(context.tr('addLine')),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: notes,
                    decoration: InputDecoration(labelText: context.tr('notes')),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                Navigator.pop(dialogContext, true);
              },
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );

    if (saved != true || !mounted) return;
    await _run(() async {
      await _repository.createPurchaseOrder(
        supplierId: supplierId!,
        reference: reference.text.trim(),
        orderDate: DateTime.now(),
        notes: notes.text.trim(),
        lines: [
          for (final draft in drafts)
            LocalPurchaseOrderLine(
              productId: draft.productId,
              quantity: _parseDecimal(draft.quantity.text),
              unitPrice: _unitPriceFromTotal(
                draft.quantity.text,
                draft.price.text,
              ),
            ),
        ],
      );
    });
  }

  Future<void> _receiveOrder(LocalPurchaseOrder order) async {
    final pending = [
      for (final line in order.lines)
        if (line.remaining > Decimal.zero) line,
    ];
    if (pending.isEmpty) {
      _message(context.tr('noRemainingQuantity'), isError: true);
      return;
    }

    final productNames = {
      for (final product in _products) product.id: product.name,
    };
    final productUnits = {
      for (final product in _products) product.id: _unitNameFor(product.id),
    };
    final reference = TextEditingController(
      text: 'RCPT-${DateTime.now().millisecondsSinceEpoch}',
    );
    final quantityControllers = {
      for (var index = 0; index < pending.length; index++)
        index: TextEditingController(text: pending[index].remaining.toString()),
    };
    var locationId = _locations.isEmpty
        ? 'default'
        : _locations.first['id']! as String;
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(context.tr('receiveAgainstOrder')),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: reference,
                    decoration: InputDecoration(
                      labelText: context.tr('receiptReference'),
                    ),
                    validator: _requiredValidator,
                  ),
                  const SizedBox(height: 10),
                  if (_locations.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: locationId,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.tr('location'),
                      ),
                      items: [
                        for (final location in _locations)
                          DropdownMenuItem(
                            value: location['id']! as String,
                            child: Text(
                              '${location['warehouse_name']} / '
                              '${location['name']}',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: Theme.of(dialogContext)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontSize: 13),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => locationId = value);
                        }
                      },
                    ),
                  if (_locations.isNotEmpty) const SizedBox(height: 10),
                  for (var index = 0; index < pending.length; index++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TextFormField(
                        controller: quantityControllers[index],
                        decoration: InputDecoration(
                          labelText:
                              '${productNames[pending[index].productId] ?? pending[index].productId} '
                              '(${context.tr('remainingQuantity')}: '
                              '${pending[index].remaining} ${productUnits[pending[index].productId] ?? ''})',
                          suffixText: productUnits[pending[index].productId],
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: (value) {
                          final parsed = Decimal.tryParse(value?.trim() ?? '');
                          if (parsed == null || parsed <= Decimal.zero) {
                            return context.tr('positiveNumberRequired');
                          }
                          if (parsed > pending[index].remaining) {
                            return context.tr(
                              'receiptQuantityExceedsRemaining',
                            );
                          }
                          return null;
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                Navigator.pop(dialogContext, true);
              },
              child: Text(context.tr('receive')),
            ),
          ],
        ),
      ),
    );

    if (saved != true || !mounted) return;
    final receiptDate = DateTime.now();
    await _run(() async {
      await _repository.recordPurchaseReceipt(
        purchaseOrderId: order.id,
        reference: reference.text.trim(),
        receivedAt: receiptDate,
        locationId: locationId,
        lines: [
          for (var index = 0; index < pending.length; index++)
            LocalPurchaseReceiptLine(
              productId: pending[index].productId,
              quantity: _parseDecimal(quantityControllers[index]!.text),
              unitPrice: pending[index].unitPrice,
            ),
        ],
      );
    });
  }

  Decimal _parseDecimal(String value) {
    final parsed = Decimal.tryParse(value.trim());
    if (parsed == null) {
      throw StateError('Enter a valid number.');
    }
    return parsed;
  }

  /// The owner enters the whole line amount; costing still needs a per-kilo
  /// price, so derive it here. Six decimal places match the repository scale.
  Decimal _unitPriceFromTotal(String quantityText, String totalText) {
    final quantity = _parseDecimal(quantityText);
    final total = _parseDecimal(totalText);
    if (quantity <= Decimal.zero) return Decimal.zero;
    return (total / quantity).toDecimal(scaleOnInfinitePrecision: 6);
  }

  /// Live feedback under the total-price field: 1000 kilo for 2000 gives 2/kilo.
  String _unitPriceHelper(_PurchaseLineDraft draft) {
    final quantity = Decimal.tryParse(draft.quantity.text.trim());
    final total = Decimal.tryParse(draft.price.text.trim());
    if (quantity == null || total == null || quantity <= Decimal.zero) {
      return context.tr('totalPriceHint');
    }
    final perKilo = (total / quantity).toDecimal(scaleOnInfinitePrecision: 6);
    final unit = draft.productId.isEmpty
        ? ''
        : ' / ${_unitNameFor(draft.productId)}';
    return '${context.tr('unitPriceFromTotal')}: $perKilo$unit';
  }

  /// Creates a supplier inline in the purchase-order dialog so a new purchase
  /// never requires leaving the screen. Codes stay internal and are generated
  /// the same way as in master data.
  Future<LocalSupplier?> _promptSupplier() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('addSupplier')),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: context.tr('supplierName'),
                ),
                validator: _personNameValidator,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: phone,
                decoration: InputDecoration(labelText: context.tr('phone')),
                keyboardType: TextInputType.phone,
                validator: _phoneValidator,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() != true) return;
              Navigator.pop(dialogContext, true);
            },
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return null;
    try {
      final supplier = await _repository.upsertSupplier(
        code: _nextCode('SUP', _suppliers.map((supplier) => supplier.code)),
        name: name.text.trim(),
        phone: phone.text.trim(),
      );
      if (!mounted) return null;
      setState(() {
        _suppliers = [..._suppliers, supplier]
          ..sort((a, b) => a.name.compareTo(b.name));
      });
      _message(context.tr('saved'));
      return supplier;
    } catch (error) {
      if (mounted) {
        _message(
          translateContactError(error, (key) => context.tr(key)),
          isError: true,
        );
      }
      return null;
    }
  }

  Future<LocalProduct?> _promptRawMaterial() async {
    final name = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(context.tr('addRawMaterial')),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: name,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: context.tr('rawMaterialName'),
                    ),
                    validator: _requiredValidator,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                Navigator.pop(dialogContext, true);
              },
              child: Text(context.tr('save')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return null;
    try {
      final product = await _repository.addRawMaterial(name: name.text.trim());
      if (!mounted) return null;
      setState(() {
        _products = [..._products, product]
          ..sort((a, b) => a.name.compareTo(b.name));
      });
      _message(context.tr('saved'));
      return product;
    } catch (error) {
      if (mounted) _message(error.toString(), isError: true);
      return null;
    }
  }

  String _unitNameFor(String productId) {
    for (final product in _products) {
      if (product.id != productId) continue;
      for (final unit in _units) {
        if (unit.id == product.baseUnitId) return unit.name;
      }
      return product.baseUnitId;
    }
    return '';
  }

  String _nextCode(String prefix, Iterable<String> existingCodes) {
    final used = existingCodes.map((code) => code.toUpperCase()).toSet();
    final pattern = RegExp('^${RegExp.escape(prefix)}-(\\d+)\$');
    var next = 1;
    for (final code in used) {
      final match = pattern.firstMatch(code);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = '$prefix-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = '$prefix-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  String? _requiredValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return context.tr('requiredField');
    }
    return null;
  }

  String? _personNameValidator(String? value) {
    final key = validatePersonNameKey(value);
    return key == null ? null : context.tr(key);
  }

  String? _phoneValidator(String? value) {
    final key = validatePhoneKey(value, required: false);
    return key == null ? null : context.tr(key);
  }

  String? _positiveDecimalValidator(String? value) {
    final parsed = Decimal.tryParse(value?.trim() ?? '');
    if (parsed == null || parsed <= Decimal.zero) {
      return context.tr('positiveNumberRequired');
    }
    return null;
  }

  String? _nonNegativeDecimalValidator(String? value) {
    final parsed = Decimal.tryParse(value?.trim() ?? '');
    if (parsed == null || parsed < Decimal.zero) {
      return context.tr('nonNegativeNumber');
    }
    return null;
  }
}

class _PurchaseLineDraft {
  _PurchaseLineDraft({required this.productId});

  final Key key = UniqueKey();
  final GlobalKey<FormFieldState<String>> productFieldKey =
      GlobalKey<FormFieldState<String>>();
  String productId;
  final quantity = TextEditingController();
  final price = TextEditingController();
}
