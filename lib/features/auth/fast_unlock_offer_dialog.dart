/// Dialog penawaran "Buka Cepat" dengan teks batas keamanan yang jujur.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/fast_unlock_offer_store.dart';

/// Teks batas keamanan Buka Cepat (dipakai di dialog tawaran dan Pengaturan).
const String kFastUnlockLimitationText =
    'Batas keamanan: Buka Cepat menyimpan kunci data toko di penyimpanan aman '
    'perangkat Android yang dikunci biometrik atau kunci layar. Siapa pun yang '
    'bisa membuka kunci layar perangkat ini dapat membuka data toko. Kunci '
    'harian tidak ikut cadangan dan otomatis dihapus jika kata sandi admin '
    'diganti atau data dipulihkan.';

/// Menampilkan penawaran Buka Cepat.
///
/// Mengembalikan `true` bila pengguna memilih mengaktifkan, `false` bila
/// melewati. Dialog tidak dapat ditutup dengan ketuk di luar.
Future<bool> showFastUnlockOfferDialog(
  BuildContext context, {
  required FastUnlockOffer offer,
}) async {
  final theme = Theme.of(context);
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      key: const Key('fast-unlock-offer-dialog'),
      icon: const Icon(Icons.fingerprint),
      title: const Text('Aktifkan Buka Cepat?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Masuk ke aplikasi tanpa mengetik kata sandi admin, cukup dengan '
              'biometrik atau kunci layar perangkat ini.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Text(
              kFastUnlockLimitationText,
              key: const Key('fast-unlock-offer-limitation'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('fast-unlock-offer-skip'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Lewati'),
        ),
        FilledButton(
          key: const Key('fast-unlock-offer-enable'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Aktifkan'),
        ),
      ],
    ),
  );
  return result ?? false;
}
