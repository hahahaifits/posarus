/// POS offline aplikasi `C&W`: menulis `pending_events` berkas temp.
///
/// Tidak ada buku besar di sini. Penjualan hanya mencatat peristiwa untuk
/// dikirim ke `O&A`; harga pokok/modal tidak pernah dibaca atau ditulis
/// (`rules.md` §20.1, §20.8). Peristiwa baru masuk buku besar setelah admin
/// memproses Batch Closing di DB Utama.
library;

import 'package:cryptography/cryptography.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/hex_codec.dart';
import '../../core/db/database.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import 'app_bootstrap.dart';
import 'costing.dart';
import 'cw_local_staff_service.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Satu baris jual dari katalog temp.
final class CwSaleLineInput {
  const CwSaleLineInput({
    required this.productId,
    required this.unitId,
    required this.qty,
  });

  final String productId;
  final String unitId;
  final int qty;
}

/// Permintaan jual POS offline.
final class CwSaleRequest {
  const CwSaleRequest({
    required this.deviceId,
    required this.staffId,
    required this.warehouseId,
    required this.paymentMethod,
    required this.paidAmount,
    required this.lines,
    this.businessDate,
    this.createdAt,
  });

  final String deviceId;
  final String staffId;
  final String warehouseId;
  final String paymentMethod;
  final int paidAmount;
  final List<CwSaleLineInput> lines;

  /// Tanggal kerja `YYYY-MM-DD`; bila diisi wajib sama dengan tanggal lokal.
  final String? businessDate;

  /// Waktu kejadian UTC; baku jam sekarang.
  final String? createdAt;
}

