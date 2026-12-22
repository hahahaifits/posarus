/// Komponen verifikasi PIN staf yang menghormati `failed_attempts` dan
/// `locked_until`.
///
/// Disediakan untuk fitur berikutnya (void, aksi admin). PIN bukan enkripsi:
/// ia mengatur otorisasi UI dan jejak audit.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pin_service.dart';
import '../../domain/services/staff_pin_service.dart';
import '../common/loading_texts.dart';
import '../common/pin_dot_field.dart';

/// Menampilkan dialog PIN staf. Mengembalikan `true` bila PIN terverifikasi.
Future<bool> showStaffPinDialog(
  BuildContext context, {
  required String staffName,
  required Future<StaffPinCheck> Function(String pin) onVerify,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        _StaffPinDialog(staffName: staffName, onVerify: onVerify),
  );
  return result ?? false;
}

class _StaffPinDialog extends StatefulWidget {
  const _StaffPinDialog({required this.staffName, required this.onVerify});

  final String staffName;
  final Future<StaffPinCheck> Function(String pin) onVerify;

  @override
  State<_StaffPinDialog> createState() => _StaffPinDialogState();
}

class _StaffPinDialogState extends State<_StaffPinDialog> {
  /// Jeda centang hijau sebelum dialog ditutup.
  static const Duration _successDelay = Duration(milliseconds: 500);

  final _pin = TextEditingController();
  bool _busy = false;
  bool _autoSubmitted = false;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  /// Pemicu auto-submit: hanya saat input mencapai batas maksimum 6 digit.
  ///
  /// Guard [_autoSubmitted] mencegah kiriman ganda saat rebuild; guard direset
  /// ketika isian dikosongkan (mis. setelah PIN salah) atau verifikasi gagal.
  void _onPinChanged(String value) {
    if (value.length < kPinMaxLength) {
      _autoSubmitted = false;
      return;
    }
    if (_autoSubmitted) {
      return;
    }
    _autoSubmitted = true;
    _submit();
  }

  Future<void> _submit() async {
    if (_busy || _pinStatus == PinDotFieldStatus.success) {
      return;
    }
    final pin = _pin.text.trim();
    if (!const PinService().isValidPinFormat(pin)) {
      setState(() {
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _error = 'PIN harus 4-6 angka.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final check = await widget.onVerify(pin);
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
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = false;
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _error = _messageFor(check);
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _autoSubmitted = false;
        _pinStatus = PinDotFieldStatus.error;
        _error = error is StaffPinDataException
            ? error.message
            : 'PIN tidak dapat diperiksa. Coba lagi.';
      });
    }
  }

  String _messageFor(StaffPinCheck check) {
    if (check.isLocked) {
      final until = check.lockedUntil;
      if (until == null) {
        return 'PIN petugas ini masih terkunci. Coba lagi beberapa saat.';
      }
      final local = until.toLocal();
      final hour = local.hour.toString().padLeft(2, '0');
      final minute = local.minute.toString().padLeft(2, '0');
      return 'PIN terkunci sampai $hour:$minute. Coba lagi setelah itu.';
    }
    if (check.outcome == StaffPinOutcome.notConfigured) {
      return 'PIN petugas ini belum diatur. Atur dulu di pengaturan petugas.';
    }
    return 'PIN salah. Percobaan gagal: ${check.failedAttempts}.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('PIN ${widget.staffName}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Masukkan PIN 4-6 angka untuk menyetujui tindakan ini.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PinDotField(
                controller: _pin,
                status: _pinStatus,
                enabled: !_busy,
                autofocus: true,
                onChanged: _onPinChanged,
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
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
                  kVerifyPinText,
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
          onPressed: _busy ? null : _submit,
          child: const Text('Setujui'),
        ),
      ],
    );
  }
}
