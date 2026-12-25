/// Tes integrasi end-to-end satu perangkat.
///
/// Mengotomasi bagian Acceptance A+B yang dapat dijalankan di VM Dart/SQLCipher
/// tanpa mengubah `docs/acceptance_tests.md`:
///
/// - setup toko + recovery key,
/// - produk baru + stok awal atomik (satu transaksi, cache = buku besar),
/// - restok,
/// - penjualan kasir multi-satuan + idempotensi double-submit (AT-01),
/// - void lewat PIN admin (PIN salah ditolak) (AT-03/AT-05),
/// - batas hari WIB vs UTC pada laporan,
/// - backup `.enc`, perubahan data pasca-backup, lalu restore (AT-04),
/// - login ulang + verifikasi seluruh data kembali ke titik backup,
///   `PRAGMA cipher_version` aktif, `integrity_check`, dan `foreign_key_check`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/db/db_audit.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/backup/backup_io.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/reports_service.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:sqlite3/sqlite3.dart';

/// Jam UTC yang bisa dimajukan agar batas hari WIB dapat diuji.
final class _MutableClock extends Clock {
  _MutableClock(DateTime start) : _current = start.toUtc();

  DateTime _current;

  void setUtc(DateTime value) {
    _current = value.toUtc();
  }

  @override
  DateTime nowUtc() => _current;
}

/// Folder data sementara.
Directory _createDirectory(String prefix) =>
    Directory.systemTemp.createTempSync('${prefix}_');

/// Menghapus folder data dengan beberapa percobaan (Windows kadang menahan WAL).
void _deleteDirectory(Directory directory) {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (!directory.existsSync()) {
      return;
    }
    try {
      directory.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) {
        return;
      }
      sleep(const Duration(milliseconds: 20));
    }
  }
}

/// Jumlah baris dari query `SELECT COUNT(*) AS total ...`.
int _count(Database db, String sql, [List<Object?> arguments = const []]) =>
    db.select(sql, arguments).first['total'] as int;

/// Keadaan logis kanonik tabel inti untuk membandingkan sebelum/sesudah restore.
Map<String, Object?> _coreState(Database db) {
  List<Map<String, Object?>> rows(
    String sql, [
    List<Object?> arguments = const [],
  ]) => [
    for (final row in db.select(sql, arguments))
      {for (final key in row.keys) key: row[key]},
  ];

  final ledger = db
      .select(
        'SELECT COALESCE(SUM(qty_delta), 0) AS qty, '
        'COALESCE(SUM(value_delta), 0) AS value FROM stock_movements',
      )
      .first;

  return <String, Object?>{
    'products': rows(
      'SELECT id, name, category, is_active, cost_known, last_cost, '
      'stock_qty, stock_value FROM products ORDER BY id',
    ),
    'product_units': rows(
      'SELECT id, product_id, name, barcode, conversion_factor, '
      'is_base_unit, sell_price FROM product_units ORDER BY id',
    ),
    'transactions': rows(
      'SELECT id, invoice_number, status, approved_by, void_reason, '
      'total_amount, paid_amount, change_amount FROM transactions ORDER BY id',
    ),
    'transaction_items': rows(
      'SELECT id, transaction_id, product_id, product_unit_id, qty, '
      'conversion_factor, qty_base, unit_price, line_total, value_applied '
      'FROM transaction_items ORDER BY id',
    ),
    'movements': rows(
      'SELECT id, product_id, warehouse_id, movement_type, qty_delta, '
      'value_delta, ref_type, ref_id FROM stock_movements ORDER BY id',
    ),
    'audit': rows(
      'SELECT id, event_type, entity_type, entity_id, actor_id, approved_by '
      'FROM audit_log ORDER BY id',
    ),
    'settings': rows(
      'SELECT "key", value FROM settings '
      'WHERE "key" IN (?, ?, ?, ?) ORDER BY "key"',
      const ['store_name', 'store_timezone', 'store_phone', 'receipt_footer'],
    ),
    'ledger_sum': <String, Object?>{
      'qty': ledger['qty'],
      'value': ledger['value'],
    },
  };
}

