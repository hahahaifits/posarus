/// Layar onboarding awal (Lazy Onboarding) untuk membuat toko baru.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';

/// Pilihan zona waktu toko yang mudah dipahami.
const Map<String, String> kTimezoneChoices = <String, String>{
  '+07:00': 'WIB — Indonesia Barat (UTC+7)',
  '+08:00': 'WITA — Indonesia Tengah (UTC+8)',
  '+09:00': 'WIT — Indonesia Timur (UTC+9)',
  '+00:00': 'UTC / GMT',
};

/// Layar setup dua langkah: formulir toko lalu kunci pemulihan.
class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.onSetup,
    required this.onDone,
    this.initialTimezone = kDefaultStoreTimezone,
  });

  /// Membuat toko; biasanya `AppBootstrap.createStore`.
  final Future<SetupResult> Function(SetupRequest request) onSetup;

  /// Dipanggil setelah pengguna mencatat kunci pemulihan.
  final void Function(AppSession session) onDone;

  final String initialTimezone;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _storeName = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _adminPin = TextEditingController();
  late String _timezone = widget.initialTimezone;
  bool _busy = false;
  bool _acknowledged = false;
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
    final pin = _adminPin.text.trim();
    if (pin.isNotEmpty && !RegExp(r'^[0-9]{4,6}$').hasMatch(pin)) {
      return 'PIN admin harus 4-6 angka, atau kosongkan dulu.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_busy) {
      return;
    }
    final validation = _validateForm();
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.onSetup(
        SetupRequest(
          storeName: _storeName.text.trim(),
          storeTimezone: _timezone,
          adminPassword: _password.text,
          adminPin: _adminPin.text.trim().isEmpty
              ? null
              : _adminPin.text.trim(),
        ),
      );
      if (!mounted) {
        result.session.lock();
        return;
      }
      setState(() {
        _result = result;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _friendlyError(error);
      });
    }
  }

  void _finish() {
    final result = _result;
    if (result == null || !_acknowledged || !result.session.isOpen) {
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
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Buat Toko Baru')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: result == null
                  ? _buildForm(context)
                  : _buildRecovery(result),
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
          'Isi data warung dulu',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Cukup nama toko, zona waktu, dan kata sandi admin. '
          'Data disimpan di perangkat ini dan tidak dikirim ke internet.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _storeName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Nama toko atau warung',
            hintText: 'Contoh: Warung Bu Sari',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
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
          onChanged: _busy
              ? null
              : (value) {
                  if (value != null) {
                    setState(() => _timezone = value);
                  }
                },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _password,
          obscureText: true,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Kata sandi admin',
            helperText: 'Minimal 8 karakter. Catat di tempat aman.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _confirmPassword,
          obscureText: true,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Ulangi kata sandi admin',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _adminPin,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'PIN admin (boleh kosong dulu)',
            helperText: '4-6 angka untuk menyetujui void. Bisa diatur nanti.',
            border: OutlineInputBorder(),
          ),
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
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            'Sedang menyiapkan kunci toko... Di Windows bisa 7-15 detik. '
            'Jangan tutup aplikasi.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('Buat Toko'),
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
          onPressed: _acknowledged ? _finish : null,
          child: const Text('Masuk ke Aplikasi'),
        ),
      ],
    );
  }
}
