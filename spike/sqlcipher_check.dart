// Spike Bagian 1 (langkah 1b + 1c) untuk posarus.
//
// Tujuan: membuktikan bahwa library yang dipakai BENAR-BENAR SQLCipher, lalu
// menguji pola yang akan dipakai Bagian 3-6:
//   * raw hex key 32 byte lewat `PRAGMA key = "x'...'"` (bukan passphrase)
//   * urutan PRAGMA: key -> foreign_keys -> journal_mode = WAL
//   * file benar-benar terenkripsi (header bukan "SQLite format 3\0")
//   * tanpa kunci / kunci salah -> SQLITE_NOTADB (26)
//   * foreign_keys = ON benar-benar menolak anak tanpa induk
//   * snapshot `VACUUM INTO ?` (keputusan 1e) dan cadangan `sqlcipher_export()`:
//     header terenkripsi, isi + user_version sama, trigger append-only ikut
//   * `PRAGMA rekey` saat WAL aktif: kunci lama ditolak, kunci baru terbuka
//   * [INFO] menyalin file DB mentah saat WAL aktif (buktikan data bisa hilang)
//
// File ini PURE DART (tanpa `package:flutter` / `path_provider`) supaya bisa
// dijalankan dengan `dart run spike/sqlcipher_check.dart` di Windows tanpa
// runner. Untuk Android dipakai `spike/android_main.dart`, yang memanggil
// `runSqlCipherSpike(baseDir: ...)` lalu menampilkan log di layar.
//
// Exit 0 = semua gate lolos. Exit non-nol = gagal. TIDAK ADA fallback diam-diam
// ke SQLite biasa: bila `PRAGMA cipher_version` kosong, spike berhenti.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

/// Kode keluar spike, supaya kegagalan tidak bisa disamarkan oleh exit 0.
abstract final class ExitCodes {
  static const int ok = 0;
  static const int notSqlCipher = 10;
  static const int keyRejected = 11;
  static const int notEncrypted = 12;
  static const int openedWithoutKey = 13;
  static const int readFailed = 14;
  static const int walFailed = 15;
  static const int rekeyFailed = 16;
  static const int snapshotFailed = 17;
  static const int exportFailed = 18;
  static const int foreignKeyFailed = 19;
  static const int unexpected = 99;
}

/// Hasil satu kali menjalankan spike.
///
/// Dipakai apa adanya oleh CLI (`main`) maupun oleh `spike/android_main.dart`.
final class SpikeResult {
  const SpikeResult({required this.exitCode, required this.logs});

  /// `ExitCodes.ok` (0) bila semua gate lolos.
  final int exitCode;

  /// Seluruh baris log, sudah berisi penanda `[PASS]` / `[FAIL]` / `[INFO]`.
  final List<String> logs;

  bool get ok => exitCode == ExitCodes.ok;

  String get summary => ok
      ? 'LULUS: SQLCipher aktif, semua gate lolos.'
      : 'GAGAL (kode $exitCode). Jangan lanjut sebelum ini diperbaiki.';
}

/// Header file database SQLite yang tidak terenkripsi.
const String _plainHeader = 'SQLite format 3\u0000';

/// Awal nama direktori kerja sementara.
const String _tempPrefix = 'posarus_spike_';

/// Dilempar oleh [_Recorder.fail]; ditangkap di [runSqlCipherSpike] supaya
/// fungsi ini tidak pernah memanggil `exit()` sendiri (aman dipakai di UI).
final class _SpikeAbort implements Exception {
  const _SpikeAbort(this.code);

  final int code;
}

/// Pengumpul log + penghitung gate.
final class _Recorder {
  final List<String> lines = <String>[];
  int passes = 0;

  void line(String message) => lines.add(message);

  void blank() => lines.add('');

  void info(String message) => lines.add('[INFO] $message');

  void pass(String message) {
    passes++;
    lines.add('[PASS] $message');
  }

  /// Mencatat kegagalan lalu menghentikan seluruh gate.
  Never fail(int code, String message) {
    lines.add('[FAIL] $message');
    lines.add('GAGAL dengan kode $code. Spike berhenti (tanpa fallback).');
    throw _SpikeAbort(code);
  }
}

