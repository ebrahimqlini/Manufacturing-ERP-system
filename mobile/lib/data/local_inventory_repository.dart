import 'dart:convert';
import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';

import '../services/auto_sync_scheduler.dart';
import '../services/local_authorization.dart';
import '../services/local_permissions.dart';
import 'local_database.dart';

class LocalStockEntry {
  const LocalStockEntry({
    required this.productId,
    required this.locationId,
    required this.baseUnitCode,
    required this.quantityDelta,
  });

  final String productId;
  final String locationId;
  final String baseUnitCode;
  final Decimal quantityDelta;
}

class LocalInventoryRepository {
  /// Creates a permission-enforcing repository.
  ///
  /// Every public call requires an authorized actor: an explicit per-call
  /// actor, the interactive actor held by [authorization]'s holder, or the
  /// [fallbackActor] supplied at construction (test harnesses only). Without
  /// any of these the call is rejected.
  LocalInventoryRepository(
    this._localDatabase, {
    LocalAuthorizationService? authorization,
    ActorContext? Function()? fallbackActor,
  }) : _authorization =
           authorization ??
           LocalAuthorizationService(
             _localDatabase,
             fallbackActor: fallbackActor,
           );

  /// Internal delegation constructor used only by higher-level repositories
  /// that have already enforced permissions at their own public entrypoints
  /// (for example, a purchase receipt implies the inventory movement). Never
  /// expose this variant through UI or service wiring.
  LocalInventoryRepository.delegated(this._localDatabase, this._authorization)
    : _enforce = false;

  final LocalDatabase _localDatabase;
  final LocalAuthorizationService _authorization;
  bool _enforce = true;

  Future<ActorContext?> _guard(String permission) async {
    if (!_enforce) return null;
    return _authorization.require(permission);
  }

  Future<String> postMovement({
    required String reference,
    required String movementType,
    required DateTime postedAt,
    required List<LocalStockEntry> entries,
    required String reason,
    String? actorId,
    String? originEventId,
    String? reversalOf,
  }) async {
    await _guard(LocalPermissions.inventoryWrite);
    return _localDatabase.database.transaction(
      (transaction) => postMovementInTransaction(
        transaction,
        reference: reference,
        movementType: movementType,
        postedAt: postedAt,
        entries: entries,
        reason: reason,
        actorId: actorId,
        originEventId: originEventId,
        reversalOf: reversalOf,
      ),
    );
  }

