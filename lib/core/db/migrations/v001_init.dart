/// Migrasi skema v001: membuat seluruh skema v2 dari nol.
///
/// Sumber utama tetap `docs/schema_v2.sql`. Daftar statement di bawah dirakit
/// dari `tables/{master,ledger,docs}.dart`; tes membandingkan keduanya agar
/// tidak pernah menyimpang.
library;

import '../tables/docs.dart';
import '../tables/ledger.dart';
import '../tables/master.dart';

/// Versi skema setelah v001 diterapkan di `PRAGMA user_version`.
const int v001Version = 1;

/// Seluruh statement v001, berurutan sesuai `docs/schema_v2.sql`.
const List<String> v001Statements = [
  ...masterStatements,
  ...ledgerStatements,
  ...docsStatements,
];
