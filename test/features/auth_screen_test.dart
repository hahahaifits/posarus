import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/recovery_key.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/auth/auth_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  const bootstrap = AppBootstrap();

  testWidgets('kata sandi salah ditolak lalu kata sandi benar membuka sesi', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_auth_screen');
    addTearDown(() => deleteTestDirectory(directory));
    final paths = testPaths(directory);
    final setup = (await tester.runAsync(() => fastSetup(paths)))!;
    setup.session.lock();
    final session = (await tester.runAsync(
      () => bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      ),
    ))!;
    addTearDown(session.lock);
    AppSession? opened;

    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          onLogin: (password) async {
            if (password == 'password-uji-123') {
              return session;
            }
            throw const BootstrapAuthException(
              'Kata sandi salah. Coba lagi dengan hati-hati.',
            );
          },
          onResetPassword: (_, _) async {},
          onUnlocked: (value) => opened = value,
        ),
      ),
    );

    final passwordField = find.byType(TextField).first;
    await tester.enterText(passwordField, 'salah-sekali');
    await tester.tap(find.text('Masuk'));
    await pumpUntil(
      tester,
      () => find.textContaining('Kata sandi salah').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Kata sandi salah'), findsOneWidget);
    expect(opened, isNull);

    await tester.enterText(passwordField, 'password-uji-123');
    await tester.tap(find.text('Masuk'));
    await pumpUntil(tester, () => opened != null);

    expect(opened, isNotNull);
    expect(opened!.isOpen, isTrue);
    opened!.lock();
  });

  testWidgets('alur lupa kata sandi memakai kunci pemulihan', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_auth_recovery');
    addTearDown(() => deleteTestDirectory(directory));
    final paths = testPaths(directory);
    final setup = (await tester.runAsync(() => fastSetup(paths)))!;
    setup.session.lock();
    addTearDown(setup.session.lock);

    String? submittedKey;
    String? submittedPassword;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          onLogin: (_) async => throw const BootstrapAuthException('x'),
          onResetPassword: (recoveryKey, newPassword) async {
            submittedKey = recoveryKey;
            submittedPassword = newPassword;
          },
          onUnlocked: (_) {},
        ),
      ),
    );

    await tester.tap(find.text('Lupa kata sandi?'));
    await tester.pump();
    expect(find.text('Buka dengan Kunci Pemulihan'), findsOneWidget);

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(0), setup.recoveryKey);
    await tester.enterText(fields.at(1), 'password-pulih-789');
    await tester.enterText(fields.at(2), 'password-pulih-789');
    await tester.tap(find.text('Buka & Simpan Kata Sandi Baru'));
    await pumpUntil(
      tester,
      () => find
          .textContaining('Kata sandi baru sudah tersimpan')
          .evaluate()
          .isNotEmpty,
    );

    expect(
      find.textContaining('Kata sandi baru sudah tersimpan'),
      findsOneWidget,
    );
    expect(submittedKey, normalizeRecoveryKey(setup.recoveryKey));
    expect(submittedPassword, 'password-pulih-789');
  });

  testWidgets('kunci pemulihan berformat salah ditolak sebelum KDF', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          onLogin: (_) async => throw const BootstrapAuthException('x'),
          onResetPassword: (_, _) async {},
          onUnlocked: (_) {},
        ),
      ),
    );

    await tester.tap(find.text('Lupa kata sandi?'));
    await tester.pump();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'pendek');
    await tester.enterText(fields.at(1), 'password-pulih-789');
    await tester.enterText(fields.at(2), 'password-pulih-789');
    await tester.tap(find.text('Buka & Simpan Kata Sandi Baru'));
    await tester.pump();

    expect(
      find.textContaining('Kunci pemulihan harus 25 karakter'),
      findsOneWidget,
    );
  });
}