/// Hasil satu penjualan temp.
final class CwSaleResult {
  const CwSaleResult({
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

/// Satu baris beli (stok masuk) berkas Gudang.
final class CwPurchaseLineInput {
  const CwPurchaseLineInput({
    required this.qty,
    required this.conversionFactor,
    required this.unitPrice,
    this.productId,
    this.unitId,
    this.tempProductId,
    this.tempUnitId,
    this.unitName,
    this.note,
  });

  final int qty;
  final int conversionFactor;
  final int unitPrice;
  final String? productId;
  final String? unitId;
  final String? tempProductId;
  final String? tempUnitId;
  final String? unitName;
  final String? note;
}

/// Satuan usulan barang baru dari Gudang.
final class CwNewUnitInput {
  const CwNewUnitInput({
    required this.tempUnitId,
    required this.name,
    required this.conversionFactor,
    required this.isBaseUnit,
    this.barcode,
    this.sellPrice = 0,
  });

  final String tempUnitId;
  final String name;
  final int conversionFactor;
  final bool isBaseUnit;
  final String? barcode;
  final int sellPrice;
}

/// Usulan barang baru (hanya berkas Gudang).
final class CwNewProductInput {
  const CwNewProductInput({
    required this.tempProductId,
    required this.name,
    required this.units,
    this.category,
  });

  final String tempProductId;
  final String name;
  final String? category;
  final List<CwNewUnitInput> units;
}

/// Permintaan beli/stok masuk POS Gudang.
final class CwPurchaseRequest {
  const CwPurchaseRequest({
    required this.deviceId,
    required this.staffId,
    required this.warehouseId,
    required this.supplierName,
    required this.totalBayar,
    required this.lines,
    this.newProduct,
    this.businessDate,
    this.createdAt,
    this.note,
  });

  final String deviceId;
  final String staffId;
  final String warehouseId;

  /// Nama pemasok/penyalur batch; wajib agar replay bisa upsert supplier.
  final String supplierName;
  final int totalBayar;
  final List<CwPurchaseLineInput> lines;
  final CwNewProductInput? newProduct;
  final String? businessDate;
  final String? createdAt;
  final String? note;
}

/// Hasil satu pembelian temp.
final class CwPurchaseResult {
  const CwPurchaseResult({required this.eventId});

  final String eventId;
}

/// Permintaan void penjualan hari itu (kasir, dua langkah).
final class CwVoidRequest {
  const CwVoidRequest({
    required this.deviceId,
    required this.staffId,
    required this.warehouseId,
    required this.voidRefId,
    required this.reason,
    this.createdAt,
  });

  final String deviceId;
  final String staffId;
  final String warehouseId;
  final String voidRefId;
  final String reason;
  final String? createdAt;
}

/// Hasil void lokal.
final class CwVoidResult {
  const CwVoidResult({required this.eventId});

  final String eventId;
}

/// Mencatat penjualan offline ke `pending_events` berkas kasir.
Future<CwSaleResult> postCwSale(
  Database db,
  CwSaleRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
  CwLocalStaffService staffService = const CwLocalStaffService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final createdAt = request.createdAt ?? formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  if (staffService.requireAllowedRole(db) != 'cashier') {
    throw const DomainAuthorizationException(
      'Hanya berkas kasir boleh mencatat penjualan.',
    );
  }
  _requireStaff(db, request.staffId, role: 'cashier');
  if (request.lines.isEmpty) {
    throw const DomainValidationException(
      'Penjualan wajib punya minimal 1 item.',
    );
  }
  if (!_paymentMethods.contains(request.paymentMethod)) {
    throw const DomainValidationException('payment_method tidak dikenal.');
  }
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final deviceId = requireNonEmpty(request.deviceId, 'deviceId');
  final zoned = _storeContext(db, createdAt);
  final businessDate = _requireBusinessDate(
    zoned.businessDate,
    request.businessDate,
  );

  final lines = <_ResolvedSaleLine>[];
  var total = 0;
  for (var index = 0; index < request.lines.length; index++) {
    final input = request.lines[index];
    if (input.qty <= 0) {
      throw const DomainValidationException('qty penjualan wajib > 0.');
    }
    final rows = db.select(
      'SELECT i.id AS unit_id, i.conversion_factor, i.sell_price, '
      'p.id AS product_id, p.name AS product_name, p.status, p.is_active '
      'FROM catalog_items i JOIN catalog_products p ON p.id = i.product_id '
      'WHERE i.id = ?',
      [input.unitId],
    );
    if (rows.isEmpty) {
      throw DomainNotFoundException('Satuan ${input.unitId} tidak ada.');
    }
    final row = rows.first;
    if ((row['product_id'] as String) != input.productId) {
      throw DomainValidationException(
        'Satuan ${input.unitId} bukan milik produk ${input.productId}.',
      );
    }
    if ((row['status'] as String) != 'synced' ||
        (row['is_active'] as int) != 1) {
      throw const DomainValidationException(
        'Barang belum resmi/aktif; tunggu closing + konfirmasi admin.',
      );
    }
    final factor = row['conversion_factor'] as int;
    final unitPrice = row['sell_price'] as int;
    final lineTotal = multiplyInt64(input.qty, unitPrice);
    total = addInt64(total, lineTotal);
    lines.add(
      _ResolvedSaleLine(
        lineNo: index + 1,
        productId: row['product_id'] as String,
        unitId: row['unit_id'] as String,
        conversionFactor: factor,
        qty: input.qty,
        unitPrice: unitPrice,
        lineTotal: lineTotal,
      ),
    );
  }
  if (request.paidAmount < total) {
    throw const DomainValidationException('Jumlah bayar kurang dari total.');
  }
  final change = subtractInt64(request.paidAmount, total);

  return db.inAsyncTransaction(() async {
    final invoiceNumber = _nextInvoiceNumber(db, createdAt: createdAt);
    final eventId = idGen.nextId();
    final payload = _canonicalEvent(
      eventId: eventId,
      deviceId: deviceId,
      eventType: 'sale',
      businessDate: businessDate,
      createdAt: createdAt,
      warehouseId: warehouseId,
      staffId: request.staffId,
      invoiceNumber: invoiceNumber,
      paymentMethod: request.paymentMethod,
      totalAmount: total,
      paidAmount: request.paidAmount,
      changeAmount: change,
      lines: [
        for (final line in lines)
          {
            'line_no': line.lineNo,
            'product_id': line.productId,
            'unit_id': line.unitId,
            'conversion_factor': line.conversionFactor,
            'qty': line.qty,
            'unit_price': line.unitPrice,
            'line_total': line.lineTotal,
          },
      ],
    );
    db.execute(
      'INSERT INTO pending_events (event_id, device_id, event_type, '
      'business_date, created_at, recorded_at, warehouse_id, staff_id, '
      'invoice_number, payment_method, total_amount, paid_amount, '
      'change_amount, payload_sha256) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        eventId,
        deviceId,
        'sale',
        businessDate,
        createdAt,
        formatUtcIso8601(effectiveClock.nowUtc()),
        warehouseId,
        request.staffId,
        invoiceNumber,
        request.paymentMethod,
        total,
        request.paidAmount,
        change,
        await _payloadHash(payload),
      ],
    );
    for (final line in lines) {
      db.execute(
        'INSERT INTO pending_event_lines (event_id, line_no, product_id, '
        'unit_id, conversion_factor, qty, unit_price, line_total) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          eventId,
          line.lineNo,
          line.productId,
          line.unitId,
          line.conversionFactor,
          line.qty,
          line.unitPrice,
          line.lineTotal,
        ],
      );
    }
    return CwSaleResult(
      eventId: eventId,
      invoiceNumber: invoiceNumber,
      totalAmount: total,
      changeAmount: change,
    );
  });
}

/// Mencatat pembelian/stok masuk Gudang, termasuk usulan barang baru.
Future<CwPurchaseResult> postCwPurchase(
  Database db,
  CwPurchaseRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
  CwLocalStaffService staffService = const CwLocalStaffService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final createdAt = request.createdAt ?? formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  if (staffService.requireAllowedRole(db) != 'warehouse') {
    throw const DomainAuthorizationException(
      'Hanya berkas Gudang boleh mencatat pembelian.',
    );
  }
  _requireStaff(db, request.staffId, role: 'warehouse');
  if (request.lines.isEmpty) {
    throw const DomainValidationException('Pembelian wajib punya item.');
  }
  if (request.totalBayar < 0) {
    throw const DomainValidationException('total_bayar wajib >= 0.');
  }
  final supplierName = requireNonEmpty(
    request.supplierName,
    'supplierName',
  ).trim();
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final deviceId = requireNonEmpty(request.deviceId, 'deviceId');
  final zoned = _storeContext(db, createdAt);
  final businessDate = _requireBusinessDate(
    zoned.businessDate,
    request.businessDate,
  );

  final newProduct = request.newProduct;
  final resolved = <_ResolvedPurchaseLine>[];
  for (var index = 0; index < request.lines.length; index++) {
    final input = request.lines[index];
    if (input.qty <= 0) {
      throw const DomainValidationException('qty pembelian wajib > 0.');
    }
    if (input.conversionFactor <= 0) {
      throw const DomainValidationException('Faktor satuan wajib > 0.');
    }
    final lineNo = index + 1;
    final hasOfficial = input.productId != null && input.unitId != null;
    final hasTemp = input.tempProductId != null && input.tempUnitId != null;
    if (hasOfficial == hasTemp) {
      throw const DomainValidationException(
        'Baris pembelian wajib memilih ID resmi atau ID sementara.',
      );
    }
    if (hasOfficial) {
      final rows = db.select(
        'SELECT i.id AS unit_id, i.conversion_factor, '
        'p.id AS product_id, p.status, p.is_active '
        'FROM catalog_items i JOIN catalog_products p ON p.id = i.product_id '
        'WHERE i.id = ?',
        [input.unitId],
      );
      if (rows.isEmpty) {
        throw DomainNotFoundException('Satuan ${input.unitId} tidak ada.');
      }
      final row = rows.first;
      if ((row['product_id'] as String) != input.productId) {
        throw DomainValidationException(
          'Satuan ${input.unitId} bukan milik produk ${input.productId}.',
        );
      }
      if ((row['status'] as String) != 'synced') {
        throw const DomainValidationException('Barang belum resmi.');
      }
      resolved.add(
        _ResolvedPurchaseLine(
          lineNo: lineNo,
          productId: row['product_id'] as String,
          unitId: row['unit_id'] as String,
          conversionFactor: row['conversion_factor'] as int,
          qty: input.qty,
          unitPrice: input.unitPrice,
          note: input.note,
        ),
      );
      continue;
    }
    if (newProduct == null) {
      throw const DomainValidationException(
        'Satuan sementara tidak ada di usulan barang baru.',
      );
    }
    final proposed = newProduct.units
        .where((unit) => unit.tempUnitId == input.tempUnitId)
        .toList();
    if (proposed.isEmpty) {
      throw const DomainValidationException(
        'Satuan sementara tidak ada di usulan barang baru.',
      );
    }
    final unit = proposed.first;
    if (unit.conversionFactor != input.conversionFactor) {
      throw const DomainValidationException(
        'Faktor satuan sementara tidak cocok dengan usulan barang baru.',
      );
    }
    resolved.add(
      _ResolvedPurchaseLine(
        lineNo: lineNo,
        tempProductId: input.tempProductId,
        tempUnitId: unit.tempUnitId,
        unitName: unit.name,
        conversionFactor: unit.conversionFactor,
        qty: input.qty,
        unitPrice: input.unitPrice,
        note: input.note,
      ),
    );
  }
  if (newProduct != null) {
    _validateNewProduct(newProduct);
    final lineTempProduct = resolved
        .where((line) => line.tempProductId != null)
        .map((line) => line.tempProductId)
        .toSet();
    if (lineTempProduct.any((id) => id != newProduct.tempProductId)) {
      throw const DomainValidationException(
        'Satu pembelian hanya boleh mengusulkan satu barang baru.',
      );
    }
  }

  return db.inAsyncTransaction(() async {
    if (newProduct != null) {
      _insertLocalProduct(db, newProduct, createdAt: createdAt);
    }
    final eventId = idGen.nextId();
    final payload = _canonicalEvent(
      eventId: eventId,
      deviceId: deviceId,
      eventType: 'purchase',
      businessDate: businessDate,
      createdAt: createdAt,
      warehouseId: warehouseId,
      staffId: request.staffId,
      totalBayar: request.totalBayar,
      supplierName: supplierName,
      note: request.note,
      lines: [
        for (final line in resolved)
          {
            'line_no': line.lineNo,
            'product_id': line.productId,
            'temp_product_id': line.tempProductId,
            'unit_id': line.unitId,
            'temp_unit_id': line.tempUnitId,
            'unit_name': line.unitName,
            'conversion_factor': line.conversionFactor,
            'qty': line.qty,
            'unit_price': line.unitPrice,
            'line_total': multiplyInt64(line.qty, line.unitPrice),
            'note': line.note,
          },
      ],
    );
    db.execute(
      'INSERT INTO pending_events (event_id, device_id, event_type, '
      'business_date, created_at, recorded_at, warehouse_id, staff_id, '
      'total_bayar, supplier_name, reason, payload_sha256) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        eventId,
        deviceId,
        'purchase',
        businessDate,
        createdAt,
        formatUtcIso8601(effectiveClock.nowUtc()),
        warehouseId,
        request.staffId,
        request.totalBayar,
        supplierName,
        request.note,
        await _payloadHash(payload),
      ],
    );
    for (final line in resolved) {
      db.execute(
        'INSERT INTO pending_event_lines (event_id, line_no, product_id, '
        'temp_product_id, unit_id, temp_unit_id, unit_name, conversion_factor, '
        'qty, unit_price, line_total, note) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          eventId,
          line.lineNo,
          line.productId,
          line.tempProductId,
          line.unitId,
          line.tempUnitId,
          line.unitName,
          line.conversionFactor,
          line.qty,
          line.unitPrice,
          multiplyInt64(line.qty, line.unitPrice),
          line.note,
        ],
      );
    }
    return CwPurchaseResult(eventId: eventId);
  });
}

