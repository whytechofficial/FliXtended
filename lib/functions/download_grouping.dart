import '../models/offline_download.dart';

/// One show-season of completed episode downloads, shown as a single card
/// on the Downloads screen instead of one row per episode.
class EpisodeDownloadGroup {
  EpisodeDownloadGroup({
    required this.contentId,
    required this.seasonNumber,
    required List<OfflineDownload> episodes,
  })  : assert(episodes.isNotEmpty),
        episodes = List.unmodifiable(episodes);

  /// The TMDB series id shared by every episode in the group.
  final int contentId;
  final int seasonNumber;

  /// The group's episodes, sorted by episode number ascending.
  final List<OfflineDownload> episodes;

  /// Stable identity for the group, used as a widget key.
  String get key => '${contentId}_s$seasonNumber';

  /// The series name (every episode row carries it as its title).
  String get title => episodes.first.title;

  /// The series poster: the first non-empty poster in the group.
  String? get posterUrl {
    for (final episode in episodes) {
      if (episode.posterUrl?.isNotEmpty == true) return episode.posterUrl;
    }
    return null;
  }

  int get count => episodes.length;

  int? get firstEpisodeNumber =>
      episodes.map((e) => e.episodeNumber).whereType<int>().fold<int?>(
            null,
            (min, value) => min == null || value < min ? value : min,
          );

  int? get lastEpisodeNumber =>
      episodes.map((e) => e.episodeNumber).whereType<int>().fold<int?>(
            null,
            (max, value) => max == null || value > max ? value : max,
          );

  /// The newest download in the group; groups order by this, newest first.
  DateTime get latestCreatedAt => episodes
      .map((e) => e.createdAt)
      .reduce((a, b) => a.isAfter(b) ? a : b);

  /// Total storage the group's files use on this device.
  int get totalBytes => episodes.fold<int>(
        0,
        (sum, e) =>
            sum + (e.totalBytes > 0 ? e.totalBytes : e.bytesDownloaded),
      );
}

/// One row of the Downloads list: either a single download or a group of
/// a show-season's episodes.
sealed class DownloadsListItem {
  const DownloadsListItem();

  /// Newest download the item represents; the finished section orders by
  /// this, newest first.
  DateTime get latestCreatedAt;
}

class SingleDownloadItem extends DownloadsListItem {
  const SingleDownloadItem(this.download);

  final OfflineDownload download;

  @override
  DateTime get latestCreatedAt => download.createdAt;
}

class EpisodeGroupItem extends DownloadsListItem {
  const EpisodeGroupItem(this.group);

  final EpisodeDownloadGroup group;

  @override
  DateTime get latestCreatedAt => group.latestCreatedAt;
}

/// Splits [downloads] (newest-first, as the provider sorts them) into the
/// rows the Downloads screen shows:
///
/// * Active downloads (queued, downloading, restarting) stay individual
///   rows at the top, in their existing order — they must never be hidden
///   inside a collapsed group.
/// * Completed episode downloads that carry a series id and a season are
///   grouped by (series, season): one card per show-season.
/// * Everything else (movies, episodes without a series/season identity,
///   paused, failed, removing) stays an individual row.
///
/// The finished rows (groups and singles alike) keep newest-first order
/// by their latest download date.
List<DownloadsListItem> groupDownloadsForList(
  List<OfflineDownload> downloads,
) {
  final active = <DownloadsListItem>[];
  final grouped = <String, List<OfflineDownload>>{};
  final groupOrder = <String>[];
  final finished = <DownloadsListItem>[];

  for (final download in downloads) {
    if (download.isActive) {
      active.add(SingleDownloadItem(download));
      continue;
    }
    final contentId = download.contentId;
    final season = download.seasonNumber;
    if (download.isComplete &&
        download.mediaType == 'episode' &&
        contentId != null &&
        season != null) {
      final key = '${contentId}_s$season';
      if (!grouped.containsKey(key)) {
        grouped[key] = [];
        groupOrder.add(key);
      }
      grouped[key]!.add(download);
      continue;
    }
    finished.add(SingleDownloadItem(download));
  }

  for (final key in groupOrder) {
    final episodes = grouped[key]!..sort(_byEpisodeThenCreated);
    final first = episodes.first;
    finished.add(
      EpisodeGroupItem(
        EpisodeDownloadGroup(
          contentId: first.contentId!,
          seasonNumber: first.seasonNumber!,
          episodes: episodes,
        ),
      ),
    );
  }

  finished.sort(
    (a, b) => b.latestCreatedAt.compareTo(a.latestCreatedAt),
  );
  return [...active, ...finished];
}

int _byEpisodeThenCreated(OfflineDownload a, OfflineDownload b) {
  final aEp = a.episodeNumber;
  final bEp = b.episodeNumber;
  if (aEp != null && bEp != null && aEp != bEp) return aEp.compareTo(bEp);
  if (aEp != null && bEp == null) return -1;
  if (aEp == null && bEp != null) return 1;
  return a.createdAt.compareTo(b.createdAt);
}

/// Shared speed formatter for every download row (Beta 162 Fix 8).
/// Uses binary 1024 units consistently (matches existing `_formatBytes` and
/// `offline_download_test.dart` which expects `2 * 1024 * 1024` -> `2.0 MB/s`).
/// - `< 1024` B/s  -> `B/s`
/// - `< 1 MB/s`    -> `KB/s` (1 decimal)
/// - `>= 1 MB/s`   -> `MB/s` (1 decimal)
String formatDownloadSpeed(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 B/s';
  if (bytesPerSecond < 1024) return '${bytesPerSecond.round()} B/s';
  final kb = bytesPerSecond / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB/s';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(1)} MB/s';
}
