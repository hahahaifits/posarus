/// Halaman penuh penawaran "Buka Cepat" #1 sebelum masuk beranda.
///
/// Hanya dipakai pada alur toko baru (setelah toko dibuat + langkah PIN), dan
/// hanya bila perangkat mendukung Buka Cepat. Dialog #2 tetap terpisah lewat
/// [showFastUnlockOfferDialog] di beranda.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import 'fast_unlock_offer_dialog.dart';

/// Penjelasan singkat manfaat Buka Cepat (tanpa janji keamanan berlebih).
const List<String> kFastUnlockBenefits = <String>[
  'Masuk tanpa mengetik kata sandi admin.',
  'Cukup sidik jari, wajah, atau kunci layar perangkat ini.',
  'Kata sandi admin tetap bisa dipakai kapan saja sebagai cadangan.',
];

/// Halaman penuh tawaran Buka Cepat.
class FastUnlockOfferPage extends StatefulWidget {
  const FastUnlockOfferPage({
    super.key,
    required this.onEnable,
    required this.onSkip,
    required this.onDone,
  });

  /// Menyimpan DEK sesi yang sedang terbuka ke vault perangkat.
  ///
  /// Prompt biometrik OS muncul tepat satu kali di sini. Melempar
  /// [FastUnlockCancelledException] berarti pengguna membatalkan prompt.
  final Future<void> Function() onEnable;

  /// Mencatat pilihan "Lewati" lalu melanjutkan ke beranda.
  final Future<void> Function() onSkip;

  /// Dipanggil setelah aktif/lewati selesai; gerbang menampilkan beranda.
  final VoidCallback onDone;

  @override
  State<FastUnlockOfferPage> createState() => _FastUnlockOfferPageState();
}

class _FastUnlockOfferPageState extends State<FastUnlockOfferPage> {
  bool _busy = false;
  String? _notice;

  Future<void> _enable() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await widget.onEnable();
      if (!mounted) {
        return;
      }
      setState(() => _busy = false);
      widget.onDone();
    } on FastUnlockCancelledException {
      if (!mounted) {
        return;
      }
      // Pembatalan prompt OS bukan galat: halaman tetap tenang dan pengguna
      // boleh mencoba lagi atau memilih Lewati.
      setState(() {
        _busy = false;
        _notice =
            'Permintaan biometrik dibatalkan. Coba lagi atau pilih Lewati.';
      });
    } on BootstrapException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice =
            'Buka Cepat belum bisa diaktifkan. Coba lagi atau pilih '
            'Lewati.';
      });
    }
  }

  Future<void> _skip() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await widget.onSkip();
    } on Object {
      // Pencatatan pilihan tidak boleh menahan pengguna masuk ke aplikasi.
    }
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: const Text('Buka Cepat')),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  key: const Key('fast-unlock-offer-page'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.fingerprint,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Aktifkan Buka Cepat?',
                      style: theme.textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Buka Cepat membuat Anda bisa masuk ke Posarus tanpa '
                      'mengetik kata sandi admin.',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    for (final benefit in kFastUnlockBenefits)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.check_circle_outline,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(benefit)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      kFastUnlockLimitationText,
                      key: const Key('fast-unlock-offer-limitation'),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (_notice != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _notice!,
                        key: const Key('fast-unlock-offer-notice'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (_busy) ...[
                      const LinearProgressIndicator(),
                      const SizedBox(height: 12),
                    ],
                    FilledButton.icon(
                      key: const Key('fast-unlock-offer-enable'),
                      onPressed: _busy ? null : _enable,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Aktifkan'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('fast-unlock-offer-skip'),
                      onPressed: _busy ? null : _skip,
                      child: const Text('Lewati'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
