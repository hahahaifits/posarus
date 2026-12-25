/// Sinkron balik katalog `O&A` -> `C&W` (ADR `0006` §7, Q7).
///
/// Setelah Batch Closing `applied`, DB Utama menaikkan `settings.catalog_version`
/// lalu mengirim paket katalog berisi snapshot produk/satuan/pelanggan **tanpa**
/// nilai persediaan (`stock_value`, `last_cost`, laba) plus daftar
/// `sent_events`. Perangkat `C&W` menerapkannya ke berkas temp: katalog
/// diperbarui, `sent_events` dicatat, dan `pending_events` yang sudah diterima
/// dipangkas (trigger temp hanya mengizinkan `DELETE` setelah `sent_events`).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/sync_envelope.dart';
import '../../core/db/database.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/invoice_gen.dart';
import '../services/app_bootstrap.dart';
import '../services/receipt_template.dart';
import '../services/service_support.dart';
import '../services/store_settings_service.dart';
import 'sync_errors.dart';

/// Satu peristiwa yang sudah diterima DB Utama (registry `sent_events`).
final class SentEventRef {
  const SentEventRef({
    required this.eventId,
    required this.closingId,
    required this.sentAt,
  });

  final String eventId;
  final String closingId;
  final String sentAt;
}

/// Identitas toko + tampilan struk yang ikut dikirim ke `C&W` agar struk
/// perangkat kasir sama dengan `O&A`.
///
/// Semua field opsional: paket katalog lama (tanpa blok `store`) tetap bisa
/// diterapkan dan perangkat memakai nilai yang sudah ada.
final class CatalogReceiptProfile {
  const CatalogReceiptProfile({
    this.storeName = '',
    this.identity = const StoreReceiptIdentity(),
    this.template = const ReceiptTemplate(),
  });

  /// Nama toko (`settings.store_name`).
  final String storeName;

  /// Alamat, kontak, dan catatan kaki toko.
  final StoreReceiptIdentity identity;

  /// Warna, judul, serta urutan baris header/kaki struk.
  final ReceiptTemplate template;

  Map<String, Object?> toJson() => {
    'store_name': storeName,
    'store_address': identity.address,
    'store_phone': identity.phone,
    'store_email': identity.email,
    'store_link': identity.link,
    'receipt_footer': identity.footer,
    'receipt_title': template.title,
    'receipt_accent_color': template.accentColorValue,
    'receipt_header_fields': template.headerFieldsValue,
    'receipt_meta_order': template.metaOrder.value,
    'receipt_footer_fields': template.footerFieldsValue,
  };
}

/// Snapshot katalog yang boleh dilihat `C&W` (tanpa uang modal).
final class CatalogSyncSnapshot {
  const CatalogSyncSnapshot({
    required this.catalogVersion,
    required this.storeTimezone,
    required this.products,
    required this.customers,
    required this.sentEvents,
    this.receiptProfile = const CatalogReceiptProfile(),
  });

  final int catalogVersion;

  /// Zona waktu toko `O&A`; `C&W` memakainya menghitung tanggal kerja lokal.
  final String storeTimezone;

  /// Identitas toko + tampilan struk untuk perangkat `C&W`.
  final CatalogReceiptProfile receiptProfile;
  final List<CatalogSyncProduct> products;
  final List<CatalogSyncCustomer> customers;
  final List<SentEventRef> sentEvents;

  /// Payload JSON kanonik paket katalog.
  Uint8List toPayload() => Uint8List.fromList(
    utf8.encode(
      canonicalJson({
        'catalog_version': catalogVersion,
        'store_timezone': storeTimezone,
        'store': receiptProfile.toJson(),
        'products': products.map((product) => product.toJson()).toList(),
        'customers': customers.map((customer) => customer.toJson()).toList(),
        'sent_events': sentEvents
            .map(
              (event) => {
                'event_id': event.eventId,
                'closing_id': event.closingId,
                'sent_at': event.sentAt,
              },
            )
            .toList(),
      }),
    ),
  );
}

