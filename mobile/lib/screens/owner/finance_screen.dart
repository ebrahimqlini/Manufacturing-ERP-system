import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/design_tokens.dart';
import '../../data/local_business_repository.dart';
import '../../l10n/app_localizations.dart';

Decimal _money(Object? value) {
  try {
    return Decimal.parse('$value');
  } catch (_) {
    return Decimal.zero;
  }
}

class FinanceScreen extends StatefulWidget {
  const FinanceScreen({super.key});

  @override
  State<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends State<FinanceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  Map<String, String> _overview = const {};
  List<Map<String, Object?>> _receivables = [];
  List<Map<String, Object?>> _payables = [];
  List<Map<String, Object?>> _cash = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  LocalBusinessRepository get _repo => context.read<LocalBusinessRepository>();

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final overview = await _repo.getAccountsOverview();
      final receivables = await _repo.listMoneyReceivables();
      final payables = await _repo.listMoneyPayables();
      final cash = await _repo.listCashTransactions();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _receivables = receivables;
        _payables = payables;
        _cash = cash;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _message(String text, {bool isError = false}) {
    if (!mounted) return;
    final semantic = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          text,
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
    try {
      await action();
      await _load();
      if (mounted) _message(context.tr('saved'));
    } catch (e) {
      if (mounted) {
        _message('${context.tr('financeError')} $e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('finance')),
        actions: [
          IconButton(
            tooltip: context.tr('refresh'),
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: [
            Tab(text: context.tr('financeSummary')),
            Tab(text: context.tr('financeReceivables')),
            Tab(text: context.tr('financePayables')),
            Tab(text: context.tr('financeCash')),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _ErrorPanel(message: _error!, onRetry: _load)
          : TabBarView(
              controller: _tabs,
              children: [
                _summaryTab(),
                _moneyListTab(_receivables, receivable: true),
                _moneyListTab(_payables, receivable: false),
                _cashTab(),
              ],
            ),
    );
  }

  Widget _summaryTab() {
    final semantic = context.appColors;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _summaryCard(
          context.tr('cashOnHand'),
          _overview['cash'] ?? '0.00',
          Icons.account_balance_wallet_outlined,
          semantic.success,
        ),
        _summaryCard(
          context.tr('receivablesTotal'),
          _overview['receivables'] ?? '0.00',
          Icons.people_outline,
          semantic.info,
        ),
        _summaryCard(
          context.tr('payablesTotal'),
          _overview['payables'] ?? '0.00',
          Icons.local_shipping_outlined,
          semantic.warning,
        ),
        _summaryCard(
          context.tr('netPosition'),
          _overview['net'] ?? '0.00',
          Icons.calculate_outlined,
          semantic.primary,
        ),
        const SizedBox(height: 8),
        _summaryCard(
          context.tr('totalPurchases'),
          _overview['purchases'] ?? '0.00',
          Icons.shopping_cart_outlined,
          semantic.secondary,
        ),
        _summaryCard(
          context.tr('totalSales'),
          _overview['revenue'] ?? '0.00',
          Icons.point_of_sale_outlined,
          semantic.success,
        ),
        _summaryCard(
          context.tr('totalExpenses'),
          _overview['expenses'] ?? '0.00',
          Icons.receipt_long_outlined,
          semantic.error,
        ),
        _summaryCard(
          context.tr('cashIn'),
          _overview['cashIn'] ?? '0.00',
          Icons.arrow_downward,
          semantic.success,
        ),
        _summaryCard(
          context.tr('cashOut'),
          _overview['cashOut'] ?? '0.00',
          Icons.arrow_upward,
          semantic.error,
        ),
      ],
    );
  }

  Widget _summaryCard(String label, String value, IconData icon, Color color) {
    return Card(
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(label),
        trailing: Text(
          value,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _moneyListTab(
    List<Map<String, Object?>> rows, {
    required bool receivable,
  }) {
    if (rows.isEmpty) {
      return Center(child: Text(context.tr('noMoneyRecords')));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final row = rows[index];
        final remaining = _money(row['remaining_decimal']);
        final party = receivable ? 'customer_name' : 'supplier_name';
        return Card(
          child: ListTile(
            title: Text('${row[party]}'),
            subtitle: Text(
              '${context.tr('dueDate')}: ${row['due_date']} · '
              '${context.tr('settled')}: ${row['settled_decimal']} · '
              '${context.tr('remaining')}: ${row['remaining_decimal']}',
            ),
            trailing: remaining > Decimal.zero
                ? IconButton(
                    tooltip: receivable
                        ? context.tr('receiveMoney')
                        : context.tr('payMoney'),
                    icon: Icon(
                      receivable ? Icons.payments_outlined : Icons.payment,
                    ),
                    onPressed: () => _promptSettlement(
                      partyType: receivable ? 'CUSTOMER' : 'SUPPLIER',
                      row: row,
                    ),
                  )
                : Icon(
                    Icons.check_circle,
                    color: context.appColors.success,
                  ),
            onTap: () => _promptDueDate(
              partyType: receivable ? 'CUSTOMER' : 'SUPPLIER',
              row: row,
            ),
          ),
        );
      },
    );
  }

  Widget _cashTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _promptCash('IN'),
                  icon: const Icon(Icons.add),
                  label: Text(context.tr('recordCashIn')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _promptCash('OUT'),
                  icon: const Icon(Icons.remove),
                  label: Text(context.tr('recordCashOut')),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _cash.isEmpty
              ? Center(child: Text(context.tr('noMoneyRecords')))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _cash.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = _cash[index];
                    final incoming = '${row['direction']}' == 'IN';
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          incoming ? Icons.arrow_downward : Icons.arrow_upward,
                          color: incoming
                              ? context.appColors.success
                              : context.appColors.error,
                        ),
                        title: Text(
                          '${row['category']}'
                          '${('${row['party_name']}').isEmpty ? '' : ' · ${row['party_name']}'}',
                        ),
                        subtitle: Text('${row['occurred_at']}'),
                        trailing: Text(
                          '${incoming ? '+' : '-'}${row['amount_decimal']}',
                          style: TextStyle(
                            color: incoming
                                ? context.appColors.success
                                : context.appColors.error,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _promptSettlement({
    required String partyType,
    required Map<String, Object?> row,
  }) async {
    final amount = TextEditingController(text: '${row['remaining_decimal']}');
    final note = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          partyType == 'CUSTOMER'
              ? context.tr('receiveMoney')
              : context.tr('payMoney'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: context.tr('amount')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: note,
              decoration: InputDecoration(labelText: context.tr('note')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              partyType == 'CUSTOMER'
                  ? '${context.tr('settledFrom')} ${row['customer_name']}'
                  : '${context.tr('paidTo')} ${row['supplier_name']}',
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      final parsed = _money(amount.text.trim());
      if (parsed <= Decimal.zero) {
        throw StateError(context.tr('invalidValue'));
      }
      await _repo.settleMoney(
        partyType: partyType,
        targetId: '${row['id']}',
        amount: parsed,
        note: note.text,
      );
    });
  }

  Future<void> _promptDueDate({
    required String partyType,
    required Map<String, Object?> row,
  }) async {
    final date = TextEditingController(text: '${row['due_date']}');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('editDueDate')),
        content: TextField(
          controller: date,
          decoration: InputDecoration(
            labelText: context.tr('dueDate'),
            helperText: 'YYYY-MM-DD',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      final parsed = DateTime.tryParse(date.text.trim());
      if (parsed == null) throw StateError(context.tr('invalidValue'));
      await _repo.setMoneyDueDate(
        partyType: partyType,
        targetId: '${row['id']}',
        dueDate: parsed,
      );
    });
  }

  Future<void> _promptCash(String direction) async {
    final amount = TextEditingController();
    final party = TextEditingController();
    final note = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          direction == 'IN'
              ? context.tr('recordCashIn')
              : context.tr('recordCashOut'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: context.tr('amount')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: party,
              decoration: InputDecoration(labelText: context.tr('party')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: note,
              decoration: InputDecoration(labelText: context.tr('note')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      final parsed = _money(amount.text.trim());
      if (parsed <= Decimal.zero) {
        throw StateError(context.tr('invalidValue'));
      }
      await _repo.addCashTransaction(
        direction: direction,
        amount: parsed,
        category: direction == 'IN' ? 'MANUAL_IN' : 'MANUAL_OUT',
        partyName: party.text,
        note: note.text,
      );
    });
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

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
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: onRetry,
              child: Text(context.tr('refresh')),
            ),
          ],
        ),
      ),
    );
  }
}
