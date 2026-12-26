/// Template struk yang bisa diatur pemilik: warna aksen, judul, urutan baris
/// identitas toko di header, urutan nomor struk/kasir, dan isi catatan kaki.
///
/// Batasan yang disengaja:
/// - Nomor struk dan nama kasir **tidak bisa** diubah isinya maupun dihapus;
///   yang bisa diatur hanya urutan keduanya.
/// - Judul struk selalu di paling atas, diikuti identitas toko, lalu blok nomor
///   struk/kasir, dan terakhir catatan kaki. Urutan antar blok itu tetap.
///
/// Tipe di berkas ini murni Dart (tanpa Flutter/DB) agar bisa dipakai lapisan
/// `domain/services` dan `features` sekaligus.
library;

/// Warna aksen baku struk (ungu Posarus).
const int kReceiptDefaultAccentColor = 0xFF67509F;

/// Judul baku struk.
const String kReceiptDefaultTitle = 'STRUK PEMBELIAN';

/// Batas panjang judul struk.
const int kReceiptTitleMaxLength = 40;

/// Batas panjang alamat, email, dan tautan toko pada struk.
const int kReceiptStoreFieldMaxLength = 120;

/// Key `settings` untuk warna aksen struk.
const String kSettingReceiptAccent = 'receipt_accent_color';

/// Key `settings` untuk judul struk.
const String kSettingReceiptTitle = 'receipt_title';

/// Key `settings` untuk urutan baris identitas header struk.
const String kSettingReceiptHeaderFields = 'receipt_header_fields';

/// Key `settings` untuk urutan blok nomor struk dan nama kasir.
const String kSettingReceiptMetaOrder = 'receipt_meta_order';

/// Key `settings` untuk urutan catatan kaki struk.
const String kSettingReceiptFooterFields = 'receipt_footer_fields';

/// Key `settings` untuk logo struk (PNG/JPEG base64, kosong = tanpa logo).
const String kSettingReceiptLogo = 'receipt_logo';

/// Key `settings` untuk urutan blok tampilan struk.
const String kSettingReceiptBlockOrder = 'receipt_block_order';

/// Key `settings` untuk keluarga huruf struk.
const String kSettingReceiptFontFamily = 'receipt_font_family';

/// Key `settings` untuk ukuran huruf dasar struk (piksel).
const String kSettingReceiptFontSize = 'receipt_font_size';

/// Key `settings` untuk teks tebal struk.
const String kSettingReceiptBold = 'receipt_bold';

/// Key `settings` untuk teks miring struk.
const String kSettingReceiptItalic = 'receipt_italic';

/// Key `settings` untuk perataan teks struk.
const String kSettingReceiptAlignment = 'receipt_alignment';

/// Key `settings` untuk gaya garis pemisah struk.
const String kSettingReceiptDivider = 'receipt_divider';

/// Key `settings` untuk jarak antar bagian struk (piksel).
const String kSettingReceiptSectionSpacing = 'receipt_section_spacing';

/// Batas ukuran huruf dasar struk (piksel).
const int kReceiptMinFontSize = 10;
const int kReceiptMaxFontSize = 32;

/// Batas jarak antar bagian struk (piksel).
const int kReceiptMaxSectionSpacing = 40;

/// Batas panjang data logo base64 yang diterima (sekitar 150 KB gambar).
const int kReceiptLogoMaxLength = 200000;

/// Blok tampilan struk yang urutannya bisa diatur pemilik.
///
/// Urutan blok hanya mengubah posisi tampil; nilai transaksi (item, qty,
/// harga, subtotal, diskon, total, dibayar, kembalian) tidak pernah dihitung
/// ulang atau diubah dari sini.
enum ReceiptBlock {
  /// Identitas toko (nama, alamat, no. HP, tanggal).
  header('header', 'Identitas toko'),

  /// Nomor struk dan nama kasir.
  meta('meta', 'No. struk & kasir'),

  /// Daftar barang yang dibeli.
  items('items', 'Daftar barang'),

  /// Total, dibayar, dan kembalian.
  totals('totals', 'Total & pembayaran'),

  /// Catatan kaki toko.
  footer('footer', 'Catatan kaki');

