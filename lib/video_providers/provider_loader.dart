import 'dart:async';

import 'package:http/http.dart' as http;

import 'common.dart';
import 'castle.dart';
import 'dramacool.dart';
import 'flixhq.dart';
import 'hdhub4u.dart';
import 'moviesdrive.dart';
import 'names.dart';
import 'netmirror.dart';
import 'mxplayer.dart';
import 'scraper_api.dart';
import 'vixsrc.dart';
import 'youtube.dart';

typedef ProviderLoaderResult = ProviderLoadResult;
typedef ProviderResultCallback = void Function(
  int index,
  VideoProvider provider,
  ProviderLoadResult result,
);

class ProviderSelection {
  const ProviderSelection({
    required this.index,
    required this.provider,
    required this.result,
    required this.batchResults,
  });

  final int index;
  final VideoProvider provider;
  final ProviderLoadResult result;
  final Map<String, Future<ProviderLoadResult>> batchResults;
}

/// Single loading boundary for direct and API-backed stream providers.
abstract final class ProviderLoader {
  /// Starts providers in a sliding window of three and plays the FIRST one
  /// to return usable links, instead of waiting for the provider ordered
  /// first.
  ///
  /// A slow provider ordered first used to gate the whole race: a 7s Zeila
  /// held back a Karamara that answered in 0.15s, and a 37s Karamara 404
  /// held back the Moviepire that actually carried the title. Completion
  /// order is now the order that counts; the configured order only decides
  /// which providers start first. Up to three requests stay in flight and
  /// the next provider in order starts the moment one settles, so a slow
  /// failure never blocks a provider further down the list.
  ///
  /// [preferredIndex] is the sticky provider's index in [providers] — the
  /// one the viewer watched this title on before. It still wins when it
  /// answers in time: a first success from another provider is held for up
  /// to [preferredWait] while the sticky provider is still answering, and
  /// the sticky result takes the slot when it lands. Past the window the
  /// held success plays rather than waiting any longer. A sticky provider
  /// that fails, or one that has not started yet, never holds anything
  /// back.
  static Future<ProviderSelection?> loadFirstSuccessful({
    required List<VideoProvider> providers,
    required Future<ProviderLoadResult> Function(VideoProvider provider) load,
    ProviderResultCallback? onResult,
    int? preferredIndex,
    Duration preferredWait = const Duration(seconds: 2),
  }) async {
    const maxInFlight = 3;
    final completer = Completer<ProviderSelection?>();
    final batchResults = <String, Future<ProviderLoadResult>>{};
    ProviderSelection? fallback;
    var preferredSettled = preferredIndex == null;
    var windowArmed = false;
    var nextToStart = 0;
    var inFlight = 0;
    var settledCount = 0;

    void settle(ProviderSelection? selection) {
      if (!completer.isCompleted) completer.complete(selection);
    }

    void armWindow() {
      if (windowArmed || preferredSettled) return;
      windowArmed = true;
      // The sticky provider may still answer inside the window and take
      // the slot; if it does not, the held success plays.
      Future.delayed(preferredWait, () => settle(fallback));
    }

    // A success is only held for the sticky provider while it is actually
    // in flight; one that has not started yet holds nothing back.
    bool stickyInFlight() =>
        preferredIndex != null &&
        preferredIndex < nextToStart &&
        !preferredSettled;

    void startNext() {
      while (!completer.isCompleted &&
          inFlight < maxInFlight &&
          nextToStart < providers.length) {
        final index = nextToStart++;
        final provider = providers[index];
        inFlight++;
        final request = () async {
          ProviderLoadResult result;
          try {
            result = await load(provider);
          } catch (error) {
            result = ProviderLoadResult(errorMessage: error.toString());
          }
          onResult?.call(index, provider, result);
          return result;
        }();
        batchResults[provider.codeName] = request;
        unawaited(request.then((result) {
          inFlight--;
          settledCount++;
          ProviderSelection? toPlay;
          try {
            final usable =
                result.success && result.videoLinks?.isNotEmpty == true;
            if (index == preferredIndex) preferredSettled = true;
            if (usable) {
              final selection = ProviderSelection(
                index: index,
                provider: provider,
                result: result,
                batchResults: Map<String, Future<ProviderLoadResult>>.of(
                  batchResults,
                ),
              );
              if (index == preferredIndex) {
                toPlay = selection;
              } else if (fallback == null) {
                fallback = selection;
                if (preferredSettled || !stickyInFlight()) {
                  toPlay = selection;
                } else {
                  armWindow();
                }
              }
              // A later success never replaces the first one held:
              // completion order already picked the winner.
            } else if (preferredSettled && fallback != null) {
              // The sticky provider has failed and something usable is
              // already held: no reason to wait out the window.
              toPlay = fallback;
            }
          } catch (_) {
            // A bookkeeping failure counts as this provider failing.
          }
          if (toPlay != null) {
            settle(toPlay);
          } else if (!completer.isCompleted) {
            if (settledCount == providers.length) {
              settle(fallback);
            } else {
              // Refill the window: a settled provider never gates the
              // next one in order.
              startNext();
            }
          }
        }));
      }
    }

    startNext();
    return completer.future;
  }

