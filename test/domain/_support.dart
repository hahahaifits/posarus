/// Helper bersama untuk tes `test/domain/`.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:sqlite3/sqlite3.dart';

/// Waktu tetap untuk fixture.
final DateTime fixtureDateTime = DateTime.utc(2026, 12, 19, 3, 4, 5);

/// Clock tetap untuk seluruh tes domain.
Clock fixtureClock({DateTime? at}) => Clock.fixed(at ?? fixtureDateTime);

/// Generator UUIDv7 deterministik untuk tes.
UuidV7Generator fixtureIds({Clock? clock, int seed = 7}) =>
    UuidV7Generator(random: Random(seed), clock: clock ?? fixtureClock());

/// Membuka DB in-memory dengan skema v001 dan `foreign_keys = ON`.
Database openDomainDb() {
  final db = sqlite3.openInMemory();
  db.execute('PRAGMA foreign_keys = ON');
  migrate(db);
  return db;
}

/// Membuka/membuat DB berbasis file dengan skema v001 dan `foreign_keys = ON`.
Database openDomainFileDb(String path) {
  final db = sqlite3.open(path);
  db.execute('PRAGMA foreign_keys = ON');
  migrate(db);
  return db;
}

/// Seluruh tabel domain untuk snapshot rollback/read-only.
const List<String> domainTables = [
  'products',
  'product_units',
  'customers',
  'staff_users',
  'warehouses',
  'settings',
  'stock_movements',
  'transactions',
  'transaction_items',
  'stock_transfers',
  'stock_transfer_items',
  'audit_log',
];

/// Snapshot seluruh tabel domain (baris mentah) untuk asersi tidak berubah.
Map<String, List<Map<String, Object?>>> snapshotDomain(Database db) {
  return {
    for (final table in domainTables)
      table: [
        for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
          {for (final key in row.keys) key: row[key]},
      ],
  };
}

/// Generator UUIDv7 yang melempar error pada pemanggilan ke-[failOnCall].
final class FailingUuidV7Generator extends UuidV7Generator {
  FailingUuidV7Generator({
    required this.failOnCall,
    Clock? clock,
    Random? random,
  }) : super(clock: clock ?? fixtureClock(), random: random ?? Random(11));

  final int failOnCall;
  int _calls = 0;

  @override
  String nextId() {
    _calls += 1;
    if (_calls >= failOnCall) {
      throw StateError('simulasi kegagalan setelah baris pertama');
    }
    return super.nextId();
  }
}

/// Mengisi master minimal: 2 produk, 3 unit, 2 gudang, 2 staf, settings.
void seedDomain(Database db) {
  const t = '2026-12-19T03:04:05.000Z';
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    "VALUES ('p1', 'Kopi', 1, 0, 0, 0, 0, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    "VALUES ('p2', 'Teh', 1, 0, 0, 0, 0, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) '
    "VALUES ('u1', 'p1', 'pcs', 1, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) '
    "VALUES ('u1b', 'p1', 'dus', 12, 0, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) '
    "VALUES ('u2', 'p2', 'pcs', 1, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) '
    "VALUES ('w1', 'Gudang Utama', 1, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) '
    "VALUES ('w2', 'Gudang Cabang', 0, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('s1', 'Admin', 'owner', 'h', 's', 0, NULL, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('s2', 'Kasir', 'cashier', 'h', 's', 0, NULL, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-device', 'device_code', 'AB12', ?)",
    [t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-tz', 'store_timezone', 'Asia/Jakarta', ?)",
    [t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-seq', 'last_invoice_seq', '0', ?)",
    [t],
  );
}

/// Menambahkan produk nonaktif + unit dasar untuk uji rollback.
void seedInactiveProduct(Database db) {
  const t = '2026-12-19T03:04:05.000Z';
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    "VALUES ('p3', 'Nonaktif', 0, 0, 0, 0, 0, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) '
    "VALUES ('u3', 'p3', 'pcs', 1, 1, ?, ?)",
    [t, t],
  );
}

/// Baris produk (kolom kunci) untuk asersi.
Row productRow(Database db, String productId) => db.select(
  'SELECT stock_qty, stock_value, last_cost, cost_known FROM products '
  'WHERE id = ?',
  [productId],
).first;

int countRows(Database db, String table) =>
    db.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int;

int countMovements(
  Database db, {
  String? refType,
  String? refId,
  String? movementType,
}) {
  final conditions = <String>[];
  final args = <Object?>[];
  if (refType != null) {
    conditions.add('ref_type = ?');
    args.add(refType);
  }
  if (refId != null) {
    conditions.add('ref_id = ?');
    args.add(refId);
  }
  if (movementType != null) {
    conditions.add('movement_type = ?');
    args.add(movementType);
  }
  final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
  return db
          .select('SELECT COUNT(*) AS c FROM stock_movements $where', args)
          .first['c']
      as int;
}

/// PIN palsu tanpa PBKDF2 untuk tes: hash menyimpan digit PIN apa adanya,
/// jadi verifikasi berjalan sinkron dan cepat.
class TestPinService extends PinService {
  const TestPinService();

  static Uint8List _encoded(String pin) {
    final out = Uint8List(kPinHashLengthBytes);
    for (var i = 0; i < pin.length && i < out.length; i++) {
      out[i] = pin.codeUnitAt(i);
    }
    return out;
  }

  @override
  Future<PinRecord> createPin(
    String pin, {
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    requireValidPinFormat(pin);
    return PinRecord(
      salt: List<int>.filled(kPinSaltLengthBytes, 7),
      hash: _encoded(pin),
    );
  }

  @override
  Future<bool> verifyPin({
    required String pin,
    required PinRecord record,
    DateTime? now,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (!isValidPinFormat(pin)) {
      return false;
    }
    final candidate = _encoded(pin);
    for (var i = 0; i < candidate.length; i++) {
      if (candidate[i] != record.hash[i]) {
        return false;
      }
    }
    return true;
  }
}
