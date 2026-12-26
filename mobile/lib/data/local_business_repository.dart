import 'dart:convert';
import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';

import '../services/auto_sync_scheduler.dart';
import '../services/local_authorization.dart';
import '../services/local_permissions.dart';
import 'local_inventory_repository.dart';
import 'local_database.dart';
import 'local_finance_repository.dart';
import '../validation/contact_validation.dart';

class LocalProduct {
  const LocalProduct({
    required this.id,
    required this.sku,
    required this.name,
    required this.categoryId,
    required this.baseUnitId,
    this.description = '',
    this.active = true,
    this.published = false,
    this.publishedPrice,
    this.imagePath,
    this.yieldOutput,
    this.packagePieces,
    this.isRaw = false,
    required this.updatedAt,
  });

  final String id;
  final String sku;
  final String name;
  final String categoryId;
  final String baseUnitId;
  final String description;
  final bool active;
  final bool published;
  final String? publishedPrice;

  /// Absolute path to the product photo inside the app documents folder, or
  /// null when the owner did not attach one.
  final String? imagePath;

  /// Finished units produced by one unit of this raw material, entered by the
  /// owner (for example: one roll yields 250 cartons), or null when unknown.
  final Decimal? yieldOutput;

  /// Loose pieces inside one base unit of this packaged product, entered by
  /// the owner (for example: one carton holds 250 cups), or null when unknown.
  final Decimal? packagePieces;

  /// True only for names the owner added to Setup → Raw materials. A yield on
  /// an ordinary product does not make it a purchasable raw material.
  final bool isRaw;
  final DateTime updatedAt;

