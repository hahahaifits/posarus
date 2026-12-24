import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/features/auth/operator_gate_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late StaffDirectoryService staff;
  late StaffPinService pins;

  setUp(() async {
    directory = createTestDirectory('posarus_operator');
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

  Widget buildScreen({
    required VoidCallback onActivated,
    required VoidCallback onLock,
  }) => MaterialApp(
    home: OperatorGateScreen(
      session: setup.session,
      staffDirectoryService: staff,
      staffPinService: pins,
      onActivated: onActivated,
      onLock: onLock,
    ),
  );

  testWidgets('pilih operator: PIN salah ramah, PIN benar mengaktifkan staf', (
    WidgetTester tester,
  ) async {
    final budi = await staff.createStaff(
      name: 'Budi',
      role: StaffRole.cashier,
      pin: '1234',
    );
    await staff.createStaff(
      name: 'Sari',
      role: StaffRole.warehouse,
      pin: '5678',
    );
    setup.session.clearActiveStaff();
    var activated = 0;

    await tester.pumpWidget(
      buildScreen(onActivated: () => activated++, onLock: () {}),
    );
    await tester.pumpAndSettle();

    expect(find.text('Siapa yang bertugas?'), findsOneWidget);
    expect(find.text('Budi'), findsOneWidget);
    expect(find.text('Kasir'), findsOneWidget);
    expect(find.text('Sari'), findsOneWidget);
    expect(find.text('Gudang'), findsOneWidget);

    await tester.tap(find.byKey(Key('operator-staff-${budi.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('operator-pin-step')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('operator-pin-field')), '9999');
    await tester.tap(find.byKey(const Key('operator-pin-submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('PIN salah'), findsOneWidget);
    expect(setup.session.activeStaffId, isNull);
    expect(activated, 0);

    await tester.enterText(find.byKey(const Key('operator-pin-field')), '1234');
    await tester.tap(find.byKey(const Key('operator-pin-submit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.textContaining('PIN salah'), findsNothing);
    expect(setup.session.activeStaffId, budi.id);
    expect(setup.session.activeStaffRole, StaffRole.cashier);
    expect(activated, 1);
  });

  testWidgets('staf tanpa PIN: panduan ramah, kembali, atau kunci toko', (
    WidgetTester tester,
  ) async {
    final sari = await staff.createStaff(
      name: 'Sari',
      role: StaffRole.warehouse,
    );
    await staff.createStaff(name: 'Budi', role: StaffRole.cashier, pin: '1234');
    setup.session.clearActiveStaff();
    var locked = 0;

    await tester.pumpWidget(
      buildScreen(onActivated: () {}, onLock: () => locked++),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('operator-staff-${sari.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('operator-no-pin')), findsOneWidget);
    expect(find.textContaining('PIN Sari belum diatur'), findsOneWidget);
    expect(find.textContaining('Kelola Staf'), findsOneWidget);

    await tester.tap(find.byKey(const Key('operator-no-pin-back')));
    await tester.pumpAndSettle();
    expect(find.text('Siapa yang bertugas?'), findsOneWidget);
    expect(setup.session.activeStaffId, isNull);

    await tester.tap(find.byKey(Key('operator-staff-${sari.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('operator-no-pin-lock')));
    await tester.pumpAndSettle();

    expect(locked, 1);
    expect(setup.session.activeStaffId, isNull);
  });

  testWidgets('satu staf aktif langsung dipilih tanpa layar pemilih', (
    WidgetTester tester,
  ) async {
    final owner = staff.listStaff(includeInactive: false).single;
    setup.session.clearActiveStaff();
    var activated = 0;

    await tester.pumpWidget(
      buildScreen(onActivated: () => activated++, onLock: () {}),
    );
    await tester.pumpAndSettle();

    expect(find.text('Siapa yang bertugas?'), findsNothing);
    expect(setup.session.activeStaffId, owner.id);
    expect(setup.session.activeStaffRole, StaffRole.owner);
    expect(activated, 1);
  });

  testWidgets('tombol kunci toko di daftar staf memanggil onLock', (
    WidgetTester tester,
  ) async {
    await staff.createStaff(name: 'Budi', role: StaffRole.cashier, pin: '1234');
    setup.session.clearActiveStaff();
    var locked = 0;

    await tester.pumpWidget(
      buildScreen(onActivated: () {}, onLock: () => locked++),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('operator-lock-button')));
    await tester.pumpAndSettle();

    expect(locked, 1);
  });
}
