import 'package:flixquest/widgets/adsterra_playback_gate.dart';
import 'package:flixquest/models/adsterra_playback_ads_config.dart';
import 'package:flixquest/services/adsterra_playback_ads_service.dart';
import 'package:flixquest/widgets/playback_action.dart';
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/models/tv_stream_metadata.dart';
import 'package:flixquest/models/wellness.dart';
import 'package:flixquest/provider/wellness_provider.dart';
import 'package:flixquest/models/offline_download.dart';

import '../../models/movie_stream_metadata.dart';
import '../../models/provider_video_source.dart';
import '../../video_providers/names.dart';
import '../../services/decoder_capabilities.dart';
import '../../video_providers/youtube.dart';
import '../../services/aoneroom_playback_proxy.dart';
import '../../video_providers/provider_loader.dart';
import '../../video_providers/common.dart';
import '../../functions/video_utils.dart';
import '../../functions/episode_still.dart';
import '../../functions/network.dart';
import '../../functions/player_subtitle_configuration.dart';
import '../../functions/player_buffering_configuration.dart';
import '../../functions/language_names.dart';
import '../../functions/player_recent_checkpoint.dart';
import '../../functions/player_monitor_log.dart';
import '../../functions/travancore_watchdog.dart';
import '../../functions/subtitle_options.dart';
import '/constants/app_constants.dart';
import '/widgets/common_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:better_player_plus/better_player_plus.dart';
import '../../functions/function.dart';
import '../../widgets/liquid_glass.dart';
import '../../provider/settings_provider.dart';
import '../../provider/offline_download_provider.dart';
import '../../provider/app_dependency_provider.dart';
import '../../constants/api_constants.dart';
import '../../api/endpoints.dart';
import '../../ui_components/app_ui_components.dart';
import '../../services/stream_intro_service.dart';
import '../../services/introdb_service.dart';
import '../../services/offline_download_service.dart';
import '../../services/playback_preference_store.dart';
import '../../services/playback_prefs_sync_service.dart';
import '../../services/playback_wake_lock.dart';
import '../../services/stream_size_estimator.dart';
import '../movie/movie_video_loader.dart';
import '../tv/tv_video_loader.dart';
import 'player/player_data_management.dart';
import 'player/player_background_save.dart';
import 'player/player_preroll_ad.dart';
import 'player/player_completion_detector.dart';
import 'player/tv_subtitle_timing_panel.dart';
import 'player/player_subtitle_timing_sheet.dart';
import 'player/player_external_subtitles.dart';
import 'player/player_local_subtitles.dart';
import 'player/player_episode_selection.dart';
import 'player/player_movie_recommendations.dart';
import 'player/player_next_episode_policy.dart';
import 'player/player_sheet_ui.dart';
import 'player/player_feedback_ui.dart';
import 'player/stream_feedback_prompt.dart';
import '../../services/stream_feedback_session.dart';
import '../../services/stream_feedback_service.dart';
import '../../services/automatic_stream_report.dart';
import '../../services/streaming_dnd_service.dart';
import '../../design/app_tokens.dart';
import 'player/player_watch_page.dart';
import 'player/player_strings.dart';
import 'download_selection_sheets.dart';

/// Orders [activeSources] for [targetLanguage] with [currentResolutionKey]'s
/// quality first (preserving the viewer's chosen resolution), followed by the
/// remaining qualities in descending resolution order for the setup ladder.
@visibleForTesting
Map<String, String> orderLanguageSwitchSources({
  required Map<String, String> activeSources,
  required String targetLanguage,
  String? currentResolutionKey,
}) {
  final targetEntries = <MapEntry<String, String>>[
    for (final entry in activeSources.entries)
      if (YouTube.languageOfSourceKey(entry.key) == targetLanguage) entry,
  ];
  if (targetEntries.isEmpty) return const <String, String>{};
  final currentQualityLabel = currentResolutionKey != null
      ? YouTube.stripLanguageFromSourceKey(currentResolutionKey).toLowerCase()
      : null;
  final pickIdx = currentQualityLabel == null
      ? 0
      : targetEntries.indexWhere(
          (e) =>
              YouTube.stripLanguageFromSourceKey(e.key).toLowerCase() ==
              currentQualityLabel,
        );
  final resolvedPickIdx = pickIdx >= 0 ? pickIdx : 0;
  final ordered = <String, String>{
    targetEntries[resolvedPickIdx].key: targetEntries[resolvedPickIdx].value,
  };
  final rest = <MapEntry<String, String>>[
    for (var i = 0; i < targetEntries.length; i++)
      if (i != resolvedPickIdx) targetEntries[i],
  ]..sort((a, b) {
      final ah = VideoUtils.videoQualityHeight(a.key) ?? 0;
      final bh = VideoUtils.videoQualityHeight(b.key) ?? 0;
      return bh.compareTo(ah);
    });
  for (final e in rest) {
    ordered[e.key] = e.value;
  }
  return ordered;
}

/// Proxies eligible Aoneroom/Hakunaymatata MP4 sources per-entry while leaving
/// mixed HLS or non-Aoneroom sources direct with their original headers.
@visibleForTesting
Future<
    ({
      Map<String, String> sources,
      Map<String, Map<String, String>> headers,
      bool anyProxied,
      bool bindFailed,
    })> proxyAoneroomPlaybackSources({
  required String? providerCode,
  required Map<String, String> sources,
  Map<String, Map<String, String>> headers = const {},
  AoneroomPlaybackProxy? proxyOverride,
}) async {
  final proxy = proxyOverride ?? AoneroomPlaybackProxy.instance;
  final proxied = <String, String>{};
  final outHeaders = <String, Map<String, String>>{};
  var anyProxied = false;
  var bindFailed = false;
  for (final entry in sources.entries) {
    final url = entry.value.trim();
    final entryHeaders = headers[entry.key];
    final ua = entryHeaders?['User-Agent'] ??
        entryHeaders?['user-agent'] ??
        (headers.values.isNotEmpty
            ? (headers.values.first['User-Agent'] ??
                headers.values.first['user-agent'])
            : null);
    if (shouldProxyAoneroomSource(providerCode: providerCode, url: url)) {
      try {
        proxied[entry.key] = await proxy.registerUrl(url, userAgent: ua);
        anyProxied = true;
        // Per-entry header clearing: proxied entries do not send direct Cookie/Referer.
        continue;
      } catch (_) {
        bindFailed = true;
      }
    }
    proxied[entry.key] = entry.value;
    if (entryHeaders != null) {
      outHeaders[entry.key] = entryHeaders;
    }
  }
  return (
    sources: proxied,
    headers: outHeaders,
    anyProxied: anyProxied,
    bindFailed: bindFailed,
  );
}

/// Formats safe audio-switch diagnostics (`switch=<lang>:ok|fail ...`).
@visibleForTesting
String buildLanguageSwitchDiag({
  required String language,
  required bool ok,
  required bool proxied,
  String? proxyDiag,
  String? errorDiag,
}) {
  final parts = <String>[
    'switch=$language:${ok ? 'ok' : 'fail'}',
    'proxy=${proxied ? 'on' : 'off'}',
    'url_class=${proxied ? 'proxy' : 'direct'}',
    if (proxyDiag != null && proxyDiag.trim().isNotEmpty) proxyDiag.trim(),
    if (errorDiag != null && errorDiag.trim().isNotEmpty) errorDiag.trim(),
  ];
  return parts.join(' ');
}

class PlayerOne extends StatefulWidget {
  const PlayerOne(
      {required this.sources,
      required this.subs,
      required this.colors,
      required this.settings,
      this.movieMetadata,
      this.tvMetadata,
      required this.mediaType,
      required this.subtitleStyle,
      this.onEpisodeChange, // Callback for when user selects a different episode
      this.availableProviders, // Provider metadata for lazy loading
      this.currentProviderCode, // Current provider code
      this.initialPlaybackPosition, // For preserving position on provider switch
      this.scraperApiUrl = '',
      this.videoFormats,
      this.videoHeaders = const {},
      this.videoSizeTokens = const {},
      this.initialVideoLinks = const [],
      this.initialDiagnostic,
      this.prefetchedProviderResults = const {},
      this.useTvControls = false,
      this.onTvPlayerExit,
      super.key});
  final Map<String, String> sources;
  final List<BetterPlayerSubtitlesSource> subs;
  final List<Color> colors;
  final SettingsProvider settings;
  final MovieStreamMetadata? movieMetadata;
  final TVStreamMetadata? tvMetadata;
  final MediaType? mediaType;
  final String? subtitleStyle;
  final Function(int episodeId, int episodeNumber, int seasonNumber)?
      onEpisodeChange;
  final List<VideoProvider>?
      availableProviders; // Changed to VideoProvider list
  final String? currentProviderCode;
  final Duration? initialPlaybackPosition;
  final String scraperApiUrl;
  final Map<String, BetterPlayerVideoFormat?>? videoFormats;
  final Map<String, Map<String, String>> videoHeaders;
  final Map<String, String> videoSizeTokens;
  final List<RegularVideoLinks> initialVideoLinks;
  final String? initialDiagnostic;
  final Map<String, Future<ProviderLoaderResult>> prefetchedProviderResults;
  final bool useTvControls;
  final VoidCallback? onTvPlayerExit;

  @override
  State<PlayerOne> createState() => _PlayerOneState();
}

/// Builds the download request for the currently playing title.
///
/// Extracted verbatim from [_PlayerOneState._downloadFromCurrentProvider]
/// so the episode-id wiring is unit-testable: the player surface itself
/// (resolution/audio sheets, BetterPlayer) is not. The only addition over
/// the inline construction is `episodeId` for episodes — the TMDB episode
/// id from [TVStreamMetadata] — which is what lets an offline-first
/// episode key a synced resume row (see `mirroredEpisodeRow`). Movies
/// carry no episode id. A null episode id (metadata without one) falls
/// back to no synced row, exactly like a pre-beta64 download.
@visibleForTesting
OfflineDownloadRequest buildPlayerDownloadRequest({
  required String url,
  required String format,
  required String quality,
  required bool isMovie,
  required MovieStreamMetadata? movie,
  required TVStreamMetadata? episode,
  required int season,
  required int episodeNumber,
  required String? posterPath,
  required int? maxVideoHeight,
  required Map<String, String> headers,
  required OfflineAudioTrack? audioTrack,
  required String? subtitleTrackUrl,
  required String? subtitleTrackName,
  required Map<String, String> subtitleTrackHeaders,
  required String? providerName,
  String? muxedAudioLanguage,
}) {
  return OfflineDownloadRequest(
    id: isMovie
        ? 'movie_${movie!.movieId}'
        : 'tv_${episode!.tvId}_s${season}_e$episodeNumber',
    url: url,
    format: format,
    title: isMovie
        ? movie?.movieName ?? 'Movie'
        : episode?.seriesName ?? 'TV episode',
    subtitle: isMovie
        ? 'From $providerName'
        : 'S${season.toString().padLeft(2, '0')} • '
            'E${episodeNumber.toString().padLeft(2, '0')} '
            '${episode?.episodeName ?? ''} • $providerName',
    mediaType: isMovie ? 'movie' : 'episode',
    quality: quality,
    posterUrl: posterPath == null
        ? null
        : '${TMDB_BASE_IMAGE_URL}w500$posterPath',
    maxVideoHeight: maxVideoHeight,
    headers: headers,
    audioTrack: audioTrack,
    muxedAudioLanguage: muxedAudioLanguage,
    contentId: isMovie ? movie?.movieId : episode?.tvId,
    seasonNumber: isMovie ? null : season,
    episodeNumber: isMovie ? null : episodeNumber,
    episodeId: isMovie ? null : episode?.episodeId,
    stillUrl: isMovie
        ? null
        : episodeStillUrl(
            episode,
            season: season,
            episodeNumber: episodeNumber,
          ),
    subtitleTrackUrl: subtitleTrackUrl,
    subtitleTrackName: subtitleTrackName,
    subtitleTrackHeaders: subtitleTrackHeaders,
  );
}

class _PlayerOneState extends State<PlayerOne> with WidgetsBindingObserver {
  late final StreamingDndSession _streamingDnd;
  late BetterPlayerController _betterPlayerController;
  bool _betterPlayerControllerInitialized = false;
  bool _playerConfigured = false;
  final StreamIntroService _introService = StreamIntroService();
  final IntroDbService _introDbService = IntroDbService();
  final BetterPlayerTvControlsController _tvControlsController =
      BetterPlayerTvControlsController();
  late BetterPlayerControlsConfiguration betterPlayerControlsConfiguration;
  late BetterPlayerBufferingConfiguration betterPlayerBufferingConfiguration;
  final PlayerDataManagement _dataManagement = PlayerDataManagement();
  final PlayerExternalSubtitles _externalSubtitles = PlayerExternalSubtitles();
  final PlayerLocalSubtitles _localSubtitles = PlayerLocalSubtitles();
  late final PlayerEpisodeSelection _episodeSelection;
  final PlayerMovieRecommendations _movieRecommendations =
      PlayerMovieRecommendations();
  late final List<EpisodeMetadata> _contentMenuEpisodes;
  late final List<SeasonMetadata> _contentMenuSeasons;
  int duration = 0;
  final _feedbackSession = StreamFeedbackSession();
  final _automaticStreamReport = AutomaticStreamReport();
  final _feedbackConnection = StreamFeedbackConnection();
  bool _exitingPlayer = false;
  String _automaticReportEndReason = 'route_disposed';
  int _feedbackSourceSwitches = 0;

  final GlobalKey _betterPlayerKey = GlobalKey();

  int totalMinutesWatched = 0;
  bool isVideoPaused = false;

  int playbackDurationInSeconds = 0;
  Timer? _durationTimer;
  // ignore: unused_field
  Timer? _resetTimer;

  // For next episode button
  bool _showNextEpisodeButton = false;
  bool _nextEpisodeButtonDismissed = false;
  bool _preRollActive = false;

  /// The video ad playing as the pre-roll, if any. Its timeline is separate
  /// from the content's: progress, subtitles and resume points ignore it.
  late final PlayerPrerollAd _prerollAd =
      PlayerPrerollAd(television: widget.useTvControls);

  /// A recently-watched save requested during the pre-roll, when the player's
  /// position belongs to the ad. It runs once the content starts.
  bool _recentInsertPending = false;

  /// Between the end of a pre-roll and the content's own initialized event.
  /// The content's duration is unknown until then; nothing may measure the
  /// content's position against a duration in the meantime.
  bool _awaitingContentAfterPreRoll = false;
  IntroDbTimings _introDbTimings = IntroDbTimings.empty;
  IntroDbSegment? _activeIntroDbSegment;
  final Set<String> _skippedIntroDbSegments = <String>{};
  bool _introDbLoading = false;
  bool _introDbCreditsActive = false;
  int _introDbRequestId = 0;
  bool _introDbLookupComplete = false;
  bool _introDbLookupSettled = false;
  bool _playbackCompletionHandled = false;
  final PlayerCompletionDetector _completionDetector = PlayerCompletionDetector(
    stalledEndTolerance: const Duration(seconds: 12),
    requiredStableSamples: 3,
  );
  Timer? _progressCheckTimer;
  OverlayEntry? _nextEpisodeOverlay;

  /// The phone's next-episode card: which episode it offers, and the count
  /// once the episode has ended (null while it is only a teaser).
  EpisodeMetadata? _phoneNextEpisode;
  int? _phoneNextEpisodeCountdown;
  Timer? _phoneNextEpisodeTimer;
  bool _playerControlsVisible = false;

  /// Picture in Picture shows the video alone, so the next-episode card
  /// steps aside while it is open.
  bool _inPictureInPicture = false;
  String? _lastNextEpisodeDebugSignature;
  Timer? _tvNextEpisodeTimer;
  EpisodeMetadata? _tvNextEpisode;
  int? _tvNextEpisodeCountdown;
  int _tvNextEpisodeCountdownTotal = 10;

  /// The prompt came up at the credits rather than the end, so declining it
  /// means watching them.
  bool _tvNextEpisodeAtCredits = false;
  _TvPlayerMenuData? _tvMenu;
  bool _tvSubtitleTimingOpen = false;
  int? _portraitBrowsedSeasonNumber;
  bool _portraitSeasonLoading = false;
  bool _startingContent = false;
  OverlayEntry? _contentSwitchLoading;
  Orientation? _lastScreenOrientation;
  bool _landscapeFullscreenRequestPending = false;

  late SettingsProvider settings;

  // Provider switching
  bool _isSwitchingProvider = false;
  late String? _currentProviderCode; // Track current provider
  final Map<String, ProviderVideoSource> _loadedProviders =
      {}; // Cache loaded providers
  late final Map<String, Future<ProviderLoaderResult>> _providerResults;
  final Map<String, List<RegularVideoLinks>> _rawVideoLinksByProvider = {};
  late Map<String, String> _activeSources;

  /// The language version (Malayalam, Hindi, ...) the viewer picked in the
  /// Sound menu; null until they pick one.
  String? _activeLanguage;
  int _languageSwitchGeneration = 0;
  final List<BetterPlayerOverflowMenuItem> _quickActions =
      <BetterPlayerOverflowMenuItem>[];
  late List<BetterPlayerSubtitlesSource> _activeSubtitles;
  late Map<String, BetterPlayerVideoFormat?>? _activeVideoFormats;
  late Map<String, Map<String, String>> _activeVideoHeaders;
  late Map<String, String> _activeVideoSizeTokens;
  final Map<String, int?> _streamSizeCacheByToken = {};
  final Set<String> _loadingProviders =
      {}; // Track which providers are being loaded
  final Map<String, String> _providerErrors = {};
  final Map<String, String> _providerDiagnostics = {};
  final Map<String, ProviderDiagMeta> _providerDiagMeta = {};

  String? _effectiveProviderDiagnostic(String providerCode) {
    final base = _providerDiagnostics[providerCode];
    final pidMap = _betterPlayerControllerInitialized
        ? _betterPlayerController.lastPidMapMode
        : null;
    if (providerCode == _currentProviderCode &&
        pidMap != null &&
        pidMap.isNotEmpty) {
      if (base == null || base.isEmpty) return 'pidmap=$pidMap';
      if (!base.contains('pidmap=')) return '$base pidmap=$pidMap';
    }
    return base;
  }

  String _copyPayloadForProvider(String providerCode) {
    final meta = _providerDiagMeta[providerCode];
    final hasError = _providerErrors.containsKey(providerCode);
    final status = meta?.status ??
        (hasError
            ? 'error'
            : (providerCode == _currentProviderCode ? 'playing' : 'ready'));
    final stage = meta?.stage ??
        (providerCode == _currentProviderCode ? 'initial' : 'unknown');
    final title = widget.mediaType == MediaType.movie
        ? widget.movieMetadata?.movieName
        : widget.tvMetadata?.seriesName;
    final year = widget.mediaType == MediaType.movie
        ? widget.movieMetadata?.releaseYear
        : null;
    final tmdbId = widget.mediaType == MediaType.movie
        ? widget.movieMetadata?.movieId
        : widget.tvMetadata?.tvId;
    return buildProviderDiagCopy(
      providerName: _providerDisplayName(providerCode),
      providerCode: providerCode,
      status: status,
      stage: stage,
      elapsedMs: meta?.elapsedMs,
      title: title,
      year: year,
      tmdbId: tmdbId,
      diagnostic: _effectiveProviderDiagnostic(providerCode),
      exceptionClass: meta?.exceptionClass,
    );
  }
  late final DateTime _analyticsSessionStartedAt;
  late final String _analyticsSessionId;
  late final WellnessPlaybackTracker _wellnessTracker;
  DateTime? _lastWellnessCheckpointAt;
  /// Last periodic Continue Watching checkpoint: when the last progress
  /// save ran and the position it saved. The 1-second monitor only writes
  /// when playback has actually advanced since then, so a straight-through
  /// watch still lands in Continue Watching without a save every tick.
  /// Reset whenever new content starts (see the two
  /// `_playbackCompletionHandled = false` sites below).
  DateTime? _lastRecentSaveAt;
  int? _lastRecentSavePositionMs;
  DateTime? _lastYouTubeSourceReadyAt;
  bool _playingYoutubeAdaptive = false;
  bool _hasYoutubeMuxedFallback = false;
  bool _youtubePlayingIntent = true;
  String? _youtubeCurrentResolutionKey;
  String? _youtubeAdaptiveQualityLabel;
  bool _fallingBackToYoutubeMuxed = false;
  bool _fallingBackYoutubeDecoder = false;
  bool _attemptedTravancoreFallthrough = false;
  String? _lastPlaybackDiagnostic;
  final Set<String> _youtubeDecoderFailedKeys = <String>{};
  DecoderCapabilities _decoderCapabilities = DecoderCapabilities.conservative;
  Duration _lastYoutubeMuxedPosition = Duration.zero;
  final TravancoreWatchdog _youtubeWatchdog = TravancoreWatchdog();
  Timer? _youtubeWatchdogTimer;
  /// Beta120 diagnostics: throttle for the playback-monitor state lines
  /// and early-return reasons (see `PlaybackMonitorLog`).
  final _monitorLog = PlaybackMonitorLog();
  DateTime? _analyticsPlayingStartedAt;
  DateTime? _analyticsBufferingStartedAt;
  int _analyticsWatchedMs = 0;
  int _analyticsBufferingMs = 0;
  int _analyticsBufferCount = 0;
  int _analyticsProviderSwitchCount = 0;
  int _analyticsInitializationCount = 0;
  bool _analyticsWasPlayingBeforeBuffering = false;
  String? _lastAnalyticsError;
  DateTime? _lastAnalyticsErrorAt;
  late final AppDependencyProvider _appDependencies;
  int? _occasionalEffectsSuppressionId;

  /// The viewer's per-title audio/quality picks, remembered across sessions.
  final PlaybackPreferenceStore _playbackPrefs = PlaybackPreferenceStore();

  /// The quality height the player itself last applied (global default or a
  /// restored pick), so the changedTrack listener can tell a manual pick —
  /// the one worth remembering — apart from its own applies.
  int? _lastAppliedQualityHeight;

  /// Cross-device audio-language sync (language only; quality stays
  /// local). Constructing it touches no Firebase: the first real cloud
  /// call resolves it, and every call degrades to local-only on failure.
  final PlaybackPrefsSyncService _playbackPrefsSync =
      PlaybackPrefsSyncService.instance;

  /// True only while [_applySavedPlaybackPreferences] is applying a
  /// restored pick via setAudioTrack. The changedAudioTrack event fires
  /// synchronously inside that call, so the handler can tell a restore
  /// apart from a genuine pick: a restore must neither re-stamp the
  /// pick with "now" (which would let it beat a newer pick from
  /// another device) nor push it back to the cloud.
  bool _restoringSavedAudio = false;
  bool _appliedOriginalAudioDefault = false;
  bool _savedOrManualAudioApplied = false;
  bool _isContentMenuOpen = false;

