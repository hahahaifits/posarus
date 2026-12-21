/// Dialog ubah qty dan harga satu baris keranjang.
///
/// Dipakai bersama oleh layar Kasir dan layar scan barcode supaya perilaku
/// (jepitan qty, hapus baris saat 0, validasi angka) tetap satu jalur.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../products/money_format.dart';
import 'pos_controller.dart';

/// Membuka dialog isian qty untuk baris [index].
///
/// Isian `0`/kosong menghapus baris, isian di atas [kPosMaxLineQty] dijepit.
Future<void> showPosLineQtyDialog(
  BuildContext context,
  PosController controller,
  int index,
) async {
  if (index < 0 || index >= controller.lines.length) return;
  final line = controller.lines[index];
  var text = '${line.qty}';
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Jumlah ${line.productName}'),
      content: TextFormField(
        key: const Key('line-qty-input'),
        initialValue: text,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onChanged: (value) => text = value,
        decoration: InputDecoration(
          labelText: 'Jumlah (${line.unitName})',
          helperText: 'Isi 0 untuk menghapus item.',
          border: const OutlineInputBorder(),
        ),
        onFieldSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(text),
          child: const Text('Simpan'),
        ),
      ],
    ),
  );
  if (value == null || !context.mounted) return;
  FocusScope.of(context).unfocus();
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    controller.removeAt(index);
    return;
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null) {
    _showMessage(context, 'Jumlah wajib angka bulat.');
    return;
  }
  if (parsed <= 0) {
    controller.removeAt(index);
    return;
  }
  if (parsed > kPosMaxLineQty) {
    _showMessage(context, 'Jumlah maksimal $kPosMaxLineQty per item.');
    controller.setQty(index, kPosMaxLineQty);
    return;
  }
  controller.setQty(index, parsed);
}

/// Membuka dialog ubah harga satuan untuk baris [index].
Future<void> showPosLinePriceDialog(
  BuildContext context,
  PosController controller,
  int index,
) async {
  if (index < 0 || index >= controller.lines.length) return;
  final line = controller.lines[index];
  var text = formatRupiahInput(line.unitPrice);
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Harga ${line.productName}'),
      content: TextFormField(
        key: const Key('line-price-input'),
        initialValue: text,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: const [RupiahInputFormatter()],
        onChanged: (value) => text = value,
        decoration: const InputDecoration(
          labelText: 'Harga per satuan',
          prefixText: 'Rp ',
          border: OutlineInputBorder(),
        ),
        onFieldSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(text),
          child: const Text('Simpan'),
        ),
      ],
    ),
  );
  if (value == null || !context.mounted) return;
  FocusScope.of(context).unfocus();
  final parsed = parseRupiah(value);
  if (parsed == null) {
    _showMessage(context, 'Harga wajib angka rupiah.');
    return;
  }
  controller.setUnitPrice(index, parsed);
}

void _showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
