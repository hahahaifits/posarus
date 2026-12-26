import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/db/migrations/v001_init.dart';
import 'package:kasir_app/core/db/migrations/v002_product_price.dart';
import 'package:kasir_app/core/db/migrations/v003_customer_phone.dart';
import 'package:kasir_app/core/db/migrations/v004_staff_roles.dart';
import 'package:kasir_app/core/db/migrations/v005_sync_staging.dart';
import 'package:kasir_app/core/db/migrations/v006_soft_delete.dart';
import 'package:kasir_app/core/db/migrations/v007_purchases.dart';
import 'package:kasir_app/core/db/migrations/v008_buy_price_and_draft.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

const String _t = fixtureTime;

void main() {
  late Database db;

  setUp(() {
    db = openMigratedInMemory();
    seedFixture(db);
  });

  tearDown(() => db.close());

  group('struktur skema', () {
    test('1. 25 tabel ada dan semuanya STRICT', () {
      const expectedTables = {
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
        'paired_devices',
        'batch_closings',
        'staging_events',
        'staging_event_lines',
        'staging_products',
        'staging_product_units',
        'temp_entity_aliases',
        'applied_events',
        'suppliers',
        'purchases',
        'purchase_items',
        'restock_draft_meta',
        'restock_draft_lines',
      };
      final rows = db.select(
        "SELECT name, sql FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      );
      final names = {for (final row in rows) row['name'] as String};
      expect(names, expectedTables);
      expect(rows, hasLength(25));
      for (final row in rows) {
        expect(
          (row['sql'] as String).toUpperCase(),
          contains('STRICT'),
          reason: 'Tabel ${row['name']} bukan STRICT.',
        );
      }
    });

    test('2. 21 indeks wajib ada', () {
      const expected = {
        'idx_product_units_one_base_per_product',
        'idx_product_units_product_id',
        'idx_warehouses_one_default',
        'idx_customers_phone',
        'idx_stock_movements_product_warehouse_created_at',
        'idx_stock_movements_ref_id',
        'idx_transactions_created_at_status',
        'idx_transaction_items_transaction_id',
        'idx_transaction_items_product_id',
        'idx_stock_transfer_items_transfer_id',
        'idx_audit_log_created_at',
        'idx_audit_log_entity',
        'idx_staging_product_units_barcode',
        'idx_staging_product_units_one_base',
        'idx_batch_closings_business_date',
        'idx_staging_events_status_business_date',
        'idx_applied_events_device',
        'idx_staff_users_live_name',
        'idx_purchases_business_date',
        'idx_purchases_supplier_id',
        'idx_purchase_items_product_id',
      };
      final rows = db.select(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'index' AND name NOT LIKE 'sqlite_%'",
      );
      final names = {for (final row in rows) row['name'] as String};
      expect(names, expected);
    });

    test('3. 26 trigger imutabilitas ada', () {
      const expected = {
        'trg_stock_movements_reject_update',
        'trg_stock_movements_reject_delete',
        'trg_transactions_only_void',
        'trg_transactions_reject_delete',
        'trg_transaction_items_reject_update',
        'trg_transaction_items_reject_delete',
        'trg_stock_transfers_completed_reject_update',
        'trg_stock_transfers_completed_reject_delete',
        'trg_stock_transfer_items_completed_reject_insert',
        'trg_stock_transfer_items_completed_reject_update',
        'trg_stock_transfer_items_completed_reject_delete',
        'trg_audit_log_reject_update',
        'trg_audit_log_reject_delete',
        'trg_paired_devices_restrict_update',
        'trg_staging_events_reject_delete',
        'trg_temp_entity_aliases_reject_update',
        'trg_temp_entity_aliases_reject_delete',
        'trg_applied_events_reject_update',
        'trg_applied_events_reject_delete',
        'trg_staff_users_reject_delete',
        'trg_staff_users_deleted_at_once',
        'trg_paired_devices_reject_delete',
        'trg_purchases_reject_update',
        'trg_purchases_reject_delete',
        'trg_purchase_items_reject_update',
        'trg_purchase_items_reject_delete',
      };
      final rows = db.select(
        "SELECT name FROM sqlite_master WHERE type = 'trigger'",
      );
      final names = {for (final row in rows) row['name'] as String};
      expect(names, expected);
      expect(names, hasLength(26));
    });

    test(
      '4. DDL v001-v008 identik dengan docs/schema_v2.sql',
      () {
        final file = File('docs/schema_v2.sql');
        expect(file.existsSync(), isTrue);
        final expected = parseSchemaStatements(file.readAsStringSync())
            .map(normalizeSql)
            .toList();
        final actual = [
          ...v001Statements,
          ...v002Statements,
          ...v003Statements,
          ...v004Statements,
          ...v005Statements,
          ...v006Statements,
          ...v007Statements,
          ...v008Statements,
        ].map(normalizeSql).toList();

        expect(actual, hasLength(expected.length));
        for (var i = 0; i < expected.length; i++) {
          expect(
            actual[i],
            expected[i],
            reason: 'Statement #${i + 1} berbeda dari docs/schema_v2.sql.',
          );
        }
      },
    );

    test('5. foreign_key_check kosong dan integrity_check ok', () {
      expect(foreignKeyViolations(db), isEmpty);
      final result = db.select('PRAGMA integrity_check').first.columnAt(0);
      expect(result, 'ok');
    });
  });

  group('lapisan master', () {
    test('6. products: invarian qty <= 0 => stock_value = 0', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO products (id, name, stock_qty, stock_value, '
          'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
          ['bad1', 'Bad', 0, 5, _t, _t],
        ),
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO products (id, name, stock_qty, stock_value, '
          'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
          ['bad2', 'Bad', -1, 1, _t, _t],
        ),
      );
      db.execute(
        'INSERT INTO products (id, name, stock_qty, stock_value, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
        ['ok0', 'Zero', 0, 0, _t, _t],
      );
    });

    test('7. products: nilai non-negatif dan flag domain 0/1', () {
      for (final values in const [
        ['vneg', 0, -1, 0, 1, 0],
        ['lneg', 0, 0, -1, 1, 0],
        ['ia2', 0, 0, 0, 2, 0],
        ['ck2', 0, 0, 0, 1, 2],
      ]) {
        expectSqliteFailure(
          () => db.execute(
            'INSERT INTO products (id, name, stock_qty, stock_value, '
            'last_cost, is_active, cost_known, created_at, updated_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              values[0],
              'Bad',
              values[1],
              values[2],
              values[3],
              values[4],
              values[5],
              _t,
              _t,
            ],
          ),
          messageContains: 'CHECK',
        );
      }
    });

    test('8. products: sku UNIQUE', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO products (id, sku, name, created_at, updated_at) '
          'VALUES (?, ?, ?, ?, ?)',
          ['dup', 'SKU-1', 'Duplikat', _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
    });

    test('9. product_units: FK produk ON DELETE CASCADE', () {
      db.execute(
        'INSERT INTO products (id, name, created_at, updated_at) '
        'VALUES (?, ?, ?, ?)',
        ['pdel', 'Akan Dihapus', _t, _t],
      );
      db.execute(
        'INSERT INTO product_units (id, product_id, name, conversion_factor, '
        'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['udel', 'pdel', 'pcs', 1, 1, _t, _t],
      );
      db.execute("DELETE FROM products WHERE id = 'pdel'");
      final count =
          db
                  .select(
                    "SELECT count(*) AS n FROM product_units WHERE id = 'udel'",
                  )
                  .first['n']
              as int;
      expect(count, 0);
    });

    test('10. product_units: conversion_factor > 0 dan unit dasar cf = 1', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO product_units (id, product_id, name, conversion_factor, '
          'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['ucf0', 'p1', 'nol', 0, 0, _t, _t],
        ),
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO product_units (id, product_id, name, conversion_factor, '
          'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['ubase12', 'p1', 'dus dasar', 12, 1, _t, _t],
        ),
      );
      db.execute(
        'INSERT INTO product_units (id, product_id, name, conversion_factor, '
        'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['uok12', 'p1', 'dus', 12, 0, _t, _t],
      );
    });

    test('11. product_units: satu unit dasar per produk', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO product_units (id, product_id, name, conversion_factor, '
          'is_base_unit, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['ubase2', 'p1', 'pcs kedua', 1, 1, _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
    });

    test('12. product_units: barcode UNIQUE', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO product_units (id, product_id, name, barcode, '
          'conversion_factor, is_base_unit, created_at, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['ubc', 'p2', 'pcs', 'BC-1', 1, 0, _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
    });

    test('13. staff_users: empat role, name unik, failed_attempts >= 0', () {
      // Role di luar empat token resmi ditolak.
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
          'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['sbad', 'Peran Asing', 'manager', 'h', 's', _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_CHECK,
      );
      // `owner` dan `warehouse` diterima.
      db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['sok', 'Pemilik Kedua', 'owner', 'h', 's', _t, _t],
      );
      db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['swh', 'Gudang', 'warehouse', 'h', 's', _t, _t],
      );
      // Nama staf tetap unik.
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
          'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['sdup', 'Pemilik', 'owner', 'h', 's', _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
      // `failed_attempts` negatif ditolak.
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
          'failed_attempts, created_at, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['sneg', 'Negatif', 'owner', 'h', 's', -1, _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_CHECK,
      );
    });

    test('14. warehouses: tepat satu default (indeks unik parsial)', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO warehouses (id, name, is_default, created_at, '
          'updated_at) VALUES (?, ?, ?, ?, ?)',
          ['wdup', 'Default Kedua', 1, _t, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
    });

    test('15. settings: key UNIQUE', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO settings (id, "key", value, updated_at) '
          'VALUES (?, ?, ?, ?)',
          ['set2', 'store_timezone', 'UTC', _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
      );
    });
  });

  group('lapisan buku besar', () {
    test('16. stock_movements: movement_type & ref_type domain', () {
      expectSqliteFailure(
        () => insertMovement(
          db,
          id: 'smbad1',
          productId: 'p1',
          warehouseId: 'w1',
          movementType: 'foo',
          qtyDelta: 1,
          valueDelta: 0,
          refType: 'opening',
        ),
      );
      expectSqliteFailure(
        () => insertMovement(
          db,
          id: 'smbad2',
          productId: 'p1',
          warehouseId: 'w1',
          movementType: 'opening',
          qtyDelta: 1,
          valueDelta: 0,
          refType: 'foo',
        ),
      );
    });

    test('17. stock_movements: ref_id wajib non-kosong kecuali opening', () {
      expectSqliteFailure(
        () => insertMovement(
          db,
          id: 'smbadref1',
          productId: 'p1',
          warehouseId: 'w1',
          movementType: 'purchase',
          qtyDelta: 1,
          valueDelta: 0,
          refType: 'purchase',
          refId: '',
        ),
      );
      expectSqliteFailure(
        () => insertMovement(
          db,
          id: 'smbadref2',
          productId: 'p1',
          warehouseId: 'w1',
          movementType: 'purchase',
          qtyDelta: 1,
          valueDelta: 0,
          refType: 'purchase',
          refId: '   ',
        ),
      );
      insertMovement(
        db,
        id: 'smopening',
        productId: 'p1',
        warehouseId: 'w1',
        movementType: 'opening',
        qtyDelta: 5,
        valueDelta: 1000,
        refType: 'opening',
        createdBy: 's1',
      );
    });

    test('18. stock_movements: FK product ON DELETE RESTRICT', () {
      db.execute(
        'INSERT INTO products (id, name, created_at, updated_at) '
        'VALUES (?, ?, ?, ?)',
        ['pmv', 'Punya Mutasi', _t, _t],
      );
      insertMovement(
        db,
        id: 'smpmv',
        productId: 'pmv',
        warehouseId: 'w1',
        movementType: 'opening',
        qtyDelta: 1,
        valueDelta: 0,
        refType: 'opening',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM products WHERE id = 'pmv'"),
        messageContains: 'FOREIGN KEY constraint failed',
      );
    });

    test('19. stock_movements: FK warehouse ON DELETE RESTRICT', () {
      db.execute(
        'INSERT INTO warehouses (id, name, created_at, updated_at) '
        'VALUES (?, ?, ?, ?)',
        ['wmv', 'Gudang Mutasi', _t, _t],
      );
      insertMovement(
        db,
        id: 'smwmv',
        productId: 'p1',
        warehouseId: 'wmv',
        movementType: 'opening',
        qtyDelta: 1,
        valueDelta: 0,
        refType: 'opening',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM warehouses WHERE id = 'wmv'"),
        messageContains: 'FOREIGN KEY constraint failed',
      );
    });

    test('20. stock_movements: FK created_by ON DELETE RESTRICT', () {
      db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['smv', 'Pembuat Mutasi', 'owner', 'h', 's', _t, _t],
      );
      insertMovement(
        db,
        id: 'smsmv',
        productId: 'p1',
        warehouseId: 'w1',
        movementType: 'opening',
        qtyDelta: 1,
        valueDelta: 0,
        refType: 'opening',
        createdBy: 'smv',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM staff_users WHERE id = 'smv'"),
        messageContains: 'hapus fisik ditolak',
      );
    });

    test('21. stock_movements: trigger menolak UPDATE', () {
      insertMovement(
        db,
        id: 'smupd',
        productId: 'p1',
        warehouseId: 'w1',
        movementType: 'opening',
        qtyDelta: 1,
        valueDelta: 0,
        refType: 'opening',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE stock_movements SET note = 'diubah' WHERE id = 'smupd'",
        ),
        messageContains: 'append-only',
      );
    });

    test('22. stock_movements: trigger menolak DELETE', () {
      insertMovement(
        db,
        id: 'smdel',
        productId: 'p1',
        warehouseId: 'w1',
        movementType: 'opening',
        qtyDelta: 1,
        valueDelta: 0,
        refType: 'opening',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM stock_movements WHERE id = 'smdel'"),
        messageContains: 'append-only',
      );
    });

    test('23. STRICT menolak TEXT pada kolom INTEGER', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO stock_movements (id, product_id, warehouse_id, '
          'movement_type, qty_delta, value_delta, ref_type, ref_id, '
          'created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          ['smtext', 'p1', 'w1', 'opening', 'satu', 0, 'opening', null, _t],
        ),
        messageContains: 'cannot store TEXT value in INTEGER column',
      );
    });

    test('24. foreign_keys ON menolak movement tanpa produk', () {
      expectSqliteFailure(
        () => insertMovement(
          db,
          id: 'smorphan',
          productId: 'tidak-ada',
          warehouseId: 'w1',
          movementType: 'opening',
          qtyDelta: 1,
          valueDelta: 0,
          refType: 'opening',
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_FOREIGNKEY,
      );
    });
  });

  group('lapisan dokumen', () {
    test('25. transactions: format invoice divalidasi', () {
      for (final invoice in const [
        'bad',
        'AB1-261219-0001',
        'AB12-26121-0001',
        'AB12-261219-00A1',
      ]) {
        expectSqliteFailure(
          () => insertTransactionRow(db, id: 'inv-$invoice', invoice: invoice),
        );
      }
      insertTransactionRow(db, id: 'inv-ok', invoice: 'ZZ99-260101-0001');
    });

    test('26. transactions: paid = total + change', () {
      expectSqliteFailure(
        () => insertTransactionRow(
          db,
          id: 't-bad-paid',
          invoice: 'ZZ99-260101-0002',
          paidAmount: 10001,
          changeAmount: 0,
        ),
      );
    });

    test('27. transactions: void wajib approved_by', () {
      expectSqliteFailure(
        () => insertTransactionRow(
          db,
          id: 't-void-null-approver',
          invoice: 'ZZ99-260101-0003',
          status: 'voided',
          approvedBy: null,
          voidedAt: _t,
          voidReason: 'salah input',
        ),
        messageContains: 'CHECK',
      );
    });

    test('28. transactions: void wajib voided_at dan reason non-kosong', () {
      expectSqliteFailure(
        () => insertTransactionRow(
          db,
          id: 't-void-null-at',
          invoice: 'ZZ99-260101-0004',
          status: 'voided',
          approvedBy: 's1',
          voidedAt: null,
          voidReason: 'salah input',
        ),
        messageContains: 'CHECK',
      );
      expectSqliteFailure(
        () => insertTransactionRow(
          db,
          id: 't-void-blank-reason',
          invoice: 'ZZ99-260101-0005',
          status: 'voided',
          approvedBy: 's1',
          voidedAt: _t,
          voidReason: '   ',
        ),
        messageContains: 'CHECK',
      );
    });

    test('29. transactions: FK customer dideklarasikan ON DELETE SET NULL', () {
      // Catatan: menghapus customer yang masih dirujuk transaksi akan memicu
      // action SET NULL (UPDATE internal) yang ditolak trigger imutabilitas
      // transaksi. Di sini kontrak FK-nya sendiri yang diverifikasi.
      final fks = db.select("PRAGMA foreign_key_list('transactions')");
      final customerFk = fks.firstWhere((row) => row['from'] == 'customer_id');
      expect(customerFk['table'], 'customers');
      expect(customerFk['on_delete'], 'SET NULL');

      db.execute(
        'INSERT INTO customers (id, name, created_at, updated_at) '
        'VALUES (?, ?, ?, ?)',
        ['c2', 'Tanpa Transaksi', _t, _t],
      );
      db.execute("DELETE FROM customers WHERE id = 'c2'");
      expect(
        db
            .select("SELECT count(*) AS n FROM customers WHERE id = 'c2'")
            .first['n'],
        0,
      );
    });

    test('30. transactions: FK warehouse/staff ON DELETE RESTRICT', () {
      expectSqliteFailure(
        () => db.execute("DELETE FROM warehouses WHERE id = 'w1'"),
        messageContains: 'FOREIGN KEY constraint failed',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM staff_users WHERE id = 's2'"),
        messageContains: 'hapus fisik ditolak',
      );
    });

    test('31. transactions: completed -> voided sah dan historis tetap', () {
      db.execute(
        "UPDATE transactions SET status = 'voided', approved_by = 's1', "
        'voided_at = ?, void_reason = ?, updated_at = ? WHERE id = ?',
        [_t, 'salah input', _t, 't1'],
      );
      final row = db
          .select(
            "SELECT status, approved_by, void_reason FROM transactions "
            "WHERE id = 't1'",
          )
          .first;
      expect(row['status'], 'voided');
      expect(row['approved_by'], 's1');
      expect(row['void_reason'], 'salah input');
    });

    test(
      '32. transactions: update kolom historis / voided->completed ditolak',
      () {
        expectSqliteFailure(
          () => db.execute(
            "UPDATE transactions SET total_amount = 1 WHERE id = 't1'",
          ),
          messageContains: 'completed -> voided',
        );
        db.execute(
          "UPDATE transactions SET status = 'voided', approved_by = 's1', "
          'voided_at = ?, void_reason = ?, updated_at = ? WHERE id = ?',
          [_t, 'salah input', _t, 't1'],
        );
        expectSqliteFailure(
          () => db.execute(
            "UPDATE transactions SET status = 'completed' WHERE id = 't1'",
          ),
          messageContains: 'completed -> voided',
        );
      },
    );

    test('33. transactions: trigger menolak DELETE', () {
      expectSqliteFailure(
        () => db.execute("DELETE FROM transactions WHERE id = 't1'"),
        messageContains: 'DELETE ditolak',
      );
    });

    test(
      '34. transaction_items: CHECK qty, qty_base, line_total, value_applied',
      () {
        for (final values in const [
          ['ti-qty0', 0, 1, 0, 0, 0, 0],
          ['ti-base', 2, 1, 3, 5000, 10000, 6000],
          ['ti-line', 2, 1, 2, 5000, 1, 6000],
          ['ti-value', 2, 1, 2, 5000, 10000, -1],
          ['ti-cf0', 2, 0, 0, 5000, 10000, 6000],
        ]) {
          expectSqliteFailure(
            () => db.execute(
              'INSERT INTO transaction_items (id, transaction_id, product_id, '
              'product_unit_id, qty, conversion_factor, qty_base, unit_price, '
              'line_total, value_applied, created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [
                values[0],
                't1',
                'p2',
                'u2',
                values[1],
                values[2],
                values[3],
                values[4],
                values[5],
                values[6],
                _t,
              ],
            ),
          );
        }
      },
    );

    test('35. transaction_items: FK product/unit/transaction RESTRICT', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO transaction_items (id, transaction_id, product_id, '
          'product_unit_id, qty, conversion_factor, qty_base, unit_price, '
          'line_total, value_applied, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          ['ti-orphan', 'tidak-ada', 'p1', 'u1', 1, 1, 1, 1, 1, 0, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_FOREIGNKEY,
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM product_units WHERE id = 'u1'"),
        messageContains: 'FOREIGN KEY constraint failed',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM products WHERE id = 'p1'"),
        messageContains: 'FOREIGN KEY constraint failed',
      );
    });

    test('36. transaction_items: trigger menolak UPDATE', () {
      expectSqliteFailure(
        () =>
            db.execute("UPDATE transaction_items SET qty = 3 WHERE id = 'ti1'"),
        messageContains: 'UPDATE ditolak',
      );
    });

    test('37. transaction_items: trigger menolak DELETE', () {
      expectSqliteFailure(
        () => db.execute("DELETE FROM transaction_items WHERE id = 'ti1'"),
        messageContains: 'DELETE ditolak',
      );
    });

    test('38. stock_transfers: asal != tujuan dan completed_at wajib', () {
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO stock_transfers (id, from_warehouse_id, '
          'to_warehouse_id, status, created_by, created_at, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['tr-same', 'w1', 'w1', 'draft', 's1', _t, _t],
        ),
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO stock_transfers (id, from_warehouse_id, '
          'to_warehouse_id, status, created_by, completed_at, created_at, '
          'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['tr-no-completed', 'w1', 'w2', 'completed', 's1', null, _t, _t],
        ),
      );
      db.execute(
        'INSERT INTO stock_transfers (id, from_warehouse_id, '
        'to_warehouse_id, status, created_by, completed_at, created_at, '
        'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        ['tr-ok', 'w1', 'w2', 'completed', 's1', _t, _t, _t],
      );
    });

    test('39. stock_transfer_items: CHECK qty/cf/qty_base dan FK transfer', () {
      for (final values in const [
        ['tri-qty0', 'tr_draft', 0, 1, 0],
        ['tri-cf0', 'tr_draft', 1, 0, 0],
        ['tri-base', 'tr_draft', 2, 1, 3],
      ]) {
        expectSqliteFailure(
          () => db.execute(
            'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
            'product_unit_id, qty, conversion_factor, qty_base, created_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [
              values[0],
              values[1],
              'p2',
              'u2',
              values[2],
              values[3],
              values[4],
              _t,
            ],
          ),
        );
      }
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
          'product_unit_id, qty, conversion_factor, qty_base, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['tri-orphan', 'tidak-ada', 'p2', 'u2', 1, 1, 1, _t],
        ),
        extendedResultCode: SqlExtendedError.SQLITE_CONSTRAINT_FOREIGNKEY,
      );
    });

    test('40. transfer completed: header & item terkunci trigger', () {
      expectSqliteFailure(
        () => db.execute(
          "UPDATE stock_transfers SET note = 'ubah' WHERE id = 'tr_done'",
        ),
        messageContains: 'completed tidak boleh diubah',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM stock_transfers WHERE id = 'tr_done'"),
        messageContains: 'completed tidak boleh dihapus',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
          'product_unit_id, qty, conversion_factor, qty_base, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['tri-new', 'tr_done', 'p2', 'u2', 1, 1, 1, _t],
        ),
        messageContains: 'tidak boleh ditambah item',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE stock_transfer_items SET qty = 2 WHERE id = 'tri_done'",
        ),
        messageContains: 'tidak boleh diubah',
      );
      expectSqliteFailure(
        () => db.execute(
          "DELETE FROM stock_transfer_items WHERE id = 'tri_done'",
        ),
        messageContains: 'tidak boleh dihapus',
      );
    });

    test('41. audit_log: FK RESTRICT dan trigger append-only', () {
      db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['saud', 'Auditor', 'owner', 'h', 's', _t, _t],
      );
      db.execute(
        'INSERT INTO audit_log (id, event_type, actor_id, created_at) '
        'VALUES (?, ?, ?, ?)',
        ['al2', 'test', 'saud', _t],
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM staff_users WHERE id = 'saud'"),
        messageContains: 'hapus fisik ditolak',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE audit_log SET event_type = 'ubah' WHERE id = 'al2'",
        ),
        messageContains: 'append-only',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM audit_log WHERE id = 'al2'"),
        messageContains: 'append-only',
      );
    });
  });

  group('lapisan karantina v005', () {
    void insertDevice(String id, String code) {
      db.execute(
        'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
        'warehouse_id, pairing_secret, created_at, updated_at) '
        "VALUES (?, ?, ?, 'cashier', 'w1', ?, ?, ?)",
        [id, code, 'Perangkat $id', 'a' * 64, _t, _t],
      );
    }

    test('42. paired_devices: kode 4 alnum, unik, identitas dikunci', () {
      insertDevice('dev1', 'KSR1');

      expectSqliteFailure(
        () => insertDevice('dev2', 'KS'),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => insertDevice('dev3', 'KS-1'),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => insertDevice('dev4', 'KSR1'),
        messageContains: 'UNIQUE constraint failed',
      );

      expectSqliteFailure(
        () => db.execute(
          "UPDATE paired_devices SET device_code = 'KSR2' WHERE id = 'dev1'",
        ),
        messageContains: 'dikunci',
      );

      db.execute(
        'UPDATE paired_devices SET sign_public_key = ?, paired_at = ?, '
        "updated_at = ? WHERE id = 'dev1'",
        ['b' * 64, _t, _t],
      );
      expect(
        db
            .select(
              "SELECT sign_public_key FROM paired_devices WHERE id = 'dev1'",
            )
            .single['sign_public_key'],
        'b' * 64,
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE paired_devices SET paired_at = NULL WHERE id = 'dev1'",
        ),
        messageContains: 'dikunci',
      );

      db.execute(
        "UPDATE paired_devices SET revoked_at = ? WHERE id = 'dev1'",
        [_t],
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE paired_devices SET revoked_at = NULL WHERE id = 'dev1'",
        ),
        messageContains: 'dikunci',
      );
    });

    test('43. batch_closings: tanggal, status, dan penyetuju applied', () {
      db.execute(
        'INSERT INTO batch_closings (id, business_date, opened_by, '
        "created_at, updated_at) VALUES ('bc1', '2026-12-23', 's1', ?, ?)",
        [_t, _t],
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO batch_closings (id, business_date, created_at, '
          "updated_at) VALUES ('bcx', '23-12-2026', ?, ?)",
          [_t, _t],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE batch_closings SET status = 'applied' WHERE id = 'bc1'",
        ),
        messageContains: 'CHECK constraint failed',
      );
      db.execute(
        'INSERT INTO batch_closings (id, business_date, status, opened_by, '
        "approved_by, applied_at, created_at, updated_at) VALUES "
        "('bc2', '2026-12-22', 'applied', 's1', 's1', ?, ?, ?)",
        [_t, _t, _t],
      );
    });

    test('44. staging_events: bentuk per jenis event dan status', () {
      insertDevice('dev5', 'KSR5');
      db.execute(
        'INSERT INTO staging_events (event_id, device_id, event_type, '
        'business_date, created_at, received_at, warehouse_id, staff_id, '
        'invoice_number, payment_method, total_amount, paid_amount, '
        'change_amount, payload_sha256) VALUES '
        "('ev-sale', 'dev5', 'sale', '2026-12-23', ?, ?, 'w1', 's2', "
        "'KSR5-261223-0001', 'cash', 87500, 100000, 12500, ?)",
        [_t, _t, 'a' * 64],
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_events (event_id, device_id, event_type, '
          'business_date, created_at, received_at, warehouse_id, staff_id, '
          "payment_method, payload_sha256) VALUES "
          "('ev-bad-sale', 'dev5', 'sale', '2026-12-23', ?, ?, 'w1', 's2', "
          "'cash', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_events (event_id, device_id, event_type, '
          'business_date, created_at, received_at, warehouse_id, '
          "payload_sha256) VALUES "
          "('ev-bad-purchase', 'dev5', 'purchase', '2026-12-23', ?, ?, 'w1', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_events (event_id, device_id, event_type, '
          'business_date, created_at, received_at, warehouse_id, '
          "payload_sha256) VALUES "
          "('ev-bad-void', 'dev5', 'void_sale', '2026-12-23', ?, ?, 'w1', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_events (event_id, device_id, event_type, '
          'business_date, created_at, received_at, warehouse_id, reason, '
          "payload_sha256) VALUES "
          "('ev-bad-adj', 'dev5', 'adjustment', '2026-12-23', ?, ?, 'w1', ' ', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_events (event_id, device_id, event_type, '
          'business_date, created_at, received_at, warehouse_id, '
          "payload_sha256) VALUES "
          "('ev-bad-tr', 'dev5', 'transfer', '2026-12-23', ?, ?, 'w1', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      db.execute(
        'INSERT INTO staging_events (event_id, device_id, event_type, '
        'business_date, created_at, received_at, warehouse_id, '
        'counterparty_warehouse_id, payload_sha256) VALUES '
        "('ev-tr', 'dev5', 'transfer', '2026-12-23', ?, ?, 'w1', 'w2', ?)",
        [_t, _t, 'a' * 64],
      );
      expectSqliteFailure(
        () => db.execute(
          "INSERT INTO staging_events (event_id, device_id, event_type, "
          'business_date, created_at, received_at, warehouse_id, reason, '
          'status, payload_sha256) VALUES '
          "('ev-rejected', 'dev5', 'adjustment', '2026-12-23', ?, ?, 'w1', "
          "'koreksi', 'rejected', ?)",
          [_t, _t, 'a' * 64],
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE staging_events SET replay_seq = 1 WHERE event_id = 'ev-sale'",
        ),
        messageContains: 'CHECK constraint failed',
      );
    });

    test('45. staging_event_lines: satu rujukan produk/satuan, total baris', () {
      insertDevice('dev6', 'KSR6');
      db.execute(
        'INSERT INTO staging_events (event_id, device_id, event_type, '
        'business_date, created_at, received_at, warehouse_id, staff_id, '
        'invoice_number, payment_method, total_amount, paid_amount, '
        'change_amount, payload_sha256) VALUES '
        "('ev-line', 'dev6', 'sale', '2026-12-23', ?, ?, 'w1', 's2', "
        "'KSR6-261223-0001', 'cash', 87500, 100000, 12500, ?)",
        [_t, _t, 'a' * 64],
      );
      db.execute(
        'INSERT INTO staging_event_lines (event_id, line_no, product_id, '
        'unit_id, conversion_factor, qty, unit_price, line_total) '
        "VALUES ('ev-line', 1, 'p1', 'u1', 1, 25, 3500, 87500)",
      );
      db.execute(
        'INSERT INTO staging_products (id, device_id, name, event_id, '
        "created_at, received_at) VALUES ('tp1', 'dev6', 'Kopi Baru', "
        "'ev-line', ?, ?)",
        [_t, _t],
      );
      db.execute(
        'INSERT INTO staging_product_units (id, temp_product_id, name, '
        "conversion_factor, is_base_unit, sell_price, created_at) VALUES "
        "('tu1', 'tp1', 'pcs', 1, 1, 20000, ?)",
        [_t],
      );
      db.execute(
        'INSERT INTO staging_event_lines (event_id, line_no, temp_product_id, '
        'temp_unit_id, unit_name, conversion_factor, qty, unit_price, '
        'line_total) VALUES '
        "('ev-line', 2, 'tp1', 'tu1', 'pcs', 1, 3, 20000, 60000)",
      );

      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_event_lines (event_id, line_no, '
          'conversion_factor, qty, unit_price, line_total) VALUES '
          "('ev-line', 3, 1, 1, 1000, 1000)",
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_event_lines (event_id, line_no, product_id, '
          'temp_product_id, unit_id, conversion_factor, qty, unit_price, '
          "line_total) VALUES ('ev-line', 4, 'p1', 'tp1', 'u1', 1, 1, 1000, 1000)",
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_event_lines (event_id, line_no, product_id, '
          'unit_id, conversion_factor, qty, unit_price, line_total) '
          "VALUES ('ev-line', 5, 'p1', 'u1', 1, 2, 1000, 3000)",
        ),
        messageContains: 'CHECK constraint failed',
      );
    });

    test('46. staging_product_units: satu unit dasar dan barcode unik', () {
      insertDevice('dev8', 'KSR8');
      db.execute(
        'INSERT INTO staging_products (id, device_id, name, created_at, '
        "received_at) VALUES ('tp1', 'dev8', 'Kopi Baru', ?, ?)",
        [_t, _t],
      );
      db.execute(
        'INSERT INTO staging_product_units (id, temp_product_id, name, '
        "conversion_factor, is_base_unit, sell_price, created_at) VALUES "
        "('tu1', 'tp1', 'pcs', 1, 1, 20000, ?)",
        [_t],
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_product_units (id, temp_product_id, name, '
          "conversion_factor, is_base_unit, sell_price, created_at) VALUES "
          "('tu2', 'tp1', 'dus', 1, 1, 1000, ?)",
          [_t],
        ),
        messageContains: 'UNIQUE constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_product_units (id, temp_product_id, name, '
          "conversion_factor, is_base_unit, sell_price, created_at) VALUES "
          "('tu3', 'tp1', 'pcs', 20, 1, 1000, ?)",
          [_t],
        ),
        messageContains: 'CHECK constraint failed',
      );
      db.execute(
        'INSERT INTO staging_product_units (id, temp_product_id, name, '
        'barcode, conversion_factor, is_base_unit, sell_price, created_at) '
        "VALUES ('tu4', 'tp1', 'dus', 'BC-9', 10, 0, 5000, ?)",
        [_t],
      );
      expectSqliteFailure(
        () => db.execute(
          'INSERT INTO staging_product_units (id, temp_product_id, name, '
          'barcode, conversion_factor, is_base_unit, sell_price, created_at) '
          "VALUES ('tu5', 'tp1', 'dus', 'BC-9', 10, 0, 5000, ?)",
          [_t],
        ),
        messageContains: 'UNIQUE constraint failed',
      );
    });

    test('47. registry karantina: append-only dan tolak DELETE', () {
      insertDevice('dev7', 'KSR7');
      db.execute(
        'INSERT INTO batch_closings (id, business_date, opened_by, '
        "created_at, updated_at) VALUES ('bc1', '2026-12-23', 's1', ?, ?)",
        [_t, _t],
      );
      db.execute(
        'INSERT INTO applied_events (event_id, device_id, event_type, '
        'closing_id, replay_seq, applied_at) '
        "VALUES ('ev-ok', 'dev7', 'sale', 'bc1', 1, ?)",
        [_t],
      );
      db.execute(
        'INSERT INTO staging_events (event_id, device_id, event_type, '
        'business_date, created_at, received_at, warehouse_id, reason, '
        "payload_sha256) VALUES ('ev-stage', 'dev7', 'adjustment', "
        "'2026-12-23', ?, ?, 'w1', 'koreksi', ?)",
        [_t, _t, 'a' * 64],
      );
      db.execute(
        'INSERT INTO temp_entity_aliases (temp_id, entity_type, official_id, '
        'device_id, created_at) '
        "VALUES ('tp-alias', 'product', 'p1', 'dev7', ?)",
        [_t],
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE applied_events SET replay_seq = 2 WHERE event_id = 'ev-ok'",
        ),
        messageContains: 'append-only',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM applied_events WHERE event_id = 'ev-ok'"),
        messageContains: 'append-only',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE temp_entity_aliases SET official_id = 'p2' "
          "WHERE temp_id = 'tp-alias'",
        ),
        messageContains: 'append-only',
      );
      expectSqliteFailure(
        () => db.execute(
          "DELETE FROM temp_entity_aliases WHERE temp_id = 'tp-alias'",
        ),
        messageContains: 'append-only',
      );
      expectSqliteFailure(
        () => db.execute(
          "DELETE FROM staging_events WHERE event_id = 'ev-stage'",
        ),
        messageContains: 'karantina',
      );
    });
  });

  group('hapus permanen v006', () {
    void insertStaff(String id, String name) {
      db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'failed_attempts, locked_until, is_active, created_at, updated_at) '
        "VALUES (?, ?, 'cashier', 'hash', 'salt', 0, NULL, 1, ?, ?)",
        [id, name, _t, _t],
      );
    }

    void insertDevice(String id, String code) {
      db.execute(
        'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
        'warehouse_id, pairing_secret, created_at, updated_at) '
        "VALUES (?, ?, ?, 'cashier', 'w1', ?, ?, ?)",
        [id, code, 'Perangkat $id', 'a' * 64, _t, _t],
      );
    }

    test('48. staff_users: nama unik hanya untuk baris hidup', () {
      insertStaff('s3', 'Kasir 2');

      expectSqliteFailure(
        () => insertStaff('s4', 'Kasir 2'),
        messageContains: 'UNIQUE constraint failed',
      );

      // Hapus = is_active 0 + deleted_at sekali isi.
      db.execute(
        "UPDATE staff_users SET is_active = 0, deleted_at = ? WHERE id = 's3'",
        [_t],
      );
      insertStaff('s4', 'Kasir 2');
      expect(
        db
            .select("SELECT id FROM staff_users WHERE name = 'Kasir 2'")
            .map((row) => row['id'])
            .toSet(),
        {'s3', 's4'},
      );

      // `deleted_at` tidak bisa diubah lagi (satu arah).
      expectSqliteFailure(
        () => db.execute(
          "UPDATE staff_users SET deleted_at = NULL WHERE id = 's3'",
        ),
        messageContains: 'dikunci',
      );
      // Staf tidak boleh dibuang fisik; riwayat tetap menunjuk UUID-nya.
      expectSqliteFailure(
        () => db.execute("DELETE FROM staff_users WHERE id = 's4'"),
        messageContains: 'hapus fisik ditolak',
      );
      // Staf terhapus wajib nonaktif.
      expectSqliteFailure(
        () => db.execute(
          "UPDATE staff_users SET is_active = 1 WHERE id = 's3'",
        ),
        messageContains: 'CHECK constraint failed',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE staff_users SET deleted_at = ? WHERE id = 's1'",
          [_t],
        ),
        messageContains: 'CHECK constraint failed',
      );
    });

    test('49. paired_devices: hapus hanya setelah dicabut, kode tetap unik', () {
      insertDevice('dev8', 'KSR8');
      // Belum pernah terpasang: boleh langsung dihapus.
      db.execute(
        "UPDATE paired_devices SET deleted_at = ? WHERE id = 'dev8'",
        [_t],
      );
      expect(
        db
            .select("SELECT deleted_at FROM paired_devices WHERE id = 'dev8'")
            .single['deleted_at'],
        _t,
      );
      // Kode perangkat tetap dipesan untuk riwayat.
      expectSqliteFailure(
        () => insertDevice('dev9', 'KSR8'),
        messageContains: 'UNIQUE constraint failed',
      );
      expectSqliteFailure(
        () => db.execute("DELETE FROM paired_devices WHERE id = 'dev8'"),
        messageContains: 'hapus fisik ditolak',
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE paired_devices SET deleted_at = NULL WHERE id = 'dev8'",
        ),
        messageContains: 'dikunci',
      );

      // Sudah terpasang tetapi belum dicabut: hapus ditolak CHECK.
      insertDevice('devA', 'KSRA');
      db.execute(
        'UPDATE paired_devices SET sign_public_key = ?, paired_at = ? '
        "WHERE id = 'devA'",
        ['b' * 64, _t],
      );
      expectSqliteFailure(
        () => db.execute(
          "UPDATE paired_devices SET deleted_at = ? WHERE id = 'devA'",
          [_t],
        ),
        messageContains: 'CHECK constraint failed',
      );
      db.execute(
        "UPDATE paired_devices SET revoked_at = ? WHERE id = 'devA'",
        [_t],
      );
      db.execute(
        "UPDATE paired_devices SET deleted_at = ? WHERE id = 'devA'",
        [_t],
      );
      expect(
        db
            .select("SELECT deleted_at FROM paired_devices WHERE id = 'devA'")
            .single['deleted_at'],
        _t,
      );
    });
  });
}

void insertTransactionRow(
  Database db, {
  required String id,
  required String invoice,
  String status = 'completed',
  String? approvedBy,
  String? voidedAt,
  String? voidReason,
  int totalAmount = 10000,
  int paidAmount = 10000,
  int changeAmount = 0,
  String? customerId = 'c1',
}) {
  db.execute(
    'INSERT INTO transactions (id, invoice_number, warehouse_id, customer_id, '
    'staff_id, status, payment_method, total_amount, paid_amount, '
    'change_amount, approved_by, voided_at, void_reason, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      id,
      invoice,
      'w1',
      customerId,
      's2',
      status,
      'cash',
      totalAmount,
      paidAmount,
      changeAmount,
      approvedBy,
      voidedAt,
      voidReason,
      _t,
      _t,
    ],
  );
}
