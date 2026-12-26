import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/common/dynamic_choice_field.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  testWidgets('tanpa data tersimpan tetap berupa isian teks biasa', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        DynamicChoiceField(
          fieldKey: const Key('field'),
          addButtonKey: const Key('field-add'),
          controller: controller,
          options: const <String>[],
          labelText: 'Kategori',
        ),
      ),
    );

    expect(find.byKey(const Key('field')), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.byKey(const Key('field-add')), findsNothing);

    await tester.enterText(find.byKey(const Key('field')), 'Minuman');
    expect(controller.text, 'Minuman');
  });

  testWidgets('data tersimpan menjadi dropdown dengan tombol tambah', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        DynamicChoiceField(
          fieldKey: const Key('field'),
          addButtonKey: const Key('field-add'),
          addFieldKey: const Key('field-new'),
          controller: controller,
          options: const <String>['Minuman', 'Makanan'],
          labelText: 'Kategori',
        ),
      ),
    );

    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.byKey(const Key('field-add')), findsOneWidget);
    expect(find.text('Makanan'), findsNothing);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Makanan').last);
    await tester.pumpAndSettle();
    expect(controller.text, 'Makanan');
  });

  testWidgets('nilai lama di luar daftar tetap tampil terpilih', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController(text: 'Khusus');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        DynamicChoiceField(
          fieldKey: const Key('field'),
          controller: controller,
          options: const <String>['Minuman'],
          labelText: 'Kategori',
        ),
      ),
    );

    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>),
    );
    expect(dropdown.initialValue, 'Khusus');
  });

  testWidgets('tombol tambah menyimpan pilihan baru dan memilihnya', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <String>[];
    await tester.pumpWidget(
      host(
        DynamicChoiceField(
          fieldKey: const Key('field'),
          addButtonKey: const Key('field-add'),
          addFieldKey: const Key('field-new'),
          addTitle: 'Tambah Kategori',
          controller: controller,
          options: const <String>['Minuman'],
          labelText: 'Kategori',
          onChanged: changes.add,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('field-add')));
    await tester.pumpAndSettle();
    expect(find.text('Tambah Kategori'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('field-new')), 'Snack');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(controller.text, 'Snack');
    expect(changes.last, 'Snack');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Snack'), findsWidgets);
  });
}
