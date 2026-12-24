/// Gambar struk (PNG) untuk dibagikan lewat WhatsApp.
///
/// Templat sengaja digambar manual di kanvas agar hasilnya sama di Android dan
/// Windows, tidak bergantung pada ukuran layar, dan mudah diperjelas nanti
/// (tata letak, warna, logo, dan catatan kaki ada di satu berkas ini).
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../domain/services/receipt_template.dart';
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
/// Hanya memuat data pelanggan: identitas toko, invoice, item, total, dibayar,
/// dan kembalian. Peringatan stok minus serta data internal tidak pernah masuk.
///
/// Tampilan (warna aksen, judul, urutan baris header/kaki) mengikuti
/// [ReceiptTemplate] yang diatur pemilik di layar Pengaturan.
final class ReceiptImageData {
  const ReceiptImageData({
    required this.invoiceNumber,
    required this.lines,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    this.storeName = '',
    this.storeAddress = '',
    this.storePhone = '',
    this.storeEmail = '',
    this.storeLink = '',
    this.cashierName,
    this.footer = '',
    this.printedAtLabel,
    this.accentColor = kReceiptDefaultAccentColor,
    this.title = kReceiptDefaultTitle,
    this.headerFields = kReceiptDefaultHeaderFields,
    this.metaOrder = ReceiptMetaOrder.invoiceFirst,
    this.footerFields = kReceiptDefaultFooterFields,
  });

  /// Nama toko; boleh kosong pada berkas `C&W` yang belum punya profil toko.
  final String storeName;

  /// Alamat toko; string kosong berarti tidak ditampilkan.
  final String storeAddress;

  /// Nomor HP toko; string kosong berarti tidak ditampilkan.
  final String storePhone;

  /// Email toko; string kosong berarti tidak ditampilkan.
  final String storeEmail;

  /// Tautan/website toko; string kosong berarti tidak ditampilkan.
  final String storeLink;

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

  /// Warna ARGB garis aksen atas dan judul struk.
  final int accentColor;

  /// Judul struk, mis. `STRUK PEMBELIAN`.
  final String title;

  /// Baris identitas toko pada header, berurutan dari atas.
  final List<ReceiptHeaderField> headerFields;

  /// Urutan blok nomor struk dan nama kasir.
  final ReceiptMetaOrder metaOrder;

  /// Baris catatan kaki, berurutan dari atas.
  final List<ReceiptFooterField> footerFields;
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
const ui.Color _background = ui.Color(0xFFFFFFFF);

const TextStyle _storeStyle = TextStyle(
  fontSize: 28,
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
///
/// Urutan tetap: garis aksen -> judul -> nomor struk/kasir (bisa ditukar) ->
/// identitas toko (bisa diurutkan) -> item -> total -> catatan kaki.
double _layoutReceipt(ui.Canvas? canvas, ReceiptImageData data) {
  const contentWidth = kReceiptImageWidth - _margin * 2;
  final accent = ui.Color(data.accentColor);
  var y = 0.0;

  if (canvas != null) {
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, kReceiptImageWidth, _accentHeight),
      ui.Paint()..color = accent,
    );
  }
  y += _accentHeight + 28;

  final titleText = data.title.trim();
  if (titleText.isNotEmpty) {
    final title = _text(
      titleText,
      _titleStyle.copyWith(color: accent),
      contentWidth,
      ui.TextAlign.center,
    );
    _paint(canvas, title, _margin, y);
    y += title.height + 18;
  }

  final invoiceText = data.invoiceNumber.trim();
  final cashierText = data.cashierName?.trim() ?? '';

  void paintInvoice() {
    if (invoiceText.isEmpty) {
      return;
    }
    final invoice = _text(invoiceText, _invoiceStyle, contentWidth);
    _paint(canvas, invoice, _margin, y);
    y += invoice.height + 4;
  }

  void paintCashier() {
    if (cashierText.isEmpty) {
      return;
    }
    final cashier = _text('Kasir: $cashierText', _metaStyle, contentWidth);
    _paint(canvas, cashier, _margin, y);
    y += cashier.height + 4;
  }

  switch (data.metaOrder) {
    case ReceiptMetaOrder.invoiceFirst:
      paintInvoice();
      paintCashier();
    case ReceiptMetaOrder.cashierFirst:
      paintCashier();
      paintInvoice();
  }

  if (data.headerFields.isNotEmpty) {
    y += 6;
    for (final field in data.headerFields) {
      final text = _headerFieldText(data, field);
      if (text.isEmpty) {
        continue;
      }
      final isStoreName = field == ReceiptHeaderField.storeName;
      final painter = _text(
        text,
        isStoreName ? _storeStyle : _metaStyle,
        contentWidth,
      );
      _paint(canvas, painter, _margin, y);
      y += painter.height + (isStoreName ? 6 : 2);
    }
  }

  y = _divider(canvas, y + 12, contentWidth);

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
      '${line.qty} ${line.unitName} x ${formatRupiah(line.unitPrice)}',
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
  for (final field in data.footerFields) {
    final text = _footerFieldText(data, field);
    if (text.isEmpty) {
      continue;
    }
    final note = _text(text, _footerStyle, contentWidth, ui.TextAlign.center);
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

/// Teks satu baris identitas toko pada header.
String _headerFieldText(ReceiptImageData data, ReceiptHeaderField field) {
  switch (field) {
    case ReceiptHeaderField.storeName:
      return data.storeName.trim();
    case ReceiptHeaderField.storeAddress:
      return data.storeAddress.trim();
    case ReceiptHeaderField.storePhone:
      final phone = data.storePhone.trim();
      return phone.isEmpty ? '' : 'Telp: $phone';
    case ReceiptHeaderField.transactionDate:
      return data.printedAtLabel?.trim() ?? '';
  }
}

/// Teks satu baris catatan kaki struk.
String _footerFieldText(ReceiptImageData data, ReceiptFooterField field) {
  switch (field) {
    case ReceiptFooterField.note:
      return data.footer.trim();
    case ReceiptFooterField.storePhone:
      final phone = data.storePhone.trim();
      return phone.isEmpty ? '' : 'Telp: $phone';
    case ReceiptFooterField.storeEmail:
      return data.storeEmail.trim();
    case ReceiptFooterField.storeLink:
      return data.storeLink.trim();
  }
}

/// Label tanggal transaksi untuk struk, mis. `23 Des 2026 11:32`.
String formatReceiptDateLabel(DateTime at) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agu',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];
  final local = at.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} ${months[local.month - 1]} ${local.year} $hour:$minute';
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