/// Mencatat void penjualan hari itu (kasir); konfirmasi admin saat closing.
Future<CwVoidResult> postCwVoidSale(
  Database db,
  CwVoidRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
  CwLocalStaffService staffService = const CwLocalStaffService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final createdAt = request.createdAt ?? formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  if (staffService.requireAllowedRole(db) != 'cashier') {
    throw const DomainAuthorizationException(
      'Hanya berkas kasir boleh membatalkan penjualan lokal.',
    );
  }
  _requireStaff(db, request.staffId, role: 'cashier');
  final reason = requireNonEmpty(request.reason, 'reason');
  final ref = requireNonEmpty(request.voidRefId, 'voidRefId');
  final deviceId = requireNonEmpty(request.deviceId, 'deviceId');
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final refRows = db.select(
    "SELECT event_type, business_date FROM pending_events WHERE event_id = ?",
    [ref],
  );
  if (refRows.isEmpty || refRows.first['event_type'] != 'sale') {
    throw const DomainValidationException(
      'void_sale wajib mengacu ke penjualan lokal.',
    );
  }
  if (db
      .select(
        "SELECT 1 FROM pending_events WHERE event_type = 'void_sale' "
        "AND void_ref_id = ? LIMIT 1",
        [ref],
      )
      .isNotEmpty) {
    throw const DomainValidationException(
      'Penjualan sudah dibatalkan lokal.',
    );
  }
  final zoned = _storeContext(db, createdAt);
  if ((refRows.first['business_date'] as String) != zoned.businessDate) {
    throw const DomainValidationException(
      'void_sale hanya untuk penjualan hari kerja yang sama.',
    );
  }

  return db.inAsyncTransaction(() async {
    final eventId = idGen.nextId();
    final payload = _canonicalEvent(
      eventId: eventId,
      deviceId: deviceId,
      eventType: 'void_sale',
      businessDate: zoned.businessDate,
      createdAt: createdAt,
      warehouseId: warehouseId,
      staffId: request.staffId,
      voidRefId: ref,
      reason: reason,
    );
    db.execute(
      'INSERT INTO pending_events (event_id, device_id, event_type, '
      'business_date, created_at, recorded_at, warehouse_id, staff_id, '
      'void_ref_id, reason, payload_sha256) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        eventId,
        deviceId,
        'void_sale',
        zoned.businessDate,
        createdAt,
        formatUtcIso8601(effectiveClock.nowUtc()),
        warehouseId,
        request.staffId,
        ref,
        reason,
        await _payloadHash(payload),
      ],
    );
    return CwVoidResult(eventId: eventId);
  });
}

