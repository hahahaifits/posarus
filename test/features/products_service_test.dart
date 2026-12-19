import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/product_service.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;

  setUp(() async {
    directory = createTestDirectory('posarus_products_service');
    setup = await fastSetup(testPaths(directory));
    products = ProductService(session: setup.session);
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  ProductCatalogRow createKopi({
    String name = 'Kopi Sachet',
    String? barcode = '8991234567890',
    int price = 5000,
    int openingQty = 10,
    int openingValue = 40000,
  }) => products.createProduct(
    CreateProductRequest(
      name: name,
      category: 'Minuman',
      units: [
        ProductUnitInput(
          name: 'pcs',
          barcode: barcode,
          conversionFactor: 1,
          isBaseUnit: true,
          sellPrice: price,
        ),
      ],
      openingQty: openingQty,
      openingTotalValue: openingValue,
    ),
  );

  test('membuat produk, satuan, harga, dan stok awal lewat mutasi opening', () {
    final product = createKopi();

    expect(product.name, 'Kopi Sachet');
    expect(product.category, 'Minuman');
    expect(product.isActive, isTrue);
    expect(product.units, hasLength(1));
    expect(product.baseUnit?.sellPrice, 5000);
    expect(product.baseUnit?.barcode, '8991234567890');
    expect(product.stockQty, 10);
    expect(product.stockValue, 40000);
    expect(product.canDeletePermanently, isFalse);

    final movements = setup.session.database.select(
      'SELECT movement_type, qty_delta, value_delta, ref_type '
      'FROM stock_movements WHERE product_id = ?',
      [product.id],
    );
    expect(movements, hasLength(1));
    expect(movements.first['movement_type'], 'opening');
    expect(movements.first['qty_delta'], 10);
    expect(movements.first['value_delta'], 40000);
    expect(movements.first['ref_type'], 'opening');
  });

  test('stok awal gagal membatalkan produk, satuan, mutasi, dan audit', () {
    final db = setup.session.database;
    int count(String table) =>
        db.select('SELECT count(*) AS n FROM $table').first['n'] as int;
    final productsBefore = count('products');
    final unitsBefore = count('product_units');
    final movementsBefore = count('stock_movements');
    final auditBefore = count('audit_log');

    // Gudang default dibuat tidak valid agar validasi
    // `postOpeningStockInTransaction` gagal SETELAH baris master ditulis.
    db.execute("UPDATE warehouses SET id = ' ' WHERE is_default = 1");

    expect(
      () => createKopi(),
      throwsA(
        isA<DomainValidationException>().having(
          (error) => error.message,
          'message',
          contains('warehouseId'),
        ),
      ),
    );

    expect(count('products'), productsBefore);
    expect(count('product_units'), unitsBefore);
    expect(count('stock_movements'), movementsBefore);
    expect(count('audit_log'), auditBefore);
    expect(
      db
          .select(
            'SELECT count(*) AS n FROM audit_log '
            "WHERE event_type = 'product_create'",
          )
          .first['n'],
      0,
    );
  });

  test('barcode duplikat ditolak dengan pesan ramah', () {
    createKopi();

    expect(
      () => products.createProduct(
        const CreateProductRequest(
          name: 'Kopi Lain',
          units: [
            ProductUnitInput(
              name: 'pcs',
              barcode: '8991234567890',
              conversionFactor: 1,
              isBaseUnit: true,
              sellPrice: 6000,
            ),
          ],
        ),
      ),
      throwsA(
        isA<DuplicateBarcodeException>().having(
          (error) => error.message,
          'message',
          contains('Barcode sudah dipakai'),
        ),
      ),
    );
  });

  test('nonaktifkan produk menyembunyikannya dari katalog kasir', () {
    final product = createKopi();

    products.setProductActive(product.id, false);

    final all = products.listProducts();
    final pos = searchPosCatalog(setup.session.database);
    expect(all.single.isActive, isFalse);
    expect(pos, isEmpty);

    products.setProductActive(product.id, true);
    expect(searchPosCatalog(setup.session.database), hasLength(1));
  });

  test('hapus permanen ditolak bila produk sudah punya mutasi stok', () {
    final product = createKopi();

    expect(
      () => products.deleteProduct(product.id),
      throwsA(
        isA<ProductInUseException>().having(
          (error) => error.message,
          'message',
          contains('Nonaktifkan saja'),
        ),
      ),
    );
    expect(products.findProduct(product.id), isNotNull);
  });

  test('hapus permanen berhasil bila produk belum pernah dipakai', () {
    final product = products.createProduct(
      const CreateProductRequest(
        name: 'Produk Baru',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 1000,
          ),
        ],
      ),
    );

    expect(product.canDeletePermanently, isTrue);
    products.deleteProduct(product.id);

    expect(products.findProduct(product.id), isNull);
  });

  test('ubah satuan dan harga jual menyimpan snapshot baru untuk kasir', () {
    final product = createKopi();
    final unit = product.baseUnit!;

    final updated = products.updateProduct(
      product.id,
      UpdateProductRequest(
        name: 'Kopi Susu',
        category: 'Minuman',
        isActive: true,
        units: [
          ProductUnitInput(
            id: unit.id,
            name: 'sachet',
            barcode: '8990000000001',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 7000,
          ),
        ],
      ),
    );

    expect(updated.name, 'Kopi Susu');
    expect(updated.baseUnit?.name, 'sachet');
    expect(updated.baseUnit?.barcode, '8990000000001');
    expect(updated.baseUnit?.sellPrice, 7000);
  });

  test('satuan dasar tidak boleh dihapus saat mengubah produk', () {
    final product = createKopi();
    final unit = product.baseUnit!;

    expect(
      () => products.updateProduct(
        product.id,
        UpdateProductRequest(
          name: product.name,
          isActive: true,
          units: const [],
        ),
      ),
      throwsA(isA<ProductServiceException>()),
    );
    expect(products.findProduct(product.id)?.baseUnit?.id, unit.id);
  });

  test('stok awal negatif dan modal tanpa stok ditolak', () {
    expect(
      () => products.createProduct(
        const CreateProductRequest(
          name: 'Salah',
          units: [
            ProductUnitInput(
              name: 'pcs',
              conversionFactor: 1,
              isBaseUnit: true,
              sellPrice: 0,
            ),
          ],
          openingQty: -1,
        ),
      ),
      throwsA(isA<ProductServiceException>()),
    );
    expect(
      () => products.createProduct(
        const CreateProductRequest(
          name: 'Salah 2',
          units: [
            ProductUnitInput(
              name: 'pcs',
              conversionFactor: 1,
              isBaseUnit: true,
              sellPrice: 0,
            ),
          ],
          openingTotalValue: 1000,
        ),
      ),
      throwsA(isA<ProductServiceException>()),
    );
  });
}
