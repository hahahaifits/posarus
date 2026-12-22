import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/auth/fast_unlock_offer_dialog.dart';
import 'package:kasir_app/features/auth/fast_unlock_offer_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpPage(
    WidgetTester tester, {
    required Future<void> Function() onEnable,
    Future<void> Function()? onSkip,
    VoidCallback? onDone,
  }) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: FastUnlockOfferPage(
          onEnable: onEnable,
          onSkip: onSkip ?? () async {},
          onDone: onDone ?? () {},
        ),
      ),
    );
  }

  testWidgets('halaman penuh menampilkan manfaat, batasan, dan dua tombol', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester, onEnable: () async {});

    expect(find.byKey(const Key('fast-unlock-offer-page')), findsOneWidget);
    expect(find.text('Aktifkan Buka Cepat?'), findsOneWidget);
    for (final benefit in kFastUnlockBenefits) {
      expect(find.text(benefit), findsOneWidget);
    }
    expect(find.text(kFastUnlockLimitationText), findsOneWidget);
    expect(find.byKey(const Key('fast-unlock-offer-enable')), findsOneWidget);
    expect(find.byKey(const Key('fast-unlock-offer-skip')), findsOneWidget);
    // Bukan dialog/popup.
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'Aktifkan meminta sekali lalu masuk beranda; batal tetap tenang',
    (WidgetTester tester) async {
      var attempts = 0;
      var doneCalls = 0;
      await pumpPage(
        tester,
        onEnable: () async {
          attempts++;
          if (attempts == 1) {
            throw const FastUnlockCancelledException('Prompt batal uji.');
          }
        },
        onDone: () => doneCalls++,
      );

      await tester.tap(find.byKey(const Key('fast-unlock-offer-enable')));
      await tester.pumpAndSettle();

      expect(attempts, 1);
      expect(doneCalls, 0);
      expect(find.byKey(const Key('fast-unlock-offer-page')), findsOneWidget);
      // Batal prompt bukan galat merah; halaman menampilkan ajakan tenang.
      expect(
        find.textContaining('Coba lagi atau pilih Lewati'),
        findsOneWidget,
      );
      final theme = Theme.of(tester.element(find.byType(FastUnlockOfferPage)));
      final notice = tester.widget<Text>(
        find.byKey(const Key('fast-unlock-offer-notice')),
      );
      expect(notice.style?.color, isNot(theme.colorScheme.error));

      // Percobaan kedua berhasil: langsung selesai ke beranda.
      await tester.tap(find.byKey(const Key('fast-unlock-offer-enable')));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(doneCalls, 1);
    },
  );

  testWidgets('Lewati mencatat pilihan lalu masuk beranda tanpa galat', (
    WidgetTester tester,
  ) async {
    var skipCalls = 0;
    var doneCalls = 0;
    await pumpPage(
      tester,
      onEnable: () async {},
      onSkip: () async => skipCalls++,
      onDone: () => doneCalls++,
    );

    await tester.tap(find.byKey(const Key('fast-unlock-offer-skip')));
    await tester.pumpAndSettle();

    expect(skipCalls, 1);
    expect(doneCalls, 1);
  });

  testWidgets('kegagalan lain menampilkan pesan aman dan tetap di halaman', (
    WidgetTester tester,
  ) async {
    var doneCalls = 0;
    await pumpPage(
      tester,
      onEnable: () async => throw const FastUnlockUnavailableException(
        'Buka Cepat belum siap: belum ada sidik jari atau wajah yang '
        'terdaftar.',
        unavailableCode: 'no_enrollment',
      ),
      onDone: () => doneCalls++,
    );

    await tester.tap(find.byKey(const Key('fast-unlock-offer-enable')));
    await tester.pumpAndSettle();

    expect(doneCalls, 0);
    expect(find.textContaining('belum ada sidik jari'), findsOneWidget);
    expect(find.byKey(const Key('fast-unlock-offer-page')), findsOneWidget);
  });
}