/// Produk katalog untuk berkas temp.
final class CatalogSyncProduct {
  const CatalogSyncProduct({
    required this.id,
    required this.name,
    required this.isActive,
    required this.qtySnapshot,
    required this.units,
    this.sku,
    this.category,
  });

  final String id;
  final String name;
  final int isActive;
  final int qtySnapshot;
  final List<CatalogSyncUnit> units;
  final String? sku;
  final String? category;

  Map<String, Object?> toJson() => {
    'id': id,
    'sku': sku,
    'name': name,
    'category': category,
    'is_active': isActive,
    'qty_snapshot': qtySnapshot,
    'units': units.map((unit) => unit.toJson()).toList(),
  };
}

/// Satuan katalog: harga jual boleh, harga beli tidak pernah dikirim.
final class CatalogSyncUnit {
  const CatalogSyncUnit({
    required this.id,
    required this.name,
    required this.conversionFactor,
    required this.isBaseUnit,
    required this.sellPrice,
    this.barcode,
  });

  final String id;
  final String name;
  final int conversionFactor;
  final int isBaseUnit;
  final int sellPrice;
  final String? barcode;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'barcode': barcode,
    'conversion_factor': conversionFactor,
    'is_base_unit': isBaseUnit,
    'sell_price': sellPrice,
  };
}

/// Pelanggan baca-saja untuk struk WhatsApp.
final class CatalogSyncCustomer {
  const CatalogSyncCustomer({
    required this.id,
    required this.name,
    required this.isActive,
    this.phone,
  });

  final String id;
  final String name;
  final int isActive;
  final String? phone;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'phone': phone,
    'is_active': isActive,
  };
}

/// Membaca katalog DB Utama menjadi snapshot untuk satu putaran closing.
///
/// [sentEventIds] wajib berasal dari batch [closingId] yang baru `applied`
/// (dipakai perangkat untuk memangkas antreannya). Snapshot tidak memuat
/// `stock_value`, `last_cost`, `cost_known`, atau laba.
CatalogSyncSnapshot buildCatalogSnapshot(
  Database db, {
  List<String> sentEventIds = const [],
  String? closingId,
  String? sentAt,
}) {
  final versionRows = db.select(
    'SELECT value FROM settings WHERE "key" = ?',
    ['catalog_version'],
  );
  final catalogVersion = versionRows.isEmpty
      ? 0
      : int.tryParse(versionRows.first['value'] as String) ?? 0;

  final productRows = db.select(
    'SELECT id, sku, name, category, is_active, stock_qty FROM products '
    'WHERE is_active = 1 ORDER BY id',
  );
  final unitRows = db.select(
    'SELECT id, product_id, name, barcode, conversion_factor, is_base_unit, '
    'sell_price FROM product_units ORDER BY product_id, id',
  );
  final unitsByProduct = <String, List<CatalogSyncUnit>>{};
  for (final row in unitRows) {
    unitsByProduct
        .putIfAbsent(row['product_id'] as String, () => <CatalogSyncUnit>[])
        .add(
          CatalogSyncUnit(
            id: row['id'] as String,
            name: row['name'] as String,
            conversionFactor: row['conversion_factor'] as int,
            isBaseUnit: row['is_base_unit'] as int,
            sellPrice: row['sell_price'] as int,
            barcode: row['barcode'] as String?,
          ),
        );
  }
  final products = <CatalogSyncProduct>[];
  for (final row in productRows) {
    final id = row['id'] as String;
    products.add(
      CatalogSyncProduct(
        id: id,
        name: row['name'] as String,
        isActive: row['is_active'] as int,
        qtySnapshot: (row['stock_qty'] as int).clamp(0, 1 << 62),
        units: unitsByProduct[id] ?? const <CatalogSyncUnit>[],
        sku: row['sku'] as String?,
        category: row['category'] as String?,
      ),
    );
  }

  final customerRows = db.select(
    'SELECT id, name, phone, is_active FROM customers WHERE is_active = 1 '
    'ORDER BY id',
  );
  final customers = customerRows
      .map(
        (row) => CatalogSyncCustomer(
          id: row['id'] as String,
          name: row['name'] as String,
          isActive: row['is_active'] as int,
          phone: row['phone'] as String?,
        ),
      )
      .toList();

  final sentEvents = <SentEventRef>[];
  if (sentEventIds.isNotEmpty) {
    if (closingId == null || closingId.trim().isEmpty) {
      throw const SyncValidationException(
        'sent_events wajib menyebutkan closing_id.',
      );
    }
    final createdAt = sentAt ?? formatUtcIso8601(Clock().nowUtc());
    for (final eventId in sentEventIds) {
      final applied = db.select(
        'SELECT 1 FROM applied_events WHERE event_id = ? AND closing_id = ? '
        'LIMIT 1',
        [eventId, closingId],
      );
      if (applied.isEmpty) {
        throw const SyncValidationException(
          'sent_events memuat peristiwa yang tidak ada di batch ini.',
        );
      }
      sentEvents.add(
        SentEventRef(
          eventId: eventId,
          closingId: closingId,
          sentAt: createdAt,
        ),
      );
    }
  }

  return CatalogSyncSnapshot(
    catalogVersion: catalogVersion,
    storeTimezone: readSetting(db, 'store_timezone') ?? kDefaultStoreTimezone,
    receiptProfile: _readReceiptProfile(db),
    products: products,
    customers: customers,
    sentEvents: sentEvents,
  );
}

