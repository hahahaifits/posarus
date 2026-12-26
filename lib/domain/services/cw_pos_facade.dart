/// Facade layar POS/katalog aplikasi `C&W`.
///
/// `lib/features/` hanya boleh memakai `lib/domain/services/`, jadi layar
/// kasir/Gudang `C&W` memakai kelas di berkas ini: katalog temp baca-saja,
/// antrean penjualan lokal, serta pemanggilan `postCwSale`/`postCwPurchase`/
/// `postCwVoidSale` tanpa menyentuh `Database`/`lib/domain/sync/` langsung.
///
/// Tidak ada harga pokok/modal di sini: berkas kasir memang tidak pernah
/// memuatnya (`rules.md` §20.1, §20.8).
library;

import '../../core/db/temp/temp_database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import '../sync/cw_pairing.dart';
import 'costing.dart';
import 'cw_local_staff_service.dart';
import 'cw_pos_service.dart';
import 'cw_temp_db_service.dart';
import 'domain_errors.dart';
import 'post_purchase.dart' show kLegacySupplierName;
import 'receipt_template.dart';
import 'store_settings_service.dart';

/// Kesalahan layar POS/katalog `C&W` dengan pesan aman ditampilkan.
class CwPosFacadeException implements Exception {
  const CwPosFacadeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Satu satuan katalog temp (harga jual saja, tanpa modal).
final class CwCatalogUnit {
  const CwCatalogUnit({
    required this.id,
    required this.productId,
    required this.name,
    required this.conversionFactor,
    required this.isBaseUnit,
    required this.sellPrice,
    this.barcode,
  });

  final String id;
  final String productId;
  final String name;
  final String? barcode;
  final int conversionFactor;
  final bool isBaseUnit;
  final int sellPrice;
}

/// Satu produk katalog temp beserta satuannya.
final class CwCatalogProduct {
  const CwCatalogProduct({
    required this.id,
    required this.name,
    required this.status,
    required this.isActive,
    required this.qtySnapshot,
    required this.units,
    this.sku,
    this.category,
  });

  final String id;
  final String name;
  final String? sku;
  final String? category;
  final String status;
  final bool isActive;
  final int qtySnapshot;
  final List<CwCatalogUnit> units;

  /// Hanya barang resmi dan aktif yang boleh dijual/dibeli.
  bool get isSynced => status == 'synced' && isActive;

  /// Satuan dasar, atau satuan pertama bila data lama tidak punya basis.
  CwCatalogUnit? get baseUnit {
    for (final unit in units) {
      if (unit.isBaseUnit) return unit;
    }
    return units.isEmpty ? null : units.first;
  }
}

/// Satu baris penjualan lokal (header `pending_events`).
/// Satu baris penjualan lokal (untuk rincian riwayat).
final class CwLocalSaleLine {
  const CwLocalSaleLine({
    required this.lineNo,
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });

  final int lineNo;
  final String productName;
  final String unitName;
  final int qty;
  final int unitPrice;
  final int lineTotal;
}

/// Satu penjualan lokal (peristiwa `sale`) beserta barisnya.
final class CwLocalSale {
  const CwLocalSale({
    required this.eventId,
    required this.invoiceNumber,
    required this.createdAt,
    required this.businessDate,
    required this.paymentMethod,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.voided,
    this.lines = const <CwLocalSaleLine>[],
  });

  final String eventId;
  final String invoiceNumber;
  final String createdAt;
  final String businessDate;
  final String paymentMethod;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final bool voided;
  final List<CwLocalSaleLine> lines;
}

/// Hasil satu penjualan lokal untuk dialog struk.
final class CwSaleOutcome {
  const CwSaleOutcome({
    required this.eventId,
    required this.invoiceNumber,
    required this.totalAmount,
    required this.changeAmount,
  });

  final String eventId;
  final String invoiceNumber;
  final int totalAmount;
  final int changeAmount;
}

/// Hasil void penjualan lokal.
final class CwVoidOutcome {
  const CwVoidOutcome({required this.eventId});