  const ReceiptBlock(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; `null` bila tidak dikenal.
  static ReceiptBlock? tryParse(String value) {
    for (final block in ReceiptBlock.values) {
      if (block.value == value) return block;
    }
    return null;
  }
}

/// Urutan blok baku: header, nomor struk/kasir, barang, total, catatan kaki.
const List<ReceiptBlock> kReceiptDefaultBlockOrder = [
  ReceiptBlock.header,
  ReceiptBlock.meta,
  ReceiptBlock.items,
  ReceiptBlock.totals,
  ReceiptBlock.footer,
];

/// Keluarga huruf yang tersedia untuk struk.
enum ReceiptFontFamily {
  /// Huruf bawaan sistem (tanpa nama keluarga khusus).
  sans('sans', 'Bawaan'),

  /// Huruf berkait.
  serif('serif', 'Serif'),

  /// Huruf monospace (lebar tetap).
  mono('mono', 'Monospace');

  const ReceiptFontFamily(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Nama keluarga huruf untuk `TextStyle`; `null` = bawaan.
  String? get family => switch (this) {
    ReceiptFontFamily.sans => null,
    ReceiptFontFamily.serif => 'serif',
    ReceiptFontFamily.mono => 'monospace',
  };

  /// Membaca nilai `settings`; kembali ke [sans] bila tidak dikenal.
  static ReceiptFontFamily fromValue(String? value) {
    for (final family in ReceiptFontFamily.values) {
      if (family.value == value) return family;
    }
    return ReceiptFontFamily.sans;
  }
}

/// Perataan baris header (identitas toko).
///
/// Baris barang dan catatan kaki punya tata letak sendiri supaya kolom
/// qty x harga tetap terbaca; nilai ini tidak menggesernya.
enum ReceiptAlignment {
  left('left', 'Kiri'),
  center('center', 'Tengah'),
  right('right', 'Kanan');

  const ReceiptAlignment(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; kembali ke [left] bila tidak dikenal.
  static ReceiptAlignment fromValue(String? value) {
    for (final alignment in ReceiptAlignment.values) {
      if (alignment.value == value) return alignment;
    }
    return ReceiptAlignment.left;
  }
}

/// Gaya garis pemisah antar bagian struk.
enum ReceiptDividerStyle {
  line('line', 'Garis'),
  dashed('dashed', 'Putus-putus'),
  double_('double', 'Garis ganda'),
  none('none', 'Tanpa garis');

  const ReceiptDividerStyle(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; kembali ke [line] bila tidak dikenal.
  static ReceiptDividerStyle fromValue(String? value) {
    for (final style in ReceiptDividerStyle.values) {
      if (style.value == value) return style;
    }
    return ReceiptDividerStyle.line;
  }
}

/// Satu pilihan warna aksen yang ditampilkan di layar Pengaturan.
final class ReceiptAccentChoice {
  const ReceiptAccentChoice({required this.label, required this.argb});

  /// Nama warna untuk pembaca layar dan tooltip.
  final String label;

  /// Warna ARGB yang disimpan di `settings`.
  final int argb;
}

/// Palet warna aksen struk yang disediakan.
const List<ReceiptAccentChoice> kReceiptAccentPalette = [
  ReceiptAccentChoice(label: 'Ungu', argb: kReceiptDefaultAccentColor),
  ReceiptAccentChoice(label: 'Hijau', argb: 0xFF2E7D32),
  ReceiptAccentChoice(label: 'Biru', argb: 0xFF1565C0),
  ReceiptAccentChoice(label: 'Toska', argb: 0xFF00838F),
  ReceiptAccentChoice(label: 'Oranye', argb: 0xFFEF6C00),
  ReceiptAccentChoice(label: 'Merah', argb: 0xFFC62828),
  ReceiptAccentChoice(label: 'Hitam', argb: 0xFF1F2933),
];

/// Baris identitas toko yang bisa ditampilkan dan diurutkan pada header.
enum ReceiptHeaderField {
  /// Nama toko (tebal, paling menonjol).
  storeName('store_name', 'Nama toko'),

  /// Alamat toko.
  storeAddress('store_address', 'Alamat'),

  /// Nomor HP toko.
  storePhone('store_phone', 'No. HP'),

  /// Tanggal dan jam transaksi.
  transactionDate('transaction_date', 'Tanggal transaksi');