/// Identitas toko + tampilan struk dari `settings` DB Utama.
CatalogReceiptProfile _readReceiptProfile(Database db) {
  String setting(String key) => readSetting(db, key) ?? '';
  return CatalogReceiptProfile(
    storeName: setting(kSettingStoreName),
    identity: StoreReceiptIdentity(
      address: setting(kSettingStoreAddress),
      phone: setting(kSettingStorePhone),
      email: setting(kSettingStoreEmail),
      link: setting(kSettingStoreLink),
      footer: setting(kSettingReceiptFooter),
    ),
    template: ReceiptTemplate.fromValues(
      accentColor: readSetting(db, kSettingReceiptAccent),
      title: readSetting(db, kSettingReceiptTitle),
      headerFields: readSetting(db, kSettingReceiptHeaderFields),
      metaOrder: readSetting(db, kSettingReceiptMetaOrder),
      footerFields: readSetting(db, kSettingReceiptFooterFields),
    ),
  );
}

/// Membaca blok `store` payload katalog; paket lama tanpa blok ini tidak
/// memanggil fungsi ini.
CatalogReceiptProfile _parseReceiptProfile(Map<String, Object?> map) {
  String? text(String key) => _optionalText(map, key)?.trim();
  final template = ReceiptTemplate.fromValues(
    accentColor: text('receipt_accent_color'),
    title: text('receipt_title'),
    headerFields: text('receipt_header_fields'),
    metaOrder: text('receipt_meta_order'),
    footerFields: text('receipt_footer_fields'),
  );
  return CatalogReceiptProfile(
    storeName: text('store_name') ?? '',
    identity: StoreReceiptIdentity(
      address: text('store_address') ?? '',
      phone: text('store_phone') ?? '',
      email: text('store_email') ?? '',
      link: text('store_link') ?? '',
      footer: text('receipt_footer') ?? '',
    ),
    template: template,
  );
}

/// Menyimpan identitas toko + tampilan struk ke `local_settings` temp.
void _writeReceiptProfile(
  Database db,
  CatalogReceiptProfile profile,
  String now,
) {
  void write(String key, String value) => writeTemporarySetting(
    db,
    key: key,
    value: value,
    updatedAt: now,
  );
  write(kSettingStoreName, profile.storeName);
  write(kSettingStoreAddress, profile.identity.address);
  write(kSettingStorePhone, profile.identity.phone);
  write(kSettingStoreEmail, profile.identity.email);
  write(kSettingStoreLink, profile.identity.link);
  write(kSettingReceiptFooter, profile.identity.footer);
  write(kSettingReceiptTitle, profile.template.title);
  write(kSettingReceiptAccent, profile.template.accentColorValue);
  write(kSettingReceiptHeaderFields, profile.template.headerFieldsValue);
  write(kSettingReceiptMetaOrder, profile.template.metaOrder.value);
  write(kSettingReceiptFooterFields, profile.template.footerFieldsValue);
}

