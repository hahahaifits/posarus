/// Pemilih operator setelah kunci toko terbuka.
///
/// Kata sandi, kunci pemulihan, atau Buka Cepat hanya membuka **DEK** (kunci
/// data toko). Identitas yang bertugas dipilih di sini dan diverifikasi dengan
/// PIN staf, sehingga transaksi tercatat atas nama orang yang benar. Bila hanya
/// ada satu staf aktif, sesi sudah memilihnya otomatis dan layar ini tidak
/// tampil.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pin_service.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/staff_directory_service.dart';
import '../../domain/services/staff_pin_service.dart';
import '../common/loading_texts.dart';
import '../common/pin_dot_field.dart';

/// Layar "Pilih Staf" + verifikasi PIN operator.
class OperatorGateScreen extends StatefulWidget {
  const OperatorGateScreen({
    super.key,
    required this.session,
    required this.onActivated,
    required this.onLock,
    this.staffPinService = const StaffPinService(),
    this.staffDirectoryService,
  });

  /// Sesi yang DEK-nya sudah terbuka; identitas operator belum tentu terisi.
  final AppSession session;

  /// Dipanggil setelah [AppSession.activateStaff] berhasil.
  final VoidCallback onActivated;

  /// Menutup sesi dan menolkan DEK ("Kunci Toko").
  final VoidCallback onLock;

  /// Layanan PIN; dapat diganti varian cepat pada tes.
  final StaffPinService staffPinService;

  /// Direktori staf; bawaan memakai sesi ini.
  final StaffDirectoryService? staffDirectoryService;

  @override
  State<OperatorGateScreen> createState() => _OperatorGateScreenState();
}

class _OperatorGateScreenState extends State<OperatorGateScreen> {
  /// Jeda centang hijau sebelum berpindah ke beranda.
  static const Duration _successDelay = Duration(milliseconds: 500);

  final TextEditingController _pin = TextEditingController();
  List<StaffSummary> _staff = const <StaffSummary>[];
  StaffSummary? _selected;
  bool _loading = true;
  bool _busy = false;
  bool _completed = false;
  bool _autoSubmitted = false;
  String? _loadError;
  String? _pinError;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;

