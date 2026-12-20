/// Helper bersama: menutup keyboard saat area kosong disentuh atau tab
/// berganti, supaya papan angka tidak menutupi tombol simpan/bayar.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Menutup keyboard saat pengguna menyentuh area di luar isian.
///
/// Dipasang di sekitar `Scaffold` root tiap layar (`setup`, `auth`, `products`,
/// `pos`, `stock`, `settings`). `HitTestBehavior.translucent` membuat sentuhan
/// tetap diteruskan ke tombol/anak di bawahnya.
///
/// Di desktop, fokus tidak dicabut saat area kosong diklik karena scanner USB
/// dan keyboard fisik mengandalkan fokus yang tetap di kolom scan. Pengecualian:
/// keyboard layar sedang terbuka (mis. tablet Windows), sehingga unfocus tetap
/// berguna untuk menutupnya.
class DismissKeyboard extends StatelessWidget {
  const DismissKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isMobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: isMobile || keyboardOpen
          ? () => FocusScope.of(context).unfocus()
          : null,
      child: child,
    );
  }
}

/// Menutup keyboard setiap kali tab `DefaultTabController` berganti.
///
/// Dipakai di Stok (Ringkasan/Riwayat/Restok/Koreksi/Transfer) agar fokus
/// isian tidak terbawa ke tab lain.
class UnfocusOnTabChange extends StatefulWidget {
  const UnfocusOnTabChange({super.key, required this.child});

  final Widget child;

  @override
  State<UnfocusOnTabChange> createState() => _UnfocusOnTabChangeState();
}

class _UnfocusOnTabChangeState extends State<UnfocusOnTabChange> {
  TabController? _controller;
  int? _lastIndex;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = DefaultTabController.maybeOf(context);
    if (controller == _controller) {
      return;
    }
    _controller?.removeListener(_onTabChanged);
    _controller = controller;
    _lastIndex = controller?.index;
    _controller?.addListener(_onTabChanged);
  }

  /// `TabController` memberi notifikasi di setiap tick animasi, jadi unfocus
  /// hanya dikerjakan saat indeks tab benar-benar berubah.
  void _onTabChanged() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final index = controller.index;
    if (index == _lastIndex) {
      return;
    }
    _lastIndex = index;
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTabChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
