import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/domain/services/receipt_template.dart';
import 'package:kasir_app/domain/sync/catalog_sync.dart';
import 'package:kasir_app/domain/sync/sync_errors.dart';

import '../_support.dart';
import '../cw_support.dart';
import 'sync_support.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_catalog_sync_test_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('snapshot katalog tidak memuat nilai persediaan/modal', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);

    final snapshot = buildCatalogSnapshot(db);
    expect(snapshot.products, hasLength(1));
    expect(snapshot.products.first.id, 'p-indomie');
    expect(snapshot.products.first.units, hasLength(2));
    expect(
      snapshot.products.first.units
          .firstWhere((unit) => unit.id == 'u-indomie-pcs')
          .sellPrice,
      3500,
    );
    expect(snapshot.customers, isEmpty);

    final payload = snapshot.toPayload();
    final text = String.fromCharCodes(payload);
    expect(text.contains('stock_value'), isFalse);
    expect(text.contains('last_cost'), isFalse);
    expect(text.contains('cost_known'), isFalse);
    expect(text.contains('qty_snapshot'), isTrue);
  });

  test('terapkan snapshot ke berkas temp + versi katalog naik', () {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    final snapshot = buildCatalogSnapshot(main);

    final temp = openCwDb('${dir.path}/cashier.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');

    final result = applyCatalogPayload(temp, snapshot.toPayload());
    expect(result.catalogVersion, 0);
    expect(result.productCount, 1);
    expect(result.purgedEvents, 0);
    expect(
      temp.select('SELECT name, qty_snapshot FROM catalog_products').first,
      containsPair('name', 'Indomie Goreng'),
    );
    expect(
      temp
          .select(
            'SELECT sell_price FROM catalog_items WHERE id = ?',
            ['u-indomie-pcs'],
          )
          .first['sell_price'],
      3500,
    );
    expect(
      readTemporarySetting(temp, 'catalog_version'),
      '0',
    );

    main.execute(
      'INSERT INTO settings (id, "key", value, updated_at) '
      "VALUES ('set-catalog', 'catalog_version', '11', ?)",
      ['2026-12-22T00:00:00.000Z'],
    );
    final next = buildCatalogSnapshot(main);
    applyCatalogPayload(temp, next.toPayload());
    expect(readTemporarySetting(temp, 'catalog_version'), '11');
  });

  test('zona waktu katalog dipakai POS walau berkas belum pernah diisi', () async {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    final snapshot = buildCatalogSnapshot(main);
    expect(snapshot.storeTimezone, 'Asia/Jakarta');

    final path = '${dir.path}/cashier_tz.db';
    final temp = openCwDb(path);
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    temp.execute('DELETE FROM local_settings WHERE "key" = ?', [
      'store_timezone',
    ]);
    writeTemporarySetting(
      temp,
      key: 'device_id',
      value: 'dev-ksr',
      updatedAt: cwFixtureTime,
    );
    writeTemporarySetting(
      temp,
      key: 'warehouse_id',
      value: 'wh-01',
      updatedAt: cwFixtureTime,
    );
    temp.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-ksr', 'Kasir', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );

    applyCatalogPayload(temp, snapshot.toPayload());
    expect(readTemporarySetting(temp, 'store_timezone'), 'Asia/Jakarta');

    final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));
    final facade = CwPosFacade(
      temp: CwTempDb(role: 'cashier', path: path, database: temp),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );
    expect(facade.businessDateNow(), '2026-12-23');
    final products = facade.catalog(sellableOnly: true);
    expect(products, hasLength(1));
    expect(products.single.name, 'Indomie Goreng');

    final sale = await facade.sell(
      staffId: 'st-ksr',
      paymentMethod: 'cash',
      paidAmount: 10000,
      lines: const [
        CwCartLine(productId: 'p-indomie', unitId: 'u-indomie-pcs', qty: 1),
      ],
    );
    expect(sale.totalAmount, 3500);
    expect(sale.changeAmount, 6500);
  });

  test('sent_events memangkas antrean hanya setelah tercatat', () {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const closingId = '00000000-0000-7000-8000-0000000000c1';
    const eventId = '00000000-0000-7000-8000-0000000000c2';
    const t = '2026-12-23T05:00:00.000Z';
    main.execute(
      'INSERT INTO batch_closings (id, business_date, status, opened_by, '
      'approved_by, applied_at, event_count, device_count, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?, ?)',
      [closingId, syncBusinessDate, 'applied', 'adm', 'adm', t, t, t],
    );
    main.execute(
      'INSERT INTO applied_events (event_id, device_id, event_type, '
      'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, 1, ?)',
      [eventId, 'dev-ksr', 'sale', closingId, t],
    );

    final temp = openCwDb('${dir.path}/warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    temp.execute(
      'INSERT INTO pending_events (event_id, device_id, event_type, '
      'business_date, created_at, recorded_at, warehouse_id, staff_id, '
      'invoice_number, payment_method, total_amount, paid_amount, '
      'change_amount, payload_sha256) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '
      '?, ?, ?, ?)',
      [
        eventId,
        'dev-ksr',
        'sale',
        syncBusinessDate,
        t,
        t,
        'wh-01',
        'siti',
        'KSR1-261223-0009',
        'cash',
        3500,
        3500,
        0,
        syncPayloadHash(eventId),
      ],
    );
    temp.execute(
      'INSERT INTO pending_event_lines (event_id, line_no, product_id, '
      'unit_id, conversion_factor, qty, unit_price, line_total) '
      'VALUES (?, 1, ?, ?, 1, 1, 3500, 3500)',
      [eventId, 'p-indomie', 'u-indomie-pcs'],
    );

    final snapshot = buildCatalogSnapshot(
      main,
      sentEventIds: const [eventId],
      closingId: closingId,
      sentAt: t,
    );
    final result = applyCatalogPayload(temp, snapshot.toPayload());
    expect(result.purgedEvents, 1);
    expect(
      temp.select('SELECT COUNT(*) AS c FROM pending_events').first['c'],
      0,
    );
    expect(
      temp.select('SELECT COUNT(*) AS c FROM pending_event_lines').first['c'],
      0,
    );
    expect(
      temp.select('SELECT closing_id FROM sent_events').first['closing_id'],
      closingId,
    );
  });

  test('usulan local_temp tidak ditimpa katalog resmi', () {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);

    final temp = openCwDb('${dir.path}/warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    seedCwCatalog(
      temp,
      productId: 'p-temp',
      unitId: 'u-local',
      name: 'Usulan lokal',
      status: 'local_temp',
    );

    final snapshot = buildCatalogSnapshot(main);
    final result = applyCatalogPayload(temp, snapshot.toPayload());
    expect(result.productCount, 1, reason: 'Produk resmi tetap masuk.');
    final row = temp
        .select('SELECT status, name FROM catalog_products WHERE id = ?', [
          'p-temp',
        ])
        .first;
    expect(row['status'], 'local_temp');
    expect(row['name'], 'Usulan lokal');
    expect(
      temp.select('SELECT COUNT(*) AS c FROM catalog_products').first['c'],
      2,
    );
  });

  test('sent_events wajib berasal dari batch yang sama', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    expect(
      () => buildCatalogSnapshot(
        db,
        sentEventIds: const ['00000000-0000-7000-8000-0000000000ff'],
        closingId: '00000000-0000-7000-8000-0000000000c1',
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('payload rusak ditolak sebelum menulis apa pun', () {
    final temp = openCwDb('${dir.path}/cashier.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    expect(
      () => applyCatalogPayload(temp, Uint8List.fromList([1, 2, 3])),
      throwsA(isA<SyncValidationException>()),
    );
    expect(
      temp.select('SELECT COUNT(*) AS c FROM catalog_products').first['c'],
      0,
    );
  });

  test('segel paket katalog balik lalu impor ke berkas temp', () async {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const closingId = '00000000-0000-7000-8000-0000000000c1';
    const eventId = '00000000-0000-7000-8000-0000000000c2';
    const t = '2026-12-23T05:00:00.000Z';
    main.execute(
      'INSERT INTO batch_closings (id, business_date, status, opened_by, '
      'approved_by, applied_at, event_count, device_count, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?, ?)',
      [closingId, syncBusinessDate, 'applied', 'adm', 'adm', t, t, t],
    );
    main.execute(
      'INSERT INTO applied_events (event_id, device_id, event_type, '
      'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, 1, ?)',
      [eventId, 'dev-ksr', 'sale', closingId, t],
    );
    main.execute(
      "UPDATE paired_devices SET sign_public_key = ?, paired_at = ? "
      "WHERE id = 'dev-ksr'",
      ['c' * 64, t],
    );

    final days = listCatalogReturnDays(main, deviceId: 'dev-ksr');
    expect(days, hasLength(1));
    expect(days.single.businessDate, syncBusinessDate);
    expect(days.single.eventCount, 1);

    final ownerKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 9) & 0xFF),
    );
    addTearDown(ownerKey.destroy);
    final packet = await sealCatalogPacketForDevice(
      main,
      closingId: closingId,
      deviceId: 'dev-ksr',
      ownerKey: ownerKey,
      appVersion: '1.2.0-test',
      clock: Clock.fixed(DateTime.utc(2026, 12, 23, 6)),
    );
    expect(packet.deviceCode, 'KSR1');
    expect(packet.eventCount, 1);

    final temp = openCwDb('${dir.path}/cashier-return.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    temp.execute(
      'INSERT INTO pending_events (event_id, device_id, event_type, '
      'business_date, created_at, recorded_at, warehouse_id, staff_id, '
      'invoice_number, payment_method, total_amount, paid_amount, '
      'change_amount, payload_sha256) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '
      '?, ?, ?, ?)',
      [
        eventId,
        'dev-ksr',
        'sale',
        syncBusinessDate,
        t,
        t,
        'wh-01',
        'siti',
        'KSR1-261223-0009',
        'cash',
        3500,
        3500,
        0,
        syncPayloadHash(eventId),
      ],
    );

    final applied = await importCatalogPacket(
      temp,
      packet.bytes,
      ownerSignPublicKey: hexToBytes(ownerKey.publicKeyHex),
      pairingSecret: hexToBytes('a' * 64),
      deviceId: 'dev-ksr',
      clock: Clock.fixed(DateTime.utc(2026, 12, 23, 6)),
    );
    expect(applied.businessDate, syncBusinessDate);
    expect(applied.eventCount, 1);
    expect(applied.purgedEvents, 1);
    expect(applied.productCount, 1);
    expect(readTemporarySetting(temp, 'catalog_version'), '0');

    // Impor ulang paket yang sama tidak boleh bentrok di `sent_events`.
    final again = await importCatalogPacket(
      temp,
      packet.bytes,
      ownerSignPublicKey: hexToBytes(ownerKey.publicKeyHex),
      pairingSecret: hexToBytes('a' * 64),
      deviceId: 'dev-ksr',
    );
    expect(again.purgedEvents, 0);
    expect(
      temp.select('SELECT COUNT(*) AS c FROM sent_events').first['c'],
      1,
    );
  });

  test('katalog terkini bisa diantar tanpa Tutup Buku', () async {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const t = '2026-12-23T05:00:00.000Z';
    main.execute(
      "UPDATE paired_devices SET sign_public_key = ?, paired_at = ? "
      "WHERE id = 'dev-ksr'",
      ['c' * 64, t],
    );

    final ownerKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 7) & 0xFF),
    );
    addTearDown(ownerKey.destroy);

    final packet = await sealBootstrapCatalogPacketForDevice(
      main,
      deviceId: 'dev-ksr',
      ownerKey: ownerKey,
      appVersion: '1.2.0-test',
      businessDate: '2026-12-24',
      clock: Clock.fixed(DateTime.utc(2026, 12, 24, 3)),
    );
    expect(packet.deviceCode, 'KSR1');
    expect(packet.businessDate, '2026-12-24');
    expect(packet.eventCount, 0);

    final temp = openCwDb('${dir.path}/cashier-bootstrap.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    final applied = await importCatalogPacket(
      temp,
      packet.bytes,
      ownerSignPublicKey: hexToBytes(ownerKey.publicKeyHex),
      pairingSecret: hexToBytes('a' * 64),
      deviceId: 'dev-ksr',
      clock: Clock.fixed(DateTime.utc(2026, 12, 24, 3)),
    );
    expect(applied.businessDate, '2026-12-24');
    expect(applied.eventCount, 0);
    expect(applied.productCount, 1);
    expect(applied.purgedEvents, 0);
    expect(
      temp.select('SELECT COUNT(*) AS c FROM catalog_items').first['c'],
      isPositive,
    );
  });

  test('paket katalog membawa identitas toko dan tampilan struk', () {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const t = '2026-12-22T00:00:00.000Z';
    void write(String key, String value) {
      main.execute(
        'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?) '
        'ON CONFLICT("key") DO UPDATE SET value = excluded.value, '
        'updated_at = excluded.updated_at',
        ['set-receipt-$key', key, value, t],
      );
    }

    write('store_name', 'Warung Ari');
    write('store_address', 'Jl. Merdeka 1');
    write('store_phone', '6281234567890');
    write('store_email', 'toko@example.com');
    write('store_link', 'warungari.id');
    write('receipt_footer', 'Terima kasih sudah mampir.');
    write('receipt_title', 'NOTA WARUNG');
    write('receipt_accent_color', '#2E7D32');
    write('receipt_header_fields', 'store_name,store_address');
    write('receipt_meta_order', 'cashier_first');
    write('receipt_footer_fields', 'note,store_phone');

    final snapshot = buildCatalogSnapshot(main);
    expect(snapshot.receiptProfile.storeName, 'Warung Ari');
    expect(snapshot.receiptProfile.identity.address, 'Jl. Merdeka 1');
    final payloadText = String.fromCharCodes(snapshot.toPayload());
    expect(payloadText, contains('Warung Ari'));
    expect(payloadText, contains('NOTA WARUNG'));

    final path = '${dir.path}/cashier-receipt.db';
    final temp = openCwDb(path);
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    applyCatalogPayload(temp, snapshot.toPayload());

    expect(readTemporarySetting(temp, 'store_name'), 'Warung Ari');
    expect(readTemporarySetting(temp, 'receipt_title'), 'NOTA WARUNG');

    final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));
    final facade = CwPosFacade(
      temp: CwTempDb(role: 'cashier', path: path, database: temp),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );
    expect(facade.storeName, 'Warung Ari');
    final identity = facade.receiptIdentity;
    expect(identity.address, 'Jl. Merdeka 1');
    expect(identity.phone, '6281234567890');
    expect(identity.email, 'toko@example.com');
    expect(identity.link, 'warungari.id');
    expect(identity.footer, 'Terima kasih sudah mampir.');
    final template = facade.receiptTemplate;
    expect(template.title, 'NOTA WARUNG');
    expect(template.accentColor, 0xFF2E7D32);
    expect(template.metaOrder, ReceiptMetaOrder.cashierFirst);
    expect(template.headerFields, [
      ReceiptHeaderField.storeName,
      ReceiptHeaderField.storeAddress,
    ]);
    expect(template.footerFields, [
      ReceiptFooterField.note,
      ReceiptFooterField.storePhone,
    ]);
  });

  test('paket katalog untuk perangkat lain ditolak', () async {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const closingId = '00000000-0000-7000-8000-0000000000c1';
    const eventId = '00000000-0000-7000-8000-0000000000c2';
    const t = '2026-12-23T05:00:00.000Z';
    main.execute(
      'INSERT INTO batch_closings (id, business_date, status, opened_by, '
      'approved_by, applied_at, event_count, device_count, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?, ?)',
      [closingId, syncBusinessDate, 'applied', 'adm', 'adm', t, t, t],
    );
    main.execute(
      'INSERT INTO applied_events (event_id, device_id, event_type, '
      'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, 1, ?)',
      [eventId, 'dev-ksr', 'sale', closingId, t],
    );
    main.execute(
      "UPDATE paired_devices SET sign_public_key = ?, paired_at = ? "
      "WHERE id = 'dev-ksr'",
      ['c' * 64, t],
    );
    final ownerKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 11) & 0xFF),
    );
    addTearDown(ownerKey.destroy);
    final packet = await sealCatalogPacketForDevice(
      main,
      closingId: closingId,
      deviceId: 'dev-ksr',
      ownerKey: ownerKey,
      appVersion: '1.2.0-test',
    );

    final temp = openCwDb('${dir.path}/warehouse-return.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    await expectLater(
      importCatalogPacket(
        temp,
        packet.bytes,
        ownerSignPublicKey: hexToBytes(ownerKey.publicKeyHex),
        pairingSecret: hexToBytes('a' * 64),
        deviceId: 'dev-gdg',
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });
}
