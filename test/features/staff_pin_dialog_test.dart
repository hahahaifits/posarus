import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/features/auth/staff_pin_dialog.dart';
import 'package:material_ui/material_ui.dart';

Widget _host({
  required Future<StaffPinCheck> Function(String pin) onVerify,
  required void Function(bool) onResult,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () async {
              final result = await showStaffPinDialog(
                context,
                staffName: 'Admin',
                onVerify: onVerify,
              );
              onResult(result);
            },
            child: const Text('Buka PIN'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('tampilan lockout menampilkan waktu kunci', (
    WidgetTester tester,
  ) async {
    final lockedUntil = DateTime.utc(2026, 12, 19, 4, 5);
    await tester.pumpWidget(
      _host(
        onVerify: (_) async => StaffPinCheck(
          outcome: StaffPinOutcome.locked,
          failedAttempts: 5,
          lockedUntil: lockedUntil,
        ),
        onResult: (_) {},
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    expect(find.text('PIN Admin'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();

    expect(find.textContaining('PIN terkunci sampai'), findsOneWidget);
  });

  testWidgets('PIN benar menutup dialog dengan hasil true', (
    WidgetTester tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      _host(
        onVerify: (_) async => const StaffPinCheck(
          outcome: StaffPinOutcome.verified,
          failedAttempts: 0,
        ),
        onResult: (value) => result = value,
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();

    expect(result, isTrue);
    expect(find.text('PIN Admin'), findsNothing);
  });

  testWidgets('PIN belum diatur memberi pesan ramah', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        onVerify: (_) async => const StaffPinCheck(
          outcome: StaffPinOutcome.notConfigured,
          failedAttempts: 0,
        ),
        onResult: (_) {},
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();

    expect(find.textContaining('PIN petugas ini belum diatur'), findsOneWidget);
  });
}