/// Membungkus payload katalog menjadi amplop `PSREV01` bertanda tangan.
Future<Uint8List> sealCatalogPacket(
  CatalogSyncSnapshot snapshot, {
  required String deviceId,
  required String deviceCode,
  required String allowedRole,
  required String warehouseId,
  required String businessDate,
  required List<int> pairingSecret,
  required DeviceSigningKey deviceKey,
  required String appVersion,
  String? createdAt,
  SyncEnvelopeCodec codec = const SyncEnvelopeCodec(),
}) async {
  final payload = snapshot.toPayload();
  final header = <String, Object?>{
    'format': kSyncEnvelopeHeaderFormat,
    'format_version': kSyncEnvelopeFormatVersion,
    'device_id': deviceId,
    'device_code': deviceCode,
    'allowed_role': allowedRole,
    'warehouse_id': warehouseId,
    'business_date': businessDate,
    'created_at': createdAt ?? formatUtcIso8601(Clock().nowUtc()),
    'event_count': snapshot.sentEvents.length,
    'schema_version': 1,
    'app_version': appVersion,
    'cipher_version': 'sqlcipher-4',
    'payload_sha256': await syncPayloadSha256(payload),
  };
  return codec.seal(
    pairingSecret: pairingSecret,
    header: header,
    payload: payload,
    deviceKey: deviceKey,
  );
}

/// Satu hari kerja `applied` yang punya peristiwa dari perangkat tertentu.
final class CatalogReturnDay {
  const CatalogReturnDay({
    required this.closingId,
    required this.businessDate,
    required this.appliedAt,
    required this.eventCount,
  });

  final String closingId;
  final String businessDate;
  final String appliedAt;

  /// Jumlah peristiwa perangkat itu yang diterapkan di batch ini.
  final int eventCount;
}

/// Paket katalog balik siap diantar ke satu perangkat `C&W`.
final class CatalogPacket {
  const CatalogPacket({
    required this.bytes,
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.businessDate,
    required this.eventCount,
  });

  /// Amplop `PSREV01` bertanda tangan kunci instalasi `O&A`.
  final Uint8List bytes;
  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String businessDate;
  final int eventCount;
}

/// Hari kerja `applied` yang bisa dikirim balik ke [deviceId].
///
/// Hanya batch dengan peristiwa perangkat itu yang muncul; urut dari hari kerja
/// terlama supaya antrean perangkat bisa dipangkas berurutan.
List<CatalogReturnDay> listCatalogReturnDays(
  Database db, {
  required String deviceId,
}) {
  final rows = db.select(
    'SELECT c.id AS closing_id, c.business_date, c.applied_at, '
    'COUNT(a.event_id) AS event_count '
    'FROM batch_closings c '
    'JOIN applied_events a ON a.closing_id = c.id AND a.device_id = ? '
    "WHERE c.status = 'applied' "
    'GROUP BY c.id, c.business_date, c.applied_at '
    'ORDER BY c.business_date, c.id',
    [deviceId],
  );
  return [
    for (final row in rows)
      CatalogReturnDay(
        closingId: row['closing_id'] as String,
        businessDate: row['business_date'] as String,
        appliedAt: row['applied_at'] as String,
        eventCount: row['event_count'] as int,
      ),
  ];
}

