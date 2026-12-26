import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/db/migrations/v001_init.dart';
import 'package:kasir_app/core/db/migrations/v002_product_price.dart';
import 'package:kasir_app/core/db/migrations/v003_customer_phone.dart';
import 'package:kasir_app/core/db/migrations/v004_staff_roles.dart';
import 'package:kasir_app/core/db/migrations/v005_sync_staging.dart';
import 'package:kasir_app/core/db/migrations/v008_buy_price_and_draft.dart';
import 'package:kasir_app/core/errors.dart';
import 'package:sqlite3/sqlite3.dart';

int _count(Database db, String type) =>
    db.select("SELECT count(*) AS n FROM sqlite_master WHERE type = ?", [
          type,
        ]).first['n']
        as int;

List<Map<String, Object?>> _rows(Database db, String sql) => [
  for (final row in db.select(sql)) {for (final key in row.keys) key: row[key]},
];

const String _t = '2026-12-01T00:00:00.000Z';

/// Membuat DB persis seperti hasil rilis v001 (DDL v001 + user_version 1).
void _applyV001(Database db) {
  for (final statement in v001Statements) {
    db.execute(statement);
  }
  db.userVersion = 1;
}

/// Membuat DB persis seperti hasil rilis v002 (v001 + ALTER v002).
void _applyV002(Database db) {
  for (final statement in v002Statements) {
    db.execute(statement);
  }
  db.userVersion = 2;
}

/// Membuat DB persis seperti hasil rilis v003 (v001 + v002 + rebuild customers).
void _applyV003(Database db) {
  rebuildTable(
    db,
    table: 'customers',
    createTableSql: v003CreateCustomersSql,
    copyDataSql: v003CopyCustomersSql,
    statementsAfterRename: const [v003IndexSql],
    setUserVersion: v003Version,
  );
}

/// Data sampel v001: master, dokumen penjualan, ledger, dan cache produk.
void _seedV001Data(Database db) {
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    ['s1', 'Admin', 'admin', 'hash', 'salt', _t, _t],
  );
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, created_at, updated_at) '
    'VALUES (?, ?, 1, ?, ?)',
    ['w1', 'Gudang Utama', _t, _t],
  );
  db.execute(
    'INSERT INTO products (id, sku, name, category, is_active, cost_known, '
    'stock_qty, stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, 1, 1, 3, 12000, 4000, ?, ?)',
    ['p1', 'SKU-1', 'Kopi Sachet', 'Minuman', _t, _t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['pu1', 'p1', 'pcs', '8990000000001', 1, 1, _t, _t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['pu2', 'p1', 'dus', '8990000000002', 12, 0, _t, _t],
  );
  db.execute(
    'INSERT INTO transactions (id, invoice_number, warehouse_id, staff_id, '
    'status, payment_method, total_amount, paid_amount, change_amount, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      't1',
      'TS01-261201-0001',
      'w1',
      's1',
      'completed',
      'cash',
      10000,
      20000,
      10000,
      _t,
      _t,
    ],
  );
  db.execute(
    'INSERT INTO transaction_items (id, transaction_id, product_id, '
    'product_unit_id, qty, conversion_factor, qty_base, unit_price, '
    'line_total, value_applied, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['ti1', 't1', 'p1', 'pu1', 2, 1, 2, 5000, 10000, 8000, _t],
  );
  db.execute(
    'INSERT INTO stock_movements (id, product_id, warehouse_id, movement_type, '
    'qty_delta, value_delta, ref_type, ref_id, created_by, created_at, note) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['sm1', 'p1', 'w1', 'opening', 5, 20000, 'opening', null, 's1', _t, null],
  );
  db.execute(
    'INSERT INTO stock_movements (id, product_id, warehouse_id, movement_type, '
    'qty_delta, value_delta, ref_type, ref_id, created_by, created_at, note) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['sm2', 'p1', 'w1', 'sale', -2, -8000, 'transaction', 't1', 's1', _t, null],
  );
}

