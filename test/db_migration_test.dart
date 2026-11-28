import 'package:flixquest/controllers/db_migration.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression test for the 4.4.2.1 playback bug: the recently-watched
/// tables already had provider_code while their stored version was still
/// behind, so the unguarded upgrade ran `ALTER TABLE ... ADD COLUMN
/// provider_code` on every open, the database failed to open, and every
/// movie and episode failed to load. The upgrade now asks
/// PRAGMA table_info first and only adds a column that is missing; this
/// pins the decision that makes that true. The full upgrade path (a real
/// database in Aadil's exact state) is verified against SQLite in the
/// 4.4.2.2 build note, because the sandbox has no sqflite ffi driver to
/// open a real database inside flutter test.
void main() {
  group('columnIsMissing', () {
    List<Map<String, Object?>> pragmaRows(List<String> names) =>
        names.map((name) => <String, Object?>{'name': name}).toList();

    test('says a missing column must be added', () {
      expect(
        columnIsMissing(
          pragmaRows(['id', 'title', 'date_watched']),
          'provider_code',
        ),
        isTrue,
      );
    });

    test('says an existing column must be left alone', () {
      expect(
        columnIsMissing(
          pragmaRows(['id', 'title', 'provider_code', 'date_watched']),
          'provider_code',
        ),
        isFalse,
      );
    });

    test('says a column must be added to a table that has no columns yet',
        () {
      expect(columnIsMissing(pragmaRows([]), 'provider_code'), isTrue);
    });

    test('matches the column name exactly, not by prefix', () {
      expect(
        columnIsMissing(
          pragmaRows(['provider_code_old']),
          'provider_code',
        ),
        isTrue,
      );
    });
  });
}
