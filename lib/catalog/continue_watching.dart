import 'package:flutter/foundation.dart';

import '../models/recently_watched.dart';
import '../provider/recently_watched_provider.dart';
import 'details_controller.dart';
import 'home_feed_controller.dart';
import 'media_item.dart';
import 'up_next.dart';
import 'watch_history.dart';

/// The Continue Watching row: movies part way through and each series at its
/// latest episode, newest first, narrowed to [filter].
///
/// A series shows whichever is newer: its episode in progress, or the
/// episode after one it finished ([upNext]). The store keeps a row per
/// episode, newest first, so only a series' first row counts. Movies within
/// [ResumePoint.finishedWithin] of the end are left out; the player drops
/// most of those itself.
///
/// Finished titles ([history]) sit below the ones in progress, newest
/// first, one card per series — the newest finished episode. A series
/// already here at its episode in progress or its next episode does not
/// also show the finished one before it.
///
/// The in-progress section is capped at [limit]; finished titles get
/// their own cap ([finishedLimit]) instead of sharing it. Sharing the cap
/// starved them out: finished entries were appended after the in-progress
/// ones and then cut by the same take, so with a full store they could
/// never surface — the beta118 log showed history=1 -> finished=0 on
/// 396 of 396 loads.
List<MediaItem> continueWatchingItems({
  required List<RecentMovie> movies,
  required List<RecentEpisode> episodes,
  List<UpNext> upNext = const <UpNext>[],
  List<WatchHistoryEntry> history = const <WatchHistoryEntry>[],
  HomeFilter filter = HomeFilter.all,
  int limit = 16,
  int finishedLimit = 8,
}) {
  final entries = <(DateTime, int, MediaItem)>[];
  var order = 0;
  if (filter.shows(MediaKind.movie)) {
    for (final movie in movies) {
      if (movie.id == null) continue;
      final remaining = movie.remaining ?? 0;
      if ((movie.elapsed ?? 0) > 0 &&
          remaining <= ResumePoint.finishedWithin.inSeconds) {
        continue;
      }
      entries.add((
        lastWatched(movie.dateTime, movie.updatedAtUtc),
        order++,
        MediaItem.fromRecentMovie(movie),
      ));
    }
  }
  if (filter.shows(MediaKind.series)) {
    final latest = <int, (DateTime, MediaItem)>{};
    for (final episode in episodes) {
      final seriesId = episode.seriesId;
      if (seriesId == null || latest.containsKey(seriesId)) continue;
      latest[seriesId] = (
        lastWatched(episode.dateTime, episode.updatedAtUtc),
        MediaItem.fromRecentEpisode(episode),
      );
    }
    for (final next in upNext) {
      final current = latest[next.seriesId];
      if (current == null || next.watchedAt.isAfter(current.$1)) {
        latest[next.seriesId] = (next.watchedAt, MediaItem.fromUpNext(next));
      }
    }
    for (final entry in latest.values) {
      entries.add((entry.$1, order++, entry.$2));
    }
  }
  entries.sort((a, b) {
    final byTime = b.$1.compareTo(a.$1);
    return byTime != 0 ? byTime : a.$2.compareTo(b.$2);
  });
  final inProgress = entries.map((entry) => entry.$3).toList();
  final finishedItems = <MediaItem>[];
  if (history.isNotEmpty) {
    final coveredMovies = <int>{
      for (final item in inProgress)
        if (item.kind == MediaKind.movie) item.id,
    };
    final coveredSeries = <int>{
      for (final item in inProgress)
        if (item.kind == MediaKind.series) item.id,
    };
    // Newest first, whatever order the list arrived in.
    final finished = history.toList(growable: false)
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    for (final entry in finished) {
      if (entry.kind == WatchHistoryKind.movie) {
        if (!filter.shows(MediaKind.movie) ||
            coveredMovies.contains(entry.contentId)) {
          continue;
        }
        coveredMovies.add(entry.contentId);
      } else {
        if (!filter.shows(MediaKind.series) ||
            coveredSeries.contains(entry.contentId)) {
          continue;
        }
        coveredSeries.add(entry.contentId);
      }
      finishedItems.add(MediaItem.fromWatchHistory(entry));
    }
  }
  // Beta120: the limit applies to the in-progress entries only; finished
  // entries get their own cap, so a full in-progress rail can no longer
  // cut them off before they appear.
  final result = [
    ...inProgress.take(limit),
    ...finishedItems.take(finishedLimit),
  ].toList(growable: false);
  _logRailLoad(
    movies: movies.length,
    episodes: episodes.length,
    upNext: upNext.length,
    history: history,
    filter: filter,
    inProgressCount: inProgress.length,
    result: result,
  );
  return result;
}

