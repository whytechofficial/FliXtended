import 'package:sqflite/sqflite.dart';

/// Adds a column to a table only when it is not already there.
///
/// A database whose stored version is behind its columns — the 4.4.2.1
/// playback bug, where the recently-watched tables already had
/// provider_code at version 2 — would otherwise fail every open with
/// "duplicate column name" and nothing could play. Checking
/// PRAGMA table_info first makes the upgrade succeed in any state:
/// a missing column is added, an existing one is left alone, and the
/// stored version still advances.
Future<void> addColumnIfMissing(
  Database db, {
  required String table,
  required String column,
  required String definition,
}) async {
  final rows = await db.rawQuery('PRAGMA table_info($table)');
  if (!columnIsMissing(rows, column)) return;
  await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
}

/// True when [column] is absent from the rows of a
/// `PRAGMA table_info` query. Kept pure so the decision is
/// unit-testable without a database.
bool columnIsMissing(
  Iterable<Map<String, Object?>> pragmaRows,
  String column,
) {
  return !pragmaRows.map((row) => row['name']).contains(column);
}