void main() {
  test('migrate menaikkan user_version 0 -> 8 dan membuat 25 tabel', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    expect(db.userVersion, 0);
    migrate(db);

    expect(db.userVersion, currentSchemaVersion);
    expect(db.userVersion, v008Version);
    expect(_count(db, 'table'), 25);
    expect(_count(db, 'trigger'), 26);
    expect(foreignKeyViolations(db), isEmpty);
  });

  test('migrate idempoten saat dijalankan ulang', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    migrate(db);
    final tablesAfterFirst = _count(db, 'table');
    final triggersAfterFirst = _count(db, 'trigger');

    migrate(db);
    migrate(db);

    expect(db.userVersion, currentSchemaVersion);
    expect(_count(db, 'table'), tablesAfterFirst);
    expect(_count(db, 'trigger'), triggersAfterFirst);
  });

  test('migrate menolak user_version yang lebih baru (anti-downgrade)', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);

    migrate(db);
    db.userVersion = currentSchemaVersion + 1;

    expect(
      () => migrate(db),
      throwsA(
        isA<MigrationException>().having(
          (e) => e.message,
          'message',
          contains('lebih baru'),
        ),
      ),
    );
    expect(db.userVersion, currentSchemaVersion + 1);
  });

  test('migrate 1 -> 8 menjaga seluruh data v001 dan sell_price default 0', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    _applyV001(db);
    expect(db.userVersion, 1);
    _seedV001Data(db);

    final productsBefore = _rows(db, 'SELECT * FROM products ORDER BY id');
    final unitsBefore = _rows(
      db,
      'SELECT id, product_id, name, barcode, conversion_factor, is_base_unit, '
      'created_at, updated_at FROM product_units ORDER BY id',
    );
    final transactionsBefore = _rows(
      db,
      'SELECT * FROM transactions ORDER BY id',
    );
    final itemsBefore = _rows(
      db,
      'SELECT * FROM transaction_items ORDER BY id',
    );
    final movementsBefore = _rows(
      db,
      'SELECT * FROM stock_movements ORDER BY id',
    );
    expect(productsBefore, hasLength(1));
    expect(unitsBefore, hasLength(2));
    expect(transactionsBefore, hasLength(1));
    expect(itemsBefore, hasLength(1));
    expect(movementsBefore, hasLength(2));

    migrate(db);

    expect(db.userVersion, currentSchemaVersion);
    expect(db.userVersion, v008Version);

    // Data v001 tidak boleh berubah sedikit pun.
    expect(_rows(db, 'SELECT * FROM products ORDER BY id'), productsBefore);
    expect(
      _rows(db, 'SELECT * FROM transactions ORDER BY id'),
      transactionsBefore,
    );
    expect(
      _rows(db, 'SELECT * FROM transaction_items ORDER BY id'),
      itemsBefore,
    );
    expect(
      _rows(db, 'SELECT * FROM stock_movements ORDER BY id'),
      movementsBefore,
    );

    // Migrasi v004: akun `Admin`/`admin` menjadi `Pemilik`/`owner`.
    expect(_rows(db, 'SELECT id, name, role FROM staff_users'), [
      {'id': 's1', 'name': 'Pemilik', 'role': 'owner'},
    ]);

    final unitsAfter = _rows(
      db,
      'SELECT id, product_id, name, barcode, conversion_factor, is_base_unit, '
      'created_at, updated_at, sell_price, buy_price FROM product_units '
      'ORDER BY id',
    );
    expect(unitsAfter, hasLength(unitsBefore.length));
    for (var index = 0; index < unitsBefore.length; index++) {
      expect(unitsAfter[index]['sell_price'], 0);
      expect(unitsAfter[index]['buy_price'], 0);
      final withoutPrice = {...unitsAfter[index]}
        ..remove('sell_price')
        ..remove('buy_price');
      expect(withoutPrice, unitsBefore[index]);
    }

    db.execute("UPDATE product_units SET sell_price = 6500 WHERE id = 'pu1'");
    expect(
      _rows(
        db,
        "SELECT sell_price FROM product_units WHERE id = 'pu1'",
      ).single['sell_price'],
      6500,
    );
    expect(
      () => db.execute(
        "UPDATE product_units SET sell_price = -1 WHERE id = 'pu1'",
      ),
      throwsA(isA<SqliteException>()),
    );

    expect(foreignKeyViolations(db), isEmpty);
    expect(db.select('PRAGMA integrity_check').first.columnAt(0), 'ok');
    expect(db.select('PRAGMA user_version').first.columnAt(0), 8);
  });

  test('migrate 2 -> 6 menormalkan phone dan memasang batas unik', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    _applyV001(db);
    _seedV001Data(db);
    _applyV002(db);

    void insertCustomer(String id, String? phone) {
      db.execute(
        'INSERT INTO customers (id, name, phone, is_active, created_at, '
        'updated_at) VALUES (?, ?, ?, 1, ?, ?)',
        [id, 'Pelanggan $id', phone, _t, _t],
      );
    }

    insertCustomer('c1', '0812-3456-7890');
    insertCustomer('c2', '+62 812 3456 7890');
    insertCustomer('c3', '6281234567891');
    insertCustomer('c4', '');
    insertCustomer('c5', '021-555-0000');
    insertCustomer('c6', null);

    // FK anak harus tetap utuh setelah `customers` dibangun ulang.
    db.execute(
      'INSERT INTO transactions (id, invoice_number, warehouse_id, staff_id, '
      'customer_id, status, payment_method, total_amount, paid_amount, '
      'change_amount, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        't2',
        'TS01-261201-0002',
        'w1',
        's1',
        'c1',
        'completed',
        'cash',
        5000,
        5000,
        0,
        _t,
        _t,
      ],
    );

    migrate(db);

    expect(db.userVersion, v008Version);
    expect(
      _rows(
        db,
        'SELECT id, phone FROM customers ORDER BY id',
      ).map((row) => row['phone']).toList(),
      ['6281234567890', null, '6281234567891', null, null, null],
    );
    expect(
      _rows(
        db,
        "SELECT customer_id FROM transactions WHERE id = 't2'",
      ).single['customer_id'],
      'c1',
    );
    expect(foreignKeyViolations(db), isEmpty);
    expect(db.select('PRAGMA integrity_check').first.columnAt(0), 'ok');

    // Nomor baku wajib unik dan berformat `628...`.
    expect(
      () => db.execute(
        'INSERT INTO customers (id, name, phone, created_at, updated_at) '
        "VALUES ('c7', 'Duplikat', '6281234567890', ?, ?)",
        [_t, _t],
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => db.execute(
        'INSERT INTO customers (id, name, phone, created_at, updated_at) '
        "VALUES ('c8', 'Format salah', '081234567890', ?, ?)",
        [_t, _t],
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => db.execute(
        'INSERT INTO customers (id, name, phone, created_at, updated_at) '
        "VALUES ('c9', 'Tanpa nomor', NULL, ?, ?)",
        [_t, _t],
      ),
      isNot(throwsA(anything)),
    );
  });

  test('migrate 3 -> 6 memetakan role staf tanpa memutus relasi FK', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    _applyV001(db);
    _seedV001Data(db);
    _applyV002(db);
    _applyV003(db);
    expect(db.userVersion, 3);

    // Nama `Pemilik` sudah dipakai, jadi `Admin` tidak boleh diganti nama
    // (guard `NOT EXISTS` menjaga `UNIQUE (name)`).
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['s2', 'Kasir', 'cashier', 'hash', 'salt', _t, _t],
    );
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['s3', 'Pemilik', 'cashier', 'hash', 'salt', _t, _t],
    );

    migrate(db);

    expect(db.userVersion, v008Version);
    expect(_rows(db, 'SELECT id, name, role FROM staff_users ORDER BY id'), [
      {'id': 's1', 'name': 'Admin', 'role': 'owner'},
      {'id': 's2', 'name': 'Kasir', 'role': 'cashier'},
      {'id': 's3', 'name': 'Pemilik', 'role': 'cashier'},
    ]);
    expect(
      _rows(db, "SELECT staff_id FROM transactions WHERE id = 't1'").single,
      {'staff_id': 's1'},
    );
    expect(
      _rows(
        db,
        "SELECT created_by FROM stock_movements ORDER BY id",
      ).map((row) => row['created_by']).toList(),
      ['s1', 's1'],
    );
    expect(foreignKeyViolations(db), isEmpty);
    expect(db.select('PRAGMA integrity_check').first.columnAt(0), 'ok');

    // Role di luar empat token resmi ditolak oleh CHECK baru.
    expect(
      () => db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'created_at, updated_at) '
        "VALUES ('s4', 'Manajer', 'manager', 'hash', 'salt', ?, ?)",
        [_t, _t],
      ),
      throwsA(isA<SqliteException>()),
    );
  });

  test('migrate 5 -> 6 menambah deleted_at tanpa memutus riwayat', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    _applyV001(db);
    _seedV001Data(db);
    _applyV002(db);
    _applyV003(db);
    rebuildTable(
      db,
      table: 'staff_users',
      createTableSql: v004CreateStaffUsersSql,
      copyDataSql: v004CopyStaffUsersSql,
      setUserVersion: v004Version,
    );
    for (final statement in v005Statements) {
      db.execute(statement);
    }
    db.userVersion = v005Version;

    // Perangkat v005 punya kunci dan riwayat pencabutan.
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_public_key, pairing_secret, paired_at, revoked_at, '
      'last_event_at, created_at, updated_at) '
      "VALUES ('dev1', 'KSR1', 'Kasir', 'cashier', 'w1', ?, ?, ?, ?, ?, ?, ?)",
      ['a' * 64, 'b' * 64, _t, _t, _t, _t, _t],
    );
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, pairing_secret, created_at, updated_at) '
      "VALUES ('dev2', 'KSR2', 'Gudang', 'warehouse', 'w1', ?, ?, ?)",
      ['c' * 64, _t, _t],
    );

    migrate(db);

    expect(db.userVersion, v008Version);
    expect(
      _rows(
        db,
        'SELECT id, name, role, is_active, deleted_at, pin_hash '
        'FROM staff_users ORDER BY id',
      ),
      [
        {
          'id': 's1',
          'name': 'Pemilik',
          'role': 'owner',
          'is_active': 1,
          'deleted_at': null,
          'pin_hash': 'hash',
        },
      ],
    );
    expect(
      _rows(
        db,
        'SELECT id, device_code, sign_public_key, paired_at, revoked_at, '
        'deleted_at, last_event_at FROM paired_devices ORDER BY id',
      ),
      [
        {
          'id': 'dev1',
          'device_code': 'KSR1',
          'sign_public_key': 'a' * 64,
          'paired_at': _t,
          'revoked_at': _t,
          'deleted_at': null,
          'last_event_at': _t,
        },
        {
          'id': 'dev2',
          'device_code': 'KSR2',
          'sign_public_key': null,
          'paired_at': null,
          'revoked_at': null,
          'deleted_at': null,
          'last_event_at': null,
        },
      ],
    );
    expect(foreignKeyViolations(db), isEmpty);
    expect(db.select('PRAGMA integrity_check').first.columnAt(0), 'ok');
  });
}