  final String eventId;
}

/// Hasil satu stok masuk Gudang.
final class CwPurchaseOutcome {
  const CwPurchaseOutcome({required this.eventId});

  final String eventId;
}

/// Satu baris draft batch stok masuk dari layar Gudang.
final class CwBatchPurchaseLine {
  const CwBatchPurchaseLine({
    required this.qty,
    required this.unitPrice,
    required this.conversionFactor,
    this.productId,
    this.unitId,
    this.tempProductId,
    this.tempUnitId,
    this.unitName,
    this.note,
  });

  final int qty;
  final int unitPrice;
  final int conversionFactor;
  final String? productId;
  final String? unitId;
  final String? tempProductId;
  final String? tempUnitId;
  final String? unitName;
  final String? note;
}

/// Satu baris batch pembelian yang sudah tercatat di antrean temp.
final class CwPurchaseBatchLine {
  const CwPurchaseBatchLine({
    required this.lineNo,
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
    this.note,
  });

  final int lineNo;
  final String productName;
  final String unitName;
  final int qty;
  final int unitPrice;
  final int lineTotal;
  final String? note;
}

/// Satu batch pembelian (satu peristiwa `purchase`) beserta barisnya.
final class CwPurchaseBatch {
  const CwPurchaseBatch({
    required this.eventId,
    required this.supplierName,
    required this.businessDate,
    required this.createdAt,
    required this.totalBayar,
    required this.lines,
    this.note,
  });

  final String eventId;
  final String supplierName;
  final String businessDate;
  final String createdAt;
  final int totalBayar;
  final List<CwPurchaseBatchLine> lines;
  final String? note;
}

/// Satu baris keranjang kasir.
final class CwCartLine {
  const CwCartLine({
    required this.productId,
    required this.unitId,
    required this.qty,
  });

  final String productId;
  final String unitId;
  final int qty;
}

/// Identitas perangkat hasil pairing yang dipakai amplop `PSREV01`.
final class CwSaleIdentity {
  const CwSaleIdentity({
    required this.deviceId,
    required this.deviceCode,
    required this.warehouseId,
  });

  final String deviceId;
  final String deviceCode;
  final String warehouseId;
}

/// Hasil pencarian barcode: barang beserta satuan yang cocok persis.
final class CwBarcodeMatch {
  const CwBarcodeMatch({required this.product, required this.unit});

  final CwCatalogProduct product;
  final CwCatalogUnit unit;
}

/// Layanan baca/tulis POS dan katalog berkas temp aktif.
class CwPosFacade {
  CwPosFacade({
    required this.temp,
    this.clock,
    this.ids,
    this.staffService = const CwLocalStaffService(),
  });

  /// Berkas temp aktif (kasir atau Gudang).
  final CwTempDb temp;

  /// Jam tetap untuk tes; baku jam sekarang.
  final Clock? clock;

  /// Generator ID tetap untuk tes.
  final UuidV7Generator? ids;

  /// Layanan staf lokal (peran berkas, sesi).
  final CwLocalStaffService staffService;

