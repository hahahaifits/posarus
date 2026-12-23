import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';

void main() {
  test('token role 4 tingkat dipetakan ke label UI', () {
    expect(StaffRole.tryParse('owner'), StaffRole.owner);
    expect(StaffRole.tryParse('admin'), StaffRole.admin);
    expect(StaffRole.tryParse('warehouse'), StaffRole.warehouse);
    expect(StaffRole.tryParse('cashier'), StaffRole.cashier);
    expect(StaffRole.owner.label, 'Pemilik');
    expect(StaffRole.admin.label, 'Admin');
    expect(StaffRole.warehouse.label, 'Gudang');
    expect(StaffRole.cashier.label, 'Kasir');
  });

  test(
    'token role tidak dikenal/tidak valid menjadi null (deny by default)',
    () {
      expect(StaffRole.tryParse(null), isNull);
      expect(StaffRole.tryParse(''), isNull);
      expect(StaffRole.tryParse('   '), isNull);
      expect(StaffRole.tryParse('manager'), isNull);
      expect(StaffRole.tryParse('Owner'), isNull);
    },
  );

  test('matriks kapabilitas owner, admin, gudang, dan kasir', () {
    for (final capability in Capability.values) {
      expect(StaffRole.owner.can(capability), isTrue, reason: '$capability');
    }

    const adminAllowed = <Capability>{
      Capability.sell,
      Capability.requestVoid,
      Capability.approveVoid,
      Capability.auditBatchClosing,
      Capability.manageProducts,
      Capability.viewStock,
      Capability.manageStock,
      Capability.viewSalesReports,
      Capability.createBackup,
      Capability.manageStoreProfile,
      Capability.viewDiagnostics,
      Capability.changeOwnPin,
      Capability.quickUnlock,
      Capability.lockSession,
    };
    for (final capability in Capability.values) {
      expect(
        StaffRole.admin.can(capability),
        adminAllowed.contains(capability),
        reason: 'admin $capability',
      );
    }

    const warehouseAllowed = <Capability>{
      Capability.manageProducts,
      Capability.viewStock,
      Capability.manageStock,
      Capability.lockSession,
    };
    for (final capability in Capability.values) {
      expect(
        StaffRole.warehouse.can(capability),
        warehouseAllowed.contains(capability),
        reason: 'warehouse $capability',
      );
    }

    const cashierAllowed = <Capability>{
      Capability.sell,
      Capability.requestVoid,
      Capability.lockSession,
    };
    for (final capability in Capability.values) {
      expect(
        StaffRole.cashier.can(capability),
        cashierAllowed.contains(capability),
        reason: 'cashier $capability',
      );
    }
  });

  test('kapabilitas lintas peran ditolak sesuai keputusan pemilik', () {
    // Gudang tidak boleh menjual, menyetujui void, laporan omzet, cadangan,
    // pengaturan, staf, atau Buka Cepat.
    for (final capability in const <Capability>[
      Capability.sell,
      Capability.approveVoid,
      Capability.auditBatchClosing,
      Capability.viewSalesReports,
      Capability.createBackup,
      Capability.restoreBackup,
      Capability.deleteBackup,
      Capability.manageStoreProfile,
      Capability.manageStaff,
      Capability.resetStaffPin,
      Capability.quickUnlock,
    ]) {
      expect(
        StaffRole.warehouse.can(capability),
        isFalse,
        reason: '$capability',
      );
    }

    // Kasir hanya menjual, melihat katalog, mengajukan void, dan kunci sesi.
    for (final capability in const <Capability>[
      Capability.approveVoid,
      Capability.auditBatchClosing,
      Capability.manageProducts,
      Capability.deleteProductPermanently,
      Capability.viewStock,
      Capability.manageStock,
      Capability.viewSalesReports,
      Capability.createBackup,
      Capability.restoreBackup,
      Capability.deleteBackup,
      Capability.manageStoreProfile,
      Capability.manageStaff,
      Capability.resetStaffPin,
      Capability.quickUnlock,
    ]) {
      expect(StaffRole.cashier.can(capability), isFalse, reason: '$capability');
    }

    // Admin tidak boleh restore/retensi/ganti kata sandi/hapus permanen/staf.
    for (final capability in const <Capability>[
      Capability.restoreBackup,
      Capability.deleteBackup,
      Capability.changeStorePassword,
      Capability.deleteProductPermanently,
      Capability.manageStaff,
      Capability.resetStaffPin,
    ]) {
      expect(StaffRole.admin.can(capability), isFalse, reason: '$capability');
    }
  });
}
