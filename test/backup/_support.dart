/// Helper bersama untuk tes `test/backup/`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kasir_app/core/crypto/aead.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/backup/backup_io.dart';
import 'package:kasir_app/domain/backup/backup_manifest.dart';
import 'package:kasir_app/domain/backup/backup_package.dart';
import 'package:kasir_app/domain/backup/backup_service.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:sqlite3/sqlite3.dart';

/// Timestamp UTC tetap untuk fixture.
const String fixtureTime = '2026-12-19T03:04:05.000Z';

/// Waktu tetap untuk fixture.
final DateTime fixtureDateTime = DateTime.utc(2026, 12, 19, 3, 4, 5);

/// Clock tetap untuk tes.
Clock fixtureClock() => Clock.fixed(fixtureDateTime);

/// Tabel domain yang dibandingkan saat memeriksa keadaan logis.
const List<String> backupTables = [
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

/// Menggabungkan path dengan separator platform.
String joinPath(String parent, String child) =>
    '$parent${Platform.pathSeparator}$child';

/// DB aktif + auth_meta untuk tes backup/restore.
final class BackupFixture {
  BackupFixture._({
    required this.root,
    required this.dbPath,
    required this.authMetaPath,
    required this.dekHex,
    required this.adminPassword,
    required this.recoveryKey,
    required this._db,
  });

  /// Direktori kerja fixture.
  final Directory root;

  /// Path DB aktif.
  final String dbPath;

  /// Path `auth_meta.json`.
  final String authMetaPath;

  /// DEK hex DB/paket.
  final String dekHex;

  /// Password admin untuk slot `admin`.
  final String adminPassword;

  /// Recovery key untuk slot `recovery`.
  final String recoveryKey;

  Database? _db;

  /// Koneksi DB aktif.
  Database get db {
    final database = _db;
    if (database == null) {
      throw StateError('Koneksi fixture sudah ditutup.');
    }
    return database;
  }

  /// Membuat fixture baru dengan DB bermigrasi + data awal.
  static Future<BackupFixture> create({String label = 'fixture'}) async {
    final root = await Directory.systemTemp.createTemp(
      'posarus_backup_test_${label}_',
    );
    final dbPath = joinPath(root.path, 'active.db');
    final authMetaPath = joinPath(root.path, 'auth_meta.json');
    final dek = const Aead().generateKey();
    final dekHex = bytesToHex(dek);

    final db = openDb(dbPath, dekHex: dekHex);
    migrate(db);
    seedBackupData(db);

    const password = 'admin-pass-123';
    const recovery = 'recovery-secret-123';
    final meta = await const AuthMetaService().create(
      adminPassword: password,
      recoveryKey: recovery,
      dek: dek,
      iterations: 1000,
    );
    await saveAuthMetaAtomically(authMetaPath, meta);

    return BackupFixture._(
      root: root,
      dbPath: dbPath,
      authMetaPath: authMetaPath,
      dekHex: dekHex,
      adminPassword: password,
      recoveryKey: recovery,
      db: db,
    );
  }

  /// Menutup koneksi DB aktif bila masih terbuka.
  Future<void> closeDb() async {
    _db?.close();
    _db = null;
  }

  /// Menutup koneksi dan menghapus direktori fixture.
  Future<void> dispose() async {
    await closeDb();
    try {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    } on FileSystemException {
      // Best-effort.
    }
  }

  /// Membuat paket backup dari DB aktif.
  Future<String> createBackup({
    String name = 'backup.enc',
    Directory? tempRoot,
    String appVersion = '1.0.0',
  }) async {
    final outputPath = joinPath(root.path, name);
    await BackupService(clock: fixtureClock()).createBackup(
      db: db,
      dekHex: dekHex,
      authMetaPath: authMetaPath,
      outputPath: outputPath,
      appVersion: appVersion,
      tempRoot: tempRoot,
    );
    return outputPath;
  }
}

/// Mengisi master + satu pembelian + satu penjualan yang konsisten.
///
/// [staffRole] dapat diubah ke `admin` saat menyiapkan DB lama (v001/v002)
/// yang belum mengenal role 4 tingkat.
void seedBackupData(
  Database db, {
  String staffRole = 'owner',
  String staffName = 'Pemilik',
}) {
  const t = fixtureTime;
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['p1', 'Kopi', 1, 0, 0, 0, 0, t, t],
  );
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['p2', 'Teh', 1, 0, 0, 0, 0, t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    ['u1', 'p1', 'pcs', 1, 1, t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    ['u1b', 'p1', 'dus', 12, 0, t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    ['u2', 'p2', 'pcs', 1, 1, t, t],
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
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['s1', staffName, staffRole, 'hash-admin', 'salt-admin', 0, null, 1, t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    ['s2', 'Kasir', 'cashier', 'hash-kasir', 'salt-kasir', 0, null, 1, t, t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?)',
    ['set-device', 'device_code', 'AB12', t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?)',
    ['set-tz', 'store_timezone', 'Asia/Jakarta', t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?)',
    ['set-seq', 'last_invoice_seq', '0', t],
  );

  final clock = fixtureClock();
  final ids = UuidV7Generator(random: Random(7), clock: clock);
  final hasPurchaseLedger = db
      .select(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' "
        "AND name = 'purchases' LIMIT 1",
      )
      .isNotEmpty;
  if (hasPurchaseLedger) {
    postPurchase(
      db,
      const PostPurchaseRequest(
        purchaseRefId: '01900000-0000-7000-8000-000000000001',
        supplierName: 'Pemasok Uji',
        warehouseId: 'w1',
        staffId: 's1',
        lines: [
          PurchaseLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 10,
            unitCost: 10000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
  } else {
    // Skema lama (v001/v002) belum punya `purchases`; catat mutasi + audit
    // persis seperti pembelian satu baris era pra-v007.
    db.execute(
      'INSERT INTO stock_movements (id, product_id, warehouse_id, '
      'movement_type, qty_delta, value_delta, ref_type, ref_id, created_by, '
      'created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        ids.nextId(),
        'p1',
        'w1',
        'purchase',
        10,
        100000,
        'purchase',
        '01900000-0000-7000-8000-000000000001',
        's1',
        t,
      ],
    );
    db.execute(
      'UPDATE products SET stock_qty = 10, stock_value = 100000, '
      'last_cost = 10000, cost_known = 1, updated_at = ? WHERE id = ?',
      [t, 'p1'],
    );
    db.execute(
      'INSERT INTO audit_log (id, event_type, entity_type, entity_id, '
      'actor_id, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        ids.nextId(),
        'purchase',
        'purchase',
        '01900000-0000-7000-8000-000000000001',
        's1',
        '{"lines":[{"product_id":"p1","product_unit_id":"u1","qty":10,'
            '"unit_cost":10000}],"warehouse_id":"w1"}',
        t,
      ],
    );
  }
  postSale(
    db,
    const PostSaleRequest(
      transactionId: '01900000-0000-7000-8000-000000000002',
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 20000,
      lines: [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 2,
          unitPrice: 6000,
        ),
      ],
    ),
    clock: clock,
    ids: ids,
  );
}

/// Menambah penjualan langsung dengan cache stok/nilai yang dijaga konsisten.
void addExtraSale(
  Database db, {
  required String transactionId,
  required String invoiceNumber,
  required int qty,
  required int unitPrice,
  int? valueApplied,
}) {
  const t = fixtureTime;
  final total = qty * unitPrice;
  final applied = valueApplied ?? qty * 10000;
  final product = db.select(
    'SELECT stock_qty, stock_value FROM products WHERE id = ?',
    ['p1'],
  ).first;
  db.execute(
    'INSERT INTO transactions (id, invoice_number, warehouse_id, customer_id, '
    'staff_id, status, payment_method, total_amount, paid_amount, '
    'change_amount, approved_by, voided_at, void_reason, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      transactionId,
      invoiceNumber,
      'w1',
      null,
      's2',
      'completed',
      'cash',
      total,
      total,
      0,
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
    [
      'ti-$transactionId',
      transactionId,
      'p1',
      'u1',
      qty,
      1,
      qty,
      unitPrice,
      total,
      applied,
      t,
    ],
  );
  db.execute(
    'INSERT INTO stock_movements (id, product_id, warehouse_id, '
    'movement_type, qty_delta, value_delta, ref_type, ref_id, created_by, '
    'created_at, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      'mv-$transactionId',
      'p1',
      'w1',
      'sale',
      -qty,
      -applied,
      'transaction',
      transactionId,
      's2',
      t,
      '',
    ],
  );
  db.execute(
    'UPDATE products SET stock_qty = ?, stock_value = ? WHERE id = ?',
    [
      (product['stock_qty'] as int) - qty,
      (product['stock_value'] as int) - applied,
      'p1',
    ],
  );
  db.execute(
    'INSERT INTO audit_log (id, event_type, entity_type, entity_id, actor_id, '
    'approved_by, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      'al-$transactionId',
      'sale',
      'transaction',
      transactionId,
      's2',
      null,
      '{}',
      t,
    ],
  );
}

/// Merusak cache stok agar audit backup gagal.
void corruptStockCache(Database db) {
  db.execute("UPDATE products SET stock_qty = stock_qty + 1 WHERE id = 'p1'");
}

/// Membaca keadaan logis DB untuk asersi "tidak berubah".
Future<Map<String, Object?>> logicalState(String dbPath, String dekHex) async {
  final db = openDb(dbPath, dekHex: dekHex);
  try {
    return <String, Object?>{
      for (final table in backupTables)
        table: [
          for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
            {for (final key in row.keys) key: row[key]},
        ],
      'user_version': readUserVersion(db),
      'transaction_count': countTransactionRows(db),
      'integrity': integrityCheckResults(db),
      'foreign_keys': [
        for (final violation in foreignKeyViolations(db)) violation.toString(),
      ],
    };
  } finally {
    db.close();
  }
}

/// Membaca string `auth_meta.json`.
Future<String> readAuthMetaString(String path) => File(path).readAsString();

/// True bila [haystack] memuat urutan byte [needle].
bool containsBytes(List<int> haystack, List<int> needle) {
  if (needle.isEmpty) return true;
  if (needle.length > haystack.length) return false;
  for (var index = 0; index <= haystack.length - needle.length; index++) {
    var matches = true;
    for (var offset = 0; offset < needle.length; offset++) {
      if (haystack[index + offset] != needle[offset]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }
  return false;
}

/// True bila direktori [root] masih memuat file sementara backup.
bool hasBackupTempFiles(Directory root) {
  for (final entity in root.listSync(recursive: true)) {
    final name = entity.uri.pathSegments.last;
    if (name.contains('posarus_backup_') || name.contains('.restore-new-')) {
      return true;
    }
    if (name.contains('.tmp-') || name.contains('.restore-old-')) {
      return true;
    }
  }
  return false;
}

/// Memeriksa apakah ada file backup otomatis DB lama.
bool hasAutoBackupFile(Directory root) {
  for (final entity in root.listSync()) {
    if (entity.uri.pathSegments.last.contains('.pre-restore-')) {
      return true;
    }
  }
  return false;
}

/// Membangun ulang paket dengan manifest/snapshot yang dimodifikasi.
Future<void> writeRebuiltPackage({
  required String path,
  required BackupPackageContents contents,
  required BackupManifest manifest,
  Uint8List? snapshotBytes,
}) async {
  final bytes = await const BackupPackageCodec().encode(
    dek: contents.dek,
    authMeta: contents.header.authMeta,
    manifest: manifest,
    snapshotBytes: snapshotBytes ?? contents.snapshotBytes,
  );
  await File(path).writeAsBytes(bytes, flush: true);
}

/// Membalik satu byte di data page snapshot (bukan header halaman 1).
Uint8List corruptSnapshotData(Uint8List snapshot) {
  final copy = Uint8List.fromList(snapshot);
  final offset = copy.length > 64 ? copy.length ~/ 2 : copy.length - 1;
  copy[offset] = copy[offset] ^ 0xFF;
  return copy;
}

/// Menulis byte paket ke path.
Future<void> writePackageBytes(String path, List<int> bytes) =>
    File(path).writeAsBytes(bytes, flush: true);

/// Byte ASCII/UTF-8 dari teks.
List<int> textBytes(String text) => utf8.encode(text);