  /// Posts a movement using an existing [transaction].
  ///
  /// Authorization happens once at the public boundary: [postMovement] for a
  /// direct call, or the higher-level repository that opened [transaction]
  /// (which uses the delegated constructor). This entry point deliberately
  /// does not re-check permissions, because an authorization lookup opens a
  /// query on the same connection that [transaction] already holds. That
  /// nested access would deadlock under SQLite.
  Future<String> postMovementInTransaction(
    Transaction transaction, {
    required String reference,
    required String movementType,
    required DateTime postedAt,
    required List<LocalStockEntry> entries,
    required String reason,
    String? actorId,
    String? originEventId,
    String? reversalOf,
  }) async {
    final normalizedEntries = _validateEntries(
      movementType: movementType,
      entries: entries,
      reason: reason,
      reversalOf: reversalOf,
    );
    final movementId = _newId();
    final timestamp = postedAt.toUtc().toIso8601String();
    final payload = jsonEncode({
      'reference': reference,
      'movementType': movementType,
      'postedAt': timestamp,
      'reason': reason.trim(),
      'reversalOf': reversalOf,
      'entries': normalizedEntries
          .map(
            (entry) => {
              'productId': entry.productId,
              'locationId': entry.locationId,
              'baseUnitCode': entry.baseUnitCode,
              'quantityDelta': entry.quantityDelta.toString(),
            },
          )
          .toList(),
    });

    if (originEventId != null) {
      final previous = await transaction.query(
        'stock_movements',
        columns: ['id', 'payload_json'],
        where: 'origin_event_id = ?',
        whereArgs: [originEventId],
        limit: 1,
      );
      if (previous.isNotEmpty) {
        if (previous.first['payload_json'] == payload) {
          return previous.first['id']! as String;
        }
        throw StateError('A source event was replayed with different data.');
      }
    }

    final duplicateReference = await transaction.query(
      'stock_movements',
      columns: ['id'],
      where: 'reference = ?',
      whereArgs: [reference],
      limit: 1,
    );
    if (duplicateReference.isNotEmpty) {
      throw StateError('A stock movement already uses this reference.');
    }

    await _validateStock(transaction, normalizedEntries);
    if (reversalOf != null) {
      await _validateReversal(transaction, reversalOf, normalizedEntries);
    }

    await transaction.insert('stock_movements', {
      'id': movementId,
      'reference': reference,
      'movement_type': movementType,
      'posted_at': timestamp,
      'actor_id': actorId,
      'origin_event_id': originEventId,
      'reversal_of': reversalOf,
      'reason': reason.trim(),
      'payload_json': payload,
    });

    for (var index = 0; index < normalizedEntries.length; index++) {
      final entry = normalizedEntries[index];
      await transaction.insert('stock_ledger_entries', {
        'id': _newId(),
        'movement_id': movementId,
        'sequence': index,
        'product_id': entry.productId,
        'location_id': entry.locationId,
        'base_unit_code': entry.baseUnitCode,
        'quantity_delta_decimal': entry.quantityDelta.toString(),
      });
    }

    final auditId = _newId();
    await transaction.insert('audit_events', {
      'id': auditId,
      'actor_id': actorId,
      'action': 'STOCK_MOVEMENT_POSTED',
      'entity_type': 'STOCK_MOVEMENT',
      'entity_id': movementId,
      'details_json': payload,
      'occurred_at': timestamp,
    });

    await transaction.insert('sync_journal', {
      'operation_id': _newId(),
      'entity_type': 'STOCK_MOVEMENT',
      'entity_id': movementId,
      'operation_type': 'CREATE',
      'payload_version': 1,
      'payload_json': payload,
      'state': 'PENDING',
      'created_at': timestamp,
      'updated_at': timestamp,
    });

    await transaction.rawUpdate(
      "UPDATE sync_state SET status = 'PENDING', last_error = NULL WHERE id = 1",
    );
    await AutoSyncScheduler.requestSync();
    return movementId;
  }

  Future<Decimal> balanceFor({
    required String productId,
    required String locationId,
  }) async {
    await _guard(LocalPermissions.inventoryRead);
    final entries = await _localDatabase.database.query(
      'stock_ledger_entries',
      columns: ['quantity_delta_decimal'],
      where: 'product_id = ? AND location_id = ?',
      whereArgs: [productId, locationId],
    );
    return entries.fold<Decimal>(
      Decimal.zero,
      (total, row) =>
          total + Decimal.parse(row['quantity_delta_decimal']! as String),
    );
  }

  List<LocalStockEntry> _validateEntries({
    required String movementType,
    required List<LocalStockEntry> entries,
    required String reason,
    required String? reversalOf,
  }) {
    const movementTypes = {
      'OPENING',
      'RECEIPT',
      'ISSUE',
      'TRANSFER',
      'ADJUSTMENT',
      'REVERSAL',
    };
    if (!movementTypes.contains(movementType)) {
      throw ArgumentError.value(movementType, 'movementType');
    }
    if (entries.isEmpty) {
      throw ArgumentError('A movement must contain entries.');
    }
    if (movementType == 'REVERSAL' && reversalOf == null) {
      throw ArgumentError('A reversal must identify the movement it reverses.');
    }
    if (movementType != 'REVERSAL' && reversalOf != null) {
      throw ArgumentError('Only a reversal may identify a reversed movement.');
    }
    if ((movementType == 'ADJUSTMENT' || movementType == 'REVERSAL') &&
        reason.trim().isEmpty) {
      throw ArgumentError(
        'A reason is required for adjustments and reversals.',
      );
    }

    final seenLocations = <String>{};
    final normalized = <LocalStockEntry>[];
    for (final entry in entries) {
      final quantity = entry.quantityDelta;
      if (quantity == Decimal.zero ||
          quantity.scale > 12 ||
          quantity.precision > 30) {
        throw ArgumentError(
          'Quantity must be non-zero and within 30,12 precision.',
        );
      }
      final locationKey = '${entry.productId}\u0000${entry.locationId}';
      if (!seenLocations.add(locationKey)) {
        throw ArgumentError(
          'A product/location may appear only once per movement.',
        );
      }
      if (movementType == 'OPENING' || movementType == 'RECEIPT') {
        if (quantity < Decimal.zero) {
          throw ArgumentError('$movementType quantities must be positive.');
        }
      } else if (movementType == 'ISSUE' && quantity > Decimal.zero) {
        throw ArgumentError('Issue quantities must be negative.');
      }
      normalized.add(entry);
    }

    if (movementType == 'TRANSFER') _validateTransfer(normalized);
    return normalized;
  }

