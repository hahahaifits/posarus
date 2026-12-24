import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/features/staff/staff_directory_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late StaffDirectoryService staff;
  late StaffPinService pins;

  setUp(() async {
    directory = createTestDirectory('posarus_staff_screen');
    setup = await fastSetup(testPaths(directory));
    pins = const StaffPinService(pinService: TestPinService());
    staff = StaffDirectoryService(
      session: setup.session,
      staffPinService: pins,
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Widget screen() => MaterialApp(
    home: StaffDirectoryScreen(session: setup.session, service: staff),
  );

  Future<void> addStaffFromDialog(
    WidgetTester tester, {
    required String name,
    required String pin,
    StaffRole role = StaffRole.cashier,
  }) async {
    await tester.tap(find.byKey(const Key('staff-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('staff-name')), name);
    await tester.tap(find.byKey(const Key('staff-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(role.label).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('staff-pin-field')), pin);
    await tester.tap(find.byKey(const Key('staff-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('tambah staf menampilkan nama, peran, dan status PIN', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    expect(find.text('Pemilik'), findsWidgets);

    await addStaffFromDialog(tester, name: 'Budi', pin: '1234');

    expect(find.text('Budi'), findsOneWidget);
    expect(find.text('Kasir'), findsOneWidget);
    expect(find.text('PIN sudah diatur'), findsOneWidget);
    expect(find.text('Staf baru sudah ditambahkan.'), findsOneWidget);

    final created = staff.listStaff().firstWhere((row) => row.name == 'Budi');
    expect(created.role, StaffRole.cashier);
    expect(created.hasPin, isTrue);
  });

  testWidgets('nama staf duplikat ditolak dengan pesan ramah', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await staff.createStaff(name: 'Budi', role: StaffRole.cashier, pin: '1234');
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('staff-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('staff-name')), 'Budi');
    await tester.enterText(find.byKey(const Key('staff-pin-field')), '5678');
    await tester.tap(find.byKey(const Key('staff-save')));
    await tester.pumpAndSettle();

    expect(
      find.text('Nama staf sudah dipakai. Pilih nama lain.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('staff-form-dialog')), findsOneWidget);
  });

  testWidgets('ubah peran staf memperbarui label dan data', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final budi = await staff.createStaff(
      name: 'Budi',
      role: StaffRole.cashier,
      pin: '1234',
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('staff-edit-${budi.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('staff-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Admin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('staff-save')));
    await tester.pumpAndSettle();

    expect(find.text('Data staf Budi sudah diperbarui.'), findsOneWidget);
    final updated = staff.listStaff().firstWhere((row) => row.id == budi.id);
    expect(updated.role, StaffRole.admin);
  });

  testWidgets('reset PIN mengganti PIN tanpa menampilkan hash', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final budi = await staff.createStaff(
      name: 'Budi',
      role: StaffRole.cashier,
      pin: '1234',
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('staff-reset-pin-${budi.id}')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('staff-reset-pin-field')),
      '8765',
    );
    await tester.tap(find.byKey(const Key('staff-pin-save')));
    await tester.pumpAndSettle();

    expect(find.text('PIN Budi sudah direset.'), findsOneWidget);
    final check = await pins.verifyPin(
      db: setup.session.database,
      staffId: budi.id,
      pin: '8765',
    );
    expect(check.isVerified, isTrue);
  });

  testWidgets('buka kunci PIN setelah percobaan gagal', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final budi = await staff.createStaff(
      name: 'Budi',
      role: StaffRole.cashier,
      pin: '1234',
    );
    for (var attempt = 0; attempt < 5; attempt++) {
      await pins.verifyPin(
        db: setup.session.database,
        staffId: budi.id,
        pin: '9999',
      );
    }
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.textContaining('PIN terkunci'), findsOneWidget);

    await tester.tap(find.byKey(Key('staff-unlock-${budi.id}')));
    await tester.pumpAndSettle();

    expect(find.text('Kunci PIN Budi sudah dibuka.'), findsOneWidget);
    final updated = staff.listStaff().firstWhere((row) => row.id == budi.id);
    expect(updated.failedAttempts, 0);
    expect(updated.lockedUntil, isNull);
  });

  testWidgets('Pemilik aktif terakhir tidak bisa diturunkan perannya', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final ownerId = setup.adminStaffId;
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('staff-edit-$ownerId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('staff-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Admin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('staff-save')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Minimal satu Pemilik aktif harus tersisa'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('staff-form-dialog')), findsOneWidget);
  });

  testWidgets('staf yang sedang bertugas tidak bisa menonaktifkan diri', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final ownerId = setup.adminStaffId;
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('staff-toggle-active-$ownerId')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Staf yang sedang bertugas tidak bisa dinonaktifkan'),
      findsOneWidget,
    );
    final owner = staff.listStaff().firstWhere((row) => row.id == ownerId);
    expect(owner.isActive, isTrue);
  });

  testWidgets('peran non-Pemilik ditolak membuka Kelola Staf', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final admin = await staff.createStaff(
      name: 'Rina',
      role: StaffRole.admin,
      pin: '1234',
    );
    setup.session.activateStaff(staffId: admin.id);

    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('staff-denied')), findsOneWidget);
    expect(find.byKey(const Key('staff-add')), findsNothing);
    expect(find.text('Kelola Staf hanya untuk peran Pemilik.'), findsOneWidget);
  });

  testWidgets('hapus staf menghilangkannya dari daftar tetapi menyimpan baris', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final budi = await staff.createStaff(
      name: 'Budi',
      role: StaffRole.cashier,
      pin: '1234',
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('staff-delete-${budi.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-delete-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('staff-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('Staf Budi sudah dihapus.'), findsOneWidget);
    expect(find.byKey(Key('staff-row-${budi.id}')), findsNothing);
    expect(
      staff.listStaff().where((row) => row.id == budi.id),
      isEmpty,
    );
    final row = setup.session.database.select(
      'SELECT is_active, deleted_at FROM staff_users WHERE id = ?',
      [budi.id],
    );
    expect(row, hasLength(1));
    expect(row.single['is_active'], 0);
    expect(row.single['deleted_at'], isNotNull);
  });

  testWidgets('staf yang sedang bertugas tidak bisa menghapus dirinya', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final ownerId = setup.session.activeStaffId!;
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    final deleteButton = tester.widget<OutlinedButton>(
      find.byKey(Key('staff-delete-$ownerId')),
    );
    expect(deleteButton.onPressed, isNull);
  });
}