/// Menyegel paket katalog balik untuk satu perangkat dari batch `applied`.
///
/// `sent_events` hanya memuat peristiwa perangkat tujuan sehingga perangkat
/// memangkas antreannya sendiri. Amplop memakai `pairing_secret` perangkat itu
/// (kunci simetris yang sama) tetapi ditandatangani kunci instalasi `O&A`; tanpa
/// kunci itu perangkat menolak paket sebagai [SyncSignatureException].
Future<CatalogPacket> sealCatalogPacketForDevice(
  Database db, {
  required String closingId,
  required String deviceId,
  required DeviceSigningKey ownerKey,
  required String appVersion,
  Clock? clock,
}) async {
  final closings = db.select(
    'SELECT business_date FROM batch_closings WHERE id = ? AND status = ?',
    [closingId, 'applied'],
  );
  if (closings.isEmpty) {
    throw const SyncValidationException(
      'Tutup Buku hari itu belum diterapkan. Proses batch dulu di Menu Audit.',
    );
  }
  final businessDate = closings.first['business_date'] as String;
  final device = _readCatalogDevice(db, deviceId);
  final eventRows = db.select(
    'SELECT event_id FROM applied_events '
    'WHERE closing_id = ? AND device_id = ? ORDER BY replay_seq, event_id',
    [closingId, deviceId],
  );
  if (eventRows.isEmpty) {
    throw const SyncValidationException(
      'Perangkat ini tidak punya peristiwa di batch tersebut.',
    );
  }

  final openedAt = formatUtcIso8601((clock ?? Clock()).nowUtc());
  final snapshot = buildCatalogSnapshot(
    db,
    sentEventIds: [for (final row in eventRows) row['event_id'] as String],
    closingId: closingId,
    sentAt: openedAt,
  );
  return _sealCatalogForDevice(
    device,
    deviceId: deviceId,
    snapshot: snapshot,
    ownerKey: ownerKey,
    appVersion: appVersion,
    businessDate: businessDate,
    createdAt: openedAt,
  );
}

/// Membaca baris perangkat yang masih boleh menerima katalog resmi.
Map<String, Object?> _readCatalogDevice(Database db, String deviceId) {
  final devices = db.select(
    'SELECT device_code, allowed_role, warehouse_id, pairing_secret, '
    'sign_public_key, revoked_at, deleted_at FROM paired_devices WHERE id = ?',
    [deviceId],
  );
  if (devices.isEmpty) {
    throw const SyncValidationException(
      'Perangkat tidak ditemukan. Muat ulang Menu Audit.',
    );
  }
  final device = devices.first;
  if (device['deleted_at'] != null || device['revoked_at'] != null) {
    throw const SyncValidationException(
      'Perangkat sudah dicabut/dihapus. Buat undangan baru.',
    );
  }
  if (device['sign_public_key'] == null) {
    throw const SyncValidationException(
      'Perangkat belum memasang kunci publik. Impor balasan pairing dulu.',
    );
  }
  return device;
}

/// Menyegel katalog terkini untuk perangkat yang belum punya batch `applied`.
///
/// Perangkat `C&W` baru dipasangkan belum menghasilkan peristiwa, sehingga
/// tidak ada hari kerja yang bisa dikirim lewat [sealCatalogPacketForDevice].
/// Snapshot ini memuat katalog resmi saat ini dengan `sent_events` kosong:
/// antrean perangkat tidak tersentuh, dan katalog berikutnya tetap datang
/// setelah Tutup Buku. Tanda tangan tetap kunci instalasi `O&A`.
Future<CatalogPacket> sealBootstrapCatalogPacketForDevice(
  Database db, {
  required String deviceId,
  required DeviceSigningKey ownerKey,
  required String appVersion,
  required String businessDate,
  Clock? clock,
}) async {
  final device = _readCatalogDevice(db, deviceId);
  final openedAt = formatUtcIso8601((clock ?? Clock()).nowUtc());
  return _sealCatalogForDevice(
    device,
    deviceId: deviceId,
    snapshot: buildCatalogSnapshot(db),
    ownerKey: ownerKey,
    appVersion: appVersion,
    businessDate: businessDate,
    createdAt: openedAt,
  );
}

Future<CatalogPacket> _sealCatalogForDevice(
  Map<String, Object?> device, {
  required String deviceId,
  required CatalogSyncSnapshot snapshot,
  required DeviceSigningKey ownerKey,
  required String appVersion,
  required String businessDate,
  required String createdAt,
}) async {
  final secret = hexToBytes(device['pairing_secret'] as String);
  try {
    final bytes = await sealCatalogPacket(
      snapshot,
      deviceId: deviceId,
      deviceCode: device['device_code'] as String,
      allowedRole: device['allowed_role'] as String,
      warehouseId: device['warehouse_id'] as String,
      businessDate: businessDate,
      pairingSecret: secret,
      deviceKey: ownerKey,
      appVersion: appVersion,
      createdAt: createdAt,
    );
    return CatalogPacket(
      bytes: bytes,
      deviceId: deviceId,
      deviceCode: device['device_code'] as String,
      allowedRole: device['allowed_role'] as String,
      businessDate: businessDate,
      eventCount: snapshot.sentEvents.length,
    );
  } finally {
    secret.fillRange(0, secret.length, 0);
  }
}