const Set<String> _paymentMethods = <String>{'cash', 'qris', 'transfer'};

void _requireStaff(Database db, String staffId, {required String role}) {
  final rows = db.select(
    'SELECT role, is_active FROM local_staff WHERE id = ?',
    [staffId],
  );
  if (rows.isEmpty) {
    throw const DomainNotFoundException('Petugas lokal tidak ditemukan.');
  }
  if ((rows.first['is_active'] as int) != 1) {
    throw const DomainValidationException('Petugas lokal tidak aktif.');
  }
  if ((rows.first['role'] as String) != role) {
    throw const DomainAuthorizationException(
      'Peran petugas tidak cocok dengan berkas aktif.',
    );
  }
}

/// Zona waktu toko dari `local_settings.store_timezone`.
///
/// Berkas temp buatan versi lama belum pernah menerima zona waktu dari `O&A`.
/// Nilai baku `+07:00` dipakai agar POS/Gudang tetap bisa dibuka, lalu undangan
/// pairing atau paket katalog berikutnya menimpa dengan zona toko sebenarnya.
String resolveCwStoreTimezone(Database db) {
  final stored = readTemporarySetting(db, 'store_timezone');
  if (stored != null && stored.trim().isNotEmpty) {
    return stored;
  }
  return kDefaultStoreTimezone;
}