  factory LocalProduct.fromRow(Map<String, Object?> row) {
    final yieldText = row['yield_output_decimal'] as String?;
    final piecesText = row['package_pieces_decimal'] as String?;
    return LocalProduct(
      id: row['id'] as String,
      sku: row['sku'] as String,
      name: row['name'] as String,
      categoryId: row['category_id'] as String,
      baseUnitId: row['base_unit_id'] as String,
      description: row['description'] as String? ?? '',
      active: (row['active'] as int? ?? 1) == 1,
      published: (row['published'] as int? ?? 0) == 1,
      publishedPrice: row['published_price'] as String?,
      imagePath: row['image_path'] as String?,
      yieldOutput: yieldText == null ? null : Decimal.parse(yieldText),
      packagePieces: piecesText == null ? null : Decimal.parse(piecesText),
      isRaw: (row['is_raw'] as int? ?? 0) == 1,
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }
}

class LocalSupplier {
  const LocalSupplier({
    required this.id,
    required this.code,
    required this.name,
    required this.phone,
    required this.email,
    required this.address,
    required this.active,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String code;
  final String name;
  final String phone;
  final String email;
  final String address;
  final bool active;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory LocalSupplier.fromRow(Map<String, Object?> row) {
    return LocalSupplier(
      id: row['id'] as String,
      code: row['code'] as String,
      name: row['name'] as String,
      phone: row['phone'] as String? ?? '',
      email: row['email'] as String? ?? '',
      address: row['address'] as String? ?? '',
      active: (row['active'] as int? ?? 1) == 1,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }
}

class LocalCustomer {
  const LocalCustomer({
    required this.id,
    required this.code,
    required this.name,
    required this.phone,
    required this.businessType,
    required this.address,
    required this.active,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String code;
  final String name;
  final String phone;

  /// What this customer does (cafe, coffee shop, restaurant, retail shop...).
  final String businessType;
  final String address;
  final bool active;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory LocalCustomer.fromRow(Map<String, Object?> row) {
    return LocalCustomer(
      id: row['id'] as String,
      code: row['code'] as String,
      name: row['name'] as String,
      phone: row['phone'] as String? ?? '',
      businessType: row['business_type'] as String? ?? '',
      address: row['address'] as String? ?? '',
      active: (row['active'] as int? ?? 1) == 1,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }
}

class LocalCategory {
  const LocalCategory({
    required this.id,
    required this.code,
    required this.name,
    required this.active,
  });

  final String id;
  final String code;
  final String name;
  final bool active;

  factory LocalCategory.fromRow(Map<String, Object?> row) {
    return LocalCategory(
      id: row['id'] as String,
      code: row['code'] as String,
      name: row['name'] as String,
      active: (row['active'] as int? ?? 1) == 1,
    );
  }
}

class LocalUnit {
  const LocalUnit({
    required this.id,
    required this.code,
    required this.name,
    required this.dimension,
  });

  final String id;
  final String code;
  final String name;
  final String dimension;

  factory LocalUnit.fromRow(Map<String, Object?> row) {
    return LocalUnit(
      id: row['id'] as String,
      code: row['code'] as String,
      name: row['name'] as String,
      dimension: row['dimension'] as String,
    );
  }
}

class LocalWarehouse {
  const LocalWarehouse({
    required this.id,
    required this.code,
    required this.name,
    required this.active,
  });

  final String id;
  final String code;
  final String name;
  final bool active;

  factory LocalWarehouse.fromRow(Map<String, Object?> row) {
    return LocalWarehouse(
      id: row['id'] as String,
      code: row['code'] as String,
      name: row['name'] as String,
      active: (row['active'] as int? ?? 1) == 1,
    );
  }
}

class LocalLocation {
  const LocalLocation({
    required this.id,
    required this.warehouseId,
    required this.warehouseName,
    required this.code,
    required this.name,
    required this.active,
  });

  final String id;
  final String warehouseId;
  final String warehouseName;
  final String code;
  final String name;
  final bool active;

  factory LocalLocation.fromRow(Map<String, Object?> row) {
    return LocalLocation(
      id: row['id'] as String,
      warehouseId: row['warehouse_id'] as String,
      warehouseName: row['warehouse_name'] as String? ?? '',
      code: row['code'] as String,
      name: row['name'] as String,
      active: (row['active'] as int? ?? 1) == 1,
    );
  }
}

/// A persisted stock balance for one product and storage location. It is
/// derived from the immutable stock ledger, never from a mutable quantity.
class LocalInventoryBalance {
  const LocalInventoryBalance({
    required this.productId,
    required this.sku,
    required this.productName,
    required this.baseUnitCode,
    this.baseUnitName = '',
    required this.locationId,
    required this.locationName,
    required this.warehouseName,
    required this.balance,
    this.unitCost,
    this.lastSupplierName = '',
  });

  final String productId;
  final String sku;
  final String productName;
  final String baseUnitCode;

  /// Human-readable unit name shown next to quantities; codes are internal.
  final String baseUnitName;
  final String locationId;
  final String locationName;
  final String warehouseName;
  final Decimal balance;

  /// Latest purchase cost per base unit, when a receipt has priced the product.
  final Decimal? unitCost;

  /// Supplier of the most recent receipt that set [unitCost].
  final String lastSupplierName;

  /// Quantity multiplied by [unitCost], or `null` while no cost is recorded.
  Decimal? get totalValue => unitCost == null ? null : balance * unitCost!;
}

class LocalPurchaseOrderLine {
  const LocalPurchaseOrderLine({
    required this.productId,
    required this.quantity,
    required this.unitPrice,
    this.receivedQuantity,
  });

  final String productId;
  final Decimal quantity;
  final Decimal unitPrice;

  /// Quantity already received against this order line, when read back from
  /// storage. Newly drafted lines leave this null and are treated as zero.
  final Decimal? receivedQuantity;

  Decimal get received => receivedQuantity ?? Decimal.zero;
  Decimal get remaining => quantity - received;
}

class LocalPurchaseReceiptLine {
  const LocalPurchaseReceiptLine({
    required this.productId,
    required this.quantity,
    required this.unitPrice,
  });

  final String productId;
  final Decimal quantity;
  final Decimal unitPrice;
}

class LocalPurchaseOrder {
  const LocalPurchaseOrder({
    required this.id,
    required this.supplierId,
    required this.reference,
    required this.orderDate,
    required this.status,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
    required this.lines,
  });

  final String id;
  final String supplierId;
  final String reference;
  final DateTime orderDate;
  final String status;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<LocalPurchaseOrderLine> lines;

  factory LocalPurchaseOrder.fromRow(
    Map<String, Object?> row,
    List<LocalPurchaseOrderLine> lines,
  ) {
    return LocalPurchaseOrder(
      id: row['id'] as String,
      supplierId: row['supplier_id'] as String,
      reference: row['reference'] as String,
      orderDate: DateTime.parse(row['order_date'] as String),
      status: row['status'] as String,
      notes: row['notes'] as String? ?? '',
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
      lines: lines,
    );
  }
}

class LocalProductionOperationSpec {
  const LocalProductionOperationSpec({
    required this.name,
    this.instructions = '',
    this.optional = false,
  });

  final String name;
  final String instructions;
  final bool optional;
}

/// One raw material line on a production order (the order's bill of
/// materials). [quantityPerUnit] is expressed in the raw material unit for
/// every one finished unit of the order product.
class LocalProductionComponentSpec {
  const LocalProductionComponentSpec({
    required this.productId,
    required this.quantityPerUnit,
  });

  final String productId;
  final Decimal quantityPerUnit;
}

class LocalSalesOrderLine {
  const LocalSalesOrderLine({
    required this.productId,
    required this.quantity,
    required this.unitPrice,
  });

  final String productId;
  final Decimal quantity;
  final Decimal unitPrice;
}

class LocalShipmentLine {
  const LocalShipmentLine({required this.orderLineId, required this.quantity});

  final String orderLineId;
  final Decimal quantity;
}

class LocalBusinessRepository {
  /// Creates a permission-enforcing repository. Every public method verifies
  /// an actor: the per-call actor (when provided), the interactive actor from
  /// [authorization]'s holder, or [fallbackActor] (test harnesses only). A
  /// call with no resolvable actor is rejected.
  ///
  /// Internally created [LocalInventoryRepository].delegated and
  /// [LocalFinanceRepository].delegated instances write within the already-
  /// authorized public flow, mirroring existing purchasing/receipt behavior.
  LocalBusinessRepository(
    this._localDatabase, {
    LocalAuthorizationService? authorization,
    ActorContext? Function()? fallbackActor,
  }) : _authorization =
           authorization ??
           LocalAuthorizationService(
             _localDatabase,
             fallbackActor: fallbackActor,
           );

  final LocalDatabase _localDatabase;
  final LocalAuthorizationService _authorization;

  Future<ActorContext> _guard(String permission) =>
      _authorization.require(permission);

  Future<ActorContext> _guardAll(List<String> permissions) =>
      _authorization.requireAll(permissions);

  Future<LocalProduct> upsertProduct({
    String? id,
    required String sku,
    required String name,
    required String categoryId,
    required String baseUnitId,
    String description = '',
    bool active = true,
    bool published = false,
    String? publishedPrice,
    String? imagePath,
    bool clearImage = false,
    Decimal? yieldOutput,
    Decimal? packagePieces,
    bool clearYield = false,
    bool clearPackagePieces = false,
    bool isRaw = false,
    ActorContext? actor,
  }) async {
    await _guardAll(
      published
          ? const [
              LocalPermissions.masterDataManage,
              LocalPermissions.catalogPublish,
            ]
          : const [LocalPermissions.masterDataManage],
    );
    if (yieldOutput != null && yieldOutput <= Decimal.zero) {
      throw StateError('The raw material yield must be a positive number.');
    }
    if (packagePieces != null && packagePieces <= Decimal.zero) {
      throw StateError('The package piece count must be a positive number.');
    }
    final db = _localDatabase.database;
    final now = DateTime.now().toUtc();
    final existingId =
        id ??
        (await db.query(
              'products',
              columns: ['id'],
              where: 'sku = ?',
              whereArgs: [sku],
              limit: 1,
            )).firstOrNull?['id']
            as String?;

    final productId = existingId ?? _newId();
    Map<String, Object?>? existingValues;
    if (existingId != null) {
      final existingRows = await db.query(
        'products',
        columns: [
          'image_path',
          'yield_output_decimal',
          'package_pieces_decimal',
        ],
        where: 'id = ?',
        whereArgs: [existingId],
        limit: 1,
      );
      existingValues = existingRows.firstOrNull;
    }
    final storedImage = existingValues?['image_path'] as String?;
    final storedYield = existingValues?['yield_output_decimal'] as String?;
    final storedPieces = existingValues?['package_pieces_decimal'] as String?;
    final row = {
      'id': productId,
      'source_id': null,
      'sku': sku,
      'name': name,
      'category_id': categoryId,
      'base_unit_id': baseUnitId,
      'description': description,
      'active': active ? 1 : 0,
      'published': published ? 1 : 0,
      'published_price': publishedPrice,
      'is_raw': isRaw ? 1 : 0,
      'image_path': clearImage ? null : (imagePath ?? storedImage),
      'yield_output_decimal': clearYield
          ? null
          : (yieldOutput?.toString() ?? storedYield),
      'package_pieces_decimal': clearPackagePieces
          ? null
          : (packagePieces?.toString() ?? storedPieces),
      'updated_at': now.toIso8601String(),
    };
    await db.insert(
      'products',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final saved = await db.query(
      'products',
      where: 'id = ?',
      whereArgs: [productId],
      limit: 1,
    );
    return LocalProduct.fromRow(saved.first);
  }

  Future<List<LocalProduct>> listProducts() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'products',
      orderBy: 'name ASC',
    );
    return rows.map(LocalProduct.fromRow).toList();
  }

  /// Adds a purchasable raw material from its name alone. The category, unit
  /// and SKU are generated so the owner never sees product-style fields. Raw
  /// materials are always weighed in kilograms (`KG` / كيلو).
  Future<LocalProduct> addRawMaterial({
    required String name,
    ActorContext? actor,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    final normalizedName = _requireMasterText(name, 'Raw material name');
    final db = _localDatabase.database;

    final categoryRows = await db.query(
      'product_categories',
      where: 'code = ?',
      whereArgs: ['RAW'],
      limit: 1,
    );
    final category = categoryRows.isEmpty
        ? await upsertCategory(code: 'RAW', name: 'المواد الخام')
        : LocalCategory.fromRow(categoryRows.first);

    final unitRows = await db.query(
      'units',
      where: 'code = ?',
      whereArgs: ['KG'],
      limit: 1,
    );
    final unit = unitRows.isEmpty
        ? await upsertUnit(code: 'KG', name: 'كيلو', dimension: 'MASS')
        : LocalUnit.fromRow(unitRows.first);

    final usedSkus = (await db.query(
      'products',
      columns: ['sku'],
    )).map((row) => row['sku'] as String).toList();
    return upsertProduct(
      sku: _nextRawMaterialSku(usedSkus),
      name: normalizedName,
      categoryId: category.id,
      baseUnitId: unit.id,
      isRaw: true,
    );
  }

  Future<LocalProduct> renameRawMaterial({
    required LocalProduct material,
    required String name,
  }) {
    return upsertProduct(
      id: material.id,
      sku: material.sku,
      name: _requireMasterText(name, 'Raw material name'),
      categoryId: material.categoryId,
      baseUnitId: material.baseUnitId,
      description: material.description,
      active: material.active,
      published: material.published,
      publishedPrice: material.publishedPrice,
      imagePath: material.imagePath,
      yieldOutput: material.yieldOutput,
      packagePieces: material.packagePieces,
      isRaw: true,
    );
  }

  String _nextRawMaterialSku(List<String> existingCodes) {
    final used = existingCodes.map((code) => code.toUpperCase()).toSet();
    final pattern = RegExp(r'^RAW-(\d+)$');
    var next = 1;
    for (final code in used) {
      final match = pattern.firstMatch(code);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = 'RAW-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = 'RAW-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  /// Enforces the same full-name and complete-phone rules as the UI, so no
  /// short name or partial phone can be stored directly in the offline DB.
  void _validateContact(String name, String phone) {
    final nameError = validatePersonNameKey(name);
    if (nameError != null) throw StateError(nameError);
    final phoneError = validatePhoneKey(phone, required: false);
    if (phoneError != null) throw StateError(phoneError);
  }

  Future<LocalSupplier> upsertSupplier({
    String? id,
    required String code,
    required String name,
    String phone = '',
    String email = '',
    String address = '',
    bool active = true,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    _validateContact(name, phone);
    final db = _localDatabase.database;
    final now = DateTime.now().toUtc();
    final existingId =
        id ??
        (await db.query(
              'suppliers',
              columns: ['id'],
              where: 'code = ?',
              whereArgs: [code],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final supplierId = existingId ?? _newId();
    final row = {
      'id': supplierId,
      'code': code,
      'name': name,
      'phone': phone,
      'email': email,
      'address': address,
      'active': active ? 1 : 0,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    };
    await db.insert(
      'suppliers',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final saved = await db.query(
      'suppliers',
      where: 'id = ?',
      whereArgs: [supplierId],
      limit: 1,
    );
    return LocalSupplier.fromRow(saved.first);
  }

  Future<List<LocalSupplier>> listSuppliers() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'suppliers',
      orderBy: 'name ASC',
    );
    return rows.map(LocalSupplier.fromRow).toList();
  }

  Future<LocalCustomer> upsertCustomer({
    String? id,
    required String code,
    required String name,
    String phone = '',
    String businessType = '',
    String address = '',
    bool active = true,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    _validateContact(name, phone);
    final db = _localDatabase.database;
    final now = DateTime.now().toUtc();
    final existingId =
        id ??
        (await db.query(
              'customers',
              columns: ['id'],
              where: 'code = ?',
              whereArgs: [code],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final customerId = existingId ?? _newId();
    final row = {
      'id': customerId,
      'code': code,
      'name': name,
      'phone': phone,
      // Legacy column kept only so older backups can still be restored.
      'email': '',
      'business_type': businessType,
      'address': address,
      'active': active ? 1 : 0,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    };
    await db.insert(
      'customers',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final saved = await db.query(
      'customers',
      where: 'id = ?',
      whereArgs: [customerId],
      limit: 1,
    );
    return LocalCustomer.fromRow(saved.first);
  }

  Future<List<LocalCustomer>> listCustomers() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'customers',
      orderBy: 'name ASC',
    );
    return rows.map(LocalCustomer.fromRow).toList();
  }

  Future<List<Map<String, Object?>>> listActiveLocations() async {
    await _guard(LocalPermissions.masterDataView);
    // The `default` location is an internal fallback for legacy receipts; the
    // owner never created it, so it must not appear in any selection list.
    return _localDatabase.database.rawQuery('''
      SELECT l.id, l.code, l.name, w.name AS warehouse_name
      FROM storage_locations l
      JOIN warehouses w ON w.id = l.warehouse_id
      WHERE l.active = 1 AND w.active = 1 AND l.id != 'default'
      ORDER BY w.name, l.name
    ''');
  }

  Future<List<LocalCategory>> listCategories() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'product_categories',
      orderBy: 'name ASC',
    );
    return rows.map(LocalCategory.fromRow).toList();
  }

  Future<LocalCategory> upsertCategory({
    String? id,
    required String code,
    required String name,
    bool active = true,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    final normalizedCode = _requireMasterText(code, 'Category code');
    final normalizedName = _requireMasterText(name, 'Category name');
    final db = _localDatabase.database;
    final existingId =
        id ??
        (await db.query(
              'product_categories',
              columns: ['id'],
              where: 'code = ?',
              whereArgs: [normalizedCode],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final categoryId = existingId ?? _newId();
    final values = {
      'code': normalizedCode,
      'name': normalizedName,
      'active': active ? 1 : 0,
    };
    if (existingId == null) {
      await db.insert('product_categories', {'id': categoryId, ...values});
    } else {
      await db.update(
        'product_categories',
        values,
        where: 'id = ?',
        whereArgs: [categoryId],
      );
    }
    final saved = await db.query(
      'product_categories',
      where: 'id = ?',
      whereArgs: [categoryId],
      limit: 1,
    );
    return LocalCategory.fromRow(saved.first);
  }

  Future<List<LocalUnit>> listUnits() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'units',
      orderBy: 'name ASC',
    );
    return rows.map(LocalUnit.fromRow).toList();
  }

  Future<LocalUnit> upsertUnit({
    String? id,
    required String code,
    required String name,
    required String dimension,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    final normalizedCode = _requireMasterText(code, 'Unit code');
    final normalizedName = _requireMasterText(name, 'Unit name');
    final normalizedDimension = _requireMasterText(dimension, 'Unit dimension');
    final db = _localDatabase.database;
    final existingId =
        id ??
        (await db.query(
              'units',
              columns: ['id'],
              where: 'code = ?',
              whereArgs: [normalizedCode],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final unitId = existingId ?? _newId();
    final values = {
      'code': normalizedCode,
      'name': normalizedName,
      'dimension': normalizedDimension,
    };
    if (existingId == null) {
      await db.insert('units', {'id': unitId, ...values});
    } else {
      await db.update('units', values, where: 'id = ?', whereArgs: [unitId]);
    }
    final saved = await db.query(
      'units',
      where: 'id = ?',
      whereArgs: [unitId],
      limit: 1,
    );
    return LocalUnit.fromRow(saved.first);
  }

  Future<List<LocalWarehouse>> listWarehouses() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.query(
      'warehouses',
      orderBy: 'name ASC',
    );
    return rows.map(LocalWarehouse.fromRow).toList();
  }

  Future<LocalWarehouse> upsertWarehouse({
    String? id,
    required String code,
    required String name,
    bool active = true,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    final normalizedCode = _requireMasterText(code, 'Warehouse code');
    final normalizedName = _requireMasterText(name, 'Warehouse name');
    final db = _localDatabase.database;
    final existingId =
        id ??
        (await db.query(
              'warehouses',
              columns: ['id'],
              where: 'code = ?',
              whereArgs: [normalizedCode],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final warehouseId = existingId ?? _newId();
    final values = {
      'code': normalizedCode,
      'name': normalizedName,
      'active': active ? 1 : 0,
    };
    if (existingId == null) {
      await db.insert('warehouses', {'id': warehouseId, ...values});
    } else {
      await db.update(
        'warehouses',
        values,
        where: 'id = ?',
        whereArgs: [warehouseId],
      );
    }
    final saved = await db.query(
      'warehouses',
      where: 'id = ?',
      whereArgs: [warehouseId],
      limit: 1,
    );
    return LocalWarehouse.fromRow(saved.first);
  }

  Future<List<LocalLocation>> listLocations() async {
    await _guard(LocalPermissions.masterDataView);
    final rows = await _localDatabase.database.rawQuery('''
      SELECT l.id, l.warehouse_id, w.name AS warehouse_name,
             l.code, l.name, l.active
      FROM storage_locations l
      JOIN warehouses w ON w.id = l.warehouse_id
      ORDER BY w.name, l.name
    ''');
    return rows.map(LocalLocation.fromRow).toList();
  }

  Future<LocalLocation> upsertLocation({
    String? id,
    required String warehouseId,
    required String code,
    required String name,
    bool active = true,
  }) async {
    await _guard(LocalPermissions.masterDataManage);
    final normalizedCode = _requireMasterText(code, 'Location code');
    final normalizedName = _requireMasterText(name, 'Location name');
    final db = _localDatabase.database;
    final warehouse = await db.query(
      'warehouses',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [warehouseId],
      limit: 1,
    );
    if (warehouse.isEmpty) {
      throw StateError('Select an existing warehouse for this location.');
    }
    final existingId =
        id ??
        (await db.query(
              'storage_locations',
              columns: ['id'],
              where: 'warehouse_id = ? AND code = ?',
              whereArgs: [warehouseId, normalizedCode],
              limit: 1,
            )).firstOrNull?['id']
            as String?;
    final locationId = existingId ?? _newId();
    final values = {
      'warehouse_id': warehouseId,
      'code': normalizedCode,
      'name': normalizedName,
      'active': active ? 1 : 0,
    };
    if (existingId == null) {
      await db.insert('storage_locations', {'id': locationId, ...values});
    } else {
      await db.update(
        'storage_locations',
        values,
        where: 'id = ?',
        whereArgs: [locationId],
      );
    }
    final saved = await db.rawQuery(
      '''
      SELECT l.id, l.warehouse_id, w.name AS warehouse_name,
             l.code, l.name, l.active
      FROM storage_locations l
      JOIN warehouses w ON w.id = l.warehouse_id
      WHERE l.id = ?
      ''',
      [locationId],
    );
    return LocalLocation.fromRow(saved.first);
  }

  /// The owner registers a warehouse and its storage position in one step.
  /// Older warehouses may own several locations; editing one only renames its
  /// first location so no existing stock ledger entry is orphaned.
  Future<LocalWarehouse> upsertWarehouseWithLocation({
    String? id,
    required String code,
    required String name,
    required String locationName,
    bool active = true,
  }) async {
    final warehouse = await upsertWarehouse(
      id: id,
      code: code,
      name: name,
      active: active,
    );
    final db = _localDatabase.database;
    final locationRows = await db.query(
      'storage_locations',
      columns: ['id', 'code'],
      where: 'warehouse_id = ?',
      whereArgs: [warehouse.id],
      orderBy: 'name ASC',
      limit: 1,
    );
    final existing = locationRows.firstOrNull;
    final usedCodes = (await db.query(
      'storage_locations',
      columns: ['code'],
    )).map((row) => row['code'] as String).toList();
    await upsertLocation(
      id: existing?['id'] as String?,
      warehouseId: warehouse.id,
      code: existing?['code'] as String? ?? _nextLocationCode(usedCodes),
      name: locationName,
      active: active,
    );
    return warehouse;
  }

  String _nextLocationCode(List<String> existingCodes) {
    final used = existingCodes.map((code) => code.toUpperCase()).toSet();
    final pattern = RegExp(r'^LOC-(\d+)$');
    var next = 1;
    for (final code in used) {
      final match = pattern.firstMatch(code);
      final value = match == null ? null : int.tryParse(match.group(1)!);
      if (value != null && value >= next) next = value + 1;
    }
    var candidate = 'LOC-${next.toString().padLeft(4, '0')}';
    while (used.contains(candidate)) {
      next++;
      candidate = 'LOC-${next.toString().padLeft(4, '0')}';
    }
    return candidate;
  }

  /// Current balances derived from every posted stock ledger entry. Quantities
  /// are summed as decimals so no floating-point rounding enters the report.
  Future<List<LocalInventoryBalance>> inventoryBalances() async {
    await _guard(LocalPermissions.inventoryRead);
    final rows = await _localDatabase.database.rawQuery('''
      SELECT e.product_id, e.location_id, e.quantity_delta_decimal,
             p.sku, p.name AS product_name, u.code AS base_unit_code,
             u.name AS base_unit_name,
             l.name AS location_name, w.name AS warehouse_name,
             lpc.price_per_base_unit_decimal AS unit_cost,
             sup.name AS last_supplier_name
      FROM stock_ledger_entries e
      JOIN products p ON p.id = e.product_id
      JOIN units u ON u.id = p.base_unit_id
      JOIN storage_locations l ON l.id = e.location_id
      JOIN warehouses w ON w.id = l.warehouse_id
      LEFT JOIN last_purchase_costs lpc ON lpc.product_id = p.id
      LEFT JOIN purchase_receipt_lines prl
        ON prl.id = lpc.source_purchase_receipt_line_id
      LEFT JOIN purchase_receipts pr ON pr.id = prl.receipt_id
      LEFT JOIN purchase_orders po ON po.id = pr.order_id
      LEFT JOIN suppliers sup ON sup.id = po.supplier_id
    ''');
    final balances = <String, LocalInventoryBalance>{};
    for (final row in rows) {
      final productId = row['product_id']! as String;
      final locationId = row['location_id']! as String;
      final key = '$productId\u0000$locationId';
      final delta = Decimal.parse(row['quantity_delta_decimal']! as String);
      final rawCost = row['unit_cost'] as String?;
      final unitCost = rawCost == null ? null : Decimal.parse(rawCost);
      final supplierName = row['last_supplier_name'] as String? ?? '';
      final existing = balances[key];
      if (existing == null) {
        balances[key] = LocalInventoryBalance(
          productId: productId,
          sku: row['sku']! as String,
          productName: row['product_name']! as String,
          baseUnitCode: row['base_unit_code']! as String,
          baseUnitName: row['base_unit_name'] as String? ?? '',
          locationId: locationId,
          locationName: row['location_name']! as String,
          warehouseName: row['warehouse_name']! as String,
          balance: delta,
          unitCost: unitCost,
          lastSupplierName: supplierName,
        );
      } else {
        balances[key] = LocalInventoryBalance(
          productId: existing.productId,
          sku: existing.sku,
          productName: existing.productName,
          baseUnitCode: existing.baseUnitCode,
          baseUnitName: existing.baseUnitName,
          locationId: existing.locationId,
          locationName: existing.locationName,
          warehouseName: existing.warehouseName,
          balance: existing.balance + delta,
          unitCost: existing.unitCost ?? unitCost,
          lastSupplierName: existing.lastSupplierName.isEmpty
              ? supplierName
              : existing.lastSupplierName,
        );
      }
    }
    final result = balances.values.toList()
      ..sort((left, right) {
        final byProduct = left.productName.compareTo(right.productName);
        if (byProduct != 0) return byProduct;
        return left.locationName.compareTo(right.locationName);
      });
    return result;
  }

  String _requireMasterText(String value, String label) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      throw StateError('$label is required.');
    }
    return normalized;
  }

  Future<LocalPurchaseOrder> createPurchaseOrder({
    required String supplierId,
    required String reference,
    required DateTime orderDate,
    required List<LocalPurchaseOrderLine> lines,
    String notes = '',
  }) async {
    final actor = await _guard(LocalPermissions.purchasingOrder);
    if (lines.isEmpty) {
      throw StateError('Purchase order requires at least one line.');
    }

    final db = _localDatabase.database;
    final orderId = _newId();
    final now = DateTime.now().toUtc();

    final existingOrder = await db.query(
      'purchase_orders',
      columns: ['id'],
      where: 'reference = ?',
      whereArgs: [reference],
      limit: 1,
    );
    if (existingOrder.isNotEmpty) {
      throw StateError('A purchase order with this reference already exists.');
    }

    await db.transaction((txn) async {
      final supplier = await txn.query(
        'suppliers',
        columns: ['active'],
        where: 'id = ?',
        whereArgs: [supplierId],
        limit: 1,
      );
      if (supplier.isEmpty || supplier.single['active'] != 1) {
        throw StateError('Select an active supplier for the purchase order.');
      }
      await txn.insert('purchase_orders', {
        'id': orderId,
        'supplier_id': supplierId,
        'reference': reference,
        'order_date': orderDate.toUtc().toIso8601String(),
        'status': 'OPEN',
        'notes': notes,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });

      for (final line in lines) {
        if (line.quantity <= Decimal.zero) {
          throw StateError(
            'Purchase order quantities must be greater than zero.',
          );
        }
        if (line.unitPrice < Decimal.zero) {
          throw StateError('Purchase order unit prices cannot be negative.');
        }
        final product = await txn.query(
          'products',
          columns: ['active'],
          where: 'id = ?',
          whereArgs: [line.productId],
          limit: 1,
        );
        if (product.isEmpty || product.single['active'] != 1) {
          throw StateError('Select an active product for the purchase order.');
        }
        await txn.insert('purchase_order_lines', {
          'id': _newId(),
          'order_id': orderId,
          'product_id': line.productId,
          'quantity_decimal': line.quantity.toString(),
          'unit_price_decimal': line.unitPrice.toString(),
          'received_quantity_decimal': '0.00',
        });
      }
      await _recordBusinessEvent(
        txn,
        actorId: actor.principalId,
        action: 'PURCHASE_ORDER_CREATED',
        entityType: 'PURCHASE_ORDER',
        entityId: orderId,
        payload: {'reference': reference, 'supplierId': supplierId},
        occurredAt: now.toIso8601String(),
      );
    });

    final savedOrder = await db.query(
      'purchase_orders',
      where: 'id = ?',
      whereArgs: [orderId],
      limit: 1,
    );
    final savedLines = await db.query(
      'purchase_order_lines',
      where: 'order_id = ?',
      whereArgs: [orderId],
    );
    return LocalPurchaseOrder.fromRow(
      savedOrder.first,
      savedLines
          .map(
            (row) => LocalPurchaseOrderLine(
              productId: row['product_id'] as String,
              quantity: Decimal.parse(row['quantity_decimal'] as String),
              unitPrice: Decimal.parse(row['unit_price_decimal'] as String),
              receivedQuantity: Decimal.parse(
                row['received_quantity_decimal'] as String,
              ),
            ),
          )
          .toList(),
    );
  }

  Future<List<LocalPurchaseOrder>> listPurchaseOrders() async {
    await _guard(LocalPermissions.purchasingView);
    final db = _localDatabase.database;
    final orders = await db.query(
      'purchase_orders',
      orderBy: 'order_date DESC, created_at DESC',
    );
    if (orders.isEmpty) return [];
    final lineRows = await db.query('purchase_order_lines');
    final linesByOrder = <String, List<LocalPurchaseOrderLine>>{};
    for (final row in lineRows) {
      final orderId = row['order_id'] as String;
      linesByOrder
          .putIfAbsent(orderId, () => [])
          .add(
            LocalPurchaseOrderLine(
              productId: row['product_id'] as String,
              quantity: Decimal.parse(row['quantity_decimal'] as String),
              unitPrice: Decimal.parse(row['unit_price_decimal'] as String),
              receivedQuantity: Decimal.parse(
                row['received_quantity_decimal'] as String,
              ),
            ),
          );
    }
    return orders
        .map(
          (row) => LocalPurchaseOrder.fromRow(
            row,
            linesByOrder[row['id']] ?? const [],
          ),
        )
        .toList();
  }

  Future<String> recordPurchaseReceipt({
    required String purchaseOrderId,
    required String reference,
    required DateTime receivedAt,
    required List<LocalPurchaseReceiptLine> lines,
    String locationId = 'default',
  }) async {
    final actor = await _guard(LocalPermissions.purchasingReceive);
    if (lines.isEmpty) {
      throw StateError('Receipt requires at least one line.');
    }
    final receiptProducts = <String>{};
    for (final line in lines) {
      if (!receiptProducts.add(line.productId)) {
        throw StateError('A receipt can contain each product only once.');
      }
    }

    final db = _localDatabase.database;
    final orderRows = await db.query(
      'purchase_orders',
      where: 'id = ?',
      whereArgs: [purchaseOrderId],
      limit: 1,
    );
    if (orderRows.isEmpty) {
      throw StateError('Purchase order not found.');
    }

    final existingReceipt = await db.query(
      'purchase_receipts',
      columns: ['id'],
      where: 'reference = ?',
      whereArgs: [reference],
      limit: 1,
    );
    if (existingReceipt.isNotEmpty) {
      throw StateError(
        'A purchase receipt with this reference already exists.',
      );
    }

    final orderLines = await db.query(
      'purchase_order_lines',
      where: 'order_id = ?',
      whereArgs: [purchaseOrderId],
    );
    final byProductId = {
      for (final row in orderLines) row['product_id'] as String: row,
    };

    final movementEntries = <Map<String, dynamic>>[];
    for (final line in lines) {
      final orderLine = byProductId[line.productId];
      if (orderLine == null) {
        throw StateError('Receipt product is not on the order.');
      }
      final orderedQty = Decimal.parse(orderLine['quantity_decimal'] as String);
      final receivedQty = Decimal.parse(
        orderLine['received_quantity_decimal'] as String,
      );
      final remaining = orderedQty - receivedQty;
      if (line.quantity <= Decimal.zero) {
        throw StateError('Receipt quantities must be greater than zero.');
      }
      if (line.quantity > remaining) {
        throw StateError(
          'Receipt quantity exceeds the remaining order quantity.',
        );
      }
      if (line.unitPrice < Decimal.zero) {
        throw StateError('Receipt unit price cannot be negative.');
      }
      final unitRows = await db.rawQuery(
        '''
        SELECT u.code
        FROM products p JOIN units u ON u.id = p.base_unit_id
        WHERE p.id = ?
      ''',
        [line.productId],
      );
      if (unitRows.isEmpty) {
        throw StateError('The receipt product has no valid base unit.');
      }
      movementEntries.add({
        'productId': line.productId,
        'locationId': locationId,
        'baseUnitCode': unitRows.first['code'],
        'quantityDelta': line.quantity,
      });
    }

    final receiptId = _newId();
    final timestamp = receivedAt.toUtc().toIso8601String();

    await db.transaction((txn) async {
      // Only create the internal fallback when a caller explicitly asks for
      // it; owner-entered locations must not spawn a phantom warehouse.
      if (locationId == 'default') {
        await _ensureDefaultLocation(txn);
      }
      await _requireActiveLocation(txn, locationId);

      // Re-validate against committed lines inside the transaction: the checks
      // above cannot prevent two interleaved receipts from over-receiving.
      final duplicateInside = await txn.query(
        'purchase_receipts',
        columns: ['id'],
        where: 'reference = ?',
        whereArgs: [reference],
        limit: 1,
      );
      if (duplicateInside.isNotEmpty) {
        throw StateError(
          'A purchase receipt with this reference already exists.',
        );
      }
      final activeSupplierRows = await txn.query(
        'suppliers',
        columns: ['active'],
        where: 'id = ?',
        whereArgs: [orderRows.first['supplier_id']],
        limit: 1,
      );
      if (activeSupplierRows.isEmpty ||
          activeSupplierRows.single['active'] != 1) {
        throw StateError('The purchase supplier is no longer active.');
      }
      final freshOrderLines = await txn.query(
        'purchase_order_lines',
        where: 'order_id = ?',
        whereArgs: [purchaseOrderId],
      );
      final freshByProductId = {
        for (final row in freshOrderLines) row['product_id'] as String: row,
      };
      for (final line in lines) {
        final fresh = freshByProductId[line.productId];
        if (fresh == null) {
          throw StateError('Receipt product is not on the order.');
        }
        final remaining =
            Decimal.parse(fresh['quantity_decimal'] as String) -
            Decimal.parse(fresh['received_quantity_decimal'] as String);
        if (line.quantity <= Decimal.zero) {
          throw StateError('Receipt quantities must be greater than zero.');
        }
        if (line.quantity > remaining) {
          throw StateError(
            'Receipt quantity exceeds the remaining order quantity.',
          );
        }
        if (line.unitPrice < Decimal.zero) {
          throw StateError('Receipt unit price cannot be negative.');
        }
        final product = await txn.query(
          'products',
          columns: ['active'],
          where: 'id = ?',
          whereArgs: [line.productId],
          limit: 1,
        );
        if (product.isEmpty || product.single['active'] != 1) {
          throw StateError('The receipt product is no longer active.');
        }
      }

      await txn.insert('purchase_receipts', {
        'id': receiptId,
        'order_id': purchaseOrderId,
        'reference': reference,
        'received_at': timestamp,
        'created_by': actor.principalId,
      });

      for (final line in lines) {
        final orderLine = freshByProductId[line.productId]!;
        final orderLineId = orderLine['id'] as String;
        final newReceived =
            Decimal.parse(orderLine['received_quantity_decimal'] as String) +
            line.quantity;
        final receiptLineId = _newId();
        await txn.insert('purchase_receipt_lines', {
          'id': receiptLineId,
          'receipt_id': receiptId,
          'order_line_id': orderLineId,
          'product_id': line.productId,
          'quantity_decimal': line.quantity.toString(),
          'unit_price_decimal': line.unitPrice.toString(),
        });
        await _appendLastPurchaseCost(
          txn,
          productId: line.productId,
          pricePerBaseUnit: line.unitPrice,
          receiptLineId: receiptLineId,
          effectiveAt: timestamp,
        );
        await txn.update(
          'purchase_order_lines',
          {'received_quantity_decimal': newReceived.toString()},
          where: 'id = ?',
          whereArgs: [orderLineId],
        );
      }

      final payableTotal = lines.fold<Decimal>(
        Decimal.zero,
        (sum, line) => sum + line.quantity * line.unitPrice,
      );
      final supplierRows = await txn.query(
        'suppliers',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [orderRows.first['supplier_id']],
        limit: 1,
      );
      await txn.insert('money_payables', {
        'id': 'AP-$receiptId',
        'reference': 'AP-$reference',
        'supplier_id': orderRows.first['supplier_id'],
        'supplier_name': supplierRows.isEmpty
            ? '${orderRows.first['supplier_id']}'
            : '${supplierRows.first['name']}',
        'source': 'PURCHASE_RECEIPT',
        'source_id': receiptId,
        'amount_decimal': payableTotal.toStringAsFixed(2),
        'due_date': _dateOnly(receivedAt.add(const Duration(days: 14))),
        'status': 'OPEN',
        'note': '',
        'created_at': timestamp,
      });

      final updatedLines = await txn.query(
        'purchase_order_lines',
        where: 'order_id = ?',
        whereArgs: [purchaseOrderId],
      );
      final totalOrdered = updatedLines.fold<Decimal>(
        Decimal.zero,
        (sum, row) => sum + Decimal.parse(row['quantity_decimal'] as String),
      );
      final totalReceived = updatedLines.fold<Decimal>(
        Decimal.zero,
        (sum, row) =>
            sum + Decimal.parse(row['received_quantity_decimal'] as String),
      );
      final nextStatus = totalReceived >= totalOrdered
          ? 'CLOSED'
          : 'PARTIALLY_RECEIVED';
      await txn.update(
        'purchase_orders',
        {'status': nextStatus, 'updated_at': timestamp},
        where: 'id = ?',
        whereArgs: [purchaseOrderId],
      );

      final payload = jsonEncode({
        'reference': reference,
        'purchaseOrderId': purchaseOrderId,
        'receivedAt': timestamp,
        'lines': lines
            .map(
              (line) => {
                'productId': line.productId,
                'quantity': line.quantity.toString(),
                'unitPrice': line.unitPrice.toString(),
              },
            )
            .toList(),
      });

      final movementId = _newId();
      await txn.insert('stock_movements', {
        'id': movementId,
        'reference': reference,
        'movement_type': 'RECEIPT',
        'posted_at': timestamp,
        'actor_id': actor.principalId,
        'origin_event_id': null,
        'reversal_of': null,
        'reason': 'PURCHASE_RECEIPT',
        'payload_json': payload,
      });

      for (var index = 0; index < movementEntries.length; index++) {
        final entry = movementEntries[index];
        await txn.insert('stock_ledger_entries', {
          'id': _newId(),
          'movement_id': movementId,
          'sequence': index,
          'product_id': entry['productId'],
          'location_id': entry['locationId'],
          'base_unit_code': entry['baseUnitCode'],
          'quantity_delta_decimal': entry['quantityDelta'].toString(),
        });
      }

      await txn.insert('audit_events', {
        'id': _newId(),
        'actor_id': actor.principalId,
        'action': 'PURCHASE_RECEIPT_POSTED',
        'entity_type': 'PURCHASE_RECEIPT',
        'entity_id': receiptId,
        'details_json': payload,
        'occurred_at': timestamp,
      });
      await txn.insert('sync_journal', {
        'operation_id': _newId(),
        'entity_type': 'PURCHASE_RECEIPT',
        'entity_id': receiptId,
        'operation_type': 'CREATE',
        'payload_version': 1,
        'payload_json': payload,
        'state': 'PENDING',
        'created_at': timestamp,
        'updated_at': timestamp,
      });
      await txn.rawUpdate(
        "UPDATE sync_state SET status = 'PENDING', last_error = NULL WHERE id = 1",
      );
      await AutoSyncScheduler.requestSync();
    });

    return receiptId;
  }

  Future<String> createProductionOrder({
    required String reference,
    required String productId,
    required String sourceLocationId,
    required Decimal plannedQuantity,
    required List<LocalProductionOperationSpec> operations,
    List<LocalProductionComponentSpec> components = const [],
    DateTime? scheduledStartAt,
    DateTime? dueAt,
    String productionLine = '',
    String notes = '',
  }) async {
    await _guard(LocalPermissions.productionManage);
    final normalizedReference = reference.trim();
    if (normalizedReference.isEmpty) {
      throw StateError('Production order reference is required.');
    }
    _validateBusinessQuantity(plannedQuantity, 'Planned production quantity');
    if (operations.isEmpty) {
      throw StateError(
        'Enter the approved production operations; no route is assumed locally.',
      );
    }
    for (final operation in operations) {
      if (operation.name.trim().isEmpty) {
        throw StateError('Production operation names cannot be empty.');
      }
    }
    final componentIds = <String>{};
    for (final component in components) {
      _validateBusinessQuantity(
        component.quantityPerUnit,
        'Component quantity per unit',
      );
      if (!componentIds.add(component.productId)) {
        throw StateError(
          'The same component cannot be added twice to one production order.',
        );
      }
    }
    if (scheduledStartAt != null &&
        dueAt != null &&
        dueAt.isBefore(scheduledStartAt)) {
      throw StateError(
        'The production due date cannot be earlier than the scheduled start.',
      );
    }

    final db = _localDatabase.database;
    final orderId = _newId();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final product = await txn.query(
        'products',
        columns: ['id', 'active'],
        where: 'id = ?',
        whereArgs: [productId],
        limit: 1,
      );
      if (product.isEmpty || product.first['active'] != 1) {
        throw StateError('Select an active product for production.');
      }
      for (final componentId in componentIds) {
        final component = await txn.query(
          'products',
          columns: ['id', 'active'],
          where: 'id = ?',
          whereArgs: [componentId],
          limit: 1,
        );
        if (component.isEmpty || component.first['active'] != 1) {
          throw StateError('Select active raw materials for the components.');
        }
      }
      await _requireActiveLocation(txn, sourceLocationId);
      if ((await txn.query(
        'production_orders',
        columns: ['id'],
        where: 'reference = ?',
        whereArgs: [normalizedReference],
        limit: 1,
      )).isNotEmpty) {
        throw StateError('A production order already uses this reference.');
      }

      await txn.insert('production_orders', {
        'id': orderId,
        'reference': normalizedReference,
        'product_id': productId,
        'source_location_id': sourceLocationId,
        'planned_quantity_decimal': plannedQuantity.toString(),
        'status': 'DRAFT',
        'production_line': productionLine.trim(),
        'scheduled_start_at': scheduledStartAt?.toUtc().toIso8601String(),
        'due_at': dueAt?.toUtc().toIso8601String(),
        'notes': notes.trim(),
        'created_at': now,
        'updated_at': now,
      });
      for (var index = 0; index < operations.length; index++) {
        final operation = operations[index];
        await txn.insert('production_order_operations', {
          'id': _newId(),
          'order_id': orderId,
          'sequence': index + 1,
          'operation_name': operation.name.trim(),
          'instructions': operation.instructions.trim(),
          'is_optional': operation.optional ? 1 : 0,
          'status': 'PENDING',
        });
      }
      for (final component in components) {
        await txn.insert('production_order_components', {
          'id': _newId(),
          'order_id': orderId,
          'product_id': component.productId,
          'quantity_per_unit_decimal': component.quantityPerUnit.toString(),
          'required_quantity_decimal':
              (component.quantityPerUnit * plannedQuantity).toString(),
          'created_at': now,
        });
      }
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_ORDER_CREATED',
        entityType: 'PRODUCTION_ORDER',
        entityId: orderId,
        payload: {
          'reference': normalizedReference,
          'productId': productId,
          'plannedQuantity': plannedQuantity.toString(),
          'productionLine': productionLine.trim(),
          'operations': operations.map((item) => item.name.trim()).toList(),
          'components': [
            for (final component in components)
              {
                'productId': component.productId,
                'quantityPerUnit': component.quantityPerUnit.toString(),
              },
          ],
          'scheduledStartAt': scheduledStartAt?.toUtc().toIso8601String(),
          'dueAt': dueAt?.toUtc().toIso8601String(),
        },
        occurredAt: now,
      );
    });
    return orderId;
  }

  /// Raw materials planned for one order, with the quantity issued so far
  /// and what still needs to be issued. The remaining quantity never goes
  /// below zero when a material was over-issued.
  Future<List<Map<String, Object?>>> productionOrderComponents(
    String orderId,
  ) async {
    await _guard(LocalPermissions.productionView);
    final rows = await _localDatabase.database.rawQuery(
      '''
      SELECT c.*, p.name AS product_name, u.code AS unit_code,
             COALESCE((
               SELECT SUM(i.quantity_decimal)
               FROM production_material_issues i
               WHERE i.order_id = c.order_id
                 AND i.product_id = c.product_id
             ), '0') AS issued_quantity_decimal
      FROM production_order_components c
      JOIN products p ON p.id = c.product_id
      JOIN units u ON u.id = p.base_unit_id
      WHERE c.order_id = ?
      ORDER BY p.name
      ''',
      [orderId],
    );
    return rows.map((row) {
      final required = Decimal.parse(
        row['required_quantity_decimal']! as String,
      );
      final issued = Decimal.parse('${row['issued_quantity_decimal']}');
      final remaining = required - issued;
      return {
        ...row,
        'issued_quantity_decimal': issued.toString(),
        'remaining_quantity_decimal':
            (remaining > Decimal.zero ? remaining : Decimal.zero).toString(),
      };
    }).toList();
  }

  Future<void> releaseProductionOrder(String orderId) async {
    await _guard(LocalPermissions.productionManage);
    final now = DateTime.now().toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      final rows = await txn.query(
        'production_orders',
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['status'] != 'DRAFT') {
        throw StateError('Only a draft production order can be released.');
      }
      await _requireActiveLocation(
        txn,
        rows.first['source_location_id']! as String,
      );
      final product = await txn.query(
        'products',
        columns: ['active'],
        where: 'id = ?',
        whereArgs: [rows.first['product_id']],
        limit: 1,
      );
      if (product.isEmpty || product.first['active'] != 1) {
        throw StateError('The production product is no longer active.');
      }
      await txn.update(
        'production_orders',
        {'status': 'RELEASED', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_ORDER_RELEASED',
        entityType: 'PRODUCTION_ORDER',
        entityId: orderId,
        payload: {'orderId': orderId},
        occurredAt: now,
      );
    });
  }

  Future<List<Map<String, Object?>>> listProductionOrders() async {
    await _guard(LocalPermissions.productionView);
    final db = _localDatabase.database;
    final orders = await db.query(
      'production_orders',
      orderBy: 'created_at DESC, reference',
    );
    final result = <Map<String, Object?>>[];
    for (final order in orders) {
      final operations = await db.query(
        'production_order_operations',
        where: 'order_id = ?',
        whereArgs: [order['id']],
        orderBy: 'sequence',
      );
      final progress = await db.query(
        'production_progress',
        where: 'order_id = ?',
        whereArgs: [order['id']],
        orderBy: 'occurred_at',
      );
      final results = await db.query(
        'production_results',
        where: 'order_id = ?',
        whereArgs: [order['id']],
        orderBy: 'posted_at',
      );
      final receipts = await db.rawQuery(
        '''
        SELECT r.*
        FROM finished_goods_receipts r
        JOIN production_results p ON p.id = r.production_result_id
        WHERE p.order_id = ?
        ORDER BY r.received_at
      ''',
        [order['id']],
      );
      final components = await productionOrderComponents(
        order['id']! as String,
      );
      final productRows = await db.query(
        'products',
        columns: ['sku', 'name'],
        where: 'id = ?',
        whereArgs: [order['product_id']],
        limit: 1,
      );
      result.add({
        ...order,
        'product_name': productRows.isEmpty
            ? ''
            : productRows.single['name'] as String,
        'product_sku': productRows.isEmpty
            ? ''
            : productRows.single['sku'] as String,
        'operations': operations,
        'components': components,
        'progress': progress,
        'results': results,
        'receipts': receipts,
      });
    }
    return result;
  }

  Future<String> recordProductionProgress({
    required String orderId,
    required String operationId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
  }) async {
    await _guard(LocalPermissions.productionProgress);
    _validateBusinessQuantity(quantity, 'Production progress quantity');
    final key = submissionKey?.trim().isNotEmpty == true
        ? submissionKey!.trim()
        : _newId();
    final db = _localDatabase.database;
    final progressId = _newId();
    final timestamp = occurredAt.toUtc().toIso8601String();
    final createdAt = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final priorSubmission = await txn.query(
        'production_progress',
        where: 'order_id = ? AND submission_key = ?',
        whereArgs: [orderId, key],
        limit: 1,
      );
      if (priorSubmission.isNotEmpty) {
        final previous = priorSubmission.first;
        if (previous['operation_id'] == operationId &&
            previous['quantity_decimal'] == quantity.toString() &&
            previous['notes'] == notes.trim()) {
          return previous['id']! as String;
        }
        throw StateError(
          'This production submission key was used with different data.',
        );
      }

      final order = await _requireActiveProductionOrder(txn, orderId);
      final operationRows = await txn.query(
        'production_order_operations',
        where: 'id = ? AND order_id = ?',
        whereArgs: [operationId, orderId],
        limit: 1,
      );
      if (operationRows.isEmpty) {
        throw StateError(
          'The selected operation does not belong to this order.',
        );
      }
      final operation = operationRows.first;
      if (!{'PENDING', 'IN_PROGRESS'}.contains(operation['status'])) {
        throw StateError('This operation no longer accepts progress entries.');
      }
      final earlierOperations = await txn.query(
        'production_order_operations',
        where: 'order_id = ? AND sequence < ?',
        whereArgs: [orderId, operation['sequence']],
        orderBy: 'sequence',
      );
      if (earlierOperations.any(
        (row) => !{'COMPLETED', 'SKIPPED'}.contains(row['status']),
      )) {
        throw StateError(
          'Complete or skip earlier operations before recording progress.',
        );
      }

      var capacity = Decimal.parse(
        order['planned_quantity_decimal']! as String,
      );
      final priorNonSkipped = earlierOperations
          .where((row) => row['status'] != 'SKIPPED')
          .toList();
      if (priorNonSkipped.isNotEmpty) {
        final priorRows = await txn.query(
          'production_progress',
          columns: ['quantity_decimal'],
          where: 'operation_id = ?',
          whereArgs: [priorNonSkipped.last['id']],
        );
        capacity = priorRows.fold<Decimal>(
          Decimal.zero,
          (total, row) =>
              total + Decimal.parse(row['quantity_decimal']! as String),
        );
      }
      final existingProgress = await txn.query(
        'production_progress',
        columns: ['quantity_decimal'],
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
      final alreadyProcessed = existingProgress.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      if (alreadyProcessed + quantity > capacity) {
        throw StateError(
          'Progress exceeds the quantity completed by the preceding operation.',
        );
      }

      await txn.insert('production_progress', {
        'id': progressId,
        'order_id': orderId,
        'operation_id': operationId,
        'submission_key': key,
        'quantity_decimal': quantity.toString(),
        'occurred_at': timestamp,
        'notes': notes.trim(),
        'created_at': createdAt,
      });
      await txn.update(
        'production_order_operations',
        {'status': 'IN_PROGRESS'},
        where: 'id = ?',
        whereArgs: [operationId],
      );
      if (order['status'] == 'RELEASED') {
        await txn.update(
          'production_orders',
          {'status': 'IN_PROGRESS', 'updated_at': createdAt},
          where: 'id = ?',
          whereArgs: [orderId],
        );
      }
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_PROGRESS_RECORDED',
        entityType: 'PRODUCTION_PROGRESS',
        entityId: progressId,
        payload: {
          'orderId': orderId,
          'operationId': operationId,
          'quantity': quantity.toString(),
          'submissionKey': key,
        },
        occurredAt: createdAt,
      );
      return progressId;
    });
  }

  Future<void> completeProductionOperation({
    required String orderId,
    required String operationId,
    bool skip = false,
  }) async {
    await _guard(LocalPermissions.productionManage);
    final now = DateTime.now().toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      final order = await _requireActiveProductionOrder(txn, orderId);
      final operationRows = await txn.query(
        'production_order_operations',
        where: 'id = ? AND order_id = ?',
        whereArgs: [operationId, orderId],
        limit: 1,
      );
      if (operationRows.isEmpty) {
        throw StateError(
          'The selected operation does not belong to this order.',
        );
      }
      final operation = operationRows.first;
      if (!{'PENDING', 'IN_PROGRESS'}.contains(operation['status'])) {
        throw StateError(
          'This operation has already been completed or skipped.',
        );
      }
      final earlier = await txn.query(
        'production_order_operations',
        where: 'order_id = ? AND sequence < ?',
        whereArgs: [orderId, operation['sequence']],
        orderBy: 'sequence',
      );
      if (earlier.any(
        (row) => !{'COMPLETED', 'SKIPPED'}.contains(row['status']),
      )) {
        throw StateError(
          'Earlier operations must be completed or skipped first.',
        );
      }
      final progress = await txn.query(
        'production_progress',
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
      if (skip) {
        if (operation['is_optional'] != 1 ||
            operation['status'] != 'PENDING' ||
            progress.isNotEmpty) {
          throw StateError(
            'Only an optional operation with no progress can be skipped.',
          );
        }
      } else if (progress.isEmpty) {
        throw StateError(
          'Record a positive quantity before completing the operation.',
        );
      } else {
        var capacity = Decimal.parse(
          order['planned_quantity_decimal']! as String,
        );
        final priorNonSkipped = earlier
            .where((row) => row['status'] != 'SKIPPED')
            .toList();
        if (priorNonSkipped.isNotEmpty) {
          final previousProgress = await txn.query(
            'production_progress',
            columns: ['quantity_decimal'],
            where: 'operation_id = ?',
            whereArgs: [priorNonSkipped.last['id']],
          );
          capacity = previousProgress.fold<Decimal>(
            Decimal.zero,
            (total, row) =>
                total + Decimal.parse(row['quantity_decimal']! as String),
          );
        }
        final completedQuantity = progress.fold<Decimal>(
          Decimal.zero,
          (total, row) =>
              total + Decimal.parse(row['quantity_decimal']! as String),
        );
        if (completedQuantity > capacity) {
          throw StateError(
            'Operation quantity exceeds the preceding operation.',
          );
        }
      }
      final nextStatus = skip ? 'SKIPPED' : 'COMPLETED';
      await txn.update(
        'production_order_operations',
        {'status': nextStatus},
        where: 'id = ?',
        whereArgs: [operationId],
      );
      if (order['status'] == 'RELEASED') {
        await txn.update(
          'production_orders',
          {'status': 'IN_PROGRESS', 'updated_at': now},
          where: 'id = ?',
          whereArgs: [orderId],
        );
      }
      await _recordBusinessEvent(
        txn,
        action: skip
            ? 'PRODUCTION_OPERATION_SKIPPED'
            : 'PRODUCTION_OPERATION_COMPLETED',
        entityType: 'PRODUCTION_OPERATION',
        entityId: operationId,
        payload: {'orderId': orderId, 'status': nextStatus},
        occurredAt: now,
      );
    });
  }

  Future<void> completeProductionOrder(
    String orderId, {
    DateTime? completedAt,
  }) async {
    await _guard(LocalPermissions.productionManage);
    final now = (completedAt ?? DateTime.now()).toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      await _requireActiveProductionOrder(txn, orderId);
      final results = await txn.query(
        'production_results',
        columns: ['good_quantity_decimal', 'scrap_quantity_decimal'],
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      final produced = results.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total +
            Decimal.parse(row['good_quantity_decimal']! as String) +
            Decimal.parse(row['scrap_quantity_decimal']! as String),
      );
      if (produced <= Decimal.zero) {
        throw StateError(
          'A production order requires a saved production result before completion.',
        );
      }
      final good = results.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['good_quantity_decimal']! as String),
      );
      final receipts = await txn.query(
        'finished_goods_receipts',
        columns: ['quantity_decimal'],
        where: 'production_result_id IN (SELECT id FROM production_results WHERE order_id = ?)',
        whereArgs: [orderId],
      );
      final received = receipts.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      if (received != good) {
        throw StateError(
          'Receive all good production before completing the order.',
        );
      }
      final operations = await txn.query(
        'production_order_operations',
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      if (operations.any(
        (row) => !{'COMPLETED', 'SKIPPED'}.contains(row['status']),
      )) {
        throw StateError(
          'Complete or skip every production operation before closing the order.',
        );
      }
      final issues = await txn.query(
        'production_material_issues',
        columns: ['total_cost_decimal'],
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      final totalMaterialCost = issues.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['total_cost_decimal']! as String),
      );
      final wasteRows = await txn.rawQuery(
        '''
        SELECT w.total_cost_decimal, w.valuation_status,
               w.qualifies_for_profit
        FROM production_material_waste w
        WHERE w.order_id = ?
          AND w.reversal_of IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM production_material_waste r WHERE r.reversal_of = w.id
          )
        ''',
        [orderId],
      );
      var qualifyingWaste = Decimal.zero;
      for (final row in wasteRows) {
        if (row['qualifies_for_profit'] != 1) continue;
        if (row['valuation_status'] != 'VALUED' ||
            row['total_cost_decimal'] == null) {
          throw StateError(
            'Qualifying production waste must have a valid last-purchase-cost '
            'valuation before the order is completed.',
          );
        }
        qualifyingWaste += Decimal.parse(row['total_cost_decimal']! as String);
      }
      if (qualifyingWaste > totalMaterialCost) {
        throw StateError(
          'Qualifying waste value exceeds the cost of material issued to this order.',
        );
      }
      final costOfGoodProduction = _money(totalMaterialCost - qualifyingWaste);
      if (issues.isNotEmpty && good > Decimal.zero) {
        final unitCost = _divide(costOfGoodProduction, good, scale: 6);
        await txn.insert('production_cost_snapshots', {
          'id': _newId(),
          'order_id': orderId,
          'product_id': (await txn.query(
            'production_orders',
            columns: ['product_id'],
            where: 'id = ?',
            whereArgs: [orderId],
            limit: 1,
          )).first['product_id'],
          'good_quantity_decimal': good.toString(),
          'total_material_cost_decimal': costOfGoodProduction.toStringAsFixed(
            2,
          ),
          'qualifying_waste_cost_decimal': _money(qualifyingWaste)
              .toStringAsFixed(2),
          'unit_cost_decimal': unitCost.toString(),
          'effective_at': now,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      await txn.update(
        'production_orders',
        {'status': 'COMPLETED', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_ORDER_COMPLETED',
        entityType: 'PRODUCTION_ORDER',
        entityId: orderId,
        payload: {'orderId': orderId, 'produced': produced.toString()},
        occurredAt: now,
      );
    });
  }

  Future<String> recordProductionResult({
    required String orderId,
    required Decimal goodQuantity,
    required Decimal scrapQuantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
  }) async {
    await _guard(LocalPermissions.productionManage);
    if (goodQuantity < Decimal.zero ||
        scrapQuantity < Decimal.zero ||
        goodQuantity + scrapQuantity <= Decimal.zero) {
      throw StateError(
        'Good and scrap quantities must be non-negative with a positive total.',
      );
    }
    _validateBusinessQuantity(goodQuantity, 'Good quantity', allowZero: true);
    _validateBusinessQuantity(scrapQuantity, 'Scrap quantity', allowZero: true);
    final key = submissionKey?.trim().isNotEmpty == true
        ? submissionKey!.trim()
        : _newId();
    final resultId = _newId();
    final postedAt = DateTime.now().toUtc().toIso8601String();
    final occurred = occurredAt.toUtc().toIso8601String();
    return _localDatabase.database.transaction((txn) async {
      final existing = await txn.query(
        'production_results',
        where: 'order_id = ? AND submission_key = ?',
        whereArgs: [orderId, key],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final row = existing.first;
        if (row['good_quantity_decimal'] == goodQuantity.toString() &&
            row['scrap_quantity_decimal'] == scrapQuantity.toString() &&
            row['notes'] == notes.trim()) {
          return row['id']! as String;
        }
        throw StateError(
          'This production result key was used with different data.',
        );
      }
      final order = await _requireActiveProductionOrder(txn, orderId);
      final planned = Decimal.parse(
        order['planned_quantity_decimal']! as String,
      );
      final results = await txn.query(
        'production_results',
        columns: ['good_quantity_decimal', 'scrap_quantity_decimal'],
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      final produced = results.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total +
            Decimal.parse(row['good_quantity_decimal']! as String) +
            Decimal.parse(row['scrap_quantity_decimal']! as String),
      );
      if (produced + goodQuantity + scrapQuantity > planned) {
        throw StateError(
          'Good and scrap production exceeds the order quantity.',
        );
      }
      await txn.insert('production_results', {
        'id': resultId,
        'order_id': orderId,
        'submission_key': key,
        'good_quantity_decimal': goodQuantity.toString(),
        'scrap_quantity_decimal': scrapQuantity.toString(),
        'occurred_at': occurred,
        'posted_at': postedAt,
        'notes': notes.trim(),
      });
      if (order['status'] == 'RELEASED') {
        await txn.update(
          'production_orders',
          {'status': 'IN_PROGRESS', 'updated_at': postedAt},
          where: 'id = ?',
          whereArgs: [orderId],
        );
      }
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_RESULT_RECORDED',
        entityType: 'PRODUCTION_RESULT',
        entityId: resultId,
        payload: {
          'orderId': orderId,
          'goodQuantity': goodQuantity.toString(),
          'scrapQuantity': scrapQuantity.toString(),
          'submissionKey': key,
        },
        occurredAt: postedAt,
      );
      return resultId;
    });
  }

  Future<String> receiveFinishedGoods({
    required String productionResultId,
    String? reference,
    required Decimal quantity,
    required String destinationLocationId,
    DateTime? receivedAt,
    String? createdBy,
  }) async {
    await _guard(LocalPermissions.finishedGoodsReceive);
    _validateBusinessQuantity(quantity, 'Finished-goods receipt quantity');
    // The reference stays in the database/audit trail but is generated for
    // the owner instead of being typed into the receipt dialog.
    final normalizedReference = reference?.trim().isNotEmpty ?? false
        ? reference!.trim()
        : 'FG-${DateTime.now().toUtc().microsecondsSinceEpoch}-'
              '${_newId().substring(0, 8)}';
    final receiptId = _newId();
    final received = (receivedAt ?? DateTime.now()).toUtc();
    final timestamp = received.toIso8601String();
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final resultRows = await txn.rawQuery(
        '''
        SELECT r.*, o.product_id
        FROM production_results r
        JOIN production_orders o ON o.id = r.order_id
        WHERE r.id = ?
      ''',
        [productionResultId],
      );
      if (resultRows.isEmpty) {
        throw StateError(
          'A finished-goods receipt requires a saved production result.',
        );
      }
      final result = resultRows.first;
      final alreadyReceivedRows = await txn.query(
        'finished_goods_receipts',
        columns: ['quantity_decimal'],
        where: 'production_result_id = ?',
        whereArgs: [productionResultId],
      );
      final alreadyReceived = alreadyReceivedRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      final goodQuantity = Decimal.parse(
        result['good_quantity_decimal']! as String,
      );
      if (alreadyReceived + quantity > goodQuantity) {
        throw StateError(
          'Receipt quantity exceeds unreceived good production.',
        );
      }
      await _requireActiveLocation(txn, destinationLocationId);
      final unitRows = await txn.rawQuery(
        '''
        SELECT u.code
        FROM products p JOIN units u ON u.id = p.base_unit_id
        WHERE p.id = ?
      ''',
        [result['product_id']],
      );
      if (unitRows.isEmpty) {
        throw StateError('The production product has no valid base unit.');
      }
      final inventory = LocalInventoryRepository.delegated(
        _localDatabase,
        _authorization,
      );
      final movementId = await inventory.postMovementInTransaction(
        txn,
        reference: normalizedReference,
        movementType: 'RECEIPT',
        postedAt: received,
        entries: [
          LocalStockEntry(
            productId: result['product_id']! as String,
            locationId: destinationLocationId,
            baseUnitCode: unitRows.first['code']! as String,
            quantityDelta: quantity,
          ),
        ],
        reason: 'FINISHED_GOODS_RECEIPT',
        actorId: createdBy,
        originEventId: 'production-finished-receipt:$receiptId',
      );
      await txn.insert('finished_goods_receipts', {
        'id': receiptId,
        'production_result_id': productionResultId,
        'reference': normalizedReference,
        'quantity_decimal': quantity.toString(),
        'destination_location_id': destinationLocationId,
        'movement_id': movementId,
        'received_at': timestamp,
        'created_by': createdBy,
      });
      await _recordBusinessEvent(
        txn,
        action: 'FINISHED_GOODS_RECEIVED',
        entityType: 'FINISHED_GOODS_RECEIPT',
        entityId: receiptId,
        payload: {
          'reference': normalizedReference,
          'resultId': productionResultId,
          'quantity': quantity.toString(),
          'movementId': movementId,
        },
        occurredAt: timestamp,
      );
      return receiptId;
    });
  }

  Future<String> createSalesOrder({
    required String reference,
    required String customerId,
    required DateTime orderDate,
    required List<LocalSalesOrderLine> lines,
    String notes = '',
  }) async {
    await _guard(LocalPermissions.salesManage);
    final normalizedReference = reference.trim();
    if (normalizedReference.isEmpty) {
      throw StateError('Sales order reference is required.');
    }
    if (lines.isEmpty) {
      throw StateError('A sales order requires at least one product line.');
    }
    final seenProducts = <String>{};
    for (final line in lines) {
      _validateBusinessQuantity(line.quantity, 'Sales order quantity');
      _validateBusinessMoney(
        line.unitPrice,
        'Sales unit price',
        maximumScale: 4,
      );
      if (!seenProducts.add(line.productId)) {
        throw StateError('A product may appear only once in a sales order.');
      }
    }
    final orderId = _newId();
    final now = DateTime.now().toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      final customer = await txn.query(
        'customers',
        columns: ['active'],
        where: 'id = ?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (customer.isEmpty || customer.first['active'] != 1) {
        throw StateError('Select an active customer for a new sales order.');
      }
      if ((await txn.query(
        'sales_orders',
        columns: ['id'],
        where: 'reference = ?',
        whereArgs: [normalizedReference],
        limit: 1,
      )).isNotEmpty) {
        throw StateError('A sales order already uses this reference.');
      }
      await txn.insert('sales_orders', {
        'id': orderId,
        'reference': normalizedReference,
        'customer_id': customerId,
        'order_date': _dateOnly(orderDate),
        'status': 'DRAFT',
        'notes': notes.trim(),
        'created_at': now,
        'updated_at': now,
      });
      for (final line in lines) {
        final product = await txn.query(
          'products',
          columns: ['active'],
          where: 'id = ?',
          whereArgs: [line.productId],
          limit: 1,
        );
        if (product.isEmpty || product.first['active'] != 1) {
          throw StateError('All sales order products must be active.');
        }
        await txn.insert('sales_order_lines', {
          'id': _newId(),
          'order_id': orderId,
          'product_id': line.productId,
          'quantity_decimal': line.quantity.toString(),
          'unit_price_decimal': line.unitPrice.toString(),
        });
      }
      await _recordBusinessEvent(
        txn,
        action: 'SALES_ORDER_CREATED',
        entityType: 'SALES_ORDER',
        entityId: orderId,
        payload: {
          'reference': normalizedReference,
          'customerId': customerId,
          'lineCount': lines.length,
        },
        occurredAt: now,
      );
    });
    return orderId;
  }

  Future<void> confirmSalesOrder(String orderId) async {
    await _guard(LocalPermissions.salesManage);
    final now = DateTime.now().toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      final orders = await txn.query(
        'sales_orders',
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orders.isEmpty || orders.first['status'] != 'DRAFT') {
        throw StateError('Only a draft sales order can be confirmed.');
      }
      final lines = await txn.query(
        'sales_order_lines',
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      if (lines.isEmpty) {
        throw StateError('A sales order without lines cannot be confirmed.');
      }
      final customer = await txn.query(
        'customers',
        columns: ['active'],
        where: 'id = ?',
        whereArgs: [orders.first['customer_id']],
        limit: 1,
      );
      if (customer.isEmpty || customer.first['active'] != 1) {
        throw StateError('The sales order customer is no longer active.');
      }
      await txn.update(
        'sales_orders',
        {'status': 'CONFIRMED', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordBusinessEvent(
        txn,
        action: 'SALES_ORDER_CONFIRMED',
        entityType: 'SALES_ORDER',
        entityId: orderId,
        payload: {'orderId': orderId},
        occurredAt: now,
      );
    });
  }

  Future<List<Map<String, Object?>>> listSalesOrders() async {
    await _guard(LocalPermissions.salesView);
    final db = _localDatabase.database;
    final orders = await db.query(
      'sales_orders',
      orderBy: 'order_date DESC, created_at DESC',
    );
    final result = <Map<String, Object?>>[];
    for (final order in orders) {
      final lines = await db.query(
        'sales_order_lines',
        where: 'order_id = ?',
        whereArgs: [order['id']],
      );
      final enrichedLines = <Map<String, Object?>>[];
      for (final line in lines) {
        final shippedRows = await db.query(
          'shipment_lines',
          columns: ['quantity_decimal'],
          where: 'order_line_id = ?',
          whereArgs: [line['id']],
        );
        final shipped = shippedRows.fold<Decimal>(
          Decimal.zero,
          (total, row) =>
              total + Decimal.parse(row['quantity_decimal']! as String),
        );
        final productRows = await db.query(
          'products',
          columns: ['sku', 'name'],
          where: 'id = ?',
          whereArgs: [line['product_id']],
          limit: 1,
        );
        enrichedLines.add({
          ...line,
          'shipped_quantity_decimal': shipped.toString(),
          'remaining_quantity_decimal':
              (Decimal.parse(line['quantity_decimal']! as String) - shipped)
                  .toString(),
          'product_sku': productRows.firstOrNull?['sku'],
          'product_name': productRows.firstOrNull?['name'],
        });
      }
      final shipments = await db.query(
        'shipments',
        where: 'order_id = ?',
        whereArgs: [order['id']],
        orderBy: 'shipment_date, posted_at',
      );
      final shipmentDetails = <Map<String, Object?>>[];
      for (final shipment in shipments) {
        final shipmentLines = await db.query(
          'shipment_lines',
          where: 'shipment_id = ?',
          whereArgs: [shipment['id']],
          orderBy: 'sequence',
        );
        shipmentDetails.add({...shipment, 'lines': shipmentLines});
      }
      result.add({
        ...order,
        'lines': enrichedLines,
        'shipments': shipmentDetails,
      });
    }
    return result;
  }

  Future<String> createShipment({
    required String orderId,
    String? reference,
    required DateTime shipmentDate,
    required String sourceLocationId,
    required List<LocalShipmentLine> lines,
    String notes = '',
  }) async {
    await _guard(LocalPermissions.salesManage);
    // The shipment reference is generated here and kept in the database/audit
    // trail; it is never typed or shown on a screen.
    final normalizedReference = reference?.trim().isNotEmpty ?? false
        ? reference!.trim()
        : 'SHIP-${DateTime.now().toUtc().microsecondsSinceEpoch}-'
              '${_newId().substring(0, 8)}';
    if (lines.isEmpty) {
      throw StateError('Enter at least one shipment quantity.');
    }
    final seenLines = <String>{};
    for (final line in lines) {
      _validateBusinessQuantity(line.quantity, 'Shipment quantity');
      if (!seenLines.add(line.orderLineId)) {
        throw StateError('Do not repeat a sales order line in one shipment.');
      }
    }
    final shipmentId = _newId();
    final postedAt = DateTime.now().toUtc();
    final timestamp = postedAt.toIso8601String();
    return _localDatabase.database.transaction((txn) async {
      final orders = await txn.query(
        'sales_orders',
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orders.isEmpty || orders.first['status'] != 'CONFIRMED') {
        throw StateError('Only a confirmed sales order can be shipped.');
      }
      await _requireActiveLocation(txn, sourceLocationId);
      if ((await txn.query(
        'shipments',
        columns: ['id'],
        where: 'reference = ?',
        whereArgs: [normalizedReference],
        limit: 1,
      )).isNotEmpty) {
        throw StateError('A shipment already uses this reference.');
      }

      final orderLines = await txn.query(
        'sales_order_lines',
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      final byId = {for (final row in orderLines) row['id']! as String: row};
      final shippedRows = await txn.rawQuery(
        '''
        SELECT sl.order_line_id, sl.quantity_decimal
        FROM shipment_lines sl
        JOIN shipments s ON s.id = sl.shipment_id
        WHERE s.order_id = ?
      ''',
        [orderId],
      );
      final shipped = <String, Decimal>{};
      for (final row in shippedRows) {
        final lineId = row['order_line_id']! as String;
        shipped.update(
          lineId,
          (value) => value + Decimal.parse(row['quantity_decimal']! as String),
          ifAbsent: () => Decimal.parse(row['quantity_decimal']! as String),
        );
      }

      final normalizedLines = <Map<String, Object?>>[];
      for (final line in lines) {
        final orderLine = byId[line.orderLineId];
        if (orderLine == null) {
          throw StateError('A shipment line must belong to this sales order.');
        }
        final ordered = Decimal.parse(orderLine['quantity_decimal']! as String);
        final previouslyShipped = shipped[line.orderLineId] ?? Decimal.zero;
        if (previouslyShipped + line.quantity > ordered) {
          throw StateError(
            'Shipment quantity exceeds the remaining order quantity.',
          );
        }
        final productRows = await txn.rawQuery(
          '''
          SELECT p.active, u.code
          FROM products p JOIN units u ON u.id = p.base_unit_id
          WHERE p.id = ?
        ''',
          [orderLine['product_id']],
        );
        if (productRows.isEmpty || productRows.first['active'] != 1) {
          throw StateError(
            'A shipped product must be active and have a base unit.',
          );
        }
        normalizedLines.add({
          'line': line,
          'orderLine': orderLine,
          'productId': orderLine['product_id']! as String,
          'baseUnitCode': productRows.first['code']! as String,
          'unitPrice': Decimal.parse(
            orderLine['unit_price_decimal']! as String,
          ),
        });
        shipped[line.orderLineId] = previouslyShipped + line.quantity;
      }

      await txn.insert('shipments', {
        'id': shipmentId,
        'order_id': orderId,
        'reference': normalizedReference,
        'shipment_date': _dateOnly(shipmentDate),
        'posted_at': timestamp,
        'notes': notes.trim(),
      });
      final inventory = LocalInventoryRepository.delegated(
        _localDatabase,
        _authorization,
      );
      for (var index = 0; index < normalizedLines.length; index++) {
        final item = normalizedLines[index];
        final line = item['line']! as LocalShipmentLine;
        final orderLine = item['orderLine']! as Map<String, Object?>;
        final productId = item['productId']! as String;
        final unitPrice = item['unitPrice']! as Decimal;
        final movementId = await inventory.postMovementInTransaction(
          txn,
          reference: '$normalizedReference-${index + 1}',
          movementType: 'ISSUE',
          postedAt: postedAt,
          entries: [
            LocalStockEntry(
              productId: productId,
              locationId: sourceLocationId,
              baseUnitCode: item['baseUnitCode']! as String,
              quantityDelta: -line.quantity,
            ),
          ],
          reason: 'SALES_SHIPMENT:$normalizedReference',
          originEventId: 'sales-shipment:$shipmentId:${orderLine['id']}',
        );
        await txn.insert('shipment_lines', {
          'id': _newId(),
          'shipment_id': shipmentId,
          'order_line_id': orderLine['id'],
          'product_id': productId,
          'quantity_decimal': line.quantity.toString(),
          'unit_price_decimal': unitPrice.toString(),
          'revenue_decimal': (line.quantity * unitPrice).toStringAsFixed(2),
          'movement_id': movementId,
          'sequence': index + 1,
        });
      }

      final receivableTotal = normalizedLines.fold<Decimal>(
        Decimal.zero,
        (sum, item) =>
            sum +
            (item['line']! as LocalShipmentLine).quantity *
                (item['unitPrice']! as Decimal),
      );
      final customerRows = await txn.query(
        'customers',
        columns: ['name'],
        where: 'id = ?',
        whereArgs: [orders.first['customer_id']],
        limit: 1,
      );
      await txn.insert('money_receivables', {
        'id': 'AR-$shipmentId',
        'reference': 'AR-$normalizedReference',
        'customer_id': orders.first['customer_id'],
        'customer_name': customerRows.isEmpty
            ? '${orders.first['customer_id']}'
            : '${customerRows.first['name']}',
        'source': 'SHIPMENT',
        'source_id': shipmentId,
        'amount_decimal': receivableTotal.toStringAsFixed(2),
        'due_date': _dateOnly(shipmentDate.add(const Duration(days: 7))),
        'status': 'OPEN',
        'note': '',
        'created_at': timestamp,
      });

      final fullyShipped = orderLines.every((row) {
        final ordered = Decimal.parse(row['quantity_decimal']! as String);
        return (shipped[row['id']! as String] ?? Decimal.zero) >= ordered;
      });
      if (fullyShipped) {
        await txn.update(
          'sales_orders',
          {'status': 'COMPLETED', 'updated_at': timestamp},
          where: 'id = ?',
          whereArgs: [orderId],
        );
      }
      await _recordBusinessEvent(
        txn,
        action: 'SALES_SHIPMENT_POSTED',
        entityType: 'SHIPMENT',
        entityId: shipmentId,
        payload: {
          'reference': normalizedReference,
          'orderId': orderId,
          'shipmentDate': _dateOnly(shipmentDate),
          'lines': lines
              .map(
                (line) => {
                  'orderLineId': line.orderLineId,
                  'quantity': line.quantity.toString(),
                },
              )
              .toList(),
        },
        occurredAt: timestamp,
      );
      return shipmentId;
    });
  }

  /// Expense references are generated locally and kept in the database only:
  /// `EXP-YYYYMM-0001`. Existing explicit references are still accepted so old
  /// records and migrations keep working.
  Future<String> _nextExpenseReference(
    DatabaseExecutor txn,
    int year,
    int month,
  ) async {
    final prefix = 'EXP-$year${month.toString().padLeft(2, '0')}-';
    final rows = await txn.query(
      'monthly_expenses',
      columns: ['reference'],
      where: 'year = ? AND month = ? AND reference LIKE ?',
      whereArgs: [year, month, '$prefix%'],
    );
    final used = rows
        .map((row) => '${row['reference']}')
        .where((value) => value.startsWith(prefix))
        .map((value) => value.substring(prefix.length))
        .toSet();
    var sequence = 1;
    while (used.contains(sequence.toString().padLeft(4, '0'))) {
      sequence++;
    }
    return '$prefix${sequence.toString().padLeft(4, '0')}';
  }

  Future<String> recordMonthlyExpense({
    required int year,
    required int month,
    required String expenseType,
    required Decimal amount,
    required DateTime expenseDate,
    required String description,
    String reference = '',
  }) async {
    await _guard(LocalPermissions.financeManage);
    const supportedTypes = {
      'LABOR',
      'ELECTRICITY',
      'MAINTENANCE',
      'OTHER_INDUSTRIAL',
      'TAX',
    };
    if (year < 2020 || year > 2100 || month < 1 || month > 12) {
      throw StateError('Select a valid expense year and month.');
    }
    if (!supportedTypes.contains(expenseType)) {
      throw StateError(
        'Select an expense type defined by factory policy. Water utility expenses are not supported.',
      );
    }
    _validateBusinessMoney(amount, 'Expense amount', maximumScale: 2);
    if (description.trim().isEmpty) {
      throw StateError('Expense description is required.');
    }
    final normalizedReference = reference.trim();
    final expenseId = _newId();
    final now = DateTime.now().toUtc().toIso8601String();
    await _localDatabase.database.transaction((txn) async {
      if (normalizedReference.isNotEmpty &&
          (await txn.query(
            'monthly_expenses',
            columns: ['id'],
            where: 'year = ? AND month = ? AND reference = ?',
            whereArgs: [year, month, normalizedReference],
            limit: 1,
          )).isNotEmpty) {
        throw StateError(
          'An expense already uses this reference in the month.',
        );
      }
      await txn.insert('monthly_expenses', {
        'id': expenseId,
        'year': year,
        'month': month,
        'expense_type': expenseType,
        'profit_treatment': expenseType == 'TAX' ? 'EXCLUDED' : 'INCLUDED',
        'amount_decimal': amount.toString(),
        'status': 'ACTIVE',
        'expense_date': _dateOnly(expenseDate),
        'reference': normalizedReference.isNotEmpty
            ? normalizedReference
            : await _nextExpenseReference(txn, year, month),
        'description': description.trim(),
        'reversal_reason': '',
        'created_by': null,
        'created_at': now,
      });
      await _recordBusinessEvent(
        txn,
        action: 'MONTHLY_EXPENSE_RECORDED',
        entityType: 'MONTHLY_EXPENSE',
        entityId: expenseId,
        payload: {
          'year': year,
          'month': month,
          'expenseType': expenseType,
          'amount': amount.toString(),
          'reference': normalizedReference,
        },
        occurredAt: now,
      );
    });
    return expenseId;
  }

  Future<List<Map<String, Object?>>> listMonthlyExpenses({
    required int year,
    required int month,
  }) async {
    await _guard(LocalPermissions.financeView);
    return _localDatabase.database.query(
      'monthly_expenses',
      where: 'year = ? AND month = ? AND expense_type <> ?',
      whereArgs: [year, month, 'WATER'],
      orderBy: 'expense_date DESC, created_at DESC',
    );
  }

  Future<Map<String, Object?>> monthlyOperationsSummary({
    required int year,
    required int month,
  }) async {
    await _guard(LocalPermissions.financeView);
    if (year < 2020 || year > 2100 || month < 1 || month > 12) {
      throw ArgumentError('Select a valid year and month.');
    }
    final result = await LocalFinanceRepository.delegated(
      _localDatabase,
      _authorization,
    ).calculateMonthlyProfit(year: year, month: month);
    final blockers = <String>[
      if (result.missingExpenseTypes.isNotEmpty)
        'Missing confirmed expense entries: '
            '${result.missingExpenseTypes.join(', ')}.',
      if (!result.cogsComplete)
        'No local authoritative product material-cost snapshots exist; '
            'shipped COGS and profit cannot be calculated.',
      if (!result.wasteComplete)
        'A qualifying waste record has no valid last-purchase-cost valuation.',
    ];
    return {
      'year': year,
      'month': month,
      'status': result.status,
      'expenseTotals': result.expenseTotals.map(
        (key, value) => MapEntry(key, value.toStringAsFixed(2)),
      ),
      'recordedExpenseTypes': result.recordedExpenseTypes,
      'missingExpenseTypes': result.missingExpenseTypes,
      'operatingExpenses': result.operatingExpenses.toStringAsFixed(2),
      'taxExpense': result.tax.toStringAsFixed(2),
      'revenueFromShipments': result.revenue.toStringAsFixed(2),
      'cogs': result.cogsComplete ? result.cogs.toStringAsFixed(2) : null,
      'cogsComplete': result.cogsComplete,
      'expensesComplete': result.expensesComplete,
      'wasteComplete': result.wasteComplete,
      'qualifyingWaste': result.qualifyingWaste.toStringAsFixed(2),
      'monthlyResult': result.isComplete
          ? result.monthlyResult.toStringAsFixed(2)
          : null,
      'lossCarryForward': result.openingAccumulatedLoss.toStringAsFixed(2),
      'lossRecovered': result.lossRecovered.toStringAsFixed(2),
      'closingAccumulatedLoss': result.closingAccumulatedLoss.toStringAsFixed(
        2,
      ),
      'profitAfterLossRecovery': result.isComplete
          ? result.profitAfterLossRecovery.toStringAsFixed(2)
          : null,
      'isComplete': result.isComplete,
      'profitBlockers': blockers,
    };
  }

  Future<Map<String, Object?>> finalizeMonthlyProfit({
    required int year,
    required int month,
    String? finalizedBy,
  }) async {
    await _guard(LocalPermissions.financeManage);
    await LocalFinanceRepository.delegated(
      _localDatabase,
      _authorization,
    ).finalizeMonthlyProfit(year: year, month: month, finalizedBy: finalizedBy);
    return monthlyOperationsSummary(year: year, month: month);
  }

  Future<Map<String, Object?>> reopenMonthlyProfit({
    required int year,
    required int month,
    required String reason,
    String? reopenedBy,
  }) async {
    await _guard(LocalPermissions.financeManage);
    await LocalFinanceRepository.delegated(
      _localDatabase,
      _authorization,
    ).reopenMonthlyProfit(
      year: year,
      month: month,
      reason: reason,
      reopenedBy: reopenedBy,
    );
    return monthlyOperationsSummary(year: year, month: month);
  }

  Future<Decimal?> lastPurchaseCostAsOf({
    required String productId,
    required DateTime asOf,
  }) async {
    await _guard(LocalPermissions.financeView);
    return _lastPurchaseCostAsOf(
      _localDatabase.database,
      productId: productId,
      asOf: asOf.toUtc().toIso8601String(),
    );
  }

  Future<String> issueProductionMaterial({
    required String orderId,
    required String productId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
    String? createdBy,
  }) async {
    await _guard(LocalPermissions.productionMaterial);
    _validateBusinessQuantity(quantity, 'Material issue quantity');
    final key = submissionKey?.trim().isNotEmpty == true
        ? submissionKey!.trim()
        : _newId();
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final prior = await txn.query(
        'production_material_issues',
        where: 'order_id = ? AND submission_key = ?',
        whereArgs: [orderId, key],
        limit: 1,
      );
      if (prior.isNotEmpty) {
        final row = prior.first;
        if (row['product_id'] == productId &&
            row['quantity_decimal'] == quantity.toString()) {
          return row['id']! as String;
        }
        throw StateError('A material issue was replayed with different data.');
      }
      final order = await _requireActiveProductionOrder(txn, orderId);
      final sourceLocationId = order['source_location_id']! as String;
      await _requireActiveLocation(txn, sourceLocationId);
      final unitRows = await txn.rawQuery(
        '''
        SELECT u.code
        FROM products p JOIN units u ON u.id = p.base_unit_id
        WHERE p.id = ?
      ''',
        [productId],
      );
      if (unitRows.isEmpty) {
        throw StateError('The issued material has no valid base unit.');
      }
      final unitCost = await _lastPurchaseCostAsOf(
        txn,
        productId: productId,
        asOf: occurredAt.toUtc().toIso8601String(),
      );
      if (unitCost == null) {
        throw StateError(
          'No valid last purchase cost exists for this material on the issue date. '
          'Record a priced purchase receipt first; no substitute price is permitted.',
        );
      }
      final issueId = _newId();
      final movementId =
          await LocalInventoryRepository.delegated(
            _localDatabase,
            _authorization,
          ).postMovementInTransaction(
            txn,
            reference: 'MI-$orderId-$key',
            movementType: 'ISSUE',
            postedAt: occurredAt,
            entries: [
              LocalStockEntry(
                productId: productId,
                locationId: sourceLocationId,
                baseUnitCode: unitRows.first['code']! as String,
                quantityDelta: -quantity,
              ),
            ],
            reason: 'PRODUCTION_MATERIAL_ISSUE',
            actorId: createdBy,
            originEventId: 'production-material-issue:$issueId',
          );
      final totalCost = _money(quantity * unitCost);
      await txn.insert('production_material_issues', {
        'id': issueId,
        'order_id': orderId,
        'product_id': productId,
        'submission_key': key,
        'quantity_decimal': quantity.toString(),
        'unit_cost_decimal': unitCost.toString(),
        'total_cost_decimal': totalCost.toStringAsFixed(2),
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'movement_id': movementId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_MATERIAL_ISSUED',
        entityType: 'PRODUCTION_MATERIAL_ISSUE',
        entityId: issueId,
        payload: {
          'orderId': orderId,
          'productId': productId,
          'quantity': quantity.toString(),
          'unitCost': unitCost.toString(),
          'totalCost': totalCost.toString(),
          'notes': notes.trim(),
        },
        occurredAt: occurredAt.toUtc().toIso8601String(),
      );
      return issueId;
    });
  }

  /// Total quantity issued to one production order, keyed by material id.
  /// Used by the production screen to suggest how much raw material a
  /// planned output still needs.
  Future<Map<String, Decimal>> productionOrderIssuedQuantities(
    String orderId,
  ) async {
    await _guard(LocalPermissions.productionView);
    final rows = await _localDatabase.database.query(
      'production_material_issues',
      columns: ['product_id', 'quantity_decimal'],
      where: 'order_id = ?',
      whereArgs: [orderId],
    );
    final totals = <String, Decimal>{};
    for (final row in rows) {
      final materialId = row['product_id']! as String;
      totals[materialId] =
          (totals[materialId] ?? Decimal.zero) +
          Decimal.parse(row['quantity_decimal']! as String);
    }
    return totals;
  }

  /// Active production orders with Decimal-aggregated output, waste, and
  /// persisted cost snapshots. Missing waste valuation is returned as null so
  /// a report can never display it as a confirmed zero.
  Future<List<Map<String, Object?>>> productionReport() async {
    await _guard(LocalPermissions.reportsView);
    final db = _localDatabase.database;
    final orders = await db.rawQuery('''
      SELECT o.*, p.name AS product_name, p.sku, u.code AS unit_code,
             u.name AS unit_name
      FROM production_orders o
      JOIN products p ON p.id = o.product_id
      JOIN units u ON u.id = p.base_unit_id
      ORDER BY o.created_at DESC, o.reference
    ''');
    final rows = <Map<String, Object?>>[];
    for (final order in orders) {
      final orderId = order['id']! as String;
      final results = await db.query(
        'production_results',
        columns: ['good_quantity_decimal', 'scrap_quantity_decimal'],
        where: 'order_id = ?',
        whereArgs: [orderId],
      );
      var good = Decimal.zero;
      var scrap = Decimal.zero;
      for (final result in results) {
        good += Decimal.parse(result['good_quantity_decimal']! as String);
        scrap += Decimal.parse(result['scrap_quantity_decimal']! as String);
      }

      final waste = await db.rawQuery(
        '''
        SELECT quantity_decimal, total_cost_decimal, valuation_status,
               qualifies_for_profit
        FROM production_material_waste w
        WHERE w.order_id = ? AND w.reversal_of IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM production_material_waste r WHERE r.reversal_of = w.id
          )
      ''',
        [orderId],
      );
      var wasteQuantity = Decimal.zero;
      var wasteCost = Decimal.zero;
      var qualifyingWasteCost = Decimal.zero;
      var wasteValuationMissing = false;
      for (final record in waste) {
        wasteQuantity += Decimal.parse(record['quantity_decimal']! as String);
        final cost = record['total_cost_decimal'] as String?;
        if (record['valuation_status'] == 'MISSING_LPC' || cost == null) {
          wasteValuationMissing = true;
          continue;
        }
        final parsed = Decimal.parse(cost);
        wasteCost += parsed;
        if (record['qualifies_for_profit'] == 1) {
          qualifyingWasteCost += parsed;
        }
      }

      final snapshots = await db.query(
        'production_cost_snapshots',
        columns: [
          'total_material_cost_decimal',
          'qualifying_waste_cost_decimal',
          'unit_cost_decimal',
        ],
        where: 'order_id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      final snapshot = snapshots.firstOrNull;

      final operations = await db.query(
        'production_order_operations',
        where: 'order_id = ?',
        whereArgs: [orderId],
        orderBy: 'sequence',
      );
      final operationProgress = <Map<String, Object?>>[];
      for (final operation in operations) {
        final progressRows = await db.query(
          'production_progress',
          columns: ['quantity_decimal'],
          where: 'operation_id = ?',
          whereArgs: [operation['id']],
        );
        final processed = progressRows.fold<Decimal>(
          Decimal.zero,
          (total, row) =>
              total + Decimal.parse(row['quantity_decimal']! as String),
        );
        operationProgress.add({
          ...operation,
          'processed_quantity_decimal': processed.toString(),
        });
      }

      rows.add({
        ...order,
        'good_quantity': good.toString(),
        'scrap_quantity': scrap.toString(),
        'waste_quantity': wasteQuantity.toString(),
        'waste_cost': wasteValuationMissing ? null : wasteCost.toString(),
        'qualifying_waste_cost': wasteValuationMissing
            ? null
            : qualifyingWasteCost.toString(),
        'waste_valuation_missing': wasteValuationMissing,
        'total_material_cost': snapshot?['total_material_cost_decimal'],
        'snapshot_unit_cost': snapshot?['unit_cost_decimal'],
        'operations': operationProgress,
      });
    }
    return rows;
  }

  /// Active measured waste records with product and order context. Reversed
  /// records and their reversals are excluded from active reports.
  Future<List<Map<String, Object?>>> wasteReport() async {
    await _guard(LocalPermissions.reportsView);
    return _localDatabase.database.rawQuery('''
      SELECT w.id, w.order_id, o.reference AS order_reference,
             w.material_id, p.name AS material_name, u.code AS unit_code,
             u.name AS unit_name,
             w.quantity_decimal, w.unit_cost_decimal, w.total_cost_decimal,
             w.valuation_status, w.expected_count_decimal,
             w.actual_count_decimal, w.difference_count_decimal,
             w.waste_percent_decimal, w.target_percent_decimal,
             w.qualifies_for_profit, w.roll_reference, w.occurred_at
      FROM production_material_waste w
      JOIN production_orders o ON o.id = w.order_id
      JOIN products p ON p.id = w.material_id
      JOIN units u ON u.id = p.base_unit_id
      WHERE w.reversal_of IS NULL
        AND NOT EXISTS (
          SELECT 1 FROM production_material_waste r WHERE r.reversal_of = w.id
        )
      ORDER BY w.occurred_at DESC
    ''');
  }

  Future<String> returnProductionMaterial({
    required String orderId,
    required String productId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
    String? createdBy,
  }) async {
    await _guard(LocalPermissions.productionMaterial);
    _validateBusinessQuantity(quantity, 'Returned material quantity');
    final key = submissionKey?.trim().isNotEmpty == true
        ? submissionKey!.trim()
        : _newId();
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final prior = await txn.query(
        'production_material_returns',
        where: 'order_id = ? AND submission_key = ?',
        whereArgs: [orderId, key],
        limit: 1,
      );
      if (prior.isNotEmpty) {
        final row = prior.first;
        if (row['product_id'] == productId &&
            row['quantity_decimal'] == quantity.toString()) {
          return row['id']! as String;
        }
        throw StateError('A material return was replayed with different data.');
      }
      final order = await _requireActiveProductionOrder(txn, orderId);
      final sourceLocationId = order['source_location_id']! as String;
      await _requireActiveLocation(txn, sourceLocationId);
      final unitRows = await txn.rawQuery(
        '''
        SELECT u.code
        FROM products p JOIN units u ON u.id = p.base_unit_id
        WHERE p.id = ?
        ''',
        [productId],
      );
      if (unitRows.isEmpty) {
        throw StateError('The returned material has no valid base unit.');
      }
      // A return cannot exceed what was issued and not already returned or
      // recorded as waste: usable leftovers only, never the consumed portion.
      final issuedRows = await txn.query(
        'production_material_issues',
        columns: ['quantity_decimal', 'unit_cost_decimal'],
        where: 'order_id = ? AND product_id = ?',
        whereArgs: [orderId, productId],
      );
      final issuedQuantity = issuedRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      // Returned material keeps the original cost at which it was issued to
      // this order. When an order received several issues at different costs,
      // the weighted average of those issue records is the original cost of
      // the stock now going back. A later purchase price must never revalue a
      // returned leftover.
      final issuedCost = issuedRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total +
            Decimal.parse(row['quantity_decimal']! as String) *
                Decimal.parse(row['unit_cost_decimal']! as String),
      );
      final priorWasteRows = await txn.rawQuery(
        '''
        SELECT w.quantity_decimal
        FROM production_material_waste w
        WHERE w.order_id = ? AND w.material_id = ?
          AND w.reversal_of IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM production_material_waste r WHERE r.reversal_of = w.id
          )
        ''',
        [orderId, productId],
      );
      final priorWaste = priorWasteRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      final priorReturnRows = await txn.query(
        'production_material_returns',
        columns: ['quantity_decimal'],
        where: 'order_id = ? AND product_id = ?',
        whereArgs: [orderId, productId],
      );
      final priorReturned = priorReturnRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      if (priorReturned + quantity + priorWaste > issuedQuantity) {
        throw StateError(
          'Returned leftovers cannot exceed the material issued to this order '
          'that is not already consumed, wasted, or returned.',
        );
      }
      final unitCost = issuedQuantity <= Decimal.zero
          ? null
          : _divide(issuedCost, issuedQuantity, scale: 6);
      if (unitCost == null) {
        throw StateError(
          'No material was issued to this order, so there is no original '
          'issue cost to return.',
        );
      }
      final returnId = _newId();
      final movementId =
          await LocalInventoryRepository.delegated(
            _localDatabase,
            _authorization,
          ).postMovementInTransaction(
            txn,
            reference: 'MR-$orderId-$key',
            movementType: 'RECEIPT',
            postedAt: occurredAt,
            entries: [
              LocalStockEntry(
                productId: productId,
                locationId: sourceLocationId,
                baseUnitCode: unitRows.first['code']! as String,
                quantityDelta: quantity,
              ),
            ],
            reason: 'PRODUCTION_MATERIAL_LEFTOVER_RETURN',
            actorId: createdBy,
            originEventId: 'production-material-return:$returnId',
          );
      final totalCost = _money(quantity * unitCost);
      await txn.insert('production_material_returns', {
        'id': returnId,
        'order_id': orderId,
        'product_id': productId,
        'submission_key': key,
        'quantity_decimal': quantity.toString(),
        'unit_cost_decimal': unitCost.toString(),
        'total_cost_decimal': totalCost.toStringAsFixed(2),
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'movement_id': movementId,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_MATERIAL_LEFTOVER_RETURNED',
        entityType: 'PRODUCTION_MATERIAL_RETURN',
        entityId: returnId,
        payload: {
          'orderId': orderId,
          'productId': productId,
          'quantity': quantity.toString(),
          'unitCost': unitCost.toString(),
          'totalCost': totalCost.toString(),
          'notes': notes.trim(),
        },
        occurredAt: occurredAt.toUtc().toIso8601String(),
      );
      return returnId;
    });
  }

  /// Alias kept for callers/tests that use the descriptive name.
  Future<String> returnProductionMaterialToInventory({
    required String orderId,
    required String productId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
    String? createdBy,
  }) => returnProductionMaterial(
    orderId: orderId,
    productId: productId,
    quantity: quantity,
    occurredAt: occurredAt,
    submissionKey: submissionKey,
    notes: notes,
    createdBy: createdBy,
  );

  /// Alias kept for callers/tests that describe the action as recording a
  /// leftover rather than returning it.
  Future<String> recordProductionMaterialLeftover({
    required String orderId,
    required String productId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? submissionKey,
    String notes = '',
    String? createdBy,
  }) => returnProductionMaterial(
    orderId: orderId,
    productId: productId,
    quantity: quantity,
    occurredAt: occurredAt,
    submissionKey: submissionKey,
    notes: notes,
    createdBy: createdBy,
  );

  Future<String> recordProductionMaterialWaste({
    required String orderId,
    required String materialId,
    required Decimal quantity,
    required DateTime occurredAt,
    String? resultId,
    String? operationId,
    Decimal? expectedCount,
    Decimal? actualCount,
    Decimal? targetPercent,
    bool qualifiesForProfit = false,
    String rollReference = '',
    String? submissionKey,
    String? createdBy,
  }) async {
    await _guard(LocalPermissions.productionWaste);
    _validateBusinessQuantity(quantity, 'Waste quantity');
    if (expectedCount != null && expectedCount < Decimal.zero) {
      throw StateError('Expected count cannot be negative.');
    }
    if (actualCount != null && actualCount < Decimal.zero) {
      throw StateError('Actual count cannot be negative.');
    }
    if (targetPercent != null &&
        (targetPercent < Decimal.zero ||
            targetPercent > Decimal.fromInt(100))) {
      throw StateError('Waste target must be between 0 and 100 percent.');
    }
    final key = submissionKey?.trim().isNotEmpty == true
        ? submissionKey!.trim()
        : _newId();
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final prior = await txn.query(
        'production_material_waste',
        where: 'order_id = ? AND submission_key = ?',
        whereArgs: [orderId, key],
        limit: 1,
      );
      if (prior.isNotEmpty) {
        final row = prior.first;
        if (row['material_id'] == materialId &&
            row['quantity_decimal'] == quantity.toString()) {
          return row['id']! as String;
        }
        throw StateError('A waste record was replayed with different data.');
      }
      await _requireActiveProductionOrder(txn, orderId);
      if (resultId != null) {
        final results = await txn.query(
          'production_results',
          columns: ['id'],
          where: 'id = ? AND order_id = ?',
          whereArgs: [resultId, orderId],
          limit: 1,
        );
        if (results.isEmpty) {
          throw StateError(
            'The production result does not belong to this order.',
          );
        }
      }
      if (operationId != null) {
        final operations = await txn.query(
          'production_order_operations',
          columns: ['id'],
          where: 'id = ? AND order_id = ?',
          whereArgs: [operationId, orderId],
          limit: 1,
        );
        if (operations.isEmpty) {
          throw StateError(
            'The production operation does not belong to this order.',
          );
        }
      }
      final issuedRows = await txn.query(
        'production_material_issues',
        columns: ['quantity_decimal'],
        where: 'order_id = ? AND product_id = ?',
        whereArgs: [orderId, materialId],
      );
      final issuedQuantity = issuedRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      final priorWasteRows = await txn.rawQuery(
        '''
        SELECT w.quantity_decimal
        FROM production_material_waste w
        WHERE w.order_id = ? AND w.material_id = ?
          AND w.reversal_of IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM production_material_waste r WHERE r.reversal_of = w.id
          )
        ''',
        [orderId, materialId],
      );
      final priorWaste = priorWasteRows.fold<Decimal>(
        Decimal.zero,
        (total, row) =>
            total + Decimal.parse(row['quantity_decimal']! as String),
      );
      if (priorWaste + quantity > issuedQuantity) {
        throw StateError(
          'Recorded waste cannot exceed the material issued to this order. '
          'Issue the consumed material to production before recording its waste.',
        );
      }
      final unitCost = await _lastPurchaseCostAsOf(
        txn,
        productId: materialId,
        asOf: occurredAt.toUtc().toIso8601String(),
      );
      final wasteId = _newId();
      Decimal? difference;
      Decimal? wastePercent;
      if (expectedCount != null && actualCount != null) {
        final rawDifference = expectedCount - actualCount;
        difference = rawDifference < Decimal.zero
            ? Decimal.zero
            : rawDifference;
        wastePercent = expectedCount == Decimal.zero
            ? null
            : _divide(
                difference * Decimal.fromInt(100),
                expectedCount,
                scale: 4,
              );
      }
      final totalCost = unitCost == null ? null : _money(quantity * unitCost);
      await txn.insert('production_material_waste', {
        'id': wasteId,
        'order_id': orderId,
        'result_id': resultId,
        'operation_id': operationId,
        'material_id': materialId,
        'submission_key': key,
        'quantity_decimal': quantity.toString(),
        'unit_cost_decimal': unitCost?.toString(),
        'total_cost_decimal': totalCost?.toStringAsFixed(2),
        'valuation_status': unitCost == null ? 'MISSING_LPC' : 'VALUED',
        'expected_count_decimal': expectedCount?.toString(),
        'actual_count_decimal': actualCount?.toString(),
        'difference_count_decimal': difference?.toString(),
        'waste_percent_decimal': wastePercent?.toString(),
        'target_percent_decimal': targetPercent?.toString(),
        'qualifies_for_profit': qualifiesForProfit ? 1 : 0,
        'roll_reference': rollReference.trim(),
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'posted_at': DateTime.now().toUtc().toIso8601String(),
        'reversal_of': null,
        'reversal_reason': '',
        'created_by': createdBy,
      });
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_MATERIAL_WASTE_RECORDED',
        entityType: 'PRODUCTION_MATERIAL_WASTE',
        entityId: wasteId,
        payload: {
          'orderId': orderId,
          'materialId': materialId,
          'quantity': quantity.toString(),
          'unitCost': unitCost?.toString(),
          'totalCost': totalCost?.toString(),
          'qualifiesForProfit': qualifiesForProfit,
          'wastePercent': wastePercent?.toString(),
        },
        occurredAt: occurredAt.toUtc().toIso8601String(),
      );
      return wasteId;
    });
  }