/// Paket katalog yang sudah diterapkan ke berkas temp.
final class CatalogPacketApplyResult {
  const CatalogPacketApplyResult({
    required this.businessDate,
    required this.eventCount,
    required this.catalogVersion,
    required this.productCount,
    required this.purgedEvents,
  });

  final String businessDate;
  final int eventCount;
  final int catalogVersion;
  final int productCount;
  final int purgedEvents;
}

/// Membuka paket katalog `O&A -> C&W` dan menerapkannya ke berkas temp.
///
/// Verifikasi tanda tangan memakai [ownerSignPublicKey] dari undangan pairing.
/// Header wajib menyebut perangkat ini supaya paket untuk perangkat lain tidak
/// diterapkan ke berkas yang salah.
Future<CatalogPacketApplyResult> importCatalogPacket(
  Database db,
  List<int> envelopeBytes, {
  required List<int> ownerSignPublicKey,
  required List<int> pairingSecret,
  required String deviceId,
  Clock? clock,
}) async {
  final role = readTemporarySetting(db, 'allowed_role');
  if (role == null) {
    throw const SyncValidationException(
      'Berkas temp belum punya peran. Buka berkas lewat aplikasi C&W.',
    );
  }
  final contents = await SyncEnvelopeCodec().open(
    envelopeBytes: envelopeBytes,
    pairingSecret: pairingSecret,
    signPublicKey: ownerSignPublicKey,
  );
  final header = contents.header;
  if (header['device_id'] != deviceId) {
    throw const SyncValidationException(
      'Paket katalog ditujukan untuk perangkat lain. Minta Admin mengekspor '
      'ulang untuk kode perangkat ini.',
    );
  }
  if (header['allowed_role'] != role) {
    throw const SyncValidationException(
      'Paket katalog untuk peran perangkat lain. Buka berkas peran yang sesuai.',
    );
  }
  final applied = applyCatalogPayload(db, contents.payload, clock: clock);
  return CatalogPacketApplyResult(
    businessDate: header['business_date'] as String,
    eventCount: header['event_count'] as int,
    catalogVersion: applied.catalogVersion,
    productCount: applied.productCount,
    purgedEvents: applied.purgedEvents,
  );
}

/// Snapshot yang sudah diterapkan ke berkas temp.
final class CatalogApplyResult {
  const CatalogApplyResult({
    required this.catalogVersion,
    required this.productCount,
    required this.purgedEvents,
  });

  final int catalogVersion;
  final int productCount;
  final int purgedEvents;
}

