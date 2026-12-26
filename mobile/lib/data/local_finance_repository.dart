import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';

import '../services/local_authorization.dart';
import '../services/local_permissions.dart';
import 'local_database.dart';

class LocalMonthlyProfitResult {
  const LocalMonthlyProfitResult({
    required this.year,
    required this.month,
    required this.status,
    required this.revenue,
    required this.cogs,
    required this.operatingExpenses,
    required this.tax,
    required this.qualifyingWaste,
    required this.monthlyResult,
    required this.openingAccumulatedLoss,
    required this.lossRecovered,
    required this.closingAccumulatedLoss,
    required this.profitAfterLossRecovery,
    required this.expenseTotals,
    required this.recordedExpenseTypes,
    required this.missingExpenseTypes,
    required this.cogsLines,
    required this.cogsComplete,
    required this.expensesComplete,
    required this.wasteComplete,
    required this.isComplete,
    required this.blockers,
  });

  final int year;
  final int month;
  final String status;
  final Decimal revenue;
  final Decimal cogs;
  final Decimal operatingExpenses;
  final Decimal tax;
  final Decimal qualifyingWaste;
  final Decimal monthlyResult;
  final Decimal openingAccumulatedLoss;
  final Decimal lossRecovered;
  final Decimal closingAccumulatedLoss;
  final Decimal profitAfterLossRecovery;
  final Map<String, Decimal> expenseTotals;
  final List<String> recordedExpenseTypes;
  final List<String> missingExpenseTypes;
  final List<Map<String, Object?>> cogsLines;
  final bool cogsComplete;
  final bool expensesComplete;
  final bool wasteComplete;
  final bool isComplete;
  final List<String> blockers;
}

class LocalFinanceRepository {
  /// Creates a permission-enforcing finance repository. See
  /// [LocalInventoryRepository] for the actor-resolution contract.
  LocalFinanceRepository(
    this._localDatabase, {
    LocalAuthorizationService? authorization,
    ActorContext? Function()? fallbackActor,
  }) : _authorization =
           authorization ??
           LocalAuthorizationService(
             _localDatabase,
             fallbackActor: fallbackActor,
           );

  /// Internal delegation constructor, same contract as
  /// [LocalInventoryRepository.delegated].
  LocalFinanceRepository.delegated(this._localDatabase, this._authorization)
    : _enforce = false;

  final LocalDatabase _localDatabase;
  final LocalAuthorizationService _authorization;
  bool _enforce = true;

  Future<void> _guard(String permission) async {
    if (!_enforce) return;
    await _authorization.require(permission);
  }

  static const List<String> requiredExpenseTypes = [
    'LABOR',
    'ELECTRICITY',
    'MAINTENANCE',
    'OTHER_INDUSTRIAL',
  ];

  Future<LocalMonthlyProfitResult> calculateMonthlyProfit({
    required int year,
    required int month,
    bool persist = false,
    String? calculatedBy,
  }) async {
    await _guard(
      persist ? LocalPermissions.financeManage : LocalPermissions.financeView,
    );
    return _calculate(
      _localDatabase.database,
      year: year,
      month: month,
      persist: persist,
      calculatedBy: calculatedBy,
    );
  }

