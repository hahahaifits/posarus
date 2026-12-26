import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/features/stock/stock_controllers.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;
  late StockService stock;
  late ProductCatalogRow product;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 3));

  setUp(() async {
    directory = createTestDirectory('posarus_stock_service');
    setup = await fastSetup(testPaths(directory));
    products = ProductService(session: setup.session, clock: clock);
    stock = StockService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    product = products.createProduct(
      const CreateProductRequest(
        name: 'Kopi Sachet',
        units: [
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
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  String baseUnitId() => product.baseUnit!.id;

  test('restok menambah qty dan nilai modal sekali saja', () {
    final draft = stock.newDraftId();
    final first = stock.purchase(
      purchaseRefId: draft,
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: baseUnitId(),
      warehouseId: setup.warehouseId,
      qty: 5,
      totalAmount: 25000,
    );

    expect(first.reusedExisting, isFalse);
    expect(first.totalAmount, 25000);
    var row = stock.stockRows().single;
    expect(row.stockQty, 15);
    expect(row.stockValue, 65000);
    expect(row.lastCost, 5000);

    final replay = stock.purchase(
      purchaseRefId: draft,
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: baseUnitId(),
      warehouseId: setup.warehouseId,
      qty: 5,
      totalAmount: 25000,
    );

    expect(replay.reusedExisting, isTrue);
    row = stock.stockRows().single;
    expect(row.stockQty, 15);
    expect(row.stockValue, 65000);
  });

  test('restok memperbarui harga jual master dan menyimpan draf', () {
    stock.saveRestockDraft(
      supplier: 'Pemasok Uji',
      warehouseId: setup.warehouseId,
      lines: [
        RestockDraftLine(
          productId: product.id,
          productUnitId: baseUnitId(),
          qty: 4,
          unitCost: 4500,
          sellPrice: 7000,
          note: 'dus penyok',
        ),
      ],
    );
    final draft = stock.loadRestockDraft();
    expect(draft, isNotNull);
    expect(draft!.supplier, 'Pemasok Uji');
    expect(draft.lines.single.qty, 4);
    expect(draft.lines.single.unitCost, 4500);
    expect(draft.lines.single.sellPrice, 7000);
    expect(draft.lines.single.note, 'dus penyok');

    stock.purchaseBatch(
      purchaseRefId: stock.newDraftId(),
      supplierName: 'Pemasok Uji',
      warehouseId: setup.warehouseId,
      lines: [
        StockPurchaseLineInput(
          productId: product.id,
          productUnitId: baseUnitId(),
          qty: 2,
          totalAmount: 10000,
          sellPrice: 7000,
        ),
      ],
    );

    final updated = products.findProduct(product.id);
    expect(updated?.baseUnit?.sellPrice, 7000);
    expect(updated?.baseUnit?.buyPrice, 0);

    stock.clearRestockDraft();
    expect(stock.loadRestockDraft(), isNull);
  });

  test('restok menolak payload tidak valid dan isian berubah', () {
    expect(
      () => stock.purchase(
        purchaseRefId: stock.newDraftId(),
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: baseUnitId(),
        warehouseId: setup.warehouseId,
        qty: 0,
        totalAmount: 10000,
      ),
      throwsA(isA<StockServiceException>()),
    );
    expect(
      () => stock.purchase(
        purchaseRefId: stock.newDraftId(),
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: baseUnitId(),
        warehouseId: setup.warehouseId,
        qty: 1,
        totalAmount: -1,
      ),
      throwsA(isA<StockServiceException>()),
    );

    final draft = stock.newDraftId();
    stock.purchase(
      purchaseRefId: draft,
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: baseUnitId(),
      warehouseId: setup.warehouseId,
      qty: 2,
      totalAmount: 10000,
    );
    expect(
      () => stock.purchase(
        purchaseRefId: draft,
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: baseUnitId(),
        warehouseId: setup.warehouseId,
        qty: 3,
        totalAmount: 15000,
      ),
      throwsA(isA<IdempotencyConflictException>()),
    );
    expect(stock.stockRows().single.stockQty, 12);
  });

  test('koreksi menambah dan mengurangi stok sesuai alasan', () {
    final add = stock.adjust(
      adjustmentRefId: stock.newDraftId(),
      productId: product.id,
      warehouseId: setup.warehouseId,
      qtyDelta: 5,
      reason: 'Temuan barang di gudang',
      unitCost: 4000,
    );

    expect(add.stockQty, 15);
    expect(add.stockValue, 60000);

    final subtract = stock.adjust(
      adjustmentRefId: stock.newDraftId(),
      productId: product.id,
      warehouseId: setup.warehouseId,
      qtyDelta: -3,
      reason: 'Rusak kena air',
    );

    expect(subtract.qtyDelta, -3);
    expect(subtract.stockQty, 12);
    expect(subtract.stockValue, 48000);
    final adjustmentMovement = stock.movements().firstWhere(
      (movement) => movement.movementType == 'adjustment',
    );
    expect(adjustmentMovement.note, 'Rusak kena air');
  });

  test('koreksi menolak qty nol, alasan kosong, dan modal saat mengurangi', () {
    expect(
      () => stock.adjust(
        adjustmentRefId: stock.newDraftId(),
        productId: product.id,
        warehouseId: setup.warehouseId,
        qtyDelta: 0,
        reason: 'Salah hitung',
      ),
      throwsA(isA<StockServiceException>()),
    );
    expect(
      () => stock.adjust(
        adjustmentRefId: stock.newDraftId(),
        productId: product.id,
        warehouseId: setup.warehouseId,
        qtyDelta: 2,
        reason: '   ',
      ),
      throwsA(isA<StockServiceException>()),
    );
    expect(
      () => stock.adjust(
        adjustmentRefId: stock.newDraftId(),
        productId: product.id,
        warehouseId: setup.warehouseId,
        qtyDelta: -1,
        reason: 'Hilang',
        unitCost: 4000,
      ),
      throwsA(isA<StockServiceException>()),
    );
  });

  test('toko dengan satu gudang belum bisa transfer', () {
    expect(stock.activeWarehouses(), hasLength(1));
    expect(stock.hasMultipleWarehouses, isFalse);
  });

  test(
    'transfer memindahkan stok dan retry duplikat dianggap sudah tercatat',
    () {
      final secondWarehouseId = UuidV7Generator(clock: clock).nextId();
      final now = formatUtcIso8601(clock.nowUtc());
      setup.session.database.execute(
        'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
        'updated_at) VALUES (?, ?, 0, 1, ?, ?)',
        [secondWarehouseId, 'Gudang Cabang', now, now],
      );

      expect(stock.hasMultipleWarehouses, isTrue);
      final transferId = stock.newDraftId();
      final outcome = stock.transfer(
        transferId: transferId,
        fromWarehouseId: setup.warehouseId,
        toWarehouseId: secondWarehouseId,
        productId: product.id,
        productUnitId: baseUnitId(),
        qty: 4,
      );

      expect(outcome.alreadyRecorded, isFalse);
      expect(outcome.itemCount, 1);
      expect(
        stock
            .warehouseStock()
            .firstWhere((row) => row.warehouseId == setup.warehouseId)
            .qty,
        6,
      );
      expect(
        stock
            .warehouseStock()
            .firstWhere((row) => row.warehouseId == secondWarehouseId)
            .qty,
        4,
      );
      expect(stock.stockRows().single.stockQty, 10);

      final retry = stock.transfer(
        transferId: transferId,
        fromWarehouseId: setup.warehouseId,
        toWarehouseId: secondWarehouseId,
        productId: product.id,
        productUnitId: baseUnitId(),
        qty: 4,
      );

      expect(retry.alreadyRecorded, isTrue);
      expect(
        stock
            .warehouseStock()
            .firstWhere((row) => row.warehouseId == setup.warehouseId)
            .qty,
        6,
      );
      expect(
        stock
            .warehouseStock()
            .firstWhere((row) => row.warehouseId == secondWarehouseId)
            .qty,
        4,
      );
    },
  );

  test('transfer menolak gudang sama dan qty tidak valid', () {
    expect(
      () => stock.transfer(
        transferId: stock.newDraftId(),
        fromWarehouseId: setup.warehouseId,
        toWarehouseId: setup.warehouseId,
        productId: product.id,
        productUnitId: baseUnitId(),
        qty: 1,
      ),
      throwsA(isA<StockServiceException>()),
    );
    expect(
      () => stock.transfer(
        transferId: stock.newDraftId(),
        fromWarehouseId: setup.warehouseId,
        toWarehouseId: 'gudang-lain',
        productId: product.id,
        productUnitId: baseUnitId(),
        qty: 0,
      ),
      throwsA(isA<StockServiceException>()),
    );
  });

  test('draft controller mempertahankan id saat gagal dan mengganti setelah '
      'sukses atau isian berubah', () async {
    final controller = StockPurchaseController(
      service: stock,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    final initialDraft = controller.draftId;

    await expectLater(
      controller.submit(
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: baseUnitId(),
        warehouseId: setup.warehouseId,
        qty: 0,
        totalAmount: 4000,
      ),
      throwsA(isA<StockServiceException>()),
    );
    expect(controller.draftId, initialDraft);

    controller.markPayloadChanged();
    final changedDraft = controller.draftId;
    expect(changedDraft, isNot(initialDraft));

    await controller.submit(
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: baseUnitId(),
      warehouseId: setup.warehouseId,
      qty: 2,
      totalAmount: 8000,
    );

    expect(controller.draftId, isNot(changedDraft));
    expect(stock.stockRows().single.stockQty, 12);
  });

  test('riwayat mutasi bisa difilter produk dan rentang hari toko', () {
    stock.purchase(
      purchaseRefId: stock.newDraftId(),
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: baseUnitId(),
      warehouseId: setup.warehouseId,
      qty: 1,
      totalAmount: 4000,
    );

    final today = stock.currentStoreDay();
    final todayMovements = stock.movements(
      productId: product.id,
      fromUtc: formatUtcIso8601(stock.storeDayStartUtc(today)),
      toUtc: formatUtcIso8601(stock.storeDayEndUtcExclusive(today)),
    );
    expect(todayMovements, isNotEmpty);
    expect(
      todayMovements.every((movement) => movement.productId == product.id),
      isTrue,
    );
    expect(
      todayMovements.any((movement) => movement.movementType == 'purchase'),
      isTrue,
    );

    final tomorrow = today.add(const Duration(days: 1));
    final empty = stock.movements(
      productId: product.id,
      fromUtc: formatUtcIso8601(stock.storeDayStartUtc(tomorrow)),
      toUtc: formatUtcIso8601(stock.storeDayEndUtcExclusive(tomorrow)),
    );
    expect(empty, isEmpty);
  });
}
