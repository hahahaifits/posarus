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

  testWidgets('6 digit langsung auto-submit tepat sekali', (
    WidgetTester tester,
  ) async {
    var calls = 0;
    bool? result;
    await tester.pumpWidget(
      _host(
        onVerify: (_) async {
          calls++;
          return const StaffPinCheck(
            outcome: StaffPinOutcome.verified,
            failedAttempts: 0,
          );
        },
        onResult: (value) => result = value,
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();

    expect(calls, 1);
    // Rebuild status sukses tidak boleh mengirim ulang.
    await tester.pump();
    expect(calls, 1);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('PIN Admin'), findsNothing);
  });

  testWidgets('6 digit salah auto-submit sekali lalu input baru dicoba lagi', (
    WidgetTester tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _host(
        onVerify: (_) async {
          calls++;
          return StaffPinCheck(
            outcome: StaffPinOutcome.rejected,
            failedAttempts: calls,
          );
        },
        onResult: (_) {},
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '111111');
    await tester.pump();
    expect(calls, 1);

    // Rebuild/shake tidak mengirim ulang; setelah titik dikosongkan, input
    // 6 digit berikutnya boleh memicu satu verifikasi baru.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(calls, 1);
    await tester.enterText(find.byType(TextField), '222222');
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('di bawah batas 6 digit tidak auto-submit', (
    WidgetTester tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _host(
        onVerify: (_) async {
          calls++;
          return StaffPinCheck(
            outcome: StaffPinOutcome.rejected,
            failedAttempts: calls,
          );
        },
        onResult: (_) {},
      ),
    );

    await tester.tap(find.text('Buka PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.pump();
    expect(calls, 0);

    await tester.tap(find.text('Setujui'));
    await tester.pump();
    expect(calls, 1);
  });
}
