import '../constants/api_constants.dart';
import '../models/tv.dart';
import '../models/tv_stream_metadata.dart';

/// The TMDB episode still (`still_path`) for an episode, as a full image
/// URL through the same proxy the stored poster URLs use, or null when
/// the season's episode list does not carry one.
///
/// Resolved only from episode data the app already holds at download
/// enqueue time — the season's episode list on [TVStreamMetadata]. No
/// network call is made here, and the Downloads screen never fetches
/// stills: it only shows the URL stored on the download record, falling
/// back to the E-number badge when there is none.
///
/// The match prefers the TMDB episode id, then (season, episode) number,
/// so a renumbered or incomplete list cannot attach another episode's
/// still. A series backdrop is never used: it would show the same image
/// for every episode of the show.
String? episodeStillUrl(
  TVStreamMetadata? metadata, {
  required int season,
  required int episodeNumber,
}) {
  final episodes = metadata?.seasonEpisodes;
  if (episodes == null || episodes.isEmpty) return null;
  EpisodeMetadata? match;
  final episodeId = metadata?.episodeId;
  if (episodeId != null) {
    for (final episode in episodes) {
      if (episode.episodeId == episodeId) {
        match = episode;
        break;
      }
    }
  }
  if (match == null) {
    for (final episode in episodes) {
      if (episode.seasonNumber == season &&
          episode.episodeNumber == episodeNumber) {
        match = episode;
        break;
      }
    }
  }
  final stillPath = match?.stillPath;
  if (stillPath == null || stillPath.isEmpty) return null;
  return '${TMDB_BASE_IMAGE_URL}w300$stillPath';
}

/// The same match as [episodeStillUrl], but over a season's episode list
/// as returned by TMDB ([EpisodeList]) — for resolving a still on demand
/// for a download enqueued before stills were stored, when the app holds
/// no [TVStreamMetadata] for it. The match prefers the TMDB episode id,
/// then (season, episode) number, so a renumbered or incomplete list
/// cannot attach another episode's still. A series backdrop is never
/// used: it would show the same image for every episode of the show.
String? episodeStillUrlFromEpisodes(
  List<EpisodeList> episodes, {
  int? episodeId,
  required int season,
  required int episodeNumber,
}) {
  if (episodes.isEmpty) return null;
  EpisodeList? match;
  if (episodeId != null) {
    for (final episode in episodes) {
      if (episode.episodeId == episodeId) {
        match = episode;
        break;
      }
    }
  }
  if (match == null) {
    for (final episode in episodes) {
      if (episode.seasonNumber == season &&
          episode.episodeNumber == episodeNumber) {
        match = episode;
        break;
      }
    }
  }
  final stillPath = match?.stillPath;
  if (stillPath == null || stillPath.isEmpty) return null;
  return '${TMDB_BASE_IMAGE_URL}w300$stillPath';
}