  const ReceiptHeaderField(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; `null` bila tidak dikenal.
  static ReceiptHeaderField? tryParse(String value) {
    for (final field in ReceiptHeaderField.values) {
      if (field.value == value) {
        return field;
      }
    }
    return null;
  }
}

/// Urutan blok nomor struk dan nama kasir.
enum ReceiptMetaOrder {
  /// Nomor struk di atas nama kasir.
  invoiceFirst('invoice_first', 'No. struk lalu kasir'),

  /// Nama kasir di atas nomor struk.
  cashierFirst('cashier_first', 'Kasir lalu no. struk');

  const ReceiptMetaOrder(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; kembali ke [invoiceFirst] bila tidak dikenal.
  static ReceiptMetaOrder fromValue(String? value) {
    for (final order in ReceiptMetaOrder.values) {
      if (order.value == value) {
        return order;
      }
    }
    return ReceiptMetaOrder.invoiceFirst;
  }
}

/// Baris catatan kaki struk yang bisa diaktifkan dan diurutkan.
enum ReceiptFooterField {
  /// Catatan bebas toko (`receipt_footer`).
  note('note', 'Catatan toko'),

  /// Nomor HP toko.
  storePhone('store_phone', 'No. HP toko'),

  /// Email toko.
  storeEmail('store_email', 'Email toko'),

  /// Tautan/website toko.
  storeLink('store_link', 'Tautan toko');

  const ReceiptFooterField(this.value, this.label);

  /// Nilai yang disimpan di `settings`.
  final String value;

  /// Label ramah untuk layar Pengaturan.
  final String label;

  /// Membaca nilai `settings`; `null` bila tidak dikenal.
  static ReceiptFooterField? tryParse(String value) {
    for (final field in ReceiptFooterField.values) {
      if (field.value == value) {
        return field;
      }
    }
    return null;
  }
}

/// Template struk yang tersimpan di `settings`.
final class ReceiptTemplate {
  const ReceiptTemplate({
    this.accentColor = kReceiptDefaultAccentColor,
    this.title = kReceiptDefaultTitle,
    this.headerFields = kReceiptDefaultHeaderFields,
    this.metaOrder = ReceiptMetaOrder.invoiceFirst,
    this.footerFields = kReceiptDefaultFooterFields,
    this.logoBase64 = '',
    this.blockOrder = kReceiptDefaultBlockOrder,
    this.fontFamily = ReceiptFontFamily.sans,
    this.fontSize = 15,
    this.bold = false,
    this.italic = false,
    this.alignment = ReceiptAlignment.left,
    this.dividerStyle = ReceiptDividerStyle.line,
    this.sectionSpacing = 12,
  });

  /// Warna ARGB garis aksen atas struk dan judul.
  final int accentColor;

  /// Judul struk, mis. `STRUK PEMBELIAN`.
  final String title;

  /// Baris identitas toko yang tampil, berurutan dari atas.
  final List<ReceiptHeaderField> headerFields;

  /// Urutan blok nomor struk dan nama kasir.
  final ReceiptMetaOrder metaOrder;

  /// Baris catatan kaki yang tampil, berurutan dari atas.
  final List<ReceiptFooterField> footerFields;

  /// Logo struk dalam bentuk base64 (PNG/JPEG); kosong berarti tanpa logo.
  final String logoBase64;

  /// Urutan blok tampilan struk.
  final List<ReceiptBlock> blockOrder;

  /// Keluarga huruf struk.
  final ReceiptFontFamily fontFamily;

  /// Ukuran huruf dasar struk dalam piksel.
  final int fontSize;

  /// True bila teks struk ditebalkan.
  final bool bold;

  /// True bila teks struk dimiringkan.
  final bool italic;

  /// Perataan baris header struk.
  final ReceiptAlignment alignment;

  /// Gaya garis pemisah antar bagian.
  final ReceiptDividerStyle dividerStyle;

  /// Jarak antar bagian struk dalam piksel.
  final int sectionSpacing;

  /// Warna aksen dalam bentuk `#RRGGBB` untuk disimpan di `settings`.
  String get accentColorValue =>
      '#${(accentColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// Nilai `settings` untuk [headerFields].
  String get headerFieldsValue =>
      headerFields.map((field) => field.value).join(',');

  /// Nilai `settings` untuk [footerFields].
  String get footerFieldsValue =>
      footerFields.map((field) => field.value).join(',');

