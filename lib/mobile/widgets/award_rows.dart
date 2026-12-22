import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/endpoints.dart';
import '../../catalog/media_item.dart';
import '../../models/movie.dart';
import '../../models/tv.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../../services/awards_service.dart';
import '../../services/tmdb_connectivity.dart';
import 'media_rows.dart';

/// Home discovery rows for Oscar, Emmy, and Golden Globe winners.
///
/// Loads `assets/awards/awards.json` lazily once, resolves up to 20 newest
/// poster-bearing winners per award body through the existing TMDB chain
/// (no bundled artwork, bounded at [maxCandidatesPerBody] TMDB lookups per
/// row), and hides itself cleanly whenever offline or resolution fails.
class AwardWinnerRows extends StatefulWidget {
  const AwardWinnerRows({
    this.filterAll = true,
    this.showMovies = true,
    this.showSeries = true,
    super.key,
  });

  /// Maximum number of poster-bearing items shown in each award row.
  static const int maxRowItems = 20;

  /// Hard upper bound on TMDB detail resolutions attempted per award body so
  /// backfilling poster-less winners can never loop forever.
  static const int maxCandidatesPerBody = 40;

  /// True when an item has either a poster or backdrop artwork path so it
  /// will not render the F placeholder card inside an award row.
  static bool hasArtwork(MediaItem item) =>
      (item.posterPath?.trim().isNotEmpty ?? false) ||
      (item.backdropPath?.trim().isNotEmpty ?? false);

  /// Pure backfill helper for unit tests and [_AwardWinnerRowsState].
  ///
  /// Resolves candidates in order using [resolve], dropping null results and
  /// items lacking both `posterPath` and `backdropPath`, stopping once
  /// [targetCount] poster-bearing items are collected or [maxAttempts]
  /// candidates have been tried.
  static Future<List<MediaItem>> resolveWithBackfill<T>({
    required Iterable<T> candidates,
    required Future<MediaItem?> Function(T candidate) resolve,
    int targetCount = maxRowItems,
    int maxAttempts = maxCandidatesPerBody,
  }) async {
    final pool = candidates.take(maxAttempts).toList(growable: false);
    if (pool.isEmpty || targetCount <= 0) return const <MediaItem>[];

    final kept = <MediaItem>[];
    var cursor = 0;
    while (cursor < pool.length && kept.length < targetCount) {
      final remaining = targetCount - kept.length;
      final batchEnd = (cursor + remaining).clamp(0, pool.length);
      final batch = pool.sublist(cursor, batchEnd);
      cursor = batchEnd;
      final resolved = await Future.wait(batch.map(resolve));
      for (final item in resolved) {
        if (item == null || !hasArtwork(item)) continue;
        kept.add(item);
        if (kept.length >= targetCount) break;
      }
    }
    return kept;
  }

  final bool filterAll;
  final bool showMovies;
  final bool showSeries;

  @override
  State<AwardWinnerRows> createState() => _AwardWinnerRowsState();
}

class _AwardWinnerRowsState extends State<AwardWinnerRows> {
  static final Map<String, List<MediaItem>> _sessionCache =
      <String, List<MediaItem>>{};

  final Map<AwardBody, List<MediaItem>> _rows = <AwardBody, List<MediaItem>>{};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(_loadAll());
    }
  }

  Future<void> _loadAll() async {
    await AwardsService.instance.ensureLoaded();
    if (!mounted) return;
    final settings = context.read<SettingsProvider>();
    final deps = context.read<AppDependencyProvider>();
    final bodies = <AwardBody>[
      if (widget.showMovies) AwardBody.oscar,
      if (widget.showSeries) AwardBody.emmy,
      AwardBody.globe,
    ];
    for (final body in bodies) {
      unawaited(_loadBody(body, settings, deps));
    }
  }

  Future<void> _loadBody(
    AwardBody body,
    SettingsProvider settings,
    AppDependencyProvider deps,
  ) async {
    final cacheKey =
        '${body.code}|${widget.showMovies}|${widget.showSeries}|${settings.appLanguage}';
    final cached = _sessionCache[cacheKey];
    if (cached != null && cached.isNotEmpty) {
      if (mounted) setState(() => _rows[body] = cached);
      return;
    }

    final candidates = AwardsService.instance
        .topWinners(body, limit: AwardWinnerRows.maxCandidatesPerBody * 2)
        .where((w) =>
            (w.mediaType == 'movie' && widget.showMovies) ||
            (w.mediaType == 'tv' && widget.showSeries))
        .take(AwardWinnerRows.maxCandidatesPerBody)
        .toList(growable: false);
    if (candidates.isEmpty) return;

    final items = await AwardWinnerRows.resolveWithBackfill(
      candidates: candidates,
      resolve: (w) => _resolveOne(w, settings, deps),
      targetCount: AwardWinnerRows.maxRowItems,
      maxAttempts: AwardWinnerRows.maxCandidatesPerBody,
    );
    if (items.isEmpty) return;
    _sessionCache[cacheKey] = items;
    if (mounted) {
      setState(() => _rows[body] = items);
    }
  }

  Future<MediaItem?> _resolveOne(
    ({String mediaType, int tmdbId, int year}) winner,
    SettingsProvider settings,
    AppDependencyProvider deps,
  ) async {
    try {
      final url = winner.mediaType == 'movie'
          ? Endpoints.movieDetailsUrl(winner.tmdbId, settings.appLanguage)
          : Endpoints.tvDetailsUrl(winner.tmdbId, settings.appLanguage);
      final res = await TmdbConnectivity.instance.get(url, deps.tmdbProxy);
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      if (winner.mediaType == 'movie') {
        final movie = Movie.fromJson(decoded);
        if ((movie.title ?? '').isEmpty) return null;
        return MediaItem.fromMovie(movie);
      } else {
        final series = TV.fromJson(decoded);
        if ((series.name ?? '').isEmpty) return null;
        return MediaItem.fromSeries(series);
      }
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderedBodies = <AwardBody>[
      if (widget.showMovies) AwardBody.oscar,
      if (widget.showSeries) AwardBody.emmy,
      AwardBody.globe,
    ];
    final built = <Widget>[];
    for (final body in orderedBodies) {
      final items = _rows[body];
      if (items == null || items.isEmpty) continue;
      built.add(
        PosterRow(
          title: body.rowTitle,
          items: items,
          badgeFor: (_) => null,
        ),
      );
    }
    if (built.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < built.length; i++) ...[
          built[i],
          if (i < built.length - 1) const SizedBox(height: 22),
        ],
      ],
    );
  }
}