/// Menjalankan seluruh gate spike dan mengembalikan log + kode keluar.
///
/// [baseDir] opsional: direktori induk untuk file uji (dipakai Android lewat
/// `getTemporaryDirectory()`). Bila null dipakai direktori temp sistem.
/// Sub-direktori kerja selalu dibuat baru dan dihapus lagi di akhir.
Future<SpikeResult> runSqlCipherSpike({Directory? baseDir}) async {
  final rec = _Recorder();
  rec.line('=== posarus / Spike Bagian 1: cek SQLCipher ===');
  rec.line('dart: ${Platform.version}');
  rec.line(
    'os: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
  );
  rec.blank();

  Directory? workDir;
  var code = ExitCodes.ok;
  try {
    workDir = _prepareWorkDir(baseDir);
    final sep = Platform.pathSeparator;
    final dbPath = '${workDir.path}${sep}spike.db';
    final vacuumPath = '${workDir.path}${sep}spike_vacuum.db';
    final exportPath = '${workDir.path}${sep}spike_export.db';
    final rawCopyPath = '${workDir.path}${sep}spike_rawcopy.db';

    _runGates(rec, dbPath, vacuumPath, exportPath, rawCopyPath);

    rec.blank();
    rec.line('HASIL: SQLCipher aktif dan pola Bagian 3 terbukti jalan.');
  } on _SpikeAbort catch (abort) {
    code = abort.code;
  } on SqliteException catch (e) {
    rec.line('[FAIL] SqliteException tak terduga: $e');
    code = ExitCodes.unexpected;
  } catch (e) {
    rec.line('[FAIL] Error tak terduga: $e');
    code = ExitCodes.unexpected;
  } finally {
    if (workDir != null) {
      rec.blank();
      rec.line('Direktori kerja: ${workDir.path}');
      try {
        workDir.deleteSync(recursive: true);
        rec.line('(dibersihkan)');
      } catch (e) {
        rec.line('(gagal membersihkan: $e)');
      }
    }
  }

  return SpikeResult(exitCode: code, logs: rec.lines);
}

Future<void> main() async {
  final result = await runSqlCipherSpike();
  for (final line in result.logs) {
    stdout.writeln(line);
  }
  stdout.writeln('');
  stdout.writeln(result.summary);
  await stdout.flush();
  exit(result.exitCode);
}

Directory _prepareWorkDir(Directory? baseDir) {
  if (baseDir == null) {
    return Directory.systemTemp.createTempSync(_tempPrefix);
  }
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final dir = Directory(
    '${baseDir.path}${Platform.pathSeparator}$_tempPrefix$stamp',
  );
  dir.createSync(recursive: true);
  return dir;
}

/// Isi data uji yang dipakai semua pemeriksaan snapshot.
const int _expectedParents = 2;
const int _expectedChildren = 3;
const int _expectedUserVersion = 7;

