import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'db_migration.dart';

/// One locally persisted release-day notification reminder.
class ReleaseReminder {
  const ReleaseReminder({
    required this.tmdbId,
    required this.mediaType, // 'movie' | 'tv'
    required this.title,
    required this.releaseDate, // YYYY-MM-DD
    required this.notificationId,
  });

  final int tmdbId;
  final String mediaType;
  final String title;
  final String releaseDate;
  final int notificationId;

  String get key => '$mediaType:$tmdbId';

  Map<String, Object?> toMap() => {
        'tmdb_id': tmdbId,
        'media_type': mediaType,
        'title': title,
        'release_date': releaseDate,
        'notification_id': notificationId,
      };

  static ReleaseReminder fromMap(Map<String, Object?> map) => ReleaseReminder(
        tmdbId: (map['tmdb_id'] as num).toInt(),
        mediaType: map['media_type']?.toString() ?? 'movie',
        title: map['title']?.toString() ?? '',
        releaseDate: map['release_date']?.toString() ?? '',
        notificationId: (map['notification_id'] as num).toInt(),
      );
}

/// Local SQLite store for release reminders.
///
/// Uses `CREATE TABLE IF NOT EXISTS` and checks `PRAGMA table_info` via
/// [addColumnIfMissing] on every open/upgrade so upgrading from beta 155
/// never fails or loses existing data.
class ReleaseReminderDatabaseController {
  ReleaseReminderDatabaseController._();

  static final ReleaseReminderDatabaseController instance =
      ReleaseReminderDatabaseController._();

  static const tableName = 'release_reminders';
  static const _dbFile = 'release_reminders.db';
  static const _dbVersion = 1;

  Database? _database;

  Future<Database> get database async => _database ??= await _open();

  Future<Database> _open() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final path = '${dir.path}/$_dbFile';
    return openDatabase(
      path,
      version: _dbVersion,
      onCreate: (db, version) async => _ensureSchema(db),
      onUpgrade: (db, oldVersion, newVersion) async => _ensureSchema(db),
      onOpen: (db) async => _ensureSchema(db),
    );
  }

  Future<void> _ensureSchema(Database db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS $tableName ('
      'tmdb_id INTEGER NOT NULL, '
      'media_type TEXT NOT NULL, '
      'title TEXT NOT NULL, '
      'release_date TEXT NOT NULL, '
      'notification_id INTEGER NOT NULL, '
      'PRIMARY KEY (tmdb_id, media_type)'
      ')',
    );
    await addColumnIfMissing(
      db,
      table: tableName,
      column: 'title',
      definition: 'TEXT NOT NULL DEFAULT ""',
    );
    await addColumnIfMissing(
      db,
      table: tableName,
      column: 'release_date',
      definition: 'TEXT NOT NULL DEFAULT ""',
    );
    await addColumnIfMissing(
      db,
      table: tableName,
      column: 'notification_id',
      definition: 'INTEGER NOT NULL DEFAULT 0',
    );
  }

  Future<List<ReleaseReminder>> getAll() async {
    final db = await database;
    final rows = await db.query(tableName);
    return rows.map(ReleaseReminder.fromMap).toList(growable: false);
  }

  Future<ReleaseReminder?> getByKey(String mediaType, int tmdbId) async {
    final db = await database;
    final rows = await db.query(
      tableName,
      where: 'media_type = ? AND tmdb_id = ?',
      whereArgs: [mediaType, tmdbId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ReleaseReminder.fromMap(rows.first);
  }

  Future<void> upsert(ReleaseReminder reminder) async {
    final db = await database;
    await db.insert(
      tableName,
      reminder.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> delete(String mediaType, int tmdbId) async {
    final db = await database;
    await db.delete(
      tableName,
      where: 'media_type = ? AND tmdb_id = ?',
      whereArgs: [mediaType, tmdbId],
    );
  }
}
