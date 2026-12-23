/// Entry point bawaan Flutter untuk aplikasi `O&A` (Pemilik/Admin).
///
/// Kode aplikasi tinggal di `main_owner.dart`; berkas ini hanya menjaga
/// `flutter run`/`flutter build` tanpa `-t` tetap membangun aplikasi Pemilik.
/// Aplikasi Kasir/Gudang dibangun dengan `-t lib/main_cw.dart`.
library;

import 'package:flutter/widgets.dart';

import 'main_owner.dart';

export 'main_owner.dart';

void main() {
  runApp(const PosarusApp());
}
