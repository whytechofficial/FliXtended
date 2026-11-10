import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A title the viewer finished: past 85% (the streaming rule) or played to
/// the end of a download. Finishing deletes the recently watched row, which
/// on its own leaves no trace at all; this keeps the finished title visible
/// in Watch history and at the foot of Continue Watching.
class WatchHistoryEntry {
  const WatchHistoryEntry({
    required this.contentId,
    required this.kind,
    required this.title,
    required this.watchedAt,
    this.episodeName,
    this.seasonNumber,
    this.episodeNumber,
    this.posterPath,
    this.backdropPath,
  });

  const WatchHistoryEntry.movie({
    required int contentId,
    required String title,
    required DateTime watchedAt,
    String? posterPath,
    String? backdropPath,
  }) : this(
          contentId: contentId,
          kind: WatchHistoryKind.movie,
          title: title,
          watchedAt: watchedAt,
          posterPath: posterPath,
          backdropPath: backdropPath,
        );

  const WatchHistoryEntry.episode({
    required int contentId,
    required String title,
    required DateTime watchedAt,
    String? episodeName,
    int? seasonNumber,
    int? episodeNumber,
    String? posterPath,
    String? backdropPath,
  }) : this(
          contentId: contentId,
          kind: WatchHistoryKind.series,
          title: title,
          watchedAt: watchedAt,
          episodeName: episodeName,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          posterPath: posterPath,
          backdropPath: backdropPath,
        );

  /// The TMDB id of the movie, or of the series for an episode.
  final int contentId;
  final WatchHistoryKind kind;

  /// The movie title, or the series name for an episode.
  final String title;
  final String? episodeName;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? posterPath;
  final String? backdropPath;

  /// When the title was finished.
  final DateTime watchedAt;

  /// "S2:E6" for an episode; null for a movie.
  String? get label {
    final season = seasonNumber;
    final episode = episodeNumber;
    if (kind != WatchHistoryKind.series || season == null || episode == null) {
      return null;
    }
    return 'S$season:E$episode';
  }

  /// Re-watching a title replaces its entry, so one key per finished title.
  String get key => switch (kind) {
        WatchHistoryKind.movie => 'movie:$contentId',
        WatchHistoryKind.series =>
          'series:$contentId:S$seasonNumber:E$episodeNumber',
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'contentId': contentId,
        'kind': kind.name,
        'title': title,
        'episodeName': episodeName,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'posterPath': posterPath,
        'backdropPath': backdropPath,
        'watchedAt': watchedAt.toIso8601String(),
      };

  static WatchHistoryEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final contentId = json['contentId'];
    final kind = switch (json['kind']) {
      'movie' => WatchHistoryKind.movie,
      'series' => WatchHistoryKind.series,
      _ => null,
    };
    final watchedAt = DateTime.tryParse('${json['watchedAt']}');
    if (contentId is! int || kind == null || watchedAt == null) return null;
    return WatchHistoryEntry(
      contentId: contentId,
      kind: kind,
      title: json['title'] as String? ?? '',
      episodeName: json['episodeName'] as String?,
      seasonNumber: json['seasonNumber'] as int?,
      episodeNumber: json['episodeNumber'] as int?,
      posterPath: json['posterPath'] as String?,
      backdropPath: json['backdropPath'] as String?,
      watchedAt: watchedAt,
    );
  }
}

enum WatchHistoryKind { movie, series }

/// Where [WatchHistoryEntry]s are kept between launches: on this device
/// only, newest first.
class WatchHistoryStore {
  WatchHistoryStore(this._preferences);

  static const key = 'watch_history.v1';

  final SharedPreferences _preferences;

  List<WatchHistoryEntry> load() {
    final raw = _preferences.getString(key);
    if (raw == null) return <WatchHistoryEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <WatchHistoryEntry>[];
      return decoded
          .map(WatchHistoryEntry.fromJson)
          .whereType<WatchHistoryEntry>()
          .toList(growable: false);
    } on FormatException {
      return <WatchHistoryEntry>[];
    }
  }

  Future<void> save(List<WatchHistoryEntry> entries) => _preferences.setString(
        key,
        jsonEncode(entries.map((entry) => entry.toJson()).toList()),
      );
}

/// The finished titles, newest first, as the store keeps them: one entry per
/// finished title, the most recent [limit], saved through a
/// [WatchHistoryStore] if there is one.
class WatchHistoryBook {
  WatchHistoryBook({this.store, this.limit = 50})
      : _entries = store?.load() ?? <WatchHistoryEntry>[];

  final WatchHistoryStore? store;
  final int limit;
  List<WatchHistoryEntry> _entries;

  List<WatchHistoryEntry> get entries =>
      List<WatchHistoryEntry>.unmodifiable(_entries);

  void reload() => _entries = store?.load() ?? _entries;

  /// Keeps [entry] as the newest finished title, replacing its earlier
  /// entry when the title was watched before, and lets the oldest go past
  /// [limit].
  Future<void> record(WatchHistoryEntry entry) async {
    _entries.removeWhere((known) => known.key == entry.key);
    _entries.insert(0, entry);
    if (_entries.length > limit) {
      _entries.removeRange(limit, _entries.length);
    }
    await store?.save(_entries);
  }

  /// Forgets [entry]'s finished title; whether there was one.
  Future<bool> remove(WatchHistoryEntry entry) async {
    final before = _entries.length;
    _entries.removeWhere((known) => known.key == entry.key);
    if (_entries.length == before) return false;
    await store?.save(_entries);
    return true;
  }
}