/// Splits a [continueWatchingItems] result into the in-progress rail and
/// the finished row. Finished entries carry [MediaItem.finishedHistory];
/// everything else is in progress. The two rows render from the same
/// list, so the split keeps the beta120 caps (16 in-progress, 8
/// finished) while putting the finished cards in their own row below —
/// beta120 appended them at the far right of the same rail (positions
/// 17–19), invisible at scroll position 0, which is what Aadil's
/// beta120 screenshots showed. His wording was finished cards *below*.
({List<MediaItem> inProgress, List<MediaItem> finished}) splitContinueWatching(
  List<MediaItem> items,
) {
  final inProgress = <MediaItem>[];
  final finished = <MediaItem>[];
  for (final item in items) {
    (item.finishedHistory == null ? inProgress : finished).add(item);
  }
  return (inProgress: inProgress, finished: finished);
}

/// Last rail-load signature logged. The line only prints when the counts
/// change, so a rebuild loop doesn't spam the log — beta118 logged the
/// same line ~2x/second (396 lines in ~200 s).
String? _lastRailLoadSignature;

/// Beta118 diagnostics, enriched in beta120: log what the rail received
/// and what it produced, so a logcat shows whether a finished entry
/// exists but is filtered out (covered title, limit) or never arrived in
/// the history list. The history entries' ids (and kinds) and the
/// pre-limit in-progress count are what decides covered-title vs limit
/// for the actual entry.
void _logRailLoad({
  required int movies,
  required int episodes,
  required int upNext,
  required List<WatchHistoryEntry> history,
  required HomeFilter filter,
  required int inProgressCount,
  required List<MediaItem> result,
}) {
  final historyIds = history
      .map((entry) => '${entry.kind.name}:${entry.contentId}')
      .join(', ');
  final finished =
      result.where((item) => item.finishedHistory != null).length;
  final signature = 'movies=$movies episodes=$episodes upNext=$upNext '
      'history=${history.length} filter=$filter '
      'inProgress=$inProgressCount historyIds=[$historyIds] '
      '-> items=${result.length} finished=$finished';
  if (signature == _lastRailLoadSignature) return;
  _lastRailLoadSignature = signature;
  debugPrint('[ContinueWatching] rail load: $signature');
}

/// When a recently watched row was last played: the local time the player
/// wrote, else the sync timestamp.
DateTime lastWatched(String? dateTime, int updatedAtUtc) =>
    DateTime.tryParse(dateTime ?? '') ??
    DateTime.fromMillisecondsSinceEpoch(updatedAtUtc, isUtc: true).toLocal();

/// When [item], a Continue Watching entry, was last played.
DateTime? lastWatchedItem(MediaItem item) {
  if (item.recentMovie case final movie?) {
    return lastWatched(movie.dateTime, movie.updatedAtUtc);
  }
  if (item.recentEpisode case final episode?) {
    return lastWatched(episode.dateTime, episode.updatedAtUtc);
  }
  if (item.finishedHistory case final finished?) return finished.watchedAt;
  return item.upNext?.watchedAt;
}

/// The recently watched keys a Continue watching removal needs.
///
/// A movie row is keyed by its own id; an episode row needs the episode, season
/// and episode number together, because the store keeps one row per episode.
@immutable
class ContinueWatchingRemoval {
  const ContinueWatchingRemoval.movie(this.movieId)
      : episodeId = null,
        seasonNumber = null,
        episodeNumber = null;

  const ContinueWatchingRemoval.episode({
    required this.episodeId,
    required this.seasonNumber,
    required this.episodeNumber,
  }) : movieId = null;

  final int? movieId;
  final int? episodeId;
  final int? seasonNumber;
  final int? episodeNumber;

