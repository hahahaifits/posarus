/// Layar Pengaturan: profil toko, identitas struk, keamanan, diagnostik.
///
/// Kartu dibungkus `RepaintBoundary` dan memakai `Card(elevation: 0)` dengan
/// garis tepi tipis agar menggulir tanpa bayangan berlapis. Rebuild dipersempit
/// lewat `ListenableBuilder`, bukan `setState` global pada seluruh layar.
library;

import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/device_key_vault.dart'
    show DeviceVaultUnavailableCode;
import '../../core/crypto/pin_service.dart';
import '../../core/utils/clock.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/diagnostic_log_service.dart';
import '../../domain/services/owner_signing_service.dart';
import '../../domain/services/receipt_template.dart';
import '../../domain/services/staff_directory_service.dart';
import '../../domain/services/staff_pin_service.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/store_settings_service.dart';
import '../auth/fast_unlock_offer_dialog.dart';
import '../common/keyboard_dismiss.dart';
import '../pos/receipt_image.dart';
import 'receipt_preview_dialog.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import '../common/pin_dot_field.dart';
import '../setup/setup_screen.dart';
import '../staff/staff_directory_screen.dart';
import 'settings_controller.dart';

/// Kode alasan yang layak ditampilkan, atau null untuk platform desktop.
///
/// `platform` (Windows/desktop) tetap memakai teks lama "Hanya tersedia di
/// Android". Kode lain di Android wajib tampil jujur beserta baris `Kode: ...`
/// supaya penyebab langsung terbaca di perangkat tanpa menebak.
String? _shownUnavailableCode(String? rawCode) {
  if (rawCode == null || rawCode == DeviceVaultUnavailableCode.platform) {
    return null;
  }
  return DeviceVaultUnavailableCode.normalized(rawCode);
}

/// Penjelasan sederhana per kode alasan (tanpa pesan exception mentah).
String _fastUnlockUnavailableHint(String code) {
  switch (code) {
    case DeviceVaultUnavailableCode.noDeviceLock:
      return 'Buka Cepat belum bisa dipakai: perangkat ini belum punya kunci '
          'layar (PIN, pola, atau kata sandi). Pasang kunci layar lebih dulu.';
    case DeviceVaultUnavailableCode.noEnrollment:
      return 'Buka Cepat belum siap: belum ada sidik jari atau kunci layar '
          'yang terdaftar. Daftarkan dulu di pengaturan keamanan Android.';
    case DeviceVaultUnavailableCode.permission:
      return 'Izin biometrik ditolak sistem Android. Selama izin itu ditolak, '
          'Buka Cepat tidak bisa dipakai.';
    case DeviceVaultUnavailableCode.pluginMissing:
      return 'Layanan biometrik Android tidak tersedia di perangkat ini, jadi '
          'Buka Cepat belum bisa dipakai.';
    case DeviceVaultUnavailableCode.noHardware:
      return 'Perangkat ini tidak punya sensor biometrik, jadi Buka Cepat '
          'belum bisa dipakai.';
    case DeviceVaultUnavailableCode.hwUnavailable:
      return 'Sensor biometrik sedang tidak bisa dipakai. Coba lagi nanti.';
    case DeviceVaultUnavailableCode.keystoreInvalidated:
      return 'Kunci Buka Cepat sudah tidak berlaku (misalnya setelah sidik '
          'jari baru didaftarkan). Masuk dengan kata sandi admin, lalu '
          'matikan dan aktifkan ulang Buka Cepat.';
    default:
      return 'Buka Cepat (biometrik) belum tersedia di perangkat ini.';
  }
}