  /// Peran berkas temp aktif.
  String role() {
    try {
      return staffService.requireAllowedRole(temp.database);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  /// Identitas perangkat; wajib sudah dipasangkan sebelum transaksi.
  CwSaleIdentity identity() {
    final deviceId = readTemporarySetting(temp.database, kCwDeviceIdSetting);
    final warehouseId = readTemporarySetting(temp.database, 'warehouse_id');
    final deviceCode = readTemporarySetting(temp.database, 'device_code');
    if (deviceId == null ||
        deviceId.isEmpty ||
        warehouseId == null ||
        warehouseId.isEmpty) {
      throw const CwPosFacadeException(
        'Perangkat belum dipasangkan. Impor undangan dari O&A dulu.',
      );
    }
    return CwSaleIdentity(
      deviceId: deviceId,
      deviceCode: deviceCode ?? '-',
      warehouseId: warehouseId,
    );
  }

  /// Nama toko dari paket katalog `O&A`; kosong bila paket belum pernah masuk.
  String get storeName =>
      (readTemporarySetting(temp.database, kSettingStoreName) ?? '').trim();

  /// Identitas kontak + catatan kaki toko untuk struk `C&W`.
  StoreReceiptIdentity get receiptIdentity => StoreReceiptIdentity(
    address: readTemporarySetting(temp.database, kSettingStoreAddress) ?? '',
    phone: readTemporarySetting(temp.database, kSettingStorePhone) ?? '',
    email: readTemporarySetting(temp.database, kSettingStoreEmail) ?? '',
    link: readTemporarySetting(temp.database, kSettingStoreLink) ?? '',
    footer: readTemporarySetting(temp.database, kSettingReceiptFooter) ?? '',
  );

  /// Tampilan struk mengikuti pengaturan `O&A` yang ikut di paket katalog.
  ReceiptTemplate get receiptTemplate => ReceiptTemplate.fromValues(
    accentColor: readTemporarySetting(temp.database, kSettingReceiptAccent),
    title: readTemporarySetting(temp.database, kSettingReceiptTitle),
    headerFields: readTemporarySetting(
      temp.database,
      kSettingReceiptHeaderFields,
    ),
    metaOrder: readTemporarySetting(temp.database, kSettingReceiptMetaOrder),
    footerFields: readTemporarySetting(
      temp.database,
      kSettingReceiptFooterFields,
    ),
  );

  /// Tanggal kerja lokal toko saat ini (`YYYY-MM-DD`).
  String businessDateNow() {
    final timezone = resolveCwStoreTimezone(temp.database);
    final StoreOffset offset;
    try {
      offset = StoreOffset.parse(timezone);
    } on ArgumentError {
      throw const CwPosFacadeException('Zona waktu toko tidak dikenal.');
    }
    final now = (clock ?? Clock()).nowUtc();
    final local = offset.toStoreTime(now);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year.toString().padLeft(4, '0')}-'
        '${two(local.month)}-${two(local.day)}';
  }

  /// Katalog temp, opsional disaring kata kunci nama/SKU/satuan/barcode.
  ///
  /// [sellableOnly] membatasi ke barang resmi + aktif (layar kasir).
  List<CwCatalogProduct> catalog({
    String? query,
    bool sellableOnly = false,
  }) {
    final rows = temp.database.select(
      'SELECT p.id AS product_id, p.name AS product_name, p.sku, p.category, '
      'p.status, p.is_active, p.qty_snapshot, i.id AS unit_id, '
      'i.name AS unit_name, i.barcode, i.conversion_factor, i.is_base_unit, '
      'i.sell_price '
      'FROM catalog_products p '
      'LEFT JOIN catalog_items i ON i.product_id = p.id '
      'ORDER BY p.name COLLATE NOCASE, i.is_base_unit DESC, '
      'i.conversion_factor, i.name COLLATE NOCASE',
    );
    final products = <String, _MutableProduct>{};
    for (final row in rows) {
      final productId = row['product_id'] as String;
      final product = products.putIfAbsent(
        productId,
        () => _MutableProduct(
          id: productId,
          name: row['product_name'] as String,
          sku: row['sku'] as String?,
          category: row['category'] as String?,
          status: row['status'] as String,
          isActive: (row['is_active'] as int) == 1,
          qtySnapshot: row['qty_snapshot'] as int,
        ),
      );
      final unitId = row['unit_id'] as String?;
      if (unitId == null) continue;
      product.units.add(
        CwCatalogUnit(
          id: unitId,
          productId: productId,
          name: row['unit_name'] as String,
          barcode: row['barcode'] as String?,
          conversionFactor: row['conversion_factor'] as int,
          isBaseUnit: (row['is_base_unit'] as int) == 1,
          sellPrice: row['sell_price'] as int,
        ),
      );
    }

    final keyword = (query ?? '').trim().toLowerCase();
    final result = <CwCatalogProduct>[];
    for (final product in products.values) {
      final view = product.toView();
      if (sellableOnly && !view.isSynced) continue;
      if (keyword.isNotEmpty && !_matches(view, keyword)) continue;
      result.add(view);
    }
    return result;
  }

  /// Mencari barang + satuan yang barcode-nya **sama persis** dengan [barcode].
  ///
  /// [sellableOnly] `true` untuk layar kasir (hanya barang resmi + aktif),
  /// `false` untuk Gudang yang juga boleh mencatat stok barang usulan.
  CwBarcodeMatch? findByBarcode(
    String barcode, {
    bool sellableOnly = true,
  }) {
    final code = barcode.trim();
    if (code.isEmpty) return null;
    final rows = temp.database.select(
      'SELECT i.id AS unit_id, i.product_id FROM catalog_items i '
      'JOIN catalog_products p ON p.id = i.product_id '
      'WHERE i.barcode = ? ORDER BY i.is_base_unit DESC LIMIT 1',
      [code],
    );
    if (rows.isEmpty) return null;
    final unitId = rows.first['unit_id'] as String;
    final productId = rows.first['product_id'] as String;
    for (final product in catalog(sellableOnly: sellableOnly)) {
      if (product.id != productId) continue;
      for (final unit in product.units) {
        if (unit.id == unitId) {
          return CwBarcodeMatch(product: product, unit: unit);
        }
      }
    }
    return null;
  }

  /// Penjualan lokal satu hari kerja, terbaru lebih dulu, lengkap barisnya.
  List<CwLocalSale> salesForBusinessDate(String businessDate) {
    final rows = temp.database.select(
      'SELECT e.event_id, e.invoice_number, e.created_at, e.business_date, '
      'e.payment_method, e.total_amount, e.paid_amount, e.change_amount, '
      'EXISTS ('
      '  SELECT 1 FROM pending_events v '
      "  WHERE v.event_type = 'void_sale' AND v.void_ref_id = e.event_id"
      ') AS voided '
      'FROM pending_events e '
      "WHERE e.event_type = 'sale' AND e.business_date = ? "
      'ORDER BY e.created_at DESC, e.invoice_number DESC',
      [businessDate],
    );
    return [
      for (final row in rows)
        CwLocalSale(
          eventId: row['event_id'] as String,
          invoiceNumber: row['invoice_number'] as String,
          createdAt: row['created_at'] as String,
          businessDate: row['business_date'] as String,
          paymentMethod: row['payment_method'] as String,
          totalAmount: row['total_amount'] as int,
          paidAmount: row['paid_amount'] as int,
          changeAmount: row['change_amount'] as int,
          voided: (row['voided'] as int) == 1,
          lines: _eventLines(row['event_id'] as String),
        ),
    ];
  }

  /// Baris barang satu peristiwa temp (dipakai riwayat jual/beli).
  List<CwLocalSaleLine> _eventLines(String eventId) {
    final rows = temp.database.select(
      'SELECT l.line_no, l.unit_name, l.qty, l.unit_price, l.line_total, '
      "COALESCE(p.name, l.temp_product_id, l.product_id, '-') AS product_name "
      'FROM pending_event_lines l '
      'LEFT JOIN catalog_products p '
      'ON p.id = COALESCE(l.product_id, l.temp_product_id) '
      'WHERE l.event_id = ? ORDER BY l.line_no',
      [eventId],
    );
    return [
      for (final row in rows)
        CwLocalSaleLine(
          lineNo: row['line_no'] as int,
          productName: row['product_name'] as String,
          unitName: (row['unit_name'] as String?) ?? '',
          qty: row['qty'] as int,
          unitPrice: row['unit_price'] as int,
          lineTotal: row['line_total'] as int,
        ),
    ];
  }

  /// Jumlah peristiwa lokal yang belum dikirim ke `O&A`.
  int pendingEventCount() => temp.database
      .select('SELECT COUNT(*) AS total FROM pending_events')
      .single['total'] as int;

  /// Satu baris batch pembelian yang masih ada di antrean temp.
  ///
  /// Dipakai layar Gudang untuk menampilkan isi batch dan riwayat per batch
  /// sampai data dikirim/dipangkas.
  List<CwPurchaseBatch> purchaseBatches() {
    final headers = temp.database.select(
      'SELECT event_id, supplier_name, business_date, created_at, total_bayar, '
      'reason FROM pending_events '
      "WHERE event_type = 'purchase' ORDER BY created_at DESC, event_id DESC",
    );
    final batches = <CwPurchaseBatch>[];
    for (final header in headers) {
      final eventId = header['event_id'] as String;
      final lines = temp.database.select(
        'SELECT l.line_no, l.product_id, l.temp_product_id, l.unit_id, '
        'l.temp_unit_id, l.unit_name, l.qty, l.unit_price, l.line_total, '
        "l.note, COALESCE(p.name, l.temp_product_id, l.product_id, '-') "
        'AS product_name '
        'FROM pending_event_lines l '
        'LEFT JOIN catalog_products p '
        'ON p.id = COALESCE(l.product_id, l.temp_product_id) '
        'WHERE l.event_id = ? ORDER BY l.line_no',
        [eventId],
      );
      final rawSupplier = (header['supplier_name'] as String?)?.trim() ?? '';
      batches.add(
        CwPurchaseBatch(
          eventId: eventId,
          supplierName: rawSupplier.isEmpty ? kLegacySupplierName : rawSupplier,
          businessDate: header['business_date'] as String,
          createdAt: header['created_at'] as String,
          totalBayar: (header['total_bayar'] as int?) ?? 0,
          note: header['reason'] as String?,
          lines: [
            for (final line in lines)
              CwPurchaseBatchLine(
                lineNo: line['line_no'] as int,
                productName: line['product_name'] as String,
                unitName: (line['unit_name'] as String?) ?? '',
                qty: line['qty'] as int,
                unitPrice: line['unit_price'] as int,
                lineTotal: line['line_total'] as int,
                note: line['note'] as String?,
              ),
          ],
        ),
      );
    }
    return batches;
  }

  /// Nama pemasok yang pernah dipakai pada antrean batch yang belum dikirim.
  List<String> supplierNames() {
    final rows = temp.database.select(
      'SELECT DISTINCT supplier_name FROM pending_events '
      "WHERE event_type = 'purchase' AND supplier_name IS NOT NULL "
      'ORDER BY supplier_name COLLATE NOCASE',
    );
    return [
      for (final row in rows)
        if ((row['supplier_name'] as String).trim().isNotEmpty)
          (row['supplier_name'] as String).trim(),
    ];
  }

  /// Kategori produk katalog (termasuk usulan) untuk saran dropdown.
  List<String> categoryNames() {
    final rows = temp.database.select(
      "SELECT DISTINCT category FROM catalog_products "
      "WHERE category IS NOT NULL AND TRIM(category) <> '' "
      'ORDER BY category COLLATE NOCASE',
    );
    return [
      for (final row in rows) (row['category'] as String).trim(),
    ];
  }

  /// UUIDv7 baru untuk ID sementara barang/satuan usulan di layar Gudang.
  String newTempId() => (ids ?? UuidV7Generator(clock: clock ?? Clock())).nextId();

  /// Nomor urut invoice berikutnya tanpa menulis apa pun (pratinjau layar).
  String nextInvoicePreview() {
    final deviceCode = readTemporarySetting(temp.database, 'device_code');
    if (deviceCode == null || !RegExp(r'^[0-9A-Za-z]{4}$').hasMatch(deviceCode)) {
      throw const CwPosFacadeException(
        'Kode perangkat belum ada; pasangkan perangkat dulu.',
      );
    }
    final timezone = resolveCwStoreTimezone(temp.database);
    final offset = StoreOffset.parse(timezone);
    final raw = readTemporarySetting(temp.database, 'last_invoice_seq');
    final last = raw == null ? 0 : int.tryParse(raw) ?? 0;
    return formatInvoiceNumber(
      deviceCode: deviceCode,
      utc: (clock ?? Clock()).nowUtc(),
      storeOffset: offset,
      sequence: last + 1,
    );
  }

  /// Mencatat penjualan offline ke antrean berkas kasir.
  Future<CwSaleOutcome> sell({
    required String staffId,
    required String paymentMethod,
    required int paidAmount,
    required List<CwCartLine> lines,
  }) async {
    final device = identity();
    try {
      final result = await postCwSale(
        temp.database,
        CwSaleRequest(
          deviceId: device.deviceId,
          staffId: staffId,
          warehouseId: device.warehouseId,
          paymentMethod: paymentMethod,
          paidAmount: paidAmount,
          lines: [
            for (final line in lines)
              CwSaleLineInput(
                productId: line.productId,
                unitId: line.unitId,
                qty: line.qty,
              ),
          ],
        ),
        clock: clock,
        ids: ids,
        staffService: staffService,
      );
      return CwSaleOutcome(
        eventId: result.eventId,
        invoiceNumber: result.invoiceNumber,
        totalAmount: result.totalAmount,
        changeAmount: result.changeAmount,
      );
    } on DomainException catch (error) {
      throw CwPosFacadeException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  /// Mencatat void penjualan hari kerja yang sama (dua langkah).
  Future<CwVoidOutcome> voidSale({
    required String staffId,
    required String voidRefId,
    required String reason,
  }) async {
    final device = identity();
    try {
      final result = await postCwVoidSale(
        temp.database,
        CwVoidRequest(
          deviceId: device.deviceId,
          staffId: staffId,
          warehouseId: device.warehouseId,
          voidRefId: voidRefId,
          reason: reason,
        ),
        clock: clock,
        ids: ids,
        staffService: staffService,
      );
      return CwVoidOutcome(eventId: result.eventId);
    } on DomainException catch (error) {
      throw CwPosFacadeException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  /// Mencatat satu batch stok masuk (satu pemasok, banyak baris).
  ///
  /// Baris memakai [CwPurchaseLineInput] yang sama seperti [stockIn]; usulan
  /// barang baru ikut lewat [newProduct] dan hanya boleh satu per batch.
  Future<CwPurchaseOutcome> purchaseBatch({
    required String staffId,
    required String supplierName,
    required List<CwBatchPurchaseLine> lines,
    CwNewProductInput? newProduct,
    String? note,
  }) async {
    final device = identity();
    try {
      var totalBayar = 0;
      for (final line in lines) {
        totalBayar = addInt64(
          totalBayar,
          _lineTotal(line.qty, line.unitPrice),
        );
      }
      final result = await postCwPurchase(
        temp.database,
        CwPurchaseRequest(
          deviceId: device.deviceId,
          staffId: staffId,
          warehouseId: device.warehouseId,
          supplierName: supplierName,
          totalBayar: totalBayar,
          note: note,
          newProduct: newProduct,
          lines: [
            for (final line in lines)
              CwPurchaseLineInput(
                productId: line.productId,
                unitId: line.unitId,
                tempProductId: line.tempProductId,
                tempUnitId: line.tempUnitId,
                unitName: line.unitName,
                conversionFactor: line.conversionFactor,
                qty: line.qty,
                unitPrice: line.unitPrice,
                note: line.note,
              ),
          ],
        ),
        clock: clock,
        ids: ids,
        staffService: staffService,
      );
      return CwPurchaseOutcome(eventId: result.eventId);
    } on DomainException catch (error) {
      throw CwPosFacadeException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  /// Mencatat stok masuk salah satu barang resmi (berkas Gudang).
  Future<CwPurchaseOutcome> stockIn({
    required String staffId,
    required String supplierName,
    required String productId,
    required String unitId,
    required int conversionFactor,
    required int qty,
    required int unitPrice,
    String? note,
  }) async {
    final device = identity();
    try {
      final result = await postCwPurchase(
        temp.database,
        CwPurchaseRequest(
          deviceId: device.deviceId,
          staffId: staffId,
          warehouseId: device.warehouseId,
          supplierName: supplierName,
          totalBayar: _lineTotal(qty, unitPrice),
          note: note,
          lines: [
            CwPurchaseLineInput(
              productId: productId,
              unitId: unitId,
              conversionFactor: conversionFactor,
              qty: qty,
              unitPrice: unitPrice,
            ),
          ],
        ),
        clock: clock,
        ids: ids,
        staffService: staffService,
      );
      return CwPurchaseOutcome(eventId: result.eventId);
    } on DomainException catch (error) {
      throw CwPosFacadeException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  /// Mengusulkan barang baru sekaligus mencatat stok masuknya (Gudang).
  ///
  /// Barang baru berstatus `local_temp`; baru bisa dijual setelah closing dan
  /// konfirmasi admin di `O&A` (ADR `0006` §6).
  Future<CwPurchaseOutcome> proposeNewProduct({
    required String staffId,
    required String supplierName,
    required String name,
    required String unitName,
    required int sellPrice,
    required int qty,
    required int unitPrice,
    String? category,
    String? barcode,
    String? note,
  }) async {
    final device = identity();
    final generator = ids ?? UuidV7Generator(clock: clock);
    final tempProductId = generator.nextId();
    final tempUnitId = generator.nextId();
    try {
      final result = await postCwPurchase(
        temp.database,
        CwPurchaseRequest(
          deviceId: device.deviceId,
          staffId: staffId,
          warehouseId: device.warehouseId,
          supplierName: supplierName,
          totalBayar: _lineTotal(qty, unitPrice),
          note: note,
          newProduct: CwNewProductInput(
            tempProductId: tempProductId,
            name: name,
            category: category,
            units: [
              CwNewUnitInput(
                tempUnitId: tempUnitId,
                name: unitName,
                conversionFactor: 1,
                isBaseUnit: true,
                barcode: barcode,
                sellPrice: sellPrice,
              ),
            ],
          ),
          lines: [
            CwPurchaseLineInput(
              tempProductId: tempProductId,
              tempUnitId: tempUnitId,
              unitName: unitName,
              conversionFactor: 1,
              qty: qty,
              unitPrice: unitPrice,
            ),
          ],
        ),
        clock: clock,
        ids: generator,
        staffService: staffService,
      );
      return CwPurchaseOutcome(eventId: result.eventId);
    } on DomainException catch (error) {
      throw CwPosFacadeException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwPosFacadeException(error.message);
    }
  }

  int _lineTotal(int qty, int unitPrice) {
    if (qty < 0 || unitPrice < 0) {
      throw const CwPosFacadeException('Qty dan harga wajib >= 0.');
    }
    try {
      return multiplyInt64(qty, unitPrice);
    } on IntegerOverflowException {
      throw const CwPosFacadeException(
        'Nilai baris melewati batas angka yang didukung.',
      );
    }
  }

  bool _matches(CwCatalogProduct product, String keyword) {
    if (product.name.toLowerCase().contains(keyword)) return true;
    final category = product.category;
    if (category != null && category.toLowerCase().contains(keyword)) {
      return true;
    }
    final sku = product.sku;
    if (sku != null && sku.toLowerCase().contains(keyword)) return true;
    for (final unit in product.units) {
      if (unit.name.toLowerCase().contains(keyword)) return true;
      final barcode = unit.barcode;
      if (barcode != null && barcode.toLowerCase().contains(keyword)) {
        return true;
      }
    }
    return false;
  }
}

final class _MutableProduct {
  _MutableProduct({
    required this.id,
    required this.name,
    required this.status,
    required this.isActive,
    required this.qtySnapshot,
    this.sku,
    this.category,
  });

  final String id;
  final String name;
  final String? sku;
  final String? category;
  final String status;
  final bool isActive;
  final int qtySnapshot;
  final List<CwCatalogUnit> units = <CwCatalogUnit>[];

  CwCatalogProduct toView() => CwCatalogProduct(
    id: id,
    name: name,
    sku: sku,
    category: category,
    status: status,
    isActive: isActive,
    qtySnapshot: qtySnapshot,
    units: List<CwCatalogUnit>.unmodifiable(units),
  );
}