  void _validateTransfer(List<LocalStockEntry> entries) {
    final byProduct = <String, List<Decimal>>{};
    for (final entry in entries) {
      byProduct.putIfAbsent(entry.productId, () => []).add(entry.quantityDelta);
    }
    for (final quantities in byProduct.values) {
      if (quantities.length != 2 ||
          quantities[0] + quantities[1] != Decimal.zero ||
          (quantities[0] < Decimal.zero) == (quantities[1] < Decimal.zero)) {
        throw ArgumentError(
          'Each transferred product requires equal positive and negative legs.',
        );
      }
    }
  }

  Future<void> _validateStock(
    Transaction transaction,
    List<LocalStockEntry> entries,
  ) async {
    final deltas = <String, Decimal>{};
    final references = <String, LocalStockEntry>{};
    for (final entry in entries) {
      final key = '${entry.productId}\u0000${entry.locationId}';
      deltas.update(
        key,
        (value) => value + entry.quantityDelta,
        ifAbsent: () => entry.quantityDelta,
      );
      references[key] = entry;
    }

    for (final item in deltas.entries) {
      if (item.value >= Decimal.zero) continue;
      final entry = references[item.key]!;
      final rows = await transaction.query(
        'stock_ledger_entries',
        columns: ['quantity_delta_decimal'],
        where: 'product_id = ? AND location_id = ?',
        whereArgs: [entry.productId, entry.locationId],
      );
      final balance = rows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_delta_decimal']! as String),
      );
      if (balance + item.value < Decimal.zero) {
        throw StateError(
          'Insufficient stock for product ${entry.productId} at '
          '${entry.locationId}: available $balance ${entry.baseUnitCode}, '
          'required ${-item.value} ${entry.baseUnitCode}.',
        );
      }
    }
  }

  Future<void> _validateReversal(
    Transaction transaction,
    String originalMovementId,
    List<LocalStockEntry> reversalEntries,
  ) async {
    final original = await transaction.query(
      'stock_movements',
      columns: ['movement_type'],
      where: 'id = ?',
      whereArgs: [originalMovementId],
      limit: 1,
    );
    if (original.isEmpty || original.first['movement_type'] == 'REVERSAL') {
      throw StateError('Only an existing original movement may be reversed.');
    }
    final priorReversal = await transaction.query(
      'stock_movements',
      columns: ['id'],
      where: 'reversal_of = ?',
      whereArgs: [originalMovementId],
      limit: 1,
    );
    if (priorReversal.isNotEmpty) {
      throw StateError('A stock movement may only be reversed once.');
    }

    final originalEntries = await transaction.query(
      'stock_ledger_entries',
      columns: [
        'product_id',
        'location_id',
        'base_unit_code',
        'quantity_delta_decimal',
      ],
      where: 'movement_id = ?',
      whereArgs: [originalMovementId],
    );
    if (originalEntries.length != reversalEntries.length) {
      throw StateError('A reversal must exactly negate the original entries.');
    }
    for (final row in originalEntries) {
      final inverse = reversalEntries.where(
        (entry) =>
            entry.productId == row['product_id'] &&
            entry.locationId == row['location_id'] &&
            entry.baseUnitCode == row['base_unit_code'],
      );
      if (inverse.length != 1 ||
          inverse.single.quantityDelta !=
              -Decimal.parse(row['quantity_delta_decimal']! as String)) {
        throw StateError(
          'A reversal must exactly negate the original entries.',
        );
      }
    }
  }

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