/// Membaca sidik jari kunci tanda tangan `O&A` dari penyimpanan aman.
///
/// Tidak pernah membuat kunci baru: layar Pengaturan hanya menampilkan, dan
/// kegagalan plugin (mis. tes widget tanpa penyimpanan aman) menghasilkan
/// `null` supaya kartu Info Sistem tetap tampil.
Future<String?> _readStoredOwnerFingerprint() async {
  try {
    final identity = await OwnerSigningService().existingIdentity();
    return identity?.fingerprint;
  } on Object {
    return null;
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.paths,
    this.controller,
    this.service,
    this.diagnostics,
    this.clock,
    this.appVersion = kAppVersion,
    this.loadDeviceVaultStatus,
    this.loadOwnerSigningFingerprint,
    this.onSetDeviceVaultEnabled,
    this.staffDirectoryService,
    this.receiptImageRenderer,
  });

  final AppSession session;
  final AppDataPaths paths;
  final SettingsController? controller;
  final StoreSettingsService? service;
  final DiagnosticLogService? diagnostics;
  final Clock? clock;
  final String appVersion;

  /// Direktori staf untuk layar Kelola Staf; bawaan memakai sesi ini.
  final StaffDirectoryService? staffDirectoryService;

  /// Membaca status Buka Cepat; null menyembunyikan kartu Buka Cepat.
  final Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus;

  /// Membaca sidik jari kunci tanda tangan instalasi `O&A`; diinjeksi pada tes.
  ///
  /// Bawaan membaca penyimpanan aman perangkat dan menampilkan `null` bila
  /// gagal, supaya tes widget yang tidak menyiapkan plugin tetap jalan.
  final Future<String?> Function()? loadOwnerSigningFingerprint;

  /// Pembuat PNG pratinjau struk; diinjeksi pada tes.
  final ReceiptImageRenderer? receiptImageRenderer;

  /// Menyalakan/mematikan Buka Cepat setelah kata sandi admin diverifikasi.
  ///
  /// Domain menyimpan/menghapus DEK pada operasi yang sama; UI hanya
  /// meneruskan kata sandi dan tidak pernah menerima DEK.
  final Future<void> Function(bool enabled, String password)?
  onSetDeviceVaultEnabled;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Jeda centang hijau setelah PIN tersimpan.
  static const Duration _pinSuccessDelay = Duration(milliseconds: 700);

  late final SettingsController _controller;
  late final bool _ownsController;
  final _storeName = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _email = TextEditingController();
  final _link = TextEditingController();
  final _footer = TextEditingController();
  final _receiptTitle = TextEditingController();

  /// Pemicu build ulang untuk rute bagian yang sedang terbuka.
  ///
  /// Halaman bagian didorong sebagai rute terpisah, jadi `setState` di layar
  /// induk tidak membangun ulang isinya. Notifier ini dipakai khusus oleh draf
  /// kustomisasi struk supaya setiap perubahan langsung terlihat.
  final ValueNotifier<int> _sectionRevision = ValueNotifier<int>(0);

  int _accentColor = kReceiptDefaultAccentColor;
  List<ReceiptHeaderField> _headerFields = List<ReceiptHeaderField>.of(
    kReceiptDefaultHeaderFields,
  );
  List<ReceiptFooterField> _footerFields = List<ReceiptFooterField>.of(
    kReceiptDefaultFooterFields,
  );
  ReceiptMetaOrder _metaOrder = ReceiptMetaOrder.invoiceFirst;
  String _receiptLogo = '';
  List<ReceiptBlock> _blockOrder = List<ReceiptBlock>.of(
    kReceiptDefaultBlockOrder,
  );
  ReceiptFontFamily _fontFamily = ReceiptFontFamily.sans;
  int _fontSize = 15;
  bool _bold = false;
  bool _italic = false;
  ReceiptAlignment _alignment = ReceiptAlignment.left;
  ReceiptDividerStyle _dividerStyle = ReceiptDividerStyle.line;
  int _sectionSpacing = 12;
  final _pin = TextEditingController();
  String _timezone = kDefaultStoreTimezone;
  bool _initialized = false;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;
  Timer? _pinSuccessTimer;
  DeviceVaultStatus? _vaultStatus;
  bool _vaultBusy = false;
  String? _ownerFingerprint;
  bool _ownerFingerprintLoaded = false;

  @override
  void initState() {
    super.initState();
    final provided = widget.controller;
    if (provided == null) {
      _controller = SettingsController(
        session: widget.session,
        paths: widget.paths,
        service: widget.service,
        diagnostics: widget.diagnostics,
        clock: widget.clock,
        appVersion: widget.appVersion,
      );
      _ownsController = true;
    } else {
      _controller = provided;
      _ownsController = false;
    }
    _controller.addListener(_onChanged);
    _controller.load();
    if (widget.loadDeviceVaultStatus != null) {
      _loadVaultStatus();
    }
    _loadOwnerFingerprint();
  }

  /// Membaca sidik jari kunci `O&A` sekali; kartu Info Sistem menampilkannya.
  Future<void> _loadOwnerFingerprint() async {
    final loader = widget.loadOwnerSigningFingerprint;
    String? fingerprint;
    try {
      fingerprint = await (loader ?? _readStoredOwnerFingerprint)();
    } on Object {
      fingerprint = null;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _ownerFingerprint = fingerprint;
      _ownerFingerprintLoaded = true;
    });
  }

  @override
  void dispose() {
    _pinSuccessTimer?.cancel();
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _storeName.dispose();
    _phone.dispose();
    _address.dispose();
    _email.dispose();
    _link.dispose();
    _footer.dispose();
    _receiptTitle.dispose();
    _sectionRevision.dispose();
    _pin.dispose();
    super.dispose();
  }

  /// Hanya mengisi isian sekali saat profil pertama kali terbaca.
  ///
  /// Rebuild kartu diurus `ListenableBuilder` di [build], jadi tidak ada
  /// `setState(() {})` global pada setiap notifikasi.
  void _onChanged() {
    final profile = _controller.profile;
    if (profile != null && !_initialized) {
      _initialized = true;
      _storeName.text = profile.storeName;
      _phone.text = profile.storePhone;
      _address.text = profile.storeAddress;
      _email.text = profile.storeEmail;
      _link.text = profile.storeLink;
      _footer.text = profile.receiptFooter;
      _receiptTitle.text = profile.receiptTemplate.title;
      _accentColor = profile.receiptTemplate.accentColor;
      _headerFields = List<ReceiptHeaderField>.of(
        profile.receiptTemplate.headerFields,
      );
      _footerFields = List<ReceiptFooterField>.of(
        profile.receiptTemplate.footerFields,
      );
      _metaOrder = profile.receiptTemplate.metaOrder;
      _receiptLogo = profile.receiptTemplate.logoBase64;
      _blockOrder = List<ReceiptBlock>.of(
        profile.receiptTemplate.blockOrder,
      );
      _fontFamily = profile.receiptTemplate.fontFamily;
      _fontSize = profile.receiptTemplate.fontSize;
      _bold = profile.receiptTemplate.bold;
      _italic = profile.receiptTemplate.italic;
      _alignment = profile.receiptTemplate.alignment;
      _dividerStyle = profile.receiptTemplate.dividerStyle;
      _sectionSpacing = profile.receiptTemplate.sectionSpacing;
      _timezone = profile.storeTimezone;
    }
  }

  Future<void> _saveStore() async {
    FocusScope.of(context).unfocus();
    final saved = await _controller.saveStoreProfile(
      storeName: _storeName.text,
      storeTimezone: _timezone,
    );
    if (!mounted || !saved) {
      return;
    }
    _showSnack('Profil toko sudah disimpan.');
  }

  Future<void> _saveReceipt() async {
    FocusScope.of(context).unfocus();
    final saved = await _controller.saveReceiptProfile(
      storePhone: _phone.text,
      receiptFooter: _footer.text,
      storeAddress: _address.text,
      storeEmail: _email.text,
      storeLink: _link.text,
    );
    if (!mounted) {
      return;
    }
    if (!saved) {
      return;
    }
    final profile = _controller.profile;
    if (profile != null) {
      _phone.text = profile.storePhone;
      _address.text = profile.storeAddress;
      _email.text = profile.storeEmail;
      _link.text = profile.storeLink;
      _footer.text = profile.receiptFooter;
    }
    _showSnack('Identitas struk sudah disimpan.');
  }

  ReceiptTemplate get _receiptTemplateDraft => ReceiptTemplate(
    accentColor: _accentColor,
    title: _receiptTitle.text,
    headerFields: _headerFields,
    metaOrder: _metaOrder,
    footerFields: _footerFields,
    logoBase64: _receiptLogo,
    blockOrder: _blockOrder,
    fontFamily: _fontFamily,
    fontSize: _fontSize,
    bold: _bold,
    italic: _italic,
    alignment: _alignment,
    dividerStyle: _dividerStyle,
    sectionSpacing: _sectionSpacing,
  );

  /// True bila draf kustomisasi berbeda dari template yang tersimpan.
  ///
  /// Dipakai untuk menampilkan pengingat "belum disimpan" di kartu.
  bool get _receiptStyleDraftChanged {
    final saved = _controller.profile?.receiptTemplate;
    if (saved == null) return false;
    final draft = _receiptTemplateDraft;
    return draft.accentColor != saved.accentColor ||
        draft.title != saved.title ||
        !listEquals(draft.headerFields, saved.headerFields) ||
        draft.metaOrder != saved.metaOrder ||
        !listEquals(draft.footerFields, saved.footerFields) ||
        draft.logoBase64 != saved.logoBase64 ||
        !listEquals(draft.blockOrder, saved.blockOrder) ||
        draft.fontFamily != saved.fontFamily ||
        draft.fontSize != saved.fontSize ||
        draft.bold != saved.bold ||
        draft.italic != saved.italic ||
        draft.alignment != saved.alignment ||
        draft.dividerStyle != saved.dividerStyle ||
        draft.sectionSpacing != saved.sectionSpacing;
  }

  Future<void> _saveReceiptStyle() async {
    FocusScope.of(context).unfocus();
    final saved = await _controller.saveReceiptStyle(_receiptTemplateDraft);
    if (!mounted) {
      return;
    }
    if (!saved) {
      final message = _controller.error;
      if (message != null) {
        _showSnack(message, error: true);
      }
      return;
    }
    final template = _controller.profile?.receiptTemplate;
    if (template != null) {
      _receiptTitle.text = template.title;
      _accentColor = template.accentColor;
      _headerFields = List<ReceiptHeaderField>.of(template.headerFields);
      _footerFields = List<ReceiptFooterField>.of(template.footerFields);
      _metaOrder = template.metaOrder;
      _receiptLogo = template.logoBase64;
      _blockOrder = List<ReceiptBlock>.of(template.blockOrder);
      _fontFamily = template.fontFamily;
      _fontSize = template.fontSize;
      _bold = template.bold;
      _italic = template.italic;
      _alignment = template.alignment;
      _dividerStyle = template.dividerStyle;
      _sectionSpacing = template.sectionSpacing;
    }
    _showSnack('Kustomisasi struk sudah disimpan.');
  }

  ReceiptImageData _previewData() {
    final name = _storeName.text.trim();
    return ReceiptImageData(
      storeName: name.isEmpty ? 'Toko Anda' : name,
      storeAddress: _address.text,
      storePhone: _phone.text,
      storeEmail: _email.text,
      storeLink: _link.text,
      invoiceNumber: 'AB12-261224-0001',
      lines: const [
        ReceiptImageLine(
          productName: 'Contoh barang',
          unitName: 'pcs',
          qty: 2,
          unitPrice: 5000,
          lineTotal: 10000,
        ),
      ],
      totalAmount: 10000,
      paidAmount: 20000,
      changeAmount: 10000,
      cashierName: 'Kasir',
      footer: _footer.text,
      printedAtLabel: formatReceiptDateLabel(DateTime.now()),
      accentColor: _accentColor,
      title: _receiptTitle.text,
      headerFields: _headerFields,
      metaOrder: _metaOrder,
      footerFields: _footerFields,
      logoBase64: _receiptLogo,
      blockOrder: _blockOrder,
      fontFamily: _fontFamily,
      fontSize: _fontSize,
      bold: _bold,
      italic: _italic,
      alignment: _alignment,
      dividerStyle: _dividerStyle,
      sectionSpacing: _sectionSpacing,
    );
  }

  Future<void> _openReceiptPreview() async {
    FocusScope.of(context).unfocus();
    await showDialog<void>(
      context: context,
      builder: (_) => ReceiptPreviewDialog(
        data: _previewData(),
        renderImage: widget.receiptImageRenderer ?? renderReceiptPng,
      ),
    );
  }

  /// Memilih logo struk dari berkas gambar dan menyimpannya sebagai base64.
  Future<void> _pickReceiptLogo() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Gambar',
            extensions: ['png', 'jpg', 'jpeg'],
            mimeTypes: ['image/png', 'image/jpeg'],
          ),
        ],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > kReceiptLogoMaxLength * 3 ~/ 4) {
        if (mounted) {
          _showSnack(
            'Logo terlalu besar. Pakai gambar di bawah 150 KB.',
            error: true,
          );
        }
        return;
      }
      if (!mounted) return;
      _updateReceiptDraft(() => _receiptLogo = base64Encode(bytes));
    } catch (_) {
      if (mounted) {
        _showSnack('Logo gagal dibaca. Coba gambar lain.', error: true);
      }
    }
  }

  /// Memperbarui draf kustomisasi struk lalu membangun ulang halaman bagian.
  ///
  /// Halaman bagian adalah rute terpisah, sehingga `setState` di sini hanya
  /// membangun ulang layar induk. Tanpa notifier ini, pilihan tombol, slider,
  /// dan sakelar tidak terlihat berubah sebelum disimpan.
  void _updateReceiptDraft(VoidCallback change) {
    setState(change);
    _sectionRevision.value++;
  }

  void _moveBlock(ReceiptBlock block, int delta) {
    final index = _blockOrder.indexOf(block);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= _blockOrder.length) return;
    _updateReceiptDraft(() {
      final next = List<ReceiptBlock>.of(_blockOrder);
      next.removeAt(index);
      next.insert(target, block);
    });
  }

  void _moveHeaderField(ReceiptHeaderField field, int delta) {
    _updateReceiptDraft(() {
      final index = _headerFields.indexOf(field);
      final target = index + delta;
      if (index < 0 || target < 0 || target >= _headerFields.length) {
        return;
      }
      _headerFields = List<ReceiptHeaderField>.of(_headerFields);
      _headerFields.removeAt(index);
      _headerFields.insert(target, field);
    });
  }

  void _moveFooterField(ReceiptFooterField field, int delta) {
    _updateReceiptDraft(() {
      final index = _footerFields.indexOf(field);
      final target = index + delta;
      if (index < 0 || target < 0 || target >= _footerFields.length) {
        return;
      }
      _footerFields = List<ReceiptFooterField>.of(_footerFields);
      _footerFields.removeAt(index);
      _footerFields.insert(target, field);
    });
  }

  Future<void> _savePin() async {
    FocusScope.of(context).unfocus();
    final value = _pin.text.trim();
    if (!const PinService().isValidPinFormat(value)) {
      setState(() => _pinStatus = PinDotFieldStatus.error);
      _controller.clearMessages();
      _showSnack('PIN admin harus 4-6 angka.', error: true);
      return;
    }
    if (_controller.pinStatus?.hasPin == true) {
      await _changePinWithPassword(value);
      return;
    }
    final saved = await _controller.saveAdminPin(value);
    if (!mounted) {
      return;
    }
    if (!saved) {
      setState(() => _pinStatus = PinDotFieldStatus.error);
      return;
    }
    _pin.clear();
    setState(() => _pinStatus = PinDotFieldStatus.success);
    // Timer (bukan `Future.delayed`) agar bisa dibatalkan saat layar ditutup.
    _pinSuccessTimer?.cancel();
    _pinSuccessTimer = Timer(_pinSuccessDelay, () {
      if (!mounted) {
        return;
      }
      setState(() => _pinStatus = PinDotFieldStatus.idle);
      _showSnack('PIN admin sudah disimpan.');
    });
  }

  /// Mengganti PIN yang sudah ada: kata sandi admin diverifikasi lebih dulu,
  /// baru derivasi PBKDF2 PIN baru dijalankan (sekuensial, bukan paralel).
  Future<void> _changePinWithPassword(String value) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PinPasswordDialog(
        onChange: (password, onStage) => _controller.changeAdminPin(
          pin: value,
          adminPassword: password,
          onStage: onStage,
        ),
      ),
    );
    if (!mounted || changed != true) {
      return;
    }
    _pin.clear();
    setState(() => _pinStatus = PinDotFieldStatus.idle);
    _showSnack('PIN admin sudah diganti.');
  }

  Future<void> _unlockPin() async {
    final unlocked = await _controller.unlockAdminPin();
    if (!mounted || !unlocked) {
      return;
    }
    _showSnack('Kunci PIN admin sudah dibuka.');
  }

  Future<void> _exportDiagnostics() async {
    final exported = await _controller.exportDiagnostics();
    if (!mounted || !exported) {
      return;
    }
    _showSnack('Ekspor diagnostik sudah dibuat.');
  }

  Future<void> _copyExportPath() async {
    final path = _controller.exportPath;
    if (path == null) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) {
      return;
    }
    _showSnack('Path disalin ke papan klip.');
  }

  Future<void> _changePassword() async {
    FocusScope.of(context).unfocus();
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _AdminPasswordDialog(onChange: _controller.changeAdminPassword),
    );
    if (!mounted || changed != true) {
      return;
    }
    _showSnack('Kata sandi admin sudah diganti.');
  }

  Future<void> _openManageStaff() async {
    final role = widget.session.activeStaffRole;
    if (role == null || !role.can(Capability.manageStaff)) {
      _showSnack('Kelola Staf hanya untuk peran Pemilik.', error: true);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => StaffDirectoryScreen(
          session: widget.session,
          service: widget.staffDirectoryService,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    await _controller.refreshPinStatus();
  }

  Future<void> _loadVaultStatus() async {
    final load = widget.loadDeviceVaultStatus;
    if (load == null) {
      return;
    }
    try {
      final status = await load();
      if (mounted) {
        setState(() => _vaultStatus = status);
      }
    } on Object {
      if (mounted) {
        setState(() {
          _vaultStatus = const DeviceVaultStatus.unavailable(
            unavailableCode: DeviceVaultUnavailableCode.unknown,
          );
        });
      }
    }
  }

  Future<void> _setFastUnlock(bool enabled) async {
    final apply = widget.onSetDeviceVaultEnabled;
    if (apply == null || _vaultBusy) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _vaultBusy = true);
    // Konfirmasi kata sandi admin wajib untuk menyalakan maupun mematikan.
    // Dialog menangani salah kata sandi (boleh ulang), pembatalan prompt OS,
    // dan penutupan dialog tanpa mengubah state apa pun.
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _FastUnlockPasswordDialog(
        enabled: enabled,
        onConfirm: (password) => apply(enabled, password),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() => _vaultBusy = false);
    if (confirmed == null) {
      return;
    }
    await _loadVaultStatus();
    if (!mounted) {
      return;
    }
    if (confirmed) {
      _showSnack(
        enabled
            ? 'Buka Cepat diaktifkan. Kunci harian disimpan di perangkat ini.'
            : 'Buka Cepat dimatikan dan kunci harian di perangkat sudah '
                  'dihapus.',
      );
    } else {
      // Prompt biometrik/kunci layar dibatalkan: state lama tidak diubah.
      _showSnack('Aktivasi Buka Cepat dibatalkan. Pengaturan tidak berubah.');
    }
  }

  void _showSnack(String message, {bool error = false}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error
            ? Theme.of(context).colorScheme.errorContainer
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Pengaturan'),
          actions: [
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _controller.busy ? null : _controller.load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => _buildBody(context),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final role = widget.session.activeStaffRole;
    final canManageProfile = role?.can(Capability.manageStoreProfile) ?? false;
    final canChangePassword =
        role?.can(Capability.changeStorePassword) ?? false;
    final canManageStaff = role?.can(Capability.manageStaff) ?? false;
    final canChangeOwnPin = role?.can(Capability.changeOwnPin) ?? false;
    final canViewDiagnostics = role?.can(Capability.viewDiagnostics) ?? false;
    final canQuickUnlock = role?.can(Capability.quickUnlock) ?? false;
    final canSecurity =
        canChangePassword ||
        canChangeOwnPin ||
        (widget.loadDeviceVaultStatus != null && canQuickUnlock);

    final pinStatus = _controller.pinStatus;
    final sections = <_SettingsSection>[
      if (canManageProfile) _SettingsSection.identity,
      if (canSecurity) _SettingsSection.security,
      if (canManageStaff) _SettingsSection.staff,
      if (canViewDiagnostics) _SettingsSection.diagnostics,
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ..._noticeWidgets(theme),
            if (sections.isEmpty)
              Card(
                key: const Key('settings-denied'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    role == null
                        ? 'Pilih staf yang bertugas untuk membuka pengaturan.'
                        : 'Pengaturan ini tidak tersedia untuk peran '
                              '${role.label}.',
                  ),
                ),
              )
            else
              for (final section in sections)
                _sectionCard(
                  key: Key('settings-section-${section.name}'),
                  icon: switch (section) {
                    _SettingsSection.identity => Icons.storefront_outlined,
                    _SettingsSection.security => Icons.shield_outlined,
                    _SettingsSection.staff => Icons.people_outline,
                    _SettingsSection.diagnostics => Icons.info_outline,
                  },
                  title: switch (section) {
                    _SettingsSection.identity => 'Identitas & Struk',
                    _SettingsSection.security => 'Keamanan & Akses',
                    _SettingsSection.staff => 'Kelola Staf',
                    _SettingsSection.diagnostics => 'Diagnostik & Info Sistem',
                  },
                  status: switch (section) {
                    _SettingsSection.identity =>
                      _controller.profile?.storeName ??
                          widget.session.storeName,
                    _SettingsSection.security =>
                      pinStatus == null
                          ? 'Status PIN belum dibaca'
                          : _pinStatusText(pinStatus),
                    _SettingsSection.staff => 'Kelola staf toko',
                    _SettingsSection.diagnostics =>
                      'Versi ${widget.appVersion}',
                  },
                  onTap: () => _openSection(section),
                ),
          ],
        ),
      ),
    );
  }

  /// Baris status bersama (sibuk/galat) untuk layar utama dan sub-halaman.
  List<Widget> _noticeWidgets(ThemeData theme) {
    return [
      if (_controller.busy) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 4),
        Text(
          kSaveSettingsText,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
      ],
      if (_controller.error != null) ...[
        RepaintBoundary(
          child: Card(
            elevation: 0,
            color: theme.colorScheme.errorContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_controller.error!),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  /// Kartu navigasi ringkas: ikon, judul, dan status aktual.
  Widget _sectionCard({
    required Key key,
    required IconData icon,
    required String title,
    required String status,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ListTile(
        key: key,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(status),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  Future<void> _openSection(_SettingsSection section) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsSectionPage(
          section: section,
          rebuild: _sectionRevision,
          bodyBuilder: (context) => _sectionBody(context, section),
        ),
      ),
    );
  }

  Widget _sectionBody(BuildContext context, _SettingsSection section) {
    final theme = Theme.of(context);
    final role = widget.session.activeStaffRole;
    final canChangePassword =
        role?.can(Capability.changeStorePassword) ?? false;
    final canChangeOwnPin = role?.can(Capability.changeOwnPin) ?? false;
    final canQuickUnlock = role?.can(Capability.quickUnlock) ?? false;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ..._noticeWidgets(theme),
          ...switch (section) {
            _SettingsSection.identity => [
              _profileCard(context),
              const SizedBox(height: 12),
              _receiptCard(context),
              const SizedBox(height: 12),
              _receiptStyleCard(context),
            ],
            _SettingsSection.security => [
              if (canChangePassword || canChangeOwnPin) _securityCard(context),
              if (widget.loadDeviceVaultStatus != null && canQuickUnlock) ...[
                if (canChangePassword || canChangeOwnPin)
                  const SizedBox(height: 12),
                _fastUnlockCard(context),
              ],
            ],
            _SettingsSection.staff => [_staffCard(context)],
            _SettingsSection.diagnostics => [
              _diagnosticsCard(context),
              const SizedBox(height: 12),
              _systemInfoCard(context),
            ],
          },
        ],
      ),
    );
  }

  Widget _profileCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Profil Toko', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-store-name'),
            controller: _storeName,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Nama toko',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 4),
          DropdownButtonFormField<String>(
            key: const Key('settings-store-timezone'),
            isExpanded: true,
            initialValue: kTimezoneChoices.containsKey(_timezone)
                ? _timezone
                : kDefaultStoreTimezone,
            decoration: const InputDecoration(
              labelText: 'Zona waktu toko',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final entry in kTimezoneChoices.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: _controller.busy
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _timezone = value);
                    }
                  },
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('settings-save-store'),
            onPressed: _controller.busy ? null : _saveStore,
            icon: const Icon(Icons.save),
            label: const Text('Simpan Profil Toko'),
          ),
        ],
      ),
    );
  }

  Widget _receiptCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Identitas Struk', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-store-phone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Nomor HP toko',
              hintText: '0812xxxxxxx',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('settings-store-address'),
            controller: _address,
            maxLength: kReceiptStoreFieldMaxLength,
            decoration: const InputDecoration(
              labelText: 'Alamat toko',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('settings-store-email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            maxLength: kReceiptStoreFieldMaxLength,
            decoration: const InputDecoration(
              labelText: 'Email toko',
              hintText: 'toko@contoh.com',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('settings-store-link'),
            controller: _link,
            keyboardType: TextInputType.url,
            maxLength: kReceiptStoreFieldMaxLength,
            decoration: const InputDecoration(
              labelText: 'Tautan toko',
              hintText: 'https://contoh.com',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('settings-receipt-footer'),
            controller: _footer,
            maxLength: kReceiptFooterMaxLength,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Catatan toko',
              border: OutlineInputBorder(),
            ),
          ),
          FilledButton.icon(
            key: const Key('settings-save-receipt'),
            onPressed: _controller.busy ? null : _saveReceipt,
            icon: const Icon(Icons.save),
            label: const Text('Simpan Identitas'),
          ),
        ],
      ),
    );
  }

  /// Kustomisasi tampilan struk; hanya untuk Admin/Pemilik.
  Widget _receiptStyleCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Kustomisasi Struk', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-receipt-title'),
            controller: _receiptTitle,
            maxLength: kReceiptTitleMaxLength,
            onChanged: (_) => _sectionRevision.value++,
            decoration: const InputDecoration(
              labelText: 'Judul struk',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 4),
          Text('Warna aksen', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final choice in kReceiptAccentPalette)
                _accentChoice(context, choice),
            ],
          ),
          const SizedBox(height: 16),
          Text('Urutan nomor struk & kasir', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          SegmentedButton<ReceiptMetaOrder>(
            key: const Key('settings-receipt-meta-order'),
            showSelectedIcon: false,
            segments: [
              for (final order in ReceiptMetaOrder.values)
                ButtonSegment<ReceiptMetaOrder>(
                  value: order,
                  label: Text(order.label),
                ),
            ],
            selected: {_metaOrder},
            onSelectionChanged: _controller.busy
                ? null
                : (selection) => setState(() => _metaOrder = selection.first),
          ),
          const SizedBox(height: 16),
          Text('Baris header', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final field in _headerFields)
            _orderedFieldRow(
              label: field.label,
              keyValue: field.value,
              prefix: 'settings-header',
              index: _headerFields.indexOf(field),
              onMoveUp: () => _moveHeaderField(field, -1),
              onMoveDown: () => _moveHeaderField(field, 1),
              onRemove: () => _updateReceiptDraft(
                () => _headerFields = _headerFields
                    .where((item) => item != field)
                    .toList(),
              ),
            ),
          if (_headerFields.length < ReceiptHeaderField.values.length) ...[
            const SizedBox(height: 6),
            Text(
              'Tambah baris header',
              style: theme.textTheme.bodySmall,
              key: const Key('settings-header-add-label'),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final field in ReceiptHeaderField.values)
                  if (!_headerFields.contains(field))
                    ActionChip(
                      key: Key('settings-header-add-${field.value}'),
                      avatar: const Icon(Icons.add, size: 16),
                      label: Text(field.label),
                      onPressed: _controller.busy
                          ? null
                          : () => _updateReceiptDraft(
                              () => _headerFields = [..._headerFields, field],
                            ),
                    ),
              ],
            ),
          ],
          const Divider(height: 32),
          Text('Catatan kaki', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final field in _footerFields)
            _orderedFieldRow(
              label: field.label,
              keyValue: field.value,
              prefix: 'settings-footer',
              index: _footerFields.indexOf(field),
              onMoveUp: () => _moveFooterField(field, -1),
              onMoveDown: () => _moveFooterField(field, 1),
              onRemove: () => _updateReceiptDraft(
                () => _footerFields = _footerFields
                    .where((item) => item != field)
                    .toList(),
              ),
            ),
          if (_footerFields.length < ReceiptFooterField.values.length) ...[
            const SizedBox(height: 6),
            Text(
              'Tambah baris catatan kaki',
              style: theme.textTheme.bodySmall,
              key: const Key('settings-footer-add-label'),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final field in ReceiptFooterField.values)
                  if (!_footerFields.contains(field))
                    ActionChip(
                      key: Key('settings-footer-add-${field.value}'),
                      avatar: const Icon(Icons.add, size: 16),
                      label: Text(field.label),
                      onPressed: _controller.busy
                          ? null
                          : () => _updateReceiptDraft(
                              () => _footerFields = [..._footerFields, field],
                            ),
                    ),
              ],
            ),
          ],
          const Divider(height: 32),
          ExpansionTile(
            key: const Key('settings-receipt-advanced'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: const Text('Tampilan lanjutan (opsional)'),
            subtitle: const Text(
              'Logo, urutan bagian, huruf, dan garis. Biarkan tertutup bila '
              'struk standar sudah cocok.',
            ),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Logo struk',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('settings-receipt-logo-pick'),
                    onPressed: _controller.busy ? null : _pickReceiptLogo,
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: const Text('Pilih logo'),
                  ),
                  if (_receiptLogo.isNotEmpty)
                    IconButton(
                      key: const Key('settings-receipt-logo-clear'),
                      tooltip: 'Hapus logo',
                      onPressed: _controller.busy
                          ? null
                          : () => _updateReceiptDraft(() => _receiptLogo = ''),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              if (_receiptLogo.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Image.memory(
                    base64Decode(_receiptLogo),
                    height: 56,
                    errorBuilder: (_, _, _) => Text(
                      'Logo tidak dapat ditampilkan.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Urutan bagian struk',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              for (final block in _blockOrder)
                _orderedFieldRow(
                  label: block.label,
                  keyValue: 'block-${block.value}',
                  prefix: 'settings-receipt-block',
                  index: _blockOrder.indexOf(block),
                  onMoveUp: () => _moveBlock(block, -1),
                  onMoveDown: () => _moveBlock(block, 1),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Huruf', style: theme.textTheme.bodySmall),
              ),
              const SizedBox(height: 4),
              SegmentedButton<ReceiptFontFamily>(
                key: const Key('settings-receipt-font'),
                showSelectedIcon: false,
                segments: [
                  for (final family in ReceiptFontFamily.values)
                    ButtonSegment(
                      value: family,
                      label: Text(family.label),
                    ),
                ],
                selected: {_fontFamily},
                onSelectionChanged: _controller.busy
                    ? null
                    : (selection) => _updateReceiptDraft(
                        () => _fontFamily = selection.first,
                      ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ukuran huruf dasar: $_fontSize px',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: Slider(
                      key: const Key('settings-receipt-font-size'),
                      min: kReceiptMinFontSize.toDouble(),
                      max: kReceiptMaxFontSize.toDouble(),
                      divisions: kReceiptMaxFontSize - kReceiptMinFontSize,
                      value: _fontSize.toDouble(),
                      label: '$_fontSize px',
                      onChanged: _controller.busy
                          ? null
                          : (value) => _updateReceiptDraft(
                              () => _fontSize = value.round(),
                            ),
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                key: const Key('settings-receipt-bold'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Tebal (bold)'),
                value: _bold,
                onChanged: _controller.busy
                    ? null
                    : (value) => _updateReceiptDraft(() => _bold = value),
              ),
              SwitchListTile(
                key: const Key('settings-receipt-italic'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Miring (italic)'),
                value: _italic,
                onChanged: _controller.busy
                    ? null
                    : (value) => _updateReceiptDraft(() => _italic = value),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Perataan header (identitas toko)',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 2),
                child: Text(
                  'Baris barang dan catatan kaki tetap pada tata letaknya.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 4),
              SegmentedButton<ReceiptAlignment>(
                key: const Key('settings-receipt-alignment'),
                showSelectedIcon: false,
                segments: [
                  for (final alignment in ReceiptAlignment.values)
                    ButtonSegment(
                      value: alignment,
                      label: Text(alignment.label),
                    ),
                ],
                selected: {_alignment},
                onSelectionChanged: _controller.busy
                    ? null
                    : (selection) => _updateReceiptDraft(
                        () => _alignment = selection.first,
                      ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Garis pemisah',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 4),
              SegmentedButton<ReceiptDividerStyle>(
                key: const Key('settings-receipt-divider'),
                showSelectedIcon: false,
                segments: [
                  for (final style in ReceiptDividerStyle.values)
                    ButtonSegment(
                      value: style,
                      label: Text(style.label),
                    ),
                ],
                selected: {_dividerStyle},
                onSelectionChanged: _controller.busy
                    ? null
                    : (selection) => _updateReceiptDraft(
                        () => _dividerStyle = selection.first,
                      ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Jarak antar bagian: $_sectionSpacing px',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: Slider(
                      key: const Key('settings-receipt-spacing'),
                      min: 0,
                      max: kReceiptMaxSectionSpacing.toDouble(),
                      divisions: kReceiptMaxSectionSpacing,
                      value: _sectionSpacing.toDouble(),
                      label: '$_sectionSpacing px',
                      onChanged: _controller.busy
                          ? null
                          : (value) => _updateReceiptDraft(
                              () => _sectionSpacing = value.round(),
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_receiptStyleDraftChanged) ...[
            Text(
              'Ada perubahan yang belum disimpan.',
              key: const Key('settings-receipt-dirty'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('settings-receipt-preview'),
                onPressed: _controller.busy ? null : _openReceiptPreview,
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('Pratinjau'),
              ),
              FilledButton.icon(
                key: const Key('settings-save-receipt-style'),
                onPressed: _controller.busy ? null : _saveReceiptStyle,
                icon: const Icon(Icons.save),
                label: const Text('Simpan Kustomisasi'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _accentChoice(BuildContext context, ReceiptAccentChoice choice) {
    final selected = _accentColor == choice.argb;
    return Tooltip(
      message: choice.label,
      child: InkWell(
        key: Key(
          'settings-receipt-accent-'
          '${(choice.argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
        ),
        borderRadius: BorderRadius.circular(20),
        onTap: _controller.busy
            ? null
            : () => _updateReceiptDraft(() => _accentColor = choice.argb),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Color(choice.argb),
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 3,
            ),
          ),
          child: selected
              ? const Icon(Icons.check, color: Colors.white, size: 18)
              : null,
        ),
      ),
    );
  }

  Widget _orderedFieldRow({
    required String label,
    required String keyValue,
    required String prefix,
    required int index,
    required VoidCallback onMoveUp,
    required VoidCallback onMoveDown,
    VoidCallback? onRemove,
  }) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          key: Key('$prefix-up-$keyValue'),
          tooltip: 'Naikkan',
          onPressed: _controller.busy || index == 0 ? null : onMoveUp,
          icon: const Icon(Icons.arrow_upward, size: 18),
        ),
        IconButton(
          key: Key('$prefix-down-$keyValue'),
          tooltip: 'Turunkan',
          onPressed: _controller.busy ? null : onMoveDown,
          icon: const Icon(Icons.arrow_downward, size: 18),
        ),
        IconButton(
          key: Key('$prefix-remove-$keyValue'),
          tooltip: 'Hapus dari struk',
          onPressed: _controller.busy || onRemove == null ? null : onRemove,
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    );
  }

  Widget _securityCard(BuildContext context) {
    final theme = Theme.of(context);
    final pinStatus = _controller.pinStatus;
    final role = widget.session.activeStaffRole;
    final canChangePassword =
        role?.can(Capability.changeStorePassword) ?? false;
    final canChangeOwnPin = role?.can(Capability.changeOwnPin) ?? false;
    final pinTitle = canChangePassword ? 'PIN Admin' : 'PIN Saya';
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            canChangePassword ? 'Keamanan Admin' : 'Keamanan',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (canChangePassword) ...[
            OutlinedButton.icon(
              key: const Key('settings-change-password'),
              onPressed: _controller.busy ? null : _changePassword,
              icon: const Icon(Icons.password),
              label: const Text('Ganti Kata Sandi Admin'),
            ),
            const Divider(height: 24),
          ],
          if (canChangeOwnPin) ...[
            Text(pinTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              pinStatus == null
                  ? 'Status PIN belum dibaca.'
                  : _pinStatusText(pinStatus),
              key: const Key('settings-pin-status'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _controller.isPinLocked ? theme.colorScheme.error : null,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              pinStatus?.hasPin == false
                  ? 'Atur PIN 4-6 angka'
                  : 'PIN baru 4-6 angka',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            PinDotField(
              key: const Key('settings-pin'),
              controller: _pin,
              fieldKey: const Key('settings-pin-field'),
              status: _pinStatus,
              enabled: !_controller.busy,
              onSubmitted: (_) => _savePin(),
            ),
            const SizedBox(height: 4),
            FilledButton.icon(
              key: const Key('settings-save-pin'),
              onPressed: _controller.busy ? null : _savePin,
              icon: const Icon(Icons.pin),
              label: Text(
                pinStatus?.hasPin == false
                    ? (canChangePassword ? 'Atur PIN Admin' : 'Atur PIN Saya')
                    : 'Simpan PIN Baru',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('settings-unlock-pin'),
              onPressed:
                  _controller.busy ||
                      pinStatus == null ||
                      (pinStatus.failedAttempts == 0 &&
                          !_controller.isPinLocked)
                  ? null
                  : _unlockPin,
              icon: const Icon(Icons.lock_open),
              label: const Text('Buka Kunci PIN'),
            ),
            const SizedBox(height: 6),
            Text(
              'Buka Kunci PIN hanya mereset jumlah percobaan gagal '
              'dan waktu kunci. PIN tetap sama. Hanya lakukan setelah '
              'Anda yakin perangkat aman.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _staffCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Kelola Staf', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Tambah staf, ubah nama/peran, atur ulang PIN, buka kunci PIN, '
            'dan aktif/nonaktifkan staf.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('settings-manage-staff'),
            onPressed: _openManageStaff,
            icon: const Icon(Icons.manage_accounts_outlined),
            label: const Text('Buka Kelola Staf'),
          ),
        ],
      ),
    );
  }

  Widget _fastUnlockCard(BuildContext context) {
    final theme = Theme.of(context);
    final status = _vaultStatus;
    final supported = status?.supported ?? false;
    final optedIn = supported && (status?.optedIn ?? false);
    final unavailableCode = status == null || status.supported
        ? null
        : _shownUnavailableCode(status.unavailableCode);
    final statusText = status == null
        ? 'Status Buka Cepat belum dibaca.'
        : !status.supported
        ? unavailableCode == null
              ? 'Hanya tersedia di Android. Perangkat ini tetap memakai kata '
                    'sandi admin.'
              : _fastUnlockUnavailableHint(unavailableCode)
        : !status.optedIn
        ? 'Mati. Aktifkan untuk masuk dengan biometrik atau kunci layar.'
        : !status.hasEntry || status.entryInvalid
        ? 'Aktif. Kunci harian akan disimpan setelah masuk dengan kata sandi '
              'admin.'
        : 'Aktif. Kunci harian tersimpan di perangkat ini saja.';
    final canToggle =
        status != null &&
        supported &&
        !_vaultBusy &&
        widget.onSetDeviceVaultEnabled != null;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Buka Cepat', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            statusText,
            key: const Key('settings-fast-unlock-status'),
            style: theme.textTheme.bodyMedium,
          ),
          if (unavailableCode != null) ...[
            const SizedBox(height: 4),
            Text(
              'Kode: $unavailableCode',
              key: const Key('settings-fast-unlock-code'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            key: const Key('settings-fast-unlock-toggle'),
            contentPadding: EdgeInsets.zero,
            value: optedIn,
            onChanged: canToggle ? _setFastUnlock : null,
            title: const Text('Buka Cepat (biometrik)'),
            subtitle: const Text(
              'Masuk tanpa mengetik kata sandi admin. Mematikan pilihan ini '
              'langsung menghapus kunci harian dari perangkat.',
            ),
            secondary: const Icon(Icons.fingerprint),
          ),
          const SizedBox(height: 8),
          Text(
            kFastUnlockLimitationText,
            key: const Key('settings-fast-unlock-limitation'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _diagnosticsCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Diagnostik', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Berkas ini hanya berisi kode peristiwa, versi skema, '
            'sistem operasi, dan durasi. Tanpa nama toko, produk, '
            'transaksi, kata sandi, PIN, atau kunci.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Text(
            'Setelah ekspor, path lengkap berkas ditampilkan di '
            'bawah. Salin path itu bila perlu dikirim ke dukungan.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('settings-export-diagnostics'),
            onPressed: _controller.busy ? null : _exportDiagnostics,
            icon: const Icon(Icons.bug_report),
            label: const Text('Ekspor Diagnostik'),
          ),
          if (_controller.exportPath != null) ...[
            const SizedBox(height: 10),
            Text(
              'Path lengkap berkas ekspor:',
              style: theme.textTheme.bodySmall,
            ),
            SelectableText(
              _controller.exportPath!,
              key: const Key('settings-export-path'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('settings-copy-export-path'),
              onPressed: _copyExportPath,
              icon: const Icon(Icons.copy),
              label: const Text('Salin path'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _systemInfoCard(BuildContext context) {
    final theme = Theme.of(context);
    final profile = _controller.profile;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Info Sistem', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          _InfoRow(label: 'Folder data', value: _controller.dataDirectoryPath),
          _InfoRow(
            label: 'Folder cadangan',
            value: _controller.backupDirectoryPath,
          ),
          _InfoRow(
            label: 'Versi skema data',
            value: '${_controller.schemaVersion}',
          ),
          _InfoRow(
            key: const Key('settings-app-version'),
            label: 'Versi aplikasi',
            value: widget.appVersion,
          ),
          const SizedBox(height: 8),
          Text('ID perangkat', style: theme.textTheme.bodySmall),
          Text(
            profile?.deviceId ?? 'Belum terbaca',
            key: const Key('settings-device-id'),
          ),
          const SizedBox(height: 6),
          Text(
            'ID ini tetap sama untuk perangkat ini dan dipakai untuk '
            'diagnostik. Bukan kunci rahasia.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          _InfoRow(
            key: const Key('settings-owner-fingerprint'),
            label: 'Sidik jari kunci tanda tangan O&A',
            value: _ownerFingerprintValue(),
          ),
          const SizedBox(height: 6),
          Text(
            'Kunci ini dibuat sekali per instalasi O&A dan dipakai perangkat '
            'C&W untuk memverifikasi paket katalog. Restore atau instal ulang '
            'O&A membuat kunci baru, jadi setiap perangkat C&W perlu dipasangkan '
            'ulang.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  /// Teks sidik jari: buram saat memuat, jujur saat belum dibuat.
  String _ownerFingerprintValue() {
    final fingerprint = _ownerFingerprint;
    if (fingerprint != null && fingerprint.isNotEmpty) {
      return fingerprint;
    }
    return _ownerFingerprintLoaded ? 'Belum dibuat' : 'Memuat...';
  }

  /// Kartu ringan tanpa bayangan: garis tepi tipis + `RepaintBoundary`.
  Widget _card(BuildContext context, Widget child) {
    final theme = Theme.of(context);
    return RepaintBoundary(
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: theme.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }

  String _pinStatusText(StaffPinStatus status) {
    final parts = <String>[
      status.hasPin ? 'PIN sudah diatur.' : 'PIN belum diatur.',
      'Percobaan gagal: ${status.failedAttempts}.',
    ];
    final lockedUntil = status.lockedUntil;
    if (_controller.isPinLocked && lockedUntil != null) {
      parts.add(
        'Terkunci sampai ${lockedUntil.toLocal().toString().substring(0, 16)}.',
      );
    } else {
      parts.add('Tidak terkunci.');
    }
    return parts.join(' ');
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text(value),
        ],
      ),
    );
  }
}

class _AdminPasswordDialog extends StatefulWidget {
  const _AdminPasswordDialog({required this.onChange});

  final Future<void> Function(String oldPassword, String newPassword) onChange;

  @override
  State<_AdminPasswordDialog> createState() => _AdminPasswordDialogState();
}

class _AdminPasswordDialogState extends State<_AdminPasswordDialog> {
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _oldPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_busy) {
      return;
    }
    if (_oldPassword.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi lama dulu.');
      return;
    }
    if (_newPassword.text.length < 8) {
      setState(() => _error = 'Kata sandi baru minimal 8 karakter.');
      return;
    }
    if (_newPassword.text != _confirmPassword.text) {
      setState(() => _error = 'Kata sandi baru dan ulangannya belum sama.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onChange(_oldPassword.text, _newPassword.text);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _safeMessage(error);
      });
    }
  }

  String _safeMessage(Object error) {
    if (error is SettingsException) {
      return error.message;
    }
    if (error is BootstrapException) {
      return error.message;
    }
    return 'Kata sandi gagal diganti. Coba lagi.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Ganti Kata Sandi Admin'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Database tidak dienkripsi ulang. Hanya bungkus kunci yang '
                'diganti, jadi prosesnya tetap perlu waktu.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _oldPassword,
                fieldKey: const Key('settings-old-password'),
                labelText: 'Kata sandi lama',
                enabled: !_busy,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _newPassword,
                fieldKey: const Key('settings-new-password'),
                labelText: 'Kata sandi baru',
                enabled: !_busy,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _confirmPassword,
                fieldKey: const Key('settings-confirm-password'),
                labelText: 'Ulangi kata sandi baru',
                enabled: !_busy,
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                const SizedBox(height: 6),
                Text(
                  kChangePasswordText,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('settings-password-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

/// Dialog konfirmasi kata sandi admin untuk menyalakan/mematikan Buka Cepat.
///
/// Hasil `showDialog`:
/// * `true`  - kata sandi benar dan operasi domain selesai;
/// * `false` - prompt biometrik/kunci layar dibatalkan pengguna (state lama
///   tidak diubah);
/// * `null`  - dialog ditutup tanpa memproses apa pun.
class _FastUnlockPasswordDialog extends StatefulWidget {
  const _FastUnlockPasswordDialog({
    required this.enabled,
    required this.onConfirm,
  });

  final bool enabled;
  final Future<void> Function(String password) onConfirm;

  @override
  State<_FastUnlockPasswordDialog> createState() =>
      _FastUnlockPasswordDialogState();
}

class _FastUnlockPasswordDialogState extends State<_FastUnlockPasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_busy) {
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi admin dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirm(_password.text);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on FastUnlockCancelledException {
      if (!mounted) {
        return;
      }
      // Prompt OS dibatalkan: tutup dengan tenang, state lama tetap utuh.
      Navigator.of(context).pop(false);
    } on BootstrapException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Kata sandi gagal diverifikasi. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('settings-fast-unlock-password-dialog'),
      title: Text(
        widget.enabled ? 'Aktifkan Buka Cepat' : 'Matikan Buka Cepat',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.enabled
                ? 'Masukkan kata sandi admin untuk mengaktifkan Buka Cepat. '
                      'Kunci harian akan disimpan di perangkat ini.'
                : 'Masukkan kata sandi admin untuk mematikan Buka Cepat. Kunci '
                      'harian di perangkat ini akan dihapus.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          PasswordField(
            controller: _password,
            fieldKey: const Key('settings-fast-unlock-password'),
            labelText: 'Kata sandi admin',
            enabled: !_busy,
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('settings-fast-unlock-password-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 6),
            Text(
              kVerifyPasswordText,
              key: const Key('settings-fast-unlock-password-loading'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('settings-fast-unlock-password-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('settings-fast-unlock-password-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(widget.enabled ? 'Aktifkan' : 'Matikan'),
        ),
      ],
    );
  }
}

/// Dialog konfirmasi kata sandi admin saat mengganti PIN.
///
/// Hasil `showDialog`:
/// * `true`  - kata sandi benar dan PIN baru sudah disimpan;
/// * `null`  - dialog ditutup tanpa memproses apa pun (PIN lama tetap).
class _PinPasswordDialog extends StatefulWidget {
  const _PinPasswordDialog({required this.onChange});

  /// Dipanggil dengan kata sandi dan pelapor tahap untuk teks loading.
  final Future<void> Function(
    String password,
    void Function(AdminPinSaveStage stage) onStage,
  )
  onChange;

  @override
  State<_PinPasswordDialog> createState() => _PinPasswordDialogState();
}

class _PinPasswordDialogState extends State<_PinPasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  AdminPinSaveStage _stage = AdminPinSaveStage.verifyingPassword;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_busy) {
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi admin dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _stage = AdminPinSaveStage.verifyingPassword;
    });
    try {
      await widget.onChange(_password.text, (stage) {
        if (mounted && stage != _stage) {
          setState(() => _stage = stage);
        }
      });
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on SettingsException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _stage = AdminPinSaveStage.verifyingPassword;
        _error = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _stage = AdminPinSaveStage.verifyingPassword;
        _error = 'Kata sandi gagal diverifikasi. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('settings-pin-password-dialog'),
      title: const Text('Simpan PIN Baru'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Masukkan kata sandi admin untuk mengganti PIN. Kata sandi '
            'diverifikasi lebih dulu, baru PIN baru disimpan.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          PasswordField(
            controller: _password,
            fieldKey: const Key('settings-pin-password'),
            labelText: 'Kata sandi admin',
            enabled: !_busy,
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('settings-pin-password-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 6),
            Text(
              _stage == AdminPinSaveStage.verifyingPassword
                  ? kVerifyPasswordText
                  : kSavePinText,
              key: const Key('settings-pin-password-loading'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('settings-pin-password-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('settings-pin-password-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

/// Sub-halaman Pengaturan.
enum _SettingsSection { identity, security, staff, diagnostics }

/// Kerangka sub-halaman: judul + isi dari layar induk.
class _SettingsSectionPage extends StatelessWidget {
  const _SettingsSectionPage({
    required this.section,
    required this.rebuild,
    required this.bodyBuilder,
  });

  final _SettingsSection section;

  /// Notifier draf lokal dari layar induk; rute ini tidak ikut di-rebuild oleh
  /// `setState` induk.
  final Listenable rebuild;

  final WidgetBuilder bodyBuilder;

  @override
  Widget build(BuildContext context) {
    final title = switch (section) {
      _SettingsSection.identity => 'Identitas & Struk',
      _SettingsSection.security => 'Keamanan & Akses',
      _SettingsSection.staff => 'Kelola Staf',
      _SettingsSection.diagnostics => 'Diagnostik & Info Sistem',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListenableBuilder(
              listenable: rebuild,
              builder: (context, _) => Builder(builder: bodyBuilder),
            ),
          ),
        ),
      ),
    );
  }
}