void _runGates(
  _Recorder rec,
  String dbPath,
  String vacuumPath,
  String exportPath,
  String rawCopyPath,
) {
  // --------------------------------------------------------------- gate 0
  final version = sqlite3.version;
  rec.pass(
    'libsqlite3: ${version.libVersion} (source: ${version.sourceId}, '
    'number: ${version.versionNumber})',
  );

  // --------------------------------------------------------------- gate 1
  // Pagar anti-fallback: tanpa SQLCipher, seluruh spike berhenti di sini.
  final cipherVersion = _cipherVersion();
  if (cipherVersion.isEmpty) {
    rec.fail(
      ExitCodes.notSqlCipher,
      'PRAGMA cipher_version KOSONG -> binary yang dipakai adalah SQLite '
      'biasa, bukan SQLCipher. Berhenti; tidak ada fallback.',
    );
  }
  rec.pass(
    'PRAGMA cipher_version = "$cipherVersion" (build SQLCipher terdeteksi)',
  );

  // --------------------------------------------------------------- gate 2
  final key1 = _randomHexKey();
  final key2 = _randomHexKey();
  rec.line('kunci uji (hex 32 byte, sekali pakai):');
  rec.line('  key1 = $key1');
  rec.line('  key2 = $key2');
  rec.blank();

  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      db.execute('PRAGMA foreign_keys = ON');
      _requireWal(rec, db);
      db.execute('PRAGMA user_version = $_expectedUserVersion');
      _createSchema(db);
      _seedData(db);
      rec.pass('raw hex key diterima + journal_mode = WAL pada DB terenkripsi');
      rec.pass(
        'skema uji siap: parents=$_expectedParents, children=$_expectedChildren, '
        'trigger append-only=2',
      );
    } finally {
      db.close();
    }
  }

  // --------------------------------------------------------------- gate 3
  final rawBytes = File(dbPath).readAsBytesSync();
  if (rawBytes.length < 16) {
    rec.fail(
      ExitCodes.notEncrypted,
      'file DB hanya ${rawBytes.length} byte, tidak masuk akal.',
    );
  }
  if (String.fromCharCodes(rawBytes.sublist(0, 16)) == _plainHeader) {
    rec.fail(
      ExitCodes.notEncrypted,
      '16 byte pertama file = header SQLite polos ("SQLite format 3") -> '
      'isi DB TIDAK terenkripsi meski PRAGMA key diterima.',
    );
  }
  rec.pass(
    'header file bukan SQLite polos (16 byte pertama = ciphertext/salt), '
    'ukuran ${rawBytes.length} byte',
  );

  // --------------------------------------------------------------- gate 4
  _expectNotADb(rec, dbPath, null, 'tanpa kunci');
  _expectNotADb(rec, dbPath, _randomHexKey(), 'dengan kunci salah');

  // --------------------------------------------------------------- gate 5
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      db.execute('PRAGMA foreign_keys = ON');
      final fk = _pragmaInt(db, 'foreign_keys');
      if (fk != 1) {
        rec.fail(
          ExitCodes.foreignKeyFailed,
          'PRAGMA foreign_keys = ON tidak berlaku (terbaca $fk).',
        );
      }
      _expectForeignKeyRejection(rec, db, 'INSERT children tanpa induk');
    } finally {
      db.close();
    }
  }

  // --------------------------------------------------------------- gate 6
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      db.execute('PRAGMA foreign_keys = ON');
      final parents = _countRows(db, 'parents');
      final children = _countRows(db, 'children');
      if (parents != _expectedParents || children != _expectedChildren) {
        rec.fail(
          ExitCodes.readFailed,
          'data tidak utuh setelah dibuka dengan kunci benar: '
          'parents=$parents, children=$children.',
        );
      }
      final result = '${db.select('PRAGMA integrity_check').first.columnAt(0)}';
      if (result != 'ok') {
        rec.fail(ExitCodes.readFailed, 'integrity_check = "$result"');
      }
      rec.pass(
        'kunci benar -> parents=$parents, children=$children, '
        'integrity_check = ok',
      );
    } finally {
      db.close();
    }
  }

  // ---------------------------------- gate 7: VACUUM INTO (keputusan 1e)
  _deleteIfExists(vacuumPath);
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('VACUUM INTO ?', [vacuumPath]);
    } finally {
      db.close();
    }
  }
  rec.pass('VACUUM INTO ? selesai (${File(vacuumPath).lengthSync()} byte)');
  _verifySnapshot(
    rec,
    label: 'VACUUM INTO',
    path: vacuumPath,
    key: key1,
    failCode: ExitCodes.snapshotFailed,
  );

  // ------------------------- gate 8: sqlcipher_export (cadangan keputusan 1e)
  _deleteIfExists(exportPath);
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('ATTACH DATABASE \'$exportPath\' AS snap KEY "x\'$key1\'"');
      try {
        db.execute("SELECT sqlcipher_export('snap')");
        final direct = _userVersionOf(db, 'snap');
        rec.info(
          'sqlcipher_export(): user_version pada DB tujuan langsung sesudah '
          'ekspor = $direct (diharapkan 0; perilaku 7 -> 0)',
        );
        db.execute('PRAGMA snap.user_version = $_expectedUserVersion');
        final copied = _userVersionOf(db, 'snap');
        rec.pass(
          'PRAGMA snap.user_version = $_expectedUserVersion disalin manual '
          'sebelum DETACH (terbaca $copied)',
        );
      } finally {
        _detachQuietly(db, 'snap');
      }
    } finally {
      db.close();
    }
  }
  _verifySnapshot(
    rec,
    label: 'sqlcipher_export',
    path: exportPath,
    key: key1,
    failCode: ExitCodes.exportFailed,
  );

  // ---------------------------------- gate 9: rekey saat WAL masih aktif
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key1\'"');
      _requireWal(rec, db);
      rec.pass('sebelum rekey: journal_mode = WAL masih aktif');
      db.execute('PRAGMA rekey = "x\'$key2\'"');
      rec.pass(
        'PRAGMA rekey = "x\'<64 hex baru>\'" diterima tanpa error saat WAL aktif',
      );
    } finally {
      db.close();
    }
  }
  _expectNotADb(rec, dbPath, key1, 'kunci LAMA setelah rekey');
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key2\'"');
      db.execute('PRAGMA foreign_keys = ON');
      final parents = _countRows(db, 'parents');
      final children = _countRows(db, 'children');
      if (parents != _expectedParents || children != _expectedChildren) {
        rec.fail(
          ExitCodes.rekeyFailed,
          'DB dengan kunci baru tidak utuh: '
          'parents=$parents, children=$children.',
        );
      }
      final result = '${db.select('PRAGMA integrity_check').first.columnAt(0)}';
      if (result != 'ok') {
        rec.fail(
          ExitCodes.rekeyFailed,
          'integrity_check setelah rekey = "$result"',
        );
      }
      rec.pass(
        'kunci baru membuka DB (parents=$parents, children=$children) & '
        'integrity_check = ok',
      );
    } finally {
      db.close();
    }
  }

  // --------------------------- gate 10: [INFO] salin file mentah saat WAL aktif
  _probeRawCopyDuringWal(rec, dbPath, key2, rawCopyPath);

  rec.blank();
  rec.pass('semua gate lolos (${rec.passes} pemeriksaan)');
}