  /// The removal [item] needs, or null when it did not come from the recently
  /// watched store and so carries no keys to remove it by.
  static ContinueWatchingRemoval? forItem(MediaItem item) {
    final movie = item.recentMovie;
    if (movie != null) {
      final id = movie.id;
      return id == null ? null : ContinueWatchingRemoval.movie(id);
    }
    final episode = item.recentEpisode;
    if (episode == null) return null;
    final id = episode.id;
    final seasonNumber = episode.seasonNum;
    final episodeNumber = episode.episodeNum;
    if (id == null || seasonNumber == null || episodeNumber == null) {
      return null;
    }
    return ContinueWatchingRemoval.episode(
      episodeId: id,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
  }

  /// Tombstones the row so the removal reaches the user's other devices instead
  /// of being undone by their next sync.
  Future<void> apply(RecentProvider recent) {
    final movieId = this.movieId;
    if (movieId != null) return recent.deleteMovie(movieId);
    return recent.deleteEpisode(episodeId!, episodeNumber!, seasonNumber!);
  }

  @override
  bool operator ==(Object other) =>
      other is ContinueWatchingRemoval &&
      other.movieId == movieId &&
      other.episodeId == episodeId &&
      other.seasonNumber == seasonNumber &&
      other.episodeNumber == episodeNumber;

  @override
  int get hashCode =>
      Object.hash(movieId, episodeId, seasonNumber, episodeNumber);

  @override
  String toString() => movieId != null
      ? 'ContinueWatchingRemoval.movie($movieId)'
      : 'ContinueWatchingRemoval.episode($episodeId, '
          'S$seasonNumber E$episodeNumber)';
}

/// Takes [item] off Continue Watching and returns what puts it back.
///
/// A movie loses its row; a series loses every episode row it has and its
/// next episode, so an older episode doesn't surface in its place. Rows are
/// tombstoned, so the removal reaches the viewer's other devices. Undo
/// brings them back as they were, newer than the tombstones so it wins on
/// the next sync too, and in the same place in the row.
Future<Future<void> Function()> removeFromContinueWatching(
  RecentProvider recent,
  MediaItem item,
) async {
  // A finished title has no recently watched row to tombstone: forgetting
  // its history entry takes it off the row. Undo puts it back on top.
  if (item.finishedHistory case final entry?) {
    final removed = await recent.removeHistory(entry);
    return () async {
      if (removed) await recent.recordHistory(entry);
    };
  }
  if (item.kind == MediaKind.movie) {
    final rows = recent.movies
        .where((movie) => movie.id == item.id)
        .toList(growable: false);
    for (final row in rows) {
      await recent.deleteMovie(row.id!);
    }
    return () async {
      for (final row in rows) {
        await recent.addMovie(_restoredMovie(row));
      }
    };
  }
  final rows = recent.episodes
      .where(
        (episode) =>
            episode.seriesId == item.id &&
            episode.id != null &&
            episode.episodeNum != null &&
            episode.seasonNum != null,
      )
      .toList(growable: false);
  final next =
      recent.upNext.where((entry) => entry.seriesId == item.id).firstOrNull;
  for (final row in rows) {
    await recent.deleteEpisode(row.id!, row.episodeNum!, row.seasonNum!);
  }
  if (next != null) await recent.clearUpNext(item.id);
  return () async {
    for (final row in rows) {
      await recent.addEpisode(_restoredEpisode(row));
    }
    if (next != null) await recent.recordUpNext(next);
  };
}

// Undoing a removal must restore the row as it was, sticky provider
// included — otherwise undo would silently drop the cross-device sticky
// the row carried before it was removed.
RecentMovie _restoredMovie(RecentMovie row) => RecentMovie(
      backdropPath: row.backdropPath,
      dateTime: row.dateTime,
      elapsed: row.elapsed,
      id: row.id,
      posterPath: row.posterPath,
      releaseYear: row.releaseYear,
      remaining: row.remaining,
      title: row.title,
      providerCode: row.providerCode,
    );

RecentEpisode _restoredEpisode(RecentEpisode row) => RecentEpisode(
      dateTime: row.dateTime,
      elapsed: row.elapsed,
      episodeName: row.episodeName,
      episodeNum: row.episodeNum,
      id: row.id,
      posterPath: row.posterPath,
      remaining: row.remaining,
      seasonNum: row.seasonNum,
      seriesName: row.seriesName,
      seriesId: row.seriesId,
      backdropPath: row.backdropPath,
      providerCode: row.providerCode,
    );