  @override
  void initState() {
    unawaited(ProviderDiag.refreshNetworkLabel());
    _feedbackConnection.start();
    settings = Provider.of<SettingsProvider>(context, listen: false);
    _streamingDnd =
        StreamingDndSession(settings, television: widget.useTvControls);
    _currentProviderCode = widget.currentProviderCode; // Initialize from widget
    final initialProviderCode = widget.currentProviderCode;
    final initialDiag = widget.initialDiagnostic?.trim();
    if (initialProviderCode != null) {
      if (initialDiag != null && initialDiag.isNotEmpty) {
        _providerDiagnostics[initialProviderCode] = initialDiag;
      }
      _providerDiagMeta[initialProviderCode] = const ProviderDiagMeta(
        status: 'ok',
        stage: 'initial',
      );
    }
    ProviderDiag.log(
      provider: initialProviderCode ?? '-',
      step: 'player_init',
      detail: 'gate=${ProviderDiag.showBetaProviderDiagnostics} '
          'hasInitialDiag=${initialDiag != null && initialDiag.isNotEmpty}',
    );
    _providerResults = Map.of(widget.prefetchedProviderResults);
    for (final entry in _providerResults.entries) {
      final sw = Stopwatch()..start();
      unawaited(
        entry.value.then((res) {
          sw.stop();
          final diag = res.diagnostic?.trim();
          final ok = res.success && (res.videoLinks?.isNotEmpty ?? false);
          if (!mounted) return;
          setState(() {
            if (diag != null && diag.isNotEmpty) {
              _providerDiagnostics[entry.key] = diag;
            }
            _providerDiagMeta[entry.key] = ProviderDiagMeta(
              status: ok ? 'prefetch_ok' : 'prefetch_fail',
              stage: 'prefetch',
              elapsedMs: sw.elapsedMilliseconds,
            );
            if (!ok) {
              _providerErrors[entry.key] ??=
                  (ProviderDiag.showBetaProviderDiagnostics &&
                          diag != null &&
                          diag.isNotEmpty)
                      ? diag
                      : (res.errorMessage ?? tr('movie_vid_404'));
            }
          });
        }).catchError((Object e) {
          sw.stop();
          final errClass = ProviderDiag.classifyError(e);
          if (!mounted) return;
          setState(() {
            _providerDiagMeta[entry.key] = ProviderDiagMeta(
              status: 'prefetch_err',
              stage: 'prefetch',
              elapsedMs: sw.elapsedMilliseconds,
              exceptionClass: errClass,
            );
            _providerDiagnostics[entry.key] ??=
                'stage=prefetch exception=$errClass';
          });
        }),
      );
    }
    _activeSources = Map.of(widget.sources);
    _activeSubtitles = List.of(widget.subs);
    _activeVideoFormats =
        widget.videoFormats == null ? null : Map.of(widget.videoFormats!);
    _activeVideoHeaders = Map.of(widget.videoHeaders);
    _activeVideoSizeTokens = Map.of(widget.videoSizeTokens);
    if (initialProviderCode != null && widget.initialVideoLinks.isNotEmpty) {
      _rawVideoLinksByProvider[initialProviderCode] =
          List.of(widget.initialVideoLinks);
    }
    if (widget.mediaType == MediaType.movie) {
      final metadata = widget.movieMetadata;
      final recommendations = metadata?.recommendations;
      debugPrint(
        '[MovieRecommendationsDebug][PLAYER_INIT] '
        'movieId=${metadata?.movieId} '
        'title=${metadata?.movieName} '
        'metadataCount=${recommendations?.length ?? 0} '
        'ids=${recommendations?.map((movie) => movie.movieId).join(',') ?? ''}',
      );
    }
    _contentMenuEpisodes = List<EpisodeMetadata>.of(
      widget.tvMetadata?.seasonEpisodes ?? const <EpisodeMetadata>[],
    );
    _contentMenuSeasons = List<SeasonMetadata>.of(
      widget.tvMetadata?.allSeasons ?? const <SeasonMetadata>[],
    );
    super.initState();
    unawaited(DecoderCapabilities.load().then((caps) {
      if (mounted) _decoderCapabilities = caps;
    }));
    _appDependencies =
        Provider.of<AppDependencyProvider>(context, listen: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _occasionalEffectsSuppressionId != null) return;
      _occasionalEffectsSuppressionId =
          _appDependencies.suppressOccasionalEffects();
    });
    _analyticsSessionStartedAt = DateTime.now();
    _analyticsSessionId =
        '${_analyticsSessionStartedAt.microsecondsSinceEpoch}-${identityHashCode(this)}';
    _wellnessTracker = WellnessPlaybackTracker(
      id: _analyticsSessionId,
      createdAt: _analyticsSessionStartedAt,
    );

    // Initialize episode selection with current season
    _episodeSelection = PlayerEpisodeSelection(widget.tvMetadata?.seasonNumber);
    _syncQuickActions();

    WidgetsBinding.instance.addObserver(this);
    // Playback owns the screen for the whole session on both surfaces. Better
    // Player only holds a wakelock inside its own fullscreen route, which TV
    // playback never enters.
    PlaybackWakeLock.instance.hold(this);
    betterPlayerBufferingConfiguration = buildPlayerBufferingConfiguration(
      maximumDurationMs: widget.settings.defaultMaxBufferDuration,
      television: widget.useTvControls,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_playerConfigured) {
      _playerConfigured = true;
      _initializePlayerController(LiquidGlass.accentOf(context));
    }
  }

  void _initializePlayerController(Color accentColor) {
    final hasEpisodeSelection =
        widget.mediaType == MediaType.tvShow && _contentMenuEpisodes.isNotEmpty;
    final hasMovieRecommendations = widget.mediaType == MediaType.movie &&
        (widget.movieMetadata?.recommendations?.isNotEmpty ?? false);
    debugPrint(
      '[PlayerContentMenu] configure '
      'mediaType=${widget.mediaType} '
      'useTvControls=${widget.useTvControls} '
      'episodes=${widget.tvMetadata?.seasonEpisodes?.length ?? 0} '
      'recommendations=${widget.movieMetadata?.recommendations?.length ?? 0} '
      'episodeButton=$hasEpisodeSelection '
      'recommendationsButton=$hasMovieRecommendations',
    );
    betterPlayerControlsConfiguration = BetterPlayerControlsConfiguration(
        // Gesture controls configuration
        gestureConfiguration: BetterPlayerGestureConfiguration(
          enableVolumeSwipe: !widget.useTvControls,
          enableBrightnessSwipe: !widget.useTvControls,
          enableSeekSwipe: !widget.useTvControls,
          enableDoubleTapSeek: !widget.useTvControls,
          fastHoldSpeed:
              widget.useTvControls || widget.settings.fastHoldSpeed <= 0
                  ? null
                  : widget.settings.fastHoldSpeed,
          slowHoldSpeed:
              widget.useTvControls || widget.settings.slowHoldSpeed <= 0
                  ? null
                  : widget.settings.slowHoldSpeed,
          volumeSwipeSensitivity: 0.5,
          brightnessSwipeSensitivity: 0.5,
          seekSwipeSensitivity: 1.0,
        ),
        onFullScreenChange: _saveRecentProgress,
        enableFullscreen: true,
        enableEpisodeSelection: hasEpisodeSelection,
        // Open immediately: addPostFrameCallback does not request a frame and
        // can leave these controls unresponsive while playback is idle.
        onEpisodeListTap: () {
          debugPrint('[PlayerContentMenu] episodes control tapped');
          unawaited(_openEpisodeList());
        },
        enableMovieRecommendations: hasMovieRecommendations,
        onMovieRecommendationsTap: () {
          debugPrint('[PlayerContentMenu] recommendations control tapped');
          unawaited(_openMovieRecommendations());
        },
        enableNextEpisodeButton: widget.mediaType == MediaType.tvShow &&
            widget.settings.enableNextEpisodeButton,
        introDbSkipButtonBuilder: _buildIntroDbSkipButton,
        preRollOverlayBuilder: _buildPrerollOverlay,
        introDbSkipAvailable: _canSkipIntroDbSegment,
        onIntroDbSkip: _skipActiveIntroDbSegment,
        // The native MediaRouteButton currently crashes on some Android
        // devices when its platform-view background resolves to transparent.
        enableCast: false,
        name: widget.mediaType == MediaType.movie
            ? widget.movieMetadata!.movieName!
            : widget.tvMetadata!.seriesName!,
        subtitle: widget.mediaType == MediaType.movie
            ? widget.movieMetadata!.releaseYear?.toString()
            : 'S${widget.tvMetadata!.seasonNumber}:E${widget.tvMetadata!.episodeNumber} · ${widget.tvMetadata!.episodeName ?? ''}',
        strings: playerControlsStrings(),
        languageLabelBuilder: languageDisplayName,
        emphasisFontFamily: 'FigtreeSB',
        onNextEpisodeTap: widget.useTvControls ||
                widget.mediaType != MediaType.tvShow ||
                !_hasNextEpisode()
            ? null
            : () => unawaited(_playNextEpisodeFromControls()),
        backgroundColor: Colors.black,
        progressBarBackgroundColor: Colors.white24,
        // The timeline follows the accent: gold in the brand theme,
        // the dynamic colour when Material 3 monochrome is on
        // (beta91 item 4a — nothing gold survives under monochrome).
        // The screenshot's light-blue progress bar IS the dynamic
        // colour; the gold that remained was the fork's glass-control
        // hairlines, fixed in better_player_ui.dart.
        progressBarHandleColor: accentColor,
        controlBarColor: Colors.black.withValues(alpha: 0.48),
        muteIcon: PhosphorIcons.speakerSimpleSlash(),
        unMuteIcon: PhosphorIcons.speakerHigh(),
        pauseIcon: PhosphorIcons.pause(PhosphorIconsStyle.fill),
        pipMenuIcon: PhosphorIcons.pictureInpicture(),
        playIcon: PhosphorIcons.play(PhosphorIconsStyle.fill),
        showControlsOnInitialize: widget.useTvControls,
        controlsHideTime: widget.useTvControls
            ? const Duration(seconds: 4)
            : const Duration(milliseconds: 300),
        playerTheme: widget.useTvControls ? BetterPlayerTheme.custom : null,
        customControlsBuilder: widget.useTvControls
            ? (controller, onVisibilityChanged) => BetterPlayerTvControls(
                  controller: controller,
                  controlsController: _tvControlsController,
                  onControlsVisibilityChanged: onVisibilityChanged,
                  accentColor: widget.colors.first,
                  onExit: _exitPlayer,
                )
            : null,
        // Only the timeline's played part carries the accent.
        loadingColor: Colors.white,
        iconsColor: Colors.white,
        backwardSkipTimeInMilliseconds:
            Duration(seconds: widget.settings.defaultSeekDuration)
                .inMilliseconds,
        forwardSkipTimeInMilliseconds:
            Duration(seconds: widget.settings.defaultSeekDuration)
                .inMilliseconds,
        progressBarPlayedColor: accentColor,
        progressBarBufferedColor: Colors.white38,
        skipForwardIcon: PhosphorIcons.arrowClockwise(),
        skipBackIcon: PhosphorIcons.arrowCounterClockwise(),
        fullscreenEnableIcon: PhosphorIcons.cornersOut(),
        fullscreenDisableIcon: PhosphorIcons.cornersIn(),
        overflowMenuIcon: PhosphorIcons.dotsThreeVertical(),
        subtitlesIcon: PhosphorIcons.closedCaptioning(),
        enableSubtitles: true,
        showSubtitlesButton: !widget.useTvControls,
        onSubtitlesTap: widget.useTvControls ? null : _showSubtitleSwitcher,
        onAudioTap: widget.useTvControls ? null : _showAudioSwitcher,
        qualitiesIcon: PhosphorIcons.highDefinition(),
        showQualitiesButton: !widget.useTvControls,
        enableDownloadButton: !widget.useTvControls,
        onDownloadTap:
            widget.useTvControls ? null : _downloadFromCurrentProvider,
        enableCrop: true,
        cropIcon: PhosphorIcons.crop(),
        enableAudioTracks: true,
        controlBarHeight: 56,
        watchingText: tr('watching_text'),
        playerTimeMode: settings.playerTimeDisplay,
        onPlayerTimeModeChanged: (mode) => settings.playerTimeDisplay = mode,
        // A source that won't play is fixed from the controls, not a menu
        // away: Switch Provider sits with the other playback actions.
        quickActions: _quickActions,
        // Add custom overflow menu item for external subtitles
        overflowMenuCustomItems: widget.useTvControls
            ? [
                BetterPlayerOverflowMenuItem(
                  PhosphorIcons.timer(),
                  tr('subtitle_timing'),
                  _showTvSubtitleTiming,
                ),
                BetterPlayerOverflowMenuItem(
                  PhosphorIcons.fileArrowUp(),
                  tr('upload_subtitles'),
                  () {
                    unawaited(
                      _localSubtitles.pickAndApply(
                        context: context,
                        betterPlayerController: _betterPlayerController,
                      ),
                    );
                  },
                ),
              ]
            // Subtitle timing, searching online and uploading live in the
            // Audio & Subtitles panel.
            : [
                BetterPlayerOverflowMenuItem(
                  PhosphorIcons.arrowSquareOut(),
                  tr('open_external'),
                  _showExternalPlayerSheet,
                ),
              ]);
    // Beta93 item 6: on a tablet the watch page stays a two-pane layout in
    // landscape instead of going full screen — never let the player (or the
    // user's auto-fullscreen setting) force it there. The controller is
    // built in initState, where there is no MediaQuery, so the window is
    // judged from the view.
    final isTablet = AppBreakpoints.isTabletWindow();
    BetterPlayerConfiguration betterPlayerConfiguration =
        BetterPlayerConfiguration(
            autoDetectFullscreenDeviceOrientation:
                !widget.useTvControls && !isTablet,
            fullScreenByDefault: widget.useTvControls || isTablet
                ? false
                : widget.settings.defaultViewMode,
            autoPlay: true,
            fit: BoxFit.contain,
            // Ambient glow continuously samples the video frame and is costly
            // on TV GPUs. Keep the existing effect for mobile playback.
            enableAmbientGlow: !widget.useTvControls,
            autoDispose: true,
            controlsConfiguration: betterPlayerControlsConfiguration,
            showPlaceholderUntilPlay: true,
            // PlaybackWakeLock keeps the screen on for the whole session.
            // Better Player's own hold covers only its fullscreen route and
            // clears the flag on the way out, under whatever else needs it.
            allowedScreenSleep: true,
            errorBuilder: (context, _) =>
                _buildCustomPlayerErrorWidget(context),
            // Provider links expire mid-movie; resolve the provider again
            // before the player gives up and shows the error.
            sourceRecoveryHandler: _refreshCurrentProviderSource,
            subtitlesConfiguration: buildPlayerSubtitleConfiguration(
              backgroundColor: widget.settings.subtitleBackgroundColor,
              foregroundColor: widget.settings.subtitleForegroundColor,
              fontSize: widget.settings.subtitleFontSize,
              textStyle:
                  widget.subtitleStyle ?? widget.settings.subtitleTextStyle,
            ));

    final dataSource = _buildDataSource(
      sources: _activeSources,
      subtitles: _activeSubtitles,
      videoFormats: _activeVideoFormats,
      videoHeaders: _activeVideoHeaders,
    );
    _betterPlayerController = BetterPlayerController(betterPlayerConfiguration);
    _betterPlayerControllerInitialized = true;
    if (widget.mediaType == MediaType.tvShow) {
      _logNextEpisodeState('player_init', force: true);
    }
    settings.addListener(_syncAmbientGlowSetting);
    _syncAmbientGlowSetting();
    settings.addListener(_syncAutoPipSetting);
    _syncAutoPipSetting();
    _betterPlayerController.setBetterPlayerGlobalKey(_betterPlayerKey);
    _betterPlayerController.addEventsListener(_onAnalyticsPlayerEvent);
    // Attach listeners before setup so native initialization and pre-roll
    // transition events cannot race the first platform callback.
    unawaited(_setupInitialDataSource(dataSource));

    // Monitor every stream because some platform/provider combinations reach
    // the final timestamp without delivering Better Player's finished event.
    _startPlaybackMonitor();

    // _betterPlayerController.addEventsListener((BetterPlayerEvent event) {
    //   if (event.betterPlayerEventType == BetterPlayerEventType.play ||
    //       event.betterPlayerEventType == BetterPlayerEventType.bufferingEnd) {
    //     startDurationTimer();
    //   } else if (event.betterPlayerEventType == BetterPlayerEventType.pause ||
    //       event.betterPlayerEventType == BetterPlayerEventType.bufferingStart) {
    //     pauseDurationTimer();
    //   } else if (event.betterPlayerEventType ==
    //       BetterPlayerEventType.finished) {
    //     resetDurationTimer();
    //   }
    // });
  }

  String _resolveScraperApiUrl() {
    if (widget.scraperApiUrl.trim().isNotEmpty) {
      return widget.scraperApiUrl.trim();
    }
    return Provider.of<AppDependencyProvider>(context, listen: false)
        .flixquestAPIURL;
  }

  void _syncAmbientGlowSetting() {
    _betterPlayerController.setAmbientGlowEnabled(
      !widget.useTvControls && settings.playerAmbientGlowEnabled,
    );
  }

  // Leaving the app (home button) moves a playing video into picture in
  // picture, whether or not the player is full screen.
  void _syncAutoPipSetting() {
    unawaited(
      _betterPlayerController.setAutoPictureInPicture(
        !widget.useTvControls && settings.autoPipOnLeave,
      ),
    );
  }

  Future<({Map<String, String> sources, Map<String, Map<String, String>> headers})>
      _proxyAoneroomSourcesIfNeeded({
    required String? providerCode,
    required Map<String, String> sources,
    Map<String, Map<String, String>> headers = const {},
  }) async {
    final res = await proxyAoneroomPlaybackSources(
      providerCode: providerCode,
      sources: sources,
      headers: headers,
    );
    if (res.bindFailed) {
      _appendProviderDiagNote(providerCode, 'proxy=off');
    }
    return (
      sources: res.sources,
      headers: res.headers,
    );
  }

  void _appendProviderDiagNote(String? providerCode, String note) {
    if (providerCode == null || note.trim().isEmpty) return;
    final prev = _providerDiagnostics[providerCode];
    if (prev == null || prev.trim().isEmpty) {
      _providerDiagnostics[providerCode] = note;
    } else if (!prev.contains(note)) {
      _providerDiagnostics[providerCode] = '$prev | $note';
    }
  }

  String _describePlaybackSetupError(
    Object error, {
    required Map<String, String> sources,
    Map<String, String>? originalSources,
    Map<String, Map<String, String>>? headers,
    int? rungMs,
  }) {
    final effectiveOrig = originalSources ?? sources;
    final primaryKey =
        effectiveOrig.keys.isNotEmpty ? effectiveOrig.keys.first : null;
    final primaryUrl =
        effectiveOrig.values.isNotEmpty ? effectiveOrig.values.first : '';
    final proxyUrl = sources.values.firstWhere(
      (u) => AoneroomPlaybackProxy.instance.isProxyUrl(u),
      orElse: () => '',
    );
    final proxyDiag = proxyUrl.isNotEmpty
        ? AoneroomPlaybackProxy.instance.diagForProxyUrl(proxyUrl)
        : (shouldProxyAoneroomSource(url: primaryUrl) ? 'proxy=off' : null);
    final formatted = formatPlaybackSetupError(
      errorText: error.toString(),
      peCode: error is PlatformException ? error.code : null,
      peMessage: error is PlatformException ? error.message : null,
      peDetails: error is PlatformException ? error.details : null,
      url: primaryUrl,
      headers:
          (primaryKey != null && headers != null) ? headers[primaryKey] : null,
      proxyDiag: proxyDiag,
    );
    return rungMs != null ? '$formatted rung_ms=$rungMs' : formatted;
  }

  Future<void> _setupDataSourceWithLadder({
    required String? providerCode,
    required Map<String, String> sources,
    required Map<String, String>? originalSources,
    required List<BetterPlayerSubtitlesSource> subtitles,
    required Map<String, BetterPlayerVideoFormat?>? videoFormats,
    required Map<String, Map<String, String>> videoHeaders,
    required Duration? initialPosition,
    String? preferredSourceKey,
    Duration? perRungTimeout,
    bool Function()? isCancelled,
  }) async {
    Future<void> runSetup(BetterPlayerDataSource ds) {
      final fut = _betterPlayerController.setupDataSource(
        ds,
        initialPosition: initialPosition,
      );
      return perRungTimeout != null ? fut.timeout(perRungTimeout) : fut;
    }

    final primarySw = Stopwatch()..start();
    final primaryDs = _buildDataSource(
      sources: sources,
      subtitles: subtitles,
      videoFormats: videoFormats,
      videoHeaders: videoHeaders,
      preferredSourceKey: preferredSourceKey,
    );
    try {
      await runSetup(primaryDs);
      return;
    } catch (firstError) {
      primarySw.stop();
      if (isCancelled?.call() == true) rethrow;
      final diag = _describePlaybackSetupError(
        firstError,
        sources: sources,
        originalSources: originalSources,
        headers: videoHeaders,
        rungMs: primarySw.elapsedMilliseconds,
      );
      _appendProviderDiagNote(providerCode, diag);
      final hit429 = diag.contains('pe_http=429') ||
          diag.contains('cdn_status=429') ||
          diag.contains('->429');
      if (hit429 || sources.length <= 1) {
        rethrow;
      }
      Object lastError = firstError;
      final entries = sources.entries.toList();
      for (var i = 1; i < entries.length; i++) {
        if (isCancelled?.call() == true) break;
        final key = entries[i].key;
        final single = <String, String>{key: entries[i].value};
        final origSingle =
            originalSources != null && originalSources.containsKey(key)
                ? <String, String>{key: originalSources[key]!}
                : single;
        final singleHeaders = videoHeaders.containsKey(key)
            ? <String, Map<String, String>>{key: videoHeaders[key]!}
            : const <String, Map<String, String>>{};
        final singleFormats =
            videoFormats != null && videoFormats.containsKey(key)
                ? <String, BetterPlayerVideoFormat?>{key: videoFormats[key]}
                : null;
        final ds = _buildDataSource(
          sources: single,
          subtitles: subtitles,
          videoFormats: singleFormats,
          videoHeaders: singleHeaders,
          preferredSourceKey: key,
        );
        final rungSw = Stopwatch()..start();
        try {
          await runSetup(ds);
          rungSw.stop();
          _appendProviderDiagNote(
              providerCode, 'ladder=$key rung_ms=${rungSw.elapsedMilliseconds}');
          return;
        } catch (e) {
          rungSw.stop();
          lastError = e;
          final stepDiag = _describePlaybackSetupError(
            e,
            sources: single,
            originalSources: origSingle,
            headers: singleHeaders,
            rungMs: rungSw.elapsedMilliseconds,
          );
          _appendProviderDiagNote(providerCode, 'ladder($key)=$stepDiag');
          if (stepDiag.contains('pe_http=429') ||
              stepDiag.contains('cdn_status=429') ||
              stepDiag.contains('->429')) {
            break;
          }
        }
      }
      Error.throwWithStackTrace(lastError, StackTrace.current);
    }
  }

  Future<void> _setupInitialDataSource(
      BetterPlayerDataSource dataSource) async {
    final metadataElapsed = widget.mediaType == MediaType.movie
        ? widget.movieMetadata?.elapsed
        : widget.tvMetadata?.elapsed;
    final requestedPosition = widget.initialPlaybackPosition ??
        Duration(seconds: metadataElapsed ?? 0);
    final initialPosition =
        requestedPosition < Duration.zero ? Duration.zero : requestedPosition;
    try {
      // The ad request runs alongside the intro lookup; neither waits on the
      // other, and a missing ad never delays the content.
      final adFuture = _prerollAd.load(_appDependencies.vastPreroll,
          cancelled: () => !mounted);
      StreamIntroConfig intro = const StreamIntroConfig.disabled();
      try {
        intro = await _introService.fetch(_resolveScraperApiUrl());
      } catch (error) {
        debugPrint('[Player] Branded intro unavailable: $error');
      }
      final prerollAd = await adFuture;
      if (!mounted) return;

      final proxiedInitial = await _proxyAoneroomSourcesIfNeeded(
        providerCode: _currentProviderCode,
        sources: _activeSources,
        headers: _activeVideoHeaders,
      );
      final effectiveDataSource =
          identical(proxiedInitial.sources, _activeSources)
              ? dataSource
              : _buildDataSource(
                  sources: proxiedInitial.sources,
                  subtitles: dataSource.subtitles ?? const [],
                  videoFormats: _activeVideoFormats,
                  videoHeaders: proxiedInitial.headers,
                );
      try {
        if (prerollAd != null) {
          // The ad replaces the branded intro for this session: one pre-roll
          // keeps the wait before the content short.
          _preRollActive = true;
          _prerollAd.start(prerollAd, _betterPlayerController);
          await _betterPlayerController.setupDataSourceWithPreRoll(
            preRollDataSource: PlayerPrerollAd.dataSource(prerollAd.media),
            betterPlayerDataSource: effectiveDataSource,
            contentStartPosition: initialPosition,
          );
        } else if (intro.enabled && intro.url != null) {
          _preRollActive = true;
          await _betterPlayerController.setupDataSourceWithPreRoll(
            preRollDataSource: _buildIntroDataSource(intro.url!),
            betterPlayerDataSource: effectiveDataSource,
            contentStartPosition: initialPosition,
          );
        } else {
          _preRollActive = false;
          await _setupDataSourceWithLadder(
            providerCode: _currentProviderCode,
            sources: proxiedInitial.sources,
            originalSources: _activeSources,
            subtitles: dataSource.subtitles ?? const [],
            videoFormats: _activeVideoFormats,
            videoHeaders: proxiedInitial.headers,
            initialPosition: initialPosition,
          );
        }
      } catch (e) {
        final diag = _describePlaybackSetupError(
          e,
          sources: proxiedInitial.sources,
          originalSources: _activeSources,
          headers: _activeVideoHeaders,
        );
        _appendProviderDiagNote(_currentProviderCode, diag);
        if (_currentProviderCode != null) {
          _providerErrors[_currentProviderCode!] = diag;
        }
        rethrow;
      }
      if (!mounted) return;
      // The initial source is established: remember the provider that
      // actually started playing, so Continue Watching resumes here
      // instead of re-racing from the top of the provider order. The
      // race winner counts exactly like a manual pick, and a later
      // manual switch overwrites it. This is playback only by
      // construction — downloads return before the player is ever
      // built, and offline playback does not use this player — so no
      // download can set the sticky.
      unawaited(settings.recordPlayedProvider(
        isTv: widget.mediaType == MediaType.tvShow,
        movieId: widget.movieMetadata?.movieId,
        tvId: widget.tvMetadata?.tvId,
        providerCode: _currentProviderCode,
      ));
      _applyPreferredAdaptiveQuality();
      unawaited(_applySavedPlaybackPreferences());
      duration = _betterPlayerController
              .videoPlayerController?.value.duration?.inSeconds ??
          0;
      debugPrint(
        '[Player][IntroDB] initial data source ready '
        'durationSeconds=$duration preRoll=$_preRollActive',
      );
      if (!_preRollActive) unawaited(_loadIntroDbTimings());
    } catch (error) {
      _preRollActive = false;
      _prerollAd.finish('error');
      _feedbackSession.recordFailure();
      debugPrint('[Player] Initial stream setup failed: $error');
    }
  }

  Widget? _buildPrerollOverlay(
    BuildContext context,
    BetterPlayerController controller,
  ) =>
      _prerollAd.overlay(context, onExit: _exitPlayer);

  BetterPlayerDataSource _buildIntroDataSource(Uri url) {
    return BetterPlayerDataSource(
      BetterPlayerDataSourceType.network,
      url.toString(),
      cacheConfiguration: const BetterPlayerCacheConfiguration(
        useCache: true,
        maxCacheSize: 50 * 1024 * 1024,
        maxCacheFileSize: 20 * 1024 * 1024,
      ),
    );
  }

  String get _analyticsMediaType =>
      widget.mediaType == MediaType.movie ? 'movie' : 'tv';

  dynamic get _analyticsContentId => widget.mediaType == MediaType.movie
      ? widget.movieMetadata?.movieId
      : widget.tvMetadata?.tvId;

  String? get _analyticsContentTitle => widget.mediaType == MediaType.movie
      ? widget.movieMetadata?.movieName
      : widget.tvMetadata?.seriesName;

  String? get _analyticsProviderName {
    final code = _currentProviderCode;
    if (code == null || code.trim().isEmpty) return null;
    return _providerDisplayName(code);
  }

  String get _analyticsSurface => widget.useTvControls ? 'tv' : 'standard';

  int get _analyticsElapsedMs =>
      DateTime.now().difference(_analyticsSessionStartedAt).inMilliseconds;

  void _onAnalyticsPlayerEvent(BetterPlayerEvent event) {
    final feedbackValue = _betterPlayerController.videoPlayerController?.value;
    _feedbackSession.onEvent(
      event,
      isAd: _preRollActive,
      isPlaying: feedbackValue?.isPlaying ?? false,
      isBuffering: feedbackValue?.isBuffering ?? false,
      totalBytes: _betterPlayerController.networkBytesTransferred,
    );
    switch (event.betterPlayerEventType) {
      case BetterPlayerEventType.initialized:
        duration = _betterPlayerController
                .videoPlayerController?.value.duration?.inSeconds ??
            duration;
        final contentAfterPreRoll = _awaitingContentAfterPreRoll;
        _awaitingContentAfterPreRoll = false;
        debugPrint(
          '[Player][IntroDB] player initialized '
          'preRoll=$_preRollActive afterPreRoll=$contentAfterPreRoll '
          'durationSeconds=$duration',
        );
        if (!_preRollActive) unawaited(_loadIntroDbTimings());
        if (contentAfterPreRoll) {
          // The content behind a pre-roll is its first initialization, not a
          // provider switch or recovery.
          _trackPlaybackEvent('content_initialized');
          if (_recentInsertPending) {
            _recentInsertPending = false;
            _saveRecentProgress();
          }
          break;
        }
        _analyticsInitializationCount++;
        _syncQuickActions();
        _trackPlaybackEvent(
          _analyticsInitializationCount == 1 ? 'initialized' : 'reinitialized',
          startupMs:
              _analyticsInitializationCount == 1 ? _analyticsElapsedMs : null,
        );
        break;
      case BetterPlayerEventType.preRollEnded:
        _prerollAd.finish(
          event.parameters?[BetterPlayerController.preRollEndReasonParameter]
                  as String? ??
              'completed',
        );
        _preRollActive = false;
        _completionDetector.reset();
        _playbackCompletionHandled = false;
        _lastRecentSaveAt = null;
        _lastRecentSavePositionMs = null;
        // The content's duration, IntroDB lookup and any deferred
        // recently-watched save wait for its initialized event: after a Skip
        // the content has not been prepared yet.
        _awaitingContentAfterPreRoll = true;
        duration = 0;
        _trackPlaybackEvent('pre_roll_ended');
        if (_betterPlayerController.videoPlayerController?.value.isPlaying ==
            true) {
          _wellnessTracker.play();
        }
        break;
      case BetterPlayerEventType.play:
        _youtubePlayingIntent = true;
        if (_preRollActive) _prerollAd.onPlay();
        _analyticsPlayingStartedAt ??= DateTime.now();
        if (!_preRollActive) _wellnessTracker.play();
        _trackPlaybackEvent('play');
        _saveRecentProgress();
        _saveWellnessSession();
        break;
      case BetterPlayerEventType.pause:
        _youtubePlayingIntent = false;
        if (_preRollActive) _prerollAd.onPause();
        _analyticsWasPlayingBeforeBuffering = false;
        _stopAnalyticsWatchClock();
        _wellnessTracker.pause();
        _trackPlaybackEvent('pause');
        _saveRecentProgress();
        _saveWellnessSession();
        break;
      case BetterPlayerEventType.seekTo:
        if (_currentProviderCode == VideoProvider.directYoutube.codeName &&
            _playingYoutubeAdaptive) {
          _youtubeWatchdog.noteUserSeek(
            at: DateTime.now(),
            target: event.parameters?['duration'] as Duration?,
          );
        }
        break;
      case BetterPlayerEventType.bufferingStart:
        _analyticsWasPlayingBeforeBuffering =
            _analyticsPlayingStartedAt != null;
        _stopAnalyticsWatchClock();
        _wellnessTracker.pause();
        _analyticsBufferingStartedAt ??= DateTime.now();
        _analyticsBufferCount++;
        _trackPlaybackEvent('buffering_started');
        break;
      case BetterPlayerEventType.bufferingEnd:
        final startedAt = _analyticsBufferingStartedAt;
        final bufferingMs = startedAt == null
            ? 0
            : DateTime.now().difference(startedAt).inMilliseconds;
        _analyticsBufferingMs += bufferingMs;
        _analyticsBufferingStartedAt = null;
        if (_analyticsWasPlayingBeforeBuffering) {
          _analyticsPlayingStartedAt = DateTime.now();
          _wellnessTracker.play();
        }
        _analyticsWasPlayingBeforeBuffering = false;
        _trackPlaybackEvent('buffering_ended', bufferingMs: bufferingMs);
        break;
      case BetterPlayerEventType.exception:
        final error = event.parameters?['exception']?.toString() ??
            'Unknown player error';
        String? travancoreDiag;
        if (_currentProviderCode == VideoProvider.directYoutube.codeName) {
          final activeHost = Uri.tryParse(
                _betterPlayerController.betterPlayerDataSource?.url ?? '',
              )?.host ??
              'unknown';
          final httpMatch = RegExp(r'\b(4\d{2}|5\d{2})\b').firstMatch(error);
          final statusClass =
              httpMatch != null ? 'HTTP_${httpMatch.group(1)}' : 'non-http';
          final errType = event.parameters?['exception']?.runtimeType;
          travancoreDiag =
              'Travancore: playback host=$activeHost status=$statusClass errType=$errType';
          _lastPlaybackDiagnostic = travancoreDiag;
          debugPrint(
            '[TravancoreDiag] player exception host=$activeHost '
            'status=$statusClass errType=$errType',
          );
        }
        if (_currentProviderCode == VideoProvider.directYoutube.codeName &&
            !_fallingBackYoutubeDecoder &&
            YouTube.isDecoderCapabilityError(error)) {
          Future<void>.delayed(const Duration(milliseconds: 120), () {
            if (mounted &&
                _currentProviderCode == VideoProvider.directYoutube.codeName &&
                !_fallingBackYoutubeDecoder &&
                !_isSwitchingProvider) {
              unawaited(_fallbackYoutubeDecoderStepDown(error));
            }
          });
        } else if (_currentProviderCode == VideoProvider.directYoutube.codeName &&
            _playingYoutubeAdaptive &&
            !_fallingBackToYoutubeMuxed &&
            (error.contains('403') ||
                error.toLowerCase().contains('source'))) {
          Future<void>.delayed(const Duration(milliseconds: 250), () {
            if (mounted &&
                _currentProviderCode == VideoProvider.directYoutube.codeName &&
                _playingYoutubeAdaptive &&
                !_fallingBackToYoutubeMuxed &&
                !_isSwitchingProvider) {
              unawaited(_fallbackToYoutubeMuxed());
            }
          });
        } else if (_currentProviderCode == VideoProvider.directYoutube.codeName &&
            !_attemptedTravancoreFallthrough &&
            !_isSwitchingProvider) {
          final nextProvider = _pickTravancoreFallthroughProvider();
          if (nextProvider != null) {
            _attemptedTravancoreFallthrough = true;
            final diagWithFallback =
                '${travancoreDiag ?? 'Travancore: playback failed'} → auto-switched to ${nextProvider.displayName}';
            _lastPlaybackDiagnostic = diagWithFallback;
            _providerErrors[VideoProvider.directYoutube.codeName] =
                diagWithFallback;
            debugPrint('[TravancoreDiag] $diagWithFallback');
            Future<void>.delayed(const Duration(milliseconds: 300), () {
              if (mounted &&
                  _currentProviderCode == VideoProvider.directYoutube.codeName &&
                  !_isSwitchingProvider) {
                unawaited(
                  _switchToProvider(
                    nextProvider.codeName,
                    refreshMenu: () {
                      if (mounted) setState(() {});
                    },
                    closeMenu: () {},
                  ),
                );
              }
            });
          }
        }
        final now = DateTime.now();
        if (error != _lastAnalyticsError ||
            _lastAnalyticsErrorAt == null ||
            now.difference(_lastAnalyticsErrorAt!).inSeconds >= 10) {
          _lastAnalyticsError = error;
          _lastAnalyticsErrorAt = now;
          _trackPlaybackEvent('error', error: error);
        }
        break;
      case BetterPlayerEventType.finished:
        debugPrint('[Player] BetterPlayer reported finished');
        _handlePlaybackCompleted(source: 'native');
        break;
      case BetterPlayerEventType.setupDataSource:
        _lastYouTubeSourceReadyAt = DateTime.now();
        if (_currentProviderCode == VideoProvider.directYoutube.codeName) {
          _lastPlaybackDiagnostic = null;
        }
        // A provider switch replaces the sequence while the ad is showing.
        if (!_betterPlayerController.isPreRollActive) {
          _prerollAd.finish('closed');
        }
        _completionDetector.reset();
        _playbackCompletionHandled = false;
        _appliedOriginalAudioDefault = false;
        _savedOrManualAudioApplied = false;
        _lastRecentSaveAt = null;
        _lastRecentSavePositionMs = null;
        _introDbRequestId++;
        _introDbLoading = false;
        _introDbTimings = IntroDbTimings.empty;
        _activeIntroDbSegment = null;
        _introDbCreditsActive = false;
        _introDbLookupComplete = false;
        _introDbLookupSettled = false;
        _skippedIntroDbSegments.clear();
        break;
      case BetterPlayerEventType.changedResolution:
        final name = event.parameters?['name']?.toString();
        var changedLanguage = name == null
            ? null
            : YouTube.languageOfSourceKey(name) ??
                (YouTube.languageNames.contains(name) ? name : null);
        final changedUrl = event.parameters?['url']?.toString();
        if (changedLanguage == null &&
            changedUrl != null &&
            !_hasMuxedAudioLanguageEntries) {
          for (final entry in _activeSources.entries) {
            if (entry.value == changedUrl) {
              changedLanguage = YouTube.languageOfSourceKey(entry.key);
              break;
            }
          }
        }
        if (changedLanguage != null) _activeLanguage = changedLanguage;
        if (_currentProviderCode == VideoProvider.directYoutube.codeName) {
          final formatForName = name == null
              ? null
              : _activeVideoFormats?.entries
                  .where((entry) =>
                      entry.key == name ||
                      YouTube.stripLanguageFromSourceKey(entry.key) == name)
                  .map((entry) => entry.value)
                  .firstOrNull;
          final isAdaptive = YouTube.isAdaptiveStreamUrl(
            changedUrl,
            videoFormat: formatForName,
          );
          _playingYoutubeAdaptive = isAdaptive;
          _youtubeCurrentResolutionKey = name ?? _youtubeCurrentResolutionKey;
          _youtubeAdaptiveQualityLabel =
              isAdaptive ? (name ?? _youtubeCurrentResolutionKey) : null;
          if (!_fallingBackToYoutubeMuxed) {
            if (isAdaptive) {
              _youtubeWatchdog.resetAttemptsOnManualPick(
                hasMuxedFallback: _hasYoutubeMuxedFallback,
              );
              if (!_appDependencies.travancoreTokenEnabled) {
                debugPrint('Travancore: token skipped reason=killSwitchOff');
              } else {
                debugPrint(
                  'Travancore: token skipped reason=minterNotBundled '
                  'pick=$_youtubeAdaptiveQualityLabel',
                );
              }
            } else {
              _youtubeWatchdog.disarm();
            }
          }
        }
        settings.analytics.trackQualityChanged(quality: name ?? 'automatic');
        _trackPlaybackEvent('quality_changed', value: name ?? 'automatic');
        break;
      case BetterPlayerEventType.changedTrack:
        final height = event.parameters?['height'];
        final quality = height == null ? 'automatic' : '${height}p';
        settings.analytics.trackQualityChanged(quality: quality);
        _trackPlaybackEvent('quality_changed', value: quality);
        // A manual quality pick is remembered for this title. An own apply
        // (global default, restored pick) already recorded its height in
        // _lastAppliedQualityHeight before calling setTrack, so it reads
        // back as its own and never overwrites the remembered pick. The
        // automatic track (height 0) clears the pick instead.
        if (height is int) {
          if (height == 0) {
            if (_lastAppliedQualityHeight != null) {
              _lastAppliedQualityHeight = null;
              unawaited(_saveQualityPreference(null));
            }
          } else if (height != _lastAppliedQualityHeight) {
            _lastAppliedQualityHeight = height;
            unawaited(_saveQualityPreference(height));
          }
        }
        break;
      case BetterPlayerEventType.audioTracksChanged:
        _syncQuickActions();
        if (!_appliedOriginalAudioDefault && !_savedOrManualAudioApplied) {
          final preferred =
              widget.movieMetadata?.originalLanguage?.trim() ?? '';
          final tracks = _betterPlayerController.betterPlayerAsmsAudioTracks ??
              const <BetterPlayerAsmsAudioTrack>[];
          if (preferred.isNotEmpty && tracks.length > 1) {
            final match = tracks
                .where(
                  (t) =>
                      languageCodesMatch(t.language, preferred) ||
                      languageCodesMatch(t.label, preferred),
                )
                .firstOrNull;
            if (match != null) {
              _appliedOriginalAudioDefault = true;
              if (_betterPlayerController.betterPlayerAsmsAudioTrack?.id !=
                  match.id) {
                _restoringSavedAudio = true;
                try {
                  _betterPlayerController.setAudioTrack(match);
                } finally {
                  _restoringSavedAudio = false;
                }
              }
            }
          }
        }
        break;
      case BetterPlayerEventType.changedAudioTrack:
        _syncQuickActions();
        if (_restoringSavedAudio) break;
        _savedOrManualAudioApplied = true;
        final audioTrack = _betterPlayerController.betterPlayerAsmsAudioTrack;
        if (audioTrack != null) {
          unawaited(_saveAudioPreference(audioTrack));
        }
        break;
      case BetterPlayerEventType.changedSubtitles:
        final source = _betterPlayerController.betterPlayerSubtitlesSource;
        final language = source?.type == BetterPlayerSubtitlesSourceType.none
            ? 'off'
            : source?.name ?? 'default';
        settings.analytics.trackSubtitleLanguageChanged(language: language);
        _trackPlaybackEvent('subtitle_changed', value: language);
        break;
      case BetterPlayerEventType.hideFullscreen:
        break;
      case BetterPlayerEventType.pipStart:
        _inPictureInPicture = true;
        if (mounted) closePlayerPopups(context);
        _nextEpisodeOverlay?.markNeedsBuild();
        break;
      case BetterPlayerEventType.pipStop:
        _inPictureInPicture = false;
        _nextEpisodeOverlay?.markNeedsBuild();
        break;
      case BetterPlayerEventType.controlsVisible:
        _updatePlayerControlsVisibility(true);
        break;
      case BetterPlayerEventType.controlsHiddenStart:
      case BetterPlayerEventType.controlsHiddenEnd:
        _updatePlayerControlsVisibility(false);
        break;
      default:
        break;
    }
  }

  void _updatePlayerControlsVisibility(bool visible) {
    if (_playerControlsVisible == visible) return;
    _playerControlsVisible = visible;
    _nextEpisodeOverlay?.markNeedsBuild();
  }

  void _stopAnalyticsWatchClock() {
    final startedAt = _analyticsPlayingStartedAt;
    if (startedAt == null) return;
    _analyticsWatchedMs += DateTime.now().difference(startedAt).inMilliseconds;
    _analyticsPlayingStartedAt = null;
  }

  bool _isVideoInitializedSafely() {
    if (!_betterPlayerControllerInitialized) return false;
    return _betterPlayerController.videoPlayerController?.value.initialized ==
        true;
  }

  void _trackPlaybackEvent(
    String event, {
    int? startupMs,
    int? bufferingMs,
    String? value,
    String? error,
  }) {
    settings.analytics.trackPlaybackEvent(
      mediaType: _analyticsMediaType,
      contentId: _analyticsContentId,
      contentTitle: _analyticsContentTitle,
      surface: _analyticsSurface,
      sessionId: _analyticsSessionId,
      event: event,
      sessionElapsedMs: _analyticsElapsedMs,
      provider: _analyticsProviderName,
      startupMs: startupMs,
      bufferingMs: bufferingMs,
      bufferCount: _analyticsBufferCount,
      value: value,
      error: error,
    );
  }

  void _startPlaybackMonitor() {
    _youtubeWatchdogTimer?.cancel();
    _youtubeWatchdogTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _tickYoutubeWatchdog(),
    );
    _progressCheckTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!widget.useTvControls) {
        AdsterraPlaybackAdsService.instance.notePlayerWatch(
            context, Duration(milliseconds: _wellnessTracker.watchedMs()));
      }
      bool initialized;
      try {
        initialized = _betterPlayerController.isVideoInitialized() == true;
      } catch (error) {
        debugPrint('[Player] playback monitor waiting for data source: $error');
        return;
      }
      if (initialized &&
          _betterPlayerController.videoPlayerController != null) {
        final position =
            _betterPlayerController.videoPlayerController!.value.position;
        final duration =
            _betterPlayerController.videoPlayerController!.value.duration;
        final isFullScreen = _betterPlayerController.isFullScreen;
        final value = _betterPlayerController.videoPlayerController!.value;

        final now = DateTime.now();
        // Beta120 diagnostics: log what the Dart side sees, throttled to
        // once per 5 s (or immediately when the playback state changes) —
        // the beta118 log had zero [Player] lines across 144 s of real
        // playback, so the monitor's view of the playback was invisible.
        // The position is printed but not part of the change key: it
        // advances every second and must not trigger a line on its own.
        if (_monitorLog.shouldLogState(
          now: now,
          stateKey: 'true|${value.isPlaying}|${value.isBuffering}|'
              '$_preRollActive|${duration?.inSeconds}',
        )) {
          debugPrint(
            '[Player] monitor: initialized=true '
            'playing=${value.isPlaying} buffering=${value.isBuffering} '
            'position=${position.inSeconds}s '
            'duration=${duration?.inSeconds}s preRoll=$_preRollActive',
          );
        }
        if (!_preRollActive &&
            value.isPlaying &&
            !value.isBuffering &&
            (_lastWellnessCheckpointAt == null ||
                now.difference(_lastWellnessCheckpointAt!).inSeconds >= 30)) {
          _lastWellnessCheckpointAt = now;
          _saveWellnessSession();
        }

        if (duration != null && duration.inMilliseconds > 0) {
          if (_preRollActive) {
            // Beta120 diagnostics: this exit used to return silently on
            // every tick for the whole pre-roll.
            if (_monitorLog.shouldLogExit('pre-roll')) {
              debugPrint('[Player] monitor exit: pre-roll');
            }
            return;
          }

          // Completion exclusively owns the post-play surface. Without this
          // guard the periodic monitor sees 100% progress and recreates the
          // teaser immediately after completion removed it.
          if (_playbackCompletionHandled) {
            if (_showNextEpisodeButton || _nextEpisodeOverlay != null) {
              _showNextEpisodeButton = false;
              _hideNextEpisodeOverlay();
            }
            return;
          }

          // Periodic Continue Watching checkpoint. Without this, a
          // straight-through watch only saves on play, pause, fullscreen
          // change, backgrounding or exit — so closing the app mid-episode
          // leaves Continue Watching stale for the whole episode. At most
          // one save per 30s, only while actually playing (never paused,
          // buffering or pre-roll), and only once the position has advanced
          // 10s since the last save.
          final positionMs = position.inMilliseconds;
          if (shouldSaveRecentProgressCheckpoint(
            isPlaying: value.isPlaying,
            isBuffering: value.isBuffering,
            preRollActive: _preRollActive,
            now: now,
            lastSaveAt: _lastRecentSaveAt,
            positionMs: positionMs,
            lastSavePositionMs: _lastRecentSavePositionMs,
          )) {
            _lastRecentSaveAt = now;
            _lastRecentSavePositionMs = positionMs;
            _saveRecentProgress();
          }

          _updateIntroDbSegment(position, duration);

          final completed = _completionDetector.observe(
            position: position,
            duration: duration,
            isPlaying: value.isPlaying,
            isBuffering: value.isBuffering,
          );
          if (completed) {
            _handlePlaybackCompleted(source: 'position_fallback');
            return;
          }

          if (_currentProviderCode == VideoProvider.directYoutube.codeName &&
              value.isPlaying &&
              !_isSwitchingProvider) {
            if (!_playingYoutubeAdaptive) {
              _lastYoutubeMuxedPosition = position;
            }
            if (!YouTube.isLocalProxyUrl(
              _betterPlayerController.betterPlayerDataSource?.url,
            )) {
              final readyAt = _lastYouTubeSourceReadyAt;
              if (readyAt != null &&
                  now.difference(readyAt) >= const Duration(seconds: 40)) {
                _lastYouTubeSourceReadyAt = now;
                unawaited(_refreshCurrentProviderSource(position));
              }
            }
          }

          if (widget.mediaType != MediaType.tvShow) return;
          final progress = position.inMilliseconds / duration.inMilliseconds;
          final hasIntroDbOutroTiming = _introDbTimings.segments.any(
            (segment) => segment.type == IntroDbSegmentType.credits,
          );
          final introDbOutroReached = _introDbTimings.segments.any(
            (segment) =>
                segment.type == IntroDbSegmentType.credits &&
                position.inMilliseconds >= segment.startMs,
          );
          final shouldShowNextEpisode = shouldShowNextEpisodeTeaser(
            progress: progress,
            introDbLookupSettled: _introDbLookupSettled,
            hasIntroDbOutroTiming: hasIntroDbOutroTiming,
            introDbOutroReached: introDbOutroReached,
          );
          if (progress >= 0.90 || introDbOutroReached) {
            _logNextEpisodeState(
              'near_end',
              position: position,
              duration: duration,
            );
          }

          // An IntroDB outro is authoritative. The percentage threshold is
          // only a fallback once the lookup has settled without an outro.
          // TV playback already owns the full screen route, so Better Player's
          // internal fullscreen flag is intentionally false there.
          if (shouldShowNextEpisode &&
              !_showNextEpisodeButton &&
              !_nextEpisodeButtonDismissed &&
              _hasNextEpisode() &&
              (widget.useTvControls || isFullScreen) &&
              betterPlayerControlsConfiguration.enableNextEpisodeButton) {
            _showNextEpisodeButton = true;
            if (widget.useTvControls) {
              // IntroDB's credits mark are trusted to count down to the next
              // episode; the percentage fallback only offers it.
              _showTvNextEpisodePrompt(
                startCountdown: introDbOutroReached,
                atCredits: true,
              );
            } else {
              _showNextEpisodeOverlay();
            }
          } else if ((!shouldShowNextEpisode ||
                  (!widget.useTvControls && !isFullScreen)) &&
              _showNextEpisodeButton) {
            _showNextEpisodeButton = false;
            _nextEpisodeButtonDismissed = false;
            if (widget.useTvControls) {
              _clearTvNextEpisodePrompt(showControls: false);
            } else {
              _hideNextEpisodeOverlay();
            }
          }
        }
      } else {
        // Beta120 diagnostics: the other silent exit of the monitor tick
        // — the player is not initialized yet, or its controller is gone.
        // It used to return without a word on every tick.
        final reason =
            !initialized ? 'not-initialized' : 'controller-null';
        if (_monitorLog.shouldLogExit(reason)) {
          debugPrint('[Player] monitor exit: $reason');
        }
      }
    });
  }

  Future<void> _loadIntroDbTimings() async {
    if (_introDbLoading || _introDbLookupComplete) {
      debugPrint(
        '[Player][IntroDB] lookup skipped: loading=$_introDbLoading '
        'complete=$_introDbLookupComplete',
      );
      return;
    }
    final durationMs = _betterPlayerController
            .videoPlayerController?.value.duration?.inMilliseconds ??
        0;
    final isTv = widget.mediaType == MediaType.tvShow;
    final tmdbId =
        isTv ? widget.tvMetadata?.tvId : widget.movieMetadata?.movieId;
    if (tmdbId == null || tmdbId <= 0) {
      _introDbLookupSettled = true;
      debugPrint(
        '[Player][IntroDB] lookup skipped: missing TMDB ID '
        'mediaType=${widget.mediaType} tvId=${widget.tvMetadata?.tvId} '
        'movieId=${widget.movieMetadata?.movieId}',
      );
      return;
    }
    debugPrint(
      '[Player][IntroDB] loading '
      'mediaType=${isTv ? 'tv' : 'movie'} tmdbId=$tmdbId '
      'season=${widget.tvMetadata?.seasonNumber} '
      'episode=${widget.tvMetadata?.episodeNumber} durationMs=$durationMs',
    );
    _introDbLoading = true;
    _introDbLookupSettled = false;
    final requestId = ++_introDbRequestId;
    try {
      final timings = await _introDbService.fetch(
        tmdbId: tmdbId,
        isTv: isTv,
        season: widget.tvMetadata?.seasonNumber,
        episode: widget.tvMetadata?.episodeNumber,
        durationMs: durationMs > 0 ? durationMs : null,
      );
      if (!mounted || requestId != _introDbRequestId) return;
      setState(() {
        _introDbTimings = timings;
        _activeIntroDbSegment = null;
        _skippedIntroDbSegments.clear();
      });
      _introDbLookupComplete = true;
      debugPrint(
        '[Player][IntroDB] timings ready count=${timings.segments.length}',
      );
    } catch (error) {
      if (requestId == _introDbRequestId) {
        _introDbLookupComplete = false;
        debugPrint('[Player][IntroDB] timings unavailable: $error');
      }
    } finally {
      if (requestId == _introDbRequestId) {
        _introDbLoading = false;
        _introDbLookupSettled = true;
      }
    }
  }

  bool _introDbTypeEnabled(IntroDbSegmentType type) {
    return settings.enableIntroDbSkipButtons;
  }

  String _segmentKey(IntroDbSegment segment) =>
      '${segment.type.name}:${segment.startMs}:${segment.endMs}';

  void _updateIntroDbSegment(Duration position, Duration duration) {
    if (_introDbTimings.segments.isEmpty) return;
    final positionMs = position.inMilliseconds;
    IntroDbSegment? active;
    var creditsActive = false;
    for (final segment in _introDbTimings.segments) {
      final endMs = segment.endMs ?? duration.inMilliseconds;
      final contains = positionMs >= segment.startMs && positionMs < endMs;
      if (contains && segment.type == IntroDbSegmentType.credits) {
        creditsActive = true;
      }
      if (active == null &&
          contains &&
          settings.enableIntroDbSkipButtons &&
          _introDbTypeEnabled(segment.type) &&
          !_skippedIntroDbSegments.contains(_segmentKey(segment))) {
        active = segment;
      }
    }
    final creditsStateChanged = creditsActive != _introDbCreditsActive;
    _introDbCreditsActive = creditsActive;
    if (creditsStateChanged) {
      debugPrint('[Player][IntroDB] credits active=$creditsActive');
    }
    if (creditsActive &&
        !_playbackCompletionHandled &&
        settings.enableNextEpisodeButton &&
        widget.mediaType == MediaType.tvShow &&
        _hasNextEpisode() &&
        (widget.useTvControls || _betterPlayerController.isFullScreen) &&
        !_showNextEpisodeButton) {
      _showNextEpisodeButton = true;
      if (widget.useTvControls) {
        _showTvNextEpisodePrompt(startCountdown: true, atCredits: true);
      } else {
        _showNextEpisodeOverlay();
      }
    }
    if (active != _activeIntroDbSegment) {
      debugPrint(
        '[Player][IntroDB] active segment '
        '${active == null ? 'none' : '${active.type.name} '
            '${active.startMs}-${active.endMs ?? duration.inMilliseconds}'}',
      );
    }
    if (active != _activeIntroDbSegment && mounted) {
      setState(() => _activeIntroDbSegment = active);
      _nextEpisodeOverlay?.markNeedsBuild();
    }
    if (active == null) {
      for (final segment in _introDbTimings.segments) {
        if (positionMs < segment.startMs) {
          _skippedIntroDbSegments.remove(_segmentKey(segment));
        }
      }
    }
  }

  void _skipActiveIntroDbSegment() {
    final segment = _activeIntroDbSegment;
    if (segment == null) return;
    final duration =
        _betterPlayerController.videoPlayerController?.value.duration;
    final endMs = segment.endMs ?? duration?.inMilliseconds;
    if (endMs == null || endMs <= segment.startMs) return;
    _skippedIntroDbSegments.add(_segmentKey(segment));
    debugPrint(
      '[Player][IntroDB] skipping ${segment.type.name} '
      '${segment.startMs}ms -> ${endMs}ms',
    );
    setState(() => _activeIntroDbSegment = null);
    _nextEpisodeOverlay?.markNeedsBuild();
    // IntroDB is always user-driven. This is the only IntroDB path that seeks,
    // and it is invoked exclusively by the visible skip button.
    unawaited(_betterPlayerController.seekTo(Duration(milliseconds: endMs)));
  }

  String _introDbLabel(IntroDbSegmentType type) => switch (type) {
        IntroDbSegmentType.intro => tr('skip_intro'),
        IntroDbSegmentType.recap => tr('skip_recap'),
        IntroDbSegmentType.credits => tr('skip_credits'),
        IntroDbSegmentType.preview => tr('skip_preview'),
      };

  /// The controls keep this button outside their fade, so they ask whether it
  /// has anything to skip before giving it space. On television the TV menu and
  /// the next-episode prompt own the select key while they are up, so the skip
  /// button steps aside rather than competing with them.
  bool _canSkipIntroDbSegment() =>
      _activeIntroDbSegment != null &&
      widget.settings.enableIntroDbSkipButtons &&
      (!widget.useTvControls ||
          (_tvMenu == null &&
              _tvNextEpisode == null &&
              !_tvSubtitleTimingOpen));

  Widget _buildIntroDbSkipButton(BuildContext context) {
    final segment = _activeIntroDbSegment;
    if (segment == null || !_canSkipIntroDbSegment()) {
      return const SizedBox.shrink();
    }
    return _TvSkipButton(
      label: _introDbLabel(segment.type),
      onPressed: _skipActiveIntroDbSegment,
    );
  }

  bool _hasNextEpisode() {
    _restoreEpisodeSnapshotIfNeeded('has_next_episode');
    final episodes = widget.tvMetadata?.seasonEpisodes;
    if (episodes == null || episodes.isEmpty) {
      return false;
    }

    final currentIndex = _currentEpisodeIndex();

    return currentIndex >= 0 && currentIndex < episodes.length - 1;
  }

  void _restoreEpisodeSnapshotIfNeeded(String stage) {
    final metadata = widget.tvMetadata;
    if (metadata == null ||
        metadata.seasonEpisodes?.isNotEmpty == true ||
        _contentMenuEpisodes.isEmpty) {
      return;
    }
    metadata.seasonEpisodes = List<EpisodeMetadata>.of(_contentMenuEpisodes);
    debugPrint(
      '[NextEpisodeDebug][episodes_restored] stage=$stage '
      'snapshotEpisodes=${_contentMenuEpisodes.length} '
      'current=S${metadata.seasonNumber}E${metadata.episodeNumber}',
    );
  }

  void _logNextEpisodeState(
    String stage, {
    Duration? position,
    Duration? duration,
    bool force = false,
  }) {
    _restoreEpisodeSnapshotIfNeeded(stage);
    final metadata = widget.tvMetadata;
    final episodes = metadata?.seasonEpisodes;
    final currentIndex = _currentEpisodeIndex();
    final strictIndex = episodes?.indexWhere(
          (episode) =>
              episode.episodeNumber == metadata?.episodeNumber &&
              episode.seasonNumber == metadata?.seasonNumber,
        ) ??
        -1;
    final hasNext = episodes != null &&
        currentIndex >= 0 &&
        currentIndex < episodes.length - 1;
    final nextEpisode = hasNext ? episodes[currentIndex + 1] : null;
    final isFullScreen = _betterPlayerControllerInitialized
        ? _betterPlayerController.isFullScreen
        : null;
    final hasIntroDbOutroTiming = _introDbTimings.segments.any(
      (segment) => segment.type == IntroDbSegmentType.credits,
    );
    final introDbOutroReached = position != null &&
        _introDbTimings.segments.any(
          (segment) =>
              segment.type == IntroDbSegmentType.credits &&
              position.inMilliseconds >= segment.startMs,
        );
    final signature = <Object?>[
      stage,
      metadata?.seasonNumber,
      metadata?.episodeNumber,
      metadata?.episodeId,
      episodes?.length,
      currentIndex,
      strictIndex,
      nextEpisode?.seasonNumber,
      nextEpisode?.episodeNumber,
      hasNext,
      widget.useTvControls,
      isFullScreen,
      betterPlayerControlsConfiguration.enableNextEpisodeButton,
      _showNextEpisodeButton,
      _nextEpisodeButtonDismissed,
      _introDbCreditsActive,
      _introDbLookupSettled,
      hasIntroDbOutroTiming,
      introDbOutroReached,
    ].join('|');
    if (!force && signature == _lastNextEpisodeDebugSignature) return;
    _lastNextEpisodeDebugSignature = signature;
    final progress = position != null &&
            duration != null &&
            duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).toStringAsFixed(4)
        : 'n/a';
    debugPrint(
      '[NextEpisodeDebug][$stage] media=S${metadata?.seasonNumber}'
      'E${metadata?.episodeNumber} episodeId=${metadata?.episodeId} '
      'episodes=${episodes?.length ?? 0} currentIndex=$currentIndex '
      'strictIndex=$strictIndex hasNext=$hasNext '
      'next=S${nextEpisode?.seasonNumber}E${nextEpisode?.episodeNumber} '
      'progress=$progress positionMs=${position?.inMilliseconds} '
      'durationMs=${duration?.inMilliseconds} tvControls=${widget.useTvControls} '
      'fullscreen=$isFullScreen setting='
      '${betterPlayerControlsConfiguration.enableNextEpisodeButton} '
      'show=$_showNextEpisodeButton dismissed=$_nextEpisodeButtonDismissed '
      'credits=$_introDbCreditsActive introDbSettled=$_introDbLookupSettled '
      'outroTiming=$hasIntroDbOutroTiming outroReached=$introDbOutroReached',
    );
  }

  int _currentEpisodeIndex() {
    _restoreEpisodeSnapshotIfNeeded('current_episode_index');
    final metadata = widget.tvMetadata;
    final episodes = metadata?.seasonEpisodes;
    if (metadata == null || episodes == null || episodes.isEmpty) return -1;

    final bySeasonAndNumber = episodes.indexWhere(
      (episode) =>
          episode.episodeNumber == metadata.episodeNumber &&
          (metadata.seasonNumber == null ||
              episode.seasonNumber == metadata.seasonNumber),
    );
    if (bySeasonAndNumber >= 0) return bySeasonAndNumber;

    final episodeId = metadata.episodeId;
    if (episodeId == null) return -1;
    return episodes.indexWhere((episode) => episode.episodeId == episodeId);
  }

  void _showNextEpisodeOverlay() {
    _logNextEpisodeState('floating_overlay_requested', force: true);
    if (_playbackCompletionHandled) {
      debugPrint(
        '[NextEpisodeDebug][floating_overlay_skipped] reason=completed',
      );
      return;
    }
    if (_nextEpisodeOverlay != null) {
      debugPrint(
        '[NextEpisodeDebug][floating_overlay_skipped] reason=already_inserted',
      );
      return;
    }

    final nextEpisode = _nextTvEpisode;
    if (nextEpisode == null) return;
    _phoneNextEpisode = nextEpisode;
    _phoneNextEpisodeCountdown = null;
    _nextEpisodeOverlay = OverlayEntry(builder: _buildPhoneNextEpisodeCard);

    Overlay.of(context, rootOverlay: true).insert(_nextEpisodeOverlay!);
    debugPrint(
      '[NextEpisodeDebug][floating_overlay_inserted] '
      'overlay=${identityHashCode(Overlay.of(context, rootOverlay: true))}',
    );
  }

  void _hideNextEpisodeOverlay() {
    _phoneNextEpisodeTimer?.cancel();
    _phoneNextEpisodeTimer = null;
    _phoneNextEpisode = null;
    _phoneNextEpisodeCountdown = null;
    _nextEpisodeOverlay?.remove();
    _nextEpisodeOverlay = null;
  }

  /// At the end of an episode on the phone: the card, counting down to the
  /// next one.
  void _showPhoneNextEpisodeCountdown(EpisodeMetadata nextEpisode) {
    _hideNextEpisodeOverlay();
    if (!mounted) return;
    _phoneNextEpisode = nextEpisode;
    _phoneNextEpisodeCountdown = _endCountdown;
    _nextEpisodeOverlay = OverlayEntry(builder: _buildPhoneNextEpisodeCard);
    Overlay.of(context, rootOverlay: true).insert(_nextEpisodeOverlay!);
    _phoneNextEpisodeTimer =
        Timer.periodic(const Duration(seconds: 1), (timer) {
      final countdown = _phoneNextEpisodeCountdown;
      if (!mounted || countdown == null) {
        timer.cancel();
        return;
      }
      if (countdown <= 1) {
        timer.cancel();
        _hideNextEpisodeOverlay();
        unawaited(_playNextEpisodeFromControls());
        return;
      }
      _phoneNextEpisodeCountdown = countdown - 1;
      _nextEpisodeOverlay?.markNeedsBuild();
    });
  }

  Widget _buildPhoneNextEpisodeCard(BuildContext context) {
    final episode = _phoneNextEpisode;
    if (episode == null || _inPictureInPicture) return const SizedBox.shrink();
    final counting = _phoneNextEpisodeCountdown != null;
    return _TvNextEpisodeOverlay(
      touch: true,
      liftedBy: _playerControlsVisible ? 128 : 0,
      episode: episode,
      countdown: _phoneNextEpisodeCountdown,
      countdownTotal: _endCountdown,
      cancelLabel: counting ? tr('cancel') : tr('watch_credits'),
      onCancel: () {
        if (!counting) {
          _nextEpisodeButtonDismissed = true;
          _showNextEpisodeButton = false;
        }
        _hideNextEpisodeOverlay();
      },
      busy: _startingContent,
      onPlay: () async {
        _phoneNextEpisodeTimer?.cancel();
        await _playNextEpisodeFromControls();
      },
    );
  }

  void startDurationTimer() {
    if (_durationTimer == null) {
      _durationTimer =
          Timer.periodic(const Duration(seconds: 1), (Timer timer) {
        setState(() {
          playbackDurationInSeconds++;
        });
      });

      _resetTimer = Timer.periodic(const Duration(seconds: 60), (Timer timer) {
        resetDurationTimer();
      });
    }
  }

  BetterPlayerDataSource _buildDataSource({
    required Map<String, String> sources,
    required List<BetterPlayerSubtitlesSource> subtitles,
    required Map<String, BetterPlayerVideoFormat?>? videoFormats,
    required Map<String, Map<String, String>> videoHeaders,
    String? preferredSourceKey,
  }) {
    final scoped = VideoUtils.scopeSourcesToLanguage(
      sources: sources,
      videoFormats: videoFormats,
      videoHeaders: videoHeaders,
      preferredLanguage: _activeLanguage,
    );
    final useYoutubeProxy =
        _currentProviderCode == VideoProvider.directYoutube.codeName;
    final rawPlaybackSources = <String, String>{
      for (final entry in scoped.sources.entries)
        if (!useYoutubeProxy ||
            !const {'auto', 'automatic', 'adaptive'}
                .contains(entry.key.trim().toLowerCase()))
          entry.key: useYoutubeProxy
              ? YouTube.proxiedPlaybackUrl(entry.value)
              : entry.value,
    };
    final playbackSources = rawPlaybackSources.isNotEmpty
        ? rawPlaybackSources
        : {
            for (final entry in scoped.sources.entries)
              entry.key: useYoutubeProxy
                  ? YouTube.proxiedPlaybackUrl(entry.value)
                  : entry.value,
          };
    final playbackFormats = scoped.videoFormats;
    final playbackHeaders = scoped.videoHeaders;

    final selectedRaw = (preferredSourceKey != null &&
            playbackSources.containsKey(preferredSourceKey))
        ? MapEntry(preferredSourceKey, playbackSources[preferredSourceKey]!)
        : (useYoutubeProxy
            ? (YouTube.preferredDefaultSource(
                  scoped.sources,
                  videoFormats: scoped.videoFormats,
                  capabilities: _decoderCapabilities,
                ) ??
                playbackSources.entries.first)
            : VideoUtils.preferredVideoSource(
                playbackSources,
                widget.settings.defaultVideoResolution,
              )!);
    final muxedDefault = useYoutubeProxy
        ? YouTube.preferredMuxedSource(
            scoped.sources,
            videoFormats: scoped.videoFormats,
          )
        : null;
    final selectedSource = MapEntry(
      selectedRaw.key,
      playbackSources[selectedRaw.key]!,
    );
    if (useYoutubeProxy) {
      final isAdaptive = YouTube.isAdaptiveStreamUrl(
            selectedSource.value,
            videoFormat: playbackFormats?[selectedSource.key],
          ) ||
          YouTube.isAdaptiveStreamUrl(
            scoped.sources[selectedSource.key],
            videoFormat: scoped.videoFormats?[selectedSource.key],
          );
      _hasYoutubeMuxedFallback = muxedDefault != null;
      _playingYoutubeAdaptive = isAdaptive;
      _youtubeCurrentResolutionKey = selectedSource.key;
      _youtubeAdaptiveQualityLabel = isAdaptive ? selectedSource.key : null;
      _youtubeWatchdog.configureSource(
        isAdaptive: isAdaptive,
        hasMuxedFallback: _hasYoutubeMuxedFallback,
      );
      final selectedHeight =
          VideoUtils.videoQualityHeight(selectedSource.key) ?? 0;
      debugPrint(
        'Travancore: defaultSource kind=${isAdaptive ? 'mpd' : 'muxed'} '
        'key=${selectedSource.key} height=$selectedHeight',
      );
    } else {
      _hasYoutubeMuxedFallback = false;
      _playingYoutubeAdaptive = false;
      _youtubeCurrentResolutionKey = null;
      _youtubeAdaptiveQualityLabel = null;
      _youtubeWatchdog.disarm();
    }
    final link = selectedSource.value;
    final suppliedHeaders = playbackHeaders[selectedSource.key];
    final resolvedHeaders = suppliedHeaders?.isNotEmpty == true
        ? suppliedHeaders!
        : VideoUtils.inferVideoHeaders(link) ?? const <String, String>{};
    final includeResolutions = useYoutubeProxy
        ? playbackSources.isNotEmpty
        : playbackSources.length > 1;
    final resolutionVideoFormats = <String, BetterPlayerVideoFormat?>{
      for (final source in playbackSources.entries)
        source.key:
            playbackFormats?[source.key] ?? _inferVideoFormat(source.value),
    };
    final resolutionHeaders = <String, Map<String, String>>{
      for (final source in playbackSources.entries)
        source.key: playbackHeaders[source.key]?.isNotEmpty == true
            ? playbackHeaders[source.key]!
            : VideoUtils.inferVideoHeaders(source.value) ??
                const <String, String>{},
    };
    final resolutionDisplayNames = <String, String>{
      for (final source in playbackSources.entries)
        source.key: _resolutionDisplayName(source.key),
    };
    final resolutionDescriptions = _resolutionDescriptions(playbackSources);

    final appSuppliedSubtitles = <BetterPlayerSubtitlesSource>[
      ...subtitles,
      ..._localSubtitles.appliedSubtitles,
      ..._externalSubtitles.appliedSubtitles,
    ];

    if (_activeLanguage == null &&
        _hasMuxedAudioLanguageEntries &&
        _languageVersions.isNotEmpty) {
      _activeLanguage = _languageVersions.first;
    }
    final resolutionMuxedAudioLanguages = _hasMuxedAudioLanguageEntries
        ? <String, String?>{
            for (final source in playbackSources.entries)
              source.key: _muxedAudioLanguageFor(
                YouTube.languageOfSourceKey(source.key) ?? _currentLanguage,
              ),
          }
        : null;

    return BetterPlayerDataSource(
      BetterPlayerDataSourceType.network,
      link,
      resolutions: includeResolutions ? playbackSources : null,
      selectedResolution: includeResolutions ? selectedSource.key : null,
      muxedAudioLanguage: _muxedAudioLanguageFor(_currentLanguage),
      resolutionMuxedAudioLanguages:
          includeResolutions ? resolutionMuxedAudioLanguages : null,
      resolutionVideoFormats:
          includeResolutions ? resolutionVideoFormats : null,
      resolutionHeaders: includeResolutions ? resolutionHeaders : null,
      resolutionDisplayNames:
          includeResolutions ? resolutionDisplayNames : null,
      resolutionDescriptions:
          includeResolutions && resolutionDescriptions.isNotEmpty
              ? resolutionDescriptions
              : null,
      videoFormat:
          playbackFormats?[selectedSource.key] ?? _inferVideoFormat(link),
      headers: resolvedHeaders,
      castConfiguration: widget.useTvControls
          ? null
          : BetterPlayerCastConfiguration(
              enableChromecast: !AoneroomPlaybackProxy.instance.isProxyUrl(link),
              title: widget.mediaType == MediaType.movie
                  ? widget.movieMetadata?.movieName
                  : widget.tvMetadata?.seriesName,
              subtitle: widget.mediaType == MediaType.movie
                  ? widget.movieMetadata?.releaseYear?.toString()
                  : 'S${widget.tvMetadata?.seasonNumber ?? 0} '
                      'E${widget.tvMetadata?.episodeNumber ?? 0} · '
                      '${widget.tvMetadata?.episodeName ?? ''}',
              imageUrl: _castArtworkUrl(),
              contentType: _castContentType(
                videoFormats?[selectedSource.key] ?? _inferVideoFormat(link),
              ),
              requestHeaders: resolvedHeaders,
              customData: <String, Object?>{
                if (AoneroomPlaybackProxy.instance.isProxyUrl(link))
                  'originalUrl':
                      AoneroomPlaybackProxy.instance.originalUrlForProxyUrl(link),
                'mediaType':
                    widget.mediaType == MediaType.movie ? 'movie' : 'tv',
                'mediaId': widget.mediaType == MediaType.movie
                    ? widget.movieMetadata?.movieId
                    : widget.tvMetadata?.tvId,
                if (widget.tvMetadata != null)
                  'seasonNumber': widget.tvMetadata!.seasonNumber,
                if (widget.tvMetadata != null)
                  'episodeNumber': widget.tvMetadata!.episodeNumber,
              },
            ),
      subtitles: appSuppliedSubtitles,
      // Streaming already has a bounded in-memory buffer. A persistent media
      // cache can fill the limited internal storage available on Android TVs.
      cacheConfiguration: const BetterPlayerCacheConfiguration(useCache: false),
      bufferingConfiguration: betterPlayerBufferingConfiguration,
    );
  }

  String _resolutionDisplayName(String sourceKey) {
    final separator = sourceKey.indexOf(' · ');
    return separator < 0 ? sourceKey : sourceKey.substring(0, separator);
  }

  Map<String, String> _resolutionDescriptions(Map<String, String> sources) => {
        for (final key in sources.keys)
          if (key.contains(' · ')) key: key.split(' · ').skip(1).join(' · '),
      };

  String? _castArtworkUrl() {
    final path = widget.mediaType == MediaType.movie
        ? widget.movieMetadata?.backdropPath ?? widget.movieMetadata?.posterPath
        : widget.tvMetadata?.backdropPath ?? widget.tvMetadata?.posterPath;
    return path == null || path.isEmpty
        ? null
        : '${TMDB_BASE_IMAGE_URL}w780$path';
  }

  String _castContentType(BetterPlayerVideoFormat? format) => switch (format) {
        BetterPlayerVideoFormat.hls => 'application/x-mpegURL',
        BetterPlayerVideoFormat.dash => 'application/dash+xml',
        _ => 'video/mp4',
      };

  void _applyPreferredAdaptiveQuality() {
    if (_currentProviderCode == VideoProvider.directYoutube.codeName) return;
    final preferredHeight = widget.settings.defaultVideoResolution;
    if (preferredHeight == 0) return;

    final tracks = _betterPlayerController.betterPlayerAsmsTracks
        .where((track) => (track.height ?? 0) > 0)
        .toList();
    if (tracks.isEmpty) return;

    final exact = tracks.where((track) => track.height == preferredHeight);
    if (exact.isNotEmpty) {
      // Recorded before the call: the changedTrack event fires inside
      // setTrack, and the listener must see this as an own apply, not a
      // manual pick worth remembering.
      _lastAppliedQualityHeight = exact.first.height;
      _betterPlayerController.setTrack(exact.first);
      return;
    }

    final atOrBelow = tracks.where(
      (track) => track.height! <= preferredHeight,
    );
    if (atOrBelow.isNotEmpty) {
      final best = atOrBelow.reduce(
        (best, track) => track.height! > best.height! ? track : best,
      );
      _lastAppliedQualityHeight = best.height;
      _betterPlayerController.setTrack(best);
      return;
    }
    final lowest = tracks.reduce(
      (best, track) => track.height! < best.height! ? track : best,
    );
    _lastAppliedQualityHeight = lowest.height;
    _betterPlayerController.setTrack(lowest);
  }

  /// Restores the audio language and quality the viewer last picked for this
  /// title, when the current stream still offers them. Runs after the global
  /// preferred quality so a per-title pick wins over the global default.
  /// A missing match simply keeps the stream default — a stale choice can
  /// never break playback.
  Future<void> _applySavedPlaybackPreferences() async {
    final movieId = widget.movieMetadata?.movieId;
    final seriesId = widget.tvMetadata?.tvId;
    if (movieId == null && seriesId == null) return;
    // Cross-device first: a newer cloud audio pick lands in the local
    // store before anything restores from it, so the restore below
    // plays the newest pick from any device. The merge never throws
    // and never touches quality, so a sync failure simply restores
    // the local pick exactly as before.
    await _playbackPrefsSync.syncAudioOnStart(
      movieId: movieId,
      seriesId: seriesId,
    );
    if (!mounted) return;
    final pref =
        await _playbackPrefs.load(movieId: movieId, seriesId: seriesId);
    if (pref == null || !mounted) return;
    final controller = _betterPlayerController;
    if (pref.audioLanguage != null || pref.audioLabel != null) {
      final tracks = controller.betterPlayerAsmsAudioTracks ??
          const <BetterPlayerAsmsAudioTrack>[];
      BetterPlayerAsmsAudioTrack? match;
      if (pref.audioLanguage != null) {
        match = tracks
            .where(
              (track) =>
                  track.language?.toLowerCase() ==
                  pref.audioLanguage!.toLowerCase(),
            )
            .firstOrNull;
      }
      match ??= tracks
          .where(
            (track) =>
                track.label != null && track.label == pref.audioLabel,
          )
          .firstOrNull;
      if (match != null && controller.betterPlayerAsmsAudioTrack != match) {
        // The event this fires is synchronous, so the handler runs
        // while the flag is up and knows this is a restore, not a pick.
        _savedOrManualAudioApplied = true;
        _restoringSavedAudio = true;
        try {
          controller.setAudioTrack(match);
        } finally {
          _restoringSavedAudio = false;
        }
      }
    }
    if (_currentProviderCode != VideoProvider.directYoutube.codeName) {
      final height = pref.qualityHeight;
      if (height != null) {
        final tracks = controller.betterPlayerAsmsTracks
            .where((track) => track.height == height)
            .toList();
        if (tracks.isNotEmpty) {
          _lastAppliedQualityHeight = height;
          controller.setTrack(tracks.first);
        }
      }
    }
  }

  /// A genuine audio pick: saved locally with one stamp, then pushed
  /// to the cloud with that same stamp so the two copies order
  /// identically. The cloud push never throws (signed out, rules not
  /// yet published, offline all degrade to local-only), so a pick is
  /// never lost because sync failed.
  Future<void> _saveAudioPreference(BetterPlayerAsmsAudioTrack track) async {
    final stampedAt = DateTime.now().toUtc();
    await _playbackPrefs.saveAudio(
      movieId: widget.movieMetadata?.movieId,
      seriesId: widget.tvMetadata?.tvId,
      language: track.language,
      label: track.label,
      updatedAtUtc: stampedAt,
    );
    await _playbackPrefsSync.pushPick(
      movieId: widget.movieMetadata?.movieId,
      seriesId: widget.tvMetadata?.tvId,
      language: track.language,
      label: track.label,
      updatedAtUtc: stampedAt,
    );
  }

  Future<void> _saveQualityPreference(int? height) {
    return _playbackPrefs.saveQuality(
      movieId: widget.movieMetadata?.movieId,
      seriesId: widget.tvMetadata?.tvId,
      height: height,
    );
  }

  BetterPlayerVideoFormat? _inferVideoFormat(String? url) {
    if (url == null || url.isEmpty) {
      return null;
    }

    final uri = Uri.tryParse(url);
    final path = uri?.path.toLowerCase() ?? url.toLowerCase();
    if (path.endsWith('.m3u8') || path.contains('/playlist/')) {
      return BetterPlayerVideoFormat.hls;
    }

    if (path.endsWith('.mpd')) {
      return BetterPlayerVideoFormat.dash;
    }

    return null;
  }

  void pauseDurationTimer() {
    updateAndLogTotalStreamingDuration(playbackDurationInSeconds);
    _durationTimer?.cancel();
    _durationTimer = null;
  }

  void resetDurationTimer() {
    setState(() {
      playbackDurationInSeconds = 0;
    });
  }

  /// During the pre-roll the player's position and duration are the ad's, so
  /// saving now would overwrite the resume point. Save once the content runs.
  bool _deferRecentInsertDuringPreRoll() {
    if (!_preRollActive && !_awaitingContentAfterPreRoll) return false;
    _recentInsertPending = true;
    return true;
  }

  Future<void> insertRecentMovieData() async {
    // Beta118 diagnostics: these exits are silent in the background saver,
    // so log them — otherwise a logcat cannot tell a skipped save from a
    // save that never ran.
    if (!mounted) {
      debugPrint('[Player] Save movie skipped: player unmounted');
      return;
    }
    if (_deferRecentInsertDuringPreRoll()) {
      debugPrint('[Player] Save movie deferred: pre-roll active');
      return;
    }
    await _dataManagement.insertRecentMovieData(
      context: context,
      betterPlayerController: _betterPlayerController,
      duration: duration,
      movieMetadata: widget.movieMetadata!,
      providerCode: _currentProviderCode,
    );
  }

  Future<void> insertRecentEpisodeData() async {
    if (!mounted) {
      debugPrint('[Player] Save episode skipped: player unmounted');
      return;
    }
    if (_deferRecentInsertDuringPreRoll()) {
      debugPrint('[Player] Save episode deferred: pre-roll active');
      return;
    }
    await _dataManagement.insertRecentEpisodeData(
      context: context,
      betterPlayerController: _betterPlayerController,
      duration: duration,
      tvMetadata: widget.tvMetadata!,
      providerCode: _currentProviderCode,
    );
  }

  void _saveRecentProgress() {
    savePlayerDataInBackground(
      widget.mediaType == MediaType.movie
          ? insertRecentMovieData
          : insertRecentEpisodeData,
      operation: 'playback progress',
    );
  }

  /// Close the player (pop navigation)
  void _closePlayer() {
    Navigator.pop(context);
  }

  BuildContext get _playerModalContext {
    // Fullscreen Better Player controls live on a separate root route. Use
    // the active navigator overlay so sheets are pushed above that route.
    final navigator = Navigator.of(context, rootNavigator: true);
    return navigator.overlay?.context ?? context;
  }

  MovieStreamMetadata? get _movieMetadataForContentMenu => widget.movieMetadata;

  TVStreamMetadata? get _tvMetadataForContentMenu {
    final metadata = widget.tvMetadata;
    if (metadata != null &&
        metadata.seasonEpisodes?.isNotEmpty != true &&
        _contentMenuEpisodes.isNotEmpty) {
      metadata.seasonEpisodes = List<EpisodeMetadata>.of(_contentMenuEpisodes);
      debugPrint(
        '[PlayerContentMenu] restored '
        '${metadata.seasonEpisodes!.length} season episodes',
      );
    }
    if (metadata != null &&
        metadata.allSeasons?.isNotEmpty != true &&
        _contentMenuSeasons.isNotEmpty) {
      metadata.allSeasons = List<SeasonMetadata>.of(_contentMenuSeasons);
    }
    return metadata;
  }

  Future<void> _openEpisodeList() async {
    debugPrint(
      '[PlayerContentMenu] open episodes requested '
      'mounted=$mounted menuOpen=$_isContentMenuOpen '
      'useTvControls=${widget.useTvControls}',
    );
    if (!mounted) {
      debugPrint('[PlayerContentMenu] episodes aborted: player unmounted');
      return;
    }
    if (_isContentMenuOpen) {
      debugPrint('[PlayerContentMenu] episodes aborted: menu already open');
      return;
    }
    if (widget.useTvControls) {
      debugPrint('[PlayerContentMenu] episodes routed to TV menu');
      _showTvEpisodeMenu();
      return;
    }

    final metadata = _tvMetadataForContentMenu;
    if (metadata?.seasonEpisodes?.isNotEmpty != true) {
      debugPrint('[PlayerContentMenu] episodes aborted: metadata is empty');
      return;
    }
    _isContentMenuOpen = true;
    try {
      final menuContext = _playerModalContext;
      final navigator = Navigator.of(menuContext, rootNavigator: true);
      debugPrint(
        '[PlayerContentMenu] showing episodes sheet '
        'episodes=${metadata!.seasonEpisodes!.length} '
        'context=${identityHashCode(menuContext)} '
        'overlay=${identityHashCode(navigator.overlay)} '
        'canPop=${navigator.canPop()}',
      );
      await _episodeSelection.showEpisodeSelectionBottomSheet(
        context: menuContext,
        colors: widget.colors,
        tvMetadata: metadata,
        onSaveProgress: _handleContentSwitch,
        closePlayer: _closePlayer,
      );
      debugPrint('[PlayerContentMenu] episodes sheet future completed');
    } catch (error, stackTrace) {
      _reportContentMenuError(error, stackTrace);
    } finally {
      _isContentMenuOpen = false;
      debugPrint('[PlayerContentMenu] episodes menu state reset');
    }
  }

  Future<void> _openMovieRecommendations() async {
    debugPrint(
      '[PlayerContentMenu] open recommendations requested '
      'mounted=$mounted menuOpen=$_isContentMenuOpen '
      'useTvControls=${widget.useTvControls}',
    );
    if (!mounted) {
      debugPrint(
          '[PlayerContentMenu] recommendations aborted: player unmounted');
      return;
    }
    if (_isContentMenuOpen) {
      debugPrint(
          '[PlayerContentMenu] recommendations aborted: menu already open');
      return;
    }
    if (widget.useTvControls) {
      debugPrint('[PlayerContentMenu] recommendations routed to TV menu');
      _showTvMovieRecommendationsMenu();
      return;
    }

    final metadata = _movieMetadataForContentMenu;
    if (metadata?.recommendations?.isNotEmpty != true) {
      debugPrint(
          '[PlayerContentMenu] recommendations aborted: metadata is empty');
      return;
    }
    _isContentMenuOpen = true;
    try {
      final menuContext = _playerModalContext;
      final navigator = Navigator.of(menuContext, rootNavigator: true);
      debugPrint(
        '[PlayerContentMenu] showing recommendations sheet '
        'recommendations=${metadata!.recommendations!.length} '
        'context=${identityHashCode(menuContext)} '
        'overlay=${identityHashCode(navigator.overlay)} '
        'canPop=${navigator.canPop()}',
      );
      await _movieRecommendations.showMovieRecommendationsBottomSheet(
        context: menuContext,
        colors: widget.colors,
        movieMetadata: metadata,
        onSaveProgress: _handleContentSwitch,
        closePlayer: _closePlayer,
      );
      debugPrint('[PlayerContentMenu] recommendations sheet future completed');
    } catch (error, stackTrace) {
      _reportContentMenuError(error, stackTrace);
    } finally {
      _isContentMenuOpen = false;
      debugPrint('[PlayerContentMenu] recommendations menu state reset');
    }
  }

  void _reportContentMenuError(Object error, StackTrace stackTrace) {
    debugPrint('[PlayerContentMenu] unable to open content menu: $error');
    debugPrintStack(stackTrace: stackTrace);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(tr('error_occured'))),
    );
  }

  void _saveWellnessSession({
    bool completed = false,
    bool syncImmediately = false,
  }) {
    if (!_betterPlayerControllerInitialized) return;
    savePlayerDataInBackground(
      () => _persistWellnessSession(
        completed: completed,
        syncImmediately: syncImmediately,
      ),
      operation: 'wellness session',
    );
  }

  Future<void> _persistWellnessSession({
    bool completed = false,
    bool syncImmediately = false,
  }) async {
    if (!_betterPlayerControllerInitialized) return;
    if (_preRollActive || _awaitingContentAfterPreRoll) return;
    // Requested before the first await so it reaches the player ahead of a
    // dispose that follows this call.
    final networkBytes = _flushNetworkUsage();
    final value = _betterPlayerController.videoPlayerController?.value;
    final positionMs = value?.position.inMilliseconds ?? 0;
    final durationMs = value?.duration?.inMilliseconds ?? duration * 1000;
    final isMovie = widget.mediaType == MediaType.movie;
    final movie = widget.movieMetadata;
    final episode = widget.tvMetadata;
    final rawId = isMovie ? movie?.movieId : episode?.episodeId;
    final fallbackEpisodeId = episode == null
        ? null
        : '${episode.tvId ?? 'unknown'}:${episode.seasonNumber ?? 0}:'
            '${episode.episodeNumber ?? 0}';
    final contentId = rawId?.toString() ?? fallbackEpisodeId;
    final title = isMovie ? movie?.movieName : episode?.seriesName;
    if (contentId == null || title == null || title.trim().isEmpty) return;
    final releaseDate = isMovie ? movie?.releaseDate : episode?.airDate;
    await WellnessProvider.instance.recordPlayback(
      sessionId: _analyticsSessionId,
      tracker: _wellnessTracker,
      mediaType: isMovie ? WellnessMediaType.movie : WellnessMediaType.episode,
      source: WellnessPlaybackSource.streaming,
      contentId: contentId,
      seriesId: isMovie ? null : episode?.tvId?.toString(),
      title: title,
      subtitle: isMovie ? null : episode?.episodeName,
      seasonNumber: episode?.seasonNumber,
      episodeNumber: episode?.episodeNumber,
      durationMs: durationMs,
      progressEndMs: positionMs,
      completed: completed,
      posterPath: isMovie ? movie?.posterPath : episode?.posterPath,
      backdropPath: isMovie ? movie?.backdropPath : episode?.backdropPath,
      releaseYear: isMovie
          ? movie?.releaseYear
          : DateTime.tryParse(releaseDate ?? '')?.year,
      provider: _analyticsProviderName,
      genres: isMovie ? movie?.genres ?? const [] : episode?.genres ?? const [],
      languages: isMovie
          ? movie?.languages ?? const []
          : episode?.languages ?? const [],
      countries: isMovie
          ? movie?.countries ?? const []
          : episode?.countries ?? const [],
      networkBytes: await networkBytes,
      syncImmediately: syncImmediately,
    );
  }

  /// The network data this player has used so far, or null where the
  /// platform does not measure it.
  Future<int?> _flushNetworkUsage() async {
    if (!_betterPlayerControllerInitialized) return null;
    try {
      return await _betterPlayerController.flushNetworkUsage();
    } catch (error) {
      debugPrint('[Player] network usage unavailable: $error');
      return _betterPlayerController.networkBytesTransferred;
    }
  }

  /// Captures the outgoing content now; persistence must not hold navigation.
  void _handleContentSwitch() {
    if (!mounted) return;
    savePlayerDataInBackground(
      () => _dataManagement.handleContentSwitch(
        context: context,
        mediaType: widget.mediaType!,
        betterPlayerController: _betterPlayerController,
        duration: duration,
        playbackDurationInSeconds: playbackDurationInSeconds,
        movieMetadata: widget.movieMetadata,
        tvMetadata: widget.tvMetadata,
        providerCode: _currentProviderCode,
      ),
      operation: 'playback progress on content switch',
    );
    _saveWellnessSession(
      completed: _playbackCompletionHandled,
      syncImmediately: true,
    );

    _automaticReportEndReason = 'content_switch';
    // Reset playback duration timer for next content
    playbackDurationInSeconds = 0;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    final isInBackground = (state == AppLifecycleState.paused) ||
        (state == AppLifecycleState.inactive);
    if (isInBackground) {
      _saveWellnessSession(
        completed: _playbackCompletionHandled,
        syncImmediately: true,
      );
      if (_isVideoInitializedSafely()) {
        _saveRecentProgress();
      }
    }
  }

  @override
  void dispose() {
    _streamingDnd.dispose();
    _sendAutomaticStreamReport();
    _feedbackConnection.dispose();
    _hideContentSwitchLoading();
    final controllerInitialized = _betterPlayerControllerInitialized;
    _prerollAd.dispose();
    if (_playerConfigured) {
      settings.removeListener(_syncAmbientGlowSetting);
      settings.removeListener(_syncAutoPipSetting);
    }
    final suppressionId = _occasionalEffectsSuppressionId;
    if (suppressionId != null) {
      _occasionalEffectsSuppressionId = null;
      // Keep effects suppressed through the outgoing route frame. This also
      // overlaps safely with a replacement player's newly acquired scope.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _appDependencies.releaseOccasionalEffectsSuppression(suppressionId);
      });
    }
    // _resetTimer?.cancel();
    _progressCheckTimer?.cancel();
    _youtubeWatchdogTimer?.cancel();
    _tvNextEpisodeTimer?.cancel();
    _hideNextEpisodeOverlay();

    // Restore original brightness before disposing
    BetterPlayerBrightnessManager.restoreOriginalBrightness();
    PlaybackWakeLock.instance.release(this);

    if (controllerInitialized) {
      _betterPlayerController.removeEventsListener(_onAnalyticsPlayerEvent);
    }
    _stopAnalyticsWatchClock();
    _wellnessTracker.pause();
    final bufferingStartedAt = _analyticsBufferingStartedAt;
    if (bufferingStartedAt != null) {
      _analyticsBufferingMs +=
          DateTime.now().difference(bufferingStartedAt).inMilliseconds;
    }
    settings.analytics.trackPlaybackSessionEnded(
      mediaType: _analyticsMediaType,
      contentId: _analyticsContentId,
      contentTitle: _analyticsContentTitle,
      surface: _analyticsSurface,
      sessionId: _analyticsSessionId,
      durationMs: _analyticsElapsedMs,
      watchedMs: _analyticsWatchedMs,
      bufferingMs: _analyticsBufferingMs,
      bufferCount: _analyticsBufferCount,
      providerSwitchCount: _analyticsProviderSwitchCount,
      provider: _analyticsProviderName,
    );
    if (controllerInitialized) {
      _saveWellnessSession(
        completed: _playbackCompletionHandled,
        syncImmediately: true,
      );
      _betterPlayerControllerInitialized = false;
      // Dispose the BetterPlayer controller to clean up resources
      _betterPlayerController.dispose();
    }
    _introService.close();
    _introDbService.close();

    // Reset orientation to portrait when leaving the player
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handleVideoFinished() {
    if (widget.mediaType == MediaType.tvShow) {
      _restoreEpisodeSnapshotIfNeeded('video_finished');
    }
    if (widget.mediaType == MediaType.tvShow) {
      _logNextEpisodeState('video_finished', force: true);
    }
    debugPrint(
      '[MovieRecommendationsDebug][VIDEO_FINISHED_ENTER] '
      'mediaType=${widget.mediaType} mounted=$mounted '
      'useTvControls=${widget.useTvControls} '
      'movieId=${widget.movieMetadata?.movieId} '
      'recommendations=${widget.movieMetadata?.recommendations?.length ?? 0}',
    );
    if (widget.mediaType == MediaType.tvShow &&
        widget.tvMetadata?.seasonEpisodes != null &&
        widget.tvMetadata!.seasonEpisodes!.isNotEmpty) {
      final episodes = widget.tvMetadata!.seasonEpisodes!;
      final currentIndex = _currentEpisodeIndex();

      // Check if there's a next episode
      if (currentIndex >= 0 && currentIndex < episodes.length - 1) {
        final nextEpisode = episodes[currentIndex + 1];

        if (widget.useTvControls) {
          // Having chosen to watch the credits, the end still moves on, as
          // Netflix does; the count leaves time to stop it.
          _showTvNextEpisodePrompt(startCountdown: true);
        } else {
          // Show countdown dialog for next episode
          debugPrint(
            '[NextEpisodeDebug][countdown_requested] '
            'next=S${nextEpisode.seasonNumber}E${nextEpisode.episodeNumber} '
            'contextMounted=${_playerModalContext.mounted} '
            'scheduler=${WidgetsBinding.instance.schedulerPhase}',
          );
          _showPhoneNextEpisodeCountdown(nextEpisode);
        }
      } else {
        // No next episode, show episode list
        if (widget.useTvControls) {
          _showTvEpisodeMenu();
        } else {
          unawaited(_openEpisodeList());
        }
      }
    } else if (widget.mediaType == MediaType.movie) {
      debugPrint(
        '[MovieRecommendationsDebug][MOVIE_FINISHED] '
        'movieId=${widget.movieMetadata?.movieId} '
        'recommendations=${widget.movieMetadata?.recommendations?.length ?? 0} '
        'ids=${widget.movieMetadata?.recommendations?.map((movie) => movie.movieId).join(',') ?? 'none'}',
      );
      if (widget.movieMetadata?.recommendations != null &&
          widget.movieMetadata!.recommendations!.isNotEmpty) {
        if (widget.useTvControls) {
          debugPrint(
            '[MovieRecommendationsDebug][PRESENT] target=tv_menu',
          );
          _showTvMovieRecommendationsMenu();
        } else {
          // Show recommended movie countdown
          final modalContext = _playerModalContext;
          final navigator = Navigator.of(modalContext, rootNavigator: true);
          debugPrint(
            '[MovieRecommendationsDebug][PRESENT] '
            'target=countdown contextMounted=${modalContext.mounted} '
            'fullscreen=${_betterPlayerController.isFullScreen} '
            'rootCanPop=${navigator.canPop()} '
            'overlay=${identityHashCode(navigator.overlay)}',
          );
          _movieRecommendations.showRecommendedMovieCountdown(
            context: modalContext,
            colors: widget.colors,
            movieMetadata: widget.movieMetadata!,
            onSaveProgress: _handleContentSwitch,
            closePlayer: _closePlayer,
          );
        }
      } else {
        debugPrint(
          '[MovieRecommendationsDebug][PRESENT_SKIPPED] '
          'reason=no_recommendations movieId=${widget.movieMetadata?.movieId}',
        );
      }
    }
  }

  void _handlePlaybackCompleted({required String source}) {
    final value = _betterPlayerController.videoPlayerController?.value;
    debugPrint(
      '[MovieRecommendationsDebug][COMPLETION_ENTER] '
      'source=$source mounted=$mounted preRoll=$_preRollActive '
      'handled=$_playbackCompletionHandled '
      'position=${value?.position.inMilliseconds} '
      'duration=${value?.duration?.inMilliseconds} '
      'playing=${value?.isPlaying} buffering=${value?.isBuffering}',
    );
    if (!mounted) {
      debugPrint(
        '[MovieRecommendationsDebug][COMPLETION_BLOCKED] reason=unmounted',
      );
      return;
    }
    if (_preRollActive) {
      debugPrint(
        '[MovieRecommendationsDebug][COMPLETION_BLOCKED] reason=pre_roll',
      );
      return;
    }
    if (_playbackCompletionHandled) {
      debugPrint(
        '[MovieRecommendationsDebug][COMPLETION_BLOCKED] '
        'reason=already_handled',
      );
      return;
    }
    // Beta118 diagnostics: position/duration at completion, so a logcat
    // shows whether the finish fired at the end or far from it. The save
    // outcome follows as the '[Player] Save ...' lines from the insert
    // functions (percentage, branch, id), or a 'Save ... skipped' line.
    debugPrint(
      '[Player] Playback completed via $source '
      'position=${value?.position.inSeconds}s '
      'duration=${value?.duration?.inSeconds}s',
    );
    _playbackCompletionHandled = true;
    _feedbackSession.recordCompletion();
    _stopAnalyticsWatchClock();
    _wellnessTracker.pause();
    _trackPlaybackEvent('finished', value: source);
    _saveWellnessSession(
      completed: true,
      syncImmediately: true,
    );

    // Write the finished state now, before the completion UI below. Without
    // this, the finished bookkeeping (row deleted, UpNext for the next
    // episode recorded) only happens on the next save trigger — play, pause,
    // fullscreen, backgrounding or exit — so closing the app right after
    // finishing leaves Continue Watching with no trace of the episode. The
    // save runs in the background (see `savePlayerDataInBackground`) and
    // never blocks or delays the completion UI.
    _saveRecentProgress();

    // Remove the near-end teaser before presenting the definitive completion
    // action. Native and fallback completion can arrive close together.
    _showNextEpisodeButton = false;
    _hideNextEpisodeOverlay();
    setState(() {
      _activeIntroDbSegment = null;
      _introDbCreditsActive = false;
    });
    _betterPlayerController.setControlsVisibility(false);
    _handleVideoFinished();
  }

  void _openTvMenu(String title, List<BetterPlayerTvMenuItem> items) {
    if (!mounted || !widget.useTvControls || items.isEmpty) return;
    _tvNextEpisodeTimer?.cancel();
    setState(() {
      _tvNextEpisode = null;
      _tvNextEpisodeCountdown = null;
      _tvMenu = _TvPlayerMenuData(title, items);
    });
    _tvControlsController.hide(preserveFocus: true);
  }

  void _closeTvMenu({bool showControls = true}) {
    if (!mounted || _tvMenu == null) return;
    setState(() => _tvMenu = null);
    if (showControls) {
      _tvControlsController.show(restorePreviousFocus: true);
    }
  }

  /// Subtitle timing over the picture, with the controls out of the way so
  /// the captions can be watched against the dialogue.
  void _showTvSubtitleTiming() {
    if (!mounted || !widget.useTvControls) return;
    setState(() => _tvSubtitleTimingOpen = true);
    _tvControlsController.hide(preserveFocus: true);
  }

  void _closeTvSubtitleTiming({bool showControls = true}) {
    if (!mounted || !_tvSubtitleTimingOpen) return;
    setState(() => _tvSubtitleTimingOpen = false);
    if (showControls) {
      _tvControlsController.show(restorePreviousFocus: true);
    }
  }

  bool _handleTvOverlayBack() {
    if (_tvMenu != null) {
      _closeTvMenu();
      return true;
    }
    if (_tvSubtitleTimingOpen) {
      _closeTvSubtitleTiming();
      return true;
    }
    if (_tvNextEpisode != null) {
      _dismissTvNextEpisodePrompt();
      return true;
    }
    return false;
  }

  void _showTvEpisodeMenu() {
    final metadata = widget.tvMetadata;
    final episodes = metadata?.seasonEpisodes;
    if (metadata == null || episodes == null || episodes.isEmpty) return;
    final season = episodes.first.seasonNumber;
    final items = <BetterPlayerTvMenuItem>[
      if ((metadata.allSeasons?.length ?? 0) > 1)
        BetterPlayerTvMenuItem(
          label: tr('select_season'),
          subtitle: tr('season_episodes', namedArgs: {'season': '$season'}),
          icon: PhosphorIcons.stack(),
          showsNext: true,
          onSelected: _showTvSeasonMenu,
        ),
      ...episodes.map(
        (episode) => BetterPlayerTvMenuItem(
          label: '${episode.episodeNumber}. ${episode.episodeName}',
          subtitle: [
            if (episode.runtime != null) '${episode.runtime}m',
            if (episode.voteAverage != null && episode.voteAverage! > 0)
              '★ ${episode.voteAverage!.toStringAsFixed(1)}',
          ].join('  •  '),
          icon: episode.episodeNumber == metadata.episodeNumber &&
                  episode.seasonNumber == metadata.seasonNumber
              ? PhosphorIcons.playCircle(PhosphorIconsStyle.fill)
              : PhosphorIcons.playCircle(),
          selected: episode.episodeNumber == metadata.episodeNumber &&
              episode.seasonNumber == metadata.seasonNumber,
          onSelected: () => _playTvEpisode(episode),
        ),
      ),
    ];
    _openTvMenu(
      tr('season_episodes', namedArgs: {'season': '$season'}),
      items,
    );
  }

  void _showTvSeasonMenu() {
    final metadata = widget.tvMetadata;
    final seasons = metadata?.allSeasons;
    if (metadata == null || seasons == null || seasons.isEmpty) return;
    final browsedSeason = metadata.seasonEpisodes?.isNotEmpty == true
        ? metadata.seasonEpisodes!.first.seasonNumber
        : metadata.seasonNumber;
    _openTvMenu(
      tr('select_season'),
      seasons
          .map(
            (season) => BetterPlayerTvMenuItem(
              label: season.seasonName,
              subtitle: tr(
                'episodes_count',
                namedArgs: {'count': '${season.episodeCount}'},
              ),
              icon: PhosphorIcons.stack(),
              selected: season.seasonNumber == browsedSeason,
              showsNext: true,
              onSelected: () => unawaited(
                _loadTvSeasonEpisodes(season.seasonNumber),
              ),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<void> _loadTvSeasonEpisodes(int seasonNumber) async {
    final metadata = widget.tvMetadata;
    if (metadata == null) return;
    _openTvMenu(
      tr('select_season'),
      [
        BetterPlayerTvMenuItem(
          label: '${tr('loading_episodes')}…',
          icon: PhosphorIcons.spinnerGap(),
          enabled: false,
          onSelected: () {},
        ),
      ],
    );
    final loaded = await _episodeSelection.fetchEpisodesForSeason(
      context,
      seasonNumber,
      metadata,
      widget.colors,
    );
    if (!mounted || _tvMenu == null) return;
    if (loaded) {
      _showTvEpisodeMenu();
    } else {
      _showTvSeasonMenu();
    }
  }

  void _showTvMovieRecommendationsMenu() {
    final metadata = widget.movieMetadata;
    final recommendations = metadata?.recommendations;
    debugPrint(
      '[MovieRecommendationsDebug][TV_MENU_ENTER] '
      'mounted=$mounted movieId=${metadata?.movieId} '
      'recommendations=${recommendations?.length ?? 0}',
    );
    if (metadata == null ||
        recommendations == null ||
        recommendations.isEmpty) {
      debugPrint(
        '[MovieRecommendationsDebug][TV_MENU_SKIPPED] '
        'reason=missing_metadata_or_recommendations',
      );
      return;
    }
    _openTvMenu(
      tr('recommended_movies'),
      recommendations
          .map(
            (movie) => BetterPlayerTvMenuItem(
              label: movie.title,
              subtitle: [
                if (movie.releaseDate?.isNotEmpty == true)
                  movie.releaseDate!.split('-').first,
                if (movie.voteAverage != null && movie.voteAverage! > 0)
                  '★ ${movie.voteAverage!.toStringAsFixed(1)}',
              ].join('  •  '),
              icon: PhosphorIcons.filmSlate(),
              onSelected: () => _playTvMovie(movie),
            ),
          )
          .toList(growable: false),
    );
  }

  void _showTvProviderMenu() {
    final providers = widget.availableProviders;
    if (providers == null || providers.isEmpty) return;
    final items = providers.map(
      (provider) {
        final selected = provider.codeName == _currentProviderCode;
        final loading = _loadingProviders.contains(provider.codeName);
        final error = _providerErrors[provider.codeName];
        final rawDiag = _effectiveProviderDiagnostic(provider.codeName);
        final showCopy = ProviderDiag.showBetaProviderDiagnostics &&
            (error != null ||
                (rawDiag != null && rawDiag.isNotEmpty) ||
                _providerDiagMeta.containsKey(provider.codeName) ||
                selected);
        final successDiag =
            ProviderDiag.showBetaProviderDiagnostics && error == null
                ? rawDiag
                : null;
        final content = provider.content?.trim();
        return BetterPlayerTvMenuItem(
          label: provider.displayName,
          subtitle: loading
              ? tr('loading_video_sources')
              : error ??
                  [
                    if (selected) tr('currently_playing'),
                    if (content?.isNotEmpty == true) content!,
                    if (successDiag != null && successDiag.isNotEmpty)
                      successDiag,
                    if (!selected &&
                        content?.isNotEmpty != true &&
                        (successDiag == null || successDiag.isEmpty))
                      tr('video_source'),
                  ].join('  •  '),
          icon: error != null
              ? PhosphorIcons.warningCircle()
              : selected
                  ? PhosphorIcons.playCircle(PhosphorIconsStyle.fill)
                  : PhosphorIcons.hardDrives(),
          selected: selected,
          enabled: !loading && !_isSwitchingProvider,
          secondaryIcon: showCopy ? PhosphorIcons.copy() : null,
          secondaryTooltip: showCopy ? 'Copy diagnostic' : null,
          onSecondaryAction: showCopy
              ? () async {
                  final payload = _copyPayloadForProvider(provider.codeName);
                  await Clipboard.setData(ClipboardData(text: payload));
                  if (mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        duration: Duration(seconds: 2),
                        content: Text('Copied diagnostic'),
                      ),
                    );
                  }
                }
              : null,
          onSelected: selected
              ? _closeTvMenu
              : () => _switchToProvider(
                    provider.codeName,
                    refreshMenu: () {
                      if (_tvMenu != null) {
                        _showTvProviderMenu();
                      }
                    },
                    closeMenu: _closeTvMenu,
                  ),
        );
      },
    ).toList(growable: true);
    if (ProviderDiag.showBetaProviderDiagnostics) {
      items.add(
        BetterPlayerTvMenuItem(
          label: 'Copy diagnostics',
          subtitle: 'Copy provider diagnostics to clipboard',
          icon: PhosphorIcons.copy(),
          onSelected: () async {
            final payloads = providers
                .map((p) => _copyPayloadForProvider(p.codeName))
                .join('\n---\n');
            final text = payloads.isNotEmpty
                ? payloads
                : _copyPayloadForProvider(_currentProviderCode ?? '');
            await Clipboard.setData(ClipboardData(text: text));
            if (mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(
                  duration: Duration(seconds: 2),
                  content: Text('Copied diagnostic'),
                ),
              );
            }
          },
        ),
      );
    }
    _openTvMenu(tr('select_provider'), items);
  }

  EpisodeMetadata? get _nextTvEpisode {
    final metadata = widget.tvMetadata;
    final episodes = metadata?.seasonEpisodes;
    if (metadata == null || episodes == null || episodes.isEmpty) return null;
    final currentIndex = episodes.indexWhere(
      (episode) =>
          episode.episodeNumber == metadata.episodeNumber &&
          episode.seasonNumber == metadata.seasonNumber,
    );
    if (currentIndex < 0 || currentIndex >= episodes.length - 1) return null;
    return episodes[currentIndex + 1];
  }

  /// Netflix's pace: a longer count at the credits, where the episode is
  /// still playing, and a short one once it has ended.
  static const _creditsCountdown = 15;
  static const _endCountdown = 10;

  void _showTvNextEpisodePrompt({
    required bool startCountdown,
    bool atCredits = false,
  }) {
    final nextEpisode = _nextTvEpisode;
    _logNextEpisodeState(
      startCountdown ? 'tv_countdown_requested' : 'tv_prompt_requested',
      force: true,
    );
    if (!mounted || nextEpisode == null) {
      debugPrint(
        '[NextEpisodeDebug][tv_prompt_skipped] mounted=$mounted '
        'nextEpisode=${nextEpisode == null ? 'null' : 'available'}',
      );
      return;
    }
    _tvNextEpisodeTimer?.cancel();
    final seconds = atCredits ? _creditsCountdown : _endCountdown;
    setState(() {
      _tvMenu = null;
      _tvSubtitleTimingOpen = false;
      _tvNextEpisode = nextEpisode;
      _tvNextEpisodeAtCredits = atCredits;
      _tvNextEpisodeCountdownTotal = seconds;
      _tvNextEpisodeCountdown = startCountdown ? seconds : null;
    });
    _tvControlsController.hide(preserveFocus: true);
    if (!startCountdown) return;
    _tvNextEpisodeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _tvNextEpisode == null) {
        timer.cancel();
        return;
      }
      final countdown = _tvNextEpisodeCountdown ?? 0;
      if (countdown <= 1) {
        timer.cancel();
        unawaited(_playTvEpisode(nextEpisode));
      } else {
        setState(() => _tvNextEpisodeCountdown = countdown - 1);
      }
    });
  }

  void _clearTvNextEpisodePrompt({bool showControls = true}) {
    _tvNextEpisodeTimer?.cancel();
    _tvNextEpisodeTimer = null;
    if (!mounted || _tvNextEpisode == null) return;
    setState(() {
      _tvNextEpisode = null;
      _tvNextEpisodeCountdown = null;
    });
    if (showControls) {
      _tvControlsController.show(restorePreviousFocus: true);
    }
  }

  void _dismissTvNextEpisodePrompt() {
    _nextEpisodeButtonDismissed = true;
    _showNextEpisodeButton = false;
    _clearTvNextEpisodePrompt();
  }

  Future<void> _startContent(Future<void> Function() action) async {
    if (_startingContent || !mounted) return;
    setState(() => _startingContent = true);
    _nextEpisodeOverlay?.markNeedsBuild();
    // Fullscreen controls live on a separate route. Show feedback above that
    // route too while preparing the next content for navigation.
    _contentSwitchLoading = OverlayEntry(
      builder: (_) => const Positioned.fill(
        child: AbsorbPointer(
          child: ColoredBox(
            color: Color(0x66000000),
            child: Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true)
        .overlay!
        .insert(_contentSwitchLoading!);
    try {
      await action();
    } finally {
      _hideContentSwitchLoading();
      if (mounted) {
        setState(() => _startingContent = false);
        _nextEpisodeOverlay?.markNeedsBuild();
      }
    }
  }

  void _hideContentSwitchLoading() {
    _contentSwitchLoading?.remove();
    _contentSwitchLoading?.dispose();
    _contentSwitchLoading = null;
  }

  Future<void> _playTvEpisode(EpisodeMetadata episode) =>
      _startContent(() async {
        _tvNextEpisodeTimer?.cancel();
        if (mounted) {
          setState(() {
            _tvMenu = null;
            _tvSubtitleTimingOpen = false;
          });
        }
        _handleContentSwitch();
        if (!mounted) return;
        _hideContentSwitchLoading();
        _hideNextEpisodeOverlay();
        setState(() {
          _tvNextEpisode = null;
          _tvNextEpisodeCountdown = null;
        });
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (context) => AdsterraPlaybackGate.buildLoader(context,
                television: widget.useTvControls,
                builder: (context) => TVVideoLoader(
                      download: false,
                      useTvPlayer: widget.useTvControls,
                      onTvPlayerExit: widget.onTvPlayerExit,
                      metadata: _metadataForTvEpisode(episode),
                      adStage: PlaybackAdStage.episodeSwitch,
                    )),
          ),
        );
      });

  Future<void> _playTvMovie(MovieRecommendation movie) =>
      _startContent(() async {
        if (mounted) setState(() => _tvMenu = null);
        _handleContentSwitch();
        if (!mounted) return;
        _hideContentSwitchLoading();
        _hideNextEpisodeOverlay();
        final metadata = MovieStreamMetadata(
          movieId: movie.movieId,
          movieName: movie.title,
          posterPath: movie.posterPath,
          backdropPath: movie.backdropPath,
          releaseDate: movie.releaseDate,
          releaseYear: movie.releaseDate == null
              ? null
              : DateTime.tryParse(movie.releaseDate!)?.year,
          isAdult: false,
          elapsed: 0,
        );
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (context) => AdsterraPlaybackGate.buildLoader(context,
                television: widget.useTvControls,
                builder: (context) => MovieVideoLoader(
                      download: false,
                      useTvPlayer: widget.useTvControls,
                      onTvPlayerExit: widget.onTvPlayerExit,
                      metadata: metadata,
                      adStage: PlaybackAdStage.movieSwitch,
                    )),
          ),
        );
      });

  TVStreamMetadata _metadataForTvEpisode(EpisodeMetadata episode) {
    final current = widget.tvMetadata!;
    return TVStreamMetadata(
      elapsed: null,
      episodeId: episode.episodeId,
      episodeName: episode.episodeName,
      episodeNumber: episode.episodeNumber,
      posterPath: current.posterPath,
      backdropPath: episode.stillPath ?? current.backdropPath,
      seasonNumber: episode.seasonNumber,
      seriesName: current.seriesName,
      tvId: current.tvId,
      airDate: episode.airDate,
      genres: current.genres,
      languages: current.languages,
      countries: current.countries,
      seasonEpisodes: current.seasonEpisodes,
      allSeasons: current.allSeasons,
    );
  }

  void _showProviderSwitcher() {
    final providers = widget.availableProviders;
    if (providers == null || providers.isEmpty) return;

    showPlayerSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: .72,
            minChildSize: .45,
            maxChildSize: .96,
            snap: true,
            builder: (context, scrollController) => PlayerSheetScaffold(
              title: tr('select_provider'),
              subtitle: '${providers.length} ${tr('video_source')}',
              actions: [
                PlayerSheetAction(
                  icon: PhosphorIcons.x(),
                  tooltip: tr('close'),
                  onPressed: () => Navigator.pop(sheetContext),
                ),
              ],
              child: ListView.separated(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                itemCount: providers.length,
                separatorBuilder: (_, __) => const SizedBox(height: 2),
                itemBuilder: (context, index) {
                  final provider = providers[index];
                  final selected = provider.codeName == _currentProviderCode;
                  final loading = _loadingProviders.contains(provider.codeName);
                  final error = _providerErrors[provider.codeName];
                  final rawDiag = _effectiveProviderDiagnostic(provider.codeName);
                  final successDiag =
                      ProviderDiag.showBetaProviderDiagnostics && error == null
                          ? rawDiag
                          : null;
                  final showCopy = ProviderDiag.showBetaProviderDiagnostics;
                  final copyDiag = showCopy
                      ? _copyPayloadForProvider(provider.codeName)
                      : null;
                  final content = provider.content?.trim();
                  return PlayerChoiceCard(
                    kicker: selected ? tr('player_now_playing') : null,
                    title: provider.displayName,
                    selected: selected,
                    subtitle: loading
                        ? tr('loading_video_sources')
                        : error ??
                            (successDiag != null && successDiag.isNotEmpty
                                ? [
                                    if (content?.isNotEmpty == true) content!,
                                    successDiag,
                                  ].join(' • ')
                                : (content?.isNotEmpty == true
                                    ? content
                                    : tr('video_source'))),
                    trailing: loading
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : copyDiag == null || copyDiag.isEmpty
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Copy diagnostic',
                                    icon: Icon(
                                      PhosphorIcons.copy(),
                                      size: 18,
                                    ),
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: copyDiag),
                                      );
                                      if (context.mounted) {
                                        ScaffoldMessenger.maybeOf(context)
                                            ?.showSnackBar(
                                          const SnackBar(
                                            duration: Duration(seconds: 2),
                                            content: Text('Diagnostic copied'),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  if (error != null)
                                    Icon(
                                      PhosphorIcons.warningCircle(),
                                      color: Theme.of(context).colorScheme.error,
                                    ),
                                ],
                              ),
                    onTap: selected || loading || _isSwitchingProvider
                        ? null
                        : () => _switchToProvider(
                              provider.codeName,
                              refreshMenu: () {
                                if (sheetContext.mounted) setSheetState(() {});
                              },
                              closeMenu: () {
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                              },
                            ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  void _tickYoutubeWatchdog() {
    if (!mounted ||
        _exitingPlayer ||
        _preRollActive ||
        _isSwitchingProvider ||
        _fallingBackToYoutubeMuxed ||
        _currentProviderCode != VideoProvider.directYoutube.codeName ||
        !_playingYoutubeAdaptive ||
        !_hasYoutubeMuxedFallback) {
      return;
    }
    final controller = _betterPlayerController.videoPlayerController;
    if (controller == null || !controller.value.initialized) return;
    final value = controller.value;
    final decision = _youtubeWatchdog.evaluateSample(
      now: DateTime.now(),
      position: value.position,
      isPlayingIntent: _youtubePlayingIntent || value.isPlaying,
      isBuffering: value.isBuffering,
    );
    if (decision != null) {
      unawaited(
        _fallbackToYoutubeMuxed(
          trigger: decision.trigger,
          position: decision.position,
          attempt: decision.attempt,
        ),
      );
    }
  }

  /// Steps down one quality level (down to 360p) at the same position and
  /// language when Android's MediaCodec rejects a Travancore format with
  /// NO_EXCEEDS_CAPABILITIES / decoder init failure.
  Future<bool> _fallbackYoutubeDecoderStepDown(String errorText) async {
    if (_fallingBackYoutubeDecoder || !mounted) return false;
    final currentKey = _youtubeCurrentResolutionKey ?? '';
    if (currentKey.isNotEmpty) {
      _youtubeDecoderFailedKeys.add(currentKey);
    }
    final scoped = VideoUtils.scopeSourcesToLanguage(
      sources: _activeSources,
      videoFormats: _activeVideoFormats,
      videoHeaders: _activeVideoHeaders,
      preferredLanguage: _activeLanguage,
    );
    final candidates = <String, String>{
      for (final entry in scoped.sources.entries)
        if (!_youtubeDecoderFailedKeys.contains(entry.key) &&
            !_youtubeDecoderFailedKeys
                .contains(YouTube.stripLanguageFromSourceKey(entry.key)))
          entry.key: entry.value,
    };
    final nextEntry = YouTube.nextLowerQualitySource(
      candidates,
      currentKey: currentKey,
      minHeight: 360,
    );
    if (nextEntry == null) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              currentKey.isNotEmpty
                  ? '$currentKey is not supported by this device\'s video decoder.'
                  : 'This quality is not supported by this device\'s video decoder.',
            ),
          ),
        );
      }
      return false;
    }

    final currentPos =
        _betterPlayerController.videoPlayerController?.value.position ??
            Duration.zero;
    final targetPos =
        currentPos > Duration.zero ? currentPos : _lastYoutubeMuxedPosition;
    final nextKey = YouTube.stripLanguageFromSourceKey(nextEntry.key);
    final nextPlaybackUrl = YouTube.proxiedPlaybackUrl(nextEntry.value);
    final isAdaptive = YouTube.isAdaptiveStreamUrl(
      nextEntry.value,
      videoFormat: scoped.videoFormats?[nextEntry.key],
    );

    _fallingBackYoutubeDecoder = true;
    try {
      debugPrint(
        'Travancore: decoder-cap fallback from=$currentKey to=$nextKey '
        'positionMs=${targetPos.inMilliseconds}',
      );
      _playingYoutubeAdaptive = isAdaptive;
      _youtubeCurrentResolutionKey = nextKey;
      _youtubeAdaptiveQualityLabel = isAdaptive ? nextKey : null;
      await _betterPlayerController.setResolution(
        nextPlaybackUrl,
        name: nextKey,
      );
      if (!mounted) return false;
      if (targetPos > Duration.zero) {
        await _betterPlayerController.seekTo(targetPos);
      }
      await _betterPlayerController.play();
      if (!mounted) return true;
      final fromHeight = VideoUtils.videoQualityHeight(currentKey);
      final toHeight = VideoUtils.videoQualityHeight(nextKey);
      final fromLabel = fromHeight != null ? '${fromHeight}p' : currentKey;
      final toLabel = toHeight != null ? '${toHeight}p' : nextKey;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '$fromLabel isn\'t supported on this device — switching to $toLabel',
          ),
        ),
      );
      return true;
    } catch (error) {
      debugPrint('[Travancore] decoder step-down failed: $error');
      return false;
    } finally {
      _fallingBackYoutubeDecoder = false;
    }
  }

  /// Falls back to muxed progressive MP4 at the same position when a
  /// user-selected Travancore adaptive quality stalls, seeks fail, or hits 403.
  Future<bool> _fallbackToYoutubeMuxed({
    Duration? position,
    String? trigger,
    int? attempt,
  }) async {
    if (_fallingBackToYoutubeMuxed || !mounted || !_hasYoutubeMuxedFallback) {
      return false;
    }
    final scoped = VideoUtils.scopeSourcesToLanguage(
      sources: _activeSources,
      videoFormats: _activeVideoFormats,
      videoHeaders: _activeVideoHeaders,
      preferredLanguage: _activeLanguage,
    );
    final muxedDefault = YouTube.preferredMuxedSource(
      scoped.sources,
      videoFormats: scoped.videoFormats,
    );
    if (muxedDefault == null) return false;

    final currentPos =
        _betterPlayerController.videoPlayerController?.value.position ??
            Duration.zero;
    final basePos = (position != null && position > Duration.zero)
        ? position
        : (currentPos > Duration.zero ? currentPos : _lastYoutubeMuxedPosition);

    final String effectiveTrigger;
    final Duration requestedPos;
    final int attemptNumber;
    if (trigger != null && attempt != null) {
      effectiveTrigger = trigger;
      requestedPos = basePos;
      attemptNumber = attempt;
    } else {
      final decision = _youtubeWatchdog.requestImmediateFallback(
        fallbackPosition: basePos,
        at: DateTime.now(),
      );
      if (decision == null) return false;
      effectiveTrigger = decision.trigger;
      requestedPos =
          decision.position > Duration.zero ? decision.position : basePos;
      attemptNumber = decision.attempt;
    }

    final totalDuration =
        _betterPlayerController.videoPlayerController?.value.duration;
    var clampedPosition = requestedPos < Duration.zero
        ? Duration.zero
        : requestedPos;
    if (totalDuration != null && totalDuration > Duration.zero) {
      final maxSeek = totalDuration > const Duration(seconds: 5)
          ? totalDuration - const Duration(seconds: 5)
          : totalDuration;
      if (clampedPosition > maxSeek) clampedPosition = maxSeek;
    }

    _fallingBackToYoutubeMuxed = true;
    final fromKey =
        _youtubeAdaptiveQualityLabel ?? _youtubeCurrentResolutionKey ?? 'Adaptive';
    final muxedKey = YouTube.stripLanguageFromSourceKey(muxedDefault.key);
    final muxedPlaybackUrl = YouTube.proxiedPlaybackUrl(muxedDefault.value);

    try {
      _playingYoutubeAdaptive = false;
      _youtubeAdaptiveQualityLabel = null;
      _youtubeCurrentResolutionKey = muxedKey;
      _youtubeWatchdog.disarm();
      debugPrint(
        'Travancore: fallback trigger=$effectiveTrigger '
        'from=$fromKey to=$muxedKey '
        'positionMs=${clampedPosition.inMilliseconds} '
        'attempt=$attemptNumber',
      );
      await _betterPlayerController.setResolution(
        muxedPlaybackUrl,
        name: muxedKey,
      );
      if (!mounted) return false;
      if (clampedPosition > Duration.zero) {
        await _betterPlayerController.seekTo(clampedPosition);
      }
      await _betterPlayerController.play();
      if (!mounted) return true;
      final pickedHeight = VideoUtils.videoQualityHeight(fromKey);
      final pickedText = pickedHeight != null ? '${pickedHeight}p' : fromKey;
      final muxedHeight = VideoUtils.videoQualityHeight(muxedKey);
      final muxedText = muxedHeight != null ? '${muxedHeight}p' : muxedKey;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('$pickedText unavailable — continuing in $muxedText'),
        ),
      );
      return true;
    } catch (error) {
      debugPrint('[Travancore] muxed fallback failed: $error');
      return false;
    } finally {
      _fallingBackToYoutubeMuxed = false;
    }
  }

  /// The player's last automatic recovery step: provider links expire, so
  /// resolve the current provider again and carry on from [position]. The
  /// playback error shows only if this fails too.
  Future<bool> _refreshCurrentProviderSource(Duration? position) async {
    final providerCode = _currentProviderCode;
    if (providerCode == VideoProvider.directYoutube.codeName &&
        _playingYoutubeAdaptive) {
      if (await _fallbackToYoutubeMuxed(position: position)) {
        return true;
      }
    }
    final known = widget.availableProviders
            ?.any((provider) => provider.codeName == providerCode) ==
        true;
    if (!mounted || providerCode == null || !known) return false;
    return _switchToProvider(
      providerCode,
      reload: true,
      resumeAt: position,
      refreshMenu: () {},
      closeMenu: () {},
    );
  }

  /// Switches to [providerCode], or with [reload] resolves the current
  /// provider again for a fresh link. Returns whether the new source is set up.
  Future<bool> _switchToProvider(
    String providerCode, {
    required VoidCallback refreshMenu,
    required VoidCallback closeMenu,
    bool reload = false,
    Duration? resumeAt,
  }) async {
    if (_isSwitchingProvider ||
        (!reload && providerCode == _currentProviderCode)) {
      return false;
    }
    if (!reload) _feedbackSourceSwitches++;
    final analyticsStopwatch = Stopwatch()..start();
    final providerName = _providerDisplayName(providerCode);
    final analyticsPurpose = reload ? 'source_refresh' : 'provider_switch';
    if (reload) {
      // The cached links are the ones that stopped working.
      _loadedProviders.remove(providerCode);
      _providerResults.remove(providerCode);
    }

    setState(() {
      _isSwitchingProvider = true;
      _loadingProviders.add(providerCode);
      _providerErrors.remove(providerCode);
    });
    refreshMenu();

    final position = resumeAt ??
        _betterPlayerController.videoPlayerController?.value.position ??
        Duration.zero;
    // A refresh replaces a source that failed while the viewer watched it.
    final wasPlaying = reload ||
        _betterPlayerController.videoPlayerController?.value.isPlaying == true;
    final previousDataSource = _betterPlayerController.betterPlayerDataSource;
    final previousLanguage = _activeLanguage;
    var replacementStarted = false;
    var switched = false;
    var currentStage = 'load';
    try {
      await _betterPlayerController.pause();
      _activeLanguage = null;
      var source = _loadedProviders[providerCode];
      if (source == null) {
        final provider = widget.availableProviders!.firstWhere(
          (candidate) => candidate.codeName == providerCode,
        );
        final resultFuture = _providerResults[providerCode] ??= (reload &&
                providerCode == VideoProvider.directYoutube.codeName)
            ? YouTube.refreshLinksForSources(
                _activeSources.values,
                preserveLanguageLabels: _languageVersions.isNotEmpty,
              ).then(
                (fast) async =>
                    fast ??
                    await (widget.mediaType == MediaType.movie
                        ? ProviderLoader.loadMovieFromProvider(
                            provider: provider,
                            movieId: widget.movieMetadata!.movieId!,
                            scraperApiUrl: _resolveScraperApiUrl(),
                            title: widget.movieMetadata?.movieName,
                            releaseYear: widget.movieMetadata?.effectiveReleaseYear,
                            runtimeMinutes: widget.movieMetadata?.runtime,
                            originalLanguage:
                                widget.movieMetadata?.originalLanguage,
                          )
                        : ProviderLoader.loadTVFromProvider(
                            provider: provider,
                            tvId: widget.tvMetadata!.tvId!,
                            seasonNumber: widget.tvMetadata!.seasonNumber!,
                            episodeNumber: widget.tvMetadata!.episodeNumber!,
                            scraperApiUrl: _resolveScraperApiUrl(),
                            title: widget.tvMetadata?.seriesName,
                            originalLanguage:
                                widget.tvMetadata?.originalLanguage,
                          )),
              )
            : (widget.mediaType == MediaType.movie
                ? ProviderLoader.loadMovieFromProvider(
                    provider: provider,
                    movieId: widget.movieMetadata!.movieId!,
                    scraperApiUrl: _resolveScraperApiUrl(),
                    title: widget.movieMetadata?.movieName,
                    releaseYear: widget.movieMetadata?.effectiveReleaseYear,
                    runtimeMinutes: widget.movieMetadata?.runtime,
                    originalLanguage: widget.movieMetadata?.originalLanguage,
                  )
                : ProviderLoader.loadTVFromProvider(
                    provider: provider,
                    tvId: widget.tvMetadata!.tvId!,
                    seasonNumber: widget.tvMetadata!.seasonNumber!,
                    episodeNumber: widget.tvMetadata!.episodeNumber!,
                    scraperApiUrl: _resolveScraperApiUrl(),
                    title: widget.tvMetadata?.seriesName,
                    originalLanguage: widget.tvMetadata?.originalLanguage,
                  ));
        final result = await resultFuture;
        final resDiag = result.diagnostic?.trim();
        if (resDiag != null && resDiag.isNotEmpty) {
          _providerDiagnostics[providerCode] = resDiag;
        }
        if (!result.success || result.videoLinks?.isEmpty != false) {
          // Failed futures are not cached, allowing a later explicit retry.
          _providerResults.remove(providerCode);
          _providerDiagMeta[providerCode] = ProviderDiagMeta(
            status: 'load_fail',
            stage: 'load',
            elapsedMs: analyticsStopwatch.elapsedMilliseconds,
          );
          throw _ProviderLoadFailure(
            message: result.errorMessage ?? tr('movie_vid_404'),
            diagnostic: resDiag != null && resDiag.isNotEmpty ? resDiag : null,
          );
        }

        final subtitles = <BetterPlayerSubtitlesSource>[
          for (final subtitle in result.subtitleLinks ?? const [])
            BetterPlayerSubtitlesSource(
              type: BetterPlayerSubtitlesSourceType.network,
              urls: [subtitle.url ?? ''],
              name: subtitle.language ?? tr('not_available'),
              selectedByDefault: subtitleMatchesPreferredLanguage(
                subtitle.language,
                widget.settings.defaultSubtitleLanguage,
              ),
              headers: subtitle.headers,
            ),
        ];
        source = ProviderVideoSource(
          providerCode: providerCode,
          providerName: provider.displayName,
          videoSources: VideoUtils.reverseVideoQualityMap(
            VideoUtils.convertVideoLinksToMap(result.videoLinks!),
          ),
          videoFormats: VideoUtils.reverseVideoQualityMap(
            VideoUtils.convertVideoFormatsToMap(result.videoLinks!),
          ),
          videoHeaders: VideoUtils.reverseVideoQualityMap(
            VideoUtils.convertVideoHeadersToMap(result.videoLinks!),
          ),
          videoSizeTokens: VideoUtils.reverseVideoQualityMap(
            VideoUtils.convertVideoSizeTokensToMap(result.videoLinks!),
          ),
          subtitles: subtitles,
          rawVideoLinks: result.videoLinks!,
          diagnostic: resDiag != null && resDiag.isNotEmpty ? resDiag : null,
        );
        _loadedProviders[providerCode] = source;
        _rawVideoLinksByProvider[providerCode] = List.of(result.videoLinks!);
      } else if (source.diagnostic != null &&
          source.diagnostic!.trim().isNotEmpty) {
        _providerDiagnostics[providerCode] = source.diagnostic!.trim();
      }

      if (!mounted) return false;
      currentStage = 'setupDataSource';
      _activeLanguage = reload ? previousLanguage : null;
      final nextSource = source;
      final proxiedNext = await _proxyAoneroomSourcesIfNeeded(
        providerCode: providerCode,
        sources: nextSource.videoSources,
        headers: nextSource.videoHeaders,
      );
      replacementStarted = true;
      _preRollActive = false;
      try {
        await _setupDataSourceWithLadder(
          providerCode: providerCode,
          sources: proxiedNext.sources,
          originalSources: nextSource.videoSources,
          subtitles: nextSource.subtitles,
          videoFormats: nextSource.videoFormats,
          videoHeaders: proxiedNext.headers,
          initialPosition: position,
        );
      } catch (setupError) {
        final diag = _describePlaybackSetupError(
          setupError,
          sources: proxiedNext.sources,
          originalSources: nextSource.videoSources,
          headers: nextSource.videoHeaders,
        );
        _appendProviderDiagNote(providerCode, diag);
        rethrow;
      }
      currentStage = 'done';
      _applyPreferredAdaptiveQuality();
      unawaited(_applySavedPlaybackPreferences());
      if (!wasPlaying) await _betterPlayerController.pause();
      unawaited(_loadIntroDbTimings());

      if (!mounted) return false;
      setState(() {
        _currentProviderCode = providerCode;
        _activeSources = Map.of(nextSource.videoSources);
        _providerDiagMeta[providerCode] = ProviderDiagMeta(
          status: 'ok',
          stage: reload ? 'refresh' : 'switch',
          elapsedMs: analyticsStopwatch.elapsedMilliseconds,
        );
        _syncQuickActions();
        _activeSubtitles = List.of(nextSource.subtitles);
        _activeVideoFormats = Map.of(nextSource.videoFormats);
        _activeVideoHeaders = Map.of(nextSource.videoHeaders);
        _activeVideoSizeTokens = Map.of(nextSource.videoSizeTokens);
        final switchedDuration = _betterPlayerController
            .videoPlayerController?.value.duration?.inSeconds;
        if (switchedDuration != null) duration = switchedDuration;
      });
      if (!reload) {
        _analyticsProviderSwitchCount++;
        settings.analytics.trackStreamServerChanged(
          mediaType: _analyticsMediaType,
          serverName: nextSource.providerName,
          contentId: _analyticsContentId,
          contentTitle: _analyticsContentTitle,
        );
        // Remember a manually chosen provider per series, so the next
        // episode starts here instead of restarting from the top of the
        // provider order.
        final tvId = widget.tvMetadata?.tvId;
        if (widget.mediaType == MediaType.tvShow && tvId != null) {
          unawaited(settings.setLastTvProvider(tvId, providerCode));
        }
        // Same for movies: reopening the movie starts on the provider the
        // user picked, instead of restarting from the top of the order.
        final movieId = widget.movieMetadata?.movieId;
        if (widget.mediaType == MediaType.movie && movieId != null) {
          unawaited(settings.setLastMovieProvider(movieId, providerCode));
        }
      }
      settings.analytics.trackProviderAttempt(
        mediaType: _analyticsMediaType,
        contentId: _analyticsContentId,
        contentTitle: _analyticsContentTitle,
        provider: nextSource.providerName,
        purpose: analyticsPurpose,
        success: true,
        durationMs: analyticsStopwatch.elapsedMilliseconds,
        sourceCount: nextSource.videoSources.length,
        subtitleCount: nextSource.subtitles.length,
      );
      _trackPlaybackEvent(
        '${analyticsPurpose}_succeeded',
        value: nextSource.providerName,
      );
      switched = true;
    } catch (error) {
      final errClass = error is _ProviderLoadFailure
          ? 'ProviderLoadFailure'
          : ProviderDiag.classifyError(error);
      final gate = ProviderDiag.showBetaProviderDiagnostics;
      final existingDiag = _providerDiagnostics[providerCode]?.trim();
      final hasDiag = existingDiag != null && existingDiag.isNotEmpty;
      ProviderDiag.log(
        provider: providerCode,
        step: 'switch_catch',
        errorClass: errClass,
        elapsedMs: analyticsStopwatch.elapsedMilliseconds,
        detail: 'stage=$currentStage hasDiag=$hasDiag gate=$gate',
      );
      settings.analytics.trackProviderAttempt(
        mediaType: _analyticsMediaType,
        contentId: _analyticsContentId,
        contentTitle: _analyticsContentTitle,
        provider: providerName,
        purpose: analyticsPurpose,
        success: false,
        durationMs: analyticsStopwatch.elapsedMilliseconds,
        sourceCount: 0,
        subtitleCount: 0,
        error: error.toString(),
      );
      _trackPlaybackEvent(
        '${analyticsPurpose}_failed',
        value: providerName,
        error: error.toString(),
      );
      debugPrint(
        '[Player] Provider ${reload ? 'refresh' : 'switch'} failed for '
        '$providerCode: $error',
      );
      if (!mounted) return false;
      _activeLanguage = previousLanguage;
      // A refresh has nothing to restore: the previous source is the one
      // that failed.
      if (!reload && replacementStarted && previousDataSource != null) {
        try {
          await _betterPlayerController.setupDataSource(
            previousDataSource,
            initialPosition: position,
          );
          if (!wasPlaying) await _betterPlayerController.pause();
        } catch (restoreError) {
          debugPrint('Unable to restore provider after switch: $restoreError');
        }
      } else if (!reload && wasPlaying) {
        try {
          await _betterPlayerController.play();
        } catch (playError) {
          debugPrint(
              'Unable to resume playback after provider failure: $playError');
        }
      }
      if (error is _ProviderLoadFailure &&
          error.diagnostic != null &&
          error.diagnostic!.isNotEmpty) {
        _providerDiagnostics[providerCode] = error.diagnostic!;
      } else if (hasDiag) {
        _providerDiagnostics[providerCode] =
            '$existingDiag | stage=$currentStage exception=$errClass';
      } else {
        _providerDiagnostics[providerCode] =
            'stage=$currentStage exception=$errClass hasDiag=false gate=$gate';
      }
      _providerDiagMeta[providerCode] = ProviderDiagMeta(
        status: currentStage == 'setupDataSource' ? 'setup_fail' : 'catch',
        stage: currentStage,
        elapsedMs: analyticsStopwatch.elapsedMilliseconds,
        exceptionClass: errClass,
      );
      final storedDiag = _providerDiagnostics[providerCode];
      final betaDiag = gate ? storedDiag : null;
      setState(
        () => _providerErrors[providerCode] =
            betaDiag ?? tr('switch_provider_error'),
      );
      if (!reload && mounted && betaDiag != null && betaDiag.isNotEmpty) {
        unawaited(
          ReportErrorWidget.show(
            context,
            title: '$providerCode unavailable',
            error: tr('switch_provider_error'),
            diagnostic: _copyPayloadForProvider(providerCode),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSwitchingProvider = false;
          _loadingProviders.remove(providerCode);
        });
        if (switched) {
          closeMenu();
        } else {
          // A failed refresh ends on the error view, which takes the focus.
          if (widget.useTvControls && !reload) {
            // A failed switch must return focus to the TV controls; otherwise
            // the remote appears frozen after the error sheet closes.
            _tvControlsController.show(restorePreviousFocus: true);
          }
          refreshMenu();
        }
      }
    }
    return switched;
  }

  @override
  Widget build(BuildContext context) {
    _handleScreenOrientation(context);
    if (_isPortraitInlineLayout(context)) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _exitPlayer();
        },
        // The page around the video follows the app's mode; the video
        // itself stays black.
        child: PlayerTheme(
          child: Builder(
            builder: (context) => Scaffold(
              backgroundColor: BetterPlayerPanelColors.of(context).page,
              body: _buildPortraitInlineLayout(context),
            ),
          ),
        ),
      );
    }
    // Beta93 item 6: tablet landscape shows the episodes / More like this
    // beside the video instead of going straight to full screen.
    if (useTabletLandscapeWatchLayout(
      context,
      useTvControls: widget.useTvControls,
      isFullScreen: _betterPlayerController.isFullScreen,
    )) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _exitPlayer();
        },
        child: PlayerTheme(
          child: Builder(
            builder: (context) => Scaffold(
              backgroundColor: BetterPlayerPanelColors.of(context).page,
              body: _buildTabletLandscapeLayout(context),
            ),
          ),
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (widget.useTvControls && _handleTvOverlayBack()) return;
          if (widget.useTvControls && _tvControlsController.handleBack()) {
            return;
          }
          _exitPlayer();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: SizedBox(
                child: BetterPlayer(
                  controller: _betterPlayerController,
                  key: _betterPlayerKey,
                ),
              ),
            ),
            if (_tvMenu case final menu?)
              Positioned.fill(
                child: BetterPlayerTvMenu(
                  title: menu.title,
                  strings: playerControlsStrings(),
                  items: menu.items,
                  onClose: _closeTvMenu,
                  accentColor: widget.colors.first,
                ),
              ),
            if (_tvSubtitleTimingOpen)
              Positioned.fill(
                child: TvSubtitleTimingPanel(
                  controller: _betterPlayerController,
                  onClose: _closeTvSubtitleTiming,
                  accentColor: widget.colors.first,
                ),
              ),
            if (_tvNextEpisode case final nextEpisode?)
              Positioned.fill(
                child: _TvNextEpisodeOverlay(
                  episode: nextEpisode,
                  countdown: _tvNextEpisodeCountdown,
                  countdownTotal: _tvNextEpisodeCountdownTotal,
                  cancelLabel: _tvNextEpisodeAtCredits
                      ? tr('watch_credits')
                      : tr('cancel'),
                  onCancel: _dismissTvNextEpisodePrompt,
                  busy: _startingContent,
                  onPlay: () => _playTvEpisode(nextEpisode),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _handleScreenOrientation(BuildContext context) {
    final orientation = MediaQuery.of(context).orientation;
    final changed = _lastScreenOrientation != orientation;
    _lastScreenOrientation = orientation;

    if (orientation == Orientation.portrait) {
      _landscapeFullscreenRequestPending = false;
      return;
    }
    if (!changed ||
        widget.useTvControls ||
        // Beta93 item 6: a tablet never goes full screen on rotation — the
        // landscape watch page is the two-pane layout instead.
        AppBreakpoints.isTablet(context) ||
        _betterPlayerController.isFullScreen ||
        _landscapeFullscreenRequestPending) {
      return;
    }

    _landscapeFullscreenRequestPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _landscapeFullscreenRequestPending = false;
      if (MediaQuery.of(context).orientation == Orientation.landscape &&
          !_betterPlayerController.isFullScreen) {
        _betterPlayerController.enterFullScreen();
      }
    });
  }

  bool _isPortraitInlineLayout(BuildContext context) {
    return !widget.useTvControls &&
        MediaQuery.orientationOf(context) == Orientation.portrait &&
        !_betterPlayerController.isFullScreen;
  }

  Widget _buildPortraitInlineLayout(BuildContext context) {
    return PlayerWatchLayout(
      video: BetterPlayer(
        controller: _betterPlayerController,
        key: _betterPlayerKey,
      ),
      slivers: widget.mediaType == MediaType.tvShow
          ? _seriesWatchSlivers()
          : _movieWatchSlivers(),
    );
  }

  Widget _buildTabletLandscapeLayout(BuildContext context) {
    return PlayerWatchLandscapeLayout(
      video: BetterPlayer(
        controller: _betterPlayerController,
        key: _betterPlayerKey,
      ),
      slivers: widget.mediaType == MediaType.tvShow
          ? _seriesWatchSlivers()
          : _movieWatchSlivers(),
    );
  }

  /// The watch page's actions, the ones the controls also offer, so they
  /// can be found without bringing the controls up.
  List<WatchAction> get _watchActions {
    final providers = widget.availableProviders ?? const <VideoProvider>[];
    String? providerName;
    for (final provider in providers) {
      if (provider.codeName == _currentProviderCode) {
        providerName = provider.displayName;
      }
    }
    return <WatchAction>[
      if (providers.isNotEmpty)
        WatchAction(
          icon: PhosphorIcons.hardDrives(),
          label: providerName ?? tr('switch_provider'),
          busy: _isSwitchingProvider,
          onTap: _showProviderSwitcher,
        ),
      WatchAction(
        icon: PhosphorIcons.closedCaptioning(),
        label: tr('player_subtitles'),
        onTap: _showSubtitleSwitcher,
      ),
      WatchAction(
        icon: PhosphorIcons.downloadSimple(),
        label: tr('download_action'),
        onTap: () => unawaited(_downloadFromCurrentProvider()),
      ),
      WatchAction(
        icon: PhosphorIcons.arrowSquareOut(),
        label: tr('open_external'),
        onTap: _showExternalPlayerSheet,
      ),
    ];
  }

  List<Widget> _movieWatchSlivers() {
    final metadata = widget.movieMetadata;
    final recommendations =
        metadata?.recommendations ?? const <MovieRecommendation>[];
    final meta = <String>[
      if (metadata?.releaseYear != null) '${metadata!.releaseYear}',
      ...?metadata?.genres.take(3),
    ].join(' · ');
    return <Widget>[
      SliverToBoxAdapter(
        child: WatchHeader(
          title: metadata?.movieName ?? '',
          meta: meta,
          washImageUrl: tmdbImage(
            metadata?.backdropPath ?? metadata?.posterPath,
            'w300',
          ),
          actions: _watchActions,
        ),
      ),
      if (recommendations.isNotEmpty) ...<Widget>[
        SliverToBoxAdapter(
          child: WatchSectionHeader(title: tr('more_like_this')),
        ),
        WatchPosterGrid(
          itemCount: recommendations.length,
          itemBuilder: (context, index) {
            final movie = recommendations[index];
            final facts = _movieFacts(movie);
            return WatchPosterTile(
              title: movie.title,
              posterUrl: tmdbImage(movie.posterPath, 'w342'),
              semanticLabel:
                  facts.isEmpty ? movie.title : '${movie.title}, $facts',
              onTap: () => unawaited(_previewRecommendation(movie)),
            );
          },
        ),
      ],
    ];
  }

  /// A recommendation's backdrop and synopsis first, then Play: a poster
  /// alone is too little to leave this movie for.
  Future<void> _previewRecommendation(MovieRecommendation movie) async {
    final play = await showWatchPreview(
      context,
      title: movie.title,
      meta: _movieFacts(movie),
      overview: movie.overview,
      backdropUrl: tmdbImage(movie.backdropPath ?? movie.posterPath, 'w780'),
    );
    if (play == true && mounted) await _playTvMovie(movie);
  }

  List<Widget> _seriesWatchSlivers() {
    final metadata = widget.tvMetadata;
    // The season on screen, which the season button can change, and the one
    // playing, which Up Next follows whatever is being browsed.
    final episodes = metadata?.seasonEpisodes ?? _contentMenuEpisodes;
    final playingSeason =
        _contentMenuEpisodes.isNotEmpty ? _contentMenuEpisodes : episodes;
    bool isPlaying(EpisodeMetadata episode) =>
        episode.episodeNumber == metadata?.episodeNumber &&
        episode.seasonNumber == metadata?.seasonNumber;
    final playingIndex = playingSeason.indexWhere(isPlaying);
    final playing = playingIndex < 0 ? null : playingSeason[playingIndex];
    final candidate =
        playingIndex < 0 || playingIndex + 1 >= playingSeason.length
            ? null
            : playingSeason[playingIndex + 1];
    final upNext =
        candidate == null || _hasNotAired(candidate) ? null : candidate;

    final seasons = metadata?.allSeasons;
    final browsedSeason = _portraitBrowsedSeasonNumber ??
        episodes.firstOrNull?.seasonNumber ??
        metadata?.seasonNumber;
    String? seasonName;
    for (final season in seasons ?? const <SeasonMetadata>[]) {
      if (season.seasonNumber == browsedSeason) seasonName = season.seasonName;
    }
    final seasonLabel = seasonName ??
        tr('season_number', namedArgs: {'number': '${browsedSeason ?? 1}'});
    final canBrowseSeasons =
        metadata?.tvId != null && (seasons == null || seasons.length > 1);

    final airYear = DateTime.tryParse(
      metadata?.airDate ?? playing?.airDate ?? '',
    )?.year;
    final meta = <String>[
      if (playing?.runtime != null) '${playing!.runtime}m',
      if (airYear != null) '$airYear',
      ...?metadata?.genres.take(2),
    ].join(' · ');

    return <Widget>[
      SliverToBoxAdapter(
        child: WatchHeader(
          kicker: WatchKicker(
            'S${metadata?.seasonNumber ?? '-'} · E${metadata?.episodeNumber ?? '-'}',
          ),
          title: metadata?.seriesName ?? '',
          subtitle: metadata?.episodeName ?? playing?.episodeName,
          meta: meta,
          synopsis: playing?.overview,
          washImageUrl: tmdbImage(
            metadata?.posterPath ?? metadata?.backdropPath,
            'w300',
          ),
          actions: _watchActions,
        ),
      ),
      if (upNext != null)
        SliverToBoxAdapter(
          child: WatchUpNextCard(
            title: 'E${upNext.episodeNumber} · ${upNext.episodeName}',
            meta: upNext.runtime == null ? null : '${upNext.runtime}m',
            imageUrl: tmdbImage(upNext.stillPath, 'w300'),
            onPlay: () => _playUpNext(upNext),
          ),
        ),
      if (episodes.isNotEmpty) ...<Widget>[
        SliverToBoxAdapter(
          child: WatchSectionHeader(
            title: tr('episodes'),
            trailing: canBrowseSeasons
                ? WatchSeasonButton(
                    label: seasonLabel,
                    loading: _portraitSeasonLoading,
                    onTap: _showPortraitSeasonPicker,
                  )
                : WatchCount(seasonLabel),
          ),
        ),
        SliverList.builder(
          itemCount: episodes.length,
          itemBuilder: (context, index) {
            final episode = episodes[index];
            final current = isPlaying(episode);
            final unaired = _hasNotAired(episode);
            return WatchEpisodeTile(
              key: ValueKey<String>(
                '${episode.seasonNumber}-${episode.episodeNumber}',
              ),
              number: episode.episodeNumber,
              title: episode.episodeName,
              meta: _episodeFacts(episode, unaired: unaired),
              synopsis: episode.overview,
              stillUrl: tmdbImage(episode.stillPath, 'w300'),
              current: current,
              upNext: upNext != null &&
                  episode.seasonNumber == upNext.seasonNumber &&
                  episode.episodeNumber == upNext.episodeNumber,
              unaired: unaired,
              progress:
                  current ? WatchLiveProgress(read: _contentProgress) : null,
              onTap: () => _playTvEpisode(episode),
            );
          },
        ),
      ],
    ];
  }

  /// Up Next follows the season playing. If another season is on screen,
  /// the next player gets the playing season's list back, so its own Up
  /// Next and next-episode prompt follow on from here.
  Future<void> _playUpNext(EpisodeMetadata episode) async {
    final metadata = widget.tvMetadata;
    if (metadata != null && _contentMenuEpisodes.isNotEmpty) {
      metadata.seasonEpisodes = List<EpisodeMetadata>.of(_contentMenuEpisodes);
    }
    await _playTvEpisode(episode);
  }

  /// How far into the content playback is, or null during a pre-roll, whose
  /// position isn't the content's.
  double? _contentProgress() {
    if (!mounted || _preRollActive || _awaitingContentAfterPreRoll) {
      return null;
    }
    final value = _betterPlayerController.videoPlayerController?.value;
    final duration = value?.duration;
    if (value == null || duration == null || duration.inMilliseconds <= 0) {
      return null;
    }
    return value.position.inMilliseconds / duration.inMilliseconds;
  }

  Future<void> _showPortraitSeasonPicker() async {
    final metadata = widget.tvMetadata;
    if (!mounted || metadata == null) {
      return;
    }

    if (metadata.allSeasons?.isNotEmpty != true && metadata.tvId != null) {
      setState(() => _portraitSeasonLoading = true);
      try {
        final details = await fetchTVDetails(
          Endpoints.tvDetailsUrl(metadata.tvId!, settings.appLanguage),
          settings.enableProxy,
          _appDependencies.tmdbProxy,
        );
        final loadedSeasons = details.seasons;
        if (loadedSeasons != null && loadedSeasons.isNotEmpty) {
          metadata.allSeasons = loadedSeasons
              .map(SeasonMetadata.fromSeason)
              .where((season) => season.seasonNumber >= 0)
              .toList(growable: false);
        }
      } catch (error) {
        debugPrint(
            '[PlayerContentMenu] portrait season metadata failed: $error');
      } finally {
        if (mounted) setState(() => _portraitSeasonLoading = false);
      }
    }

    final seasons = metadata.allSeasons;
    if (!mounted || seasons == null || seasons.length < 2) return;

    final selectedSeason = await showPlayerSheet<int>(
      context: context,
      builder: (sheetContext) {
        final browsedSeason = _portraitBrowsedSeasonNumber ??
            metadata.seasonEpisodes?.firstOrNull?.seasonNumber ??
            metadata.seasonNumber;
        // As tall as the seasons need, up to most of the screen.
        final size = (.2 + seasons.length * .14).clamp(.35, .9);
        return DraggableScrollableSheet(
          initialChildSize: size,
          minChildSize: .3,
          maxChildSize: .9,
          expand: false,
          builder: (context, scrollController) => PlayerSheetScaffold(
            title: tr('select_season'),
            subtitle: tr(
              'seasons_count',
              namedArgs: {'count': '${seasons.length}'},
            ),
            actions: [
              PlayerSheetAction(
                icon: PhosphorIcons.x(),
                tooltip: tr('close'),
                onPressed: () => Navigator.pop(sheetContext),
              ),
            ],
            child: ListView.separated(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              itemCount: seasons.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final season = seasons[index];
                final selected = season.seasonNumber == browsedSeason;
                return PlayerChoiceCard(
                  title: season.seasonName,
                  subtitle: tr(
                    'episodes_count',
                    namedArgs: {'count': '${season.episodeCount}'},
                  ),
                  description: season.overview,
                  selected: selected,
                  thumbnail: PlayerThumbnail(
                    width: 58,
                    height: 78,
                    child: season.posterPath == null
                        ? Icon(PhosphorIcons.television())
                        : CachedNetworkImage(
                            cacheManager: cacheProp(),
                            imageUrl:
                                'https://jiofix.aadilsamjeed.workers.dev/im/w185${season.posterPath}',
                            fit: BoxFit.cover,
                            placeholder: (_, __) =>
                                const AppCachedImagePlaceholder(),
                            errorWidget: (_, __, ___) =>
                                Icon(PhosphorIcons.television()),
                          ),
                  ),
                  onTap: () => Navigator.pop(sheetContext, season.seasonNumber),
                );
              },
            ),
          ),
        );
      },
    );
    if (!mounted || selectedSeason == null) return;

    final currentBrowsedSeason = _portraitBrowsedSeasonNumber ??
        metadata.seasonEpisodes?.firstOrNull?.seasonNumber ??
        metadata.seasonNumber;
    if (selectedSeason == currentBrowsedSeason) return;

    setState(() => _portraitSeasonLoading = true);
    var loaded = false;
    try {
      loaded = await _episodeSelection.fetchEpisodesForSeason(
        context,
        selectedSeason,
        metadata,
        widget.colors,
      );
    } catch (error) {
      debugPrint('[PlayerContentMenu] portrait season switch failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _portraitSeasonLoading = false;
          if (loaded) _portraitBrowsedSeasonNumber = selectedSeason;
        });
      }
    }
  }

  bool _hasNotAired(EpisodeMetadata episode) {
    final airDate = DateTime.tryParse(episode.airDate ?? '');
    return airDate != null && airDate.isAfter(DateTime.now());
  }

  String? _episodeFacts(EpisodeMetadata episode, {required bool unaired}) {
    final airDate = DateTime.tryParse(episode.airDate ?? '');
    final locale = Localizations.localeOf(context).toString();
    String? date;
    if (airDate != null) {
      try {
        date = DateFormat.yMMMd(locale).format(airDate);
      } catch (_) {
        // A locale without date symbols loaded.
        date = DateFormat.yMMMd().format(airDate);
      }
    }
    if (unaired) {
      return date == null ? null : tr('coming_date', namedArgs: {'date': date});
    }
    final details = <String>[
      if (episode.runtime != null) '${episode.runtime}m',
      if (date != null) date,
    ];
    return details.isEmpty ? null : details.join(' · ');
  }

  String _movieFacts(MovieRecommendation movie) {
    final details = <String>[];
    if (movie.releaseDate?.isNotEmpty == true) {
      details.add(movie.releaseDate!.split('-').first);
    }
    if (movie.voteAverage != null && movie.voteAverage! > 0) {
      details.add('★ ${movie.voteAverage!.toStringAsFixed(1)}');
    }
    return details.join(' · ');
  }

  /// The Next episode control. Fullscreen playback is its own route, so it
  /// is left first, the way the next-episode card does it.
  Future<void> _playNextEpisodeFromControls() async {
    final next = _nextTvEpisode;
    if (next == null || !mounted) return;
    if (!_betterPlayerController.isFullScreen) {
      await _playTvEpisode(next);
      return;
    }
    await _startContent(() async {
      _handleContentSwitch();
      if (!mounted) return;
      _hideContentSwitchLoading();
      _hideNextEpisodeOverlay();
      final navigator = Navigator.of(context);
      _closePlayer();
      await navigator.pushReplacement(
        MaterialPageRoute<void>(
          builder: (context) => AdsterraPlaybackGate.buildLoader(context,
              television: widget.useTvControls,
              builder: (context) => TVVideoLoader(
                    download: false,
                    metadata: _metadataForTvEpisode(next),
                    adStage: PlaybackAdStage.episodeSwitch,
                  )),
        ),
      );
    });
  }

  StreamFeedbackContext get _streamFeedbackContext {
    final value = _betterPlayerController.videoPlayerController?.value;
    return StreamFeedbackContext(
      mediaType: _analyticsMediaType,
      surface: widget.useTvControls ? 'tv' : 'mobile',
      tmdbId: widget.mediaType == MediaType.movie
          ? widget.movieMetadata?.movieId
          : widget.tvMetadata?.tvId,
      seasonNumber: widget.tvMetadata?.seasonNumber,
      episodeNumber: widget.tvMetadata?.episodeNumber,
      provider: _currentProviderCode ?? 'unknown',
      initialProvider: widget.currentProviderCode ?? 'unknown',
      sourceSwitches: _feedbackSourceSwitches,
      videoHeight: value?.size?.height.round(),
      connectionType: _feedbackConnection.type,
      networkChanges: _feedbackConnection.changes,
    );
  }

  void _sendAutomaticStreamReport() {
    if (!_automaticStreamReport.shouldReport ||
        !_betterPlayerControllerInitialized) {
      return;
    }
    unawaited(_automaticStreamReport.send(
      measurement: _feedbackSession.freeze(),
      context: _streamFeedbackContext,
      endReason: _automaticReportEndReason,
      fallbackNetworkBytes: _betterPlayerController.networkBytesTransferred,
      flushNetworkUsage: _flushNetworkUsage,
    ));
  }

  void _exitPlayer() {
    if (_exitingPlayer) return;
    _exitingPlayer = true;
    // Start saving while the context and video position are still available.
    // The save captures them synchronously and can finish after this route pops.
    if (_isVideoInitializedSafely()) {
      _saveRecentProgress();
    }
    final measurement = _feedbackSession.freeze();
    final reportContext = _streamFeedbackContext;
    final metadata = reportContext.parameters;
    // The platform flush is requested before dispose; it never holds Back.
    final networkBytes = _flushNetworkUsage();
    unawaited(_automaticStreamReport.send(
      measurement: measurement,
      context: reportContext,
      endReason: 'user_exit',
      fallbackNetworkBytes: _betterPlayerController.networkBytesTransferred,
      flushNetworkUsage: () => networkBytes,
    ));
    final parameters = networkBytes.then((bytes) => <String, Object>{
          ...metadata,
          ...measurement.parameters(totalBytes: bytes),
        });
    final watched = Duration(milliseconds: _wellnessTracker.watchedMs());
    scheduleStreamFeedbackAfterExit(
      context,
      measurement: measurement,
      parameters: parameters,
      onReturned: widget.onTvPlayerExit,
      beforePrompt: widget.useTvControls
          ? null
          : (context) => AdsterraPlaybackAdsService.instance
              .playerExit(context, watched: watched),
    );
    Navigator.pop(context);
  }

  void _showExternalPlayerSheet() {
    showPlayerSheet<void>(
      context: context,
      builder: (context) => AppResponsiveContent(
        maxWidth: 680,
        padding: EdgeInsets.zero,
        child: ExternalPlay(
          videoSources: _activeSources,
          subtitleSources: _activeSubtitles,
          videoHeaders: _activeVideoHeaders,
          title: widget.mediaType == MediaType.movie
              ? widget.movieMetadata?.movieName
              : widget.tvMetadata?.seriesName,
        ),
      ),
    );
  }

  Future<void> _downloadFromCurrentProvider() async {
    if (_activeSources.isEmpty) return;
    if (!mounted || _activeSources.isEmpty) return;
    final providerName = _currentProviderName();
    final isYoutube =
        _currentProviderCode == VideoProvider.directYoutube.codeName;
    final rawSources = Map<String, String>.of(_activeSources);
    final rawFormats = _activeVideoFormats == null
        ? <String, BetterPlayerVideoFormat?>{}
        : Map<String, BetterPlayerVideoFormat?>.of(_activeVideoFormats!);
    final rawHeaders = Map<String, Map<String, String>>.of(_activeVideoHeaders);
    final rawTokens = Map<String, String>.of(_activeVideoSizeTokens);
    final filteredDownload = isYoutube
        ? YouTube.downloadableSources<BetterPlayerVideoFormat>(
            sources: rawSources,
            videoFormats: rawFormats,
            videoHeaders: rawHeaders,
            videoSizeTokens: rawTokens,
          )
        : (
            sources: rawSources,
            videoFormats: rawFormats,
            videoHeaders: rawHeaders,
            videoSizeTokens: rawTokens,
          );
    final sources = filteredDownload.sources;
    if (sources.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(YouTube.downloadUnavailableMessage),
        ),
      );
      return;
    }
    final formats = filteredDownload.videoFormats;
    final headers = filteredDownload.videoHeaders;
    final estimatedSizes = ValueNotifier<Map<String, int?>>({
      for (final entry in filteredDownload.videoSizeTokens.entries)
        if (_streamSizeCacheByToken.containsKey(entry.value))
          entry.key: _streamSizeCacheByToken[entry.value],
    });
    var sizePickerOpen = true;
    unawaited(StreamSizeEstimator.load(
      scraperApiUrl: _resolveScraperApiUrl(),
      tokens: filteredDownload.videoSizeTokens,
      cacheByToken: _streamSizeCacheByToken,
      onEstimate: (token, bytes) {
        if (!sizePickerOpen) return;
        final next = Map<String, int?>.of(estimatedSizes.value);
        for (final entry in filteredDownload.videoSizeTokens.entries) {
          if (entry.value == token) next[entry.key] = bytes;
        }
        estimatedSizes.value = next;
      },
    ));
    final resolution = await DownloadSelectionSheets.showResolution(
      context,
      inPlayer: true,
      resolutions: sources.keys.toList(),
      providerName: providerName,
      estimatedSizesListenable: estimatedSizes,
    );
    sizePickerOpen = false;
    estimatedSizes.dispose();
    if (!mounted || resolution == null) return;

    var url = sources[resolution];
    if (url == null) return;
    var declaredFormat = formats[resolution];
    var downloadHeaders = headers[resolution] ??
        VideoUtils.inferVideoHeaders(url) ??
        const <String, String>{};
    var format = VideoUtils.inferDownloadFormat(
      declaredFormat: declaredFormat,
      url: url,
    );

    Future<bool> refreshYoutubeSelection() async {
      final refreshed = await YouTube.refreshLinksForSources(
        [url!],
        preserveLanguageLabels: YouTube.languageOfSourceKey(resolution) != null,
      );
      if (refreshed == null ||
          !refreshed.success ||
          refreshed.videoLinks?.isNotEmpty != true) {
        return false;
      }
      final links = refreshed.videoLinks!;
      final targetHeight = _downloadResolutionHeight(resolution);
      RegularVideoLinks? match;
      for (final link in links) {
        if (link.quality == resolution) {
          match = link;
          break;
        }
      }
      if (match == null && targetHeight != null) {
        for (final link in links) {
          if (_downloadResolutionHeight(link.quality ?? '') == targetHeight) {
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
          match.headers ?? VideoUtils.inferVideoHeaders(url!) ?? const {};
      format = VideoUtils.inferDownloadFormat(
        declaredFormat: declaredFormat,
        url: url!,
      );
      return true;
    }

    final movie = widget.movieMetadata;
    final episode = widget.tvMetadata;
    final isMovie = widget.mediaType == MediaType.movie;
    final season = episode?.seasonNumber ?? 0;
    final episodeNumber = episode?.episodeNumber ?? 0;
    final posterPath = isMovie ? movie?.posterPath : episode?.posterPath;
    final subtitleTrack = _originalSubtitleTrack();

    try {
      // Never reuse stale playback URLs for Travancore downloads.
      if (isYoutube) {
        await refreshYoutubeSelection();
        if (!mounted) return;
      }
      Future<bool> runEnqueue() async {
        // Progressive files have their audio muxed in: no manifest to inspect
        // and no track to choose, so skip the sheet and keep the default.
        final audioSelection = format == 'progressive'
            ? const DownloadAudioSelection(null)
            : await DownloadSelectionSheets.chooseAudio(
                context,
                tracks: OfflineDownloadService.instance.getAudioTracks(
                  url: url!,
                  format: format,
                  headers: downloadHeaders,
                  maxVideoHeight: _downloadResolutionHeight(resolution),
                ),
                inPlayer: true,
              );
        if (!mounted || audioSelection == null) return false;
        await context.read<OfflineDownloadProvider>().enqueue(
              buildPlayerDownloadRequest(
                url: url!,
                format: format,
                quality: resolution,
                isMovie: isMovie,
                movie: movie,
                episode: episode,
                season: season,
                episodeNumber: episodeNumber,
                posterPath: posterPath,
                maxVideoHeight: _downloadResolutionHeight(resolution),
                headers: downloadHeaders,
                audioTrack: audioSelection.track,
                subtitleTrackUrl: subtitleTrack?.urls!.first,
                subtitleTrackName: subtitleTrack?.name,
                subtitleTrackHeaders: subtitleTrack?.headers ?? const {},
                providerName: providerName,
                muxedAudioLanguage: () {
                  final raw = _rawVideoLinksByProvider[_currentProviderCode];
                  if (raw != null && raw.isNotEmpty) {
                    final exact = raw.where((l) {
                      final key = (l.server?.trim().isNotEmpty == true)
                          ? '${l.server!.trim()} • ${l.quality}'
                          : l.quality;
                      return key == resolution && l.url == url;
                    }).firstOrNull ??
                        raw.where((l) {
                          final key = (l.server?.trim().isNotEmpty == true)
                              ? '${l.server!.trim()} • ${l.quality}'
                              : l.quality;
                          return key == resolution;
                        }).firstOrNull;
                    if (exact != null) return exact.effectiveMuxedAudioSpec;
                  }
                  return _muxedAudioLanguageFor(
                    YouTube.languageOfSourceKey(resolution) ?? _currentLanguage,
                  );
                }(),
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
        action: 'enqueue_from_player',
        mediaType: _analyticsMediaType,
        outcome: 'success',
        provider: providerName,
        quality: resolution,
      );
      if (!mounted) return;
      final muxedLang = _muxedAudioLanguageFor(_currentLanguage);
      final langNote = muxedLang != null && _currentLanguage != null
          ? ' ($_currentLanguage audio)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('$resolution$langNote download added from $providerName'),
        ),
      );
    } catch (error) {
      settings.analytics.trackDownload(
        action: 'enqueue_from_player',
        mediaType: _analyticsMediaType,
        outcome: isAlreadyDownloaded(error) ? 'already_downloaded' : 'error',
        provider: providerName,
        quality: resolution,
        error: error.toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            offlineEnqueueErrorMessage(
              error,
              title:
                  isMovie ? movie?.movieName ?? 'This movie' : 'This episode',
            ),
          ),
        ),
      );
    }
  }

  String _providerDisplayName(String? code) {
    if (code == null || code.trim().isEmpty) return tr('tv_current_provider');
    final loadedName = _loadedProviders[code]?.providerName;
    if (loadedName?.isNotEmpty == true) return loadedName!;
    for (final provider
        in widget.availableProviders ?? const <VideoProvider>[]) {
      if (provider.codeName == code) return provider.displayName;
    }
    return code;
  }

  String _currentProviderName() => _providerDisplayName(_currentProviderCode);

  int? _downloadResolutionHeight(String resolution) {
    final match = RegExp(r'(\d{3,4})').firstMatch(resolution);
    return int.tryParse(match?.group(1) ?? '');
  }

  BetterPlayerSubtitlesSource? _originalSubtitleTrack() {
    BetterPlayerSubtitlesSource? fallback;
    for (final source in _activeSubtitles) {
      final urls = source.urls;
      if (source.type != BetterPlayerSubtitlesSourceType.network ||
          urls == null ||
          urls.isEmpty ||
          urls.first?.isNotEmpty != true) {
        continue;
      }
      if (source.selectedByDefault == true) return source;
      fallback ??= source;
    }
    return fallback;
  }

  void _showSubtitleSwitcher() {
    final subtitles = List<BetterPlayerSubtitlesSource>.of(
      _betterPlayerController.betterPlayerSubtitlesSourceList,
    );
    final offIndex = subtitles.indexWhere(
      (source) => source.type == BetterPlayerSubtitlesSourceType.none,
    );
    if (offIndex < 0) {
      subtitles.insert(
        0,
        BetterPlayerSubtitlesSource(
          type: BetterPlayerSubtitlesSourceType.none,
        ),
      );
    } else if (offIndex > 0) {
      subtitles.insert(0, subtitles.removeAt(offIndex));
    }

    final options = buildSubtitleOptions(subtitles);

    showPlayerSheet<void>(
      context: context,
      builder: (sheetContext) {
        void then(VoidCallback action) {
          Navigator.pop(sheetContext);
          action();
        }

        return _SubtitleSwitcherSheet(
          controller: _betterPlayerController,
          options: options,
          onClose: () => Navigator.pop(sheetContext),
          onTiming: () => then(_showSubtitleTimingAdjuster),
          onSearchOnline: () => then(() {
            _externalSubtitles.showExternalSubtitlesMenu(
              context: context,
              colors: widget.colors,
              scraperApiUrl: _resolveScraperApiUrl(),
              mediaType: widget.mediaType,
              movieMetadata: widget.movieMetadata,
              tvMetadata: widget.tvMetadata,
              betterPlayerController: _betterPlayerController,
            );
          }),
          onUpload: () => then(() {
            _localSubtitles.showLocalSubtitlesUpload(
              context: context,
              colors: widget.colors,
              betterPlayerController: _betterPlayerController,
            );
          }),
        );
      },
    );
  }

  /// Audio on its own button, split out of the combined panel: the viewer
  /// reaches soundtracks directly instead of through the subtitles control.
  /// The language versions of this film (Malayalam, Hindi, ...) found by the
  /// YouTube provider.
  List<String> get _languageVersions {
    final languages = <String>[];
    for (final key in _activeSources.keys) {
      final language = YouTube.languageOfSourceKey(key);
      if (language != null && !languages.contains(language)) {
        languages.add(language);
      }
    }
    return languages;
  }

  /// The language being played: the viewer's last pick, otherwise the
  /// primary language version (index 0, original language first).
  String? get _currentLanguage {
    final languages = _languageVersions;
    if (languages.isEmpty) return null;
    if (_activeLanguage != null && languages.contains(_activeLanguage)) {
      return _activeLanguage;
    }
    return languages.first;
  }

  /// Switches to another language version while keeping only that language's
  /// stream(s) in BetterPlayerDataSource so the Quality sheet stays pure
  /// resolutions (Auto / 1080p / 720p / ...) with no language names.
  void _selectLanguage(String language) {
    if (!_languageVersions.contains(language)) return;
    if (language == _currentLanguage) return;
    final previousLanguage = _currentLanguage;
    final previousMuxedLang = _muxedAudioLanguageFor(previousLanguage);
    final nextMuxedLang = _muxedAudioLanguageFor(language);
    final currentKey =
        _betterPlayerController.betterPlayerDataSource?.selectedResolution;
    final currentQualityLabel = currentKey != null
        ? YouTube.stripLanguageFromSourceKey(currentKey).toLowerCase()
        : null;
    final orderedTargetSources = orderLanguageSwitchSources(
      activeSources: _activeSources,
      targetLanguage: language,
      currentResolutionKey: currentKey,
    );
    if (orderedTargetSources.isEmpty) return;

    final pick = orderedTargetSources.entries.first;
    final currentUrl = _betterPlayerController.betterPlayerDataSource?.url;
    if (pick.value == currentUrl && nextMuxedLang == previousMuxedLang) {
      return;
    }

    final generation = ++_languageSwitchGeneration;
    final position =
        _betterPlayerController.videoPlayerController?.value.position ??
            Duration.zero;
    final wasPlaying =
        _betterPlayerController.videoPlayerController?.value.isPlaying ?? true;
    final previousDataSource = _betterPlayerController.betterPlayerDataSource;
    _activeLanguage = language;

    if (_hasMuxedAudioLanguageEntries &&
        _betterPlayerController.videoPlayerController != null) {
      final previousUrl = currentUrl;
      _betterPlayerController.lastPidMapMode = null;
      debugPrint(
        'Hampi: switch start from=$previousLanguage ($previousMuxedLang) '
        'to=$language ($nextMuxedLang) key=${pick.key}',
      );
      unawaited(() async {
        final proxiedPick = await _proxyAoneroomSourcesIfNeeded(
          providerCode: _currentProviderCode,
          sources: <String, String>{pick.key: pick.value},
          headers: _activeVideoHeaders,
        );
        if (!mounted || generation != _languageSwitchGeneration) return;
        final resolvedPickUrl = proxiedPick.sources[pick.key] ?? pick.value;
        final isProxied = AoneroomPlaybackProxy.instance.isProxyUrl(resolvedPickUrl);
        try {
          await _betterPlayerController
              .setResolution(
                resolvedPickUrl,
                name: pick.key,
                muxedAudioLanguage: nextMuxedLang,
                clearMuxedAudioLanguage: nextMuxedLang == null,
              )
              .timeout(const Duration(seconds: 15));
          if (!mounted || generation != _languageSwitchGeneration) return;
          debugPrint('Hampi: switch ready lang=$language muxed=$nextMuxedLang');
          if (currentQualityLabel == null) _applyPreferredAdaptiveQuality();
          if (!wasPlaying) await _betterPlayerController.pause();
          final pidMap = _betterPlayerController.lastPidMapMode ?? 'pending';
          _appendProviderDiagNote(
            _currentProviderCode,
            buildLanguageSwitchDiag(
              language: language,
              ok: true,
              proxied: isProxied,
              proxyDiag: isProxied
                  ? AoneroomPlaybackProxy.instance.diagForProxyUrl(resolvedPickUrl)
                  : null,
              errorDiag: 'filter=${nextMuxedLang ?? 'none'} pid=$pidMap',
            ),
          );
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 3),
                content: Text(
                  'Audio switched to $language (filter=${nextMuxedLang ?? 'none'} $pidMap)',
                ),
              ),
            );
          }
        } catch (e) {
          if (!mounted || generation != _languageSwitchGeneration) return;
          final reason = e is TimeoutException ? 'timeout(15s)' : 'error($e)';
          final pidMap = _betterPlayerController.lastPidMapMode ?? 'none';
          debugPrint(
            'Hampi: switch reverted from=$language to=$previousLanguage reason=$reason $pidMap',
          );
          _activeLanguage = previousLanguage;
          _appendProviderDiagNote(
            _currentProviderCode,
            buildLanguageSwitchDiag(
              language: language,
              ok: false,
              proxied: isProxied,
              proxyDiag: isProxied
                  ? AoneroomPlaybackProxy.instance.diagForProxyUrl(resolvedPickUrl)
                  : null,
              errorDiag: _describePlaybackSetupError(
                e,
                sources: proxiedPick.sources,
                originalSources: <String, String>{pick.key: pick.value},
                headers: _activeVideoHeaders,
              ),
            ),
          );
          if (previousUrl != null) {
            try {
              await _betterPlayerController.setResolution(
                previousUrl,
                name: currentKey,
                muxedAudioLanguage: previousMuxedLang,
                clearMuxedAudioLanguage: previousMuxedLang == null,
              );
              await _betterPlayerController.seekTo(position);
              if (!wasPlaying) await _betterPlayerController.pause();
            } catch (_) {}
          }
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 5),
                content: Text(
                  'Audio switch to $language failed [$reason] '
                  '(lang=${nextMuxedLang ?? 'none'} $pidMap -> reverted to ${previousLanguage ?? 'previous'}/${previousMuxedLang ?? 'none'})',
                ),
              ),
            );
          }
        }
      }());
      return;
    }

    unawaited(() async {
      final proxied = await _proxyAoneroomSourcesIfNeeded(
        providerCode: _currentProviderCode,
        sources: orderedTargetSources,
        headers: _activeVideoHeaders,
      );
      if (!mounted || generation != _languageSwitchGeneration) return;
      final anyProxied = proxied.sources.values
          .any(AoneroomPlaybackProxy.instance.isProxyUrl);
      String? activeProxyDiag() {
        final pUrl = proxied.sources.values.firstWhere(
          AoneroomPlaybackProxy.instance.isProxyUrl,
          orElse: () => '',
        );
        return pUrl.isNotEmpty
            ? AoneroomPlaybackProxy.instance.diagForProxyUrl(pUrl)
            : null;
      }

      try {
        await _setupDataSourceWithLadder(
          providerCode: _currentProviderCode,
          sources: proxied.sources,
          originalSources: orderedTargetSources,
          subtitles: _activeSubtitles,
          videoFormats: _activeVideoFormats,
          videoHeaders: proxied.headers,
          initialPosition: position,
          preferredSourceKey: pick.key,
          perRungTimeout: const Duration(seconds: 15),
          isCancelled: () => !mounted || generation != _languageSwitchGeneration,
        );
        if (!mounted || generation != _languageSwitchGeneration) return;
        if (currentQualityLabel == null) _applyPreferredAdaptiveQuality();
        if (!wasPlaying) await _betterPlayerController.pause();
        _appendProviderDiagNote(
          _currentProviderCode,
          buildLanguageSwitchDiag(
            language: language,
            ok: true,
            proxied: anyProxied,
            proxyDiag: activeProxyDiag(),
          ),
        );
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text('Audio switched to $language'),
            ),
          );
        }
      } catch (e) {
        debugPrint('Player: language switch failed ($language): $e');
        if (!mounted || generation != _languageSwitchGeneration) return;
        _activeLanguage = previousLanguage;
        final errDiag = _describePlaybackSetupError(
          e,
          sources: proxied.sources,
          originalSources: orderedTargetSources,
          headers: _activeVideoHeaders,
        );
        _appendProviderDiagNote(
          _currentProviderCode,
          buildLanguageSwitchDiag(
            language: language,
            ok: false,
            proxied: anyProxied,
            proxyDiag: activeProxyDiag(),
            errorDiag: errDiag,
          ),
        );
        if (previousDataSource != null) {
          try {
            await _betterPlayerController.setupDataSource(
              previousDataSource,
              initialPosition: position,
            );
            if (!wasPlaying) await _betterPlayerController.pause();
          } catch (_) {}
        }
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 4),
              content: Text(
                'Audio switch to $language failed — restored ${previousLanguage ?? 'previous'}',
              ),
            ),
          );
        }
      }
    }());
  }

  bool get _hasMuxedAudioLanguageEntries {
    final raw = _rawVideoLinksByProvider[_currentProviderCode];
    if (raw == null || raw.isEmpty) return false;
    return raw.any((l) => (l.muxedAudioLanguage?.trim().isNotEmpty ?? false));
  }

  String? _muxedAudioLanguageFor(String? language) {
    final raw = _rawVideoLinksByProvider[_currentProviderCode];
    if (raw == null || raw.isEmpty) return null;
    final target = language?.trim().toLowerCase();
    if (target == null || target.isEmpty) return null;
    for (final link in raw) {
      final spec = link.effectiveMuxedAudioSpec;
      if (spec == null || spec.isEmpty) continue;
      if ((link.server?.trim().toLowerCase() ?? '') == target) return spec;
    }
    if (raw.any((l) => (l.muxedAudioLanguage?.trim().isNotEmpty ?? false))) {
      debugPrint('Hampi: muxedAudioLanguage mismatch for "$language" -> null');
    }
    return null;
  }

  /// True when every language-prefixed source points to the exact same URL
  /// (e.g. Somnath's shared HLS master with embedded `#EXT-X-MEDIA` audio).
  /// In that case, switching language versions must use `setAudioTrack` on the
  /// embedded ASMS tracks rather than reloading the same URL.
  ///
  /// Shared-mux PID-filtered sources (Castle/Hampi, Beta 166 Fix 2) carry
  /// distinct `muxedAudioLanguage` filters on the same URL, so they MUST
  /// return false here and reload via `_selectLanguage`.
  bool get _languageVersionsShareSingleUrl {
    if (_hasMuxedAudioLanguageEntries) return false;
    if (_languageVersions.length <= 1) return false;
    final urls = <String>{};
    for (final entry in _activeSources.entries) {
      if (YouTube.languageOfSourceKey(entry.key) != null) {
        urls.add(entry.value);
      }
    }
    return urls.length == 1;
  }

  /// Picks the next Indian provider to auto fall-through to after a fatal
  /// Travancore playback error: Nalanda → Somnath → next available non-error provider.
  VideoProvider? _pickTravancoreFallthroughProvider() {
    final providers = widget.availableProviders;
    if (providers == null || providers.isEmpty) return null;
    for (final code in <String>[
      VideoProvider.directNetMirror.codeName,
      VideoProvider.directSomnath.codeName,
    ]) {
      for (final p in providers) {
        if (p.codeName == code && !_providerErrors.containsKey(p.codeName)) {
          return p;
        }
      }
    }
    for (final p in providers) {
      if (p.codeName != VideoProvider.directYoutube.codeName &&
          !_providerErrors.containsKey(p.codeName)) {
        return p;
      }
    }
    return null;
  }

  void _syncQuickActions() {
    _quickActions
      ..clear()
      ..addAll([
        if (widget.availableProviders?.isNotEmpty == true)
          BetterPlayerOverflowMenuItem(
            PhosphorIcons.hardDrives(),
            tr('switch_provider'),
            widget.useTvControls
                ? _showTvProviderMenu
                : _showProviderSwitcher,
          ),
        // Multi-language sources (such as Travancore) expose each language as
        // a separate stream with <= 1 embedded audio track, so BetterPlayer's
        // built-in audio button (which requires > 1 ASMS track) stays hidden.
        // Surface the Audio switcher here whenever >= 2 distinct-URL language
        // versions exist. Shared-URL HLS masters (Somnath) use embedded ASMS
        // tracks directly so Audio switches audibly with zero duplication.
        if (_languageVersions.length > 1 && !_languageVersionsShareSingleUrl)
          BetterPlayerOverflowMenuItem(
            PhosphorIcons.waveform(),
            tr('player_audio'),
            widget.useTvControls ? _showTvLanguageMenu : _showAudioSwitcher,
          ),
      ]);
  }

  void _showTvLanguageMenu() {
    final tracks = _betterPlayerController.betterPlayerAsmsAudioTracks ??
        const <BetterPlayerAsmsAudioTrack>[];
    if (_languageVersionsShareSingleUrl && tracks.length > 1) {
      final selected = _betterPlayerController.betterPlayerAsmsAudioTrack;
      _openTvMenu(
        tr('player_audio'),
        tracks.indexed.map((entry) {
          final (index, track) = entry;
          final rawLabel = track.label?.trim().isNotEmpty == true
              ? track.label
              : track.language;
          final label = languageDisplayName(rawLabel);
          return BetterPlayerTvMenuItem(
            label: label.isEmpty ? '${tr('player_audio')} ${index + 1}' : label,
            icon: PhosphorIcons.waveform(),
            selected: audioTrackIsTicked(tracks, selected, index),
            onSelected: () {
              _betterPlayerController.setAudioTrack(track);
              unawaited(_saveAudioPreference(track));
              _closeTvMenu();
            },
          );
        }).toList(growable: false),
      );
      return;
    }
    final languages = _languageVersions;
    if (languages.isEmpty) return;
    final selected = _currentLanguage;
    _openTvMenu(
      tr('player_audio'),
      languages
          .map(
            (language) => BetterPlayerTvMenuItem(
              label: language,
              icon: PhosphorIcons.waveform(),
              selected: language == selected,
              onSelected: () {
                _selectLanguage(language);
                _closeTvMenu();
              },
            ),
          )
          .toList(growable: false),
    );
  }

  void _showAudioSwitcher() {
    final tracks = _betterPlayerController.betterPlayerAsmsAudioTracks ??
        const <BetterPlayerAsmsAudioTrack>[];
    final useAsmsOnly = _languageVersionsShareSingleUrl && tracks.length > 1;
    showPlayerSheet<void>(
      context: context,
      builder: (sheetContext) => _AudioSwitcherSheet(
        controller: _betterPlayerController,
        languages: useAsmsOnly ? const <String>[] : _languageVersions,
        selectedLanguage: _currentLanguage,
        onLanguageSelected: (language) {
          _selectLanguage(language);
          Navigator.pop(sheetContext);
        },
        onClose: () => Navigator.pop(sheetContext),
        onAudioSelected: (track) {
          _betterPlayerController.setAudioTrack(track);
          unawaited(_saveAudioPreference(track));
          Navigator.pop(sheetContext);
        },
      ),
    );
  }

  void _showSubtitleTimingAdjuster() {
    showPlayerSheet<void>(
      context: context,
      builder: (sheetContext) => PlayerSubtitleTimingSheet(
        controller: _betterPlayerController,
        onClose: () => Navigator.pop(sheetContext),
      ),
    );
  }

  Widget _buildCustomPlayerErrorWidget(BuildContext context) {
    final hasProviders = widget.availableProviders?.isNotEmpty == true;
    final code = _currentProviderCode;
    final diag = ProviderDiag.showBetaProviderDiagnostics
        ? (_lastPlaybackDiagnostic ??
            (code != null ? _copyPayloadForProvider(code) : null))
        : null;
    return PlayerErrorView(
      title: tr('player_playback_failed'),
      message: tr(hasProviders
          ? 'player_playback_failed_hint'
          : 'player_playback_retry_hint'),
      diagnostic: diag,
      icon: PhosphorIcons.warningCircle(),
      onClose: _exitPlayer,
      closeLabel: tr('close'),
      actions: [
        if (hasProviders)
          PlayerActionButton(
            label: tr('switch_provider'),
            icon: PhosphorIcons.hardDrives(),
            primary: true,
            autofocus: widget.useTvControls,
            onPressed: widget.useTvControls
                ? _showTvProviderMenu
                : _showProviderSwitcher,
          ),
        PlayerActionButton(
          label: tr('retry'),
          icon: PhosphorIcons.arrowClockwise(),
          primary: !hasProviders,
          autofocus: widget.useTvControls && !hasProviders,
          // Reloads the source (waiting for the network if offline), then
          // resolves the provider again if the link itself has expired.
          onPressed: () => unawaited(_betterPlayerController.retryDataSource()),
        ),
      ],
    );
  }
}