/// Skema uji: dua tabel berelasi (untuk uji foreign_keys) + trigger append-only
/// yang harus ikut tersalin ke setiap snapshot.
void _createSchema(Database db) {
  db.execute('''
    CREATE TABLE parents (
      id   INTEGER PRIMARY KEY,
      nama TEXT NOT NULL
    )
  ''');
  db.execute('''
    CREATE TABLE children (
      id        INTEGER PRIMARY KEY,
      parent_id INTEGER NOT NULL REFERENCES parents (id),
      catatan   TEXT NOT NULL
    )
  ''');
  db.execute('''
    CREATE TRIGGER parents_no_update BEFORE UPDATE ON parents
    BEGIN
      SELECT RAISE(ABORT, 'append-only');
    END
  ''');
  db.execute('''
    CREATE TRIGGER children_no_update BEFORE UPDATE ON children
    BEGIN
      SELECT RAISE(ABORT, 'append-only');
    END
  ''');
}

void _seedData(Database db) {
  db.execute('INSERT INTO parents (id, nama) VALUES (?, ?)', [
    1,
    'gudang utama',
  ]);
  db.execute('INSERT INTO parents (id, nama) VALUES (?, ?)', [
    2,
    'gudang cabang',
  ]);
  db.execute('INSERT INTO children (parent_id, catatan) VALUES (?, ?)', [
    1,
    'movement-1',
  ]);
  db.execute('INSERT INTO children (parent_id, catatan) VALUES (?, ?)', [
    1,
    'movement-2',
  ]);
  db.execute('INSERT INTO children (parent_id, catatan) VALUES (?, ?)', [
    2,
    'movement-3',
  ]);
}

