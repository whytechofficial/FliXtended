import 'package:flixquest/models/adsterra_playback_ads_config.dart';
import 'package:flixquest/services/adsterra_playback_ads_service.dart';
// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'package:flixquest/functions/function.dart';
import 'package:flixquest/functions/network.dart';
import 'package:flixquest/functions/subtitle_options.dart';
import 'package:flixquest/functions/video_utils.dart';
import 'package:flixquest/functions/player_route_handoff.dart';
import 'package:flixquest/catalog/recommendation_ranking.dart';
import 'package:flixquest/models/credits.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/movie_stream_metadata.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/models/provider_video_source.dart';
import 'package:flixquest/models/provider_load_state.dart';
import 'package:flixquest/services/globle_method.dart';
import 'package:flixquest/services/offline_download_service.dart';
import 'package:flixquest/widgets/playback_loading_screen.dart';
import 'package:flixquest/services/stream_size_estimator.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flixquest/video_providers/scraper_api.dart';
import '../../controllers/recently_watched_database_controller.dart';
import '../../provider/recently_watched_provider.dart';
import '../../video_providers/common.dart';
import '../../video_providers/names.dart';
import '../../video_providers/category_order.dart';
import '../../video_providers/youtube.dart';
import '/api/endpoints.dart';
import '/constants/api_constants.dart';
import '/provider/offline_download_provider.dart';
import '/provider/app_dependency_provider.dart';
import '/provider/settings_provider.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:provider/provider.dart';
import 'package:better_player_plus/better_player.dart';
import '../../widgets/common_widgets.dart';
import 'package:flixquest/constants/app_constants.dart' show MediaType;

import 'package:flutter/material.dart';
import '../../screens/common/player.dart';
import '../../screens/common/download_selection_sheets.dart';
import '../../screens/common/manual_source_picker.dart';
import '../../tv/player/tv_player_screen.dart';

class MovieVideoLoader extends StatefulWidget {
  const MovieVideoLoader(
      {required this.download,
      required this.metadata,
      this.useTvPlayer = false,
      this.onTvPlayerExit,
      this.adStage = PlaybackAdStage.streamFound,
      super.key});

  final bool download;
  final MovieStreamMetadata metadata;
  final bool useTvPlayer;
  final VoidCallback? onTvPlayerExit;

  /// The popup once a source is found: [PlaybackAdStage.episodeSwitch] or
  /// [PlaybackAdStage.movieSwitch] when the player itself started this load.
  final PlaybackAdStage adStage;

  @override
  State<MovieVideoLoader> createState() => _MovieVideoLoaderState();
}

class _MovieVideoLoaderState extends State<MovieVideoLoader> {
  RecentlyWatchedMoviesController recentlyWatchedMoviesController =
      RecentlyWatchedMoviesController();

  List<RegularVideoLinks>? movieVideoLinks;
  List<RegularSubtitleLinks>? movieVideoSubs;

  late SettingsProvider settings =
      Provider.of<SettingsProvider>(context, listen: false);
  List<VideoProvider> videoProviders = [];
  List<ProviderLoadState> providerStates = [];
  final Map<String, Stopwatch> _providerStopwatches = {};
  int currentProviderIndex = 0;

  /// The sticky provider's code name for this movie, when the viewer
  /// watched it on one before: the race prefers it, but only inside a
  /// short window — a slow sticky provider must not gate a fast answer.
  String? _stickyProviderCodeName;
  String? _lastDownloadDiagnostic;
  final List<String> _failureDiagnostics = <String>[];
  String _scraperApiUrl = '';
  final Map<String, int?> _streamSizeCacheByToken = {};
  PlaybackAdPreload? _adPreload;

  Map<String, String> videos = {};
  List<BetterPlayerSubtitlesSource> subs = [];

  // Collect all working providers
  List<ProviderVideoSource> availableProviders = [];

  late int foundIndex;

  /// The metadata this loader was built for, captured once. Route builders run
  /// again whenever route dependencies change, and callers construct a fresh
  /// [MovieStreamMetadata] inside them; swapping to that empty copy mid-flight
  /// would drop the fetched recommendations the player needs.
  late final MovieStreamMetadata _metadata;

  @override
  void initState() {
    super.initState();
    _metadata = widget.metadata;
    debugPrint(
      '[MovieRecommendationsDebug][LOADER_INIT] '
      'movieId=${_metadata.movieId} '
      'title=${_metadata.movieName} '
      'existingRecommendations=${_metadata.recommendations?.length ?? 0} '
      'download=${widget.download} useTvPlayer=${widget.useTvPlayer}',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _startPlayback());
  }

  Future<void> _startPlayback() async {
    if (!mounted) return;
    if (!mounted) return;
    _adPreload = AdsterraPlaybackAdsService.instance.preloadStreamFound(context,
        download: widget.download,
        television: widget.useTvPlayer,
        stage: widget.adStage);
    try {
      await loadVideo();
    } finally {
      _adPreload?.dispose();
    }
  }

  @override
  void dispose() {
    _adPreload?.dispose();
    super.dispose();
  }

