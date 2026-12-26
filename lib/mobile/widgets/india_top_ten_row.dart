import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/endpoints.dart';
import '../../catalog/catalog_controller.dart';
import '../../catalog/home_feed_controller.dart';
import '../../catalog/media_item.dart';
import '../../design/app_tokens.dart';
import '../../design/skeleton.dart';
import '../../design/top_ten_rank.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../../services/taste_profile.dart';
import 'filter_chips.dart';
import 'media_art.dart';
import 'poster_card.dart';
import 'section_header.dart';

/// Indian languages in "Top 10 in India Today" — MOVIES ONLY (Beta 159, Fix 3).
const Set<String> kIndiaTopTenIndianLanguages = <String>{
  'ml',
  'ta',
  'hi',
  'te',
  'kn',
  'bn',
  'mr',
};

/// Global languages in "Top 10 in India Today" — MIX of movies + series.
const Set<String> kIndiaTopTenMixedLanguages = <String>{
  'en',
  'ja',
  'ko',
};

/// Resolves which media kinds "Top 10 in India Today" fetches per language.
/// - Indian languages (`ml`, `ta`, `hi`, `te`, `kn`, `bn`, `mr`): movies only.
/// - English, Japanese, Korean (`en`, `ja`, `ko`): mix of movies + series.
@visibleForTesting
({bool movies, bool series}) indiaTopTenMediaKinds(
  String languageCode,
  HomeFilter filter,
) {
  if (kIndiaTopTenIndianLanguages.contains(languageCode)) {
    return (movies: true, series: false);
  }
  if (kIndiaTopTenMixedLanguages.contains(languageCode)) {
    return (
      movies: filter.shows(MediaKind.movie),
      series: filter.shows(MediaKind.series),
    );
  }
  return (movies: true, series: false);
}

/// "Top 10 in India Today" section with horizontal language chips
/// (Malayalam, English, Tamil, Hindi, Telugu, Bengali, Marathi, Kannada,
/// Japanese, Korean). Tapping a chip swaps the numbered 1–10 row to that
/// language's India-region popularity chart via the existing TMDB chain.
class IndiaTopTenRow extends StatefulWidget {
  const IndiaTopTenRow({
    required this.filter,
    required this.defaultLanguage,
    this.loader,
    super.key,
  });

  final HomeFilter filter;
  final String defaultLanguage;

  /// Optional test hook overriding the TMDB fetch.
  final Future<List<MediaItem>> Function(String languageCode, HomeFilter filter)?
      loader;

  @override
  State<IndiaTopTenRow> createState() => _IndiaTopTenRowState();
}

class _IndiaTopTenRowState extends State<IndiaTopTenRow> {
  static final Map<String, List<MediaItem>> _sessionCache =
      <String, List<MediaItem>>{};

  late String _selectedLanguage;
  bool _userPicked = false;
  List<MediaItem> _items = const <MediaItem>[];
  bool _loading = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _selectedLanguage = _validLanguage(widget.defaultLanguage);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_items.isEmpty && !_loading) {
      unawaited(_load(_selectedLanguage));
    }
  }

  @override
  void didUpdateWidget(IndiaTopTenRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final filterChanged = oldWidget.filter != widget.filter;
    final defaultChanged =
        !_userPicked && oldWidget.defaultLanguage != widget.defaultLanguage;
    if (defaultChanged) {
      _selectedLanguage = _validLanguage(widget.defaultLanguage);
    }
    if (filterChanged || defaultChanged) {
      unawaited(_load(_selectedLanguage));
    }
  }

  String _validLanguage(String code) {
    for (final lang in kIndiaTopTenLanguages) {
      if (lang.code == code) return code;
    }
    return kIndiaTopTenLanguages.first.code;
  }

  String _cacheKey(String languageCode, String appLanguage) =>
      '$languageCode|${widget.filter.name}|$appLanguage';

  Future<void> _load(String languageCode) async {
    final requestId = ++_requestId;
    final settings = context.read<SettingsProvider>();
    final deps = context.read<AppDependencyProvider>();
    final appLanguage = settings.appLanguage;
    final key = _cacheKey(languageCode, appLanguage);

    if (widget.loader == null) {
      final cached = _sessionCache[key];
      if (cached != null) {
        if (!mounted || requestId != _requestId) return;
        setState(() {
          _items = cached;
          _loading = false;
        });
        return;
      }
    }

    if (mounted) {
      setState(() {
        _items = const <MediaItem>[];
        _loading = true;
      });
    }
    final sw = Stopwatch()..start();
    List<MediaItem> result;
    var movieCount = 0;
    var seriesCount = 0;
    try {
      if (widget.loader != null) {
        result = await widget.loader!(languageCode, widget.filter);
      } else {
        const catalog = CatalogController();
        final kinds = indiaTopTenMediaKinds(languageCode, widget.filter);
        final futures = <Future<List<MediaItem>>>[
          if (kinds.movies)
            catalog
                .loadRow(
                  kind: MediaKind.movie,
                  url: Endpoints.topTenIndiaMoviesUrl(appLanguage, languageCode),
                  settings: settings,
                  dependencies: deps,
                )
                .then((list) {
              movieCount = list.length;
              return list;
            }),
          if (kinds.series)
            catalog
                .loadRow(
                  kind: MediaKind.series,
                  url: Endpoints.topTenIndiaSeriesUrl(appLanguage, languageCode),
                  settings: settings,
                  dependencies: deps,
                )
                .then((list) {
              seriesCount = list.length;
              return list;
            }),
        ];
        final lists = await Future.wait(futures);
        result = interleave(lists).take(10).toList(growable: false);
      }
    } catch (_) {
      result = const <MediaItem>[];
    }
    sw.stop();
    debugPrint(
      '[HomePerf] Top10India lang=$languageCode movies=$movieCount series=$seriesCount '
      'loaded ${result.length} items in ${sw.elapsedMilliseconds}ms',
    );
    if (widget.loader == null && result.isNotEmpty) {
      _sessionCache[key] = result;
    }
    if (!mounted || requestId != _requestId) return;
    setState(() {
      _items = result.take(10).toList(growable: false);
      _loading = false;
    });
  }

  void _select(String code) {
    if (code == _selectedLanguage) return;
    setState(() {
      _userPicked = true;
      _selectedLanguage = code;
    });
    unawaited(_load(code));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && _items.isEmpty) {
      return const SizedBox.shrink();
    }
    final gutter = AppSpace.gutter(context);
    final width = posterWidth(context) * .92;
    final height = width / PosterCard.aspectRatio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SectionHeader(title: 'Top 10 in India Today'),
        SizedBox(
          height: FilterChips.height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: gutter),
            itemCount: kIndiaTopTenLanguages.length,
            separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, index) {
              final lang = kIndiaTopTenLanguages[index];
              return ChoicePill(
                spec: FilterChipSpec(
                  label: lang.name,
                  selected: lang.code == _selectedLanguage,
                  onTap: () => _select(lang.code),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: AppSpace.xs),
        SizedBox(
          height: height,
          child: _loading
              ? ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: 4,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, __) => SkeletonBlock(
                    width: width,
                    height: height,
                    radius: AppRadii.card,
                  ),
                )
              : _items.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 4),
                  itemBuilder: (context, index) => Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        TopTenRank(
                          rank: index + 1,
                          cardWidth: width,
                          height: height,
                        ),
                        PosterCard(item: _items[index], width: width),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Personalized "For You" row derived locally from the user's [TasteProfile].