  /// Nilai `settings` untuk [blockOrder].
  String get blockOrderValue => blockOrder.map((block) => block.value).join(',');

  /// Nilai `settings` untuk [bold].
  String get boldValue => bold ? '1' : '0';

  /// Nilai `settings` untuk [italic].
  String get italicValue => italic ? '1' : '0';

  /// True bila ada pengaturan tampilan lanjutan yang berbeda dari baku.
  ///
  /// Selama masih false, struk memakai tata letak standar lama sehingga
  /// tampilan tidak berubah sebelum pemilik menyentuh editor lanjutan.
  bool get isAdvancedCustomized =>
      logoBase64.trim().isNotEmpty ||
      !_sameBlocks(blockOrder, kReceiptDefaultBlockOrder) ||
      fontFamily != ReceiptFontFamily.sans ||
      fontSize != 15 ||
      bold ||
      italic ||
      alignment != ReceiptAlignment.left ||
      dividerStyle != ReceiptDividerStyle.line ||
      sectionSpacing != 12;

  /// Template dari nilai `settings`; nilai kosong/tidak dikenal memakai baku.
  ///
  /// `null` berarti key belum pernah disimpan (pakai baku), sedangkan string
  /// kosong berarti pemilik memang tidak memilih baris apa pun.
  static ReceiptTemplate fromValues({
    String? accentColor,
    String? title,
    String? headerFields,
    String? metaOrder,
    String? footerFields,
    String? logoBase64,
    String? blockOrder,
    String? fontFamily,
    String? fontSize,
    String? bold,
    String? italic,
    String? alignment,
    String? dividerStyle,
    String? sectionSpacing,
  }) {
    final parsedTitle = title?.trim() ?? '';
    return ReceiptTemplate(
      accentColor: parseReceiptAccentColor(accentColor),
      title: parsedTitle.isEmpty ? kReceiptDefaultTitle : parsedTitle,
      headerFields: headerFields == null
          ? kReceiptDefaultHeaderFields
          : _parseHeaderFields(headerFields),
      metaOrder: ReceiptMetaOrder.fromValue(metaOrder),
      footerFields: footerFields == null
          ? kReceiptDefaultFooterFields
          : _parseFooterFields(footerFields),
      logoBase64: logoBase64?.trim() ?? '',
      blockOrder: blockOrder == null
          ? kReceiptDefaultBlockOrder
          : _parseBlockOrder(blockOrder),
      fontFamily: ReceiptFontFamily.fromValue(fontFamily),
      fontSize: _clampInt(fontSize, 15, kReceiptMinFontSize, kReceiptMaxFontSize),
      bold: parseReceiptFlag(bold),
      italic: parseReceiptFlag(italic),
      alignment: ReceiptAlignment.fromValue(alignment),
      dividerStyle: ReceiptDividerStyle.fromValue(dividerStyle),
      sectionSpacing: _clampInt(
        sectionSpacing,
        12,
        0,
        kReceiptMaxSectionSpacing,
      ),
    );
  }

  /// Judul aman untuk digambar: kosong berarti judul baku.
  String get effectiveTitle {
    final trimmed = title.trim();
    return trimmed.isEmpty ? kReceiptDefaultTitle : trimmed;
  }

