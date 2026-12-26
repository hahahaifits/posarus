/// Facade tulis master produk untuk `lib/features/products/`.
///
/// `features/` tidak boleh mengimpor `core/db/`; seluruh akses database
/// (baca lewat `domain/queries`, tulis di sini) berada di lapisan domain.
/// Stok awal wajib lewat `postOpeningStock` (mutasi `opening`), bukan tulis
/// langsung ke cache `products`.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../queries/product_queries.dart';
import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'post_adjustment.dart';
import 'service_support.dart';
import 'session_guard.dart';
import 'staff_roles.dart';

/// Kesalahan master produk dengan pesan ramah untuk UI.
class ProductServiceException extends DomainException {
  const ProductServiceException(super.message);
}

/// Barcode sudah dipakai satuan lain.
class DuplicateBarcodeException extends ProductServiceException {
  const DuplicateBarcodeException(super.message);
}

/// Produk/satuan sudah dirujuk dokumen atau buku besar.
class ProductInUseException extends ProductServiceException {
  const ProductInUseException(super.message);
}

/// Satu satuan pada formulir produk.
final class ProductUnitInput {
  const ProductUnitInput({
    this.id,
    required this.name,
    this.barcode,
    required this.conversionFactor,
    required this.isBaseUnit,
    required this.sellPrice,
    this.buyPrice = 0,
  });

  /// `null` untuk satuan baru.
  final String? id;
  final String name;
  final String? barcode;
  final int conversionFactor;
  final bool isBaseUnit;

  /// Harga jual master; `0` berarti belum diisi.
  final int sellPrice;

  /// Harga beli master; `0` berarti belum diisi.
  final int buyPrice;
}

/// Permintaan pembuatan produk baru.
final class CreateProductRequest {
  const CreateProductRequest({
    required this.name,
    this.category,
    required this.units,
    this.openingQty = 0,
    this.openingTotalValue = 0,
  });

  final String name;
  final String? category;
  final List<ProductUnitInput> units;
  final int openingQty;
  final int openingTotalValue;
}

/// Permintaan perubahan produk (termasuk daftar satuan final).
final class UpdateProductRequest {
  const UpdateProductRequest({
    required this.name,
    this.category,
    required this.isActive,
    required this.units,
  });

  final String name;
  final String? category;
  final bool isActive;
  final List<ProductUnitInput> units;
}

