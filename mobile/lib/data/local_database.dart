import 'dart:io';

import 'package:sqflite/sqflite.dart';

class LocalDatabase {
  LocalDatabase({DatabaseFactory? factory})
    : _factory = factory ?? databaseFactory;

  static const int schemaVersion = 23;
  static const String fileName = 'factory_local.sqlite';

  final DatabaseFactory _factory;
  Database? _database;

  Database get database {
    final value = _database;
    if (value == null) {
      throw StateError('The local database has not been opened.');
    }
    return value;
  }

  Future<Database> open({String? path}) async {
    if (_database != null) return _database!;

    final databasePath =
        path ?? '${await getDatabasesPath()}${Platform.pathSeparator}$fileName';
    _database = await _factory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          await _createVersionOne(db);
          // Create the verified V18 business schema, apply additive historical
          // migrations, and neutralize recovery-only finance constraints.
          await _upgrade(db, 1, schemaVersion);
        },
        onUpgrade: _upgrade,
        onDowngrade: (db, oldVersion, newVersion) {
          throw StateError(
            'Refusing to downgrade the local database from $oldVersion to $newVersion.',
          );
        },
      ),
    );
    return _database!;
  }

  Future<void> close() async {
    final value = _database;
    _database = null;
    await value?.close();
  }

  static Future<void> _upgrade(
    DatabaseExecutor db,
    int oldVersion,
    int newVersion,
  ) async {
    for (var version = oldVersion + 1; version <= newVersion; version++) {
      switch (version) {
        case 2:
          await _createVersionTwo(db);
          break;
        case 3:
          await _createVersionThree(db);
          break;
        case 4:
          await _createVersionFour(db);
          break;
        case 5:
          await _createVersionFive(db);
          break;
        case 6:
          await _createVersionSix(db);
          break;
        case 7:
          await _createVersionSeven(db);
          break;
        case 8:
          await _createVersionEight(db);
          break;
        case 9:
          await _createVersionNine(db);
          break;
        case 10:
          await _createVersionTen(db);
          break;
        case 11:
          await _createVersionEleven(db);
          break;
        case 12:
          await _createVersionTwelve(db);
          break;
        case 13:
          await _createVersionThirteen(db);
          break;
        case 14:
          await _createVersionFourteen(db);
          break;
        case 15:
          await _createVersionFifteen(db);
          break;
        case 16:
          await _createVersionSixteen(db);
          break;
        case 17:
          await _createVersionSeventeen(db);
          break;
        case 18:
          await _createVersionEighteen(db);
          break;
        case 19:
          await _createVersionNineteen(db);
          break;
        case 20:
          // Retired V20 purchase lifecycle. Existing databases are left
          // intact so user data is preserved; fresh databases keep V18 OPEN.
          break;
        case 21:
          // Forward compatibility marker only. No destructive rewrite.
          break;
        case 22:
          await _createVersionTwentyTwo(db);
          break;
        case 23:
          await _createVersionTwentyThree(db);
          break;
        default:
          throw StateError('No local database migration exists for v$version.');
      }
    }
  }

  static Future<void> _createVersionOne(DatabaseExecutor db) async {
    final statements = <String>[
      '''
      CREATE TABLE local_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
      ''',
      '''
      CREATE TABLE factory_profile (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        factory_id TEXT NOT NULL UNIQUE,
        factory_name TEXT NOT NULL,
        address TEXT NOT NULL,
        phone TEXT NOT NULL,
        timezone TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
      ''',
      '''
      CREATE TABLE local_principals (
        id TEXT PRIMARY KEY,
        factory_id TEXT NOT NULL,
        subject TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('OWNER', 'EMPLOYEE', 'CUSTOMER')),
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        created_at TEXT NOT NULL,
        UNIQUE (factory_id, subject),
        FOREIGN KEY (factory_id) REFERENCES factory_profile(factory_id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE permission_grants (
        principal_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        granted_by TEXT NOT NULL,
        granted_at TEXT NOT NULL,
        PRIMARY KEY (principal_id, permission_code),
        FOREIGN KEY (principal_id) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (granted_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE product_categories (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1))
      )
      ''',
      '''
      CREATE TABLE units (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        dimension TEXT NOT NULL
      )
      ''',
      '''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        source_id TEXT,
        sku TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        category_id TEXT NOT NULL,
        base_unit_id TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        published INTEGER NOT NULL DEFAULT 0 CHECK (published IN (0, 1)),
        published_price TEXT,
        is_raw INTEGER NOT NULL DEFAULT 0 CHECK (is_raw IN (0, 1)),
        updated_at TEXT NOT NULL,
        FOREIGN KEY (category_id) REFERENCES product_categories(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (base_unit_id) REFERENCES units(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE product_unit_conversions (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL,
        unit_id TEXT NOT NULL,
        factor_decimal TEXT NOT NULL,
        UNIQUE (product_id, unit_id),
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (unit_id) REFERENCES units(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE warehouses (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1))
      )
      ''',
      '''
      CREATE TABLE storage_locations (
        id TEXT PRIMARY KEY,
        warehouse_id TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        UNIQUE (warehouse_id, code),
        FOREIGN KEY (warehouse_id) REFERENCES warehouses(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        movement_type TEXT NOT NULL CHECK (
          movement_type IN ('OPENING', 'RECEIPT', 'ISSUE', 'TRANSFER', 'ADJUSTMENT', 'REVERSAL')
        ),
        posted_at TEXT NOT NULL,
        actor_id TEXT,
        origin_event_id TEXT UNIQUE,
        reversal_of TEXT UNIQUE,
        reason TEXT NOT NULL DEFAULT '',
        payload_json TEXT NOT NULL,
        FOREIGN KEY (actor_id) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of) REFERENCES stock_movements(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TABLE stock_ledger_entries (
        id TEXT PRIMARY KEY,
        movement_id TEXT NOT NULL,
        sequence INTEGER NOT NULL,
        product_id TEXT NOT NULL,
        location_id TEXT NOT NULL,
        base_unit_code TEXT NOT NULL,
        quantity_delta_decimal TEXT NOT NULL,
        UNIQUE (movement_id, sequence),
        FOREIGN KEY (movement_id) REFERENCES stock_movements(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (location_id) REFERENCES storage_locations(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE INDEX stock_ledger_balance_lookup
        ON stock_ledger_entries(product_id, location_id)
      ''',
      '''
      CREATE TABLE sync_journal (
        operation_id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation_type TEXT NOT NULL,
        payload_version INTEGER NOT NULL CHECK (payload_version > 0),
        payload_json TEXT NOT NULL,
        base_remote_version TEXT,
        state TEXT NOT NULL CHECK (
          state IN ('PENDING', 'UPLOADED', 'CONFLICT', 'FAILED')
        ),
        attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
        last_error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
      ''',
      '''
      CREATE INDEX sync_journal_pending_lookup ON sync_journal(state, created_at)
      ''',
      '''
      CREATE TABLE sync_state (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        remote_file_id TEXT,
        remote_version TEXT,
        remote_checksum TEXT,
        last_successful_sync_at TEXT,
        status TEXT NOT NULL DEFAULT 'NEVER_SYNCED' CHECK (
          status IN ('NEVER_SYNCED', 'SYNCED', 'PENDING', 'CONFLICT', 'ERROR')
        ),
        last_error TEXT
      )
      ''',
      '''
      CREATE TABLE audit_events (
        id TEXT PRIMARY KEY,
        actor_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        details_json TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        FOREIGN KEY (actor_id) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
      ''',
      '''
      CREATE TRIGGER stock_movements_no_update
      BEFORE UPDATE ON stock_movements
      BEGIN
        SELECT RAISE(ABORT, 'Posted stock movements are immutable');
      END
      ''',
      '''
      CREATE TRIGGER stock_movements_no_delete
      BEFORE DELETE ON stock_movements
      BEGIN
        SELECT RAISE(ABORT, 'Posted stock movements are immutable');
      END
      ''',
      '''
      CREATE TRIGGER stock_entries_no_update
      BEFORE UPDATE ON stock_ledger_entries
      BEGIN
        SELECT RAISE(ABORT, 'Posted stock ledger entries are immutable');
      END
      ''',
      '''
      CREATE TRIGGER stock_entries_no_delete
      BEFORE DELETE ON stock_ledger_entries
      BEGIN
        SELECT RAISE(ABORT, 'Posted stock ledger entries are immutable');
      END
      ''',
    ];
    for (final statement in statements) {
      await db.execute(statement);
    }
    await db.insert('sync_state', {'id': 1});
  }

  static Future<void> _createVersionTwo(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE monthly_expenses (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
        month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
        expense_type TEXT NOT NULL CHECK (
          expense_type IN ('LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL', 'TAX')
        ),
        profit_treatment TEXT NOT NULL DEFAULT 'INCLUDED' CHECK (
          profit_treatment IN ('INCLUDED', 'EXCLUDED', 'REVIEW')
        ),
        amount_decimal TEXT NOT NULL DEFAULT '0.00',
        status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
        expense_date TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL,
        reversal_reason TEXT NOT NULL DEFAULT '',
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX monthly_expense_nonempty_reference
        ON monthly_expenses(year, month, reference)
        WHERE reference <> ''
    ''');
    await db.execute('''
      CREATE TABLE monthly_profit_periods (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
        month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
        status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'FINALIZED')),
        revenue_decimal TEXT NOT NULL DEFAULT '0.00',
        cogs_decimal TEXT NOT NULL DEFAULT '0.00',
        operating_expenses_decimal TEXT NOT NULL DEFAULT '0.00',
        tax_decimal TEXT NOT NULL DEFAULT '0.00',
        qualifying_scrap_decimal TEXT NOT NULL DEFAULT '0.00',
        monthly_result_decimal TEXT NOT NULL DEFAULT '0.00',
        opening_accumulated_loss_decimal TEXT NOT NULL DEFAULT '0.00',
        closing_accumulated_loss_decimal TEXT NOT NULL DEFAULT '0.00',
        is_complete INTEGER NOT NULL DEFAULT 0 CHECK (is_complete IN (0, 1)),
        finalized_at TEXT,
        finalized_by TEXT,
        UNIQUE (year, month),
        FOREIGN KEY (finalized_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE monthly_profit_cogs_lines (
        id TEXT PRIMARY KEY,
        period_id TEXT NOT NULL,
        shipment_line_id TEXT NOT NULL UNIQUE,
        product_id TEXT NOT NULL,
        shipped_quantity_decimal TEXT NOT NULL,
        persisted_material_cost_per_unit_decimal TEXT NOT NULL,
        cogs_decimal TEXT NOT NULL,
        FOREIGN KEY (period_id) REFERENCES monthly_profit_periods(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX monthly_expense_period_lookup
        ON monthly_expenses(year, month, status, expense_type)
    ''');
  }

  static Future<void> _createVersionThree(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE suppliers (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE customers (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE purchase_orders (
        id TEXT PRIMARY KEY,
        supplier_id TEXT NOT NULL,
        reference TEXT NOT NULL UNIQUE,
        order_date TEXT NOT NULL,
        status TEXT NOT NULL CHECK (
          status IN ('DRAFT', 'OPEN', 'PARTIALLY_RECEIVED', 'CLOSED', 'CANCELLED')
        ),
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (supplier_id) REFERENCES suppliers(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE purchase_order_lines (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_price_decimal TEXT NOT NULL,
        received_quantity_decimal TEXT NOT NULL DEFAULT '0.00',
        UNIQUE (order_id, product_id),
        FOREIGN KEY (order_id) REFERENCES purchase_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE purchase_receipts (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        reference TEXT NOT NULL UNIQUE,
        received_at TEXT NOT NULL,
        created_by TEXT,
        FOREIGN KEY (order_id) REFERENCES purchase_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE purchase_receipt_lines (
        id TEXT PRIMARY KEY,
        receipt_id TEXT NOT NULL,
        order_line_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_price_decimal TEXT NOT NULL,
        FOREIGN KEY (receipt_id) REFERENCES purchase_receipts(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (order_line_id) REFERENCES purchase_order_lines(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX purchase_order_status_lookup
        ON purchase_orders(supplier_id, status, order_date)
    ''');
  }

  static Future<void> _createVersionFour(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE monthly_expenses_v4 (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
        month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
        expense_type TEXT NOT NULL CHECK (
          expense_type IN ('LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL', 'TAX', 'WATER')
        ),
        profit_treatment TEXT NOT NULL DEFAULT 'INCLUDED' CHECK (
          profit_treatment IN ('INCLUDED', 'EXCLUDED', 'REVIEW')
        ),
        amount_decimal TEXT NOT NULL DEFAULT '0.00',
        status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
        expense_date TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL,
        reversal_reason TEXT NOT NULL DEFAULT '',
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      INSERT INTO monthly_expenses_v4 (
        id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at
      )
      SELECT id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at
      FROM monthly_expenses
    ''');
    await db.execute('DROP TABLE monthly_expenses');
    await db.execute(
      'ALTER TABLE monthly_expenses_v4 RENAME TO monthly_expenses',
    );
    await db.execute('''
      CREATE UNIQUE INDEX monthly_expense_nonempty_reference
        ON monthly_expenses(year, month, reference)
        WHERE reference <> ''
    ''');
    await db.execute('''
      CREATE INDEX monthly_expense_period_lookup
        ON monthly_expenses(year, month, status, expense_type)
    ''');

    await db.execute('''
      CREATE TABLE production_orders (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        product_id TEXT NOT NULL,
        source_location_id TEXT NOT NULL,
        planned_quantity_decimal TEXT NOT NULL,
        status TEXT NOT NULL CHECK (
          status IN ('DRAFT', 'RELEASED', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED')
        ),
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (source_location_id) REFERENCES storage_locations(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE production_order_operations (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        sequence INTEGER NOT NULL CHECK (sequence > 0),
        operation_name TEXT NOT NULL,
        instructions TEXT NOT NULL DEFAULT '',
        is_optional INTEGER NOT NULL DEFAULT 0 CHECK (is_optional IN (0, 1)),
        status TEXT NOT NULL CHECK (status IN ('PENDING', 'IN_PROGRESS', 'COMPLETED', 'SKIPPED')),
        UNIQUE (order_id, sequence),
        FOREIGN KEY (order_id) REFERENCES production_orders(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE production_progress (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        operation_id TEXT NOT NULL,
        submission_key TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        UNIQUE (order_id, submission_key),
        FOREIGN KEY (order_id) REFERENCES production_orders(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (operation_id) REFERENCES production_order_operations(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX production_progress_operation_lookup
        ON production_progress(operation_id, occurred_at)
    ''');
    await db.execute('''
      CREATE TABLE production_results (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        submission_key TEXT NOT NULL,
        good_quantity_decimal TEXT NOT NULL,
        scrap_quantity_decimal TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        posted_at TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        UNIQUE (order_id, submission_key),
        FOREIGN KEY (order_id) REFERENCES production_orders(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE finished_goods_receipts (
        id TEXT PRIMARY KEY,
        production_result_id TEXT NOT NULL,
        reference TEXT NOT NULL UNIQUE,
        quantity_decimal TEXT NOT NULL,
        destination_location_id TEXT NOT NULL,
        movement_id TEXT NOT NULL UNIQUE,
        received_at TEXT NOT NULL,
        created_by TEXT,
        FOREIGN KEY (production_result_id) REFERENCES production_results(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (destination_location_id) REFERENCES storage_locations(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (movement_id) REFERENCES stock_movements(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_orders (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        customer_id TEXT NOT NULL,
        order_date TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('DRAFT', 'CONFIRMED', 'COMPLETED', 'CANCELLED')),
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE sales_order_lines (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_price_decimal TEXT NOT NULL,
        UNIQUE (order_id, product_id),
        FOREIGN KEY (order_id) REFERENCES sales_orders(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE shipments (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        reference TEXT NOT NULL UNIQUE,
        shipment_date TEXT NOT NULL,
        posted_at TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (order_id) REFERENCES sales_orders(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE shipment_lines (
        id TEXT PRIMARY KEY,
        shipment_id TEXT NOT NULL,
        order_line_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_price_decimal TEXT NOT NULL,
        revenue_decimal TEXT NOT NULL,
        movement_id TEXT NOT NULL UNIQUE,
        sequence INTEGER NOT NULL,
        UNIQUE (shipment_id, order_line_id),
        FOREIGN KEY (shipment_id) REFERENCES shipments(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (order_line_id) REFERENCES sales_order_lines(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (movement_id) REFERENCES stock_movements(id) ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute(
      'CREATE INDEX sales_order_status_lookup ON sales_orders(customer_id, status, order_date)',
    );
    await db.execute(
      'CREATE INDEX shipment_month_lookup ON shipments(shipment_date, order_id)',
    );
  }

  static Future<void> _createVersionFive(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE excluded_legacy_expenses (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL,
        month INTEGER NOT NULL,
        expense_type TEXT NOT NULL,
        profit_treatment TEXT NOT NULL,
        amount_decimal TEXT NOT NULL,
        status TEXT NOT NULL,
        expense_date TEXT NOT NULL,
        reference TEXT NOT NULL,
        description TEXT NOT NULL,
        reversal_reason TEXT NOT NULL,
        created_by TEXT,
        created_at TEXT NOT NULL,
        excluded_at TEXT NOT NULL,
        exclusion_reason TEXT NOT NULL
      )
    ''');
    final excludedAt = DateTime.now().toUtc().toIso8601String();
    await db.rawInsert(
      '''
      INSERT INTO excluded_legacy_expenses (
        id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at, excluded_at, exclusion_reason
      )
      SELECT id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at, ?, ?
      FROM monthly_expenses
      WHERE expense_type = 'WATER'
      ''',
      [excludedAt, 'Water utility expenses are excluded by current policy.'],
    );
    await db.execute('''
      CREATE TABLE monthly_expenses_v5 (
        id TEXT PRIMARY KEY,
        year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
        month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
        expense_type TEXT NOT NULL CHECK (
          expense_type IN ('LABOR', 'ELECTRICITY', 'MAINTENANCE', 'OTHER_INDUSTRIAL', 'TAX')
        ),
        profit_treatment TEXT NOT NULL DEFAULT 'INCLUDED' CHECK (
          profit_treatment IN ('INCLUDED', 'EXCLUDED', 'REVIEW')
        ),
        amount_decimal TEXT NOT NULL DEFAULT '0.00',
        status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
        expense_date TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL,
        reversal_reason TEXT NOT NULL DEFAULT '',
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      INSERT INTO monthly_expenses_v5 (
        id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at
      )
      SELECT id, year, month, expense_type, profit_treatment, amount_decimal,
        status, expense_date, reference, description, reversal_reason,
        created_by, created_at
      FROM monthly_expenses
      WHERE expense_type <> 'WATER'
    ''');
    await db.execute('DROP TABLE monthly_expenses');
    await db.execute(
      'ALTER TABLE monthly_expenses_v5 RENAME TO monthly_expenses',
    );
    await db.execute('''
      CREATE UNIQUE INDEX monthly_expense_nonempty_reference
        ON monthly_expenses(year, month, reference)
        WHERE reference <> ''
    ''');
    await db.execute('''
      CREATE INDEX monthly_expense_period_lookup
        ON monthly_expenses(year, month, status, expense_type)
    ''');
  }

  static Future<void> _createVersionSix(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE last_purchase_costs (
        product_id TEXT PRIMARY KEY,
        price_per_base_unit_decimal TEXT NOT NULL,
        source_purchase_receipt_line_id TEXT NOT NULL,
        effective_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (source_purchase_receipt_line_id)
          REFERENCES purchase_receipt_lines(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE TABLE last_purchase_cost_history (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL,
        price_per_base_unit_decimal TEXT NOT NULL,
        source_purchase_receipt_line_id TEXT NOT NULL,
        effective_at TEXT NOT NULL,
        recorded_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (source_purchase_receipt_line_id)
          REFERENCES purchase_receipt_lines(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX lpc_history_lookup
        ON last_purchase_cost_history(product_id, effective_at, recorded_at)
    ''');
    await db.execute('''
      CREATE TRIGGER lpc_history_no_update
      BEFORE UPDATE ON last_purchase_cost_history
      BEGIN
        SELECT RAISE(ABORT, 'Last-purchase-cost history is immutable');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER lpc_history_no_delete
      BEFORE DELETE ON last_purchase_cost_history
      BEGIN
        SELECT RAISE(ABORT, 'Last-purchase-cost history is immutable');
      END
    ''');

    await db.execute('''
      CREATE TABLE production_material_issues (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        submission_key TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_cost_decimal TEXT NOT NULL,
        total_cost_decimal TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        movement_id TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        UNIQUE (order_id, submission_key),
        FOREIGN KEY (order_id) REFERENCES production_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (movement_id) REFERENCES stock_movements(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX production_material_issue_lookup
        ON production_material_issues(order_id, product_id, occurred_at)
    ''');
    await db.execute('''
      CREATE TRIGGER production_material_issues_no_update
      BEFORE UPDATE ON production_material_issues
      BEGIN
        SELECT RAISE(ABORT, 'Posted material issues are immutable');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER production_material_issues_no_delete
      BEFORE DELETE ON production_material_issues
      BEGIN
        SELECT RAISE(ABORT, 'Posted material issues are immutable');
      END
    ''');

    await db.execute('''
      CREATE TABLE production_material_waste (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        result_id TEXT,
        operation_id TEXT,
        material_id TEXT NOT NULL,
        submission_key TEXT NOT NULL,
        quantity_decimal TEXT NOT NULL,
        unit_cost_decimal TEXT,
        total_cost_decimal TEXT,
        valuation_status TEXT NOT NULL CHECK (
          valuation_status IN ('VALUED', 'MISSING_LPC')
        ),
        expected_count_decimal TEXT,
        actual_count_decimal TEXT,
        difference_count_decimal TEXT,
        waste_percent_decimal TEXT,
        target_percent_decimal TEXT,
        qualifies_for_profit INTEGER NOT NULL DEFAULT 0 CHECK (
          qualifies_for_profit IN (0, 1)
        ),
        roll_reference TEXT NOT NULL DEFAULT '',
        occurred_at TEXT NOT NULL,
        posted_at TEXT NOT NULL,
        reversal_of TEXT UNIQUE,
        reversal_reason TEXT NOT NULL DEFAULT '',
        created_by TEXT,
        UNIQUE (order_id, submission_key),
        FOREIGN KEY (order_id) REFERENCES production_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (result_id) REFERENCES production_results(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (operation_id) REFERENCES production_order_operations(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (material_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of) REFERENCES production_material_waste(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX production_material_waste_month_lookup
        ON production_material_waste(occurred_at, qualifies_for_profit)
    ''');
    await db.execute('''
      CREATE TRIGGER production_material_waste_no_update
      BEFORE UPDATE ON production_material_waste
      BEGIN
        SELECT RAISE(ABORT, 'Posted material waste is immutable');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER production_material_waste_no_delete
      BEFORE DELETE ON production_material_waste
      BEGIN
        SELECT RAISE(ABORT, 'Posted material waste is immutable');
      END
    ''');

    await db.execute('''
      CREATE TABLE production_cost_snapshots (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL UNIQUE,
        product_id TEXT NOT NULL,
        good_quantity_decimal TEXT NOT NULL,
        total_material_cost_decimal TEXT NOT NULL,
        qualifying_waste_cost_decimal TEXT NOT NULL DEFAULT '0.00',
        unit_cost_decimal TEXT NOT NULL,
        effective_at TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (order_id) REFERENCES production_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX production_cost_snapshot_lookup
        ON production_cost_snapshots(product_id, effective_at)
    ''');
    await db.execute('''
      CREATE TRIGGER production_cost_snapshots_no_update
      BEFORE UPDATE ON production_cost_snapshots
      BEGIN
        SELECT RAISE(ABORT, 'Production cost snapshots are immutable');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER production_cost_snapshots_no_delete
      BEFORE DELETE ON production_cost_snapshots
      BEGIN
        SELECT RAISE(ABORT, 'Production cost snapshots are immutable');
      END
    ''');

    await db.execute(
      "ALTER TABLE monthly_profit_periods ADD COLUMN loss_recovered_decimal TEXT NOT NULL DEFAULT '0.00'",
    );
    await db.execute(
      "ALTER TABLE monthly_profit_periods ADD COLUMN profit_after_loss_recovery_decimal TEXT NOT NULL DEFAULT '0.00'",
    );
  }

  /// Schema v7 adds the offline account, subscription, entitlement, session,
  /// and platform-administration records. It is additive: existing factory,
  /// inventory, production, sales, purchasing, costing, and report tables and
  /// rows are untouched.
  static Future<void> _createVersionSeven(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS platform_accounts (
        id TEXT PRIMARY KEY,
        factory_id TEXT NOT NULL UNIQUE,
        owner_name TEXT NOT NULL,
        owner_email TEXT NOT NULL,
        factory_name TEXT NOT NULL,
        activation_state TEXT NOT NULL CHECK (
          activation_state IN ('PENDING_ACTIVATION', 'ACTIVE')
        ),
        suspension_state TEXT NOT NULL DEFAULT 'NONE' CHECK (
          suspension_state IN ('NONE', 'SUSPENDED')
        ),
        created_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        activated_at TEXT,
        suspended_at TEXT,
        last_sync_at TEXT,
        last_sync_status TEXT,
        last_device_revision INTEGER NOT NULL DEFAULT 0 CHECK (
          last_device_revision >= 0
        ),
        credential_salt TEXT NOT NULL,
        credential_hash TEXT NOT NULL,
        credential_iterations INTEGER NOT NULL CHECK (
          credential_iterations > 0
        ),
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS platform_account_email_unique
        ON platform_accounts(lower(owner_email))
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS platform_account_state_lookup
        ON platform_accounts(activation_state, suspension_state)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS subscription_periods (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        sequence INTEGER NOT NULL CHECK (sequence > 0),
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        created_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        reason TEXT NOT NULL DEFAULT '',
        entitlement_revision INTEGER NOT NULL CHECK (entitlement_revision > 0),
        UNIQUE (account_id, sequence),
        UNIQUE (account_id, entitlement_revision),
        CHECK (end_date >= start_date),
        FOREIGN KEY (account_id) REFERENCES platform_accounts(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS subscription_period_account_lookup
        ON subscription_periods(account_id, sequence)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS platform_entitlements (
        package_id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision > 0),
        kind TEXT NOT NULL CHECK (
          kind IN ('PROVISIONING', 'RENEWAL', 'SUSPENSION', 'REACTIVATION')
        ),
        status_snapshot TEXT NOT NULL CHECK (
          status_snapshot IN ('ACTIVE', 'SUSPENDED')
        ),
        payload_json TEXT NOT NULL,
        signature TEXT NOT NULL,
        issued_at TEXT NOT NULL,
        issued_by TEXT NOT NULL,
        UNIQUE (account_id, revision),
        FOREIGN KEY (account_id) REFERENCES platform_accounts(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS platform_entitlement_account_lookup
        ON platform_entitlements(account_id, revision)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS platform_audit_events (
        id TEXT PRIMARY KEY,
        account_id TEXT,
        actor TEXT NOT NULL,
        action TEXT NOT NULL,
        result TEXT NOT NULL CHECK (result IN ('SUCCESS', 'FAILURE')),
        failure_reason TEXT,
        details_json TEXT NOT NULL DEFAULT '{}',
        occurred_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS platform_audit_account_lookup
        ON platform_audit_events(account_id, occurred_at)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS platform_admin_settings (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        admin_name TEXT NOT NULL,
        credential_salt TEXT NOT NULL,
        credential_hash TEXT NOT NULL,
        credential_iterations INTEGER NOT NULL CHECK (
          credential_iterations > 0
        ),
        issuer_public_key TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS owner_accounts (
        account_id TEXT PRIMARY KEY,
        factory_id TEXT NOT NULL UNIQUE,
        owner_name TEXT NOT NULL,
        owner_email TEXT NOT NULL,
        factory_name TEXT NOT NULL,
        subscription_start TEXT NOT NULL,
        subscription_end TEXT NOT NULL,
        entitlement_state TEXT NOT NULL CHECK (
          entitlement_state IN ('ACTIVE', 'SUSPENDED')
        ),
        entitlement_revision INTEGER NOT NULL CHECK (entitlement_revision > 0),
        last_entitlement_at TEXT NOT NULL,
        last_verified_at TEXT NOT NULL,
        credential_salt TEXT NOT NULL,
        credential_hash TEXT NOT NULL,
        credential_iterations INTEGER NOT NULL CHECK (
          credential_iterations > 0
        ),
        provisioned_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (subscription_end >= subscription_start)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS applied_entitlements (
        id TEXT PRIMARY KEY,
        package_id TEXT,
        account_id TEXT,
        factory_id TEXT,
        revision INTEGER,
        kind TEXT,
        payload_json TEXT,
        signature TEXT,
        result TEXT NOT NULL CHECK (result IN ('APPLIED', 'REJECTED')),
        failure_reason TEXT,
        applied_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS applied_entitlement_revision_unique
        ON applied_entitlements(account_id, revision)
        WHERE result = 'APPLIED'
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS applied_entitlement_package_lookup
        ON applied_entitlements(package_id, applied_at)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS auth_sessions (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role = 'OWNER'),
        token_hash TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        last_seen_at TEXT NOT NULL,
        revoked_at TEXT,
        FOREIGN KEY (account_id) REFERENCES owner_accounts(account_id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS auth_session_account_lookup
        ON auth_sessions(account_id, revoked_at)
    ''');

    for (final table in [
      'platform_audit_events',
      'platform_entitlements',
      'applied_entitlements',
      'subscription_periods',
    ]) {
      final noun = table.replaceAll('_', ' ');
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS ${table}_no_update
        BEFORE UPDATE ON $table
        BEGIN
          SELECT RAISE(ABORT, '$noun records are immutable');
        END
      ''');
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS ${table}_no_delete
        BEFORE DELETE ON $table
        BEGIN
          SELECT RAISE(ABORT, '$noun records are immutable');
        END
      ''');
    }
  }

  /// Version 8 adds local employee/customer identity: password verifiers for
  /// locally provisioned principals, single-use 24-hour invitations, and
  /// persistent login-attempt history for local throttling.
  static Future<void> _createVersionEight(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_credentials (
        principal_id TEXT PRIMARY KEY,
        salt TEXT NOT NULL,
        hash TEXT NOT NULL,
        iterations INTEGER NOT NULL CHECK (iterations > 0),
        updated_at TEXT NOT NULL,
        FOREIGN KEY (principal_id) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_invitations (
        id TEXT PRIMARY KEY,
        factory_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('EMPLOYEE', 'CUSTOMER')),
        code_hash TEXT NOT NULL UNIQUE,
        status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (
          status IN ('ACTIVE', 'REVOKED', 'REDEEMED')
        ),
        permissions_json TEXT NOT NULL DEFAULT '[]',
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        revoked_at TEXT,
        redeemed_principal_id TEXT,
        redeemed_at TEXT,
        FOREIGN KEY (factory_id) REFERENCES factory_profile(factory_id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (created_by) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (redeemed_principal_id) REFERENCES local_principals(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS local_invitation_status_lookup
        ON local_invitations(status, expires_at)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_login_attempts (
        id TEXT PRIMARY KEY,
        subject TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        success INTEGER NOT NULL CHECK (success IN (0, 1))
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS local_login_attempt_lookup
        ON local_login_attempts(subject, occurred_at)
    ''');
  }

  /// Version 10 stores an optional product photo path for the owner list and the
  /// customer catalog. The image itself lives in the app documents folder, so the
  /// database only keeps a reference.
  static Future<void> _createVersionTen(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(products)');
    if (!columns.any((row) => row['name'] == 'image_path')) {
      await db.execute('ALTER TABLE products ADD COLUMN image_path TEXT');
    }
  }

  /// Schema v11 adds the owner-entered conversion factors used by the
  /// production flow:
  ///  - `yield_output_decimal`: finished units produced by one unit of this
  ///    raw material (for example how many cartons one roll yields).
  ///  - `package_pieces_decimal`: loose pieces inside one base unit of this
  ///    packaged product (for example cups per carton).
  /// Both are nullable and additive, exactly like schema v10's photo path.
  static Future<void> _createVersionEleven(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(products)');
    if (!columns.any((row) => row['name'] == 'yield_output_decimal')) {
      await db.execute(
        'ALTER TABLE products ADD COLUMN yield_output_decimal TEXT',
      );
    }
    if (!columns.any((row) => row['name'] == 'package_pieces_decimal')) {
      await db.execute(
        'ALTER TABLE products ADD COLUMN package_pieces_decimal TEXT',
      );
    }
  }

  /// Schema v12 aligns production orders with the standard manufacturing
  /// order shape: planned dates on the header and a component (bill of
  /// materials) list per order.
  static Future<void> _createVersionTwelve(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(production_orders)');
    if (!columns.any((row) => row['name'] == 'scheduled_start_at')) {
      await db.execute(
        'ALTER TABLE production_orders ADD COLUMN scheduled_start_at TEXT',
      );
    }
    if (!columns.any((row) => row['name'] == 'due_at')) {
      await db.execute('ALTER TABLE production_orders ADD COLUMN due_at TEXT');
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS production_order_components (
        id TEXT PRIMARY KEY,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_per_unit_decimal TEXT NOT NULL,
        required_quantity_decimal TEXT NOT NULL,
        created_at TEXT NOT NULL,
        UNIQUE (order_id, product_id),
        FOREIGN KEY (order_id) REFERENCES production_orders(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id)
          ON UPDATE RESTRICT ON DELETE RESTRICT
      )
    ''');
  }

  /// Schema v13 records the customer's business/venue type (cafe, restaurant,
  /// retail shop...) so the owner knows what each customer does. The legacy
  /// `email` column is deliberately kept for older backups and restores.
  static Future<void> _createVersionThirteen(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(customers)');
    if (!columns.any((row) => row['name'] == 'business_type')) {
      await db.execute(
        "ALTER TABLE customers ADD COLUMN business_type TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  /// Schema v14 replaces the free-form administrator display name with a
  /// case-insensitively unique username that is checked on every unlock.
  static Future<void> _createVersionFourteen(DatabaseExecutor db) async {
    final columns = await db.rawQuery(
      'PRAGMA table_info(platform_admin_settings)',
    );
    if (!columns.any((row) => row['name'] == 'admin_username')) {
      await db.execute(
        "ALTER TABLE platform_admin_settings "
        "ADD COLUMN admin_username TEXT NOT NULL DEFAULT ''",
      );
      await db.execute(
        'UPDATE platform_admin_settings '
        "SET admin_username = lower(admin_name) WHERE id = 1",
      );
    }
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS platform_admin_username_unique
        ON platform_admin_settings(lower(admin_username))
    ''');
  }

  /// Schema v15 marks products explicitly as raw materials so purchase orders
  /// can offer only materials the factory buys. Existing products that already
  /// carry a raw yield are treated as raw materials and keep working.
  static Future<void> _createVersionFifteen(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(products)');
    if (!columns.any((row) => row['name'] == 'is_raw')) {
      await db.execute(
        'ALTER TABLE products ADD COLUMN is_raw INTEGER NOT NULL DEFAULT 0 '
        'CHECK (is_raw IN (0, 1))',
      );
      await db.execute(
        'UPDATE products SET is_raw = 1 '
        'WHERE yield_output_decimal IS NOT NULL',
      );
    }
  }

  /// The raw-materials list is owned by the owner, not inferred from a product's
  /// yield. Clear any earlier automatic classification so the new Setup section
  /// starts empty and only names added through it are listed.
  static Future<void> _createVersionSixteen(DatabaseExecutor db) async {
    await db.execute('UPDATE products SET is_raw = 0');
  }

  /// Raw materials are measured in kilograms. Old materials used a generic
  /// `RAW-UNIT` ("وحدة"), so convert that unit in place (keeping its id and every
  /// product reference intact) or, when a real KG unit already exists, move all
  /// raw materials onto it. A fresh database has neither unit yet: in that case
  /// `addRawMaterial` creates KG on first use.
  static Future<void> _createVersionSeventeen(DatabaseExecutor db) async {
    final kgRows = await db.query(
      'units',
      columns: ['id'],
      where: 'code = ?',
      whereArgs: ['KG'],
      limit: 1,
    );
    final legacyRows = await db.query(
      'units',
      columns: ['id'],
      where: 'code = ?',
      whereArgs: ['RAW-UNIT'],
      limit: 1,
    );
    String? kiloUnitId;
    if (kgRows.isNotEmpty) {
      kiloUnitId = kgRows.first['id']! as String;
    } else if (legacyRows.isNotEmpty) {
      kiloUnitId = legacyRows.first['id']! as String;
      await db.execute(
        "UPDATE units SET code = 'KG', name = 'كيلو', dimension = 'MASS' "
        'WHERE id = ?',
        [kiloUnitId],
      );
    }
    if (kiloUnitId == null) return;
    await db.execute('UPDATE products SET base_unit_id = ? WHERE is_raw = 1', [
      kiloUnitId,
    ]);
  }

  /// Adds the money module: cash movements, customer receivables, supplier
  /// payables and their settlements. Existing shipments and purchase receipts
  /// are backfilled so old data appears immediately in the new screens.
  static Future<void> _createVersionEighteen(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS money_receivables (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        customer_id TEXT,
        customer_name TEXT NOT NULL,
        source TEXT NOT NULL,
        source_id TEXT NOT NULL UNIQUE,
        amount_decimal TEXT NOT NULL,
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'OPEN',
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS money_payables (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        supplier_id TEXT,
        supplier_name TEXT NOT NULL,
        source TEXT NOT NULL,
        source_id TEXT NOT NULL UNIQUE,
        amount_decimal TEXT NOT NULL,
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'OPEN',
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS money_settlements (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        party_type TEXT NOT NULL,
        target_id TEXT NOT NULL,
        amount_decimal TEXT NOT NULL,
        settled_at TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_money_settlements_target
      ON money_settlements (party_type, target_id)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cash_transactions (
        id TEXT PRIMARY KEY,
        reference TEXT NOT NULL UNIQUE,
        direction TEXT NOT NULL,
        amount_decimal TEXT NOT NULL,
        category TEXT NOT NULL,
        party_name TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        occurred_at TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cash_transactions_occurred
      ON cash_transactions (occurred_at DESC)
    ''');

    await db.execute('''
      INSERT INTO money_receivables (
        id, reference, customer_id, customer_name, source, source_id,
        amount_decimal, due_date, status, note, created_at
      )
      SELECT
        'AR-' || s.id,
        'AR-' || s.reference,
        so.customer_id,
        COALESCE(c.name, so.customer_id),
        'SHIPMENT',
        s.id,
        printf('%.2f', SUM(CAST(sl.revenue_decimal AS REAL))),
        date(s.shipment_date, '+7 days'),
        'OPEN',
        '',
        s.posted_at
      FROM shipments s
      JOIN sales_orders so ON so.id = s.order_id
      LEFT JOIN customers c ON c.id = so.customer_id
      JOIN shipment_lines sl ON sl.shipment_id = s.id
      WHERE NOT EXISTS (
        SELECT 1 FROM money_receivables mr WHERE mr.source_id = s.id
      )
      GROUP BY s.id
    ''');

    await db.execute('''
      INSERT INTO money_payables (
        id, reference, supplier_id, supplier_name, source, source_id,
        amount_decimal, due_date, status, note, created_at
      )
      SELECT
        'AP-' || pr.id,
        'AP-' || pr.reference,
        po.supplier_id,
        COALESCE(s.name, po.supplier_id),
        'PURCHASE_RECEIPT',
        pr.id,
        printf('%.2f', SUM(
          CAST(prl.quantity_decimal AS REAL) * CAST(prl.unit_price_decimal AS REAL)
        )),
        date(pr.received_at, '+14 days'),
        'OPEN',
        '',
        pr.received_at
      FROM purchase_receipts pr
      JOIN purchase_orders po ON po.id = pr.order_id
      LEFT JOIN suppliers s ON s.id = po.supplier_id
      JOIN purchase_receipt_lines prl ON prl.receipt_id = pr.id
      WHERE NOT EXISTS (
        SELECT 1 FROM money_payables mp WHERE mp.source_id = pr.id
      )
      GROUP BY pr.id
    ''');
  }

  static Future<void> _createVersionNine(DatabaseExecutor db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS production_material_returns (
      id TEXT PRIMARY KEY,
      order_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      submission_key TEXT NOT NULL,
      quantity_decimal TEXT NOT NULL,
      unit_cost_decimal TEXT NOT NULL,
      total_cost_decimal TEXT NOT NULL,
      occurred_at TEXT NOT NULL,
      movement_id TEXT NOT NULL UNIQUE,
      created_at TEXT NOT NULL,
      UNIQUE (order_id, submission_key),
      FOREIGN KEY (order_id) REFERENCES production_orders(id)
        ON UPDATE RESTRICT ON DELETE RESTRICT,
      FOREIGN KEY (product_id) REFERENCES products(id)
        ON UPDATE RESTRICT ON DELETE RESTRICT,
      FOREIGN KEY (movement_id) REFERENCES stock_movements(id)
        ON UPDATE RESTRICT ON DELETE RESTRICT
    )
  ''');
  }

  /// Adds nullable finance compatibility fields while preserving existing
  /// ledger rows. Version 22 removes the recovery-only indexes and triggers.
  static Future<void> _createVersionNineteen(DatabaseExecutor db) async {
    await _ensureFinanceCompatibilityStorage(db);
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS cash_transactions_submission_key
      ON cash_transactions(submission_key) WHERE submission_key IS NOT NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS money_settlements_submission_key
      ON money_settlements(submission_key) WHERE submission_key IS NOT NULL
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS cash_transactions_no_update
      BEFORE UPDATE ON cash_transactions
      BEGIN SELECT RAISE(ABORT, 'Posted cash transactions are immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS cash_transactions_no_delete
      BEFORE DELETE ON cash_transactions
      BEGIN SELECT RAISE(ABORT, 'Posted cash transactions are immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS money_settlements_no_update
      BEFORE UPDATE ON money_settlements
      BEGIN SELECT RAISE(ABORT, 'Posted money settlements are immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS money_settlements_no_delete
      BEFORE DELETE ON money_settlements
      BEGIN SELECT RAISE(ABORT, 'Posted money settlements are immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS audit_events_no_update
      BEFORE UPDATE ON audit_events
      BEGIN SELECT RAISE(ABORT, 'Audit events are immutable'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS audit_events_no_delete
      BEFORE DELETE ON audit_events
      BEGIN SELECT RAISE(ABORT, 'Audit events are immutable'); END
    ''');
  }

  /// Keeps any candidate-era cashbox values and nullable retry fields, but
  /// restores the phone baseline's finance behavior. No business table or row
  /// is dropped or rebuilt. V20 databases that never had these additive fields
  /// receive them so current backups have a stable table inventory.
  static Future<void> _createVersionTwentyTwo(DatabaseExecutor db) async {
    await _ensureFinanceCompatibilityStorage(db);
    await db.execute('DROP INDEX IF EXISTS cash_transactions_submission_key');
    await db.execute('DROP INDEX IF EXISTS money_settlements_submission_key');
    await db.execute('DROP TRIGGER IF EXISTS cash_transactions_no_update');
    await db.execute('DROP TRIGGER IF EXISTS cash_transactions_no_delete');
    await db.execute('DROP TRIGGER IF EXISTS money_settlements_no_update');
    await db.execute('DROP TRIGGER IF EXISTS money_settlements_no_delete');
  }

  /// Schema v23 restores the employee-facing production-line attribute on
  /// each production order. The value is a free-form label assigned when the
  /// owner creates the order (or restored from a backup); it is deliberately
  /// not a managed master-data entity, so no production-line table, CRUD, or
  /// configuration screen exists. Existing orders keep working and read as an
  /// empty line until the owner assigns one.
  static Future<void> _createVersionTwentyThree(DatabaseExecutor db) async {
    final tableRows = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      ['production_orders'],
    );
    if (tableRows.isEmpty) return;
    final columns = await db.rawQuery('PRAGMA table_info(production_orders)');
    if (!columns.any((row) => row['name'] == 'production_line')) {
      await db.execute(
        "ALTER TABLE production_orders ADD COLUMN production_line "
        "TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  static Future<void> _ensureFinanceCompatibilityStorage(
    DatabaseExecutor db,
  ) async {
    Future<bool> hasTable(String table) async {
      final rows = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
        [table],
      );
      return rows.isNotEmpty;
    }

    Future<bool> hasColumn(String table, String column) async {
      if (!await hasTable(table)) return false;
      final rows = await db.rawQuery('PRAGMA table_info($table)');
      return rows.any((row) => row['name'] == column);
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS cashbox (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        opening_balance_decimal TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    if (await hasTable('cash_transactions') &&
        !await hasColumn('cash_transactions', 'submission_key')) {
      await db.execute(
        'ALTER TABLE cash_transactions ADD COLUMN submission_key TEXT',
      );
    }
    if (await hasTable('money_settlements') &&
        !await hasColumn('money_settlements', 'submission_key')) {
      await db.execute(
        'ALTER TABLE money_settlements ADD COLUMN submission_key TEXT',
      );
    }
  }
}
