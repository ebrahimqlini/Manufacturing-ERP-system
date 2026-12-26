import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../widgets/stock_balance_card.dart';

/// Owner report views over the persisted local ledger. Values are read from
/// posted records only; missing valuations are shown as unavailable, never as
/// zero, and no report recalculates or invents production costs.
class LocalReportsScreen extends StatefulWidget {
  const LocalReportsScreen({super.key});

  @override
  State<LocalReportsScreen> createState() => _LocalReportsScreenState();
}

class _LocalReportsScreenState extends State<LocalReportsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  List<Map<String, Object?>> _production = [];
  List<Map<String, Object?>> _waste = [];
  List<LocalInventoryBalance> _balances = [];
  List<LocalPurchaseOrder> _orders = [];
  List<LocalProduct> _products = [];
  List<LocalSupplier> _suppliers = [];
  List<LocalUnit> _units = [];
  List<Map<String, Object?>> _sales = [];
  List<LocalCustomer> _customers = [];
  List<Map<String, Object?>> _monthlyExpenses = [];
  Map<String, Object?>? _monthlySummary;
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  bool _monthLoading = false;
  bool _loading = true;

  LocalBusinessRepository get _repository =>
      context.read<LocalBusinessRepository>();

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 6, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object>([
        _repository.productionReport(),
        _repository.wasteReport(),
        _repository.inventoryBalances(),
        _repository.listPurchaseOrders(),
        _repository.listProducts(),
        _repository.listSuppliers(),
        _repository.listSalesOrders(),
        _repository.listCustomers(),
        _repository.listMonthlyExpenses(
          year: _selectedMonth.year,
          month: _selectedMonth.month,
        ),
        _repository.monthlyOperationsSummary(
          year: _selectedMonth.year,
          month: _selectedMonth.month,
        ),
        _repository.listUnits(),
      ]);
      if (!mounted) return;
      setState(() {
        _production = results[0] as List<Map<String, Object?>>;
        _waste = results[1] as List<Map<String, Object?>>;
        _balances = results[2] as List<LocalInventoryBalance>;
        _orders = results[3] as List<LocalPurchaseOrder>;
        _products = results[4] as List<LocalProduct>;
        _suppliers = results[5] as List<LocalSupplier>;
        _sales = results[6] as List<Map<String, Object?>>;
        _customers = results[7] as List<LocalCustomer>;
        _monthlyExpenses = results[8] as List<Map<String, Object?>>;
        _monthlySummary = results[9] as Map<String, Object?>;
        _units = results[10] as List<LocalUnit>;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              error.toString(),
              style: TextStyle(color: context.appColors.onErrorContainer),
            ),
            backgroundColor: context.appColors.errorContainer,
          ),
        );
    }
  }

  Future<void> _changeMonth(int offset) async {
    final next = DateTime(_selectedMonth.year, _selectedMonth.month + offset);
    setState(() {
      _selectedMonth = next;
      _monthLoading = true;
    });
    try {
      final results = await Future.wait<Object>([
        _repository.listMonthlyExpenses(year: next.year, month: next.month),
        _repository.monthlyOperationsSummary(
          year: next.year,
          month: next.month,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _monthlyExpenses = results[0] as List<Map<String, Object?>>;
        _monthlySummary = results[1] as Map<String, Object?>;
        _monthLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _monthlyExpenses = [];
        _monthlySummary = null;
        _monthLoading = false;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              error.toString(),
              style: TextStyle(color: context.appColors.onErrorContainer),
            ),
            backgroundColor: context.appColors.errorContainer,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('reports')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.tr('refresh'),
            onPressed: _loading ? null : _load,
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: [
            Tab(text: context.tr('stock')),
            Tab(text: context.tr('productionReport')),
            Tab(text: context.tr('wasteReport')),
            Tab(text: context.tr('purchasingReport')),
            Tab(text: context.tr('salesReport')),
            Tab(text: context.tr('monthlyReport')),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _buildStock(),
                _buildProduction(),
                _buildWaste(),
                _buildPurchasing(),
                _buildSales(),
                _buildMonthly(),
              ],
            ),
    );
  }

  Widget _buildStock() {
    if (_balances.isEmpty) return _empty(context.tr('stockBalancesHint'));
    final warehouses =
        _balances.map((balance) => balance.warehouseName).toSet().toList()
          ..sort();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        StockValueSummary(balances: _balances),
        for (final warehouse in warehouses) ...[
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Row(
              children: [
                const Icon(Icons.warehouse_outlined, size: 18),
                const SizedBox(width: 6),
                Text(
                  warehouse,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
          for (final balance in _balances)
            if (balance.warehouseName == warehouse)
              StockBalanceCard(balance: balance),
        ],
      ],
    );
  }

  Widget _buildProduction() {
    if (_production.isEmpty) {
      return _empty(context.tr('noProductionOrders'));
    }
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        for (final order in _production)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          order['product_name']! as String,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Text(_productionStatusLabel(order['status']! as String)),
                    ],
                  ),
                  const Divider(height: 16),
                  _detail(
                    context.tr('plannedQuantity'),
                    '${order['planned_quantity_decimal']} '
                    '${order['unit_name'] ?? order['unit_code']}',
                  ),
                  _detail(
                    context.tr('goodQuantity'),
                    '${order['good_quantity']} '
                    '${order['unit_name'] ?? order['unit_code']}',
                  ),
                  _detail(
                    context.tr('scrapQuantity'),
                    '${order['scrap_quantity']} '
                    '${order['unit_name'] ?? order['unit_code']}',
                  ),
                  _detail(
                    context.tr('wasteQuantity'),
                    '${order['waste_quantity']} '
                    '${order['unit_name'] ?? order['unit_code']}',
                  ),
                  _detail(
                    context.tr('wasteCost'),
                    order['waste_valuation_missing'] == true
                        ? context.tr('missingValuation')
                        : '${order['waste_cost']}',
                  ),
                  _detail(
                    context.tr('unitCost'),
                    order['snapshot_unit_cost'] == null
                        ? context.tr('missingValuation')
                        : '${order['snapshot_unit_cost']}',
                  ),
                  if (_mapRows(order['operations']).isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      context.tr('operationProgress'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    for (final operation in _mapRows(order['operations']))
                      _detail(
                        '${operation['sequence']}. '
                            '${operation['operation_name']} · '
                            '${operation['status']}',
                        '${context.tr('processedQuantity')}: '
                            '${operation['processed_quantity_decimal']} '
                            '${order['unit_name'] ?? order['unit_code']}',
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildWaste() {
    if (_waste.isEmpty) return _empty(context.tr('noWasteRecords'));
    var totalQuantity = Decimal.zero;
    var totalCost = Decimal.zero;
    var costMissing = false;
    for (final record in _waste) {
      totalQuantity += Decimal.parse(record['quantity_decimal']! as String);
      final cost = record['total_cost_decimal'] as String?;
      if (record['valuation_status'] == 'MISSING_LPC' || cost == null) {
        costMissing = true;
      } else {
        totalCost += Decimal.parse(cost);
      }
    }
    final units = {
      for (final record in _waste)
        (record['unit_name'] ?? record['unit_code']) as String,
    }.join(', ');

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('activeWasteRecords'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                _detail(context.tr('wasteQuantity'), '$totalQuantity $units'),
                _detail(
                  context.tr('totalWasteCost'),
                  costMissing ? context.tr('missingValuation') : '$totalCost',
                ),
              ],
            ),
          ),
        ),
        for (final record in _waste)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record['material_name']! as String,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  _detail(
                    context.tr('wasteQuantity'),
                    '${record['quantity_decimal']} '
                    '${record['unit_name'] ?? record['unit_code']}',
                  ),
                  if (record['expected_count_decimal'] != null)
                    _detail(
                      context.tr('expectedCount'),
                      '${record['expected_count_decimal']}',
                    ),
                  if (record['actual_count_decimal'] != null)
                    _detail(
                      context.tr('actualCount'),
                      '${record['actual_count_decimal']}',
                    ),
                  if (record['difference_count_decimal'] != null)
                    _detail(
                      context.tr('differenceCount'),
                      '${record['difference_count_decimal']}',
                    ),
                  if (record['waste_percent_decimal'] != null)
                    _detail(
                      context.tr('wastePercent'),
                      '${record['waste_percent_decimal']} %',
                    ),
                  if (record['target_percent_decimal'] != null)
                    _detail(
                      context.tr('targetPercent'),
                      '${record['target_percent_decimal']} %'
                      '${_exceedsTarget(record) ? ' · ${context.tr('wasteTargetExceeded')}' : ''}',
                    ),
                  _detail(
                    context.tr('wasteCost'),
                    record['valuation_status'] == 'MISSING_LPC' ||
                            record['total_cost_decimal'] == null
                        ? context.tr('missingValuation')
                        : '${record['total_cost_decimal']}',
                  ),
                  if (record['qualifies_for_profit'] == 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        context.tr('qualifiesForProfit'),
                        style: TextStyle(
                          color: context.appColors.warning,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  bool _exceedsTarget(Map<String, Object?> record) {
    final actual = record['waste_percent_decimal'] as String?;
    final target = record['target_percent_decimal'] as String?;
    if (actual == null || target == null) return false;
    return Decimal.parse(actual) > Decimal.parse(target);
  }

  Widget _buildPurchasing() {
    if (_orders.isEmpty) return _empty(context.tr('noPurchaseOrders'));
    final supplierNames = {
      for (final supplier in _suppliers) supplier.id: supplier.name,
    };
    final productNames = {
      for (final product in _products) product.id: product.name,
    };
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        for (final order in _orders)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          order.reference,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Text(_purchaseStatusLabel(order.status)),
                    ],
                  ),
                  _detail(
                    context.tr('supplier'),
                    supplierNames[order.supplierId] ?? order.supplierId,
                  ),
                  _detail(
                    context.tr('orderValue'),
                    order.lines
                        .fold<Decimal>(
                          Decimal.zero,
                          (sum, line) => sum + line.quantity * line.unitPrice,
                        )
                        .toString(),
                  ),
                  for (final line in order.lines)
                    _detail(
                      productNames[line.productId] ?? line.productId,
                      '${context.tr('orderedQuantity')}: ${line.quantity} '
                      '${_unitForProduct(line.productId)} · '
                      '${context.tr('receivedQuantity')}: ${line.received} '
                      '${_unitForProduct(line.productId)} · '
                      '${context.tr('remainingQuantity')}: ${line.remaining} '
                      '${_unitForProduct(line.productId)}',
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSales() {
    if (_sales.isEmpty) return _empty(context.tr('noSalesOrders'));
    final customerNames = {
      for (final customer in _customers) customer.id: customer.name,
    };
    final productNames = {
      for (final product in _products) product.id: product.name,
    };
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        for (final order in _sales)
          _salesCard(order, customerNames, productNames),
      ],
    );
  }

  Widget _salesCard(
    Map<String, Object?> order,
    Map<String, String> customerNames,
    Map<String, String> productNames,
  ) {
    final lines = _mapRows(order['lines']);
    final shipments = _mapRows(order['shipments']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    customerNames[order['customer_id']] ??
                        '${order['customer_id']}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(_salesStatusLabel('${order['status']}')),
              ],
            ),
            const Divider(height: 16),
            _detail(context.tr('orderDate'), '${order['order_date']}'),
            for (final line in lines) ...[
              const SizedBox(height: 8),
              Text(
                productNames[line['product_id']] ??
                    '${line['product_name'] ?? line['product_id']}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              _detail(
                context.tr('orderedQuantity'),
                '${line['quantity_decimal']} '
                '${_unitForProduct('${line['product_id'] ?? ''}')}',
              ),
              _detail(
                context.tr('shippedQuantity'),
                '${line['shipped_quantity_decimal']} '
                '${_unitForProduct('${line['product_id'] ?? ''}')}',
              ),
              _detail(
                context.tr('remainingQuantity'),
                '${line['remaining_quantity_decimal']} '
                '${_unitForProduct('${line['product_id'] ?? ''}')}',
              ),
              _detail(
                context.tr('referencePrice'),
                '${line['unit_price_decimal']} / '
                '${_unitForProduct('${line['product_id'] ?? ''}')}',
              ),
            ],
            const SizedBox(height: 10),
            Text(
              context.tr('shipment'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (shipments.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.tr('noShipments'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final shipment in shipments)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${shipment['shipment_date']}'),
                      for (final line in _mapRows(shipment['lines']))
                        _detail(
                          productNames[line['product_id']] ??
                              '${line['product_id']}',
                          '${line['quantity_decimal']} × '
                          '${line['unit_price_decimal']} = '
                          '${line['revenue_decimal']}',
                        ),
                      _detail(
                        context.tr('shipmentRevenue'),
                        _shipmentRevenue(shipment),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  String _shipmentRevenue(Map<String, Object?> shipment) {
    final total = _mapRows(shipment['lines']).fold<Decimal>(
      Decimal.zero,
      (sum, line) => sum + Decimal.parse(line['revenue_decimal']! as String),
    );
    return total.toStringAsFixed(2);
  }

  Widget _buildMonthly() {
    final summary = _monthlySummary;
    final missingExpenses = _stringList(summary?['missingExpenseTypes']);
    final missingExpenseLabels = [
      for (final type in missingExpenses) _expenseTypeLabel(type),
    ];
    final purchases = _monthlyPurchasesTotal();
    final blockers = <String>[
      if (missingExpenseLabels.isNotEmpty)
        '${context.tr('missingExpensesLabel')}: '
            '${missingExpenseLabels.join(', ')}',
      if (summary != null && summary['cogsComplete'] == false)
        context.tr('cogsSnapshotMissing'),
      if (summary != null && summary['wasteComplete'] == false)
        context.tr('wasteValuationUnavailable'),
      if (summary != null &&
          summary['expensesComplete'] == false &&
          missingExpenseLabels.isEmpty)
        context.tr('expenseClassificationUnavailable'),
    ];
    final period =
        '${_selectedMonth.year}-'
        '${_selectedMonth.month.toString().padLeft(2, '0')}';

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _monthLoading ? null : () => _changeMonth(-1),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        context.tr('period'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        period,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _monthLoading ? null : () => _changeMonth(1),
                ),
              ],
            ),
          ),
        ),
        if (_monthLoading) const LinearProgressIndicator(),
        if (summary == null)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.tr('incompleteReport'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('monthSummary'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  _detail(
                    context.tr('status'),
                    _periodStatusLabel('${summary['status']}'),
                  ),
                  _detail(
                    context.tr('revenueFromShipments'),
                    '${summary['revenueFromShipments']}',
                  ),
                  _detail(
                    context.tr('monthlyPurchases'),
                    purchases.toStringAsFixed(2),
                  ),
                  _detail(
                    context.tr('cogs'),
                    _valueOrUnavailable(summary['cogs']),
                  ),
                  _detail(
                    context.tr('operatingExpenses'),
                    '${summary['operatingExpenses']}',
                  ),
                  _detail(
                    context.tr('recordedTax'),
                    '${summary['taxExpense']}',
                  ),
                  _detail(
                    context.tr('qualifyingWaste'),
                    '${summary['qualifyingWaste']}',
                  ),
                  _detail(
                    context.tr('monthlyResult'),
                    _valueOrUnavailable(summary['monthlyResult']),
                  ),
                  _detail(
                    context.tr('lossCarryForward'),
                    '${summary['lossCarryForward']}',
                  ),
                  _detail(
                    context.tr('lossRecovered'),
                    '${summary['lossRecovered']}',
                  ),
                  _detail(
                    context.tr('closingLoss'),
                    '${summary['closingAccumulatedLoss']}',
                  ),
                  _detail(
                    context.tr('profitAfterLossRecovery'),
                    _valueOrUnavailable(summary['profitAfterLossRecovery']),
                  ),
                  if (missingExpenseLabels.isNotEmpty)
                    _detail(
                      context.tr('missingExpensesLabel'),
                      missingExpenseLabels.join(', '),
                    ),
                  if (purchases > Decimal.zero)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        context.tr('monthlyPurchasesHint'),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (summary['isComplete'] != true)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        context.tr('incompleteReport'),
                        style: TextStyle(
                          color: context.appColors.warning,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (blockers.isNotEmpty)
            Card(
              color: context.appColors.warningContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('reportBlockers'),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: context.appColors.onWarningContainer,
                      ),
                    ),
                    for (final blocker in blockers)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• $blocker',
                          style: TextStyle(
                            color: context.appColors.onWarningContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            context.tr('monthlyExpenses'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          if (_monthlyExpenses.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                context.tr('noExpenses'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final expense in _monthlyExpenses)
              Card(
                child: ListTile(
                  title: Text(
                    '${_expenseTypeLabel('${expense['expense_type']}')} · '
                    '${expense['amount_decimal']}',
                  ),
                  subtitle: Text(
                    '${expense['description']} · '
                    '${expense['expense_date']} · '
                    '${_expenseStatusLabel('${expense['status']}')}',
                  ),
                ),
              ),
        ],
      ],
    );
  }

  String _valueOrUnavailable(Object? value) =>
      value == null ? context.tr('unavailableIncomplete') : '$value';

  /// Owner-entered purchases are inventory, not monthly expenses, so the P&L
  /// keeps them out of the expense totals but still shows the month's total for
  /// context.
  Decimal _monthlyPurchasesTotal() {
    var total = Decimal.zero;
    for (final order in _orders) {
      if (order.status == 'CANCELLED') continue;
      final date = order.orderDate.toLocal();
      if (date.year != _selectedMonth.year ||
          date.month != _selectedMonth.month) {
        continue;
      }
      for (final line in order.lines) {
        total += line.quantity * line.unitPrice;
      }
    }
    return total;
  }

  String _periodStatusLabel(String status) {
    return switch (status) {
      'DRAFT' => context.tr('periodDraft'),
      'FINALIZED' => context.tr('periodFinalized'),
      _ => status,
    };
  }

  String _expenseStatusLabel(String status) {
    return switch (status) {
      'ACTIVE' => context.tr('active'),
      'REVERSED' => context.tr('reversed'),
      _ => status,
    };
  }

  String _purchaseStatusLabel(String status) {
    return switch (status) {
      'OPEN' => context.tr('purchaseStatusOpen'),
      'PARTIALLY_RECEIVED' => context.tr('purchaseStatusPartiallyReceived'),
      'CLOSED' => context.tr('purchaseStatusClosed'),
      _ => status,
    };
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

  String _salesStatusLabel(String status) {
    return switch (status) {
      'DRAFT' => context.tr('salesStatusDraft'),
      'CONFIRMED' => context.tr('salesStatusConfirmed'),
      'COMPLETED' => context.tr('salesStatusCompleted'),
      _ => status,
    };
  }

  String _unitForProduct(String productId) {
    for (final product in _products) {
      if (product.id != productId) continue;
      for (final unit in _units) {
        if (unit.id == product.baseUnitId) return unit.name;
      }
      return product.baseUnitId;
    }
    return '';
  }

  String _expenseTypeLabel(String type) {
    switch (type) {
      case 'LABOR':
        return context.tr('laborExpense');
      case 'ELECTRICITY':
        return context.tr('electricityExpense');
      case 'MAINTENANCE':
        return context.tr('maintenanceExpense');
      case 'OTHER_INDUSTRIAL':
        return context.tr('otherIndustrialExpense');
      case 'TAX':
        return context.tr('taxExpenseType');
      default:
        return type;
    }
  }

  List<Map<String, Object?>> _mapRows(Object? value) {
    if (value is! List) return const [];
    return value.whereType<Map<String, Object?>>().toList();
  }

  List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    return value.whereType<String>().toList();
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(String text) {
    return Center(
      child: Text(
        text,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