void main() {
  const password = 'password-integrasi-123';
  const adminPin = '4321';
  const storeName = 'Warung Integrasi';

  late Directory directory;
  late AppDataPaths paths;
  late _MutableClock clock;
  late SetupResult setup;
  late ProductService products;
  late PosService pos;
  late StockService stock;
  late ReportsService reports;
  late StoreSettingsService settings;
  late StoreBackupService backups;
  AppSession? reopened;

  setUp(() async {
    directory = _createDirectory('posarus_integration');
    paths = AppDataPaths(directory: directory);
    clock = _MutableClock(DateTime.utc(2026, 12, 20, 16, 59));
    setup = await const AppBootstrap().createStore(
      paths: paths,
      request: const SetupRequest(
        storeName: storeName,
        storeTimezone: '+07:00',
        adminPassword: password,
        adminPin: adminPin,
        kdfIterations: 20,
      ),
    );
    products = ProductService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    pos = PosService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    stock = StockService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    reports = ReportsService(session: setup.session, clock: clock);
    settings = StoreSettingsService(clock: clock);
    backups = StoreBackupService(
      settings: settings,
      clock: clock,
      appVersion: '0.9.0-test',
    );
    reopened = null;
  });

  tearDown(() {
    if (reopened?.isOpen ?? false) {
      reopened!.lock();
    }
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    _deleteDirectory(directory);
  });

  test(
    'setup -> produk/stok -> jual/void -> laporan WIB -> backup -> restore',
    () async {
      expect(setup.storeName, storeName);
      expect(setup.recoveryKey, isNotEmpty);
      expect(setup.storeTimezone, '+07:00');
      final db = setup.session.database;

      // 1. Produk baru + stok awal atomik (cache harus sama dengan buku besar).
      final product = products.createProduct(
        const CreateProductRequest(
          name: 'Kopi Arabika',
          category: 'Minuman',
          units: [
            ProductUnitInput(
              name: 'pcs',
              barcode: '8991000000001',
              conversionFactor: 1,
              isBaseUnit: true,
              sellPrice: 5000,
            ),
            ProductUnitInput(
              name: 'dus',
              barcode: '8991000000002',
              conversionFactor: 12,
              isBaseUnit: false,
              sellPrice: 55000,
            ),
          ],
          openingQty: 24,
          openingTotalValue: 96000,
        ),
      );
      final baseUnit = product.baseUnit!;
      final dusUnit = product.units.firstWhere(
        (unit) => unit.conversionFactor == 12,
      );
      expect(product.stockQty, 24);
      expect(product.stockValue, 96000);
      expect(product.units, hasLength(2));
      expect(product.canDeletePermanently, isFalse);
      expect(auditStockCache(db), isEmpty);
      expect(isStockCacheConsistent(db), isTrue);

      // 2. Restok 2 dus (24 pcs) dengan total 100.000 rupiah, plus retry idempoten.
      final purchaseRef = stock.newDraftId();
      final purchase = stock.purchase(
        purchaseRefId: purchaseRef,
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: dusUnit.id,
        warehouseId: setup.warehouseId,
        qty: 2,
        totalAmount: 100000,
      );
      expect(purchase.totalAmount, 100000);
      expect(purchase.valueAdded, 100000);
      expect(purchase.reusedExisting, isFalse);

      final purchaseReplay = stock.purchase(
        purchaseRefId: purchaseRef,
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: dusUnit.id,
        warehouseId: setup.warehouseId,
        qty: 2,
        totalAmount: 100000,
      );
      expect(purchaseReplay.reusedExisting, isTrue);
      expect(products.findProduct(product.id)!.stockQty, 48);
      expect(products.findProduct(product.id)!.stockValue, 196000);
      expect(products.findProduct(product.id)!.lastCost, 4167);

      // 3. Penjualan multi-satuan: 1 dus + 3 pcs = 15 pcs dasar.
      final saleAId = pos.newDraftId();
      final saleA = pos.checkout(
        transactionId: saleAId,
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: dusUnit.id,
            qty: 1,
            unitPrice: 55000,
          ),
          PosCheckoutLine(
            productId: product.id,
            productUnitId: baseUnit.id,
            qty: 3,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 100000,
      );
      expect(saleA.totalAmount, 70000);
      expect(saleA.paidAmount, 100000);
      expect(saleA.changeAmount, 30000);
      expect(saleA.reusedExisting, isFalse);
      // 16:59Z masih 20 Des 2026 di WIB.
      expect(saleA.invoiceNumber, contains('-261220-'));
      expect(products.findProduct(product.id)!.stockQty, 33);
      expect(products.findProduct(product.id)!.stockValue, 134750);
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transactions'), 1);
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transaction_items'), 2);
      expect(
        _count(
          db,
          'SELECT COUNT(*) AS total FROM stock_movements WHERE ref_id = ?',
          [saleAId],
        ),
        2,
      );

      // 4. Double-submit payload identik tidak menambah baris/mutasi (AT-01).
      final replayA = pos.checkout(
        transactionId: saleAId,
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: dusUnit.id,
            qty: 1,
            unitPrice: 55000,
          ),
          PosCheckoutLine(
            productId: product.id,
            productUnitId: baseUnit.id,
            qty: 3,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 100000,
      );
      expect(replayA.reusedExisting, isTrue);
      expect(replayA.invoiceNumber, saleA.invoiceNumber);
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transactions'), 1);
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transaction_items'), 2);
      expect(
        _count(
          db,
          'SELECT COUNT(*) AS total FROM stock_movements WHERE ref_id = ?',
          [saleAId],
        ),
        2,
      );
      expect(products.findProduct(product.id)!.stockQty, 33);

      // 5. Payload berbeda dengan id sama wajib konflik tanpa perubahan data.
      expect(
        () => pos.checkout(
          transactionId: saleAId,
          lines: [
            PosCheckoutLine(
              productId: product.id,
              productUnitId: baseUnit.id,
              qty: 1,
              unitPrice: 5000,
            ),
          ],
          paidAmount: 5000,
        ),
        throwsA(isA<IdempotencyConflictException>()),
      );
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transactions'), 1);
      expect(
        _count(
          db,
          'SELECT COUNT(*) AS total FROM stock_movements WHERE ref_id = ?',
          [saleAId],
        ),
        2,
      );
      expect(products.findProduct(product.id)!.stockQty, 33);

      // 6. Laporan memakai batas hari zona toko (WIB), bukan UTC mentah.
      final day20 = reports.summaryForDay(DateTime(2026, 12, 20));
      expect(day20.transactionCount, 1);
      expect(day20.revenue, 70000);
      expect(day20.cost, 61250);
      expect(day20.grossProfit, 8750);
      expect(day20.unknownCostItemCount, 0);
      expect(reports.summaryForDay(DateTime(2026, 12, 21)).transactionCount, 0);

      // 7. Void wajib lewat PIN admin: PIN salah ditolak, PIN benar lolos.
      final rejectedPin = await pos.verifyAdminPin('9999');
      expect(rejectedPin.isVerified, isFalse);
      expect(rejectedPin.failedAttempts, 1);
      expect(
        db.select('SELECT status FROM transactions WHERE id = ?', [
          saleAId,
        ]).first['status'],
        'completed',
      );

      final approvedPin = await pos.verifyAdminPin(adminPin);
      expect(approvedPin.isVerified, isTrue);
      expect(approvedPin.failedAttempts, 0);

      final voided = pos.voidTransaction(
        transactionId: saleAId,
        reason: 'Salah input kasir',
      );
      expect(voided.mirroredQty, 15);
      expect(voided.mirroredValue, 61250);
      expect(products.findProduct(product.id)!.stockQty, 48);
      expect(products.findProduct(product.id)!.stockValue, 196000);
      expect(isStockCacheConsistent(db), isTrue);

      final voidRow = db.select(
        'SELECT status, approved_by, voided_at, void_reason '
        'FROM transactions WHERE id = ?',
        [saleAId],
      ).first;
      expect(voidRow['status'], 'voided');
      expect(voidRow['approved_by'], setup.adminStaffId);
      expect(voidRow['voided_at'], isNotNull);
      expect(voidRow['void_reason'], 'Salah input kasir');
      expect(
        db.select(
          "SELECT approved_by FROM audit_log WHERE event_type = 'void_sale' "
          'AND entity_id = ?',
          [saleAId],
        ).single['approved_by'],
        setup.adminStaffId,
      );
      expect(
        () => pos.voidTransaction(transactionId: saleAId, reason: 'Void ulang'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(reports.summaryForDay(DateTime(2026, 12, 20)).transactionCount, 0);

      // 8. Penjualan 17:01Z sudah masuk 21 Des 2026 di WIB.
      clock.setUtc(DateTime.utc(2026, 12, 20, 17, 1));
      final saleB = pos.checkout(
        transactionId: pos.newDraftId(),
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: baseUnit.id,
            qty: 1,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 5000,
      );
      expect(saleB.invoiceNumber, contains('-261221-'));
      expect(products.findProduct(product.id)!.stockQty, 47);
      expect(products.findProduct(product.id)!.stockValue, 191917);
      final day21 = reports.summaryForDay(DateTime(2026, 12, 21));
      expect(day21.transactionCount, 1);
      expect(day21.revenue, 5000);
      expect(day21.cost, 4083);
      expect(reports.summaryForDay(DateTime(2026, 12, 20)).transactionCount, 0);

      // 9. Hapus permanen produk berriwayat wajib ditolak.
      expect(
        () => products.deleteProduct(product.id),
        throwsA(isA<ProductInUseException>()),
      );
      expect(_count(db, 'SELECT COUNT(*) AS total FROM products'), 1);

      // 10. Backup `.enc` pada titik data ini.
      final backupState = _coreState(db);
      final backup = await backups.createBackup(
        session: setup.session,
        paths: paths,
      );
      expect(backup.file.name, startsWith(kRegularBackupPrefix));
      expect(backup.file.name, endsWith(kBackupFileExtension));
      expect(backup.updatedLastBackup, isTrue);
      expect(backup.result.manifest.transactionCount, 2);
      expect(backup.result.manifest.cipherVersion, isNotEmpty);
      expect(backup.result.manifest.cipherVersion, readCipherVersion(db));
      expect(File(backup.file.path).existsSync(), isTrue);
      expect(
        (await settings.readProfile(
          session: setup.session,
          paths: paths,
        )).lastBackupFile,
        backup.file.name,
      );

      // 11. Ubah data setelah backup: restok, jual baru, nonaktifkan produk,
      //     dan ganti profil toko.
      clock.setUtc(DateTime.utc(2026, 12, 20, 18));
      stock.purchase(
        purchaseRefId: stock.newDraftId(),
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: baseUnit.id,
        warehouseId: setup.warehouseId,
        qty: 5,
        totalAmount: 15000,
      );
      final saleC = pos.checkout(
        transactionId: pos.newDraftId(),
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: baseUnit.id,
            qty: 2,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 10000,
      );
      products.setProductActive(product.id, false);
      await settings.updateStoreProfile(
        session: setup.session,
        paths: paths,
        storeName: 'Warung Berubah',
        storeTimezone: '+08:00',
      );
      expect(setup.session.storeName, 'Warung Berubah');
      expect(setup.session.storeTimezone, '+08:00');
      expect(products.findProduct(product.id)!.isActive, isFalse);
      expect(products.findProduct(product.id)!.stockQty, 50);
      final mutatedState = _coreState(db);
      expect(mutatedState, isNot(equals(backupState)));
      expect(_count(db, 'SELECT COUNT(*) AS total FROM transactions'), 3);

      // 12. Input restore negatif: password salah dan paket rusak tidak boleh
      //     menyentuh DB aktif atau menutup sesi (AT-04).
      await expectLater(
        backups.prepareRestore(
          packagePath: backup.file.path,
          adminPassword: 'password-salah-999',
          paths: paths,
        ),
        throwsA(
          isA<StoreBackupException>().having(
            (error) => error.code,
            'code',
            DiagnosticErrorCode.authFailed,
          ),
        ),
      );
      expect(setup.session.isOpen, isTrue);
      expect(_coreState(db), mutatedState);

      final corruptPath =
          '${paths.backupDirectory.path}${Platform.pathSeparator}rusak.enc';
      final corruptBytes = File(backup.file.path).readAsBytesSync();
      corruptBytes[corruptBytes.length - 1] ^= 0xFF;
      File(corruptPath).writeAsBytesSync(corruptBytes, flush: true);
      await expectLater(
        backups.prepareRestore(
          packagePath: corruptPath,
          adminPassword: password,
          paths: paths,
        ),
        throwsA(
          isA<StoreBackupException>().having(
            (error) => error.code,
            'code',
            anyOf(
              DiagnosticErrorCode.authFailed,
              DiagnosticErrorCode.formatInvalid,
            ),
          ),
        ),
      );
      expect(setup.session.isOpen, isTrue);
      expect(_coreState(db), mutatedState);

      // 13. Restore valid: sesi ditutup, cadangan pengaman dibuat, lalu data
      //     kembali ke titik backup.
      final preparation = await backups.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: password,
      );
      expect(preparation.manifest.transactionCount, 2);
      expect(preparation.isDisposed, isFalse);
      final outcome = await backups.executeRestore(
        session: setup.session,
        paths: paths,
        preparation: preparation,
      );
      expect(setup.session.isOpen, isFalse);
      expect(preparation.isDisposed, isTrue);
      expect(outcome.safetyBackupPath, isNotNull);
      expect(File(outcome.safetyBackupPath!).existsSync(), isTrue);
      expect(
        File(outcome.safetyBackupPath!).uri.pathSegments.last,
        startsWith(kPreRestorePrefix),
      );

      // 14. Login ulang dan verifikasi seluruh data kembali ke titik backup.
      reopened = await const AppBootstrap().unlockWithPassword(
        paths: paths,
        password: password,
      );
      final restoredDb = reopened!.database;
      expect(reopened!.storeName, storeName);
      expect(reopened!.storeTimezone, '+07:00');
      expect(readCipherVersion(restoredDb), isNotEmpty);
      expect(
        readCipherVersion(restoredDb),
        backup.result.manifest.cipherVersion,
      );
      expect(isIntegrityCheckOk(restoredDb), isTrue);
      expect(foreignKeyViolations(restoredDb), isEmpty);
      expect(auditStockCache(restoredDb), isEmpty);
      expect(isStockCacheConsistent(restoredDb), isTrue);
      expect(_coreState(restoredDb), backupState);
      expect(
        _count(restoredDb, 'SELECT COUNT(*) AS total FROM transactions'),
        2,
      );
      expect(
        _count(
          restoredDb,
          'SELECT COUNT(*) AS total FROM transactions WHERE id = ?',
          [saleC.transactionId],
        ),
        0,
      );
      expect(
        _count(
          restoredDb,
          'SELECT COUNT(*) AS total FROM transactions WHERE id = ?',
          [saleAId],
        ),
        1,
      );
      final restoredProduct = restoredDb.select(
        'SELECT stock_qty, stock_value, is_active FROM products '
        'WHERE id = ?',
        [product.id],
      ).first;
      expect(restoredProduct['stock_qty'], 47);
      expect(restoredProduct['stock_value'], 191917);
      expect(restoredProduct['is_active'], 1);

      final restoredReports = ReportsService(session: reopened!, clock: clock);
      expect(
        restoredReports.summaryForDay(DateTime(2026, 12, 21)).transactionCount,
        1,
      );
      expect(
        restoredReports.summaryForDay(DateTime(2026, 12, 20)).transactionCount,
        0,
      );

      // 15. Cadangan pengaman pra-restore bisa dibuka dengan kunci lama dan
      //     memuat data pasca-backup (AT-04).
      final safetyPreparation = await backups.prepareRestore(
        packagePath: outcome.safetyBackupPath!,
        adminPassword: password,
      );
      expect(safetyPreparation.manifest.transactionCount, 3);
      safetyPreparation.dispose();

      // 16. Log diagnostik hanya memakai allowlist dan tidak memuat rahasia.
      final log = await DiagnosticLogService(directory: paths.directory).read();
      final events = log.entries.map((entry) => entry.eventCode).toList();
      expect(events, containsAll(<String>['backup_ok', 'restore_ok']));
      final encoded = jsonEncode([
        for (final entry in log.entries) entry.toJson(),
      ]);
      expect(encoded, isNot(contains(password)));
      expect(encoded, isNot(contains('Warung Berubah')));
    },
  );
}