  Future<void> _loadProviders() async {
    _scraperApiUrl = Provider.of<AppDependencyProvider>(context, listen: false)
        .flixquestAPIURL;
    final providers = <VideoProvider>[];
    // Our direct providers first: most reliable for Indian content.
    // The user's configured order from "Change Providers Order" is respected as-is.
    providers.add(VideoProvider.directNetMirror);
    providers.add(VideoProvider.directSomnath);
    providers.add(VideoProvider.directKanchipuram);
    providers.add(VideoProvider.directCastle);
    // Dholavira (MX Player) parked Dec 18, 2026 — retired into Prime Video.
    providers.add(VideoProvider.directYoutube);
    providers.add(VideoProvider.directDramacool);
    providers.add(VideoProvider.directVixSrc);
    try {
      providers.addAll(await ScraperApi(_scraperApiUrl).getProviders());
    } catch (error) {
      debugPrint('Unable to load scraper providers: $error');
    }
    final orderedProviders = settings.orderStreamProviders(providers);
    // Category order, default only: an Indian title tries Karamara,
    // Hampi, Nalanda, Dholavira and Travancore first, anime tries its
    // four sources
    // first, Turkish tries Sebastopol first, and everything else still
    // follows as fallback. Only an explicit reorder in the dialog skips
    // this entirely; a migrated or default order still gets adjusted,
    // and the sticky provider below still wins over all of it.
    var tryProviders = orderedProviders;
    if (!settings.hasCustomStreamProviderOrder) {
      tryProviders = applyCategoryOrder(
        orderedProviders,
        countries: _metadata.countries,
        genres: _metadata.genres,
        languages: _metadata.languages,
      );
    }
    // Sticky provider: when the user picked a provider for this movie
    // before, reopening it starts the race there instead of from the
    // top of the order. If it has no streams, the race falls through to
    // the normal order.
    final movieId = _metadata.movieId;
    if (movieId != null) {
      final sticky = settings.getLastMovieProvider(movieId);
      if (sticky != null) {
        final stickyIndex =
            tryProviders.indexWhere((p) => p.codeName == sticky);
        if (stickyIndex != -1) {
          _stickyProviderCodeName = sticky;
          if (stickyIndex > 0) {
            final provider = tryProviders.removeAt(stickyIndex);
            tryProviders.insert(0, provider);
          }
        }
      }
    }
    if (!mounted) return;
    setState(() {
      videoProviders = tryProviders;
      providerStates = tryProviders
          .map(
            (provider) => ProviderLoadState(
              codeName: provider.codeName,
              fullName: provider.displayName,
              content: provider.content,
              status: ProviderStatus.pending,
            ),
          )
          .toList();
    });
  }

