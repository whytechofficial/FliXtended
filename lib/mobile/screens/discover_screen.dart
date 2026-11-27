import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/catalog_controller.dart';
import '../../catalog/discover_query.dart';
import '../../catalog/media_item.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/common_widgets.dart' show appStreamingServices;
import '../../widgets/liquid_glass.dart';
import '../app/mobile_tabs.dart';
import '../widgets/page_kit.dart';
import 'collection_screen.dart';

/// Browse with filters: FlixQuest's Discover for movies or series, laid out
/// as choices to tap rather than form controls, with a button that says how
/// many titles the choices find.
///
/// Each kind keeps its own choices, so switching between them and back
/// loses nothing; so does coming back from the results.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    this.openResults,
    this.countResults,
    this.loadCountries,
    super.key,
  });

  /// Shows the results; the paged grid by default.
  final void Function(BuildContext context, MediaCollection results)?
      openResults;

  /// How many titles a request finds; TMDB's count by default.
  final DiscoverCounter? countResults;

  /// The countries to search; TMDB's list by default.
  final DiscoverCountryLoader? loadCountries;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final Map<MediaKind, DiscoverQuery> _queries = <MediaKind, DiscoverQuery>{
    MediaKind.movie: DiscoverQuery(MediaKind.movie),
    MediaKind.series: DiscoverQuery(MediaKind.series),
  };
  MediaKind _kind = MediaKind.movie;

  /// What each set of choices finds, by request; kept so going back to a
  /// set of choices shows its count at once.
  final Map<String, int?> _counts = <String, int?>{};
  Timer? _countTimer;
  bool _started = false;

  /// Every country, once TMDB names them; the popular ones until then.
  late Future<List<DiscoverCountry>> _allCountries;
  List<DiscoverCountry> _countries = DiscoverQuery.featuredCountries;

  DiscoverQuery get _query => _queries[_kind]!;

  String get _url {
    final settings = context.read<SettingsProvider>();
    return _query.url(settings.appLanguage, includeAdult: settings.isAdult);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _count();
      _loadCountries();
    }
  }

  void _loadCountries() {
    final language = context.read<SettingsProvider>().appLanguage;
    final load = widget.loadCountries ??
        (language) => fetchDiscoverCountries(
              language,
              proxyUrl: context.read<AppDependencyProvider>().tmdbProxy,
            );
    _allCountries = load(language);
    _allCountries.then((countries) {
      if (mounted) setState(() => _countries = countries);
    });
  }

  /// [code]'s country, named in the app's language when TMDB has said.
  DiscoverCountry _country(String code) =>
      _countries.where((country) => country.code == code).firstOrNull ??
      DiscoverQuery.featuredCountries
          .where((country) => country.code == code)
          .firstOrNull ??
      (code: code, name: code, englishName: code);

  /// Those chosen from the search first, so they stay in view, then the
  /// popular ones.
  List<DiscoverCountry> _countryChoices(DiscoverQuery query) {
    final featured = <String>{
      for (final country in DiscoverQuery.featuredCountries) country.code,
    };
    return <DiscoverCountry>[
      for (final code in query.countries)
        if (!featured.contains(code)) _country(code),
      for (final code in featured) _country(code),
    ];
  }

  Future<void> _searchCountries() {
    final query = _query;
    return showAppSheet<void>(
      context,
      builder: (_) => _CountrySheet(
        countries: _allCountries,
        selected: query.countries,
        onToggle: (code) => _toggle(query.countries, code),
      ),
    );
  }

  @override
  void dispose() {
    _countTimer?.cancel();
    super.dispose();
  }

  void _change(void Function(DiscoverQuery query) edit) {
    HapticFeedback.selectionClick();
    setState(() => edit(_query));
    _count();
  }

  void _toggle(Set<String> values, String value) => _change(
        (_) =>
            values.contains(value) ? values.remove(value) : values.add(value),
      );

  void _switchKind(MediaKind kind) {
    if (kind == _kind) return;
    HapticFeedback.selectionClick();
    setState(() => _kind = kind);
    _count();
  }

  /// Asks, once the choices settle, how many titles they find. Each answer
  /// is filed under its own request, so a late one can't label the wrong
  /// choices.
  void _count() {
    _countTimer?.cancel();
    final url = _url;
    if (_counts.containsKey(url)) return;
    final counter = widget.countResults ??
        (url) {
          final settings = context.read<SettingsProvider>();
          final dependencies = context.read<AppDependencyProvider>();
          return fetchDiscoverTotal(
            url,
            proxyEnabled: settings.enableProxy,
            proxyUrl: dependencies.tmdbProxy,
          );
        };
    _countTimer = Timer(const Duration(milliseconds: 450), () async {
      final count = await counter(url);
      if (mounted) setState(() => _counts[url] = count);
    });
  }

  void _showResults() {
    final query = _query;
    final movie = query.kind == MediaKind.movie;
    final results = const CatalogController().listCollection(
      id: 'discover-${query.kind.name}-${query.url('')}',
      kind: query.kind,
      url: _url,
      title: tr(movie ? 'discover_movies' : 'discover_tv_series'),
      kicker: tr('browse_with_filters').toUpperCase(),
      settings: context.read<SettingsProvider>(),
      dependencies: context.read<AppDependencyProvider>(),
      // The placements the old Discover results pages reported.
      adPlacement: movie ? 'discover_movies' : 'discover_tv',
    );
    final open = widget.openResults;
    if (open != null) return open(context, results);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CollectionScreen(collection: results),
      ),
    );
  }

  String _ratingsLabel(int threshold) => tr(
        'ratings_at_least',
        namedArgs: <String, String>{
          'n': NumberFormat.compact(
            locale: Localizations.maybeLocaleOf(context)?.toLanguageTag(),
          ).format(threshold),
        },
      );

  /// The choices made, each with a way to take it back.
  List<(String, VoidCallback)> _active(DiscoverQuery query) {
    String genreName(String id) => tr(
          query.genreOptions.firstWhere((genre) => genre.value == id).label,
        );
    String serviceName(String id) => DiscoverQuery.services
        .firstWhere((service) => service.value == id)
        .label;
    return <(String, VoidCallback)>[
      for (final id in query.genres)
        (genreName(id), () => _toggle(query.genres, id)),
      for (final code in query.countries)
        (
          _countryLabel(_country(code)),
          () => _toggle(query.countries, code),
        ),
      for (final id in query.providers)
        (serviceName(id), () => _toggle(query.providers, id)),
      if (query.year.isNotEmpty)
        (query.year, () => _change((query) => query.year = '')),
      if (query.minimumRatings > 0)
        (
          _ratingsLabel(query.minimumRatings),
          () => _change((query) => query.minimumRatings = 0),
        ),
      if (query.kind == MediaKind.series && query.status != 0)
        (
          tr(DiscoverQuery.seriesStatuses[query.status].label),
          () => _change((query) => query.status = 0),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final query = _query;
    final movie = query.kind == MediaKind.movie;
    final active = _active(query);
    final url = _url;
    final changed = active.isNotEmpty || query.sort != 0;

    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        top: true,
        bottom: false,
        // Beta109 problem 3: the heading floats over the scrolling
        // filters with a transparent band — it carries its own solid
        // fill, and the sections run under it and show through around
        // it, instead of being cut off at a hard edge below it. The
        // scroll view's leading spacer clears the floating heading, so
        // the first section sits exactly where it did. Beta114 item 1:
        // ONLY the heading floats now — the Movies/Series rail moved
        // into the scrolling content (the first sliver, below) and
        // scrolls away with the filters.
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CustomScrollView(
              // As a tab, pressing Discover again takes the choices to the top.
              controller: MobileTabScope.maybeOf(context)
                  ?.scrollController(MobileTab.discover),
              slivers: <Widget>[
                // The floating block's height: header (8 + 56) only.
                // Beta114 item 1: the rail is no longer in the
                // floating block — it is the next sliver, so at rest
                // the layout reads exactly as before (heading, 28 gap,
                // rail, 8 gap, sections) and the rail scrolls away
                // with the content.
                const SliverToBoxAdapter(
                  child: SizedBox(height: 8.0 + 56.0),
                ),
                // Beta114 item 1: the Movies/Series control is the
                // first thing in the scrolling content, not a floating
                // one — it scrolls away while the heading stays pinned.
                // Same size and position as it had floating (240 dp at
                // most, centred, 28 dp below the heading, 8 dp above
                // the sections), so at rest nothing moves.
                SliverToBoxAdapter(
                  child: Column(
                    children: <Widget>[
                      const SizedBox(height: 28),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: SegmentSwitch<MediaKind>(
                            railHeight: 48,
                            // No vertical inset: the segments stay 48 dp
                            // tall, the tap-target floor, on the rail.
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 2),
                            segments: <Segment<MediaKind>>[
                              Segment(
                                MediaKind.movie,
                                tr('movies'),
                                icon: PhosphorIcons.filmSlate(),
                              ),
                              Segment(
                                MediaKind.series,
                                tr('series'),
                                icon: PhosphorIcons.television(),
                              ),
                            ],
                            selected: _kind,
                            onChanged: _switchKind,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
                if (active.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.only(top: AppSpace.sm),
                    sliver: SliverToBoxAdapter(
                      child: _ActiveFilters(filters: active),
                    ),
                  ),
                // Beta112 item 2: the sections sit closer to the rail
                // (12 dp, was 20) so the rail reads near the Sort By
                // pills below it.
                SliverPadding(
                  padding: const EdgeInsets.only(top: AppSpace.md),
                  sliver: SliverList.list(
                    children: <Widget>[
                      _Section(
                        title: tr('sort_by'),
                        child: _SortGrid(
                          selected: query.sort,
                          onSelect: (index) =>
                              _change((query) => query.sort = index),
                        ),
                      ),
                      _Section(
                        title: tr('genres'),
                        child: Wrap(
                          spacing: AppSpace.sm,
                          runSpacing: 0,
                          children: <Widget>[
                            for (final genre in query.genreOptions)
                              TogglePill(
                                label: tr(genre.label),
                                selected: query.genres.contains(genre.value),
                                onTap: () =>
                                    _toggle(query.genres, genre.value),
                              ),
                          ],
                        ),
                      ),
                      _Section(
                        title: tr('country'),
                        child: Wrap(
                          spacing: AppSpace.sm,
                          runSpacing: 0,
                          children: <Widget>[
                            for (final country in _countryChoices(query))
                              TogglePill(
                                label: _countryLabel(country),
                                selected:
                                    query.countries.contains(country.code),
                                onTap: () =>
                                    _toggle(query.countries, country.code),
                              ),
                            _MorePill(
                              label: tr('more_countries'),
                              onTap: _searchCountries,
                            ),
                          ],
                        ),
                      ),
                      _Section(
                        title: tr('streaming_on'),
                        child: _ServiceGrid(
                          selected: query.providers,
                          onToggle: (id) => _toggle(query.providers, id),
                        ),
                      ),
                      _Section(
                        title: tr('year'),
                        padded: false,
                        child: _YearRail(
                          selected: query.year,
                          onSelect: (year) =>
                              _change((query) => query.year = year),
                        ),
                      ),
                      _Section(
                        title: tr('minimum_ratings'),
                        child: Wrap(
                          spacing: AppSpace.sm,
                          runSpacing: 0,
                          children: <Widget>[
                            for (final threshold
                                in DiscoverQuery.ratingThresholds)
                              TogglePill(
                                label: threshold == 0
                                    ? tr('any')
                                    : _ratingsLabel(threshold),
                                selected: query.minimumRatings == threshold,
                                onTap: () => _change(
                                  (query) => query.minimumRatings = threshold,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (!movie)
                        _Section(
                          title: tr('tv_series_status'),
                          child: Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: 0,
                            children: <Widget>[
                              for (var i = 0;
                                  i < DiscoverQuery.seriesStatuses.length;
                                  i++)
                                TogglePill(
                                  label: tr(
                                      DiscoverQuery.seriesStatuses[i].label),
                                  selected: query.status == i,
                                  onTap: () =>
                                      _change((query) => query.status = i),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            // Beta109 problem 3: the floating block — the heading
            // only, pinned at the top over the scrolling sections.
            // Beta114 item 1: the rail left the block and scrolls
            // with the content, so the scrim covers the heading
            // alone (8 + 56).
            // Beta111 item 3: the heading is back in its pill (see
            // below), so the same subtle top-gradient scrim as New &
            // Hot sits behind the block and keeps it readable while
            // sections scroll under it.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 8.0 + 56.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      palette.page.withValues(alpha: 0.55),
                      palette.page.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Column(
                children: <Widget>[
                  // Beta111 item 3: the heading is BACK in a pill —
                  // the big heading in a pill, with majestic hierarchy
                  // over the screen. This reverses beta110 item 4
                  // (heading out of the pill as big bare text): Aadil
                  // judged it on-device and wants the pill after all.
                  // The 56 dp / 20 sp pill is the beta109 problem 5
                  // size. Beta113 item 2: the pill is the New & Hot
                  // wide pill — stretched across the middle slot, with
                  // equal space on both sides — and it SHRINKS when a
                  // filter is chosen: the Clear All pill appears in the
                  // freed space on the right. Nothing chosen yet, the
                  // trailing slot is a 40 dp balancing spacer (the same
                  // width as the leading back button / spacer), so the
                  // pill sits centred on the screen — beta112's
                  // laid-out-while-hidden Clear All made the right slot
                  // wider than the left and the heading looked
                  // off-centre on-device. The size animates (200 ms)
                  // with the fade (160 ms).
                  Padding(
                    padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, 0),
                    child: SizedBox(
                      height: 56,
                      child: GlassHeaderRow(
                        glass: true,
                        title: tr('browse_with_filters'),
                        titleHeight: 56,
                        titleFontSize: 20,
                        leading: Navigator.of(context).canPop()
                            ? const GlassBackButton(size: 40)
                            : const SizedBox(width: 40),
                        trailing: AnimatedOpacity(
                          duration: const Duration(milliseconds: 160),
                          opacity: changed ? 1 : 0,
                          child: AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            alignment: Alignment.centerRight,
                            child: changed
                                ? GlassChip(
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: changed
                                    ? () => _change((query) => query.clear())
                                    : null,
                                // Full title-pill height, so the pill is a 48 dp
                                // tap target when it is shown.
                                child: SizedBox(
                                  height: 48,
                                  child: Center(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                      ),
                                      child: Text(
                                        tr('clear_all'),
                                        style: AppType.cardTitle.copyWith(
                                          fontSize: 13,
                                          color: palette.foreground,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                                : const SizedBox(width: 40),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Beta114 item 1: the Movies/Series rail is no
                  // longer here — it scrolls with the content (the
                  // first sliver above). This floating column holds
                  // the heading pill alone, so only the heading
                  // floats. The rail's old spot (28 gap, 48 rail,
                  // 8 gap) now lives in the scroll view, in the
                  // same place at rest.
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _ShowResultsBar(
        counting: !_counts.containsKey(url),
        count: _counts[url],
        onShow: _showResults,
      ),
    );
  }
}

/// A country's flag, where it has one, before its name.
String _countryLabel(DiscoverCountry country) {
  final flag = DiscoverQuery.flag(country.code);
  return flag == null ? country.name : '$flag  ${country.name}';
}

/// Opens the search over every country: a soft pill with a magnifier,
/// after the popular ones.
class _MorePill extends StatelessWidget {
  const _MorePill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Material(
              color: Colors.transparent,
              shape: StadiumBorder(side: BorderSide(color: palette.hairline)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 15, 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        PhosphorIcons.magnifyingGlass(),
                        size: 15,
                        color: palette.foreground,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: AppType.cardTitle.copyWith(
                          fontSize: 14,
                          color: palette.foreground,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Every country, to search by name: the popular ones first, then the rest
/// A to Z. Each tap takes effect at once, so the count behind keeps up.
class _CountrySheet extends StatefulWidget {
  const _CountrySheet({
    required this.countries,
    required this.selected,
    required this.onToggle,
  });

  final Future<List<DiscoverCountry>> countries;

  /// The codes chosen; [onToggle] changes them.
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  final TextEditingController _search = TextEditingController();
  String _needle = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(String code) {
    widget.onToggle(code);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return FractionallySizedBox(
      heightFactor: .9,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
              child: SearchPill(
                controller: _search,
                hint: tr('search_countries'),
                onChanged: (text) => setState(() => _needle = text),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<DiscoverCountry>>(
                future: widget.countries,
                initialData: DiscoverQuery.featuredCountries,
                builder: (context, snapshot) {
                  final all = snapshot.data ?? DiscoverQuery.featuredCountries;
                  final searching = _needle.trim().isNotEmpty;
                  final matches = DiscoverQuery.matchCountries(all, _needle);
                  final featured = <DiscoverCountry>[
                    for (final popular in DiscoverQuery.featuredCountries)
                      all
                              .where((country) => country.code == popular.code)
                              .firstOrNull ??
                          popular,
                  ];
                  // Until the whole list arrives, the popular ones are all
                  // there is: no need to list them twice.
                  final everyCountry =
                      all.length > featured.length ? all : <DiscoverCountry>[];
                  final rows = <Object>[
                    if (searching)
                      ...matches
                    else ...<Object>[
                      tr('popular_countries'),
                      ...featured,
                      if (everyCountry.isNotEmpty) ...<Object>[
                        tr('all_countries'),
                        ...everyCountry,
                      ],
                    ],
                  ];
                  if (rows.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(AppSpace.xxl),
                      child: Text(
                        tr('no_countries_match'),
                        textAlign: TextAlign.center,
                        style: AppType.body.copyWith(color: palette.mutedText),
                      ),
                    );
                  }
                  return ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.only(
                      bottom:
                          MediaQuery.paddingOf(context).bottom + AppSpace.lg,
                    ),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      if (row is String) {
                        return KickerHeading(
                          row,
                          padding: EdgeInsetsDirectional.fromSTEB(
                            gutter,
                            AppSpace.lg,
                            gutter,
                            AppSpace.xs,
                          ),
                        );
                      }
                      final country = row as DiscoverCountry;
                      final selected = widget.selected.contains(country.code);
                      return _CountryRow(
                        country: country,
                        selected: selected,
                        onTap: () => _toggle(country.code),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountryRow extends StatelessWidget {
  const _CountryRow({
    required this.country,
    required this.selected,
    required this.onTap,
  });

  final DiscoverCountry country;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final flag = DiscoverQuery.flag(country.code);
    // The English name too, when the app's language names it otherwise.
    final english =
        country.englishName != country.name ? country.englishName : null;
    return Semantics(
      selected: selected,
      child: ListRow(
        label: country.name,
        subtitle: english,
        leading: SizedBox(
          width: 28,
          child: flag == null
              ? Icon(
                  PhosphorIcons.globeHemisphereWest(),
                  size: 22,
                  color: palette.mutedText,
                )
              : Text(
                  flag,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, height: 1.1),
                ),
        ),
        trailing: AnimatedSwitcher(
          duration: const Duration(milliseconds: 140),
          child: selected
              ? Container(
                  key: const ValueKey<bool>(true),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: palette.focusFill,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    PhosphorIcons.check(PhosphorIconsStyle.bold),
                    size: 14,
                    color: palette.onFocus,
                  ),
                )
              : Container(
                  key: const ValueKey<bool>(false),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.hairline, width: 1.5),
                  ),
                ),
        ),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
      ),
    );
  }
}

/// The choices made so far, each with an × to take it back.
class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.filters});

  final List<(String, VoidCallback)> filters;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: filters.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) {
          final (label, remove) = filters[index];
          return Semantics(
            button: true,
            label: label,
            onTap: remove,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: remove,
              child: Center(
                child: GlassChip(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadii.chip),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: remove,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          14,
                          9,
                          10,
                          9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              label,
                              style: AppType.cardTitle.copyWith(
                                fontSize: 13,
                                color: palette.foreground,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              PhosphorIcons.x(),
                              size: 13,
                              color: palette.mutedText,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.child,
    this.padded = true,
  });

  final String title;
  final Widget child;

  /// Whether [child] sits within the page's margins; a rail that scrolls
  /// to the edges doesn't.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Semantics(
              header: true,
              child: Text(
                title.toUpperCase(),
                style: AppType.kicker.copyWith(color: palette.mutedText),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          if (padded)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: child,
            )
          else
            child,
        ],
      ),
    );
  }
}

/// The four orders as glass pills, each with a mark for what it does.
/// The row carries the pill's full height and centres itself in it:
/// LiquidGlass lays its child in a Stack, so a shrink-wrapped row would
/// sit at the top of the pill instead of in its middle (the ChoicePill
/// fix, applied here too).
class _SortGrid extends StatelessWidget {
  const _SortGrid({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final options = <(String, IconData)>[
      ('most_popular', PhosphorIcons.fire()),
      ('least_popular', PhosphorIcons.trendDown()),
      ('highest_rated', PhosphorIcons.star()),
      ('lowest_rated', PhosphorIcons.starHalf()),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - AppSpace.sm) / 2;
        return Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: <Widget>[
            for (var i = 0; i < options.length; i++)
              SizedBox(
                width: width,
                height: 56,
                child: Semantics(
                  button: true,
                  selected: i == selected,
                  child: GlassChip(
                    selected: i == selected,
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onSelect(i),
                        child: SizedBox(
                          height: 56,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: <Widget>[
                                  Icon(
                                    options[i].$2,
                                    size: 20,
                                    color: i == selected
                                        ? LiquidGlass.onSolidGold
                                        : palette.secondaryText,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      tr(options[i].$1),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.cardTitle.copyWith(
                                        // Beta108 item 2: a selected
                                        // option is solid gold, so its
                                        // label goes dark on it.
                                        color: i == selected
                                            ? LiquidGlass.onSolidGold
                                            : palette.foreground,
                                        // Figtree sits low in its line; even
                                        // leading centres the glyphs on the
                                        // icon's line instead of below it.
                                        leadingDistribution:
                                            TextLeadingDistribution.even,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The services as their logos in glass pills; a chosen one gets a gold
/// tint and a check.
class _ServiceGrid extends StatelessWidget {
  const _ServiceGrid({required this.selected, required this.onToggle});

  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet;
    final columns = wide ? 5 : 3;
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 10.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: <Widget>[
            for (final service in DiscoverQuery.services)
              _ServiceTile(
                width: width,
                name: service.label,
                logo: appStreamingServices
                    .where((known) => known.name == service.label)
                    .firstOrNull
                    ?.imagePath,
                selected: selected.contains(service.value),
                onTap: () => onToggle(service.value),
              ),
          ],
        );
      },
    );
  }
}

/// How one service's logo is drawn in its pill: the mark's own box
/// inside the square canvas, as fractions measured off the asset, and a
/// filter where the asset can't sit on dark glass as it is. Every mark
/// is centred in its canvas, so the box centres it in the pill too.
///
/// - Netflix's N is tall and narrow; Prime Video, Apple TV+ and iTunes
///   are square app icons; Hulu's h is tall; YouTube and Peacock are
///   wider than tall.
/// - Disney+ and Max are wordmarks cut out of a black tile: the tile's
///   own alpha inverted, in white ([_holeToWhite]); the box is the
///   wordmark, so the tile itself never shows.
/// - Paramount+ is a black mark on a white tile: its brightness
///   inverted, in white ([_inkToWhite]); the Paramount script stays a
///   knockout in the mountain, as on the tile.
/// - Apple TV+ is a black mark on transparency: re-inked white
///   ([_blackToWhite]), outline and all.
/// - Peacock keeps its colours: its feathers read on glass, but the
///   black NBC wordmark under them goes faint on dark glass — there is
///   no light variant of the asset, and re-inking it would kill the
///   feathers, so that wordmark is the one known weak spot.
const _logoStyles = <String, _LogoStyle>{
  'assets/images/netflix.png': _LogoStyle(0.219, 0, 0.781, 1),
  'assets/images/amazon_prime.png': _LogoStyle(0.125, 0.125, 0.875, 0.875),
  'assets/images/disney_plus.png':
      _LogoStyle(0.15, 0.29, 0.85, 0.69, _holeToWhite),
  'assets/images/hulu.png': _LogoStyle(0.125, 0, 0.875, 1),
  'assets/images/hbo_max.png':
      _LogoStyle(0.225, 0.325, 0.775, 0.675, _holeToWhite),
  'assets/images/apple_tv.png':
      _LogoStyle(0.08, 0.08, 0.92, 0.92, _blackToWhite),
  'assets/images/peacock.png': _LogoStyle(0.055, 0.12, 0.95, 0.88),
  'assets/images/itunes.png': _LogoStyle(0.083, 0.083, 0.917, 0.917),
  'assets/images/youtube.png': _LogoStyle(0.083, 0.188, 0.919, 0.813),
  'assets/images/paramount.png':
      _LogoStyle(0.016, 0.094, 0.982, 0.904, _inkToWhite),
};

/// A white mark out of a black tile whose logo is a hole in it
/// (Disney+, Max): the tile's own alpha inverted, in white. Each
/// channel is 255 minus the source alpha, which is also the
/// premultiplied form of that white — so the anti-aliased edges stay
/// clean instead of fringing.
const _holeToWhite = ColorFilter.matrix(<double>[
  0,
  0,
  0,
  -1,
  255,
  0,
  0,
  0,
  -1,
  255,
  0,
  0,
  0,
  -1,
  255,
  0,
  0,
  0,
  -1,
  255,
]);

/// A white mark out of a black mark on a white tile (Paramount+):
/// each channel is 255 minus the pixel's brightness, again in
/// premultiplied form.
const _inkToWhite = ColorFilter.matrix(<double>[
  -1 / 3,
  -1 / 3,
  -1 / 3,
  0,
  255,
  -1 / 3,
  -1 / 3,
  -1 / 3,
  0,
  255,
  -1 / 3,
  -1 / 3,
  -1 / 3,
  0,
  255,
  -1 / 3,
  -1 / 3,
  -1 / 3,
  0,
  255,
]);

/// A white mark out of a black mark on transparency (Apple TV+).
const _blackToWhite = ColorFilter.mode(Colors.white, BlendMode.srcIn);

class _LogoStyle {
  const _LogoStyle(this.left, this.top, this.right, this.bottom, [this.filter]);

  /// The mark's box inside the square canvas, as fractions.
  final double left;
  final double top;
  final double right;
  final double bottom;

  /// How the asset is re-inked for dark glass, if it needs it.
  final ColorFilter? filter;

  double get aspect => (right - left) / (bottom - top);
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
}

/// One service's mark, cropped to the mark itself and drawn at
/// [height]: a wide wordmark and a tall N both fill the pill's height
/// instead of shrinking to their canvas. The [OverflowBox] centres the
/// canvas on the mark, and the [ClipRect] cuts the rest away — the
/// tile and the margins around it never show.
class _ServiceLogo extends StatelessWidget {
  const _ServiceLogo({required this.asset, required this.height});

  final String asset;
  final double height;

  @override
  Widget build(BuildContext context) {
    final style = _logoStyles[asset] ?? const _LogoStyle(0, 0, 1, 1);
    final width = height * style.aspect;
    final canvas = width / (style.right - style.left);
    final image = Image.asset(
      asset,
      width: canvas,
      height: canvas,
      fit: BoxFit.fill,
    );
    final filter = style.filter;
    final marked = filter == null
        ? image
        : ColorFiltered(colorFilter: filter, child: image);
    return SizedBox(
      width: width,
      height: height,
      child: ClipRect(
        child: OverflowBox(
          maxWidth: canvas,
          maxHeight: canvas,
          alignment: Alignment(
            style.centerX * 2 - 1,
            style.centerY * 2 - 1,
          ),
          child: marked,
        ),
      ),
    );
  }
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.width,
    required this.name,
    required this.logo,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final String name;
  final String? logo;
  final bool selected;
  final VoidCallback onTap;

  static const _height = 56.0;
  static const _logoHeight = 36.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final logo = this.logo;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: _height,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                child: GlassChip(
                  selected: selected,
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onTap,
                      child: SizedBox(
                        height: _height,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                            ),
                            child: logo == null
                                ? Text(
                                    name,
                                    textAlign: TextAlign.center,
                                    style: AppType.cardTitle.copyWith(
                                      // Beta108 item 2: a selected
                                      // service is solid gold, so a
                                      // text name goes dark on it.
                                      // A logo image is untouched.
                                      color: selected
                                          ? LiquidGlass.onSolidGold
                                          : palette.foreground,
                                    ),
                                  )
                                : _ServiceLogo(
                                    asset: logo,
                                    height: _logoHeight,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (name.endsWith('Kids'))
                PositionedDirectional(
                  start: 10,
                  bottom: 6,
                  child: Text(
                    'KIDS',
                    style: TextStyle(
                      // Beta108 item 2: dark on the solid gold when
                      // this service is selected, like the name.
                      color: selected
                          ? LiquidGlass.onSolidGold
                          : palette.foreground,
                      fontFamily: AppType.bold,
                      fontSize: 9,
                      height: 1,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              if (selected)
                PositionedDirectional(
                  // Straddling the pill's top corner, so it never
                  // covers a wide wordmark on a narrow phone.
                  top: -5,
                  end: 0,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: LiquidGlass.accentOf(context),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: palette.page,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      PhosphorIcons.check(PhosphorIconsStyle.bold),
                      size: 11,
                      color: const Color(0xFF141516),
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

/// Any, then this year back to 1950, as a rail to swipe along.
class _YearRail extends StatelessWidget {
  const _YearRail({required this.selected, required this.onSelect});

  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final years = <String>['', ...DiscoverQuery.years()];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: years.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) {
          final year = years[index];
          return TogglePill(
            label: year.isEmpty ? tr('any') : year,
            selected: year == selected,
            onTap: () => onSelect(year),
          );
        },
      ),
    );
  }
}

/// The one action: show what the choices find, saying how much that is.
/// A gold-tinted glass pill — the old white fill is gone. Built here
/// rather than with [PillButton] because that button is a rounded rect,
/// not a pill.
class _ShowResultsBar extends StatelessWidget {
  const _ShowResultsBar({
    required this.counting,
    required this.count,
    required this.onShow,
  });

  final bool counting;
  final int? count;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final count = this.count;
    final none = !counting && count == 0;
    final label = none
        ? tr('no_titles_match')
        : count == null
            ? tr('show_results')
            : tr(
                'show_titles',
                namedArgs: <String, String>{
                  'n': NumberFormat.decimalPattern(
                    Localizations.maybeLocaleOf(context)?.toLanguageTag(),
                  ).format(count),
                },
              );
    final enabled = !none;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.page,
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: enabled ? 1 : .45,
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 12,
              tint: LiquidGlass.accentOf(context).withValues(alpha: 0.22),
              borderColor: LiquidGlass.accentOf(context).withValues(alpha: 0.5),
              // Beta115: the "Show titles" pill is frosted at the
              // pill standard when the toggle is on.
              glass: true,
              maxSigma: LiquidGlass.pillBlurSigma,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: enabled && !counting ? onShow : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 50),
                    child: Padding(
                      padding:
                          const EdgeInsetsDirectional.fromSTEB(14, 6, 16, 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (counting)
                            SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.foreground,
                              ),
                            )
                          else
                            Icon(
                              PhosphorIcons.arrowRight(),
                              size: 20,
                              color: palette.foreground,
                            ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppType.semiBold,
                                fontSize: 15,
                                height: 1.2,
                                color: palette.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
