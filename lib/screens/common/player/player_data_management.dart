import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/models/movie_stream_metadata.dart';
import 'package:flixquest/models/tv_stream_metadata.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../catalog/up_next.dart';
import '../../../catalog/watch_history.dart';
import '../../../constants/app_constants.dart';
import '../../../controllers/recently_watched_database_controller.dart';
import '../../../functions/function.dart';
import '../../../models/recently_watched.dart';
import '../../../provider/recently_watched_provider.dart';

class PlayerDataManagement {
  PlayerDataManagement({
    RecentlyWatchedMoviesController? recentlyWatchedMoviesController,
    RecentlyWatchedEpisodeController? recentlyWatchedEpisodeController,
  })  : recentlyWatchedMoviesController = recentlyWatchedMoviesController ??
            RecentlyWatchedMoviesController(),
        recentlyWatchedEpisodeController = recentlyWatchedEpisodeController ??
            RecentlyWatchedEpisodeController();

  final RecentlyWatchedMoviesController recentlyWatchedMoviesController;
  final RecentlyWatchedEpisodeController recentlyWatchedEpisodeController;

  Future<void> insertRecentMovieData({
    required BuildContext context,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required MovieStreamMetadata movieMetadata,
    // The provider actually playing, so the synced row carries it to other
    // devices (see the sticky seeder in recently_watched_sync_service).
    // Null means unknown and seeds no sticky; it never clears a provider
    // already on the row, because the cloud map omits a null provider.
    String? providerCode,
  }) async {
    // Beta118 diagnostics: every exit of this save logs, so an on-device
    // logcat can tell "save ran" from "save silently skipped". A save that
    // ran and succeeded is otherwise indistinguishable from one that
    // early-returned, because the background saver only logs failures.
    if (!context.mounted) {
      debugPrint('[Player] Save movie skipped: context unmounted');
      return;
    }
    if (duration <= 0) {
      debugPrint('[Player] Save movie skipped: duration=$duration');
      return;
    }
    final video = betterPlayerController.videoPlayerController?.value;
    if (video == null || !video.initialized) {
      debugPrint(
        '[Player] Save movie skipped: '
        'video ${video == null ? 'null' : 'uninitialised'}',
      );
      return;
    }

    // Capture everything before yielding: exiting can unmount the route and
    // dispose the player while the database is still working.
    final prv = context.read<RecentProvider>();
    final elapsed = video.position.inSeconds;

    int remaining = duration - elapsed;
    String dt = DateTime.now().toString();

    // The stream metadata's art and year are nullable: a title whose
    // provider metadata lacks a poster or backdrop must still save, or it
    // vanishes from Continue Watching entirely — no in-progress row and no
    // finished card — while the null-tolerant wellness session still records
    // it as completed (beta117: Thuppakki). Only the id keys the row, so
    // only a missing id skips the save.
    final movieId = movieMetadata.movieId;
    if (movieId == null) {
      debugPrint('[Player] Save movie skipped: movieId null');
      return;
    }

    RecentMovie rMov = RecentMovie(
        dateTime: dt,
        elapsed: elapsed,
        id: movieId,
        posterPath: movieMetadata.posterPath,
        releaseYear: movieMetadata.releaseYear,
        remaining: remaining,
        title: movieMetadata.movieName,
        backdropPath: movieMetadata.backdropPath,
        providerCode: providerCode);

    double percentage = (elapsed / duration) * 100;
    final isBookmarked =
        await recentlyWatchedMoviesController.contain(movieId);

    // A save without a known provider must not blank the one already on
    // the row: keep the existing sticky rather than writing null over it.
    rMov.providerCode ??= prv.movies
        .where((movie) => movie.id == rMov.id)
        .firstOrNull
        ?.providerCode;

    // If completion is > 85%, remove from recents (if exists) and don't add
    if (percentage > 85) {
      if (isBookmarked) {
        await prv.deleteMovie(movieId);
      }
      // Don't add to recents if already completed
      // The finish still leaves a trace: the title goes to Watch history.
      await prv.recordHistory(
        WatchHistoryEntry.movie(
          contentId: movieId,
          title: rMov.title ?? '',
          watchedAt: DateTime.now(),
          posterPath: rMov.posterPath,
          backdropPath: rMov.backdropPath,
        ),
      );
      debugPrint(
        '[Player] Save movie id=$movieId: '
        '${percentage.toStringAsFixed(1)}% >85% -> history recorded',
      );
    } else {
      // If completion <= 85%, add or update
      if (!isBookmarked) {
        await prv.addMovie(rMov);
      } else {
        await prv.updateMovie(rMov, movieId);
      }
      debugPrint(
        '[Player] Save movie id=$movieId: '
        '${percentage.toStringAsFixed(1)}% <=85% -> recents '
        '${isBookmarked ? 'updated' : 'added'}',
      );
    }
  }