class _TvPlayerMenuData {
  const _TvPlayerMenuData(this.title, this.items);

  final String title;
  final List<BetterPlayerTvMenuItem> items;
}

/// Netflix's next-episode card: bottom end, over the picture rather than
/// dimming it, with the countdown filling the Next episode button. The phone
/// uses it too, with [touch] sizing, lifted by [liftedBy] while the controls'
/// bottom bar is showing.
class _TvNextEpisodeOverlay extends StatelessWidget {
  const _TvNextEpisodeOverlay({
    required this.episode,
    required this.onCancel,
    required this.onPlay,
    required this.cancelLabel,
    this.busy = false,
    this.countdown,
    this.countdownTotal = 10,
    this.touch = false,
    this.liftedBy = 0,
  });

  final bool busy;
  final bool touch;
  final double liftedBy;

  final EpisodeMetadata episode;
  final int? countdown;
  final int countdownTotal;
  final String cancelLabel;
  final VoidCallback onCancel;
  final FutureOr<void> Function() onPlay;

  @override
  Widget build(BuildContext context) {
    final seconds = countdown;
    final elapsed = seconds == null
        ? null
        : ((countdownTotal - seconds + 1) / countdownTotal).clamp(0.0, 1.0);
    // On the TV it follows the app's theme like the player's other panels,
    // shading its corner with the page colour; on the phone it stays white
    // over black, like the controls around it.
    final tv = touch ? null : BetterPlayerTvPanelColors.of(context);
    final shade = tv == null
        ? const Color(0xb3000000)
        : Theme.of(context).scaffoldBackgroundColor.withValues(alpha: .85);
    final foreground = tv?.foreground ?? Colors.white;
    final muted = tv?.muted ?? Colors.white70;
    final placeholder = tv == null
        ? const Color(0xff1b1c1c)
        : Color.alphaBlend(tv.idleFill, shade.withValues(alpha: 1));
    return PlayerTheme(
      onVideo: touch,
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack ||
                  event.logicalKey == LogicalKeyboardKey.browserBack)) {
            onCancel();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Only the corner the card sits in is shaded, and the shade takes no
            // taps: the picture and its controls stay usable around the card.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: AlignmentDirectional.bottomEnd,
                    radius: 1.1,
                    colors: [shade, shade.withValues(alpha: 0)],
                  ),
                ),
              ),
            ),
            AnimatedPadding(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.only(bottom: liftedBy),
              child: SafeArea(
                minimum: touch
                    ? const EdgeInsets.fromLTRB(20, 16, 20, 20)
                    : const EdgeInsets.fromLTRB(48, 30, 48, 36),
                child: Align(
                  alignment: AlignmentDirectional.bottomEnd,
                  child: SizedBox(
                    width: touch ? 380 : 440,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: SizedBox(
                                width: touch ? 128 : 160,
                                height: touch ? 72 : 90,
                                child: episode.stillPath == null
                                    ? ColoredBox(
                                        color: placeholder,
                                        child: Icon(
                                          PhosphorIconsRegular.filmStrip,
                                          color: tv?.disabled ?? Colors.white54,
                                          size: 30,
                                        ),
                                      )
                                    : Image.network(
                                        'https://jiofix.aadilsamjeed.workers.dev/im/w300${episode.stillPath}',
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            ColoredBox(color: placeholder),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr('next_episode').toUpperCase(),
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 12,
                                      fontFamily: AppType.semiBold,
                                      letterSpacing: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'S${episode.seasonNumber}:E${episode.episodeNumber}  '
                                    '${episode.episodeName}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: foreground,
                                      fontSize: 18,
                                      fontFamily: AppType.semiBold,
                                      height: 1.2,
                                    ),
                                  ),
                                  if (episode.overview?.trim().isNotEmpty ==
                                      true) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      episode.overview!.trim(),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: muted,
                                        fontSize: 13,
                                        fontFamily: AppType.regular,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Flexible(
                              child: _TvPromptButton(
                                label: seconds == null
                                    ? tr('next_episode')
                                    : '${tr('next_episode')}  $seconds',
                                icon:
                                    PhosphorIcons.play(PhosphorIconsStyle.fill),
                                progress: elapsed,
                                autofocus: !touch,
                                colors: tv,
                                busy: busy,
                                onPressed: onPlay,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: _TvPromptButton(
                                label: cancelLabel,
                                icon: PhosphorIcons.x(),
                                colors: tv,
                                onPressed: onCancel,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A prompt action: translucent at rest, white under focus, or in the
/// theme's [colors] on the TV. [progress] fills it from the left, for a
/// countdown.
class _TvPromptButton extends StatefulWidget {
  const _TvPromptButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.busy = false,
    this.progress,
    this.autofocus = false,
    this.colors,
  });

  final String label;
  final IconData icon;
  final FutureOr<void> Function() onPressed;
  final bool busy;
  final double? progress;
  final bool autofocus;
  final BetterPlayerTvPanelColors? colors;

  @override
  State<_TvPromptButton> createState() => _TvPromptButtonState();
}

class _TvPromptButtonState extends State<_TvPromptButton> {
  bool _focused = false;
  bool _pressed = false;

  void _press(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) => PlaybackAction(
        onStart: widget.onPressed,
        builder: (context, busy, start) =>
            _buildButton(context, busy || widget.busy, start),
      );

  Widget _buildButton(BuildContext context, bool busy, VoidCallback start) {
    // Focus on a remote, a finger on a phone: either lights it white.
    final lit = _focused || _pressed;
    final colors = widget.colors;
    final foreground = colors == null
        ? (lit ? Colors.black : Colors.white)
        : (lit ? colors.onFocus : colors.foreground);
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onFocusChange: (focused) => setState(() => _focused = focused),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (!busy) start();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: busy ? null : start,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.button),
          child: Stack(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                color: colors == null
                    ? (lit ? const Color(0xf2ffffff) : const Color(0x40ffffff))
                    : (lit ? colors.focusFill : colors.idleFill),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy)
                      SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: foreground),
                      )
                    else
                      Icon(widget.icon, color: foreground, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 15,
                          fontFamily: AppType.semiBold,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.progress case final progress?)
                Positioned.fill(
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: progress),
                      duration: const Duration(seconds: 1),
                      builder: (_, value, __) => FractionallySizedBox(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: value,
                        child: ColoredBox(
                          color: foreground.withValues(
                            alpha: lit ? .15 : .2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// IntroDB's intro, recap, credits and preview share one playback action.
class _TvSkipButton extends StatelessWidget {
  const _TvSkipButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => PlayerActionButton(
        label: label,
        icon: PhosphorIcons.skipForward(PhosphorIconsStyle.fill),
        onPressed: onPressed,
      );
}

/// Audio and subtitles in one panel, as Netflix has it: soundtracks beside
/// the subtitle languages when there is more than one soundtrack, and the
/// subtitle tools (timing, searching online, a file) along the bottom.
class _SubtitleSwitcherSheet extends StatefulWidget {
  const _SubtitleSwitcherSheet({
    required this.controller,
    required this.options,
    required this.onClose,
    required this.onTiming,
    required this.onSearchOnline,
    required this.onUpload,
  });

  final BetterPlayerController controller;
  final List<SubtitleOption> options;
  final VoidCallback onClose;
  final VoidCallback onTiming;
  final VoidCallback onSearchOnline;
  final VoidCallback onUpload;

  @override
  State<_SubtitleSwitcherSheet> createState() => _SubtitleSwitcherSheetState();
}

class _SubtitleSwitcherSheetState extends State<_SubtitleSwitcherSheet> {
  SubtitleOption? _loadingOption;

  /// Applies [option], letting the controller fall through to its
  /// same-language tracks when it yields nothing: a track can answer with an
  /// error status, or with something the parser cannot read, and either way the
  /// user would be left staring at a video with no captions. A first failure is
  /// not worth a message of its own: the row is marked and, when nothing plays
  /// at all, subtitles go off with the sheet still open. A tap on a row already
  /// known to be dead is the one case worth saying out loud, because there is
  /// nothing left for it to try.
  Future<void> _selectSubtitle(SubtitleOption option) async {
    if (_loadingOption != null) return;
    final controller = widget.controller;
    if (option.sources.every(controller.subtitlesSourceHasFailed)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(tr('subtitle_unavailable_pick_another'))),
      );
      return;
    }

    setState(() => _loadingOption = option);
    BetterPlayerSubtitlesSource? applied;
    try {
      applied = await controller.selectSubtitlesSource(
        option.source,
        fallbacks: option.fallbacks,
      );
    } catch (_) {
      // The walk reports a dead track by leaving it unapplied, so an escaping
      // error needs nothing here beyond not stranding the row on its spinner.
      applied = null;
    }
    if (!mounted) return;
    setState(() => _loadingOption = null);

    final played = applied != null &&
        !controller.subtitlesSourceHasFailed(applied) &&
        applied.type != BetterPlayerSubtitlesSourceType.none;
    if (played || option.isOff) {
      widget.onClose();
      return;
    }
    // Nothing for this language plays. The controller has turned subtitles off
    // rather than leave an empty caption track on screen, and the sheet stays
    // open on the marked row so the user can pick something that works.
  }

  Widget _subtitleRow(SubtitleOption option) {
    final selected = widget.controller.betterPlayerSubtitlesSource;
    final isOff = option.isOff;
    final isSelected = isOff
        ? selected == null ||
            selected.type == BetterPlayerSubtitlesSourceType.none
        : identical(option.source, selected);
    final isLoading = identical(option, _loadingOption);
    // Only a row with nothing left to try is marked: one whose own track died
    // but whose fallbacks are untouched can still play.
    final hasFailed =
        option.sources.every(widget.controller.subtitlesSourceHasFailed);
    final rawName = option.name?.trim();
    final label = isOff
        ? tr('player_off')
        : rawName?.isNotEmpty == true
            ? languageDisplayName(rawName)
            : widget.controller.translations.generalDefault;
    return PlayerChoiceCard(
      title: option.number == null ? label : '$label #${option.number}',
      subtitle: isOff || option.provider.isEmpty ? null : option.provider,
      selected: isSelected,
      trailing: isLoading
          ? Semantics(
              liveRegion: true,
              label: tr('loading_subtitles'),
              child: const SizedBox.square(
                key: Key('subtitle_selection_progress'),
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : hasFailed
              ? Semantics(
                  liveRegion: true,
                  label: tr('subtitle_unavailable_pick_another'),
                  child: Icon(
                    PhosphorIcons.xCircle(PhosphorIconsStyle.fill),
                    key: const Key('subtitle_selection_failed'),
                    size: 20,
                    color: Theme.of(context).colorScheme.error,
                  ),
                )
              : isSelected
                  ? null
                  : const SizedBox.shrink(),
      onTap: _loadingOption == null ? () => _selectSubtitle(option) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Subtitles only now: soundtracks moved to their own button and panel,
    // so this sheet no longer carries the audio column.
    final subtitles = [
      for (final option in widget.options) _subtitleRow(option)
    ];
    return DraggableScrollableSheet(
      initialChildSize: .82,
      minChildSize: .5,
      maxChildSize: .95,
      expand: false,
      snap: true,
      builder: (context, scrollController) => PlayerSheetScaffold(
        title: tr('player_subtitles'),
        subtitle: tr('choose_subtitle_language'),
        actions: [
          PlayerSheetAction(
            icon: PhosphorIcons.x(),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: widget.onClose,
          ),
        ],
        footer: _SubtitleTools(
          onTiming: widget.onTiming,
          onSearchOnline: widget.onSearchOnline,
          onUpload: widget.onUpload,
        ),
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          children: subtitles,
        ),
      ),
    );
  }
}

/// Which audio track the sheet ticks.
///
/// The player only reports a selected track after an explicit pick — a
/// restore of the saved language, or the viewer's own tap. The stream's
/// default never sets one. So with nothing picked, the tick falls to the
/// default track, and when the video marks no track default, to the first
/// track, which is the one actually playing (upstream's behavior). A pick
/// always wins over both.
bool audioTrackIsTicked(
  List<BetterPlayerAsmsAudioTrack> tracks,
  BetterPlayerAsmsAudioTrack? selected,
  int index,
) {
  final track = tracks[index];
  if (selected == track) return true;
  if (selected != null) return false;
  if (track.isDefault) return true;
  return !tracks.any((candidate) => candidate.isDefault) && index == 0;
}

/// One row in [_AudioSwitcherSheet] — either a separate language-version source
/// or an embedded ASMS audio track.
@visibleForTesting
class AudioSwitcherEntry {
  const AudioSwitcherEntry({
    required this.title,
    required this.selected,
    this.subtitle,
    this.versionLanguage,
    this.track,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final String? versionLanguage;
  final BetterPlayerAsmsAudioTrack? track;
}

/// Pure Fix 3 merger for [_AudioSwitcherSheet].
/// - Lists language-version rows first.
/// - Normalizes each embedded track's language (label else language code →
///   display name, case-insensitive).
/// - Suppresses embedded rows matching any version row (version wins).
/// - Suppresses unknown/empty/`und` embedded rows when versions exist.
/// - When `Original` is in versions, also suppresses embedded rows labelled
///   `Original`/`und` or marked `isDefault`.
/// - Guarantees mutually exclusive ticking: when a version is selected, NO
///   embedded row is ticked (and vice versa).
@visibleForTesting
List<AudioSwitcherEntry> mergeAudioSwitcherEntries({
  required List<String> languages,
  required String? selectedLanguage,
  required List<BetterPlayerAsmsAudioTrack> tracks,
  required BetterPlayerAsmsAudioTrack? selectedTrack,
  String fallbackAudioLabel = 'Audio',
}) {
  final out = <AudioSwitcherEntry>[];
  final hasVersions = languages.isNotEmpty;
  final versionSet = languages.map((l) => l.trim().toLowerCase()).toSet();
  final hasOriginal = versionSet.contains('original');
  final versionSelected = hasVersions &&
      selectedLanguage != null &&
      languages.contains(selectedLanguage);

  for (final language in languages) {
    out.add(
      AudioSwitcherEntry(
        title: language,
        selected: versionSelected && language == selectedLanguage,
        versionLanguage: language,
      ),
    );
  }

  final includeEmbedded = !hasVersions || tracks.length > 1;
  if (!includeEmbedded) return out;

  final seenEmbedded = <String>{};
  var embeddedTicked = false;
  for (final (index, track) in tracks.indexed) {
    final rawPrimary =
        track.label?.trim().isNotEmpty == true ? track.label : track.language;
    final primaryDisplay = languageDisplayName(rawPrimary).trim();
    final langDisplay = languageDisplayName(track.language).trim();
    final primaryNorm = primaryDisplay.toLowerCase();
    final langNorm = langDisplay.toLowerCase();
    final rawLabelNorm = (track.label ?? '').trim().toLowerCase();
    final rawLangNorm = (track.language ?? '').trim().toLowerCase();

    if (hasVersions) {
      final isUnknownOrUnd = primaryNorm.isEmpty ||
          primaryNorm == 'unknown' ||
          primaryNorm == 'und' ||
          primaryNorm == 'undefined' ||
          rawLangNorm == 'und';
      if (isUnknownOrUnd) continue;
      if (versionSet.contains(primaryNorm) ||
          (langNorm.isNotEmpty && versionSet.contains(langNorm))) {
        continue;
      }
      if (hasOriginal &&
          (primaryNorm == 'original' ||
              rawLabelNorm == 'original' ||
              track.isDefault)) {
        continue;
      }
      if (!seenEmbedded.add(primaryNorm)) continue;
    }

    final title = primaryDisplay.isEmpty
        ? '$fallbackAudioLabel ${index + 1}'
        : primaryDisplay;
    final subtitle = (track.label?.trim().isNotEmpty == true &&
            langDisplay.isNotEmpty &&
            langNorm != primaryNorm)
        ? langDisplay
        : null;

    bool ticked = false;
    if (!versionSelected && !embeddedTicked) {
      if (audioTrackIsTicked(tracks, selectedTrack, index)) {
        ticked = true;
        embeddedTicked = true;
      }
    }

    out.add(
      AudioSwitcherEntry(
        title: title,
        subtitle: subtitle,
        selected: ticked,
        track: track,
      ),
    );
  }
  return out;
}

/// Audio only: the soundtrack list, split out of the combined panel so the
/// viewer reaches it from its own button instead of through subtitles.
/// Rows and language names are the same as the old combined panel's audio
/// column, and picking a track also remembers it for this title.
class _AudioSwitcherSheet extends StatelessWidget {
  const _AudioSwitcherSheet({
    required this.controller,
    required this.onClose,
    required this.onAudioSelected,
    this.languages = const <String>[],
    this.selectedLanguage,
    this.onLanguageSelected,
  });

  /// Language versions of the film (separate videos), listed above the
  /// audio tracks inside one video.
  final List<String> languages;
  final String? selectedLanguage;
  final ValueChanged<String>? onLanguageSelected;

  final BetterPlayerController controller;
  final VoidCallback onClose;
  final ValueChanged<BetterPlayerAsmsAudioTrack> onAudioSelected;

  @override
  Widget build(BuildContext context) {
    final tracks = controller.betterPlayerAsmsAudioTracks ??
        const <BetterPlayerAsmsAudioTrack>[];
    final selected = controller.betterPlayerAsmsAudioTrack;
    final entries = mergeAudioSwitcherEntries(
      languages: languages,
      selectedLanguage: selectedLanguage,
      tracks: tracks,
      selectedTrack: selected,
      fallbackAudioLabel: tr('player_audio'),
    );
    return DraggableScrollableSheet(
      initialChildSize: .82,
      minChildSize: .5,
      maxChildSize: .95,
      expand: false,
      snap: true,
      builder: (context, scrollController) => PlayerSheetScaffold(
        title: tr('player_audio'),
        actions: [
          PlayerSheetAction(
            icon: PhosphorIcons.x(),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
          ),
        ],
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          children: [
            for (final entry in entries)
              BetterPlayerSelectionTile(
                title: entry.title,
                subtitle: entry.subtitle,
                selected: entry.selected,
                onTap: () {
                  if (entry.versionLanguage != null) {
                    onLanguageSelected?.call(entry.versionLanguage!);
                  } else if (entry.track != null) {
                    onAudioSelected(entry.track!);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// The subtitle tools under the list: timing, searching online, a file.
class _SubtitleTools extends StatelessWidget {
  const _SubtitleTools({
    required this.onTiming,
    required this.onSearchOnline,
    required this.onUpload,
  });

  final VoidCallback onTiming;
  final VoidCallback onSearchOnline;
  final VoidCallback onUpload;

  @override
  Widget build(BuildContext context) {
    Widget tool(IconData icon, String label, VoidCallback onPressed) =>
        OutlinedButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            textStyle: const TextStyle(fontFamily: 'FigtreeSB', fontSize: 14),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: BetterPlayerPanelColors.of(context).hairline),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              tool(PhosphorIcons.timer(), tr('subtitle_timing'), onTiming),
              const SizedBox(width: 8),
              tool(
                PhosphorIcons.magnifyingGlass(),
                tr('external_subtitles'),
                onSearchOnline,
              ),
              const SizedBox(width: 8),
              tool(
                PhosphorIcons.fileArrowUp(),
                tr('upload_subtitles'),
                onUpload,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProviderLoadFailure implements Exception {
  const _ProviderLoadFailure({
    required this.message,
    this.diagnostic,
  });

  final String message;
  final String? diagnostic;

  @override
  String toString() => diagnostic != null ? '$message ($diagnostic)' : message;
}