  Future<LocalMonthlyProfitResult> finalizeMonthlyProfit({
    required int year,
    required int month,
    String? finalizedBy,
  }) async {
    await _guard(LocalPermissions.financeManage);
    _validatePeriod(year, month);
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final existing = await txn.query(
        'monthly_profit_periods',
        columns: ['status'],
        where: 'year = ? AND month = ?',
        whereArgs: [year, month],
        limit: 1,
      );
      if (existing.isNotEmpty && existing.first['status'] == 'FINALIZED') {
        throw StateError('This month is already finalized.');
      }
      final earlierDraft = await txn.query(
        'monthly_profit_periods',
        columns: ['id'],
        where: 'status = ? AND (year < ? OR (year = ? AND month < ?))',
        whereArgs: ['DRAFT', year, year, month],
        limit: 1,
      );
      if (earlierDraft.isNotEmpty) {
        throw StateError(
          'Finalize earlier draft months first so accumulated losses are not skipped.',
        );
      }
      final laterFinalized = await txn.query(
        'monthly_profit_periods',
        columns: ['id'],
        where: 'status = ? AND (year > ? OR (year = ? AND month > ?))',
        whereArgs: ['FINALIZED', year, year, month],
        limit: 1,
      );
      if (laterFinalized.isNotEmpty) {
        throw StateError(
          'Reopen later finalized months before finalizing an earlier month.',
        );
      }
      final result = await _calculate(
        txn,
        year: year,
        month: month,
        persist: true,
        calculatedBy: finalizedBy,
      );
      if (!result.isComplete) {
        throw StateError(
          'The monthly result is incomplete and cannot be finalized. '
          '${result.blockers.join(' ')}',
        );
      }
      final now = DateTime.now().toUtc().toIso8601String();
      final updated = await txn.update(
        'monthly_profit_periods',
        {
          'status': 'FINALIZED',
          'finalized_at': now,
          'finalized_by': finalizedBy,
          'is_complete': 1,
        },
        where: 'year = ? AND month = ? AND status = ?',
        whereArgs: [year, month, 'DRAFT'],
      );
      if (updated != 1) {
        throw StateError('Only a draft monthly result can be finalized.');
      }
      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': finalizedBy,
        'action': 'MONTHLY_PROFIT_FINALIZED',
        'entity_type': 'MONTHLY_PROFIT_PERIOD',
        'entity_id': '$year-${month.toString().padLeft(2, '0')}',
        'details_json':
            '{"revenue":"${result.revenue}","cogs":"${result.cogs}",'
            '"operatingExpenses":"${result.operatingExpenses}",'
            '"qualifyingWaste":"${result.qualifyingWaste}",'
            '"closingAccumulatedLoss":"${result.closingAccumulatedLoss}"}',
        'occurred_at': now,
      });
      await _refreshLaterDrafts(txn, year: year, month: month);
      return _calculate(txn, year: year, month: month);
    });
  }

  Future<void> reopenMonthlyProfit({
    required int year,
    required int month,
    required String reason,
    String? reopenedBy,
  }) async {
    await _guard(LocalPermissions.financeManage);
    _validatePeriod(year, month);
    final normalizedReason = reason.trim();
    if (normalizedReason.isEmpty) {
      throw StateError('A reopening reason is required.');
    }
    final db = _localDatabase.database;
    await db.transaction((txn) async {
      final laterFinalized = await txn.query(
        'monthly_profit_periods',
        columns: ['id'],
        where: 'status = ? AND (year > ? OR (year = ? AND month > ?))',
        whereArgs: ['FINALIZED', year, year, month],
        limit: 1,
      );
      if (laterFinalized.isNotEmpty) {
        throw StateError(
          'Reopen later finalized months before reopening an earlier month.',
        );
      }
      final updated = await txn.update(
        'monthly_profit_periods',
        {'status': 'DRAFT', 'finalized_at': null, 'finalized_by': reopenedBy},
        where: 'year = ? AND month = ? AND status = ?',
        whereArgs: [year, month, 'FINALIZED'],
      );
      if (updated != 1) {
        throw StateError('Only a finalized month can be reopened.');
      }
      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': reopenedBy,
        'action': 'MONTHLY_PROFIT_REOPENED',
        'entity_type': 'MONTHLY_PROFIT_PERIOD',
        'entity_id': '$year-${month.toString().padLeft(2, '0')}',
        'details_json': '{"reason":${_jsonString(normalizedReason)}}',
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _refreshLaterDrafts(txn, year: year, month: month);
    });
  }

  Future<LocalMonthlyProfitResult?> latestFinalizedBefore({
    required int year,
    required int month,
  }) async {
    await _guard(LocalPermissions.financeView);
    final rows = await _localDatabase.database.query(
      'monthly_profit_periods',
      where: 'status = ? AND (year < ? OR (year = ? AND month < ?))',
      whereArgs: ['FINALIZED', year, year, month],
      orderBy: 'year DESC, month DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return calculateMonthlyProfit(
      year: rows.first['year']! as int,
      month: rows.first['month']! as int,
    );
  }

  Future<void> _refreshLaterDrafts(
    DatabaseExecutor db, {
    required int year,
    required int month,
  }) async {
    final drafts = await db.query(
      'monthly_profit_periods',
      columns: ['year', 'month'],
      where: 'status = ? AND (year > ? OR (year = ? AND month > ?))',
      whereArgs: ['DRAFT', year, year, month],
      orderBy: 'year ASC, month ASC',
    );
    for (final draft in drafts) {
      await _calculate(
        db,
        year: draft['year']! as int,
        month: draft['month']! as int,
        persist: true,
      );
    }
  }

  Future<LocalMonthlyProfitResult> _calculate(
    DatabaseExecutor db, {
    required int year,
    required int month,
    bool persist = false,
    String? calculatedBy,
  }) async {
    _validatePeriod(year, month);
    final start = DateTime.utc(year, month, 1);
    final end = DateTime.utc(year, month + 1, 1);
    final startDate = _dateOnly(start);
    final endDate = _dateOnly(end);

    final blockers = <String>[];
    final shipmentRows = await db.rawQuery(
      '''
      SELECT sl.id, sl.product_id, sl.quantity_decimal, sl.revenue_decimal,
             s.shipment_date
      FROM shipment_lines sl
      JOIN shipments s ON s.id = sl.shipment_id
      JOIN sales_orders o ON o.id = s.order_id
      WHERE s.shipment_date >= ? AND s.shipment_date < ?
        AND o.status IN ('CONFIRMED', 'COMPLETED')
      ORDER BY s.shipment_date, s.posted_at, sl.sequence
      ''',
      [startDate, endDate],
    );

    var revenue = Decimal.zero;
    var cogs = Decimal.zero;
    var cogsComplete = true;
    final cogsLines = <Map<String, Object?>>[];
    for (final row in shipmentRows) {
      final quantity = Decimal.parse(row['quantity_decimal']! as String);
      revenue += Decimal.parse(row['revenue_decimal']! as String);
      final snapshot = await db.query(
        'production_cost_snapshots',
        columns: ['unit_cost_decimal', 'effective_at'],
        where: 'product_id = ? AND substr(effective_at, 1, 10) <= ?',
        whereArgs: [row['product_id'], row['shipment_date']],
        orderBy: 'effective_at DESC, created_at DESC',
        limit: 1,
      );
      if (snapshot.isEmpty) {
        cogsComplete = false;
        continue;
      }
      final unitCost = Decimal.parse(
        snapshot.first['unit_cost_decimal']! as String,
      );
      final lineCogs = _money(quantity * unitCost);
      cogs += lineCogs;
      cogsLines.add({
        'shipment_line_id': row['id'],
        'product_id': row['product_id'],
        'shipped_quantity_decimal': quantity.toString(),
        'persisted_material_cost_per_unit_decimal': unitCost.toString(),
        'cogs_decimal': lineCogs.toString(),
      });
    }
    if (!cogsComplete) {
      blockers.add(
        'No authoritative local production cost snapshot exists for one or more '
        'shipped products on the shipment date; cost of goods sold cannot be '
        'calculated.',
      );
    }

    final expenses = await db.query(
      'monthly_expenses',
      where: 'year = ? AND month = ? AND status = ? AND expense_type <> ?',
      whereArgs: [year, month, 'ACTIVE', 'WATER'],
    );
    final expenseTotals = <String, Decimal>{
      'LABOR': Decimal.zero,
      'ELECTRICITY': Decimal.zero,
      'MAINTENANCE': Decimal.zero,
      'OTHER_INDUSTRIAL': Decimal.zero,
      'TAX': Decimal.zero,
    };
    final recorded = <String>{};
    var expensesComplete = true;
    for (final row in expenses) {
      final type = row['expense_type']! as String;
      if (!expenseTotals.containsKey(type)) continue;
      final treatment = row['profit_treatment']! as String;
      if (treatment == 'REVIEW') {
        expensesComplete = false;
        blockers.add(
          'An expense for $type requires an explicit profit classification.',
        );
        continue;
      }
      recorded.add(type);
      if (treatment == 'EXCLUDED') continue;
      final amount = Decimal.parse(row['amount_decimal']! as String);
      expenseTotals[type] = expenseTotals[type]! + amount;
    }
    final missingExpenses = requiredExpenseTypes
        .where((type) => !recorded.contains(type))
        .toList();
    if (missingExpenses.isNotEmpty) {
      expensesComplete = false;
      blockers.add(
        'Missing confirmed expense entries: ${missingExpenses.join(', ')}.',
      );
    }
    final operatingExpenses =
        expenseTotals['LABOR']! +
        expenseTotals['ELECTRICITY']! +
        expenseTotals['MAINTENANCE']! +
        expenseTotals['OTHER_INDUSTRIAL']!;

    final wasteRows = await db.rawQuery(
      '''
      SELECT w.total_cost_decimal, w.valuation_status
      FROM production_material_waste w
      WHERE substr(w.occurred_at, 1, 10) >= ?
        AND substr(w.occurred_at, 1, 10) < ?
        AND w.qualifies_for_profit = 1
        AND NOT EXISTS (
          SELECT 1 FROM production_material_waste r
          WHERE r.reversal_of = w.id
        )
      ''',
      [startDate, endDate],
    );
    var qualifyingWaste = Decimal.zero;
    var wasteComplete = true;
    for (final row in wasteRows) {
      if (row['valuation_status'] != 'VALUED' ||
          row['total_cost_decimal'] == null) {
        wasteComplete = false;
        continue;
      }
      qualifyingWaste += Decimal.parse(row['total_cost_decimal']! as String);
    }
    if (!wasteComplete) {
      blockers.add(
        'A qualifying waste record has no valid last-purchase-cost valuation.',
      );
    }

    final previous = await db.query(
      'monthly_profit_periods',
      where: 'status = ? AND (year < ? OR (year = ? AND month < ?))',
      whereArgs: ['FINALIZED', year, year, month],
      orderBy: 'year DESC, month DESC',
      limit: 1,
    );
    final openingLoss = previous.isEmpty
        ? Decimal.zero
        : Decimal.parse(
            previous.first['closing_accumulated_loss_decimal']! as String,
          );

    final rawResult = _money(
      revenue - cogs - operatingExpenses - qualifyingWaste,
    );
    final lossRecovered = rawResult > Decimal.zero
        ? _minMoney(rawResult, openingLoss)
        : Decimal.zero;
    final closingLoss = rawResult > Decimal.zero
        ? _money(openingLoss - lossRecovered)
        : _money(openingLoss + rawResult.abs());
    final profitAfterRecovery = rawResult > Decimal.zero
        ? _money(rawResult - lossRecovered)
        : Decimal.zero;

    final existing = await db.query(
      'monthly_profit_periods',
      columns: ['id', 'status'],
      where: 'year = ? AND month = ?',
      whereArgs: [year, month],
      limit: 1,
    );
    final status = existing.isEmpty
        ? 'DRAFT'
        : existing.first['status']! as String;
    if (persist) {
      if (status == 'FINALIZED') {
        throw StateError(
          'This monthly result is finalized. Reopen it before recalculating.',
        );
      }
      await _persist(
        db,
        existingId: existing.isEmpty ? null : existing.first['id']! as String,
        year: year,
        month: month,
        revenue: revenue,
        cogs: cogs,
        operatingExpenses: operatingExpenses,
        tax: expenseTotals['TAX']!,
        qualifyingWaste: qualifyingWaste,
        monthlyResult: rawResult,
        openingLoss: openingLoss,
        lossRecovered: lossRecovered,
        closingLoss: closingLoss,
        profitAfterRecovery: profitAfterRecovery,
        isComplete: cogsComplete && expensesComplete && wasteComplete,
        cogsLines: cogsLines,
        calculatedBy: calculatedBy,
      );
    }

    return LocalMonthlyProfitResult(
      year: year,
      month: month,
      status: status,
      revenue: _money(revenue),
      cogs: _money(cogs),
      operatingExpenses: _money(operatingExpenses),
      tax: _money(expenseTotals['TAX']!),
      qualifyingWaste: _money(qualifyingWaste),
      monthlyResult: rawResult,
      openingAccumulatedLoss: _money(openingLoss),
      lossRecovered: lossRecovered,
      closingAccumulatedLoss: closingLoss,
      profitAfterLossRecovery: profitAfterRecovery,
      expenseTotals: {
        for (final entry in expenseTotals.entries)
          entry.key: _money(entry.value),
      },
      recordedExpenseTypes: recorded.toList()..sort(),
      missingExpenseTypes: missingExpenses,
      cogsLines: cogsLines,
      cogsComplete: cogsComplete,
      expensesComplete: expensesComplete,
      wasteComplete: wasteComplete,
      isComplete: cogsComplete && expensesComplete && wasteComplete,
      blockers: blockers,
    );
  }

  Future<void> _persist(
    DatabaseExecutor db, {
    required String? existingId,
    required int year,
    required int month,
    required Decimal revenue,
    required Decimal cogs,
    required Decimal operatingExpenses,
    required Decimal tax,
    required Decimal qualifyingWaste,
    required Decimal monthlyResult,
    required Decimal openingLoss,
    required Decimal lossRecovered,
    required Decimal closingLoss,
    required Decimal profitAfterRecovery,
    required bool isComplete,
    required List<Map<String, Object?>> cogsLines,
    String? calculatedBy,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final periodId = existingId ?? _newId();
    final values = {
      'year': year,
      'month': month,
      'status': 'DRAFT',
      'revenue_decimal': _money(revenue).toStringAsFixed(2),
      'cogs_decimal': _money(cogs).toStringAsFixed(2),
      'operating_expenses_decimal': _money(operatingExpenses)
          .toStringAsFixed(2),
      'tax_decimal': _money(tax).toStringAsFixed(2),
      'qualifying_scrap_decimal': _money(qualifyingWaste).toStringAsFixed(2),
      'monthly_result_decimal': _money(monthlyResult).toStringAsFixed(2),
      'opening_accumulated_loss_decimal': _money(openingLoss)
          .toStringAsFixed(2),
      'loss_recovered_decimal': _money(lossRecovered).toStringAsFixed(2),
      'closing_accumulated_loss_decimal': _money(closingLoss)
          .toStringAsFixed(2),
      'profit_after_loss_recovery_decimal': _money(profitAfterRecovery)
          .toStringAsFixed(2),
      'is_complete': isComplete ? 1 : 0,
    };
    if (existingId == null) {
      await db.insert('monthly_profit_periods', {
        'id': periodId,
        ...values,
        'finalized_at': null,
        'finalized_by': null,
      });
    } else {
      await db.update(
        'monthly_profit_periods',
        values,
        where: 'id = ?',
        whereArgs: [periodId],
      );
    }
    await db.delete(
      'monthly_profit_cogs_lines',
      where: 'period_id = ?',
      whereArgs: [periodId],
    );
    for (final line in cogsLines) {
      await db.insert('monthly_profit_cogs_lines', {
        'id': _newId(),
        'period_id': periodId,
        ...line,
      });
    }
    await db.insert('audit_events', {
      'id': _newId(),
      'actor_id': calculatedBy,
      'action': 'MONTHLY_PROFIT_CALCULATED',
      'entity_type': 'MONTHLY_PROFIT_PERIOD',
      'entity_id': periodId,
      'details_json':
          '{"year":$year,"month":$month,"complete":${isComplete ? 'true' : 'false'}}',
      'occurred_at': now,
    });
  }

  void _validatePeriod(int year, int month) {
    if (year < 2020 || year > 2100 || month < 1 || month > 12) {
      throw ArgumentError('Select a valid year and month.');
    }
  }

  Decimal _money(Decimal value) => Decimal.parse(value.toStringAsFixed(2));

  Decimal _minMoney(Decimal left, Decimal right) =>
      left < right ? _money(left) : _money(right);

  String _dateOnly(DateTime value) => value.toIso8601String().substring(0, 10);

  String _jsonString(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
