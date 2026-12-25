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

  /// Warna aksen dalam bentuk `#RRGGBB` untuk disimpan di `settings`.
  String get accentColorValue =>
      '#${(accentColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// Nilai `settings` untuk [headerFields].
  String get headerFieldsValue =>
      headerFields.map((field) => field.value).join(',');

  /// Nilai `settings` untuk [footerFields].
  String get footerFieldsValue =>
      footerFields.map((field) => field.value).join(',');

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
  }) => ReceiptTemplate(
    accentColor: accentColor ?? this.accentColor,
    title: title ?? this.title,
    headerFields: headerFields ?? this.headerFields,
    metaOrder: metaOrder ?? this.metaOrder,
    footerFields: footerFields ?? this.footerFields,
  );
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