  static Future<ProviderLoaderResult> loadMovieFromProvider({
    required VideoProvider provider,
    required int movieId,
    required String scraperApiUrl,
    bool full = false,
    String? title,
    int? releaseYear,
    int? runtimeMinutes,
    http.Client? client,
  }) {
    switch (provider.type) {
      case VideoProviderType.directVixSrc:
        return VixSrc.loadMovie(movieId);
      case VideoProviderType.directCastle:
        return Castle.loadMovie(movieId: movieId, title: title);
      case VideoProviderType.directNetMirror:
        return NetMirror.loadMovie(tmdbId: movieId);
      case VideoProviderType.directMxPlayer:
        return MxPlayerDirect.loadMovie(tmdbId: movieId, title: title);
      case VideoProviderType.directYoutube:
        return YouTube.loadMovie(
          tmdbId: movieId,
          title: title,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      case VideoProviderType.directDramacool:
        return Dramacool.loadMovie(
          tmdbId: movieId,
          title: title,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      case VideoProviderType.directFlixHq:
        return FlixHQ.loadMovie(
          tmdbId: movieId,
          title: title,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      case VideoProviderType.directMoviesDrive:
        return MoviesDrive.loadMovie(
          tmdbId: movieId,
          title: title,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      case VideoProviderType.directHdHub4u:
        return HDHub4u.loadMovie(
          tmdbId: movieId,
          title: title,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          client: client,
        );
      case VideoProviderType.scraperApi:
        final providerId = provider.apiId;
        if (providerId == null || providerId.isEmpty) {
          return Future.value(
            const ProviderLoadResult(errorMessage: 'Provider ID is missing'),
          );
        }
        return ScraperApi(scraperApiUrl).loadMovie(
          providerId: providerId,
          movieId: movieId,
          full: full,
        );
    }
  }

  static Future<ProviderLoaderResult> loadTVFromProvider({
    required VideoProvider provider,
    required int tvId,
    required int seasonNumber,
    required int episodeNumber,
    required String scraperApiUrl,
    bool full = false,
    String? title,
  }) {
    switch (provider.type) {
      case VideoProviderType.directVixSrc:
        return VixSrc.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
        );
      case VideoProviderType.directCastle:
        return Castle.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.directNetMirror:
        return NetMirror.loadEpisode(
          tmdbId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
        );
      case VideoProviderType.directMxPlayer:
        return MxPlayerDirect.loadTvEpisode(
          tmdbId: tvId,
          season: seasonNumber,
          episode: episodeNumber,
          title: title,
        );
      case VideoProviderType.directYoutube:
        return YouTube.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.directDramacool:
        return Dramacool.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.directFlixHq:
        return FlixHQ.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.directMoviesDrive:
        return MoviesDrive.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.directHdHub4u:
        return HDHub4u.loadEpisode(
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          title: title,
        );
      case VideoProviderType.scraperApi:
        final providerId = provider.apiId;
        if (providerId == null || providerId.isEmpty) {
          return Future.value(
            const ProviderLoadResult(errorMessage: 'Provider ID is missing'),
          );
        }
        return ScraperApi(scraperApiUrl).loadTVEpisode(
          providerId: providerId,
          tvId: tvId,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          full: full,
        );
    }
  }
}