final class _StoreContext {
  const _StoreContext({required this.businessDate, required this.storeOffset});

  final String businessDate;
  final StoreOffset storeOffset;
}

_StoreContext _storeContext(Database db, String createdAt) {
  final timezone = resolveCwStoreTimezone(db);
  final StoreOffset offset;
  try {
    offset = StoreOffset.parse(timezone);
  } on ArgumentError {
    throw const DomainValidationException('Zona waktu toko tidak dikenal.');
  }
  final parsed = DateTime.tryParse(createdAt);
  if (parsed == null) {
    throw const DomainValidationException('createdAt bukan ISO-8601.');
  }
  final local = offset.toStoreTime(parsed.isUtc ? parsed : parsed.toUtc());
  String two(int value) => value.toString().padLeft(2, '0');
  final businessDate =
      '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
      '${two(local.day)}';
  return _StoreContext(businessDate: businessDate, storeOffset: offset);
}

String _requireBusinessDate(String derived, String? requested) {
  if (requested == null) return derived;
  if (requested != derived) {
    throw const DomainValidationException(
      'businessDate tidak sama dengan tanggal lokal peristiwa.',
    );
  }
  return derived;
}

String _nextInvoiceNumber(Database db, {required String createdAt}) {
  final deviceCode = readTemporarySetting(db, 'device_code');
  if (deviceCode == null || !RegExp(r'^[0-9A-Za-z]{4}$').hasMatch(deviceCode)) {
    throw const DomainValidationException(
      'local_settings.device_code wajib 4 karakter alfanumerik.',
    );
  }
  final timezone = resolveCwStoreTimezone(db);
  final offset = StoreOffset.parse(timezone);
  final raw = readTemporarySetting(db, 'last_invoice_seq');
  final last = raw == null ? 0 : int.tryParse(raw);
  if (last == null || last < 0) {
    throw const DomainValidationException('last_invoice_seq rusak.');
  }
  final next = addInt64(last, 1);
  final utc = DateTime.parse(createdAt);
  final invoice = formatInvoiceNumber(
    deviceCode: deviceCode,
    utc: utc,
    storeOffset: offset,
    sequence: next,
  );
  writeTemporarySetting(
    db,
    key: 'last_invoice_seq',
    value: '$next',
    updatedAt: createdAt,
  );
  return invoice;
}

