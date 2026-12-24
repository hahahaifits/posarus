import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/db/temp/temp_schema.dart';
import 'package:kasir_app/core/errors.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  late Directory dir;
  late String cashierPath;
  late String warehousePath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_temp_db_test_');
    cashierPath = '${dir.path}${Platform.pathSeparator}cashier.db';
    warehousePath = '${dir.path}${Platform.pathSeparator}warehouse.db';
  });

  tearDown(() {
    deleteDbFiles(cashierPath);
    deleteDbFiles(warehousePath);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('berkas temp baru dibuat dengan SQLCipher dan skema v1', () {
    final key = randomDekHex();
    final db = openTemporaryDb(cashierPath, dekHex: key);
    addTearDown(db.close);

    expect(readCipherVersion(db), isNotEmpty);
    expect(db.userVersion, kTemporarySchemaVersion);
    expect(
      db.select('PRAGMA foreign_keys').first.columnAt(0),
      1,
      reason: 'foreign_keys harus ON.',
    );
    expect(
      '${db.select('PRAGMA journal_mode').first.columnAt(0)}'.toLowerCase(),
      'wal',
    );

    final tables = db
        .select('SELECT name FROM sqlite_master WHERE type = ?', ['table'])
        .map((row) => row['name'] as String)
        .toSet();
    expect(
      tables,
      containsAll(const [
        'local_settings',
        'local_staff',
        'catalog_products',
        'catalog_items',
        'catalog_customers',
        'pending_events',
        'pending_event_lines',
        'sent_events',
      ]),
    );
    expect(
      db.select('PRAGMA integrity_check').first.columnAt(0),
      'ok',
    );
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('kunci salah tidak boleh membuka berkas temp', () {
    final key = randomDekHex();
    final db = openTemporaryDb(cashierPath, dekHex: key);
    db.close();

    expect(
      () => openTemporaryDb(cashierPath, dekHex: randomDekHex()),
      throwsA(isA<SqliteException>()),
    );
  });

  test('berkas temp dibuka ulang mempertahankan data dan versi', () {
    final key = randomDekHex();
    final first = openTemporaryDb(cashierPath, dekHex: key);
    writeTemporarySetting(
      first,
      key: 'device_code',
      value: 'KSR1',
      updatedAt: '2026-12-23T01:00:00.000Z',
    );
    first.close();

    final second = openTemporaryDb(cashierPath, dekHex: key);
    addTearDown(second.close);
    expect(second.userVersion, kTemporarySchemaVersion);
    expect(readTemporarySetting(second, 'device_code'), 'KSR1');
  });

  test('dua berkas temp per peran punya nama berbeda', () {
    expect(temporaryDbFileNameForRole('cashier'), 'cashier.db');
    expect(temporaryDbFileNameForRole('warehouse'), 'warehouse.db');
    expect(temporaryDbFileNameForRole('owner'), isNull);
  });

  test('pending_events append-only dan purge hanya setelah sent_events', () {
    final key = randomDekHex();
    final db = openTemporaryDb(cashierPath, dekHex: key);
    addTearDown(db.close);
    const t = '2026-12-23T04:00:00.000Z';
    _insertSale(db, eventId: 'ev-1', invoice: 'KSR1-261223-0001', at: t);
    _insertSale(db, eventId: 'ev-2', invoice: 'KSR1-261223-0002', at: t);

    expectSqliteFailure(
      () => db.execute(
        "UPDATE pending_events SET invoice_number = 'KSR1-261223-0009' "
        "WHERE event_id = 'ev-1'",
      ),
      messageContains: 'append-only',
    );
    expectSqliteFailure(
      () => db.execute("DELETE FROM pending_event_lines WHERE event_id = 'ev-1'"),
      messageContains: 'DELETE hanya setelah terkirim',
    );
    expectSqliteFailure(
      () => db.execute("DELETE FROM pending_events WHERE event_id = 'ev-1'"),
      messageContains: 'DELETE hanya setelah terkirim',
    );

    db.execute(
      'INSERT INTO sent_events (event_id, closing_id, sent_at) VALUES (?, ?, ?)',
      ['ev-1', 'close-1', t],
    );
    db.execute("DELETE FROM pending_event_lines WHERE event_id = 'ev-1'");
    db.execute("DELETE FROM pending_events WHERE event_id = 'ev-1'");
    expect(
      db.select("SELECT COUNT(*) AS c FROM pending_events").first['c'],
      1,
    );
    expect(
      db.select("SELECT COUNT(*) AS c FROM sent_events").first['c'],
      1,
    );
  });

  test('CHECK bentuk nota temp sama dengan DB Utama', () {
    final key = randomDekHex();
    final db = openTemporaryDb(cashierPath, dekHex: key);
    addTearDown(db.close);
    const t = '2026-12-23T04:00:00.000Z';

    expectSqliteFailure(
      () => _insertSale(
        db,
        eventId: 'ev-bad-invoice',
        invoice: 'KSR-261223-1',
        at: t,
      ),
      messageContains: 'CHECK',
    );
    expectSqliteFailure(
      () => _insertSale(
        db,
        eventId: 'ev-bad-paid',
        invoice: 'KSR1-261223-0001',
        at: t,
        paid: 90000,
        change: 0,
      ),
      messageContains: 'CHECK',
    );
    db.execute(
      'INSERT INTO catalog_products (id, name, created_at, updated_at) '
      "VALUES ('p-2', 'Indomie', ?, ?)",
      [t, t],
    );
    expectSqliteFailure(
      () => db.execute(
        'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
        "is_base_unit, created_at, updated_at) "
        "VALUES ('u-1', 'p-2', 'pcs', 40, 1, ?, ?)",
        [t, t],
      ),
      messageContains: 'CHECK',
    );
    db.execute(
      'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
      "is_base_unit, created_at, updated_at) "
      "VALUES ('u-2', 'p-2', 'pcs', 1, 1, ?, ?)",
      [t, t],
    );
    expectSqliteFailure(
      () => db.execute(
        'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
        "is_base_unit, barcode, created_at, updated_at) "
        "VALUES ('u-3', 'p-2', 'pcs lain', 1, 1, NULL, ?, ?)",
        [t, t],
      ),
      messageContains: 'UNIQUE constraint failed',
    );
    db.execute(
      'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
      "is_base_unit, barcode, created_at, updated_at) "
      "VALUES ('u-4', 'p-2', 'dus', 40, 0, 'BC-1', ?, ?)",
      [t, t],
    );
    expectSqliteFailure(
      () => db.execute(
        'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
        "is_base_unit, barcode, created_at, updated_at) "
        "VALUES ('u-5', 'p-2', 'dus lain', 40, 0, 'BC-1', ?, ?)",
        [t, t],
      ),
      messageContains: 'UNIQUE constraint failed',
    );
    expectSqliteFailure(
      () => db.execute(
        'INSERT INTO catalog_customers (id, name, phone, updated_at) '
        "VALUES ('c-1', 'Siti', '0812', ?)",
        [t],
      ),
      messageContains: 'CHECK',
    );
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('local_staff hanya peran C&W dan KDF iterasi wajib', () {
    final key = randomDekHex();
    final db = openTemporaryDb(warehousePath, dekHex: key);
    addTearDown(db.close);
    const t = '2026-12-23T01:00:00.000Z';

    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      "created_at, updated_at) "
      "VALUES ('st-1', 'Budi', 'warehouse', 'h', 's', ?, ?)",
      [t, t],
    );
    final row = db.select(
      "SELECT role, kdf_iterations, failed_attempts FROM local_staff",
    ).first;
    expect(row['role'], 'warehouse');
    expect(row['kdf_iterations'], 25000);
    expect(row['failed_attempts'], 0);

    expectSqliteFailure(
      () => db.execute(
        'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
        "created_at, updated_at) "
        "VALUES ('st-2', 'ADM', 'owner', 'h', 's', ?, ?)",
        [t, t],
      ),
      messageContains: 'CHECK',
    );
  });

  test('versi berkas temp lebih baru ditolak tanpa migrasi', () {
    final key = randomDekHex();
    final db = openTemporaryDb(cashierPath, dekHex: key);
    addTearDown(db.close);
    db.userVersion = 99;
    expect(
      () => migrateTemporaryDb(db),
      throwsA(isA<MigrationException>()),
    );
  });
}

void _insertSale(
  Database db, {
  required String eventId,
  required String invoice,
  required String at,
  int paid = 100000,
  int? change,
}) {
  db.execute(
    'INSERT INTO pending_events (event_id, device_id, event_type, '
    'business_date, created_at, recorded_at, warehouse_id, staff_id, '
    'invoice_number, payment_method, total_amount, paid_amount, change_amount, '
    'payload_sha256) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      eventId,
      'dev-ksr',
      'sale',
      '2026-12-23',
      at,
      at,
      'wh-01',
      'st-1',
      invoice,
      'cash',
      87500,
      paid,
      change ?? paid - 87500,
      'e' * 64,
    ],
  );
  db.execute(
    'INSERT INTO pending_event_lines (event_id, line_no, product_id, unit_id, '
    'conversion_factor, qty, unit_price, line_total) '
    'VALUES (?, 1, ?, ?, 1, 25, 3500, 87500)',
    [eventId, 'p-1', 'u-1'],
  );
}
