/// Isian kata sandi dengan ikon mata yang konsisten di seluruh aplikasi.
library;

import 'package:material_ui/material_ui.dart';

/// `TextField` kata sandi yang bisa ditampilkan/disembunyikan.
///
/// Ikon mata selalu ada di `suffixIcon`; status awalnya tersembunyi. Dipakai di
/// setup, masuk, ganti kata sandi, dan pemulihan cadangan supaya perilakunya
/// sama di semua layar.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.fieldKey,
    this.visibilityKey,
    this.labelText,
    this.helperText,
    this.hintText,
    this.enabled = true,
    this.autofocus = false,
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.obscureByDefault = true,
  });

  /// Pengendali teks.
  final TextEditingController controller;

  /// Key untuk `TextField` di dalam (agar tes bisa `enterText`).
  final Key? fieldKey;

  /// Key untuk tombol mata.
  final Key? visibilityKey;

  final String? labelText;
  final String? helperText;
  final String? hintText;
  final bool enabled;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  /// Status awal; `false` dipakai bila kolomnya kadang berisi teks biasa
  /// (mis. kunci pemulihan pada dialog pemulihan).
  final bool obscureByDefault;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  late bool _obscure = widget.obscureByDefault;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      obscureText: _obscure,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.labelText,
        helperText: widget.helperText,
        hintText: widget.hintText,
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          key: widget.visibilityKey,
          tooltip: _obscure ? 'Tampilkan kata sandi' : 'Sembunyikan kata sandi',
          onPressed: widget.enabled
              ? () => setState(() => _obscure = !_obscure)
              : null,
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
        ),
      ),
    );
  }
}