/// Hidden completely on cold start (when [profile.hasProfile] is false).
class ForYouRow extends StatefulWidget {
  const ForYouRow({
    required this.filter,
    required this.profile,
    this.loader,
    super.key,
  });

  final HomeFilter filter;
  final TasteProfile profile;
  final Future<List<MediaItem>> Function(TasteProfile profile, HomeFilter filter)?
      loader;

  @override
  State<ForYouRow> createState() => _ForYouRowState();
}

class _ForYouRowState extends State<ForYouRow> {
  static final Map<String, List<MediaItem>> _sessionCache =
      <String, List<MediaItem>>{};

  List<MediaItem> _items = const <MediaItem>[];
  String? _loadedKey;
  bool _loading = false;

  String _profileKey(String appLanguage) {
    final langs = widget.profile.topLanguages.take(2).join('|');
    final genres = widget.profile.topGenres.take(2).join('|');
    return '${widget.filter.name}:$appLanguage:$langs:$genres';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(ForYouRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  Future<void> _maybeLoad() async {
    if (!widget.profile.hasProfile) return;
    final settings = context.read<SettingsProvider>();
    final deps = context.read<AppDependencyProvider>();
    final key = _profileKey(settings.appLanguage);
    if (_loadedKey == key) return;
    _loadedKey = key;

    if (widget.loader == null) {
      final cached = _sessionCache[key];
      if (cached != null) {
        if (mounted) setState(() => _items = cached);
        return;
      }
    }

    if (mounted) setState(() => _loading = true);
    final sw = Stopwatch()..start();
    final langs = widget.profile.topLanguages.take(2).toList(growable: false);
    final genres = widget.profile.topGenres.take(2).toList(growable: false);
    List<MediaItem> loaded;
    try {
      if (widget.loader != null) {
        loaded = await widget.loader!(widget.profile, widget.filter);
      } else {
        const catalog = CatalogController();
        final futures = <Future<List<MediaItem>>>[
          if (widget.filter.shows(MediaKind.movie))
            catalog.loadRow(
              kind: MediaKind.movie,
              url: Endpoints.discoverMoviesForTasteUrl(
                settings.appLanguage,
                languages: langs,
                genreIds: genres,
              ),
              settings: settings,
              dependencies: deps,
            ),
          if (widget.filter.shows(MediaKind.series))
            catalog.loadRow(
              kind: MediaKind.series,
              url: Endpoints.discoverSeriesForTasteUrl(
                settings.appLanguage,
                languages: langs,
                genreIds: genres,
              ),
              settings: settings,
              dependencies: deps,
            ),
        ];
        final results = await Future.wait(futures);
        loaded = interleave(results).toList(growable: false);
      }
    } catch (_) {
      loaded = const <MediaItem>[];
    }
    sw.stop();
    debugPrint(
      '[HomePerf] ForYou loaded ${loaded.length} items in ${sw.elapsedMilliseconds}ms',
    );
    if (widget.loader == null && loaded.isNotEmpty) {
      _sessionCache[key] = loaded;
    }
    if (!mounted) return;
    setState(() {
      _items = loaded;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.profile.hasProfile) return const SizedBox.shrink();
    final filtered = _items
        .where(
          (item) =>
              !widget.profile.watchedKeys.contains('${item.kind.name}:${item.id}'),
        )
        .take(20)
        .toList(growable: false);
    if (!_loading && filtered.isEmpty) return const SizedBox.shrink();
    final width = posterWidth(context);
    final height = width / PosterCard.aspectRatio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SectionHeader(title: 'For You'),
        SizedBox(
          height: height,
          child: _loading && filtered.isEmpty
              ? ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                  itemCount: 4,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, __) => SkeletonBlock(
                    width: width,
                    height: height,
                    radius: AppRadii.card,
                  ),
                )
              : ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) => PosterCard(
              item: filtered[index],
              width: width,
            ),
          ),
        ),
      ],
    );
  }
}