/// Layanan master produk: daftar, buat, ubah, aktif/nonaktif, hapus.
class ProductService {
  ProductService({required this.session, Clock? clock, UuidV7Generator? ids})
    : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
  }

  final AppSession session;
  final Clock _clock;
  late final UuidV7Generator _ids;

  Database get _db => session.database;

  String get _actorId {
    final id = session.effectiveStaffId;
    if (id == null) {
      throw const ProductServiceException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
      );
    }
    return id;
  }

  /// Daftar produk untuk layar master.
  List<ProductCatalogRow> listProducts({
    String search = '',
    bool includeInactive = true,
  }) {
    requireCapability(session, Capability.manageProducts);
    return listProductCatalog(
      _db,
      search: search,
      includeInactive: includeInactive,
    );
  }

  /// Satu produk atau `null`.
  ProductCatalogRow? findProduct(String productId) {
    requireCapability(session, Capability.manageProducts);
    return readProductCatalog(_db, productId);
  }

  /// Kategori produk tersimpan untuk saran dropdown form produk.
  List<String> categoryNames() {
    requireCapability(session, Capability.manageProducts);
    return listProductCategories(_db);
  }

  /// Gudang default untuk stok awal.
  String? get defaultWarehouseIdValue {
    requireCapability(session, Capability.manageProducts);
    return defaultWarehouseId(_db);
  }

  /// Membuat produk + satuan, lalu mencatat stok awal bila diisi.
  ///
  /// Seluruh penulisan (termasuk mutasi `opening` dan audit) berjalan dalam
  /// satu transaksi: bila stok awal gagal, produk/satuan/audit ikut batal.
  ProductCatalogRow createProduct(CreateProductRequest request) {
    requireCapability(session, Capability.manageProducts);
    final name = _normalizeName(request.name);
    final category = _normalizeOptional(request.category);
    final units = _normalizeUnits(request.units);
    if (request.openingQty < 0) {
      throw const ProductServiceException('Stok awal tidak boleh negatif.');
    }
    if (request.openingTotalValue < 0) {
      throw const ProductServiceException('Total modal tidak boleh negatif.');
    }
    if (request.openingQty == 0 && request.openingTotalValue > 0) {
      throw const ProductServiceException(
        'Total modal hanya diisi bila ada stok awal.',
      );
    }
    final warehouseId = request.openingQty > 0 ? defaultWarehouseId(_db) : null;
    if (request.openingQty > 0 && warehouseId == null) {
      throw const ProductServiceException(
        'Gudang default tidak ditemukan. Buat gudang terlebih dahulu.',
      );
    }

    final productId = _ids.nextId();
    final now = formatUtcIso8601(_clock.nowUtc());
    try {
      _db.inTransaction(() {
        _db.execute(
          'INSERT INTO products (id, sku, name, category, is_active, '
          'cost_known, stock_qty, stock_value, last_cost, created_at, '
          'updated_at) VALUES (?, NULL, ?, ?, 1, 0, 0, 0, 0, ?, ?)',
          [productId, name, category, now, now],
        );
        for (final unit in units) {
          _insertUnit(productId: productId, unit: unit, now: now);
        }
        insertAuditLog(
          _db,
          ids: _ids,
          eventType: 'product_create',
          entityType: 'product',
          entityId: productId,
          actorId: _actorId,
          approvedBy: null,
          details: canonicalJson({
            'name': name,
            'category': category,
            'units': [
              for (final unit in units)
                {
                  'name': unit.name,
                  'conversion_factor': unit.conversionFactor,
                  'is_base_unit': unit.isBaseUnit,
                  'sell_price': unit.sellPrice,
                  'buy_price': unit.buyPrice,
                },
            ],
          }),
          createdAt: now,
        );
        if (request.openingQty > 0) {
          postOpeningStockInTransaction(
            _db,
            PostOpeningRequest(
              openingRefId: _ids.nextId(),
              warehouseId: warehouseId!,
              productId: productId,
              qty: request.openingQty,
              totalValue: request.openingTotalValue,
              createdBy: _actorId,
              note: 'Stok awal dari master produk',
            ),
            clock: _clock,
            ids: _ids,
          );
        }
      });
    } on SqliteException catch (error) {
      _rethrowFriendlySqlite(error);
    }

    final created = readProductCatalog(_db, productId);
    if (created == null) {
      throw const ProductServiceException('Produk gagal dibaca ulang.');
    }
    return created;
  }

  /// Mengubah data produk, satuan, dan status aktif.
  ProductCatalogRow updateProduct(
    String productId,
    UpdateProductRequest request,
  ) {
    requireCapability(session, Capability.manageProducts);
    final existing = readProductCatalog(_db, productId);
    if (existing == null) {
      throw const ProductNotFoundException();
    }
    final name = _normalizeName(request.name);
    final category = _normalizeOptional(request.category);
    final units = _normalizeUnits(request.units);
    final existingIds = {for (final unit in existing.units) unit.id};
    final inputIds = <String>{
      for (final unit in units)
        if (unit.id != null) unit.id!,
    };
    for (final id in inputIds) {
      if (!existingIds.contains(id)) {
        throw const ProductServiceException(
          'Satuan yang diubah tidak ditemukan. Muat ulang halaman.',
        );
      }
    }
    final baseUnit = existing.baseUnit;
    if (baseUnit != null && !inputIds.contains(baseUnit.id)) {
      throw const ProductServiceException(
        'Satuan dasar tidak boleh dihapus. Nonaktifkan produk bila tidak '
        'dipakai lagi.',
      );
    }
    final now = formatUtcIso8601(_clock.nowUtc());
    try {
      _db.inTransaction(() {
        _db.execute(
          'UPDATE products SET name = ?, category = ?, is_active = ?, '
          'updated_at = ? WHERE id = ?',
          [name, category, request.isActive ? 1 : 0, now, productId],
        );
        // Reset dulu agar pergantian satuan dasar tidak menabrak indeks unik
        // parsial "satu unit dasar per produk" saat urutan input berubah.
        _db.execute(
          'UPDATE product_units SET is_base_unit = 0 WHERE product_id = ?',
          [productId],
        );
        for (final unit in units) {
          final unitId = unit.id;
          if (unitId == null) {
            _insertUnit(productId: productId, unit: unit, now: now);
          } else {
            _db.execute(
              'UPDATE product_units SET name = ?, barcode = ?, '
              'conversion_factor = ?, is_base_unit = ?, sell_price = ?, '
              'buy_price = ?, updated_at = ? WHERE id = ? AND product_id = ?',
              [
                unit.name,
                unit.barcode,
                unit.conversionFactor,
                unit.isBaseUnit ? 1 : 0,
                unit.sellPrice,
                unit.buyPrice,
                now,
                unitId,
                productId,
              ],
            );
          }
        }
        for (final removedId in existingIds.difference(inputIds)) {
          if (unitHasReferences(_db, removedId)) {
            throw const ProductInUseException(
              'Satuan ini sudah dipakai transaksi/transfer. Nonaktifkan produk '
              'atau biarkan satuannya.',
            );
          }
          _db.execute('DELETE FROM product_units WHERE id = ?', [removedId]);
        }
        insertAuditLog(
          _db,
          ids: _ids,
          eventType: 'product_update',
          entityType: 'product',
          entityId: productId,
          actorId: _actorId,
          approvedBy: null,
          details: canonicalJson({
            'name': name,
            'category': category,
            'is_active': request.isActive,
            'unit_count': units.length,
          }),
          createdAt: now,
        );
      });
    } on SqliteException catch (error) {
      _rethrowFriendlySqlite(error);
    }

    final updated = readProductCatalog(_db, productId);
    if (updated == null) {
      throw const ProductServiceException('Produk gagal dibaca ulang.');
    }
    return updated;
  }

  /// Menonaktifkan atau mengaktifkan produk.
  void setProductActive(String productId, bool active) {
    requireCapability(session, Capability.manageProducts);
    final existing = readProductCatalog(_db, productId);
    if (existing == null) {
      throw const ProductNotFoundException();
    }
    final now = formatUtcIso8601(_clock.nowUtc());
    _db.inTransaction(() {
      _db.execute(
        'UPDATE products SET is_active = ?, updated_at = ? WHERE id = ?',
        [active ? 1 : 0, now, productId],
      );
      insertAuditLog(
        _db,
        ids: _ids,
        eventType: active ? 'product_activate' : 'product_deactivate',
        entityType: 'product',
        entityId: productId,
        actorId: _actorId,
        approvedBy: null,
        details: canonicalJson({'is_active': active}),
        createdAt: now,
      );
    });
  }

  /// Menghapus produk permanen hanya bila belum dirujuk buku besar/dokumen.
  void deleteProduct(String productId) {
    requireCapability(session, Capability.deleteProductPermanently);
    final existing = readProductCatalog(_db, productId);
    if (existing == null) {
      throw const ProductNotFoundException();
    }
    if (productHasReferences(_db, productId)) {
      throw const ProductInUseException(
        'Produk sudah punya riwayat stok/transaksi, jadi tidak bisa dihapus '
        'permanen. Nonaktifkan saja agar hilang dari kasir.',
      );
    }
    final now = formatUtcIso8601(_clock.nowUtc());
    _db.inTransaction(() {
      insertAuditLog(
        _db,
        ids: _ids,
        eventType: 'product_delete',
        entityType: 'product',
        entityId: productId,
        actorId: _actorId,
        approvedBy: null,
        details: canonicalJson({'name': existing.name}),
        createdAt: now,
      );
      _db.execute('DELETE FROM products WHERE id = ?', [productId]);
    });
  }

  void _insertUnit({
    required String productId,
    required ProductUnitInput unit,
    required String now,
  }) {
    _db.execute(
      'INSERT INTO product_units (id, product_id, name, barcode, '
      'conversion_factor, is_base_unit, sell_price, buy_price, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _ids.nextId(),
        productId,
        unit.name,
        unit.barcode,
        unit.conversionFactor,
        unit.isBaseUnit ? 1 : 0,
        unit.sellPrice,
        unit.buyPrice,
        now,
        now,
      ],
    );
  }

  String _normalizeName(String value) {
    final name = value.trim();
    if (name.isEmpty) {
      throw const ProductServiceException('Nama produk wajib diisi.');
    }
    if (name.length > 80) {
      throw const ProductServiceException('Nama produk maksimal 80 karakter.');
    }
    return name;
  }

  String? _normalizeOptional(String? value) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return null;
    if (text.length > 60) {
      throw const ProductServiceException('Kategori maksimal 60 karakter.');
    }
    return text;
  }

  List<ProductUnitInput> _normalizeUnits(List<ProductUnitInput> units) {
    if (units.isEmpty) {
      throw const ProductServiceException(
        'Minimal satu satuan produk wajib diisi.',
      );
    }
    var baseCount = 0;
    final barcodes = <String>{};
    final normalized = <ProductUnitInput>[];
    for (final unit in units) {
      final name = unit.name.trim();
      if (name.isEmpty) {
        throw const ProductServiceException('Nama satuan wajib diisi.');
      }
      if (name.length > 40) {
        throw const ProductServiceException(
          'Nama satuan maksimal 40 karakter.',
        );
      }
      if (unit.conversionFactor <= 0) {
        throw const ProductServiceException('Isi satuan harus lebih dari 0.');
      }
      if (unit.sellPrice < 0) {
        throw const ProductServiceException('Harga jual tidak boleh negatif.');
      }
      if (unit.buyPrice < 0) {
        throw const ProductServiceException('Harga beli tidak boleh negatif.');
      }
      if (unit.isBaseUnit) {
        baseCount += 1;
        if (unit.conversionFactor != 1) {
          throw const ProductServiceException('Satuan dasar wajib berisi 1.');
        }
      }
      final barcode = unit.barcode?.trim();
      final normalizedBarcode = barcode == null || barcode.isEmpty
          ? null
          : barcode;
      if (normalizedBarcode != null && !barcodes.add(normalizedBarcode)) {
        throw const DuplicateBarcodeException(
          'Barcode yang sama dipakai lebih dari satu satuan.',
        );
      }
      normalized.add(
        ProductUnitInput(
          id: unit.id,
          name: name,
          barcode: normalizedBarcode,
          conversionFactor: unit.conversionFactor,
          isBaseUnit: unit.isBaseUnit,
          sellPrice: unit.sellPrice,
          buyPrice: unit.buyPrice,
        ),
      );
    }
    if (baseCount != 1) {
      throw const ProductServiceException(
        'Tepat satu satuan harus menjadi satuan dasar.',
      );
    }
    return normalized;
  }

  Never _rethrowFriendlySqlite(SqliteException error) {
    final message = error.message.toLowerCase();
    if (message.contains('unique constraint failed') &&
        message.contains('product_units.barcode')) {
      throw const DuplicateBarcodeException(
        'Barcode sudah dipakai satuan lain. Gunakan barcode berbeda.',
      );
    }
    throw ProductServiceException(
      'Data produk gagal disimpan. Periksa isian lalu coba lagi.',
    );
  }
}

/// Produk tidak ditemukan (mis. sudah dihapus di perangkat lain).
class ProductNotFoundException extends ProductServiceException {
  const ProductNotFoundException() : super('Produk tidak ditemukan.');
}
