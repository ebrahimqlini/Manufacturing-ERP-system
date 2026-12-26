import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../config/design_tokens.dart';
import '../data/local_business_repository.dart';
import '../l10n/app_localizations.dart';

/// One ledger balance with the warehouse, location, quantity, latest purchase
/// price and stock value shown together so nothing looks disconnected.
class StockBalanceCard extends StatelessWidget {
  const StockBalanceCard({super.key, required this.balance});

  final LocalInventoryBalance balance;

  String get _unit => balance.baseUnitName.isNotEmpty
      ? balance.baseUnitName
      : balance.baseUnitCode;

  @override
  Widget build(BuildContext context) {
    final unitCost = balance.unitCost;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    balance.productName,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${balance.balance} $_unit',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _StockDetail(
              icon: Icons.warehouse_outlined,
              label: context.tr('warehouse'),
              value: balance.warehouseName,
            ),
            _StockDetail(
              icon: Icons.place_outlined,
              label: context.tr('location'),
              value: balance.locationName,
            ),
            if (unitCost != null) ...[
              _StockDetail(
                icon: Icons.payments_outlined,
                label: context.tr('lastPurchasePrice'),
                value: unitCost.toStringAsFixed(2),
              ),
              _StockDetail(
                icon: Icons.account_balance_wallet_outlined,
                label: context.tr('stockValue'),
                value: balance.totalValue!.toStringAsFixed(2),
              ),
              if (balance.lastSupplierName.isNotEmpty)
                _StockDetail(
                  icon: Icons.local_shipping_outlined,
                  label: context.tr('lastSupplier'),
                  value: balance.lastSupplierName,
                ),
            ] else
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.tr('noPurchaseCostYet'),
                  style: TextStyle(
                    fontSize: 12,
                    color: context.appColors.warning,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StockDetail extends StatelessWidget {
  const _StockDetail({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Text(
            '$label: ',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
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
}

/// Total stock value for the visible balances. Rows without a purchase price
/// are excluded instead of being valued at zero.
class StockValueSummary extends StatelessWidget {
  const StockValueSummary({super.key, required this.balances});

  final List<LocalInventoryBalance> balances;

  @override
  Widget build(BuildContext context) {
    final valued = balances
        .where((balance) => balance.totalValue != null)
        .toList();
    if (valued.isEmpty) return const SizedBox.shrink();
    var total = Decimal.zero;
    for (final balance in valued) {
      total += balance.totalValue!;
    }
    final products = balances
        .map((balance) => balance.productId)
        .toSet()
        .length;
    final warehouses = balances
        .map((balance) => balance.warehouseName)
        .toSet()
        .length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.summarize_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('totalStockValue'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  total.toStringAsFixed(2),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${context.tr('products')}: $products · '
              '${context.tr('warehouses')}: $warehouses',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 2),
            Text(
              context.tr('stockValueHint'),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
