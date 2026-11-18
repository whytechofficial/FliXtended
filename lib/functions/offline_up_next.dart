import '../catalog/up_next.dart';
import '../models/tv.dart';
import '../models/tv_stream_metadata.dart';

/// The episode Continue Watching should offer after the viewer finishes a
/// downloaded episode, or null when there is nothing next to offer.
///
/// The offline player holds no season data of its own — the download record
/// only carries the series id and the season/episode numbers — so the
/// season's episodes and the series' seasons are passed in from TMDB
/// ([TmdbSeasonSource]). The decision itself is [UpNext.after], the same
/// rule the streaming player uses: the next episode of the season, else
/// the first episode of the next regular season that has episodes, else
/// null — in which case the finished title stays in Continue Watching as
/// a "Watched" card instead of the series vanishing.
UpNext? upNextForFinishedDownload({
  required int seriesId,
  required String seriesName,
  required int season,
  required int episode,
  int? episodeId,
  String? episodeName,
  String? posterPath,
  String? backdropPath,
  required List<EpisodeList> seasonEpisodes,
  required List<Seasons> allSeasons,
  DateTime? now,
}) {
  final metadata = TVStreamMetadata(
    elapsed: 0,
    episodeId: episodeId,
    episodeName: episodeName,
    episodeNumber: episode,
    posterPath: posterPath,
    seasonNumber: season,
    seriesName: seriesName,
    tvId: seriesId,
    airDate: null,
    backdropPath: backdropPath,
    seasonEpisodes: seasonEpisodes
        .map(EpisodeMetadata.fromEpisodeList)
        .toList(growable: false),
    allSeasons:
        allSeasons.map(SeasonMetadata.fromSeason).toList(growable: false),
  );
  return UpNext.after(metadata, now: now);
}
