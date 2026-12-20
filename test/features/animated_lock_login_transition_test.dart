/// Tes terpisah untuk animasi gembok login (tanpa PBKDF2 sungguhan).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/auth/animated_lock_login_transition.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  LockLoginState state = LockLoginState.idle;
  int completed = 0;

  void _set(LockLoginState next) => setState(() => state = next);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedLockLoginTransition(
                  state: state,
                  onSuccessAnimationComplete: () =>
                      setState(() => completed += 1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const TextField(
                        decoration: InputDecoration(labelText: 'Kata sandi'),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const Key('demo-submit'),
                        onPressed: () {},
                        child: const Text('Masuk'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in const <String, LockLoginState>{
                      'state-idle': LockLoginState.idle,
                      'state-loading': LockLoginState.loading,
                      'state-success': LockLoginState.success,
                      'state-failure': LockLoginState.failure,
                    }.entries)
                      TextButton(
                        key: Key(entry.key),
                        onPressed: () => _set(entry.value),
                        child: Text(entry.key),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

IconData _icon(WidgetTester tester) =>
    tester.widget<Icon>(find.byKey(const Key('animated-lock-icon'))).icon ??
    Icons.help_outline;

Color? _iconColor(WidgetTester tester) =>
    tester.widget<Icon>(find.byKey(const Key('animated-lock-icon'))).color;

double _iconFade(WidgetTester tester) => tester
    .widget<Opacity>(find.byKey(const Key('animated-lock-opacity')))
    .opacity;

double _shakeX(WidgetTester tester) => tester
    .widget<Transform>(find.byKey(const Key('animated-lock-shake')))
    .transform
    .storage[12];

double _formOpacity(WidgetTester tester) {
  final fade = tester.widget<FadeTransition>(
    find
        .descendant(
          of: find.byKey(const Key('animated-lock-form')),
          matching: find.byType(FadeTransition),
        )
        .first,
  );
  return fade.opacity.value;
}

_HarnessState _harness(WidgetTester tester) =>
    tester.state<_HarnessState>(find.byType(_Harness));

Future<void> _tapState(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}

void main() {
  testWidgets('idle: gembok terkunci diam dan form penuh', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(const _Harness());

    expect(_icon(tester), Icons.lock_rounded);
    expect(_iconFade(tester), 1);
    expect(_formOpacity(tester), 1);
    expect(_shakeX(tester), 0);

    await tester.pump(const Duration(milliseconds: 600));
    expect(_shakeX(tester), 0);
    expect(_harness(tester).completed, 0);
  });

  testWidgets('loading: gembok berguncang horizontal berulang', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(const _Harness());
    await _tapState(tester, 'state-loading');

    expect(_icon(tester), Icons.lock_rounded);
    expect(_formOpacity(tester), 1);

    final samples = <double>[];
    for (var pump = 0; pump < 12; pump++) {
      await tester.pump(const Duration(milliseconds: 20));
      samples.add(_shakeX(tester));
    }

    expect(samples.any((offset) => offset != 0), isTrue);
    expect(samples.toSet().length, greaterThan(1));
    expect(samples.every((offset) => offset.abs() <= 7.0001), isTrue);

    // Kembali diam agar tidak ada ticker yang berjalan di akhir tes.
    await _tapState(tester, 'state-idle');
    await tester.pump(const Duration(milliseconds: 200));
    expect(_shakeX(tester), 0);
  });

  testWidgets('success: form memudar, gembok terbuka ke tengah lalu hilang', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(const _Harness());
    await _tapState(tester, 'state-loading');
    await tester.pump(const Duration(milliseconds: 100));

    await _tapState(tester, 'state-success');
    await tester.pump(const Duration(milliseconds: 140));

    expect(_icon(tester), Icons.lock_open_rounded);
    expect(_formOpacity(tester), lessThan(1));
    expect(_formOpacity(tester), greaterThan(0));

    await tester.pump(const Duration(milliseconds: 300));
    expect(_formOpacity(tester), 0);
    expect(_iconFade(tester), 1);
    expect(_harness(tester).completed, 0);

    await tester.pump(const Duration(milliseconds: 200));
    expect(_iconFade(tester), lessThan(1));
    expect(_iconFade(tester), greaterThan(0));

    await tester.pump(const Duration(milliseconds: 200));
    expect(_iconFade(tester), 0);
    expect(_harness(tester).completed, 1);

    await tester.pump(const Duration(milliseconds: 400));
    expect(_harness(tester).completed, 1);
  });

  testWidgets('failure: guncangan berhenti, gembok merah getar sekali', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(const _Harness());
    await _tapState(tester, 'state-loading');
    await tester.pump(const Duration(milliseconds: 100));

    await _tapState(tester, 'state-failure');

    final context = tester.element(find.byType(AnimatedLockLoginTransition));
    final errorColor = Theme.of(context).colorScheme.error;
    expect(_icon(tester), Icons.lock_rounded);
    expect(_iconColor(tester), errorColor);
    expect(_formOpacity(tester), 1);

    await tester.pump(const Duration(milliseconds: 60));
    expect(_shakeX(tester), isNot(0));

    await tester.pump(const Duration(milliseconds: 400));
    expect(_shakeX(tester), 0);
    expect(_harness(tester).completed, 0);

    await tester.pump(const Duration(milliseconds: 500));
    expect(_shakeX(tester), 0);
    expect(_harness(tester).completed, 0);
    expect(_formOpacity(tester), 1);
  });
}