  Future<void> _ensureMetadataForPlayback() async {
    if ((_metadata.releaseYear == null || _metadata.releaseYear! <= 0) &&
        (_metadata.releaseDate?.trim().isNotEmpty ?? false)) {
      final parsedYear =
          int.tryParse(_metadata.releaseDate!.trim().split('-').first);
      if (parsedYear != null && parsedYear > 0) {
        _metadata.releaseYear = parsedYear;
      }
    }
    final movieId = _metadata.movieId;
    if (movieId == null) return;
    final needsRuntime = _metadata.runtime == null || _metadata.runtime! <= 0;
    final needsYear =
        _metadata.releaseYear == null || _metadata.releaseYear! <= 0;
    final needsOriginalLanguage =
        _metadata.originalLanguage?.trim().isEmpty ?? true;
    if (!needsRuntime && !needsYear && !needsOriginalLanguage) return;

    try {
      final proxyUrl =
          Provider.of<AppDependencyProvider>(context, listen: false).tmdbProxy;
      final details = await fetchMovieDetails(
        Endpoints.movieDetailsUrl(movieId, settings.appLanguage),
        settings.enableProxy,
        proxyUrl,
      ).timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (needsRuntime && (details.runtime ?? 0) > 0) {
        _metadata.runtime = details.runtime;
      }
      if ((_metadata.releaseDate?.trim().isEmpty ?? true) &&
          (details.releaseDate?.trim().isNotEmpty ?? false)) {
        _metadata.releaseDate = details.releaseDate;
      }
      if ((_metadata.releaseYear == null || _metadata.releaseYear! <= 0) &&
          (details.releaseDate?.trim().isNotEmpty ?? false)) {
        final parsedYear =
            int.tryParse(details.releaseDate!.trim().split('-').first);
        if (parsedYear != null && parsedYear > 0) {
          _metadata.releaseYear = parsedYear;
        }
      }
      if (needsOriginalLanguage &&
          (details.originalLanguage?.trim().isNotEmpty ?? false)) {
        _metadata.originalLanguage = details.originalLanguage!.trim();
      }
      if (_metadata.languages.isEmpty &&
          (details.spokenLanguages?.isNotEmpty ?? false)) {
        _metadata.languages = details.spokenLanguages!
            .map((lang) => lang.englishName?.trim() ?? '')
            .where((name) => name.isNotEmpty)
            .toList(growable: false);
      }
      if (_metadata.countries.isEmpty &&
          (details.productionCountries?.isNotEmpty ?? false)) {
        _metadata.countries = details.productionCountries!
            .map((country) => country.name?.trim() ?? '')
            .where((name) => name.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Non-fatal: playback still proceeds with the metadata already on hand.
    }
  }

  Future<void> loadVideo() async {
    if (!mounted) return;
    try {
      await _ensureMetadataForPlayback();
      if (!mounted) return;
      await _loadProviders();
      VideoProvider? selectedDownloadProvider;
      if (widget.download) {
        if (!mounted) return;
        selectedDownloadProvider = await DownloadSelectionSheets.showProvider(
          context,
          providers: videoProviders,
        );
        if (!mounted) return;
        if (selectedDownloadProvider == null) {
          settings.analytics.trackDownload(
            action: 'provider_selection',
            mediaType: 'movie',
            outcome: 'cancelled',
          );
          Navigator.pop(context, false);
          return;
        }
        setState(() {
          currentProviderIndex = videoProviders.indexWhere(
            (provider) =>
                provider.codeName == selectedDownloadProvider!.codeName,
          );
        });
      }
      // The player's recommendations are not needed until it opens, so fetch
      // them alongside the source race instead of in front of it. Downloads
      // never open the player.
      final recommendationsFetch =
          widget.download ? null : _fetchMovieRecommendations();

      var isBookmarked =
          await recentlyWatchedMoviesController.contain(_metadata.movieId!);
      int elapsed = 0;
      if (isBookmarked) {
        var rMovies =
            Provider.of<RecentProvider>(context, listen: false).movies;
        int index =
            rMovies.indexWhere((element) => element.id == _metadata.movieId);
        // A cloud merge can add the row to the database before this snapshot of
        // the provider list catches up, so resume from the start if it is not
        // here yet rather than indexing past the end.
        if (index != -1) {
          setState(() {
            elapsed = rMovies[index].elapsed!;
          });
        }
        _metadata.elapsed = elapsed;
      } else {
        _metadata.elapsed = 0;
      }

      final isUnreleased =
          _metadata.releaseDate != null && !isReleased(_metadata.releaseDate!);
      if (isUnreleased) {
        GlobalMethods.showScaffoldMessage(
            tr('movie_may_not_be_available'), context);
      }

      final manualPickRequired = !widget.download && !settings.autoLoadSources;

      ProviderSelection? selection;
      if (manualPickRequired) {
        // "Auto load sources" is off: let the user pick a provider and only
        // fetch that one. Re-prompt after a failed attempt so they can simply
        // choose another source.
        while (true) {
          if (!mounted) return;
          final picked = await showPlaybackProviderPicker(
            context: context,
            providers: videoProviders,
            useTvPlayer: widget.useTvPlayer,
          );
          if (!mounted) return;
          if (picked == null) {
            // Dismissed the picker: leave without playing anything.
            Navigator.pop(context);
            return;
          }
          selection = await _fetchSelection(providers: [picked]);
          if (selection != null || !mounted) break;
        }
      } else {
        // Race the sources in batches and use the first playable response.
        selection = await _fetchSelection(
          providers: selectedDownloadProvider == null
              ? videoProviders
              : [selectedDownloadProvider],
        );
      }

      if (selection != null) {
        if (!await AdsterraPlaybackAdsService.instance.streamFound(context,
                download: widget.download,
                television: widget.useTvPlayer,
                preload: _adPreload,
                stage: widget.adStage) ||
            !mounted) {
          return;
        }
      }
      final firstWorkingProviderCode = selection?.provider.codeName;
      if (selection != null) {
        _showSelectedProvider(selection.provider);
        final result = selection.result;
        videos = VideoUtils.convertVideoLinksToMap(result.videoLinks!);
        movieVideoLinks = result.videoLinks;
        movieVideoSubs = result.subtitleLinks;
        _addSubtitles(result.subtitleLinks);
      }

      // Check if we found a working provider
      if (firstWorkingProviderCode == null && mounted) {
        final baseMsg = tr('movie_vid_404');
        final diag = _lastDownloadDiagnostic?.trim();
        final message = widget.download && diag != null && diag.isNotEmpty
            ? '$baseMsg\n($diag)'
            : baseMsg;
        _showErrorSheet(message);
        return;
      }

      // Prepare final video map (reversed for quality ordering)
      Map<String, String> reversedVids =
          VideoUtils.reverseVideoQualityMap(videos);
      final videoFormats = VideoUtils.reverseVideoQualityMap(
        VideoUtils.convertVideoFormatsToMap(movieVideoLinks ?? const []),
      );
      final videoHeaders = VideoUtils.reverseVideoQualityMap(
        VideoUtils.convertVideoHeadersToMap(movieVideoLinks ?? const []),
      );
      final videoSizeTokens = VideoUtils.reverseVideoQualityMap(
        VideoUtils.convertVideoSizeTokensToMap(movieVideoLinks ?? const []),
      );

      if (firstWorkingProviderCode != null && mounted) {
        if (widget.download) {
          final isYoutube =
              firstWorkingProviderCode == VideoProvider.directYoutube.codeName;
          final filtered = isYoutube
              ? YouTube.downloadableSources<BetterPlayerVideoFormat>(
                  sources: reversedVids,
                  videoFormats: videoFormats,
                  videoHeaders: videoHeaders,
                  videoSizeTokens: videoSizeTokens,
                )
              : (
                  sources: reversedVids,
                  videoFormats: videoFormats,
                  videoHeaders: videoHeaders,
                  videoSizeTokens: videoSizeTokens,
                );
          if (filtered.sources.isEmpty) {
            _showErrorSheet(YouTube.downloadUnavailableMessage);
            return;
          }
          await _enqueueDownload(
            sources: filtered.sources,
            videoFormats: filtered.videoFormats,
            videoHeaders: filtered.videoHeaders,
            videoSizeTokens: filtered.videoSizeTokens,
            providerName: selection?.provider.displayName,
            isYoutube: isYoutube,
          );
          return;
        }
        if (!isUnreleased) {
          Provider.of<SettingsProvider>(context, listen: false)
              .analytics
              .trackMovieWatched(
                movieName: _metadata.movieName,
                movieId: _metadata.movieId,
                isAdult: _metadata.isAdult ?? 'unknown',
              );
        }

        await recommendationsFetch;
        if (!mounted) return;

        // Navigate to player with provider list for lazy loading
        debugPrint(
          '[MovieRecommendationsDebug][PLAYER_HANDOFF] '
          'movieId=${_metadata.movieId} '
          'title=${_metadata.movieName} '
          'recommendations=${_metadata.recommendations?.length ?? 0} '
          'recommendationIds=${_metadata.recommendations?.map((movie) => movie.movieId).join(',') ?? 'none'}',
        );
        handoffLoaderToPlayer<void>(
          context,
          (context) {
            debugPrint(
              '[MovieRecommendationsDebug][PLAYER_CREATED] '
              'movieId=${_metadata.movieId} '
              'recommendations=${_metadata.recommendations?.length ?? 0} '
              'recommendationsNull=${_metadata.recommendations == null} '
              'useTvPlayer=${widget.useTvPlayer}',
            );
            final player = PlayerOne(
              mediaType: MediaType.movie,
              sources: reversedVids,
              subs: subs,
              colors: [
                Theme.of(context).primaryColor,
                Theme.of(context).colorScheme.surface
              ],
              settings: settings,
              movieMetadata: _metadata,
              availableProviders:
                  videoProviders, // Pass provider list for lazy loading
              currentProviderCode: firstWorkingProviderCode, // Current provider
              scraperApiUrl: _scraperApiUrl,
              videoFormats: videoFormats,
              videoHeaders: videoHeaders,
              videoSizeTokens: videoSizeTokens,
              initialVideoLinks: movieVideoLinks ?? const [],
              initialDiagnostic: selection?.result.diagnostic,
              prefetchedProviderResults: selection?.batchResults ?? const {},
              subtitleStyle:
                  Provider.of<SettingsProvider>(context).subtitleTextStyle,
              useTvControls: widget.useTvPlayer,
              onTvPlayerExit: widget.onTvPlayerExit,
            );
            return widget.useTvPlayer ? TvPlayerScreen(child: player) : player;
          },
        );
      } else {
        if (mounted) {
          _showErrorSheet(tr('movie_vid_404'));
        }
      }
    } on Exception catch (e) {
      debugPrint('[MovieVideoLoader] Exception loading video: $e');
      if (mounted) {
        _showErrorSheet(tr('movie_vid_404'));
      }
    }
  }

  /// Focus the carousel on the first provider still being fetched so the
  /// highlight does not linger on a provider that just failed or succeeded.
  int _firstLoadingProviderIndex() {
    for (var index = 0; index < providerStates.length; index++) {
      if (providerStates[index].status == ProviderStatus.loading) {
        return index;
      }
    }
    return currentProviderIndex;
  }

  /// Shows [provider] as the one being played, once the race has chosen it.
  /// Sources later in its batch may still be answering, and would otherwise
  /// keep the focus.
  void _showSelectedProvider(VideoProvider provider) {
    if (!mounted) return;
    setState(() {
      currentProviderIndex = videoProviders.indexWhere(
        (candidate) => candidate.codeName == provider.codeName,
      );
    });
  }

  /// Races [providers] (in configured order) until one returns playable links.
  /// The first provider to answer wins; the sticky provider is preferred
  /// only inside its short window (see [ProviderLoader.loadFirstSuccessful]).
  Future<ProviderSelection?> _fetchSelection({
    required List<VideoProvider> providers,
  }) {
    final stickyCodeName = _stickyProviderCodeName;
    final stickyIndex = stickyCodeName == null
        ? -1
        : providers.indexWhere((p) => p.codeName == stickyCodeName);
    return ProviderLoader.loadFirstSuccessful(
      providers: providers,
      preferredIndex: stickyIndex == -1 ? null : stickyIndex,
      load: (provider) {
        _providerStopwatches[provider.codeName] = Stopwatch()..start();
        // Only the batch in flight shows as loading; the rest wait their turn.
        if (mounted) {
          setState(() {
            final providerIndex = providerStates.indexWhere(
              (state) => state.codeName == provider.codeName,
            );
            if (providerIndex != -1) {
              providerStates[providerIndex] = providerStates[providerIndex]
                  .copyWith(status: ProviderStatus.loading);
            }
            currentProviderIndex = _firstLoadingProviderIndex();
          });
        }
        debugPrint(
          '[MovieVideoLoader] Request provider=${provider.displayName} '
          '(${provider.codeName}), tmdbId=${_metadata.movieId}',
        );
        return ProviderLoader.loadMovieFromProvider(
          provider: provider,
          movieId: _metadata.movieId!,
          scraperApiUrl: _scraperApiUrl,
          title: _metadata.movieName,
          releaseYear: _metadata.effectiveReleaseYear,
          runtimeMinutes: _metadata.runtime,
          originalLanguage: _metadata.originalLanguage,
        );
      },
      onResult: (index, provider, result) {
        final durationMs = _providerStopwatches
                .remove(provider.codeName)
                ?.elapsedMilliseconds ??
            0;
        final providerSucceeded =
            result.success && result.videoLinks?.isNotEmpty == true;
        final diagText = result.diagnostic?.trim();
        if (!providerSucceeded && diagText != null && diagText.isNotEmpty) {
          if (widget.download) _lastDownloadDiagnostic = diagText;
          if (!_failureDiagnostics.contains(diagText)) {
            _failureDiagnostics.add(diagText);
          }
        }
        settings.analytics.trackProviderAttempt(
          mediaType: 'movie',
          contentId: _metadata.movieId,
          contentTitle: _metadata.movieName,
          provider: provider.displayName,
          purpose: widget.download ? 'download' : 'playback',
          success: providerSucceeded,
          durationMs: durationMs,
          sourceCount: result.videoLinks?.length ?? 0,
          subtitleCount: result.subtitleLinks?.length ?? 0,
          error: result.errorMessage,
        );
        final providerIndex = videoProviders.indexWhere(
          (candidate) => candidate.codeName == provider.codeName,
        );
        debugPrint(
          '[MovieVideoLoader] Response provider=${provider.displayName} '
          'success=${result.success}, links=${result.videoLinks?.length ?? 0}, '
          'subtitles=${result.subtitleLinks?.length ?? 0}, error=${result.errorMessage}',
        );
        if (mounted) {
          setState(() {
            providerStates[providerIndex] =
                providerStates[providerIndex].copyWith(
              status: providerSucceeded
                  ? ProviderStatus.success
                  : ProviderStatus.failed,
              errorMessage: result.errorMessage,
            );
            currentProviderIndex = _firstLoadingProviderIndex();
          });
        }
      },
    );
  }

  /// Leaves the loader screen and reports the failure in a bottom sheet that
  /// can push a fresh loader when the user retries.
  void _showErrorSheet(String message) {
    final navigator = Navigator.of(context);
    final metadata = _metadata;
    final download = widget.download;
    final useTvPlayer = widget.useTvPlayer;
    final onTvPlayerExit = widget.onTvPlayerExit;
    final adStage = widget.adStage;
    final diag = _failureDiagnostics.isNotEmpty
        ? _failureDiagnostics.join('\n')
        : _lastDownloadDiagnostic;
    navigator.pop();
    ReportErrorWidget.show(
      navigator.context,
      title: download ? 'Download unavailable' : null,
      error: message,
      diagnostic: diag,
      onRetry: () => navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => MovieVideoLoader(
            metadata: metadata,
            download: download,
            useTvPlayer: useTvPlayer,
            onTvPlayerExit: onTvPlayerExit,
            adStage: adStage,
          ),
        ),
      ),
    );
  }

