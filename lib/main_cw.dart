/// Entry point aplikasi `C&W` (Kasir/Gudang) Posarus.
///
/// Aplikasi ini TIDAK pernah membuka DB Utama: setiap peran memakai berkas temp
/// SQLCipher sendiri (`cashier.db` atau `warehouse.db`) dengan DEK acak lokal.
/// Alur: pilih peran -> buka berkas temp -> pairing perangkat bila belum ->
/// PIN staf lokal -> beranda peran (ADR `0006` §2/§10).
library;

import 'package:flutter/widgets.dart';

import 'features/cw/cw_gate.dart';

void main() {
  runApp(const CwApp());
}
