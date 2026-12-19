import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/errors.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  late Directory dir;
  late String dbPath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_db_test_');
    dbPath = '${dir.path}${Platform.pathSeparator}app.db';
  });

  tearDown(() {
    deleteDbFiles(dbPath);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('openDb memakai SQLCipher: cipher_version, FK ON, WAL aktif', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    try {
      expect(readCipherVersion(db), isNotEmpty);
      expect(
        db.select('PRAGMA foreign_keys').first.columnAt(0),
        1,
        reason: 'foreign_keys harus ON.',
      );
      expect(
        '${db.select('PRAGMA journal_mode').first.columnAt(0)}'.toLowerCase(),
        'wal',
      );
    } finally {
      db.close();
    }
  });

  test('openDb menulis file terenkripsi (header bukan SQLite polos)', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    try {
      db.execute(
        'CREATE TABLE rahasia (id INTEGER PRIMARY KEY, isi TEXT NOT NULL)',
      );
      db.execute("INSERT INTO rahasia (isi) VALUES ('posarus')");
    } finally {
      db.close();
    }

    final bytes = File(dbPath).readAsBytesSync();
    expect(bytes.length, greaterThan(16));
    final header = String.fromCharCodes(bytes.sublist(0, 16));
    expect(header, isNot('SQLite format 3\u0000'));
  });

  test('openDb menolak kunci salah dengan SQLITE_NOTADB (26)', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    try {
      db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
    } finally {
      db.close();
    }

    expect(
      () => openDb(dbPath, dekHex: randomDekHex()),
      throwsA(
        isA<SqliteException>().having(
          (e) => e.resultCode,
          'resultCode',
          SqlError.SQLITE_NOTADB,
        ),
      ),
    );
  });

  test('exception kunci salah tidak membocorkan DEK atau SQL PRAGMA key', () {
    final key = randomDekHex();
    final wrongKey = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    db.close();

    Object? error;
    try {
      openDb(dbPath, dekHex: wrongKey);
    } catch (e) {
      error = e;
    }

    expect(error, isA<SqliteException>());
    final message = error.toString();
    expect(message, isNot(contains(wrongKey)));
    expect(message, isNot(contains(wrongKey.substring(0, 16))));
    expect(message.toLowerCase(), isNot(contains('pragma key')));
  });

  test('pesan SqlCipherUnavailableException mencakup kegagalan pembacaan', () {
    const error = SqlCipherUnavailableException();
    expect(
      error.toString(),
      contains('PRAGMA cipher_version kosong atau gagal dibaca'),
    );
    expect(error.toString().toLowerCase(), isNot(contains('pragma key')));
  });

  test('openDb menerima huruf besar pada hex key', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key.toUpperCase());
    try {
      expect(readCipherVersion(db), isNotEmpty);
    } finally {
      db.close();
    }
  });

  test('openDb menolak format hex key tidak valid tanpa membuka file', () {
    final invalid = <String>[
      '',
      'abc',
      'a' * 63,
      'a' * 65,
      'g' * 64,
      '${'a' * 63}"',
    ];
    for (final key in invalid) {
      expect(
        () => openDb(dbPath, dekHex: key),
        throwsA(isA<InvalidDatabaseKeyException>()),
        reason: 'Key "${key.length}" karakter seharusnya ditolak.',
      );
    }
    expect(File(dbPath).existsSync(), isFalse);
  });

  test('inTransaction commit dan rollback atomik', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    try {
      db.execute('CREATE TABLE catatan (id INTEGER PRIMARY KEY, isi TEXT)');

      db.inTransaction(() {
        db.execute("INSERT INTO catatan (isi) VALUES ('commit')");
      });
      expect(db.select('SELECT count(*) AS n FROM catatan').first['n'], 1);

      expect(
        () => db.inTransaction(() {
          db.execute("INSERT INTO catatan (isi) VALUES ('rollback')");
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(
        db.select('SELECT count(*) AS n FROM catatan').first['n'],
        1,
        reason: 'Baris di transaksi yang gagal harus di-rollback.',
      );
    } finally {
      db.close();
    }
  });

  test('inTransaction menolak transaksi bersarang', () {
    final key = randomDekHex();
    final db = openDb(dbPath, dekHex: key);
    try {
      expect(
        () => db.inTransaction(() {
          db.inTransaction(() => 1);
        }),
        throwsStateError,
      );
    } finally {
      db.close();
    }
  });
}
