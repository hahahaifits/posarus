import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/errors.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

const String _t = fixtureTime;

void main() {
  test('rebuildTable menyalin data dan mengganti nama tabel', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);

    db.execute(
      'INSERT INTO customers (id, name, is_active, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?)',
      ['c1', 'Budi', 1, _t, _t],
    );

    rebuildTable(
      db,
      table: 'customers',
      createTableSql: '''
CREATE TABLE "customers__rebuild" (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL,
    phone      TEXT,
    address    TEXT,
    notes      TEXT,
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL
) STRICT;
''',
      copyDataSql: 'INSERT INTO "customers__rebuild" SELECT * FROM customers;',
    );

    final row = db.select('SELECT id, name FROM customers').single;
    expect(row['id'], 'c1');
    expect(row['name'], 'Budi');
    expect(foreignKeyViolations(db), isEmpty);
    expect(
      db.select('PRAGMA foreign_keys').first.columnAt(0),
      1,
      reason: 'foreign_keys harus dipulihkan ke ON.',
    );
  });

  test('rebuildTable rollback dan throw bila ada pelanggaran FK', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('CREATE TABLE parent (id TEXT PRIMARY KEY NOT NULL) STRICT;');
    db.execute(
      'CREATE TABLE child (id TEXT PRIMARY KEY NOT NULL, '
      'parent_id TEXT NOT NULL REFERENCES parent (id) ON DELETE RESTRICT) '
      'STRICT;',
    );

    // Ciptakan pelanggaran FK yang sudah ada sebelum rebuild.
    db.execute('PRAGMA foreign_keys = OFF');
    db.execute("INSERT INTO child (id, parent_id) VALUES ('c1', 'tidak-ada')");
    db.execute('PRAGMA foreign_keys = ON');

    expect(
      () => rebuildTable(
        db,
        table: 'child',
        createTableSql:
            'CREATE TABLE "child__rebuild" (id TEXT PRIMARY KEY NOT NULL, '
            'parent_id TEXT NOT NULL REFERENCES parent (id) ON DELETE RESTRICT) '
            'STRICT;',
        copyDataSql: 'INSERT INTO "child__rebuild" SELECT * FROM child;',
      ),
      throwsA(isA<ForeignKeyViolationException>()),
    );

    // Rollback: tabel asli + barisnya harus tetap ada, tabel sementara hilang.
    expect(db.select("SELECT count(*) AS n FROM child").first['n'], 1);
    expect(
      db
          .select(
            "SELECT count(*) AS n FROM sqlite_master "
            "WHERE name = 'child__rebuild'",
          )
          .first['n'],
      0,
    );
    expect(
      db.select('PRAGMA foreign_keys').first.columnAt(0),
      1,
      reason: 'foreign_keys harus dipulihkan ke ON setelah rollback.',
    );
  });
}
