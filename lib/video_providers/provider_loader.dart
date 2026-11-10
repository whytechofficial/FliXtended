import 'dart:async';

import 'common.dart';
import 'castle.dart';
import 'names.dart';
import 'netmirror.dart';
import 'mxplayer.dart';
import 'scraper_api.dart';
import 'vixsrc.dart';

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
  /// Starts providers in groups of three and plays the FIRST one to return
  /// usable links, instead of waiting for the provider ordered first.
  ///
  /// A slow provider ordered first used to gate the whole batch: a 7s Zeila
  /// held back a Karamara that answered in 0.15s. Completion order is now
  /// the order that counts; the configured order only decides which three
  /// start together. The next group only starts when the current group has
  /// no playable result at all.
  ///
  /// [preferredIndex] is the sticky provider's index in [providers] — the
  /// one the viewer watched this title on before. It still wins when it
  /// answers in time: a first success from another provider is held for up
  /// to [preferredWait] while the sticky provider is still answering, and
  /// the sticky result takes the slot when it lands. Past the window the
  /// held success plays rather than waiting any longer. A sticky provider
  /// that fails, or one outside the batch in flight, never holds anything
  /// back.
  static Future<ProviderSelection?> loadFirstSuccessful({
    required List<VideoProvider> providers,
    required Future<ProviderLoadResult> Function(VideoProvider provider) load,
    ProviderResultCallback? onResult,
    int? preferredIndex,
    Duration preferredWait = const Duration(seconds: 2),
  }) async {
    for (var batchStart = 0; batchStart < providers.length; batchStart += 3) {
      final batchEnd =
          batchStart + 3 < providers.length ? batchStart + 3 : providers.length;
      final requests = <Future<ProviderLoadResult>>[];
      final batchResults = <String, Future<ProviderLoadResult>>{};

      // Creating every future before awaiting any of them starts the batch
      // concurrently while keeping ordered resolution below.
      for (var index = batchStart; index < batchEnd; index++) {
        final provider = providers[index];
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
        requests.add(request);
        batchResults[provider.codeName] = request;
      }

      final selection = await _firstSuccessInBatch(
        providers: providers,
        batchStart: batchStart,
        requests: requests,
        batchResults: batchResults,
        preferredOffset: preferredIndex != null &&
                preferredIndex >= batchStart &&
                preferredIndex < batchEnd
            ? preferredIndex - batchStart
            : null,
        preferredWait: preferredWait,
      );
      if (selection != null) return selection;
    }
    return null;
  }

  /// The first usable result of one batch, in completion order, honouring
  /// the sticky provider's window (see [loadFirstSuccessful]).
  static Future<ProviderSelection?> _firstSuccessInBatch({
    required List<VideoProvider> providers,
    required int batchStart,
    required List<Future<ProviderLoadResult>> requests,
    required Map<String, Future<ProviderLoadResult>> batchResults,
    required int? preferredOffset,
    required Duration preferredWait,
  }) {
    final completer = Completer<ProviderSelection?>();
    final batchClock = Stopwatch()..start();
    ProviderSelection? fallback;
    var preferredSettled = preferredOffset == null;
    var remaining = requests.length;
    var windowArmed = false;

    void settle(ProviderSelection? selection) {
      if (!completer.isCompleted) completer.complete(selection);
    }

    void armWindow() {
      if (windowArmed || preferredSettled) return;
      windowArmed = true;
      final remainingWait = preferredWait - batchClock.elapsed;
      if (remainingWait <= Duration.zero) {
        settle(fallback);
        return;
      }
      // The sticky provider may still answer inside the window and take
      // the slot; if it does not, the held success plays.
      Future.delayed(remainingWait, () => settle(fallback));
    }

    for (var offset = 0; offset < requests.length; offset++) {
      final provider = providers[batchStart + offset];
      requests[offset].then((result) {
        ProviderSelection? toPlay;
        try {
          final usable =
              result.success && result.videoLinks?.isNotEmpty == true;
          if (offset == preferredOffset) preferredSettled = true;
          if (usable) {
            final selection = ProviderSelection(
              index: batchStart + offset,
              provider: provider,
              result: result,
              batchResults: batchResults,
            );
            if (offset == preferredOffset) {
              toPlay = selection;
            } else if (fallback == null) {
              fallback = selection;
              if (preferredSettled) {
                toPlay = selection;
              } else {
                armWindow();
              }
            }
            // A later success in the same batch never replaces the first
            // one held: completion order already picked the winner.
          } else if (preferredSettled && fallback != null) {
            // The sticky provider has failed and something usable is
            // already held: no reason to wait out the window or the rest
            // of the batch.
            toPlay = fallback;
          }
        } catch (_) {
          // A bookkeeping failure counts as this provider failing.
        }
        remaining--;
        if (toPlay != null) {
          settle(toPlay);
        } else if (remaining == 0) {
          settle(fallback);
        }
      });
    }
    return completer.future;
  }

  static Future<ProviderLoaderResult> loadMovieFromProvider({
    required VideoProvider provider,
    required int movieId,
    required String scraperApiUrl,
    bool full = false,
    String? title,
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