void _validateNewProduct(CwNewProductInput product) {
  if (product.tempProductId.trim().isEmpty) {
    throw const DomainValidationException('tempProductId wajib diisi.');
  }
  if (product.name.trim().isEmpty) {
    throw const DomainValidationException('Nama barang baru wajib diisi.');
  }
  if (product.units.isEmpty) {
    throw const DomainValidationException('Barang baru wajib punya satuan.');
  }
  final bases = product.units.where((unit) => unit.isBaseUnit).toList();
  if (bases.length != 1) {
    throw const DomainValidationException(
      'Barang baru wajib tepat satu satuan dasar.',
    );
  }
  for (final unit in product.units) {
    if (unit.tempUnitId.trim().isEmpty) {
      throw const DomainValidationException('tempUnitId wajib diisi.');
    }
    if (unit.conversionFactor <= 0) {
      throw const DomainValidationException('Faktor satuan wajib > 0.');
    }
    if (unit.isBaseUnit && unit.conversionFactor != 1) {
      throw const DomainValidationException(
        'Satuan dasar wajib faktor konversi 1.',
      );
    }
    if (unit.sellPrice < 0) {
      throw const DomainValidationException('Harga jual wajib >= 0.');
    }
  }
}

void _insertLocalProduct(
  Database db,
  CwNewProductInput product, {
  required String createdAt,
}) {
  db.execute(
    'INSERT INTO catalog_products (id, name, category, status, is_active, '
    'qty_snapshot, created_at, updated_at) '
    "VALUES (?, ?, ?, 'local_temp', 1, 0, ?, ?)",
    [product.tempProductId, product.name, product.category, createdAt, createdAt],
  );
  for (final unit in product.units) {
    db.execute(
      'INSERT INTO catalog_items (id, product_id, name, barcode, '
      'conversion_factor, is_base_unit, sell_price, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        unit.tempUnitId,
        product.tempProductId,
        unit.name,
        unit.barcode,
        unit.conversionFactor,
        unit.isBaseUnit ? 1 : 0,
        unit.sellPrice,
        createdAt,
        createdAt,
      ],
    );
  }
}

Map<String, Object?> _canonicalEvent({
  required String eventId,
  required String deviceId,
  required String eventType,
  required String businessDate,
  required String createdAt,
  required String warehouseId,
  String? staffId,
  String? invoiceNumber,
  String? paymentMethod,
  int? totalAmount,
  int? paidAmount,
  int? changeAmount,
  int? totalBayar,
  String? supplierName,
  String? voidRefId,
  String? reason,
  String? note,
  List<Map<String, Object?>>? lines,
}) => <String, Object?>{
  'event_id': eventId,
  'device_id': deviceId,
  'event_type': eventType,
  'business_date': businessDate,
  'created_at': createdAt,
  'warehouse_id': warehouseId,
  'staff_id': staffId,
  'invoice_number': invoiceNumber,
  'payment_method': paymentMethod,
  'total_amount': totalAmount,
  'paid_amount': paidAmount,
  'change_amount': changeAmount,
  'total_bayar': totalBayar,
  'supplier_name': supplierName,
  'void_ref_id': voidRefId,
  'reason': reason,
  'note': note,
  'lines': lines ?? const <Map<String, Object?>>[],
};

Future<String> _payloadHash(Map<String, Object?> payload) async {
  final bytes = canonicalJson(payload).codeUnits;
  final digest = await Sha256().hash(bytes);
  return bytesToHex(digest.bytes);
}

final class _ResolvedSaleLine {
  const _ResolvedSaleLine({
    required this.lineNo,
    required this.productId,
    required this.unitId,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });

  final int lineNo;
  final String productId;
  final String unitId;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
  final int lineTotal;
}

final class _ResolvedPurchaseLine {
  const _ResolvedPurchaseLine({
    required this.lineNo,
    required this.qty,
    required this.conversionFactor,
    required this.unitPrice,
    this.productId,
    this.unitId,
    this.tempProductId,
    this.tempUnitId,
    this.unitName,
    this.note,
  });

  final int lineNo;
  final String? productId;
  final String? unitId;
  final String? tempProductId;
  final String? tempUnitId;
  final String? unitName;
  final String? note;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
}