  Future<void> insertRecentEpisodeData({
    required BuildContext context,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required TVStreamMetadata tvMetadata,
    // See [insertRecentMovieData]: the provider actually playing.
    String? providerCode,
  }) async {
    // Beta118 diagnostics: see the movie path — every exit logs.
    if (!context.mounted) {
      debugPrint('[Player] Save episode skipped: context unmounted');
      return;
    }
    if (duration <= 0) {
      debugPrint('[Player] Save episode skipped: duration=$duration');
      return;
    }
    final video = betterPlayerController.videoPlayerController?.value;
    if (video == null || !video.initialized) {
      debugPrint(
        '[Player] Save episode skipped: '
        'video ${video == null ? 'null' : 'uninitialised'}',
      );
      return;
    }

    final prv = context.read<RecentProvider>();
    final elapsed = video.position.inSeconds;

    int remaining = duration - elapsed;
    String dt = DateTime.now().toString();

    String? backdropPath = tvMetadata.backdropPath;
    if (backdropPath == null) {
      for (final episode
          in tvMetadata.seasonEpisodes ?? const <EpisodeMetadata>[]) {
        if (episode.episodeId == tvMetadata.episodeId) {
          backdropPath = episode.stillPath;
          break;
        }
      }
    }

    // See the movie path: only the ids key the row, so only a missing one
    // skips the save — a missing poster or series name must not lose the
    // episode (beta117).
    final episodeId = tvMetadata.episodeId;
    final seriesId = tvMetadata.tvId;
    final episodeNum = tvMetadata.episodeNumber;
    final seasonNum = tvMetadata.seasonNumber;
    if (episodeId == null ||
        seriesId == null ||
        episodeNum == null ||
        seasonNum == null) {
      debugPrint(
        '[Player] Save episode skipped: missing id '
        '(episodeId=$episodeId seriesId=$seriesId '
        'episodeNum=$episodeNum seasonNum=$seasonNum)',
      );
      return;
    }

    RecentEpisode rEpisode = RecentEpisode(
        dateTime: dt,
        elapsed: elapsed,
        id: episodeId,
        posterPath: tvMetadata.posterPath,
        backdropPath: backdropPath ?? tvMetadata.posterPath,
        remaining: remaining,
        seriesName: tvMetadata.seriesName,
        episodeName: tvMetadata.episodeName,
        episodeNum: episodeNum,
        seasonNum: seasonNum,
        seriesId: seriesId,
        providerCode: providerCode);

    double percentage = (elapsed / duration) * 100;
    final next = percentage > 85 ? UpNext.after(tvMetadata) : null;
    final isBookmarked =
        await recentlyWatchedEpisodeController.contain(episodeId);

    // See the movie path: never blank an existing sticky with null.
    rEpisode.providerCode ??= prv.episodes
        .where((episode) => episode.id == rEpisode.id)
        .firstOrNull
        ?.providerCode;

    // If completion is > 85%, remove from recents (if exists) and don't add
    if (percentage > 85) {
      if (isBookmarked) {
        await prv.deleteEpisode(episodeId, episodeNum, seasonNum);
      }
      // Keep the series in Continue Watching, one episode on; a series with
      // nothing more to watch leaves it.
      next == null
          ? await prv.clearUpNext(seriesId)
          : await prv.recordUpNext(next);
      // Don't add to recents if already completed
      // The finish still leaves a trace: the episode goes to Watch history.
      await prv.recordHistory(
        WatchHistoryEntry.episode(
          contentId: seriesId,
          title: rEpisode.seriesName ?? '',
          episodeName: rEpisode.episodeName,
          seasonNumber: rEpisode.seasonNum,
          episodeNumber: rEpisode.episodeNum,
          watchedAt: DateTime.now(),
          posterPath: rEpisode.posterPath,
          backdropPath: rEpisode.backdropPath,
        ),
      );
      debugPrint(
        '[Player] Save episode id=$episodeId S$seasonNum E$episodeNum: '
        '${percentage.toStringAsFixed(1)}% >85% -> history recorded, '
        'upNext=${next == null ? 'cleared' : 'episode ${next.episode}'}',
      );
    } else {
      // If completion <= 85%, add or update
      if (!isBookmarked) {
        await prv.addEpisode(rEpisode);
      } else {
        await prv.updateEpisode(
            rEpisode, episodeId, episodeNum, seasonNum);
      }
      debugPrint(
        '[Player] Save episode id=$episodeId S$seasonNum E$episodeNum: '
        '${percentage.toStringAsFixed(1)}% <=85% -> recents '
        '${isBookmarked ? 'updated' : 'added'}',
      );
    }
  }

  /// Handles saving progress and analytics before switching to a new episode/movie
  Future<void> handleContentSwitch({
    required BuildContext context,
    required MediaType mediaType,
    required BetterPlayerController betterPlayerController,
    required int duration,
    required int playbackDurationInSeconds,
    MovieStreamMetadata? movieMetadata,
    TVStreamMetadata? tvMetadata,
    String? providerCode,
  }) async {
    // Save current playback progress
    if (mediaType == MediaType.movie) {
      await insertRecentMovieData(
        context: context,
        betterPlayerController: betterPlayerController,
        duration: duration,
        movieMetadata: movieMetadata!,
        providerCode: providerCode,
      );
    } else {
      await insertRecentEpisodeData(
        context: context,
        betterPlayerController: betterPlayerController,
        duration: duration,
        tvMetadata: tvMetadata!,
        providerCode: providerCode,
      );
    }

    // Send analytics for current viewing session
    updateAndLogTotalStreamingDuration(playbackDurationInSeconds);
  }
}
