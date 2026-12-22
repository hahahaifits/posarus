/// Layar onboarding bertingkat untuk membuat toko baru.
///
/// Urutan tahap:
/// 1. `Buat Toko Baru` — nama toko, kata sandi admin, ulangan, zona waktu.
/// 2. `Menyiapkan Toko` — layar progres saat `createStore` berjalan.
/// 3. `Atur PIN Admin` — PIN 4-6 digit (opsional, bisa dilewati).
/// 4. `Catat Kunci Pemulihan` — kunci pemulihan + centang konfirmasi.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pin_service.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/fast_unlock_offer_store.dart';
import '../../domain/services/store_settings_service.dart';
import '../common/keyboard_dismiss.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import '../common/pin_dot_field.dart';

/// Pilihan zona waktu toko yang mudah dipahami.
const Map<String, String> kTimezoneChoices = <String, String>{
  '+07:00': 'WIB — Indonesia Barat (UTC+7)',
  '+08:00': 'WITA — Indonesia Tengah (UTC+8)',
  '+09:00': 'WIT — Indonesia Timur (UTC+9)',
  '+00:00': 'UTC / GMT',
};

/// Tahap setup toko.
enum _SetupStage { form, encrypting, pin, recovery }

/// Layar setup empat tahap: formulir toko, enkripsi, PIN admin, kunci pemulihan.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.onSetup,
    required this.onDone,
    this.onSetPin,
    this.paths,
    this.onBack,
    this.initialTimezone = kDefaultStoreTimezone,
    this.onTakeFastUnlockOffer,
    this.onOfferFastUnlock,
  });

  /// Membuat toko; biasanya `AppBootstrap.createStore`.
  final Future<SetupResult> Function(SetupRequest request) onSetup;

  /// Dipanggil setelah pengguna mencatat kunci pemulihan.
  final void Function(AppSession session) onDone;

  /// Menyimpan PIN admin pertama kali; biasanya `StoreSettingsService`.
  final Future<void> Function(AppSession session, String pin)? onSetPin;

  /// Path data toko; dipakai bila [onSetPin] tidak diisi.
  final AppDataPaths? paths;

  /// Bila diisi, tombol kembali ke layar awal ditampilkan di AppBar.
  final VoidCallback? onBack;

  final String initialTimezone;

  /// Mengambil penawaran Buka Cepat #1 di akhir setup; null melewati tawaran.
  ///
  /// Null dikembalikan juga saat perangkat tidak mendukung Buka Cepat, agar
  /// alur langsung masuk ke beranda tanpa halaman tambahan.
  final Future<FastUnlockOffer?> Function()? onTakeFastUnlockOffer;

  /// Menyerahkan tawaran Buka Cepat #1 ke gerbang aplikasi.
  ///
  /// Tawaran ditampilkan sebagai halaman penuh sebelum `RoleHomeShell`, bukan
  /// dialog di atas layar setup/beranda.
  final void Function(FastUnlockOffer offer, AppSession session)?
  onOfferFastUnlock;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  static const Duration _pinSuccessDelay = Duration(milliseconds: 700);

  final _storeName = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _adminPin = TextEditingController();
  late String _timezone = widget.initialTimezone;
  _SetupStage _stage = _SetupStage.form;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;
  bool _pinSaving = false;
  bool _acknowledged = false;
  bool _finishing = false;
  String? _error;
  SetupResult? _result;

  @override
  void dispose() {
    final session = _result?.session;
    if (session != null && session.isOpen && !_acknowledged) {
      session.lock();
    }
    _storeName.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    _adminPin.dispose();
    super.dispose();
  }

  String get _title => switch (_stage) {
    _SetupStage.form => 'Buat Toko Baru',
    _SetupStage.encrypting => 'Menyiapkan Toko',
    _SetupStage.pin => 'Atur PIN Admin',
    _SetupStage.recovery => 'Catat Kunci Pemulihan',
  };

  String? _validateForm() {
    if (_storeName.text.trim().isEmpty) {
      return 'Isi nama toko atau warung dulu.';
    }
    if (_password.text.length < 8) {
      return 'Kata sandi admin minimal 8 karakter.';
    }
    if (_password.text != _confirmPassword.text) {
      return 'Kata sandi dan ulangan kata sandi belum sama.';
    }
    return null;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_stage != _SetupStage.form) {
      return;
    }
    final validation = _validateForm();
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() {
      _stage = _SetupStage.encrypting;
      _error = null;
    });
    try {
      final result = await widget.onSetup(
        SetupRequest(
          storeName: _storeName.text.trim(),
          storeTimezone: _timezone,
          adminPassword: _password.text,
        ),
      );
      if (!mounted) {
        result.session.lock();
        return;
      }
      final canSetPin = widget.onSetPin != null || widget.paths != null;
      setState(() {
        _result = result;
        _stage = canSetPin ? _SetupStage.pin : _SetupStage.recovery;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _SetupStage.form;
        _error = _friendlyError(error);
      });
    }
  }

  Future<void> _savePin() async {
    final result = _result;
    if (result == null || !result.session.isOpen || _pinSaving) {
      return;
    }
    FocusScope.of(context).unfocus();
    final pin = _adminPin.text.trim();
    if (!const PinService().isValidPinFormat(pin)) {
      setState(() {
        _pinStatus = PinDotFieldStatus.error;
        _error = 'PIN admin harus 4-6 angka.';
      });
      return;
    }
    setState(() {
      _pinSaving = true;
      _pinStatus = PinDotFieldStatus.idle;
      _error = null;
    });
    try {
      final setter = widget.onSetPin;
      if (setter != null) {
        await setter(result.session, pin);
      } else {
        await StoreSettingsService().setAdminPin(
          session: result.session,
          paths: widget.paths!,
          pin: pin,
        );
      }
      if (!mounted) {
        return;
      }
      _adminPin.clear();
      setState(() {
        _pinSaving = false;
        _pinStatus = PinDotFieldStatus.success;
      });
      await Future<void>.delayed(_pinSuccessDelay);
      if (!mounted) {
        return;
      }
      setState(() {
        _pinStatus = PinDotFieldStatus.idle;
        _stage = _SetupStage.recovery;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _pinSaving = false;
        _pinStatus = PinDotFieldStatus.error;
        _error = error is BootstrapException
            ? error.message
            : error is SettingsException
            ? error.message
            : 'PIN gagal disimpan. Coba lagi atau lewati dulu.';
      });
    }
  }

  void _skipPin() {
    FocusScope.of(context).unfocus();
    _adminPin.clear();
    setState(() {
      _pinStatus = PinDotFieldStatus.idle;
      _error = null;
      _stage = _SetupStage.recovery;
    });
  }

  Future<void> _finish() async {
    final result = _result;
    if (result == null ||
        !_acknowledged ||
        !result.session.isOpen ||
        _finishing) {
      return;
    }
    final takeOffer = widget.onTakeFastUnlockOffer;
    final showOffer = widget.onOfferFastUnlock;
    if (takeOffer == null || showOffer == null) {
      widget.onDone(result.session);
      return;
    }
    // Resolusi tawaran terjadi saat layar kunci pemulihan masih tampil, jadi
    // perangkat tanpa dukungan langsung masuk beranda tanpa halaman/kilasan
    // tambahan. Tombol hanya dinonaktifkan sesaat.
    setState(() => _finishing = true);
    FastUnlockOffer? offer;
    try {
      offer = await takeOffer();
    } on Object {
      offer = null;
    }
    if (!mounted) {
      return;
    }
    if (offer != null) {
      showOffer(offer, result.session);
      return;
    }
    widget.onDone(result.session);
  }

  String _friendlyError(Object error) {
    if (error is BootstrapException) {
      return error.message;
    }
    return 'Toko gagal dibuat. Coba lagi tanpa menutup aplikasi.';
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: Text(_title),
          leading: widget.onBack == null || _stage != _SetupStage.form
              ? null
              : IconButton(
                  key: const Key('setup-back'),
                  tooltip: 'Kembali',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back),
                ),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: switch (_stage) {
                  _SetupStage.form => _buildForm(context),
                  _SetupStage.encrypting => _buildEncrypting(context),
                  _SetupStage.pin => _buildPin(context),
                  _SetupStage.recovery => _buildRecovery(_result!),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.storefront, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(
          'Isi data Toko Anda',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        TextField(
          key: const Key('setup-store-name'),
          controller: _storeName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Nama toko',
            hintText: 'Contoh: Warung Bu Sari',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        PasswordField(
          controller: _password,
          fieldKey: const Key('setup-password'),
          visibilityKey: const Key('setup-password-visibility'),
          labelText: 'Kata sandi admin',
          helperText: 'Minimal 8 karakter. Catat di tempat aman.',
          textInputAction: TextInputAction.next,
          enabled: _stage == _SetupStage.form,
        ),
        const SizedBox(height: 16),
        PasswordField(
          controller: _confirmPassword,
          fieldKey: const Key('setup-confirm-password'),
          visibilityKey: const Key('setup-confirm-visibility'),
          labelText: 'Ulangi kata sandi admin',
          textInputAction: TextInputAction.next,
          enabled: _stage == _SetupStage.form,
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: const Key('setup-timezone'),
          initialValue: _timezone,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Zona waktu toko',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final entry in kTimezoneChoices.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() => _timezone = value);
            }
          },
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
        const SizedBox(height: 20),
        FilledButton(onPressed: _submit, child: const Text('Buat Toko')),
      ],
    );
  }

  Widget _buildEncrypting(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Icon(Icons.lock_clock, size: 56, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        Text(
          'Menyiapkan Toko (Enkripsi)',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Text(
          kCreateStoreText,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildPin(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.pin, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(
          'Atur PIN Admin (Opsional)',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'PIN 4-6 angka dipakai untuk menyetujui void transaksi. Bisa diatur '
          'nanti lewat Pengaturan.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        PinDotField(
          key: const Key('setup-pin'),
          controller: _adminPin,
          fieldKey: const Key('setup-pin-field'),
          status: _pinStatus,
          enabled: !_pinSaving,
          onSubmitted: (_) => _savePin(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        if (_pinSaving) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            kSavePinText,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('setup-save-pin'),
          onPressed: _pinSaving ? null : _savePin,
          child: const Text('Simpan PIN'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('setup-skip-pin'),
          onPressed: _pinSaving ? null : _skipPin,
          child: const Text('Lewati dulu'),
        ),
      ],
    );
  }

  Widget _buildRecovery(SetupResult result) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.key, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(
          'Catat Kunci Pemulihan',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Penting: kunci ini hanya muncul sekali.',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Kalau lupa kata sandi admin, kunci ini satu-satunya cara '
                  'membuka data. Tidak ada pemulihan lain dan tidak ada '
                  'backdoor. Tulis di kertas atau simpan di tempat aman, '
                  'bukan di aplikasi ini.',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        SelectableText(
          result.recoveryKey,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 20),
        CheckboxListTile(
          value: _acknowledged,
          onChanged: (value) {
            setState(() => _acknowledged = value ?? false);
          },
          title: const Text('Saya sudah mencatat kunci pemulihan ini'),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _acknowledged && !_finishing ? _finish : null,
          child: const Text('Masuk ke Aplikasi'),
        ),
      ],
    );
  }
}
