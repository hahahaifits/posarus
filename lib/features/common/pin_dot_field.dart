/// Isian PIN berbentuk deretan titik, tanpa kotak `TextField` dan tanpa ikon
/// mata.
///
/// Angka diketik lewat `TextField` transparan yang menutupi area titik, jadi
/// pengguna tetap bisa memakai keyboard angka. Titik terisi satu per satu
/// mengikuti jumlah digit; status [error] memberi getar horizontal singkat lalu
/// mengosongkan titik, dan status [success] menampilkan centang hijau.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Warna centang saat PIN terverifikasi.
const Color kPinSuccessColor = Color(0xFF2E7D32);

/// Status visual [PinDotField] yang dikendalikan pemanggil.
enum PinDotFieldStatus {
  /// Menunggu input.
  idle,

  /// PIN salah: titik merah + getar singkat, lalu dikosongkan.
  error,

  /// PIN benar: centang hijau sampai pemanggil melanjutkan tahap berikutnya.
  success,
}

/// Deretan titik PIN 4-6 digit.
///
/// Pemanggil memegang [controller] dan [status], sehingga dialog/layar bisa
/// menampilkan centang lalu menutup diri setelah jeda singkat.
class PinDotField extends StatefulWidget {
  const PinDotField({
    super.key,
    required this.controller,
    this.fieldKey,
    this.focusNode,
    this.status = PinDotFieldStatus.idle,
    this.minLength = 4,
    this.maxLength = 6,
    this.enabled = true,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  /// Pengendali digit PIN.
  final TextEditingController controller;

  /// Key untuk `TextField` transparan di dalam.
  final Key? fieldKey;

  /// Focus node opsional (mis. untuk `unfocus()` sebelum pindah layar).
  final FocusNode? focusNode;

  /// Status visual dari pemanggil.
  final PinDotFieldStatus status;

  /// Jumlah titik minimum yang selalu tampil.
  final int minLength;

  /// Jumlah digit maksimum.
  final int maxLength;

  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PinDotField> createState() => _PinDotFieldState();
}

class _PinDotFieldState extends State<PinDotField>
    with SingleTickerProviderStateMixin {
  static const Duration _shakeDuration = Duration(milliseconds: 360);

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: _shakeDuration,
  );
  FocusNode? _fallbackFocusNode;
  PinDotFieldStatus _lastStatus = PinDotFieldStatus.idle;
  bool _errorVisible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
    _shake.addStatusListener(_onShakeStatus);
    if (widget.status != PinDotFieldStatus.idle) {
      _lastStatus = widget.status;
      _errorVisible = widget.status == PinDotFieldStatus.error;
      if (_errorVisible) {
        _shake.forward(from: 0);
      }
    }
  }

  @override
  void didUpdateWidget(covariant PinDotField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
    if (widget.status != _lastStatus) {
      _lastStatus = widget.status;
      switch (widget.status) {
        case PinDotFieldStatus.error:
          if (!_shake.isAnimating) {
            setState(() => _errorVisible = true);
            _shake.forward(from: 0);
          }
        case PinDotFieldStatus.success:
          setState(() => _errorVisible = false);
        case PinDotFieldStatus.idle:
          if (_errorVisible) {
            setState(() => _errorVisible = false);
          }
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    _shake.removeStatusListener(_onShakeStatus);
    _shake.dispose();
    _fallbackFocusNode?.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onShakeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_errorVisible) {
      return;
    }
    widget.controller.clear();
    widget.onChanged?.call('');
    if (mounted) {
      setState(() => _errorVisible = false);
    }
  }

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_fallbackFocusNode ??= FocusNode());

  double get _shakeOffset {
    if (!_shake.isAnimating) {
      return 0;
    }
    final damp = 1 - _shake.value;
    return 6 * math.sin(_shake.value * math.pi * 6) * damp;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = widget.controller.text;
    final dotCount = text.length < widget.minLength
        ? widget.minLength
        : text.length;
    final success = widget.status == PinDotFieldStatus.success;
    final filledColor = _errorVisible ? scheme.error : scheme.primary;
    final emptyBorder = Border.all(
      color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
      width: 1.2,
    );
    final focusNode = _effectiveFocusNode;
    final isDesktop =
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS;

    return AnimatedBuilder(
      animation: _shake,
      builder: (context, child) =>
          Transform.translate(offset: Offset(_shakeOffset, 0), child: child),
      child: ListenableBuilder(
        listenable: focusNode,
        builder: (context, child) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: focusNode.hasFocus && isDesktop
              ? BoxDecoration(
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.5),
                  ),
                  borderRadius: BorderRadius.circular(12),
                )
              : null,
          child: child,
        ),
        child: SizedBox(
          height: 64,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(child: _buildHiddenField()),
              IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: success
                      ? const Icon(
                          Icons.check_circle_rounded,
                          key: Key('pin-dot-success'),
                          size: 44,
                          color: kPinSuccessColor,
                        )
                      : Row(
                          key: const Key('pin-dot-row'),
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var index = 0; index < dotCount; index++)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: _PinDot(
                                  filled: index < text.length,
                                  color: filledColor,
                                  emptyBorder: emptyBorder,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHiddenField() {
    final focusNode = _effectiveFocusNode;
    return TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      focusNode: focusNode,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.transparent, fontSize: 14),
      cursorColor: Colors.transparent,
      cursorWidth: 0,
      cursorHeight: 0,
      showCursor: false,
      enableInteractiveSelection: false,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: widget.maxLength,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(widget.maxLength),
      ],
      decoration: const InputDecoration(
        border: InputBorder.none,
        isCollapsed: true,
        counterText: '',
        hintText: '',
      ),
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
    );
  }
}

class _PinDot extends StatelessWidget {
  const _PinDot({
    required this.filled,
    required this.color,
    required this.emptyBorder,
  });

  final bool filled;
  final Color color;
  final BoxBorder emptyBorder;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? color : null,
        border: filled ? null : emptyBorder,
      ),
    );
  }
}
