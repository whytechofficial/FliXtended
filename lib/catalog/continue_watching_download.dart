import '../models/offline_download.dart';
import 'media_item.dart';

/// The completed download for [item]'s in-progress title, or null.
///
/// A Continue Watching card that is already on the device should play its
/// local file instead of streaming the title again: instant start, no data,
/// and the position the viewer left at (the offline player resumes it from
/// the synced row when it has no local position of its own). Movies match
/// by TMDB id; episodes match by series id plus season and episode number,
/// from the recently watched row, from the next-episode entry when that is
/// what the card shows, or from the finished entry when the card is a
/// "Watched" one with nothing next to offer.
///
/// Only completed downloads count. A download still in progress, queued,
/// failed or removed is not a file that can play, so the card streams
/// exactly as before. A download whose record carries no identity (no
/// content id, from before the field existed) never matches.
OfflineDownload? completedDownloadForItem({
  required MediaItem item,
  required List<OfflineDownload> downloads,
}) {
  if (item.kind == MediaKind.movie) {
    final movieId = item.recentMovie?.id ?? item.id;
    for (final download in downloads) {
      if (download.isComplete &&
          download.mediaType == 'movie' &&
          download.contentId == movieId) {
        return download;
      }
    }
    return null;
  }
  final episode = item.recentEpisode;
  final next = item.upNext;
  final finished = item.finishedHistory;
  final seriesId =
      episode?.seriesId ?? next?.seriesId ?? finished?.contentId;
  final season =
      episode?.seasonNum ?? next?.season ?? finished?.seasonNumber;
  final episodeNumber =
      episode?.episodeNum ?? next?.episode ?? finished?.episodeNumber;
  if (seriesId == null || season == null || episodeNumber == null) {
    return null;
  }
  for (final download in downloads) {
    if (download.isComplete &&
        download.mediaType == 'episode' &&
        download.contentId == seriesId &&
        download.seasonNumber == season &&
        download.episodeNumber == episodeNumber) {
      return download;
    }
  }
  return null;
}