/// Memeriksa satu file snapshot secara utuh: terenkripsi, menolak kunci salah,
/// isi + user_version sama dengan DB asal, dan trigger append-only ikut aktif.
void _verifySnapshot(
  _Recorder rec, {
  required String label,
  required String path,
  required String key,
  required int failCode,
}) {
  final file = File(path);
  if (!file.existsSync()) {
    rec.fail(failCode, '$label: file snapshot tidak dibuat.');
  }
  final bytes = file.readAsBytesSync();
  if (bytes.length < 16) {
    rec.fail(failCode, '$label: file snapshot hanya ${bytes.length} byte.');
  }
  if (String.fromCharCodes(bytes.sublist(0, 16)) == _plainHeader) {
    rec.fail(
      failCode,
      '$label: 16 byte pertama = header SQLite polos -> snapshot TIDAK '
      'terenkripsi.',
    );
  }
  rec.pass('$label: header terenkripsi (${bytes.length} byte)');

  _expectNotADb(rec, path, _randomHexKey(), '$label dengan kunci salah');

  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA key = "x\'$key\'"');
    db.execute('PRAGMA foreign_keys = ON');

    final userVersion = _userVersionOf(db);
    final parents = _countRows(db, 'parents');
    final children = _countRows(db, 'children');
    if (userVersion != _expectedUserVersion ||
        parents != _expectedParents ||
        children != _expectedChildren) {
      rec.fail(
        failCode,
        '$label: isi tidak sama dengan DB asal (user_version='
        '$userVersion vs $_expectedUserVersion, parents='
        '$parents vs $_expectedParents, children='
        '$children vs $_expectedChildren).',
      );
    }
    rec.pass(
      '$label: user_version $_expectedUserVersion -> $userVersion, '
      'parents=$parents, children=$children (sama dengan DB asal)',
    );

    final triggers = _count(
      db,
      "SELECT count(*) AS n FROM sqlite_master WHERE type = 'trigger' "
      "AND name IN ('parents_no_update', 'children_no_update')",
    );
    if (triggers != 2) {
      rec.fail(
        failCode,
        '$label: trigger append-only tidak ikut tersalin '
        '($triggers dari 2 di sqlite_master).',
      );
    }
    rec.pass('$label: 2 trigger append-only ada di sqlite_master');

    _expectUpdateRejected(rec, db, label, failCode);
  } finally {
    db.close();
  }
}

/// [INFO] saja: menyalin file `.db` mentah (tanpa `-wal`/`-shm`) saat WAL aktif
/// dan belum checkpoint. Membuktikan kenapa backup tidak boleh salin file mentah.
void _probeRawCopyDuringWal(
  _Recorder rec,
  String dbPath,
  String key,
  String rawCopyPath,
) {
  rec.blank();
  rec.line('--- [INFO] salin file mentah saat WAL aktif (bukan PASS/FAIL) ---');

  var sourceCount = 0;
  int? copiedCount;
  _deleteIfExists(rawCopyPath);
  {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA key = "x\'$key\'"');
      db.execute('PRAGMA foreign_keys = ON');
      _requireWal(rec, db);
      db.execute('INSERT INTO children (parent_id, catatan) VALUES (?, ?)', [
        1,
        'baris-belum-checkpoint',
      ]);
      sourceCount = _countRows(db, 'children');
      final wal = File('$dbPath-wal');
      final walSize = wal.existsSync() ? wal.lengthSync() : 0;
      rec.info(
        'DB asal: children = $sourceCount (baris terakhir belum '
        'di-checkpoint), -wal ada? ${wal.existsSync()} ($walSize byte)',
      );
      File(dbPath).copySync(rawCopyPath);
      rec.info(
        'salinan mentah dibuat: ${File(rawCopyPath).lengthSync()} byte '
        '(hanya file .db, tanpa -wal/-shm)',
      );
    } finally {
      db.close();
    }
  }

  final copy = sqlite3.open(rawCopyPath);
  try {
    copy.execute('PRAGMA key = "x\'$key\'"');
    copiedCount = _countRows(copy, 'children');
  } catch (e) {
    rec.info('salinan mentah TIDAK bisa dibuka: $e');
  } finally {
    copy.close();
  }

  final copied = copiedCount;
  if (copied == null) return;
  rec.info(
    'salinan mentah dibuka dengan kunci sama: children = $copied '
    '(DB asal = $sourceCount)',
  );
  final lost = sourceCount - copied;
  if (lost > 0) {
    rec.info(
      '=> $lost baris terbaru HILANG. Backup TIDAK boleh menyalin file mentah '
      'saat WAL aktif; pakai VACUUM INTO.',
    );
  } else {
    rec.info(
      '=> semua baris ikut terbawa pada run ini (SQLite sempat checkpoint '
      'otomatis). Hasil bergantung checkpoint, jadi tetap tidak boleh '
      'diandalkan.',
    );
  }
}

