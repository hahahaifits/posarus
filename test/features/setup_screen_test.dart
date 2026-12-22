import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';
import 'package:kasir_app/features/common/loading_texts.dart';
import 'package:kasir_app/features/common/pin_dot_field.dart';
import 'package:kasir_app/features/setup/setup_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  Future<void> pumpSetup(
    WidgetTester tester, {
    required Future<SetupResult> Function(SetupRequest request) onSetup,
    required void Function(AppSession session) onDone,
    Future<void> Function(AppSession session, String pin)? onSetPin,
    Future<FastUnlockOffer?> Function()? onTakeFastUnlockOffer,
    void Function(FastUnlockOffer offer, AppSession session)? onOfferFastUnlock,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(
          onSetup: onSetup,
          onDone: onDone,
          onSetPin: onSetPin,
          onTakeFastUnlockOffer: onTakeFastUnlockOffer,
          onOfferFastUnlock: onOfferFastUnlock,
        ),
      ),
    );
  }

  Future<void> fillForm(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('setup-store-name')),
      'Warung Bu Sari',
    );
    await tester.enterText(
      find.byKey(const Key('setup-password')),
      'rahasia-warung',
    );
    await tester.enterText(
      find.byKey(const Key('setup-confirm-password')),
      'rahasia-warung',
    );
  }

  testWidgets('form setup ringkas dengan urutan isian yang benar', (
    WidgetTester tester,
  ) async {
    await pumpSetup(
      tester,
      onSetup: (_) async =>
          throw const BootstrapStateException('Tidak dipakai'),
      onDone: (_) {},
    );

    expect(find.text('Isi data Toko Anda'), findsOneWidget);
    expect(find.textContaining('Isi data warung dulu'), findsNothing);
    expect(find.byType(TextField), findsNWidgets(3));

    final nameY = tester
        .getTopLeft(find.byKey(const Key('setup-store-name')))
        .dy;
    final passwordY = tester
        .getTopLeft(find.byKey(const Key('setup-password')))
        .dy;
    final confirmY = tester
        .getTopLeft(find.byKey(const Key('setup-confirm-password')))
        .dy;
    final timezoneY = tester
        .getTopLeft(find.byKey(const Key('setup-timezone')))
        .dy;

    expect(nameY, lessThan(passwordY));
    expect(passwordY, lessThan(confirmY));
    expect(confirmY, lessThan(timezoneY));
  });

  testWidgets('tombol mata menampilkan kata sandi secara terpisah', (
    WidgetTester tester,
  ) async {
    await pumpSetup(
      tester,
      onSetup: (_) async =>
          throw const BootstrapStateException('Tidak dipakai'),
      onDone: (_) {},
    );

    TextField passwordField() =>
        tester.widget<TextField>(find.byKey(const Key('setup-password')));
    TextField confirmField() => tester.widget<TextField>(
      find.byKey(const Key('setup-confirm-password')),
    );

    expect(passwordField().obscureText, isTrue);
    expect(confirmField().obscureText, isTrue);

    await tester.tap(find.byKey(const Key('setup-password-visibility')));
    await tester.pump();
    expect(passwordField().obscureText, isFalse);
    expect(confirmField().obscureText, isTrue);

    await tester.tap(find.byKey(const Key('setup-confirm-visibility')));
    await tester.pump();
    expect(passwordField().obscureText, isFalse);
    expect(confirmField().obscureText, isFalse);
  });

  testWidgets('form setup membuat toko lalu menampilkan kunci pemulihan', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_screen');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    AppSession? opened;

    await pumpSetup(
      tester,
      onSetup: (_) async => result,
      onDone: (session) => opened = session,
    );

    await tester.enterText(
      find.byKey(const Key('setup-store-name')),
      'Warung Bu Sari',
    );
    await tester.enterText(
      find.byKey(const Key('setup-password')),
      'rahasia-warung',
    );
    await tester.enterText(
      find.byKey(const Key('setup-confirm-password')),
      'rahasia-warung',
    );

    await tester.tap(find.text('Buat Toko'));
    await pumpUntil(
      tester,
      () => find.text('Catat Kunci Pemulihan').evaluate().isNotEmpty,
    );

    expect(find.text('Catat Kunci Pemulihan'), findsWidgets);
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
    await pumpSetup(
      tester,
      onSetup: (_) async =>
          throw const BootstrapStateException('Setup tidak boleh dipanggil.'),
      onDone: (_) {},
    );

    await tester.enterText(find.byKey(const Key('setup-store-name')), 'Warung');
    await tester.enterText(
      find.byKey(const Key('setup-password')),
      'password-satu',
    );
    await tester.enterText(
      find.byKey(const Key('setup-confirm-password')),
      'password-dua',
    );
    await tester.tap(find.text('Buat Toko'));
    await tester.pump();

    expect(
      find.text('Kata sandi dan ulangan kata sandi belum sama.'),
      findsOneWidget,
    );
  });

  testWidgets('alur empat tahap: enkripsi, lewati PIN, kunci pemulihan', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_stages');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    final pending = Completer<SetupResult>();
    SetupRequest? captured;
    var pinCalls = 0;
    AppSession? opened;

    await pumpSetup(
      tester,
      onSetup: (request) {
        captured = request;
        return pending.future;
      },
      onDone: (session) => opened = session,
      onSetPin: (session, pin) async => pinCalls++,
    );

    await fillForm(tester);
    await tester.tap(find.text('Buat Toko'));
    await tester.pump();

    // Tahap 2: progres enkripsi, tanpa isian PIN di formulir awal.
    expect(find.text('Menyiapkan Toko (Enkripsi)'), findsOneWidget);
    expect(find.text(kCreateStoreText), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Buat Toko Baru'), findsNothing);
    expect(captured!.storeName, 'Warung Bu Sari');
    expect(captured!.adminPin, isNull);

    pending.complete(result);
    await tester.pumpAndSettle();

    // Tahap 3: PIN opsional dengan tombol lewati.
    expect(find.text('Atur PIN Admin (Opsional)'), findsOneWidget);
    expect(find.byKey(const Key('setup-pin-field')), findsOneWidget);
    expect(find.byKey(const Key('setup-skip-pin')), findsOneWidget);
    expect(pinCalls, 0);

    await tester.tap(find.byKey(const Key('setup-skip-pin')));
    await tester.pumpAndSettle();

    // Tahap 4: kunci pemulihan.
    expect(find.text('Catat Kunci Pemulihan'), findsWidgets);
    expect(find.text(result.recoveryKey), findsOneWidget);
    expect(pinCalls, 0);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Masuk ke Aplikasi'));
    await tester.pump();

    expect(opened, same(result.session));
    opened!.lock();
  });

  testWidgets('simpan PIN menampilkan centang hijau sebelum lanjut', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_pin_ok');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    String? savedPin;
    var savedForSession = false;

    await pumpSetup(
      tester,
      onSetup: (_) async => result,
      onDone: (_) {},
      onSetPin: (session, pin) async {
        savedForSession = identical(session, result.session);
        savedPin = pin;
      },
    );

    await fillForm(tester);
    await tester.tap(find.text('Buat Toko'));
    await tester.pumpAndSettle();
    expect(find.text('Atur PIN Admin (Opsional)'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('setup-pin-field')), '2468');
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup-save-pin')));
    await tester.pump();
    await tester.pump();

    expect(savedPin, '2468');
    expect(savedForSession, isTrue);
    expect(find.byKey(const Key('pin-dot-success')), findsOneWidget);
    final icon = tester.widget<Icon>(find.byKey(const Key('pin-dot-success')));
    expect(icon.icon, Icons.check_circle_rounded);
    expect(icon.color, kPinSuccessColor);
    // Centang tampil sebentar di tahap PIN, belum pindah tahap.
    expect(find.text('Atur PIN Admin (Opsional)'), findsOneWidget);
    expect(find.text('Catat Kunci Pemulihan'), findsNothing);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.text('Catat Kunci Pemulihan'), findsWidgets);
    expect(find.text(result.recoveryKey), findsOneWidget);
  });

  testWidgets('PIN kurang dari 4 angka ditolak di tahap PIN', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_pin_bad');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    String? savedPin;

    await pumpSetup(
      tester,
      onSetup: (_) async => result,
      onDone: (_) {},
      onSetPin: (session, pin) async => savedPin = pin,
    );

    await fillForm(tester);
    await tester.tap(find.text('Buat Toko'));
    await tester.pumpAndSettle();
    expect(find.text('Atur PIN Admin (Opsional)'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('setup-pin-field')), '12');
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup-save-pin')));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('PIN admin harus 4-6 angka.'), findsOneWidget);
    expect(savedPin, isNull);
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);
    // Titik dikosongkan setelah getar error, tahap tidak berpindah.
    expect(find.text('Atur PIN Admin (Opsional)'), findsOneWidget);
  });

  testWidgets('tawaran Buka Cepat #1 diteruskan ke gerbang, bukan dialog', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_offer');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    FastUnlockOffer? offered;
    AppSession? offeredSession;
    AppSession? opened;

    await pumpSetup(
      tester,
      onSetup: (_) async => result,
      onDone: (session) => opened = session,
      onTakeFastUnlockOffer: () async =>
          const FastUnlockOffer(stage: FastUnlockOfferStage.setup),
      onOfferFastUnlock: (offer, session) {
        offered = offer;
        offeredSession = session;
      },
    );

    await fillForm(tester);
    await tester.tap(find.text('Buat Toko'));
    await pumpUntil(
      tester,
      () => find.text('Catat Kunci Pemulihan').evaluate().isNotEmpty,
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Masuk ke Aplikasi'));
    await tester.pumpAndSettle();

    // Setup menyerahkan tawaran ke halaman penuh; tidak ada dialog di sini dan
    // beranda belum dibuka.
    expect(find.byKey(const Key('fast-unlock-offer-dialog')), findsNothing);
    expect(offered?.stage, FastUnlockOfferStage.setup);
    expect(offeredSession, same(result.session));
    expect(opened, isNull);
  });

  testWidgets('perangkat tidak didukung: langsung ke beranda tanpa tawaran', (
    WidgetTester tester,
  ) async {
    final directory = createTestDirectory('posarus_setup_offer_skip');
    addTearDown(() => deleteTestDirectory(directory));
    final result = (await tester.runAsync(
      () => fastSetup(testPaths(directory)),
    ))!;
    addTearDown(result.session.lock);
    AppSession? opened;
    var offerCalls = 0;

    await pumpSetup(
      tester,
      onSetup: (_) async => result,
      onDone: (session) => opened = session,
      onTakeFastUnlockOffer: () async => null,
      onOfferFastUnlock: (_, _) => offerCalls++,
    );

    await fillForm(tester);
    await tester.tap(find.text('Buat Toko'));
    await pumpUntil(
      tester,
      () => find.text('Catat Kunci Pemulihan').evaluate().isNotEmpty,
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Masuk ke Aplikasi'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fast-unlock-offer-dialog')), findsNothing);
    expect(offerCalls, 0);
    expect(opened, same(result.session));
    opened!.lock();
  });
}
