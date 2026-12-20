/// Animasi gembok pada layar masuk.
///
/// Empat tahap: diam (`idle`), guncangan saat verifikasi (`loading`), gembok
/// terbuka lalu memudar (`success`), dan getar merah sekali (`failure`).
library;

import 'package:material_ui/material_ui.dart';

/// Tahap animasi gembok login.
enum LockLoginState { idle, loading, success, failure }

/// Gembok animasi di atas form kata sandi.
///
/// [child] adalah form kata sandi. Saat [state] `success`, form memudar dan
/// mengecil, gembok bergeser ke tengah, lalu memudar sambil memanggil
/// [onSuccessAnimationComplete] satu kali.
class AnimatedLockLoginTransition extends StatefulWidget {
  const AnimatedLockLoginTransition({
    super.key,
    required this.state,
    required this.child,
    this.onSuccessAnimationComplete,
  });

  /// Tahap animasi saat ini.
  final LockLoginState state;

  /// Form kata sandi yang ikut memudar saat sukses.
  final Widget child;

  /// Dipanggil setelah gembok sukses selesai memudar (tepat satu kali).
  final VoidCallback? onSuccessAnimationComplete;

  @override
  State<AnimatedLockLoginTransition> createState() =>
      _AnimatedLockLoginTransitionState();
}

class _AnimatedLockLoginTransitionState
    extends State<AnimatedLockLoginTransition>
    with TickerProviderStateMixin {
  /// Satu ayunan guncangan (kiri lalu kanan) memakai 120 ms.
  static const Duration _shakeSwing = Duration(milliseconds: 120);

  /// Durasi form memudar/mengecil dan gembok bergeser ke tengah.
  static const Duration _successFormDuration = Duration(milliseconds: 280);

  /// Jeda agar status terbuka terbaca sebelum gembok memudar.
  static const Duration _successPause = Duration(milliseconds: 250);

  /// Durasi gembok memudar.
  static const Duration _successFadeDuration = Duration(milliseconds: 250);

  /// Durasi getar merah sekali saat gagal.
  static const Duration _failureDuration = Duration(milliseconds: 280);

  /// Rentang guncangan horizontal saat verifikasi.
  static const double _shakeAmplitude = 7;

  /// Rentang getar horizontal saat gagal.
  static const double _failureAmplitude = 8;

  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: _shakeSwing * 2,
  );

  late final Animation<double> _shakeOffset = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(begin: 0, end: -_shakeAmplitude),
      weight: 1,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: -_shakeAmplitude, end: _shakeAmplitude),
      weight: 2,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: _shakeAmplitude, end: 0),
      weight: 1,
    ),
  ]).animate(CurvedAnimation(parent: _shake, curve: Curves.easeInOut));

  late final AnimationController _failure = AnimationController(
    vsync: this,
    duration: _failureDuration,
  );

  late final Animation<double> _failureOffset = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(begin: 0, end: -_failureAmplitude),
      weight: 1,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: -_failureAmplitude, end: _failureAmplitude),
      weight: 1,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: _failureAmplitude, end: 0),
      weight: 1,
    ),
  ]).animate(CurvedAnimation(parent: _failure, curve: Curves.easeOut));

  late final AnimationController _success = AnimationController(
    vsync: this,
    duration: _successFormDuration + _successPause + _successFadeDuration,
  );

  /// Opacity gembok: penuh sampai jeda selesai, lalu memudar ke 0.
  late final Animation<double> _successIconOpacity = TweenSequence<double>([
    TweenSequenceItem(
      tween: ConstantTween<double>(1),
      weight: _successFormDuration.inMilliseconds.toDouble(),
    ),
    TweenSequenceItem(
      tween: ConstantTween<double>(1),
      weight: _successPause.inMilliseconds.toDouble(),
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: 1, end: 0),
      weight: _successFadeDuration.inMilliseconds.toDouble(),
    ),
  ]).animate(_success);

  @override
  void initState() {
    super.initState();
    _success.addStatusListener(_onSuccessStatus);
    _applyState(widget.state);
  }

  @override
  void didUpdateWidget(AnimatedLockLoginTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _applyState(widget.state);
    }
  }

  void _applyState(LockLoginState state) {
    switch (state) {
      case LockLoginState.idle:
        _shake.stop();
        _failure.value = 0;
        _success.value = 0;
      case LockLoginState.loading:
        _failure.value = 0;
        _success.value = 0;
        _shake.repeat();
      case LockLoginState.success:
        _shake.stop();
        _failure.value = 0;
        _success.forward(from: 0);
      case LockLoginState.failure:
        _shake.stop();
        _success.value = 0;
        _failure.forward(from: 0);
    }
  }

  void _onSuccessStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) {
      return;
    }
    if (widget.state == LockLoginState.success) {
      widget.onSuccessAnimationComplete?.call();
    }
  }

  @override
  void dispose() {
    _success
      ..removeStatusListener(_onSuccessStatus)
      ..dispose();
    _failure.dispose();
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final success = widget.state == LockLoginState.success;
    final failure = widget.state == LockLoginState.failure;
    final busy = widget.state == LockLoginState.loading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedContainer(
          duration: _successFormDuration,
          curve: Curves.easeInOut,
          height: success ? 196 : 72,
          child: AnimatedAlign(
            duration: _successFormDuration,
            curve: Curves.easeInOut,
            alignment: success ? Alignment.center : Alignment.bottomCenter,
            child: AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[
                _shake,
                _failure,
                _success,
              ]),
              builder: (context, child) {
                final offset = success
                    ? 0.0
                    : busy
                    ? _shakeOffset.value
                    : failure
                    ? _failureOffset.value
                    : 0.0;
                final color = failure && !success
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary;
                return Opacity(
                  key: const Key('animated-lock-opacity'),
                  opacity: success ? _successIconOpacity.value : 1,
                  child: Transform.translate(
                    key: const Key('animated-lock-shake'),
                    offset: Offset(offset, 0),
                    child: Icon(
                      key: const Key('animated-lock-icon'),
                      success ? Icons.lock_open_rounded : Icons.lock_rounded,
                      size: 56,
                      color: color,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        AnimatedScale(
          duration: _successFormDuration,
          curve: Curves.easeInOut,
          scale: success ? 0.85 : 1,
          child: AnimatedOpacity(
            key: const Key('animated-lock-form'),
            duration: _successFormDuration,
            curve: Curves.easeInOut,
            opacity: success ? 0 : 1,
            child: IgnorePointer(
              ignoring: busy || success,
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}