  /// Salinan dengan nilai yang diganti.
  ReceiptTemplate copyWith({
    int? accentColor,
    String? title,
    List<ReceiptHeaderField>? headerFields,
    ReceiptMetaOrder? metaOrder,
    List<ReceiptFooterField>? footerFields,
    String? logoBase64,
    List<ReceiptBlock>? blockOrder,
    ReceiptFontFamily? fontFamily,
    int? fontSize,
    bool? bold,
    bool? italic,
    ReceiptAlignment? alignment,
    ReceiptDividerStyle? dividerStyle,
    int? sectionSpacing,
  }) => ReceiptTemplate(
    accentColor: accentColor ?? this.accentColor,
    title: title ?? this.title,
    headerFields: headerFields ?? this.headerFields,
    metaOrder: metaOrder ?? this.metaOrder,
    footerFields: footerFields ?? this.footerFields,
    logoBase64: logoBase64 ?? this.logoBase64,
    blockOrder: blockOrder ?? this.blockOrder,
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    alignment: alignment ?? this.alignment,
    dividerStyle: dividerStyle ?? this.dividerStyle,
    sectionSpacing: sectionSpacing ?? this.sectionSpacing,
  );
}

bool _sameBlocks(List<ReceiptBlock> a, List<ReceiptBlock> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

/// Membaca bendera `1`/`0` dari `settings`; nilai lain dianggap false.
bool parseReceiptFlag(String? value) => (value?.trim() ?? '') == '1';

int _clampInt(String? raw, int fallback, int min, int max) {
  final parsed = int.tryParse(raw?.trim() ?? '');
  if (parsed == null) return fallback;
  if (parsed < min) return min;
  if (parsed > max) return max;
  return parsed;
}

/// Baris header baku: nama toko, alamat, no. HP, lalu tanggal transaksi.
const List<ReceiptHeaderField> kReceiptDefaultHeaderFields = [
  ReceiptHeaderField.storeName,
  ReceiptHeaderField.storeAddress,
  ReceiptHeaderField.storePhone,
  ReceiptHeaderField.transactionDate,
];

/// Baris catatan kaki baku: catatan toko saja.
const List<ReceiptFooterField> kReceiptDefaultFooterFields = [
  ReceiptFooterField.note,
];

/// Identitas toko yang dipakai struk (di luar `settings` teknis).
final class StoreReceiptIdentity {
  const StoreReceiptIdentity({
    this.address = '',
    this.phone = '',
    this.email = '',
    this.link = '',
    this.footer = '',
  });

  /// Alamat toko.
  final String address;

  /// Nomor HP toko ternormalisasi `628...` atau string kosong.
  final String phone;

  /// Email toko atau string kosong.
  final String email;

  /// Tautan/website toko atau string kosong.
  final String link;

  /// Catatan kaki bebas dari `settings.receipt_footer`.
  final String footer;

  /// True bila salah satu identitas kontak terisi.
  bool get hasContact => phone.isNotEmpty || email.isNotEmpty || link.isNotEmpty;

  /// Salinan dengan nilai yang diganti.
  StoreReceiptIdentity copyWith({
    String? address,
    String? phone,
    String? email,
    String? link,
    String? footer,
  }) => StoreReceiptIdentity(
    address: address ?? this.address,
    phone: phone ?? this.phone,
    email: email ?? this.email,
    link: link ?? this.link,
    footer: footer ?? this.footer,
  );
}

/// Membaca warna aksen `#RRGGBB`/`#AARRGGBB`; gagal baca memakai baku.
int parseReceiptAccentColor(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) {
    return kReceiptDefaultAccentColor;
  }
  final hex = text.startsWith('#') ? text.substring(1) : text;
  if (hex.length != 6 && hex.length != 8) {
    return kReceiptDefaultAccentColor;
  }
  final parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) {
    return kReceiptDefaultAccentColor;
  }
  return hex.length == 6 ? 0xFF000000 | parsed : parsed;
}

List<ReceiptHeaderField> _parseHeaderFields(String raw) {
  final fields = <ReceiptHeaderField>[];
  for (final part in raw.split(',')) {
    final field = ReceiptHeaderField.tryParse(part.trim());
    if (field != null && !fields.contains(field)) {
      fields.add(field);
    }
  }
  return List<ReceiptHeaderField>.unmodifiable(fields);
}

List<ReceiptFooterField> _parseFooterFields(String raw) {
  final fields = <ReceiptFooterField>[];
  for (final part in raw.split(',')) {
    final field = ReceiptFooterField.tryParse(part.trim());
    if (field != null && !fields.contains(field)) {
      fields.add(field);
    }
  }
  return List<ReceiptFooterField>.unmodifiable(fields);
}

/// Membaca urutan blok; blok yang belum disebut tetap ditambahkan di akhir.
List<ReceiptBlock> _parseBlockOrder(String raw) {
  final blocks = <ReceiptBlock>[];
  for (final part in raw.split(',')) {
    final block = ReceiptBlock.tryParse(part.trim());
    if (block != null && !blocks.contains(block)) {
      blocks.add(block);
    }
  }
  for (final block in kReceiptDefaultBlockOrder) {
    if (!blocks.contains(block)) {
      blocks.add(block);
    }
  }
  return List<ReceiptBlock>.unmodifiable(blocks);
}