/// Menerapkan payload paket katalog ke berkas temp `C&W`.
///
/// Produk yang masih `local_temp` (usulan barang baru) **tidak** ditimpa dan
/// tidak dihapus. `pending_events` hanya dipangkas bila `sent_events` sudah
/// tercatat, sesuai trigger temp.
CatalogApplyResult applyCatalogPayload(
  Database db,
  Uint8List payload, {
  Clock? clock,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(payload));
  } on FormatException {
    throw const SyncValidationException('Payload katalog bukan JSON valid.');
  }
  if (decoded is! Map) {
    throw const SyncValidationException('Payload katalog harus objek JSON.');
  }
  final map = Map<String, Object?>.from(decoded);
  final catalogVersion = map['catalog_version'];
  if (catalogVersion is! int || catalogVersion < 0) {
    throw const SyncValidationException(
      'catalog_version katalog harus integer >= 0.',
    );
  }
  final currentText = readTemporarySetting(db, 'catalog_version');
  final currentVersion = int.tryParse(currentText ?? '');
  if (currentVersion != null && catalogVersion < currentVersion) {
    throw const SyncValidationException(
      'Versi katalog paket lebih lama dari katalog perangkat ini. Minta Admin '
      'mengirim paket katalog terbaru.',
    );
  }
  final rawProducts = map['products'];
  if (rawProducts is! List) {
    throw const SyncValidationException('Payload wajib memuat "products".');
  }
  final rawTimezone = map['store_timezone'];
  if (rawTimezone != null &&
      (rawTimezone is! String || rawTimezone.trim().isEmpty)) {
    throw const SyncValidationException(
      'store_timezone katalog wajib teks tidak kosong.',
    );
  }
  final storeTimezone = rawTimezone as String?;
  if (storeTimezone != null) {
    try {
      StoreOffset.parse(storeTimezone);
    } on ArgumentError {
      throw const SyncValidationException(
        'store_timezone katalog tidak dikenal.',
      );
    }
  }
  final rawStore = map['store'];
  if (rawStore != null && rawStore is! Map) {
    throw const SyncValidationException('"store" katalog harus objek.');
  }
  final receiptProfile = rawStore == null
      ? null
      : _parseReceiptProfile(
          Map<String, Object?>.from(rawStore as Map<Object?, Object?>),
        );

  return db.inTransaction(() {
    final now = formatUtcIso8601((clock ?? Clock()).nowUtc());
    var productCount = 0;
    for (final entry in rawProducts) {
      if (entry is! Map) {
        throw const SyncValidationException('Produk katalog harus objek.');
      }
      final product = _applyProduct(db, Map<String, Object?>.from(entry), now);
      if (product) {
        productCount += 1;
      }
    }

    final rawCustomers = map['customers'];
    if (rawCustomers is! List) {
      throw const SyncValidationException('Payload wajib memuat "customers".');
    }
    for (final entry in rawCustomers) {
      if (entry is! Map) {
        throw const SyncValidationException('Pelanggan katalog harus objek.');
      }
      _applyCustomer(db, Map<String, Object?>.from(entry), now);
    }

    final sent = <String>[];
    final rawSent = map['sent_events'];
    if (rawSent is! List) {
      throw const SyncValidationException('Payload wajib memuat "sent_events".');
    }
    for (final entry in rawSent) {
      if (entry is! Map) {
        throw const SyncValidationException('sent_events harus objek.');
      }
      final event = Map<String, Object?>.from(entry);
      final eventId = _requireText(event, 'event_id');
      final closingId = _requireText(event, 'closing_id');
      final sentAt = _requireText(event, 'sent_at');
      final known = db.select(
        'SELECT 1 FROM sent_events WHERE event_id = ? LIMIT 1',
        [eventId],
      ).isNotEmpty;
      if (!known) {
        db.execute(
          'INSERT INTO sent_events (event_id, closing_id, sent_at) '
          'VALUES (?, ?, ?)',
          [eventId, closingId, sentAt],
        );
      }
      sent.add(eventId);
    }

    var purged = 0;
    for (final eventId in sent) {
      final exists = db.select(
        'SELECT 1 FROM pending_events WHERE event_id = ? LIMIT 1',
        [eventId],
      ).isNotEmpty;
      if (!exists) {
        continue;
      }
      db.execute(
        'DELETE FROM pending_event_lines WHERE event_id = ?',
        [eventId],
      );
      db.execute('DELETE FROM pending_events WHERE event_id = ?', [eventId]);
      purged += 1;
    }

    writeTemporarySetting(
      db,
      key: 'catalog_version',
      value: '$catalogVersion',
      updatedAt: now,
    );
    if (storeTimezone != null) {
      writeTemporarySetting(
        db,
        key: 'store_timezone',
        value: storeTimezone,
        updatedAt: now,
      );
    }
    if (receiptProfile != null) {
      _writeReceiptProfile(db, receiptProfile, now);
    }
    return CatalogApplyResult(
      catalogVersion: catalogVersion,
      productCount: productCount,
      purgedEvents: purged,
    );
  });
}

/// True bila produk [id] di berkas temp masih usulan `local_temp`.
bool _isLocalTempProduct(Database db, String id) => db.select(
  'SELECT 1 FROM catalog_products WHERE id = ? AND status = ? LIMIT 1',
  [id, 'local_temp'],
).isNotEmpty;

