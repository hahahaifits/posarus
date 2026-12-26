/// Kolom isian Supplier/Kategori yang berubah menjadi dropdown saat data sudah
/// tersimpan, dengan tombol **+** untuk menambah pilihan baru.
///
/// Pola tombol mengikuti penambahan barang pada menu Restok: tombol bulat di
/// seberang kolom membuka isian baru, lalu entri itu masuk daftar dan langsung
/// terpilih. Selama daftar masih kosong, tampilan tetap berupa `TextField`
/// biasa seperti sebelumnya.
library;

import 'package:material_ui/material_ui.dart';

/// Isian teks bebas yang berubah menjadi dropdown ketika [options] terisi.
class DynamicChoiceField extends StatefulWidget {
  const DynamicChoiceField({
    super.key,
    required this.controller,
    required this.labelText,
    required this.options,
    this.fieldKey,
    this.addButtonKey,
    this.addFieldKey,
    this.addTitle,
    this.hintText,
    this.helperText,
    this.enabled = true,
    this.textCapitalization = TextCapitalization.words,
    this.onChanged,
  });

  final TextEditingController controller;
  final String labelText;

  /// Data tersimpan yang ditawarkan sebagai pilihan.
  final List<String> options;

  /// Key untuk `TextField`/dropdown utama.
  final Key? fieldKey;

  /// Key untuk tombol **+**.
  final Key? addButtonKey;

  /// Key untuk isian di dialog tambah data.
  final Key? addFieldKey;

  /// Judul dialog tambah data; baku `Tambah <label>`.
  final String? addTitle;

  final String? hintText;
  final String? helperText;
  final bool enabled;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onChanged;

  @override
  State<DynamicChoiceField> createState() => _DynamicChoiceFieldState();
}

class _DynamicChoiceFieldState extends State<DynamicChoiceField> {
  /// Pilihan baru yang dibuat lewat tombol **+** pada form ini.
  final List<String> _added = <String>[];

  /// Pilihan tersimpan yang ditawarkan sebagai dropdown.
  ///
  /// Nilai yang sedang diketik tidak ikut di sini supaya isian teks bebas tidak
  /// berubah menjadi dropdown saat pengguna mengetik.
  List<String> get _options {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in [...widget.options, ..._added]) {
      final value = raw.trim();
      if (value.isEmpty) continue;
      final key = value.toLowerCase();
      if (seen.add(key)) result.add(value);
    }
    result.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return result;
  }

  Future<void> _addNew(List<String> options) async {
    final value = await _askNewValue();
    if (value == null || !mounted) return;
    setState(() {
      if (!options.any((item) => item.toLowerCase() == value.toLowerCase())) {
        _added.add(value);
      }
    });
    widget.controller.text = value;
    widget.onChanged?.call(value);
  }

  Future<String?> _askNewValue() {
    var value = '';
    return showDialog<String>(
      context: context,
      builder: (context) {
        void submit() {
          final text = value.trim();
          if (text.isEmpty) return;
          Navigator.of(context).pop(text);
        }

        return AlertDialog(
          title: Text(widget.addTitle ?? 'Tambah ${widget.labelText}'),
          content: TextField(
            key: widget.addFieldKey,
            autofocus: true,
            textCapitalization: widget.textCapitalization,
            decoration: InputDecoration(labelText: widget.labelText),
            onChanged: (text) => value = text,
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Batal'),
            ),
            FilledButton(onPressed: submit, child: const Text('Simpan')),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    final current = widget.controller.text.trim();
    if (options.isEmpty) {
      return TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        enabled: widget.enabled,
        textCapitalization: widget.textCapitalization,
        onChanged: widget.onChanged,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
          helperText: widget.helperText,
        ),
      );
    }
    final values = <String, String>{
      for (final option in options) option.toLowerCase(): option,
      if (current.isNotEmpty) current.toLowerCase(): current,
    };
    final items = values.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selected = current.isEmpty
        ? null
        : items.firstWhere(
            (option) => option.toLowerCase() == current.toLowerCase(),
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            key: ValueKey('${widget.fieldKey ?? widget.labelText}-$selected'),
            initialValue: selected,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: widget.labelText,
              hintText: widget.hintText,
              helperText: widget.helperText,
            ),
            items: [
              for (final option in items)
                DropdownMenuItem<String>(
                  value: option,
                  child: Text(option, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: widget.enabled
                ? (value) {
                    if (value == null) return;
                    widget.controller.text = value;
                    widget.onChanged?.call(value);
                  }
                : null,
          ),
        ),
        const SizedBox(width: 4),
        IconButton.filledTonal(
          key: widget.addButtonKey,
          tooltip: 'Tambah ${widget.labelText}',
          onPressed: widget.enabled ? () => _addNew(options) : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}
