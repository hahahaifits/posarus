/// Tes teks verifikasi kata sandi dan transisi rute login -> halaman utama.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/auth/auth_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  const verificationText =
      'Sedang memverifikasi kata sandi. Proses berlangsung sekitar 5 detik.';

  testWidgets('teks verifikasi tampil persis dan keyboard ditutup', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_auth_loading');
    addTearDown(() => deleteTestDirectory(directory));
    final setup = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(() {
      if (setup.session.isOpen) {
        setup.session.lock();
      }
    });

    AppSession? unlocked;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          onLogin: (_) async {
            await Future<void>.delayed(const Duration(seconds: 1));
            return setup.session;
          },
          onResetPassword: (_, _) async {},
          onUnlocked: (session) => unlocked = session,
        ),
      ),
    );

    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'password-uji-123');
    await tester.tap(find.text('Masuk'));
    await tester.pump();

    expect(find.text(verificationText), findsOneWidget);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isFalse);

    // Selesaikan verifikasi lalu animasi sukses.
    await tester.pump(const Duration(seconds: 1));
    await pumpUntil(tester, () => unlocked != null);

    expect(unlocked, isNotNull);
    expect(find.text(verificationText), findsNothing);
  });

  testWidgets('login sukses membuka halaman utama lewat rute fade', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_auth_route');
    addTearDown(() => deleteTestDirectory(directory));
    final setup = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(() {
      if (setup.session.isOpen) {
        setup.session.lock();
      }
    });

    var unlockedCalled = false;
    var homeBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          onLogin: (_) async => setup.session,
          onResetPassword: (_, _) async {},
          onUnlocked: (_) => unlockedCalled = true,
          homeBuilder: (context, session) {
            homeBuilds += 1;
            return Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('HALAMAN UTAMA'),
                    TextButton(
                      key: const Key('demo-lock'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Kunci'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'password-uji-123');
    await tester.tap(find.text('Masuk'));
    await pumpUntil(
      tester,
      () => find.text('HALAMAN UTAMA').evaluate().isNotEmpty,
      maxPumps: 150,
    );

    expect(find.text('HALAMAN UTAMA'), findsOneWidget);
    expect(homeBuilds, 1);
    expect(unlockedCalled, isFalse);
    final route = ModalRoute.of(tester.element(find.text('HALAMAN UTAMA')));
    expect(route, isA<PageRouteBuilder<void>>());

    await tester.tap(find.byKey(const Key('demo-lock')));
    await tester.pumpAndSettle();

    expect(find.text('HALAMAN UTAMA'), findsNothing);
    expect(find.text('Masuk'), findsOneWidget);
    expect(setup.session.isOpen, isFalse);
  });
}
