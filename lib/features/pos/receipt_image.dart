/// Gambar struk (PNG) untuk dibagikan lewat WhatsApp.
///
/// Templat sengaja digambar manual di kanvas agar hasilnya sama di Android dan
/// Windows, tidak bergantung pada ukuran layar, dan mudah diperjelas nanti
/// (tata letak, warna, logo, dan catatan kaki ada di satu berkas ini).
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../products/money_format.dart';

/// Satu baris barang pada gambar struk.
final class ReceiptImageLine {
  const ReceiptImageLine({
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String productName;
  final String unitName;
  final int qty;
  final int unitPrice;
  final int lineTotal;
}

/// Data yang tampil pada gambar struk.
///
/// Hanya memuat data pelanggan: nama toko, invoice, item, total, dibayar, dan
/// kembalian. Peringatan stok minus serta data internal tidak pernah masuk.
final class ReceiptImageData {
  const ReceiptImageData({
    required this.invoiceNumber,
    required this.lines,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    this.storeName = '',
    this.cashierName,
    this.footer = '',
    this.printedAtLabel,
  });

  /// Nama toko; boleh kosong pada berkas `C&W` yang belum punya profil toko.
  final String storeName;

  final String invoiceNumber;
  final List<ReceiptImageLine> lines;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;

  /// Nama kasir, bila ingin ditampilkan.
  final String? cashierName;

  /// Catatan kaki tambahan; string kosong berarti tidak ada.
  final String footer;

  /// Label tanggal cetak yang sudah diformat pemanggil, mis. `23 Des 2026`.
  final String? printedAtLabel;
}

/// Pembuat gambar struk; dapat diganti pada tes.
typedef ReceiptImageRenderer = Future<Uint8List> Function(
  ReceiptImageData data,
);

// --- Templat gambar -------------------------------------------------------
//
// Semua ukuran memakai satuan logis; [kReceiptImageScale] membuat hasil PNG
// dua kali lebih tajam tanpa mengubah tata letak.

const double kReceiptImageWidth = 600;
const double kReceiptImageScale = 2;
const double _margin = 36;
const double _accentHeight = 10;

const ui.Color _textColor = ui.Color(0xFF1F2933);
const ui.Color _mutedColor = ui.Color(0xFF6B7280);
const ui.Color _lineColor = ui.Color(0xFFD9DEE5);
const ui.Color _accentColor = ui.Color(0xFF67509F);
const ui.Color _background = ui.Color(0xFFFFFFFF);

const TextStyle _storeStyle = TextStyle(
  fontSize: 32,
  fontWeight: ui.FontWeight.w700,
  color: _textColor,
  height: 1.2,
);
const TextStyle _titleStyle = TextStyle(
  fontSize: 13,
  fontWeight: ui.FontWeight.w600,
  color: _mutedColor,
  letterSpacing: 3.2,
  height: 1.2,
);
const TextStyle _invoiceStyle = TextStyle(
  fontSize: 17,
  fontWeight: ui.FontWeight.w600,
  color: _textColor,
  height: 1.25,
);
const TextStyle _metaStyle = TextStyle(
  fontSize: 15,
  color: _mutedColor,
  height: 1.25,
);
const TextStyle _itemNameStyle = TextStyle(
  fontSize: 18,
  fontWeight: ui.FontWeight.w600,
  color: _textColor,
  height: 1.25,
);
const TextStyle _itemMetaStyle = TextStyle(
  fontSize: 14,
  color: _mutedColor,
  height: 1.25,
);
const TextStyle _itemTotalStyle = TextStyle(
  fontSize: 18,
  fontWeight: ui.FontWeight.w600,
  color: _textColor,
  height: 1.25,
);
const TextStyle _amountStyle = TextStyle(
  fontSize: 17,
  color: _textColor,
  height: 1.25,
);
const TextStyle _amountStrongStyle = TextStyle(
  fontSize: 21,
  fontWeight: ui.FontWeight.w700,
  color: _textColor,
  height: 1.25,
);
const TextStyle _footerStyle = TextStyle(
  fontSize: 14,
  color: _mutedColor,
  height: 1.35,
);

/// Menggambar [data] menjadi PNG siap dibagikan.
///
/// Melempar [StateError] bila mesin Flutter gagal mengubah gambar menjadi PNG.
Future<Uint8List> renderReceiptPng(ReceiptImageData data) async {
  final height = _layoutReceipt(null, data);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.scale(kReceiptImageScale);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, kReceiptImageWidth, height),
    ui.Paint()..color = _background,
  );
  _layoutReceipt(canvas, data);

  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      (kReceiptImageWidth * kReceiptImageScale).round(),
      (height * kReceiptImageScale).round(),
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Gagal mengubah gambar struk menjadi PNG.');
      }
      return bytes.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

/// Nama berkas PNG yang aman untuk sistem berkas.
///
/// [now] dapat diinjeksi pada tes agar nama berkas deterministik.
String receiptPngFileName(String invoiceNumber, {DateTime? now}) {
  final safe = invoiceNumber
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final stamp = (now ?? DateTime.now())
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[^0-9]'), '')
      .substring(0, 14);
  return 'struk-${safe.isEmpty ? 'posarus' : safe}-$stamp.png';
}