bool _applyProduct(
  Database db,
  Map<String, Object?> product,
  String now,
) {
  final id = _requireText(product, 'id');
  if (_isLocalTempProduct(db, id)) {
    return false;
  }
  final name = _requireText(product, 'name');
  final isActive = _requireInt(product, 'is_active', min: 0);
  final qtySnapshot = _requireInt(product, 'qty_snapshot', min: 0);
  final sku = _optionalText(product, 'sku');
  final category = _optionalText(product, 'category');

  final existing = db.select(
    'SELECT 1 FROM catalog_products WHERE id = ? LIMIT 1',
    [id],
  ).isNotEmpty;
  if (existing) {
    db.execute(
      'UPDATE catalog_products SET sku = ?, name = ?, category = ?, '
      'is_active = ?, qty_snapshot = ?, updated_at = ? WHERE id = ?',
      [sku, name, category, isActive, qtySnapshot, now, id],
    );
  } else {
    db.execute(
      'INSERT INTO catalog_products (id, sku, name, category, status, '
      'is_active, qty_snapshot, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, sku, name, category, 'synced', isActive, qtySnapshot, now, now],
    );
  }

  final rawUnits = product['units'];
  if (rawUnits is! List) {
    throw const SyncValidationException('Produk katalog wajib punya "units".');
  }
  for (final entry in rawUnits) {
    if (entry is! Map) {
      throw const SyncValidationException('Satuan katalog harus objek.');
    }
    final unit = Map<String, Object?>.from(entry);
    final unitId = _requireText(unit, 'id');
    final unitName = _requireText(unit, 'name');
    final factor = _requireInt(unit, 'conversion_factor', min: 1);
    final isBase = _requireInt(unit, 'is_base_unit', min: 0);
    final sellPrice = _requireInt(unit, 'sell_price', min: 0);
    final barcode = _optionalText(unit, 'barcode');
    final unitExists = db.select(
      'SELECT 1 FROM catalog_items WHERE id = ? LIMIT 1',
      [unitId],
    ).isNotEmpty;
    if (unitExists) {
      db.execute(
        'UPDATE catalog_items SET product_id = ?, name = ?, barcode = ?, '
        'conversion_factor = ?, is_base_unit = ?, sell_price = ?, '
        'updated_at = ? WHERE id = ?',
        [id, unitName, barcode, factor, isBase, sellPrice, now, unitId],
      );
    } else {
      db.execute(
        'INSERT INTO catalog_items (id, product_id, name, barcode, '
        'conversion_factor, is_base_unit, sell_price, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          unitId,
          id,
          unitName,
          barcode,
          factor,
          isBase,
          sellPrice,
          now,
          now,
        ],
      );
    }
  }
  return true;
}

void _applyCustomer(Database db, Map<String, Object?> customer, String now) {
  final id = _requireText(customer, 'id');
  final name = _requireText(customer, 'name');
  final isActive = _requireInt(customer, 'is_active', min: 0);
  final phone = _optionalText(customer, 'phone');
  final existing = db.select(
    'SELECT 1 FROM catalog_customers WHERE id = ? LIMIT 1',
    [id],
  ).isNotEmpty;
  if (existing) {
    db.execute(
      'UPDATE catalog_customers SET name = ?, phone = ?, is_active = ?, '
      'updated_at = ? WHERE id = ?',
      [name, phone, isActive, now, id],
    );
  } else {
    db.execute(
      'INSERT INTO catalog_customers (id, name, phone, is_active, updated_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [id, name, phone, isActive, now],
    );
  }
}

String _requireText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw SyncValidationException('Katalog wajib memuat "$key" berupa teks.');
  }
  return value;
}

String? _optionalText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw SyncValidationException('"$key" harus teks.');
  }
  return value;
}

int _requireInt(Map<String, Object?> map, String key, {int min = 0}) {
  final value = map[key];
  if (value is! int || value < min) {
    throw SyncValidationException('"$key" harus integer >= $min.');
  }
  return value;
}