  Future<String> reverseProductionMaterialWaste({
    required String wasteId,
    required String reason,
    DateTime? reversedAt,
    String? createdBy,
  }) async {
    await _guard(LocalPermissions.productionWaste);
    final normalizedReason = reason.trim();
    if (normalizedReason.isEmpty) {
      throw StateError('A reversal reason is required.');
    }
    final db = _localDatabase.database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'production_material_waste',
        where: 'id = ?',
        whereArgs: [wasteId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Waste record not found.');
      final original = rows.first;
      if (original['reversal_of'] != null) {
        throw StateError('A reversal record cannot be reversed again.');
      }
      await _requireActiveProductionOrder(txn, original['order_id']! as String);
      final priorReversal = await txn.query(
        'production_material_waste',
        columns: ['id'],
        where: 'reversal_of = ?',
        whereArgs: [wasteId],
        limit: 1,
      );
      if (priorReversal.isNotEmpty) {
        throw StateError('This waste record has already been reversed.');
      }
      final at = (reversedAt ?? DateTime.now()).toUtc();
      final reversalId = _newId();
      await txn.insert('production_material_waste', {
        'id': reversalId,
        'order_id': original['order_id'],
        'result_id': original['result_id'],
        'operation_id': original['operation_id'],
        'material_id': original['material_id'],
        'submission_key': 'reversal:$reversalId',
        'quantity_decimal': original['quantity_decimal'],
        'unit_cost_decimal': original['unit_cost_decimal'],
        'total_cost_decimal': original['total_cost_decimal'],
        'valuation_status': original['valuation_status'],
        'expected_count_decimal': original['expected_count_decimal'],
        'actual_count_decimal': original['actual_count_decimal'],
        'difference_count_decimal': original['difference_count_decimal'],
        'waste_percent_decimal': original['waste_percent_decimal'],
        'target_percent_decimal': original['target_percent_decimal'],
        'qualifies_for_profit': 0,
        'roll_reference': original['roll_reference'],
        'occurred_at': original['occurred_at'],
        'posted_at': at.toIso8601String(),
        'reversal_of': wasteId,
        'reversal_reason': normalizedReason,
        'created_by': createdBy,
      });
      await _recordBusinessEvent(
        txn,
        action: 'PRODUCTION_MATERIAL_WASTE_REVERSED',
        entityType: 'PRODUCTION_MATERIAL_WASTE',
        entityId: wasteId,
        payload: {'reversalId': reversalId, 'reason': normalizedReason},
        occurredAt: at.toIso8601String(),
      );
      return reversalId;
    });
  }

  Future<void> _appendLastPurchaseCost(
    DatabaseExecutor txn, {
    required String productId,
    required Decimal pricePerBaseUnit,
    required String receiptLineId,
    required String effectiveAt,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await txn.insert('last_purchase_cost_history', {
      'id': _newId(),
      'product_id': productId,
      'price_per_base_unit_decimal': pricePerBaseUnit.toString(),
      'source_purchase_receipt_line_id': receiptLineId,
      'effective_at': effectiveAt,
      'recorded_at': now,
    });
    final current = await txn.query(
      'last_purchase_costs',
      columns: ['effective_at'],
      where: 'product_id = ?',
      whereArgs: [productId],
      limit: 1,
    );
    if (current.isEmpty ||
        (current.first['effective_at']! as String).compareTo(effectiveAt) <=
            0) {
      await txn.insert('last_purchase_costs', {
        'product_id': productId,
        'price_per_base_unit_decimal': pricePerBaseUnit.toString(),
        'source_purchase_receipt_line_id': receiptLineId,
        'effective_at': effectiveAt,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<Decimal?> _lastPurchaseCostAsOf(
    DatabaseExecutor db, {
    required String productId,
    required String asOf,
  }) async {
    final rows = await db.query(
      'last_purchase_cost_history',
      columns: ['price_per_base_unit_decimal'],
      where: 'product_id = ? AND effective_at <= ?',
      whereArgs: [productId, asOf],
      orderBy: 'effective_at DESC, recorded_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Decimal.parse(rows.first['price_per_base_unit_decimal']! as String);
  }

  Decimal _divide(
    Decimal numerator,
    Decimal denominator, {
    required int scale,
  }) {
    if (denominator == Decimal.zero) {
      throw StateError('Cannot divide by zero.');
    }
    return (numerator / denominator).toDecimal(scaleOnInfinitePrecision: scale);
  }

  Decimal _money(Decimal value) => Decimal.parse(value.toStringAsFixed(2));

  Future<Map<String, Object?>> _requireActiveProductionOrder(
    Transaction txn,
    String orderId,
  ) async {
    final rows = await txn.query(
      'production_orders',
      where: 'id = ?',
      whereArgs: [orderId],
      limit: 1,
    );
    if (rows.isEmpty ||
        !{'RELEASED', 'IN_PROGRESS'}.contains(rows.first['status'])) {
      throw StateError(
        'Production activity requires a released, active order.',
      );
    }
    return rows.first;
  }

  Future<void> _requireActiveLocation(
    Transaction txn,
    String locationId,
  ) async {
    final rows = await txn.rawQuery(
      '''
      SELECT l.active AS location_active, w.active AS warehouse_active
      FROM storage_locations l
      JOIN warehouses w ON w.id = l.warehouse_id
      WHERE l.id = ?
    ''',
      [locationId],
    );
    if (rows.isEmpty ||
        rows.first['location_active'] != 1 ||
        rows.first['warehouse_active'] != 1) {
      throw StateError(
        'Select an active storage location in an active warehouse.',
      );
    }
  }

  void _validateBusinessQuantity(
    Decimal value,
    String label, {
    bool allowZero = false,
  }) {
    if ((allowZero ? value < Decimal.zero : value <= Decimal.zero) ||
        value.scale > 12 ||
        value.precision > 30) {
      throw StateError(
        '$label must be ${allowZero ? 'non-negative' : 'greater than zero'} and within 30,12 precision.',
      );
    }
  }

  Future<Map<String, String>> getAccountsOverview() async {
    await _guard(LocalPermissions.financeView);
    final db = _localDatabase.database;
    Future<Decimal> sum(String sql, [List<Object?> args = const []]) async {
      final rows = await db.rawQuery(sql, args);
      final raw = rows.isEmpty ? '0' : '${rows.first['v'] ?? '0'}';
      return _tryParseDecimal(raw) ?? Decimal.zero;
    }

    final cashIn = await sum(
      "SELECT COALESCE(SUM(CAST(amount_decimal AS REAL)), 0) AS v "
      "FROM cash_transactions WHERE direction = 'IN'",
    );
    final cashOut = await sum(
      "SELECT COALESCE(SUM(CAST(amount_decimal AS REAL)), 0) AS v "
      "FROM cash_transactions WHERE direction = 'OUT'",
    );
    final receivables = await sum('''
      SELECT COALESCE(SUM(
        CAST(r.amount_decimal AS REAL) - COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'CUSTOMER' AND s.target_id = r.id
        ), 0)
      ), 0) AS v FROM money_receivables r
      ''');
    final payables = await sum('''
      SELECT COALESCE(SUM(
        CAST(p.amount_decimal AS REAL) - COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'SUPPLIER' AND s.target_id = p.id
        ), 0)
      ), 0) AS v FROM money_payables p
      ''');
    final purchases = await sum('''
      SELECT COALESCE(SUM(
        CAST(quantity_decimal AS REAL) * CAST(unit_price_decimal AS REAL)
      ), 0) AS v FROM purchase_receipt_lines
      ''');
    final revenue = await sum(
      'SELECT COALESCE(SUM(CAST(revenue_decimal AS REAL)), 0) AS v '
      'FROM shipment_lines',
    );
    final expenses = await sum('''
      SELECT COALESCE(SUM(CAST(amount_decimal AS REAL)), 0) AS v
      FROM monthly_expenses
      WHERE status = 'ACTIVE' AND profit_treatment != 'EXCLUDED'
      ''');
    final cashboxRows = await db.query(
      'cashbox',
      columns: ['opening_balance_decimal'],
      limit: 1,
    );
    final openingBalance = cashboxRows.isEmpty
        ? Decimal.zero
        : (Decimal.tryParse(
                '${cashboxRows.single['opening_balance_decimal']}',
              ) ??
              Decimal.zero);
    final cash = openingBalance + cashIn - cashOut;
    return {
      'cashIn': cashIn.toStringAsFixed(2),
      'cashOut': cashOut.toStringAsFixed(2),
      'cash': cash.toStringAsFixed(2),
      'receivables': receivables.toStringAsFixed(2),
      'payables': payables.toStringAsFixed(2),
      'net': (cash + receivables - payables).toStringAsFixed(2),
      'purchases': purchases.toStringAsFixed(2),
      'revenue': revenue.toStringAsFixed(2),
      'expenses': expenses.toStringAsFixed(2),
    };
  }

  Future<List<Map<String, Object?>>> listMoneyReceivables() async {
    await _guard(LocalPermissions.financeView);
    return _localDatabase.database.rawQuery('''
      SELECT r.*,
        printf('%.2f', COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'CUSTOMER' AND s.target_id = r.id
        ), 0)) AS settled_decimal,
        printf('%.2f', CAST(r.amount_decimal AS REAL) - COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'CUSTOMER' AND s.target_id = r.id
        ), 0)) AS remaining_decimal
      FROM money_receivables r
      ORDER BY r.due_date ASC, r.created_at ASC
      ''');
  }

  Future<List<Map<String, Object?>>> listMoneyPayables() async {
    await _guard(LocalPermissions.financeView);
    return _localDatabase.database.rawQuery('''
      SELECT p.*,
        printf('%.2f', COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'SUPPLIER' AND s.target_id = p.id
        ), 0)) AS settled_decimal,
        printf('%.2f', CAST(p.amount_decimal AS REAL) - COALESCE((
          SELECT SUM(CAST(s.amount_decimal AS REAL)) FROM money_settlements s
          WHERE s.party_type = 'SUPPLIER' AND s.target_id = p.id
        ), 0)) AS remaining_decimal
      FROM money_payables p
      ORDER BY p.due_date ASC, p.created_at ASC
      ''');
  }

  Future<List<Map<String, Object?>>> listCashTransactions() async {
    await _guard(LocalPermissions.financeView);
    return _localDatabase.database.rawQuery(
      'SELECT * FROM cash_transactions ORDER BY occurred_at DESC',
    );
  }

  Future<String> addCashTransaction({
    required String direction,
    required Decimal amount,
    required String category,
    String partyName = '',
    String note = '',
    DateTime? occurredAt,
  }) async {
    final actor = await _guard(LocalPermissions.financeManage);
    _validateBusinessMoney(amount, 'Cash amount', maximumScale: 2);
    if (amount <= Decimal.zero) {
      throw StateError('Cash amount must be greater than zero.');
    }
    if (direction != 'IN' && direction != 'OUT') {
      throw StateError('Cash direction must be IN or OUT.');
    }
    final id = _newId();
    final stamp = (occurredAt ?? DateTime.now()).toUtc().toIso8601String();
    final reference =
        'CASH-${DateTime.now().toUtc().microsecondsSinceEpoch}-'
        '${id.substring(0, 8)}';
    return _localDatabase.database.transaction((txn) async {
      await txn.insert('cash_transactions', {
        'id': id,
        'reference': reference,
        'direction': direction,
        'amount_decimal': amount.toStringAsFixed(2),
        'category': category,
        'party_name': partyName.trim(),
        'note': note.trim(),
        'occurred_at': stamp,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _recordBusinessEvent(
        txn,
        actorId: actor.principalId,
        action: 'CASH_MOVEMENT_RECORDED',
        entityType: 'CASH_TRANSACTION',
        entityId: id,
        payload: {'direction': direction, 'amount': amount.toString()},
        occurredAt: stamp,
      );
      return id;
    });
  }

  Future<String> settleMoney({
    required String partyType,
    required String targetId,
    required Decimal amount,
    DateTime? settledAt,
    String note = '',
  }) async {
    final actor = await _guard(LocalPermissions.financeManage);
    _validateBusinessMoney(amount, 'Settlement amount', maximumScale: 2);
    if (amount <= Decimal.zero) {
      throw StateError('Settlement amount must be greater than zero.');
    }
    if (partyType != 'CUSTOMER' && partyType != 'SUPPLIER') {
      throw StateError('Settlement party must be CUSTOMER or SUPPLIER.');
    }
    final table = partyType == 'CUSTOMER'
        ? 'money_receivables'
        : 'money_payables';
    final db = _localDatabase.database;
    final id = _newId();
    final stamp = (settledAt ?? DateTime.now()).toUtc().toIso8601String();
    final reference =
        'SET-${DateTime.now().toUtc().microsecondsSinceEpoch}-'
        '${id.substring(0, 8)}';
    return db.transaction((txn) async {
      final targets = await txn.query(
        table,
        where: 'id = ?',
        whereArgs: [targetId],
        limit: 1,
      );
      if (targets.isEmpty) throw StateError('Settlement target not found.');
      final target = targets.single;
      final settledRows = await txn.query(
        'money_settlements',
        columns: ['amount_decimal'],
        where: 'party_type = ? AND target_id = ?',
        whereArgs: [partyType, targetId],
      );
      var already = Decimal.zero;
      for (final row in settledRows) {
        already += Decimal.parse('${row['amount_decimal']}');
      }
      final outstanding =
          Decimal.parse('${target['amount_decimal']}') - already;
      if (amount > outstanding) {
        throw StateError('Settlement exceeds the outstanding amount.');
      }
      await txn.insert('money_settlements', {
        'id': id,
        'reference': reference,
        'party_type': partyType,
        'target_id': targetId,
        'amount_decimal': amount.toStringAsFixed(2),
        'settled_at': stamp,
        'note': note.trim(),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await txn.insert('cash_transactions', {
        'id': _newId(),
        'reference': 'CASH-$reference',
        'direction': partyType == 'CUSTOMER' ? 'IN' : 'OUT',
        'amount_decimal': amount.toStringAsFixed(2),
        'category': partyType == 'CUSTOMER'
            ? 'CUSTOMER_RECEIPT'
            : 'SUPPLIER_PAYMENT',
        'party_name': partyType == 'CUSTOMER'
            ? '${target['customer_name']}'
            : '${target['supplier_name']}',
        'note': note.trim(),
        'occurred_at': stamp,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _recordBusinessEvent(
        txn,
        actorId: actor.principalId,
        action: 'MONEY_SETTLEMENT_RECORDED',
        entityType: 'MONEY_SETTLEMENT',
        entityId: id,
        payload: {
          'settlementId': id,
          'targetType': partyType == 'CUSTOMER' ? 'RECEIVABLE' : 'PAYABLE',
          'targetId': targetId,
          'amount': amount.toStringAsFixed(2),
          'currency': 'EGP',
          'reference': reference,
        },
        occurredAt: stamp,
      );
      return id;
    });
  }

  Future<void> setMoneyDueDate({
    required String partyType,
    required String targetId,
    required DateTime dueDate,
  }) async {
    await _guard(LocalPermissions.financeManage);
    final table = partyType == 'CUSTOMER'
        ? 'money_receivables'
        : partyType == 'SUPPLIER'
        ? 'money_payables'
        : null;
    if (table == null) {
      throw StateError('Settlement party must be CUSTOMER or SUPPLIER.');
    }
    final changed = await _localDatabase.database.update(
      table,
      {'due_date': _dateOnly(dueDate)},
      where: 'id = ?',
      whereArgs: [targetId],
    );
    if (changed == 0) throw StateError('Settlement target not found.');
  }

  void _validateBusinessMoney(
    Decimal value,
    String label, {
    required int maximumScale,
  }) {
    if (value < Decimal.zero ||
        value.scale > maximumScale ||
        value.precision > 18) {
      throw StateError(
        '$label must be non-negative and within 18 digits with at most $maximumScale decimal places.',
      );
    }
  }

  Future<void> _recordBusinessEvent(
    Transaction txn, {
    String? actorId,
    required String action,
    required String entityType,
    required String entityId,
    required Map<String, Object?> payload,
    required String occurredAt,
  }) async {
    final encoded = jsonEncode(payload);
    await txn.insert('audit_events', {
      'id': _newId(),
      'actor_id': actorId,
      'action': action,
      'entity_type': entityType,
      'entity_id': entityId,
      'details_json': encoded,
      'occurred_at': occurredAt,
    });
    await txn.insert('sync_journal', {
      'operation_id': _newId(),
      'entity_type': entityType,
      'entity_id': entityId,
      'operation_type': 'CREATE',
      'payload_version': 1,
      'payload_json': encoded,
      'state': 'PENDING',
      'created_at': occurredAt,
      'updated_at': occurredAt,
    });
    await txn.rawUpdate(
      "UPDATE sync_state SET status = 'PENDING', last_error = NULL WHERE id = 1",
    );
    await AutoSyncScheduler.requestSync();
  }

  String _dateOnly(DateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '${value.year}-$month-$day';
  }

  Decimal? _tryParseDecimal(Object? value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    try {
      return Decimal.parse(text);
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> inventorySummary() async {
    await _guard(LocalPermissions.inventoryRead);
    final rows = await _localDatabase.database.query(
      'stock_ledger_entries',
      columns: ['product_id', 'location_id', 'quantity_delta_decimal'],
      orderBy: 'product_id, location_id',
    );
    final balances = <String, Decimal>{};
    for (final row in rows) {
      final productId = row['product_id']! as String;
      final locationId = row['location_id']! as String;
      final key = '$productId\u0000$locationId';
      balances.update(
        key,
        (value) =>
            value + Decimal.parse(row['quantity_delta_decimal']! as String),
        ifAbsent: () => Decimal.parse(row['quantity_delta_decimal']! as String),
      );
    }
    return balances.entries.map((entry) {
      final splitAt = entry.key.indexOf('\u0000');
      return <String, dynamic>{
        'product_id': entry.key.substring(0, splitAt),
        'location_id': entry.key.substring(splitAt + 1),
        'balance': entry.value.toString(),
      };
    }).toList();
  }

  Future<void> _ensureDefaultLocation(Transaction txn) async {
    final existing = await txn.query(
      'storage_locations',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: ['default'],
      limit: 1,
    );
    if (existing.isEmpty) {
      final warehouse = await txn.query(
        'warehouses',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: ['warehouse-default'],
        limit: 1,
      );
      if (warehouse.isEmpty) {
        await txn.insert('warehouses', {
          'id': 'warehouse-default',
          'code': 'DEFAULT',
          'name': 'Default warehouse',
          'active': 1,
        });
      }
      await txn.insert('storage_locations', {
        'id': 'default',
        'warehouse_id': 'warehouse-default',
        'code': 'DEFAULT',
        'name': 'Default location',
        'active': 1,
      });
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
