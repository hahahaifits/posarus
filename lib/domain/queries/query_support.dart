/// Helper query read-only bersama: normalisasi overflow agregat SQLite.
library;

import 'package:sqlite3/sqlite3.dart';

import '../services/domain_errors.dart';

/// Menjalankan `SELECT` dan memetakan overflow integer SQLite ke domain error.
List<Row> selectQuery(
  Database db,
  String sql, [
  List<Object?> parameters = const [],
]) {
  try {
    return db.select(sql, parameters);
  } on SqliteException catch (error) {
    if (_isIntegerOverflow(error)) {
      throw const QueryOverflowException();
    }
    rethrow;
  }
}

bool _isIntegerOverflow(SqliteException error) {
  final message = error.message.toLowerCase();
  return message.contains('integer overflow');
}
