import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/common/pin_dot_field.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

/// Jumlah seluruh titik yang tampil di deretan PIN.
int _dotCount(WidgetTester tester) => tester
    .widgetList<AnimatedContainer>(
      find.descendant(
        of: find.byKey(const Key('pin-dot-row')),
        matching: find.byType(AnimatedContainer),
      ),
    )
    .length;

/// Warna titik yang sedang terisi (punya `BoxDecoration.color`).
List<Color> _filledDotColors(WidgetTester tester) => [
  for (final container in tester.widgetList<AnimatedContainer>(
    find.descendant(
      of: find.byKey(const Key('pin-dot-row')),
      matching: find.byType(AnimatedContainer),
    ),
  ))
    if (container.decoration case final BoxDecoration decoration
        when decoration.color != null)
      decoration.color!,
];

int _filledDotCount(WidgetTester tester) => _filledDotColors(tester).length;

/// Geseran horizontal terbesar yang terlihat (efek getar saat error).
double _maxShakeOffset(WidgetTester tester) {
  var maxOffset = 0.0;
  for (final transform in tester.widgetList<Transform>(
    find.descendant(
      of: find.byType(PinDotField),
      matching: find.byType(Transform),
    ),
  )) {
    maxOffset = math.max(maxOffset, transform.transform.storage[12].abs());
  }
  return maxOffset;
}

void main() {
  testWidgets('tanpa ikon mata dan titik mengikuti jumlah digit', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        PinDotField(controller: controller, fieldKey: const Key('pin-field')),
      ),
    );
    await tester.pumpAndSettle();

    // Empat titik kosong sebagai keadaan awal, tanpa ikon mata sama sekali.
    expect(_dotCount(tester), 4);
    expect(_filledDotCount(tester), 0);
    expect(find.byIcon(Icons.visibility), findsNothing);
    expect(find.byIcon(Icons.visibility_off), findsNothing);

    await tester.enterText(find.byKey(const Key('pin-field')), '12ab3');
    await tester.pumpAndSettle();
    // Non-digit dibuang oleh formatter, jadi hanya 3 digit terisi.
    expect(controller.text, '123');
    expect(_dotCount(tester), 4);
    expect(_filledDotCount(tester), 3);

    await tester.enterText(find.byKey(const Key('pin-field')), '1234');
    await tester.pumpAndSettle();
    expect(_dotCount(tester), 4);
    expect(_filledDotCount(tester), 4);

    await tester.enterText(find.byKey(const Key('pin-field')), '12345');
    await tester.pumpAndSettle();
    expect(_dotCount(tester), 5);
    expect(_filledDotCount(tester), 5);

    await tester.enterText(find.byKey(const Key('pin-field')), '123456');
    await tester.pumpAndSettle();
    expect(_dotCount(tester), 6);
    expect(_filledDotCount(tester), 6);

    // Lebih dari 6 digit dipotong, bukan dibiarkan lewat batas.
    await tester.enterText(find.byKey(const Key('pin-field')), '1234567890');
    await tester.pumpAndSettle();
    expect(controller.text, '123456');
    expect(_dotCount(tester), 6);
    expect(_filledDotCount(tester), 6);

    expect(find.byIcon(Icons.visibility), findsNothing);
    expect(find.byIcon(Icons.visibility_off), findsNothing);
  });

  testWidgets('status error: titik merah, getar, lalu dikosongkan', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController(text: '1234');
    addTearDown(controller.dispose);
    final changes = <String>[];

    await tester.pumpWidget(
      _host(
        PinDotField(
          controller: controller,
          status: PinDotFieldStatus.error,
          onChanged: changes.add,
        ),
      ),
    );
    await tester.pump();

    final errorColor = Theme.of(tester.element(find.byType(PinDotField)))
        .colorScheme
        .error;
    expect(_filledDotCount(tester), 4);
    expect(_filledDotColors(tester), everyElement(errorColor));
    // Warna merah berbeda dari warna isian biasa (primary).
    expect(
      Theme.of(tester.element(find.byType(PinDotField))).colorScheme.primary,
      isNot(errorColor),
    );

    var maxShake = 0.0;
    for (var frame = 0; frame < 24; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      maxShake = math.max(maxShake, _maxShakeOffset(tester));
    }
    expect(maxShake, greaterThan(0.5));

    await tester.pumpAndSettle();
    // Getar selesai: digit dikosongkan dan titik kembali kosong.
    expect(controller.text, isEmpty);
    expect(changes.last, isEmpty);
    expect(_filledDotCount(tester), 0);
    expect(_dotCount(tester), 4);
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);
  });

  testWidgets('Enter mengirim PIN lewat onSubmitted di desktop', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final submitted = <String>[];

    await tester.pumpWidget(
      _host(
        PinDotField(
          controller: controller,
          fieldKey: const Key('pin-field'),
          onSubmitted: submitted.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pin-field')), '1234');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(submitted, ['1234']);
  });

  testWidgets('status success menampilkan centang hijau', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController(text: '1234');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        PinDotField(controller: controller, status: PinDotFieldStatus.success),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pin-dot-success')), findsOneWidget);
    final icon = tester.widget<Icon>(find.byKey(const Key('pin-dot-success')));
    expect(icon.icon, Icons.check_circle_rounded);
    expect(icon.color, kPinSuccessColor);
    expect(icon.color, const Color(0xFF2E7D32));
    // Titik disembunyikan, dan tetap tidak ada ikon mata.
    expect(find.byKey(const Key('pin-dot-row')), findsNothing);
    expect(find.byIcon(Icons.visibility), findsNothing);
    expect(find.byIcon(Icons.visibility_off), findsNothing);
  });

  testWidgets('perpindahan idle -> success -> idle mengikuti status', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController(text: '1234');
    addTearDown(controller.dispose);
    final status = ValueNotifier<PinDotFieldStatus>(PinDotFieldStatus.idle);
    addTearDown(status.dispose);

    await tester.pumpWidget(
      _host(
        ValueListenableBuilder<PinDotFieldStatus>(
          valueListenable: status,
          builder: (context, value, _) =>
              PinDotField(controller: controller, status: value),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-dot-row')), findsOneWidget);
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);
    expect(_filledDotCount(tester), 4);

    status.value = PinDotFieldStatus.success;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-dot-success')), findsOneWidget);
    expect(find.byKey(const Key('pin-dot-row')), findsNothing);

    status.value = PinDotFieldStatus.idle;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-dot-row')), findsOneWidget);
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);
    expect(_filledDotCount(tester), 4);
  });
}
