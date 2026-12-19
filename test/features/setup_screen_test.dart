import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/setup/setup_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  testWidgets('form setup membuat toko lalu menampilkan kunci pemulihan', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final directory = createTestDirectory('posarus_setup_screen');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    AppSession? opened;

    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(
          onSetup: (_) async => result,
          onDone: (session) => opened = session,
        ),
      ),
    );

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(0), 'Warung Bu Sari');
    await tester.enterText(fields.at(1), 'rahasia-warung');
    await tester.enterText(fields.at(2), 'rahasia-warung');

    await tester.tap(find.text('Buat Toko'));
    await pumpUntil(
      tester,
      () => find.text('Catat Kunci Pemulihan').evaluate().isNotEmpty,
    );

    expect(find.text('Catat Kunci Pemulihan'), findsOneWidget);
    expect(
      find.text('Penting: kunci ini hanya muncul sekali.'),
      findsOneWidget,
    );
    expect(find.text(result.recoveryKey), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Masuk ke Aplikasi'));
    await tester.pump();

    expect(opened, isNotNull);
    expect(opened!.isOpen, isTrue);
    opened!.lock();
  });

  testWidgets('form menolak kata sandi yang tidak sama', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(
          onSetup: (_) async => throw const BootstrapStateException(
            'Setup tidak boleh dipanggil.',
          ),
          onDone: (_) {},
        ),
      ),
    );

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Warung');
    await tester.enterText(fields.at(1), 'password-satu');
    await tester.enterText(fields.at(2), 'password-dua');
    await tester.tap(find.text('Buat Toko'));
    await tester.pump();

    expect(
      find.text('Kata sandi dan ulangan kata sandi belum sama.'),
      findsOneWidget,
    );
  });
}