/// Melukis struk dan mengembalikan tinggi akhir.
///
/// [canvas] `null` berarti hanya mengukur tinggi tanpa melukis.
double _layoutReceipt(ui.Canvas? canvas, ReceiptImageData data) {
  const contentWidth = kReceiptImageWidth - _margin * 2;
  var y = 0.0;

  if (canvas != null) {
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, kReceiptImageWidth, _accentHeight),
      ui.Paint()..color = _accentColor,
    );
  }
  y += _accentHeight + 28;

  final storeName = data.storeName.trim();
  if (storeName.isNotEmpty) {
    final store = _text(
      storeName,
      _storeStyle,
      contentWidth,
      ui.TextAlign.center,
    );
    _paint(canvas, store, _margin, y);
    y += store.height + 6;
  }

  final title = _text(
    'STRUK PEMBELIAN',
    _titleStyle,
    contentWidth,
    ui.TextAlign.center,
  );
  _paint(canvas, title, _margin, y);
  y += title.height + 20;

  final invoice = _text(data.invoiceNumber, _invoiceStyle, contentWidth);
  _paint(canvas, invoice, _margin, y);
  y += invoice.height + 4;

  final printedAt = data.printedAtLabel?.trim() ?? '';
  if (printedAt.isNotEmpty) {
    final meta = _text(printedAt, _metaStyle, contentWidth);
    _paint(canvas, meta, _margin, y);
    y += meta.height + 2;
  }
  final cashier = data.cashierName?.trim() ?? '';
  if (cashier.isNotEmpty) {
    final meta = _text('Kasir: $cashier', _metaStyle, contentWidth);
    _paint(canvas, meta, _margin, y);
    y += meta.height + 2;
  }

  y = _divider(canvas, y + 14, contentWidth);

  for (final line in data.lines) {
    final totalWidth = 150.0;
    final name = _text(
      line.productName,
      _itemNameStyle,
      contentWidth - totalWidth - 12,
    );
    final total = _text(
      formatRupiah(line.lineTotal),
      _itemTotalStyle,
      totalWidth,
      ui.TextAlign.right,
    );
    final rowHeight = name.height > total.height ? name.height : total.height;
    _paint(canvas, name, _margin, y);
    _paint(canvas, total, _margin + contentWidth - totalWidth, y);
    y += rowHeight + 2;
    final meta = _text(
      '${line.qty} ${line.unitName} Ã— ${formatRupiah(line.unitPrice)}',
      _itemMetaStyle,
      contentWidth,
    );
    _paint(canvas, meta, _margin, y);
    y += meta.height + 12;
  }

  y = _divider(canvas, y + 2, contentWidth);

  y = _amountRow(
    canvas,
    label: 'Total',
    value: formatRupiah(data.totalAmount),
    y: y,
    contentWidth: contentWidth,
    strong: true,
  );
  y = _amountRow(
    canvas,
    label: 'Dibayar',
    value: formatRupiah(data.paidAmount),
    y: y,
    contentWidth: contentWidth,
  );
  y = _amountRow(
    canvas,
    label: 'Kembalian',
    value: formatRupiah(data.changeAmount),
    y: y,
    contentWidth: contentWidth,
    strong: true,
  );

  y += 18;
  final footer = data.footer.trim();
  if (footer.isNotEmpty) {
    final note = _text(footer, _footerStyle, contentWidth, ui.TextAlign.center);
    _paint(canvas, note, _margin, y);
    y += note.height + 8;
  }
  final thanks = _text(
    'Terima kasih sudah berbelanja.',
    _footerStyle,
    contentWidth,
    ui.TextAlign.center,
  );
  _paint(canvas, thanks, _margin, y);
  y += thanks.height;

  return (y + _margin).ceilToDouble();
}

double _divider(ui.Canvas? canvas, double y, double contentWidth) {
  if (canvas != null) {
    canvas.drawRect(
      ui.Rect.fromLTWH(_margin, y, contentWidth, 1.2),
      ui.Paint()..color = _lineColor,
    );
  }
  return y + 20;
}

double _amountRow(
  ui.Canvas? canvas, {
  required String label,
  required String value,
  required double y,
  required double contentWidth,
  bool strong = false,
}) {
  final style = strong ? _amountStrongStyle : _amountStyle;
  final left = _text(label, style, contentWidth / 2);
  final right = _text(value, style, contentWidth / 2, ui.TextAlign.right);
  _paint(canvas, left, _margin, y);
  _paint(canvas, right, _margin + contentWidth / 2, y);
  return y + (left.height > right.height ? left.height : right.height) + 6;
}

TextPainter _text(
  String text,
  TextStyle style,
  double maxWidth, [
  ui.TextAlign align = ui.TextAlign.left,
]) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: ui.TextDirection.ltr,
  textAlign: align,
)..layout(maxWidth: maxWidth);

void _paint(ui.Canvas? canvas, TextPainter painter, double x, double y) {
  if (canvas != null) {
    painter.paint(canvas, ui.Offset(x, y));
  }
}
