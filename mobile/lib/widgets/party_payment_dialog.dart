import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Result chosen in the integrated party payment/collection screen.
class PartyPaymentDialogResult {
  const PartyPaymentDialogResult({
    required this.onCredit,
    required this.amount,
    this.note = '',
  });

  final bool onCredit;
  final Decimal amount;
  final String note;
}

/// Integrated supplier payment / customer collection screen. It shows the
/// party, reference, invoice total, previous paid, payable, pay-now input,
/// remaining amount and status, and offers exactly two outcomes: record the
/// money movement now or record the transaction on credit (no cash movement).
Future<PartyPaymentDialogResult?> showPartyPaymentDialog(
  BuildContext context, {
  required bool isPurchase,
  required String partyName,
  required String reference,
  required Decimal invoiceTotal,
  required Decimal previousPaid,
  required Decimal payable,
  required String status,
}) {
  final amountController = TextEditingController(
    text: payable > Decimal.zero ? payable.toStringAsFixed(2) : '0.00',
  );
  final noteController = TextEditingController();
  final formKey = GlobalKey<FormState>();
  var displayStatus = status;
  var remaining = payable;

  return showDialog<PartyPaymentDialogResult>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          String statusLabel(String value) => switch (value) {
            'PAID' => context.tr('paymentStatusPaid'),
            'PARTIAL' => context.tr('paymentStatusPartial'),
            'CREDIT' => context.tr('paymentStatusCredit'),
            _ => context.tr('paymentStatusUnpaid'),
          };
          final paidLabel = isPurchase
              ? '${context.tr('paidTo')} $partyName'
              : '${context.tr('collectFromCustomer')} $partyName';
          final amountLabel = isPurchase ? 'payNow' : 'collectNow';
          final previousLabel = isPurchase ? 'previousPaid' : 'previousCollected';
          final payableLabel = isPurchase ? 'payable' : 'receivable';

          Widget summaryRow(String label, String value) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(label)),
                const SizedBox(width: 12),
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

          void updateLive() {
            final parsed = Decimal.tryParse(amountController.text.trim());
            setDialogState(() {
              if (parsed == null || parsed < Decimal.zero) {
                remaining = payable;
              } else {
                final left = payable - parsed;
                remaining = left < Decimal.zero ? Decimal.zero : left;
              }
              if (payable <= Decimal.zero) {
                displayStatus = 'PAID';
              } else if (parsed != null && parsed >= payable) {
                displayStatus = 'PAID';
              } else if (parsed != null && parsed > Decimal.zero) {
                displayStatus = 'PARTIAL';
              } else if (status == 'CREDIT') {
                displayStatus = 'CREDIT';
              } else {
                displayStatus = 'UNPAID';
              }
            });
          }

          return AlertDialog(
            title: Text(
              context.tr(
                isPurchase ? 'supplierPayment' : 'customerCollection',
              ),
            ),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    summaryRow(
                      context.tr(isPurchase ? 'supplier' : 'customer'),
                      partyName,
                    ),
                    summaryRow(context.tr('reference'), reference),
                    summaryRow(
                      context.tr('invoiceTotal'),
                      invoiceTotal.toStringAsFixed(2),
                    ),
                    summaryRow(
                      context.tr(previousLabel),
                      previousPaid.toStringAsFixed(2),
                    ),
                    summaryRow(
                      context.tr(payableLabel),
                      payable.toStringAsFixed(2),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr(amountLabel),
                      ),
                      enabled: payable > Decimal.zero,
                      validator: (value) {
                        final parsed = Decimal.tryParse(value?.trim() ?? '');
                        if (parsed == null || parsed <= Decimal.zero) {
                          return context.tr('positiveNumberRequired');
                        }
                        if (parsed.scale > 2 || parsed > payable) {
                          return context.tr('invalidValue');
                        }
                        return null;
                      },
                      onChanged: (_) => updateLive(),
                    ),
                    const SizedBox(height: 8),
                    summaryRow(
                      context.tr('remainingAmount'),
                      remaining.toStringAsFixed(2),
                    ),
                    summaryRow(
                      context.tr('status'),
                      statusLabel(displayStatus),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: noteController,
                      decoration: InputDecoration(
                        labelText: context.tr('note'),
                      ),
                      maxLines: 2,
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
              if (payable > Decimal.zero)
                OutlinedButton(
                  onPressed: () => Navigator.pop(
                    dialogContext,
                    PartyPaymentDialogResult(
                      onCredit: true,
                      amount: Decimal.zero,
                      note: noteController.text.trim(),
                    ),
                  ),
                  child: Text(
                    context.tr(
                      isPurchase
                          ? 'recordPurchaseCredit'
                          : 'recordSaleCredit',
                    ),
                  ),
                ),
              if (payable > Decimal.zero)
                FilledButton(
                  onPressed: () {
                    if (formKey.currentState?.validate() != true) return;
                    Navigator.pop(
                      dialogContext,
                      PartyPaymentDialogResult(
                        onCredit: false,
                        amount: Decimal.parse(amountController.text.trim()),
                        note: noteController.text.trim(),
                      ),
                    );
                  },
                  child: Text(paidLabel),
                ),
            ],
          );
        },
      );
    },
  );
}
