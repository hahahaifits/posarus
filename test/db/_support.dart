/// Helper bersama untuk tes `test/db/`.
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:sqlite3/sqlite3.dart';

/// Timestamp UTC tetap untuk fixture.
const String fixtureTime = '2026-12-19T03:04:05.000Z';

/// Membuat kunci DEK acak 32 byte dalam bentuk 64 karakter hex.
String randomDekHex() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Membuka DB in-memory dengan skema v001 dan `foreign_keys = ON`.
Database openMigratedInMemory() {
  final db = sqlite3.openInMemory();
  db.execute('PRAGMA foreign_keys = ON');
  migrate(db);
  return db;
}

/// Menghapus file DB beserta sidecar WAL/SHM/journal.
void deleteDbFiles(String path) {
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('$path$suffix');
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

/// Memastikan [action] melempar [SqliteException], opsional mencocokkan kode
/// atau potongan pesan.
void expectSqliteFailure(
  void Function() action, {
  int? extendedResultCode,
  int? resultCode,
  String? messageContains,
}) {
  try {
    action();
  } on SqliteException catch (e) {
    if (resultCode != null) {
      expect(e.resultCode, resultCode, reason: 'resultCode: ${e.message}');
    }
    if (extendedResultCode != null) {
      expect(
        e.extendedResultCode,
        extendedResultCode,
        reason: 'extendedResultCode: ${e.message}',
      );
    }
    if (messageContains != null) {
      expect(e.message, contains(messageContains));
    }
    return;
  }
  fail('Diharapkan SqliteException, tetapi aksi berhasil.');
}

/// Memecah `docs/schema_v2.sql` menjadi statement utuh (mengabaikan komentar
/// baris dan menjaga blok `CREATE TRIGGER ... BEGIN ... END;` tetap satu).
List<String> parseSchemaStatements(String sql) {
  final statements = <String>[];
  final buffer = StringBuffer();
  var inTrigger = false;

  for (final rawLine in sql.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trimRight();
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('--')) {
      continue;
    }

    buffer.writeln(line);
    final upper = trimmed.toUpperCase();

    if (!inTrigger) {
      if (upper.startsWith('CREATE TRIGGER')) {
        inTrigger = true;
      } else if (trimmed.endsWith(';')) {
        statements.add(buffer.toString());
        buffer.clear();
      }
    } else if (upper == 'END;') {
      statements.add(buffer.toString());
      buffer.clear();
      inTrigger = false;
    }
  }

  if (buffer.isNotEmpty) {
    statements.add(buffer.toString());
  }
  return statements;
}

/// Normalisasi SQL untuk membandingkan DDL: buang komentar `--`, rapatkan
/// spasi, trim.
String normalizeSql(String sql) {
  final withoutComments = sql.replaceAll(RegExp(r'--[^\n\r]*'), '');
  return withoutComments.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Mengisi fixture master + dokumen dasar ke DB yang sudah dimigrasi.
///
/// Fixture sengaja tidak menulis `stock_movements`; tes buku besar membuat
/// mutasinya sendiri agar isolasi tetap jelas.
void seedFixture(Database db) {
  const t = fixtureTime;

  db.execute(
    'INSERT INTO products (id, sku, name, category, is_active, cost_known, '
    'stock_qty, stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['p1', 'SKU-1', 'Kopi', 'Minuman', 1, 1, 0, 0, 0, t, t],
  );
  db.execute(
    'INSERT INTO products (id, sku, name, category, is_active, cost_known, '
    'stock_qty, stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['p2', 'SKU-2', 'Teh', 'Minuman', 1, 0, 0, 0, 0, t, t],
  );

  db.execute(
    'INSERT INTO product_units (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['u1', 'p1', 'pcs', 'BC-1', 1, 1, t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['u1b', 'p1', 'dus', 'BC-2', 12, 0, t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['u2', 'p2', 'pcs', null, 1, 1, t, t],
  );

  db.execute(
    'INSERT INTO customers (id, name, phone, address, notes, is_active, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['c1', 'Budi', null, null, null, 1, t, t],
  );

  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['s1', 'Pemilik', 'owner', 'hash-admin', 'salt-admin', 0, null, 1, t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['s2', 'Kasir', 'cashier', 'hash-kasir', 'salt-kasir', 0, null, 1, t, t],
  );

  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
    ['w1', 'Gudang Utama', 1, 1, t, t],
  );
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
    ['w2', 'Gudang Cabang', 0, 1, t, t],
  );

  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?)',
    ['set1', 'store_timezone', 'Asia/Jakarta', t],
  );

  db.execute(
    'INSERT INTO transactions (id, invoice_number, warehouse_id, customer_id, '
    'staff_id, status, payment_method, total_amount, paid_amount, '
    'change_amount, approved_by, voided_at, void_reason, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      't1',
      'AB12-261219-0001',
      'w1',
      'c1',
      's2',
      'completed',
      'cash',
      10000,
      20000,
      10000,
      null,
      null,
      null,
      t,
      t,
    ],
  );
  db.execute(
    'INSERT INTO transaction_items (id, transaction_id, product_id, '
    'product_unit_id, qty, conversion_factor, qty_base, unit_price, '
    'line_total, value_applied, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['ti1', 't1', 'p1', 'u1', 2, 1, 2, 5000, 10000, 6000, t],
  );

  db.execute(
    'INSERT INTO stock_transfers (id, from_warehouse_id, to_warehouse_id, '
    'status, created_by, completed_at, note, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['tr_draft', 'w1', 'w2', 'draft', 's1', null, null, t, t],
  );
  db.execute(
    'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
    'product_unit_id, qty, conversion_factor, qty_base, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['tri_draft', 'tr_draft', 'p1', 'u1', 1, 1, 1, t],
  );

  db.execute(
    'INSERT INTO stock_transfers (id, from_warehouse_id, to_warehouse_id, '
    'status, created_by, completed_at, note, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['tr_done', 'w1', 'w2', 'draft', 's1', null, null, t, t],
  );
  db.execute(
    'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
    'product_unit_id, qty, conversion_factor, qty_base, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['tri_done', 'tr_done', 'p1', 'u1', 1, 1, 1, t],
  );
  db.execute(
    'UPDATE stock_transfers SET status = ?, completed_at = ?, updated_at = ? '
    'WHERE id = ?',
    ['completed', t, t, 'tr_done'],
  );

  db.execute(
    'INSERT INTO audit_log (id, event_type, entity_type, entity_id, actor_id, '
    'approved_by, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    ['al1', 'test', 'product', 'p1', 's1', null, 'fixture', t],
  );
}

/// Menyisipkan satu baris `stock_movements` untuk pengujian.
void insertMovement(
  Database db, {
  required String id,
  required String productId,
  required String warehouseId,
  required String movementType,
  required int qtyDelta,
  required int valueDelta,
  required String refType,
  String? refId,
  String? createdBy,
  String note = '',
}) {
  db.execute(
    'INSERT INTO stock_movements (id, product_id, warehouse_id, '
    'movement_type, qty_delta, value_delta, ref_type, ref_id, created_by, '
    'created_at, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      id,
      productId,
      warehouseId,
      movementType,
      qtyDelta,
      valueDelta,
      refType,
      refId,
      createdBy,
      fixtureTime,
      note,
    ],
  );
}
