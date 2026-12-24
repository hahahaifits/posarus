import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/auth/auth_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

const _activeStatus = DeviceVaultStatus(
  supported: true,
  optedIn: true,
  hasEntry: true,
);

Widget _authScreen({
  Key? key,
  Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus,
  Future<FastUnlockOutcome> Function()? onFastUnlock,
  Future<AppSession> Function(String password)? onLogin,
  Widget Function(BuildContext context, AppSession session)? homeBuilder,
  bool autoPrompt = true,
}) => MaterialApp(
  home: AuthScreen(
    key: key,
    onLogin:
        onLogin ??
        (_) async => throw const BootstrapAuthException(
          'Kata sandi salah. Coba lagi dengan hati-hati.',
        ),
    onResetPassword: (_, _) async {},
    onUnlocked: (_) {},
    homeBuilder: homeBuilder,
    loadDeviceVaultStatus: loadDeviceVaultStatus,
    onFastUnlock: onFastUnlock,
    autoPrompt: autoPrompt,
  ),
);

Future<void> _useNarrowPhone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(360, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  testWidgets(
    'aktif + entri valid: Masuk melebar + ikon sidik jari 52 dp di kanan',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      var calls = 0;
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async {
            calls++;
            throw const FastUnlockCancelledException('Prompt batal.');
          },
        ),
      );
      await pumpUntil(tester, () => calls == 1);
      await tester.pumpAndSettle();

      final loginFinder = find.byKey(const Key('auth-login-button'));
      final iconFinder = find.byKey(const Key('auth-fast-unlock-button'));
      expect(loginFinder, findsOneWidget);
      expect(iconFinder, findsOneWidget);
      expect(
        find.ancestor(of: loginFinder, matching: find.byType(Expanded)),
        findsOneWidget,
      );
      final masukSize = tester.getSize(loginFinder);
      final iconSize = tester.getSize(iconFinder);
      expect(masukSize.width, greaterThan(200));
      expect(masukSize.width, lessThan(320));
      expect(iconSize.width, inInclusiveRange(48, 56));
      expect(iconSize.height, inInclusiveRange(48, 56));
      expect(find.byTooltip('Masuk dengan biometrik'), findsOneWidget);
      expect(find.bySemanticsLabel('Masuk dengan biometrik'), findsOneWidget);

      // Kontrol lama di layar masuk sudah dipindahkan ke Pengaturan.
      expect(find.byKey(const Key('auth-fast-unlock-toggle')), findsNothing);
      expect(find.text('Buka Cepat (eksperimen)'), findsNothing);
    },
  );

  testWidgets(
    'tidak aktif/tidak didukung/tanpa entri/rusak: ikon hilang, Masuk penuh',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      final variants = <String, DeviceVaultStatus>{
        'tidak didukung': const DeviceVaultStatus.unavailable(),
        'belum opt-in': const DeviceVaultStatus(
          supported: true,
          optedIn: false,
          hasEntry: false,
        ),
        'tanpa entri': const DeviceVaultStatus(
          supported: true,
          optedIn: true,
          hasEntry: false,
        ),
        'entri rusak': const DeviceVaultStatus(
          supported: true,
          optedIn: true,
          hasEntry: true,
          entryInvalid: true,
        ),
      };
      for (final entry in variants.entries) {
        var calls = 0;
        final status = entry.value;
        await tester.pumpWidget(
          _authScreen(
            key: ValueKey<String>(entry.key),
            loadDeviceVaultStatus: () async => status,
            onFastUnlock: () async {
              calls++;
              throw const FastUnlockCancelledException('Prompt batal.');
            },
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('auth-fast-unlock-button')),
          findsNothing,
          reason: entry.key,
        );
        final size = tester.getSize(find.byKey(const Key('auth-login-button')));
        expect(size.width, closeTo(320, 0.5), reason: entry.key);
        expect(calls, 0, reason: entry.key);
      }
    },
  );

  testWidgets(
    'prompt otomatis sekali; rebuild & inactive tidak mengulang; paused/hidden '
    'mereset',
    (WidgetTester tester) async {
      final rebuild = ValueNotifier<int>(0);
      addTearDown(rebuild.dispose);
      var calls = 0;
      await tester.pumpWidget(
        ValueListenableBuilder<int>(
          valueListenable: rebuild,
          builder: (context, _, _) => _authScreen(
            key: const ValueKey<String>('auth-stabil'),
            loadDeviceVaultStatus: () async => _activeStatus,
            onFastUnlock: () async {
              calls++;
              throw const FastUnlockCancelledException('Prompt batal.');
            },
          ),
        ),
      );
      await pumpUntil(tester, () => calls == 1);
      await tester.pumpAndSettle();
      expect(calls, 1);

      // Rebuild biasa tidak memicu prompt lagi.
      rebuild.value++;
      await tester.pump();
      await tester.pump();
      expect(calls, 1);

      // Dialog sistem/notifikasi (inactive -> resumed) tidak mereset.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(calls, 1);

      // Benar-benar ke latar belakang lalu kembali: satu kali lagi.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpUntil(tester, () => calls == 2);
      await tester.pumpAndSettle();
      expect(calls, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpUntil(tester, () => calls == 3);
      await tester.pumpAndSettle();
      expect(calls, 3);
    },
  );

  testWidgets(
    'batal prompt: tenang tanpa galat merah, tetap bisa ketik sandi',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      var fastCalls = 0;
      var loginCalled = false;
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async {
            fastCalls++;
            throw const FastUnlockCancelledException(
              'Permintaan biometrik dibatalkan.',
            );
          },
          onLogin: (password) async {
            loginCalled = true;
            throw const BootstrapAuthException(
              'Kata sandi salah. Coba lagi dengan hati-hati.',
            );
          },
        ),
      );
      await pumpUntil(tester, () => fastCalls == 1);
      await tester.pumpAndSettle();

      expect(find.textContaining('dibatalkan'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      final theme = Theme.of(tester.element(find.byType(AuthScreen)));
      for (final element in find.byType(Text).evaluate()) {
        final text = element.widget as Text;
        expect(
          text.style?.color,
          isNot(theme.colorScheme.error),
          reason:
              'Tidak boleh ada teks galat merah setelah batal: ${text.data}',
        );
      }

      // Tombol sidik jari masih bisa ditekan manual; batal lagi tetap tenang.
      await tester.tap(find.byKey(const Key('auth-fast-unlock-button')));
      await pumpUntil(tester, () => fastCalls == 2);
      await tester.pumpAndSettle();
      expect(find.textContaining('dibatalkan'), findsNothing);

      // Kata sandi tetap bisa diketik dan dikirim.
      await tester.enterText(find.byType(TextField), 'password-uji-123');
      await tester.tap(find.byKey(const Key('auth-login-button')));
      await pumpUntil(tester, () => loginCalled);
      expect(loginCalled, isTrue);
    },
  );

  testWidgets(
    'autoPrompt false: tidak ada prompt otomatis, sidik jari tetap manual',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      var calls = 0;
      await tester.pumpWidget(
        _authScreen(
          autoPrompt: false,
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async {
            calls++;
            throw const FastUnlockCancelledException('Prompt batal.');
          },
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(calls, 0);
      expect(find.byKey(const Key('auth-fast-unlock-button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('auth-fast-unlock-button')));
      await pumpUntil(tester, () => calls == 1);
      expect(calls, 1);
    },
  );

  testWidgets(
    'kunci manual dari beranda (hasil rute true) tidak memicu prompt ulang',
    (WidgetTester tester) async {
      final directory = createTestDirectory('posarus_auth_manual_lock');
      addTearDown(() => deleteTestDirectory(directory));
      final setup = (await tester.runAsync(
        () => fastSetup(testPaths(directory)),
      ))!;
      addTearDown(() {
        if (setup.session.isOpen) {
          setup.session.lock();
        }
      });

      var calls = 0;
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async {
            calls++;
            throw const FastUnlockCancelledException('Prompt batal.');
          },
          onLogin: (_) async => setup.session,
          homeBuilder: (context, session) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('demo-manual-lock'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Kunci Toko'),
              ),
            ),
          ),
        ),
      );
      // Start aplikasi: prompt otomatis sekali memang wajar.
      await pumpUntil(tester, () => calls == 1);
      await tester.pumpAndSettle();
      calls = 0;

      await tester.enterText(find.byType(TextField), 'password-uji-123');
      await tester.tap(find.byKey(const Key('auth-login-button')));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('demo-manual-lock')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const Key('demo-manual-lock')));
      await tester.pumpAndSettle();

      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(calls, 0);
      expect(setup.session.isOpen, isFalse);

      await tester.tap(find.byKey(const Key('auth-fast-unlock-button')));
      await pumpUntil(tester, () => calls == 1);
      expect(calls, 1);
    },
  );

  testWidgets(
    'no_device_lock: pesan sesuai penyebab + kode, bukan teks Android-only',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      var loginCalled = false;
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async => throw const FastUnlockUnavailableException(
            'Buka Cepat belum bisa dipakai: perangkat ini belum punya kunci '
            'layar (PIN, pola, atau kata sandi). Masuk dengan kata sandi '
            'admin, lalu pasang kunci layar lebih dulu.',
            unavailableCode: DeviceVaultUnavailableCode.noDeviceLock,
          ),
          onLogin: (password) async {
            loginCalled = true;
            throw const BootstrapAuthException(
              'Kata sandi salah. Coba lagi dengan hati-hati.',
            );
          },
        ),
      );
      await pumpUntil(
        tester,
        () => find
            .textContaining('belum punya kunci layar')
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('belum punya kunci layar'), findsOneWidget);
      expect(find.textContaining('Kode: no_device_lock'), findsOneWidget);
      expect(find.textContaining('hanya tersedia di Android'), findsNothing);
      expect(find.byKey(const Key('auth-fast-unlock-button')), findsNothing);
      final size = tester.getSize(find.byKey(const Key('auth-login-button')));
      expect(size.width, closeTo(320, 0.5));

      // Kata sandi admin tetap bisa dipakai sebagai jalur cadangan.
      await tester.enterText(find.byType(TextField), 'password-uji-123');
      await tester.tap(find.byKey(const Key('auth-login-button')));
      await pumpUntil(tester, () => loginCalled);
      expect(loginCalled, isTrue);
    },
  );

  testWidgets(
    'keystore_invalidated: kode aman diteruskan, ikon hilang, Masuk penuh',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async => throw const FastUnlockUnavailableException(
            'Kunci Buka Cepat sudah tidak berlaku. Masuk dengan kata sandi '
            'admin untuk menyiapkannya lagi.',
            unavailableCode: DeviceVaultUnavailableCode.keystoreInvalidated,
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find
            .textContaining('Kode: keystore_invalidated')
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Kode: keystore_invalidated'), findsOneWidget);
      expect(find.textContaining('hanya tersedia di Android'), findsNothing);
      expect(find.byKey(const Key('auth-fast-unlock-button')), findsNothing);
      final size = tester.getSize(find.byKey(const Key('auth-login-button')));
      expect(size.width, closeTo(320, 0.5));
    },
  );

  testWidgets(
    'galat/entri tidak valid: entri dihapus, DEK di-zero, ikon hilang, pesan ramah',
    (WidgetTester tester) async {
      await _useNarrowPhone(tester);
      final vault = FakeDeviceVault()
        ..optedIn = true
        ..binding = 'e' * 64
        ..dek = Uint8List.fromList(List<int>.filled(32, 3));
      await tester.pumpWidget(
        _authScreen(
          loadDeviceVaultStatus: () async => _activeStatus,
          onFastUnlock: () async {
            await vault.clear();
            throw const BootstrapAuthException(
              'Buka Cepat tidak bisa dipakai di perangkat ini. Masuk dengan '
              'kata sandi admin untuk membuka data.',
            );
          },
        ),
      );
      await pumpUntil(
        tester,
        () => find
            .textContaining('Masuk dengan kata sandi admin')
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(await vault.hasEntry(), isFalse);
      expect(vault.dek, isNull);
      expect(vault.clearCount, greaterThan(0));
      expect(find.byKey(const Key('auth-fast-unlock-button')), findsNothing);
      expect(
        find.textContaining('Masuk dengan kata sandi admin'),
        findsOneWidget,
      );
      final size = tester.getSize(find.byKey(const Key('auth-login-button')));
      expect(size.width, closeTo(320, 0.5));
    },
  );
}