  StaffDirectoryService get _directory =>
      widget.staffDirectoryService ??
      StaffDirectoryService(session: widget.session);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadStaff();
      }
    });
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _loadStaff() async {
    if (!_loading && mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final list = _directory.listStaff(includeInactive: false);
      if (!mounted) {
        return;
      }
      setState(() {
        _staff = list;
        _loading = false;
      });
      // Satu staf aktif: sama dengan aturan pembukaan sesi, langsung dipilih.
      if (list.length == 1) {
        _activate(list.single);
      }
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError =
            'Daftar staf tidak dapat dibaca. Coba lagi atau kunci toko.';
      });
    }
  }

  void _select(StaffSummary staff) {
    setState(() {
      _selected = staff;
      _pin.clear();
      _pinStatus = PinDotFieldStatus.idle;
      _pinError = null;
      _autoSubmitted = false;
    });
  }

  void _backToList() {
    setState(() {
      _selected = null;
      _pin.clear();
      _pinStatus = PinDotFieldStatus.idle;
      _pinError = null;
      _autoSubmitted = false;
    });
  }

  void _activate(StaffSummary staff) {
    try {
      widget.session.activateStaff(staffId: staff.id);
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _selected = null;
        _pin.clear();
        _pinStatus = PinDotFieldStatus.idle;
        _autoSubmitted = false;
        _pinError =
            'Staf ini tidak bisa dipilih. Muat ulang daftar lalu coba lagi.';
      });
      _loadStaff();
      return;
    }
    if (mounted) {
      setState(() => _completed = true);
    }
    widget.onActivated();
  }

  /// Auto-submit hanya saat input mencapai 6 digit; PIN 4-5 digit dikirim
  /// lewat tombol "Masuk".
  void _onPinChanged(String value) {
    if (value.length < kPinMaxLength) {
      _autoSubmitted = false;
      return;
    }
    if (_autoSubmitted) {
      return;
    }
    _autoSubmitted = true;
    _submitPin();
  }

  Future<void> _submitPin() async {
    if (_busy || _pinStatus == PinDotFieldStatus.success) {
      return;
    }
    final staff = _selected;
    if (staff == null) {
      return;
    }
    final pin = _pin.text.trim();
    if (!const PinService().isValidPinFormat(pin)) {
      setState(() {
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _pinError = 'PIN harus 4-6 angka.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _pinError = null;
    });
    try {
      final check = await widget.staffPinService.verifyPin(
        db: widget.session.database,
        staffId: staff.id,
        pin: pin,
      );
      if (!mounted) {
        return;
      }
      if (check.isVerified) {
        setState(() {
          _busy = false;
          _pinStatus = PinDotFieldStatus.success;
        });
        await Future<void>.delayed(_successDelay);
        if (!mounted) {
          return;
        }
        _activate(staff);
        return;
      }
      setState(() {
        _busy = false;
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _pinError = _messageFor(check);
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _pinError = 'PIN tidak dapat diperiksa. Coba lagi.';
      });
    }
  }

  String _messageFor(StaffPinCheck check) {
    if (check.isLocked) {
      final until = check.lockedUntil;
      if (until == null) {
        return 'PIN staf ini masih terkunci. Coba lagi beberapa saat.';
      }
      final local = until.toLocal();
      final hour = local.hour.toString().padLeft(2, '0');
      final minute = local.minute.toString().padLeft(2, '0');
      return 'PIN terkunci sampai $hour:$minute. Coba lagi setelah itu.';
    }
    if (check.outcome == StaffPinOutcome.notConfigured) {
      return 'PIN staf ini belum diatur. Minta Pemilik mengatur PIN-nya.';
    }
    return 'PIN salah. Percobaan gagal: ${check.failedAttempts}.';
  }

  @override
  Widget build(BuildContext context) {
    if (_completed) {
      // Operator sudah aktif; induk biasanya langsung mengganti layar ini.
      return const Scaffold(
        key: Key('operator-completed'),
        body: SizedBox.shrink(),
      );
    }
    final selected = _selected;
    return Scaffold(
      key: const Key('operator-screen'),
      appBar: AppBar(
        title: Text(selected == null ? 'Pilih Staf' : 'PIN ${selected.name}'),
        leading: selected == null
            ? null
            : IconButton(
                key: const Key('operator-back-to-list'),
                tooltip: 'Pilih staf lain',
                onPressed: _busy ? null : _backToList,
                icon: const Icon(Icons.arrow_back),
              ),
        actions: [
          IconButton(
            key: const Key('operator-lock'),
            tooltip: 'Kunci toko',
            onPressed: _busy ? null : widget.onLock,
            icon: const Icon(Icons.lock),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: selected == null
                  ? _buildStaffList(context)
                  : _buildPinStep(context, selected),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStaffList(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _loadError!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('operator-retry'),
            onPressed: _loadStaff,
            child: const Text('Coba Lagi'),
          ),
        ],
      );
    }
    if (_staff.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Belum ada staf aktif. Minta Pemilik menambahkan staf lebih dulu.',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('operator-lock-empty'),
            onPressed: widget.onLock,
            child: const Text('Kunci Toko'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Siapa yang bertugas?',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Pilih nama Anda agar transaksi tercatat atas nama staf yang benar. '
          'PIN hanya untuk otorisasi, bukan kunci data toko.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        for (final staff in _staff) ...[
          Card(
            child: ListTile(
              key: Key('operator-staff-${staff.id}'),
              leading: CircleAvatar(
                child: Text(
                  staff.name.isEmpty ? '?' : staff.name.substring(0, 1),
                ),
              ),
              title: Text(staff.name),
              subtitle: Text(staff.role.label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _select(staff),
            ),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const Key('operator-lock-button'),
          onPressed: widget.onLock,
          icon: const Icon(Icons.lock_outline),
          label: const Text('Kunci Toko'),
        ),
      ],
    );
  }

  Widget _buildPinStep(BuildContext context, StaffSummary staff) {
    final theme = Theme.of(context);
    if (!staff.hasPin) {
      return Column(
        key: const Key('operator-no-pin'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.pin_outlined, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            'PIN ${staff.name} belum diatur',
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Tanpa PIN, identitas staf tidak bisa diverifikasi, jadi transaksi '
            'tidak boleh dicatat. Minta Pemilik mengatur PIN lewat menu '
            'Kelola Staf, lalu pilih staf ini lagi.',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('operator-no-pin-back'),
            onPressed: _backToList,
            child: const Text('Pilih Staf Lain'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('operator-no-pin-lock'),
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Kunci Toko'),
          ),
        ],
      );
    }
    return Column(
      key: const Key('operator-pin-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Masukkan PIN ${staff.name}',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'PIN 4-6 angka untuk mencatat bahwa ${staff.name} '
          '(${staff.role.label}) yang bertugas.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        PinDotField(
          controller: _pin,
          fieldKey: const Key('operator-pin-field'),
          status: _pinStatus,
          enabled: !_busy,
          autofocus: true,
          onChanged: _onPinChanged,
          onSubmitted: (_) => _submitPin(),
        ),
        if (_pinError != null) ...[
          const SizedBox(height: 8),
          Text(
            _pinError!,
            key: const Key('operator-pin-error'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 16),
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            kVerifyPinText,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          key: const Key('operator-pin-submit'),
          onPressed: _busy ? null : _submitPin,
          child: const Text('Masuk'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('operator-pin-lock'),
          onPressed: _busy ? null : widget.onLock,
          icon: const Icon(Icons.lock_outline),
          label: const Text('Kunci Toko'),
        ),
      ],
    );
  }
}
