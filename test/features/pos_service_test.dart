import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/features/pos/pos_controller.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;
  late PosService pos;
  late PosController controller;
  late ProductCatalogRow product;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 10));

  setUp(() async {
    directory = createTestDirectory('posarus_pos_service');
    setup = await fastSetup(testPaths(directory));
    products = ProductService(session: setup.session, clock: clock);
    product = products.createProduct(
      CreateProductRequest(
        name: 'Kopi Sachet',
        category: 'Minuman',
        units: const [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8991234567890',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
        openingQty: 10,
        openingTotalValue: 40000,
      ),
    );
    pos = PosService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    controller = PosController(
      service: pos,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  PosCheckoutLine line(int qty) => PosCheckoutLine(
    productId: product.id,
    productUnitId: product.baseUnit!.id,
    qty: qty,
    unitPrice: 5000,
  );

  test(
    'checkout membuat transaksi, struk, dan mengurangi stok sekali',
    () async {
      controller.addProduct(product, product.baseUnit!);
      controller.setQty(0, 2);

      final result = await controller.checkout(
        paidAmount: 20000,
        rejectIfInsufficientStock: false,
      );

      expect(result.totalAmount, 10000);
      expect(result.paidAmount, 20000);
      expect(result.changeAmount, 10000);
      expect(result.reusedExisting, isFalse);
      expect(controller.lines, isEmpty);
      expect(controller.receipt?.invoiceNumber, result.invoiceNumber);
      expect(controller.receipt?.lines.single.qty, 2);
      expect(products.findProduct(product.id)?.stockQty, 8);
      expect(pos.recentTransactions(), hasLength(1));
      expect(pos.recentTransactions().single.isVoided, isFalse);
    },
  );

  test('satuan tambahan memakai harga dan konversi sendiri', () async {
    final dusProduct = products.createProduct(
      const CreateProductRequest(
        name: 'Teh Kotak',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8990000000001',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
          ProductUnitInput(
            name: 'dus',
            barcode: '8990000000002',
            conversionFactor: 12,
            isBaseUnit: false,
            sellPrice: 55000,
          ),
        ],
        openingQty: 24,
        openingTotalValue: 96000,
      ),
    );
    final dusUnit = dusProduct.units.firstWhere((unit) => unit.name == 'dus');

    controller.addProduct(dusProduct, dusUnit);
    final result = await controller.checkout(
      paidAmount: 60000,
      rejectIfInsufficientStock: false,
    );

    expect(result.totalAmount, 55000);
    expect(controller.receipt?.lines.single.unitName, 'dus');
    expect(products.findProduct(dusProduct.id)?.stockQty, 12);
  });

  test('barcode produk nonaktif tidak ditemukan kasir', () {
    products.setProductActive(product.id, false);

    expect(pos.findByBarcode('8991234567890'), isNull);
    expect(pos.searchProducts('Kopi'), isEmpty);
  });

  test(
    'retry payload identik memakai transaksi yang sama (idempoten)',
    () async {
      final first = pos.checkout(
        transactionId: UuidV7Generator(clock: clock).nextId(),
        lines: [line(2)],
        paidAmount: 20000,
      );
      final replay = pos.checkout(
        transactionId: first.transactionId,
        lines: [line(2)],
        paidAmount: 20000,
      );

      expect(replay.reusedExisting, isTrue);
      expect(replay.invoiceNumber, first.invoiceNumber);
      expect(products.findProduct(product.id)?.stockQty, 8);
      expect(pos.recentTransactions(), hasLength(1));
    },
  );

  test('uang kurang ditolak sebelum menyentuh database', () async {
    controller.addProduct(product, product.baseUnit!);

    await expectLater(
      controller.checkout(paidAmount: 1000, rejectIfInsufficientStock: false),
      throwsA(
        isA<PosServiceException>().having(
          (error) => error.message,
          'message',
          contains('kurang dari total'),
        ),
      ),
    );
    expect(products.findProduct(product.id)?.stockQty, 10);
    expect(pos.recentTransactions(), isEmpty);
  });

  test(
    'stok kurang ditolak bila opsi aktif dan draft id tidak berubah',
    () async {
      controller.addProduct(product, product.baseUnit!, qty: 20);
      final draft = controller.draftId;

      await expectLater(
        controller.checkout(
          paidAmount: 200000,
          rejectIfInsufficientStock: true,
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      expect(controller.draftId, draft);
      expect(controller.lines.single.qty, 20);
      expect(products.findProduct(product.id)?.stockQty, 10);
    },
  );

  test('kasir menolak produk tanpa harga jual atau tanpa stok masuk', () {
    final noPrice = products.createProduct(
      const CreateProductRequest(
        name: 'Tanpa Harga',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 0,
          ),
        ],
        openingQty: 5,
        openingTotalValue: 0,
      ),
    );
    expect(
      controller.addProduct(noPrice, noPrice.baseUnit!),
      contains('Harga jual'),
    );

    final noStock = products.createProduct(
      const CreateProductRequest(
        name: 'Tanpa Stok',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 4000,
          ),
        ],
      ),
    );
    expect(
      controller.addProduct(noStock, noStock.baseUnit!),
      contains('belum pernah masuk'),
    );
    expect(controller.lines, isEmpty);
  });

  test('mutasi keranjang memakai draft id baru', () {
    final initial = controller.draftId;
    controller.addProduct(product, product.baseUnit!);
    final afterAdd = controller.draftId;
    controller.setQty(0, 3);
    final afterQty = controller.draftId;
    controller.setUnitPrice(0, 4500);
    final afterPrice = controller.draftId;

    expect(afterAdd, isNot(initial));
    expect(afterQty, isNot(afterAdd));
    expect(afterPrice, isNot(afterQty));
  });

  test('void mengembalikan stok dan void kedua ditolak', () async {
    final sale = pos.checkout(
      transactionId: UuidV7Generator(clock: clock).nextId(),
      lines: [line(2)],
      paidAmount: 20000,
    );

    final voided = pos.voidTransaction(
      transactionId: sale.transactionId,
      reason: 'Salah input',
    );

    expect(voided.mirroredQty, 2);
    expect(products.findProduct(product.id)?.stockQty, 10);
    expect(pos.recentTransactions().single.isVoided, isTrue);
    expect(
      () => pos.voidTransaction(
        transactionId: sale.transactionId,
        reason: 'Ulang',
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('void non-LIFO yang melanggar invarian ditolak dengan pesan jelas', () {
    final empty = products.createProduct(
      const CreateProductRequest(
        name: 'Produk Kosong',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 1000,
          ),
        ],
        openingQty: 1,
        openingTotalValue: 100,
      ),
    );
    final unitId = empty.baseUnit!.id;
    final ids = UuidV7Generator(clock: clock);
    final first = pos.checkout(
      transactionId: ids.nextId(),
      lines: [
        PosCheckoutLine(
          productId: empty.id,
          productUnitId: unitId,
          qty: 1,
          unitPrice: 1000,
        ),
      ],
      paidAmount: 1000,
    );
    pos.checkout(
      transactionId: ids.nextId(),
      lines: [
        PosCheckoutLine(
          productId: empty.id,
          productUnitId: unitId,
          qty: 2,
          unitPrice: 1000,
        ),
      ],
      paidAmount: 2000,
    );

    expect(
      () => pos.voidTransaction(
        transactionId: first.transactionId,
        reason: 'Salah input',
      ),
      throwsA(
        isA<VoidInvariantConflictException>().having(
          (error) => error.message,
          'message',
          contains('void transaksi yang lebih baru'),
        ),
      ),
    );
  });
}
