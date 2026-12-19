import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/errors.dart';
import 'package:sqlite3/sqlite3.dart';

int _count(Database db, String type) =>
    db.select("SELECT count(*) AS n FROM sqlite_master WHERE type = ?", [
          type,
        ]).first['n']
        as int;

void main() {
  test('migrate menaikkan user_version 0 -> 1 dan membuat 12 tabel', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    expect(db.userVersion, 0);
    migrate(db);

    expect(db.userVersion, currentSchemaVersion);
    expect(db.userVersion, 1);
    expect(_count(db, 'table'), 12);
    expect(_count(db, 'trigger'), 13);
    expect(foreignKeyViolations(db), isEmpty);
  });

  test('migrate idempoten saat dijalankan ulang', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('PRAGMA foreign_keys = ON');

    migrate(db);
    final tablesAfterFirst = _count(db, 'table');
    final triggersAfterFirst = _count(db, 'trigger');

    migrate(db);
    migrate(db);

    expect(db.userVersion, 1);
    expect(_count(db, 'table'), tablesAfterFirst);
    expect(_count(db, 'trigger'), triggersAfterFirst);
  });

  test('migrate menolak user_version yang lebih baru (anti-downgrade)', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);

    migrate(db);
    db.userVersion = currentSchemaVersion + 1;

    expect(
      () => migrate(db),
      throwsA(
        isA<MigrationException>().having(
          (e) => e.message,
          'message',
          contains('lebih baru'),
        ),
      ),
    );
    expect(db.userVersion, currentSchemaVersion + 1);
  });
}