  Future<void> _enqueueDownload({
    required Map<String, String> sources,
    required Map<String, BetterPlayerVideoFormat?> videoFormats,
    required Map<String, Map<String, String>> videoHeaders,
    required Map<String, String> videoSizeTokens,
    String? providerName,
    bool isYoutube = false,
  }) async {
    final estimatedSizes = ValueNotifier<Map<String, int?>>({
      for (final entry in videoSizeTokens.entries)
        if (_streamSizeCacheByToken.containsKey(entry.value))
          entry.key: _streamSizeCacheByToken[entry.value],
    });
    var sizePickerOpen = true;
    unawaited(StreamSizeEstimator.load(
      scraperApiUrl: _scraperApiUrl,
      tokens: videoSizeTokens,
      cacheByToken: _streamSizeCacheByToken,
      onEstimate: (token, bytes) {
        if (!sizePickerOpen) return;
        final next = Map<String, int?>.of(estimatedSizes.value);
        for (final entry in videoSizeTokens.entries) {
          if (entry.value == token) next[entry.key] = bytes;
        }
        estimatedSizes.value = next;
      },
    ));
    if (!mounted) return;
    final quality = await DownloadSelectionSheets.showResolution(
      context,
      resolutions: sources.keys.toList(),
      providerName: providerName,
      estimatedSizesListenable: estimatedSizes,
    );
    sizePickerOpen = false;
    estimatedSizes.dispose();
    if (!mounted) return;
    if (quality == null) {
      settings.analytics.trackDownload(
        action: 'resolution_selection',
        mediaType: 'movie',
        outcome: 'cancelled',
        provider: providerName,
      );
      Navigator.pop(context, false);
      return;
    }
    var url = sources[quality]!;
    var declaredFormat = videoFormats[quality];
    var downloadHeaders = videoHeaders[quality] ??
        VideoUtils.inferVideoHeaders(url) ??
        const <String, String>{};
    var format = VideoUtils.inferDownloadFormat(
      declaredFormat: declaredFormat,
      url: url,
    );

    Future<bool> refreshYoutubeSelection() async {
      final refreshed = await YouTube.refreshLinksForSources(
        [url],
        preserveLanguageLabels: YouTube.languageOfSourceKey(quality) != null,
      );
      if (refreshed == null ||
          !refreshed.success ||
          refreshed.videoLinks?.isNotEmpty != true) {
        return false;
      }
      final links = refreshed.videoLinks!;
      final targetHeight = _qualityHeight(quality);
      RegularVideoLinks? match;
      for (final link in links) {
        if (link.quality == quality) {
          match = link;
          break;
        }
      }
      if (match == null && targetHeight != null) {
        for (final link in links) {
          if (_qualityHeight(link.quality ?? '') == targetHeight) {
            match = link;
            break;
          }
        }
      }
      match ??= links.first;
      if (match.url == null || match.url!.isEmpty) return false;
      url = match.url!;
      declaredFormat = match.isDash == true
          ? BetterPlayerVideoFormat.dash
          : match.isM3U8 == true
              ? BetterPlayerVideoFormat.hls
              : null;
      downloadHeaders =
          match.headers ?? VideoUtils.inferVideoHeaders(url) ?? const {};
      format = VideoUtils.inferDownloadFormat(
        declaredFormat: declaredFormat,
        url: url,
      );
      return true;
    }

    String? selectedMuxedAudioLanguage;
    {
      final list = movieVideoLinks ?? const <RegularVideoLinks>[];
      if (list.isNotEmpty) {
        final picked = list.where((l) {
          final key = (l.server?.trim().isNotEmpty == true)
              ? '${l.server!.trim()} • ${l.quality}'
              : l.quality;
          return key == quality && l.url == url;
        }).firstOrNull ??
            list.where((l) {
              final key = (l.server?.trim().isNotEmpty == true)
                  ? '${l.server!.trim()} • ${l.quality}'
                  : l.quality;
              return key == quality;
            }).firstOrNull ??
            list.firstWhere(
              (l) => l.quality == quality,
              orElse: () => list.first,
            );
        selectedMuxedAudioLanguage = picked.effectiveMuxedAudioSpec;
      }
    }

    final posterPath = _metadata.posterPath;
    final subtitleTrack = _preferredSubtitle(movieVideoSubs);
    try {
      // Always re-resolve fresh stream URLs at download start for Travancore.
      if (isYoutube) {
        final refreshed = await refreshYoutubeSelection();
        if (!refreshed && !mounted) return;
      }
      Future<bool> runEnqueue() async {
        // Progressive files have their audio muxed in: no manifest to inspect
        // and no track to choose, so skip the sheet and keep the default.
        final audioSelection = format == 'progressive'
            ? const DownloadAudioSelection(null)
            : await DownloadSelectionSheets.chooseAudio(
                context,
                tracks: OfflineDownloadService.instance.getAudioTracks(
                  url: url,
                  format: format,
                  headers: downloadHeaders,
                  maxVideoHeight: _qualityHeight(quality),
                ),
              );
        if (!mounted) return false;
        if (audioSelection == null) {
          Navigator.pop(context, false);
          return false;
        }
        await context.read<OfflineDownloadProvider>().enqueue(
              OfflineDownloadRequest(
                id: 'movie_${_metadata.movieId}',
                url: url,
                format: format,
                title: _metadata.movieName ?? 'Movie',
                subtitle: providerName == null ? null : 'From $providerName',
                mediaType: 'movie',
                quality: quality,
                posterUrl: posterPath == null
                    ? null
                    : '${TMDB_BASE_IMAGE_URL}w500$posterPath',
                maxVideoHeight: _qualityHeight(quality),
                headers: downloadHeaders,
                audioTrack: audioSelection.track,
                muxedAudioLanguage: selectedMuxedAudioLanguage,
                contentId: _metadata.movieId,
                subtitleTrackUrl: subtitleTrack?.url,
                subtitleTrackName: subtitleTrack?.language,
                subtitleTrackHeaders: subtitleTrack?.headers ?? const {},
              ),
            );
        return true;
      }

      bool enqueued;
      try {
        enqueued = await runEnqueue();
      } catch (firstError) {
        final msg = firstError.toString();
        if (isYoutube && (msg.contains('403') || msg.contains('PREPARE_FAILED'))) {
          // One re-resolve + one retry on 403 / expired stream, no loops.
          final ok = await refreshYoutubeSelection();
          if (ok && mounted) {
            enqueued = await runEnqueue();
          } else {
            rethrow;
          }
        } else {
          rethrow;
        }
      }
      if (!enqueued || !mounted) return;
      settings.analytics.trackDownload(
        action: 'enqueue',
        mediaType: 'movie',
        outcome: 'success',
        provider: providerName,
        quality: quality,
      );
      if (mounted) {
        AdsterraPlaybackAdsService.instance.afterDownloadQueued(context);
        Navigator.pop(context, true);
      }
    } catch (error) {
      settings.analytics.trackDownload(
        action: 'enqueue',
        mediaType: 'movie',
        outcome: isAlreadyDownloaded(error) ? 'already_downloaded' : 'error',
        provider: providerName,
        quality: quality,
        error: error.toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            offlineEnqueueErrorMessage(error,
                title: _metadata.movieName ?? 'This movie'),
          ),
        ),
      );
      Navigator.pop(context, false);
    }
  }

  int? _qualityHeight(String quality) {
    final match = RegExp(r'(\d{3,4})').firstMatch(quality);
    return int.tryParse(match?.group(1) ?? '');
  }

  RegularSubtitleLinks? _preferredSubtitle(
    List<RegularSubtitleLinks>? subtitles,
  ) {
    if (subtitles == null || subtitles.isEmpty) return null;
    final preferred = settings.defaultSubtitleLanguage.toLowerCase();
    for (final subtitle in subtitles) {
      final language = subtitle.language?.toLowerCase() ?? '';
      if (subtitle.url?.isNotEmpty == true &&
          preferred.isNotEmpty &&
          (language == preferred ||
              language.startsWith(preferred) ||
              (preferred == 'en' && language.startsWith('english')))) {
        return subtitle;
      }
    }
    return subtitles.cast<RegularSubtitleLinks?>().firstWhere(
          (subtitle) => subtitle?.url?.isNotEmpty == true,
          orElse: () => null,
        );
  }

  void _addSubtitles(List<RegularSubtitleLinks>? subtitleLinks) {
    if (subtitleLinks == null || subtitleLinks.isEmpty) return;
    final preferredLang = settings.defaultSubtitleLanguage;

    for (final subLink in subtitleLinks) {
      final subLanguage = subLink.language ?? 'Unknown';
      subs.add(
        BetterPlayerSubtitlesSource(
          type: BetterPlayerSubtitlesSourceType.network,
          urls: [subLink.url ?? ''],
          name: subLanguage,
          selectedByDefault:
              subtitleMatchesPreferredLanguage(subLanguage, preferredLang),
          headers: subLink.headers,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final releaseYear = _metadata.releaseYear?.toString() ??
        _metadata.releaseDate?.split('-').first;
    final contextLine = <String>[
      if (widget.download) tr('download'),
      if (releaseYear?.isNotEmpty == true && releaseYear != '0') releaseYear!,
    ].join('  ·  ');
    return PlaybackLoadingScreen(
      title: _metadata.movieName?.trim().isNotEmpty == true
          ? _metadata.movieName!.trim()
          : tr('movie'),
      subtitle: contextLine,
      backdropPath: _metadata.backdropPath,
      posterPath: _metadata.posterPath,
      providers: providerStates,
      currentProviderIndex: currentProviderIndex,
    );
  }

  Future<void> _fetchMovieRecommendations() async {
    final movieId = _metadata.movieId;
    final isProxyEnabled =
        Provider.of<SettingsProvider>(context, listen: false).enableProxy;
    final proxyUrl =
        Provider.of<AppDependencyProvider>(context, listen: false).tmdbProxy;
    final language = settings.appLanguage;
    debugPrint(
      '[MovieRecommendationsDebug][FETCH_START] '
      'movieId=$movieId language=$language '
      'proxyEnabled=$isProxyEnabled proxyConfigured=${proxyUrl.isNotEmpty} '
      'mounted=$mounted',
    );
    if (movieId == null) {
      debugPrint(
        '[MovieRecommendationsDebug][FETCH_SKIPPED] reason=missing_movie_id',
      );
      return;
    }

    final recommendations = await _loadRecommendations(
      movieId: movieId,
      isProxyEnabled: isProxyEnabled,
      proxyUrl: proxyUrl,
      language: language,
    );
    _metadata.recommendations = recommendations;
    debugPrint(
      '[MovieRecommendationsDebug][METADATA_SET] '
      'movieId=$movieId count=${recommendations.length} '
      'items=${recommendations.map((movie) => '${movie.movieId}:${movie.title}').join(' | ')}',
    );

    // Set the movie change callback
    _metadata.onMovieChange = (int movieId) async {
      // This will be called from the player when user selects a movie
    };
  }

  /// Fetches P1 (recommendations), P2 (similar), movie details, and credits in
  /// parallel, then P3 (language + genre) and P4 (top-5 billed cast) discover
  /// pools, ranking by language > genre > cast and capping at 10 (Beta 162 Fix 5).
  Future<List<MovieRecommendation>> _loadRecommendations({
    required int movieId,
    required bool isProxyEnabled,
    required String proxyUrl,
    required String language,
  }) async {
    Future<MovieDetails?> loadDetailsQuietly() async {
      try {
        return await fetchMovieDetails(
          Endpoints.movieDetailsUrl(movieId, language),
          isProxyEnabled,
          proxyUrl,
        );
      } catch (_) {
        return null;
      }
    }

    Future<Credits?> loadCreditsQuietly() async {
      try {
        return await fetchCredits(
          Endpoints.getCreditsUrl(movieId, language),
          isProxyEnabled,
          proxyUrl,
        );
      } catch (_) {
        return null;
      }
    }

    final initial = await Future.wait<Object?>([
      _fetchRecommendationList(
        label: 'recommendations',
        endpoint:
            '${Endpoints.getMovieRecommendations(movieId, 1, language)}&include_adult=${settings.isAdult}',
        isProxyEnabled: isProxyEnabled,
        proxyUrl: proxyUrl,
      ),
      _fetchRecommendationList(
        label: 'similar',
        endpoint:
            '${Endpoints.getSimilarMovies(movieId, 1, language)}&include_adult=${settings.isAdult}',
        isProxyEnabled: isProxyEnabled,
        proxyUrl: proxyUrl,
      ),
      loadDetailsQuietly(),
      loadCreditsQuietly(),
    ]);

    final p1 = (initial[0] as List<Movie>).take(20).toList(growable: false);
    final p2 = (initial[1] as List<Movie>).take(20).toList(growable: false);
    final details = initial[2] as MovieDetails?;
    final credits = initial[3] as Credits?;

    final origLang = (details?.originalLanguage?.trim().isNotEmpty == true
            ? details!.originalLanguage!.trim()
            : (_metadata.originalLanguage?.trim() ?? ''))
        .toLowerCase();
    final genreIds = details?.genreIds ?? const <int>[];
    final castIds = topBilledCastIds(credits);

    final discover = await Future.wait<List<Movie>>([
      if (origLang.isNotEmpty && genreIds.isNotEmpty)
        _fetchRecommendationList(
          label: 'lang_genre',
          endpoint: Endpoints.discoverRelatedMoviesUrl(
            language,
            page: 1,
            includeAdult: settings.isAdult,
            originalLanguage: origLang,
            genreIds: genreIds,
          ),
          isProxyEnabled: isProxyEnabled,
          proxyUrl: proxyUrl,
        )
      else
        Future<List<Movie>>.value(const <Movie>[]),
      if (castIds.isNotEmpty)
        _fetchRecommendationList(
          label: 'cast',
          endpoint: Endpoints.discoverRelatedMoviesUrl(
            language,
            page: 1,
            includeAdult: settings.isAdult,
            castIds: castIds,
          ),
          isProxyEnabled: isProxyEnabled,
          proxyUrl: proxyUrl,
        )
      else
        Future<List<Movie>>.value(const <Movie>[]),
    ]);

    final p3 = discover[0].take(20).toList(growable: false);
    final p4 = discover[1].take(20).toList(growable: false);

    final currentReleaseYear = parseReleaseYear(details?.releaseDate) ??
        parseReleaseYear(_metadata.releaseDate) ??
        ((_metadata.releaseYear != null && _metadata.releaseYear! > 0)
            ? _metadata.releaseYear
            : null);

    final ranked = mergeAndRankMovies(
      currentMovieId: movieId,
      recommendationsPool: p1,
      similarPool: p2,
      languageGenrePool: p3,
      castPool: p4,
      currentOriginalLanguage: origLang.isNotEmpty ? origLang : null,
      currentGenreIds: genreIds.toSet(),
      currentReleaseYear: currentReleaseYear,
      cap: 10,
    );
    return ranked
        .map(
          (entry) => MovieRecommendation.fromMovie(
            entry.movie,
            castMatch: entry.castMatch,
          ),
        )
        .toList(growable: false);
  }

  Future<List<Movie>> _fetchRecommendationList({
    required String label,
    required String endpoint,
    required bool isProxyEnabled,
    required String proxyUrl,
  }) async {
    try {
      final movies = await fetchMovies(
        endpoint,
        isProxyEnabled,
        proxyUrl,
        debugLabel: 'MovieRecommendationsDebug',
      );
      debugPrint(
        '[MovieRecommendationsDebug][FETCH_RESULT] '
        'label=$label rawCount=${movies.length} '
        'rawIds=${movies.take(10).map((movie) => movie.id).join(',')}',
      );
      return movies;
    } catch (error, stackTrace) {
      // A failed list is not fatal; the other list (or an empty result) is used.
      debugPrint(
        '[MovieRecommendationsDebug][FETCH_FAILED] '
        'label=$label type=${error.runtimeType} error=$error',
      );
      debugPrintStack(
        label: '[MovieRecommendationsDebug][FETCH_FAILED_STACK]',
        stackTrace: stackTrace,
      );
      return const <Movie>[];
    }
  }
}