String _cipherVersion() {
  final db = sqlite3.openInMemory();
  try {
    final rows = db.select('PRAGMA cipher_version');
    if (rows.isEmpty) return '';
    final value = rows.first.columnAt(0);
    return value == null ? '' : '$value'.trim();
  } finally {
    db.close();
  }
}

void _requireWal(_Recorder rec, Database db) {
  final rows = db.select('PRAGMA journal_mode = WAL');
  final mode = rows.isEmpty ? '' : '${rows.first.columnAt(0)}';
  if (mode.toLowerCase() != 'wal') {
    rec.fail(
      ExitCodes.walFailed,
      'journal_mode = WAL gagal pada DB terenkripsi (hasil: "$mode").',
    );
  }
}

void _expectNotADb(_Recorder rec, String path, String? key, String label) {
  final db = sqlite3.open(path);
  try {
    if (key != null) {
      db.execute('PRAGMA key = "x\'$key\'"');
    }
    try {
      db.select('SELECT count(*) FROM sqlite_master');
    } on SqliteException catch (e) {
      if (e.resultCode == SqlError.SQLITE_NOTADB) {
        rec.pass('$label -> ditolak dengan SQLITE_NOTADB (26)');
        return;
      }
      rec.fail(
        ExitCodes.unexpected,
        '$label gagal dengan kode tak terduga: ${e.message}',
      );
    }
    rec.fail(
      ExitCodes.openedWithoutKey,
      '$label -> DB TERBUKA tanpa kunci yang benar. Enkripsi tidak aktif.',
    );
  } finally {
    db.close();
  }
}

void _expectForeignKeyRejection(_Recorder rec, Database db, String label) {
  try {
    db.execute('INSERT INTO children (parent_id, catatan) VALUES (?, ?)', [
      999999,
      'tanpa induk',
    ]);
  } on SqliteException catch (e) {
    if (e.extendedResultCode == SqlExtendedError.SQLITE_CONSTRAINT_FOREIGNKEY) {
      rec.pass('$label -> ditolak dengan SQLITE_CONSTRAINT_FOREIGNKEY (787)');
      return;
    }
    rec.fail(
      ExitCodes.foreignKeyFailed,
      '$label gagal dengan kode tak terduga: ${e.message}',
    );
  }
  rec.fail(
    ExitCodes.foreignKeyFailed,
    '$label -> INSERT DITERIMA padahal parent_id tidak ada. '
    'foreign_keys tidak aktif.',
  );
}

void _expectUpdateRejected(
  _Recorder rec,
  Database db,
  String label,
  int failCode,
) {
  try {
    db.execute("UPDATE children SET catatan = 'diubah' WHERE id = 1");
  } on SqliteException catch (e) {
    if (e.message.contains('append-only')) {
      rec.pass('$label: UPDATE ditolak trigger append-only (RAISE ABORT)');
      return;
    }
    rec.fail(
      failCode,
      '$label: UPDATE gagal tapi bukan karena trigger append-only: '
      '${e.message}',
    );
  }
  rec.fail(
    failCode,
    '$label: UPDATE DITERIMA padahal trigger append-only seharusnya menolak.',
  );
}

int _countRows(Database db, String table) =>
    _count(db, 'SELECT count(*) AS n FROM $table');

int _count(Database db, String sql) {
  final rows = db.select(sql);
  if (rows.isEmpty) return -1;
  final value = rows.first.columnAt(0);
  return value is int ? value : int.tryParse('$value') ?? -1;
}

int _pragmaInt(Database db, String name) => _count(db, 'PRAGMA $name');

int _userVersionOf(Database db, [String? schema]) {
  final prefix = schema == null ? '' : '$schema.';
  return _count(db, 'PRAGMA ${prefix}user_version');
}

void _detachQuietly(Database db, String name) {
  try {
    db.execute('DETACH DATABASE $name');
  } catch (_) {
    // DETACH bisa gagal bila perintah sebelumnya sudah membatalkan transaksi.
    // Diabaikan supaya error asli (penyebab gagal) tidak tertutup.
  }
}

void _deleteIfExists(String path) {
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('$path$suffix');
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

String _randomHexKey() {
  final rnd = Random.secure();
  final bytes = Uint8List(32);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = rnd.nextInt(256);
  }
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
