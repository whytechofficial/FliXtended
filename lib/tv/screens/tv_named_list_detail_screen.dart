import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/title_details_source.dart';
import '../../constants/api_constants.dart';
import '../../constants/app_constants.dart';
import '../../functions/function.dart';
import '../../models/list_theme.dart';
import '../../models/named_list.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/named_lists_provider.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/franchise_cover.dart';
import '../app/tv_design.dart';
import '../models/tv_media_item.dart';
import '../widgets/tv_content_grid.dart';
import '../widgets/tv_dialog.dart';
import '../widgets/tv_media_card.dart';
import '../widgets/tv_pill_button.dart';
import '../widgets/tv_state_panel.dart';

/// A TMDB image path as a URL, through the same proxy and quality
/// settings the cards use; null when there is no path to show.
String? _tvImageUrl(
  BuildContext context,
  String? path, {
  String size = 'w342',
}) {
  if (path == null || path.isEmpty) return null;
  final settings = context.watch<SettingsProvider>();
  final proxy = context.watch<AppDependencyProvider>().tmdbProxy;
  return '${buildImageUrl(
    TMDB_BASE_IMAGE_URL,
    proxy,
    settings.enableProxy,
    context,
  )}$size$path';
}

/// A list's cover art in TV style (beta90 item 9): the same cover kinds
/// the phone shows — a chosen poster or person photo, a live 2x2 collage
/// of the first four posters (or the next four for the second collage),
/// a themed first poster, or a gallery file — else the first poster,
/// else a quiet panel with a list mark. No glass: a plain raised panel,
/// and a live layout rather than a baked bitmap, so the cover follows
/// the list's current titles.
class _TvListCover extends StatelessWidget {
  const _TvListCover({required this.list});

  final NamedList list;

  @override
  Widget build(BuildContext context) {
    final palette = TvPalette.of(context);
    final kind = list.coverKind;
    final first = list.items.isEmpty ? null : list.items.first;
    final fallback = ColoredBox(
      color: palette.raisedSurface,
      child: Center(
        child: Icon(
          PhosphorIcons.listDashes(),
          color: palette.mutedText,
          size: 40,
        ),
      ),
    );
    final Widget art;
    if (kind == NamedList.coverKindCollage ||
        kind == NamedList.coverKindCollage2) {
      art = _TvListCollage(
        list: list,
        start: kind == NamedList.coverKindCollage2 ? 4 : 0,
      );
    } else if (kind == NamedList.coverKindFile) {
      final path = list.coverValue;
      final file = path == null || path.isEmpty ? null : File(path);
      // A stored file that is gone (gallery copy removed, reinstall)
      // falls through to the default poster rather than a blank cover.
      art = file != null && file.existsSync()
          ? Image.file(file, fit: BoxFit.cover)
          : _TvPosterArt(path: first?.posterPath, fallback: fallback);
    } else if (kind == NamedList.coverKindPoster && list.coverValue != null) {
      art = _TvPosterArt(path: list.coverValue, fallback: fallback);
    } else if (kind == NamedList.coverKindPerson && list.coverValue != null) {
      art = _TvPosterArt(
        path: list.coverValue,
        size: 'w185',
        fallback: fallback,
      );
    } else if (kind == NamedList.coverKindThemed) {
      art = _TvThemedArt(list: list, fallback: fallback);
    } else if (kind == NamedList.coverKindFranchise) {
      // Beta91 item 7: the franchise cover is a drawn mark, not a
      // poster — the same black thumbnail the phone shows, TV style.
      final theme = ListTheme.byId(list.coverValue) ??
          ListTheme.detectFranchiseForCover(
            list.name,
            list.items.map((item) => item.title),
          );
      art = theme == null
          ? _TvPosterArt(path: first?.posterPath, fallback: fallback)
          : FranchiseCoverArt(theme: theme);
    } else {
      art = _TvPosterArt(path: first?.posterPath, fallback: fallback);
    }
    return AspectRatio(
      aspectRatio: TvMediaCard.artworkAspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(TvDesign.cardRadius),
        child: art,
      ),
    );
  }
}

/// One TMDB poster path as an image, or [fallback] when there is none.
class _TvPosterArt extends StatelessWidget {
  const _TvPosterArt({required this.path, required this.fallback, this.size});

  final String? path;
  final Widget fallback;
  final String? size;

  @override
  Widget build(BuildContext context) {
    final url = _tvImageUrl(context, path, size: size ?? 'w342');
    if (url == null) return fallback;
    return CachedNetworkImage(
      cacheManager: cacheProp(),
      imageUrl: url,
      fit: BoxFit.cover,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

/// The list's posters as a 2x2 grid, from [start] (0 is posters 1-4,
/// 4 is posters 5-8 for the second collage); short of four posters the
/// rest of the grid is a quiet panel.
class _TvListCollage extends StatelessWidget {
  const _TvListCollage({required this.list, this.start = 0});

  final NamedList list;
  final int start;

  @override
  Widget build(BuildContext context) {
    final palette = TvPalette.of(context);
    final posters = list.items
        .map((item) => item.posterPath)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .skip(start)
        .take(4)
        .toList(growable: false);
    Widget quadrant(int index) {
      if (index >= posters.length) {
        return ColoredBox(color: palette.raisedSurface);
      }
      return _TvPosterArt(
        path: posters[index],
        size: 'w185',
        fallback: ColoredBox(color: palette.raisedSurface),
      );
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: Row(
            children: <Widget>[
              Expanded(child: quadrant(0)),
              Expanded(child: quadrant(1)),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: <Widget>[
              Expanded(child: quadrant(2)),
              Expanded(child: quadrant(3)),
            ],
          ),
        ),
      ],
    );
  }
}

/// The themed cover: the first poster under a wash of the list's
/// keyword theme, so a Marvel list reads as Marvel at a glance. With
/// no theme for the title it is the plain first poster.
class _TvThemedArt extends StatelessWidget {
  const _TvThemedArt({required this.list, required this.fallback});

  final NamedList list;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final first = list.items.isEmpty ? null : list.items.first;
    if (first?.posterPath == null) return fallback;
    final theme = ListTheme.detect(list.name);
    final cover = _TvPosterArt(path: first!.posterPath, fallback: fallback);
    if (theme == null) return cover;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        cover,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                theme.primary.withValues(alpha: 0),
                theme.primary.withValues(alpha: .38),
              ],
              stops: const <double>[.45, 1],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: theme.primary.withValues(alpha: .65),
              width: 1.5,
            ),
            borderRadius: BorderRadius.circular(TvDesign.cardRadius),
          ),
        ),
      ],
    );
  }
}

/// One named list on TV (beta90 item 9): its titles as a poster grid,
/// each opening its details page as everywhere else. Holding OK on a
/// title removes it from the list; Change cover opens the cover picker,
/// and Delete list removes the list itself (its titles stay).
class TvNamedListDetailScreen extends StatefulWidget {
  const TvNamedListDetailScreen({
    required this.listId,
    required this.onOpenMedia,
    super.key,
  });

  final String listId;
  final ValueChanged<TvMediaItem> onOpenMedia;

  @override
  State<TvNamedListDetailScreen> createState() =>
      _TvNamedListDetailScreenState();
}

class _TvNamedListDetailScreenState extends State<TvNamedListDetailScreen> {
  Future<void> _openCoverPicker(NamedList list) async {
    final previousFocus = FocusManager.instance.primaryFocus;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TvNamedListCoverScreen(list: list),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          previousFocus != null &&
          previousFocus.context != null &&
          previousFocus.canRequestFocus) {
        previousFocus.requestFocus();
      }
    });
  }

  Future<void> _confirmDelete(NamedList list) async {
    final confirmed = await showTvDialog<bool>(
      context: context,
      title: tr('delete_list'),
      content: Text(
        tr('delete_list_message', namedArgs: {'name': list.name}),
      ),
      actions: <TvDialogAction>[
        TvDialogAction(
          label: tr('delete'),
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        // The safe action takes focus, as on the other destructive
        // confirms: holding OK a beat too long must not delete the list.
        TvDialogAction(
          label: tr('cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await context.read<NamedListsProvider>().deleteList(list.id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _removeItem(NamedList list, TvMediaItem item) async {
    final confirmed = await showTvDialog<bool>(
      context: context,
      title: item.title,
      content: Text(
        tr('tv_remove_from_list_body', namedArgs: {'title': item.title}),
      ),
      actions: <TvDialogAction>[
        TvDialogAction(
          label: tr('remove'),
          isPrimary: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        TvDialogAction(
          label: tr('cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await context.read<NamedListsProvider>().removeFromList(
          list.id,
          item.kind,
          item.id,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('removed_from_list')),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final palette = TvPalette.of(context);
    final lists = context.watch<NamedListsProvider>();
    final list = lists.listById(widget.listId);
    return Scaffold(
      backgroundColor: palette.page,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final metrics = TvShellMetrics.fromConstraints(constraints);
          return Padding(
            padding: EdgeInsets.all(metrics.safeInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _Header(
                  kicker: tr('my_lists'),
                  title: list?.name ?? tr('my_lists'),
                  metrics: metrics,
                ),
                if (list != null) ...<Widget>[
                  SizedBox(height: metrics.compact ? 10 : 16),
                  Padding(
                    padding: const EdgeInsets.only(
                      left: TvDesign.focusOutset + 4,
                    ),
                    child: Row(
                      children: <Widget>[
                        TvPillButton(
                          label: tr('change_cover'),
                          icon: PhosphorIcons.image(),
                          onActivate: () => _openCoverPicker(list),
                        ),
                        const SizedBox(width: 12),
                        TvPillButton(
                          label: tr('delete_list'),
                          icon: PhosphorIcons.trash(),
                          onActivate: () => _confirmDelete(list),
                        ),
                        const SizedBox(width: 18),
                        Text(
                          list.items.length == 1
                              ? tr('list_count_one')
                              : tr(
                                  'list_count_many',
                                  namedArgs: <String, String>{
                                    'count': '${list.items.length}',
                                  },
                                ),
                          style: TextStyle(
                            color: palette.mutedText,
                            fontFamily: 'FigtreeSB',
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (list.description.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(
                        left: TvDesign.focusOutset + 4,
                      ),
                      child: Text(
                        list.description.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.mutedText,
                          fontSize: 15,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ],
                SizedBox(height: metrics.compact ? 10 : 18),
                Expanded(child: _buildBody(metrics, list)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildBody(TvShellMetrics metrics, NamedList? list) {
    if (list == null) {
      return TvStatePanel(
        title: tr('my_lists'),
        message: tr('list_not_found'),
        icon: PhosphorIcons.listDashes(),
      );
    }
    if (list.items.isEmpty) {
      return TvStatePanel(
        title: list.name,
        message: tr('list_is_empty'),
        icon: PhosphorIcons.listDashes(),
      );
    }
    final items =
        list.items.map((entry) => entry.toMediaItem()).toList(growable: false);
    return TvContentGrid<TvMediaItem>(
      scopeId: 'named-list-${list.id}',
      items: items,
      autofocus: true,
      itemId: (item) => item.stableId,
      semanticLabel: (item) => item.title,
      targetItemWidth: metrics.mediaCardWidth,
      itemAspectRatio: TvMediaCard.artworkAspectRatio,
      itemDetailsExtent: TvMediaCard.detailsHeight,
      itemBuilder: (_, item, width) => TvMediaCard(
        item: item,
        width: width,
        badge: TvMediaBadge.recencyOf(item),
      ),
      onItemActivated: widget.onOpenMedia,
      onItemMenu: (item) {
        _removeItem(list, item);
      },
    );
  }
}

/// The header shared by the list screens: a Back pill, then the kicker
/// and the title, as the collection screen's header does.
class _Header extends StatelessWidget {
  const _Header({
    required this.kicker,
    required this.title,
    required this.metrics,
  });

  final String kicker;
  final String title;
  final TvShellMetrics metrics;

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final palette = TvPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        TvPillButton(
          label: tr('player_back'),
          icon: PhosphorIcons.caretLeft(),
          onActivate: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 24),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                kicker.toUpperCase(),
                style: TextStyle(
                  color: colors.primary,
                  fontFamily: 'FigtreeSB',
                  fontSize: 12,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.foreground,
                  fontFamily: 'FigtreeBold',
                  fontSize: metrics.compact ? 30 : 38,
                  height: 1,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Change a list's cover on TV (beta90 item 9): the same choices the
/// phone's cover sheet offers, except a gallery image — there is no
/// gallery picker on TV. The suggested person is the person in the most
/// of the list's titles, directors and cast counted together, as on the
/// phone; a list with no usable credits simply has no suggestion.
class TvNamedListCoverScreen extends StatefulWidget {
  const TvNamedListCoverScreen({required this.list, super.key});

  final NamedList list;

  @override
  State<TvNamedListCoverScreen> createState() =>
      _TvNamedListCoverScreenState();
}

class _SuggestedPerson {
  const _SuggestedPerson({
    required this.name,
    required this.profilePath,
    required this.count,
    required this.role,
  });

  final String name;
  final String profilePath;
  final int count;

  /// "Director" or "Actor", for the line under the name.
  final String role;
}

class _TvNamedListCoverScreenState extends State<TvNamedListCoverScreen> {
  _SuggestedPerson? _person;
  bool _personLoading = true;
  bool _busy = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _loadSuggestion();
  }

  Future<void> _loadSuggestion() async {
    final items = widget.list.items;
    if (items.isEmpty) {
      if (mounted) setState(() => _personLoading = false);
      return;
    }
    try {
      final source = TmdbTitleDetailsSource(
        settings: context.read<SettingsProvider>(),
        dependencies: context.read<AppDependencyProvider>(),
      );
      final counts = <int, _SuggestedPerson>{};
      void count(
        int? id,
        String? name,
        String? profilePath,
        String role,
      ) {
        if (id == null || name == null || name.isEmpty) return;
        final previous = counts[id];
        counts[id] = _SuggestedPerson(
          name: name,
          profilePath: profilePath ?? previous?.profilePath ?? '',
          count: (previous?.count ?? 0) + 1,
          role: previous?.role ?? role,
        );
      }

      // Eight titles is enough to find the list's centre of gravity
      // without firing a request per title on a long list.
      for (final item in items.take(8)) {
        try {
          final credits = await source.credits(item.toMediaItem());
          for (final crew in credits.crew ?? const []) {
            if (crew.job != 'Director') continue;
            count(crew.id, crew.name, crew.profilePath, 'Director');
          }
          for (final cast in (credits.cast ?? const []).take(3)) {
            count(cast.id, cast.name, cast.profilePath, 'Actor');
          }
        } catch (_) {
          // One title's credits failing says nothing about the rest.
        }
      }
      _SuggestedPerson? best;
      for (final candidate in counts.values) {
        if (candidate.profilePath.isEmpty) continue;
        if (best == null || candidate.count > best.count) best = candidate;
      }
      if (mounted) {
        setState(() {
          _person = best;
          _personLoading = false;
        });
      }
    } catch (_) {
      // No TMDB access from here: the picker still offers posters,
      // the collages and the themed cover.
      if (mounted) setState(() => _personLoading = false);
    }
  }

  Future<void> _apply(String? kind, String? value) async {
    if (_busy) return;
    setState(() => _busy = true);
    final previous = widget.list;
    await context.read<NamedListsProvider>().setCover(
          previous.id,
          kind: kind,
          value: value,
        );
    // A replaced gallery file is deleted once the new cover has landed,
    // so stale copies never pile up in the app's documents folder.
    if (previous.coverKind == NamedList.coverKindFile &&
        previous.coverValue != null &&
        previous.coverValue != value) {
      try {
        await File(previous.coverValue!).delete();
      } catch (_) {}
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// One cover choice: the kind and value [NamedListsProvider.setCover]
  /// takes, the label and caption under its tile, and the list whose
  /// cover the tile previews.
  List<_CoverChoice> _choices(NamedList list) {
    final person = _person;
    final posters = list.items
        .where((item) => item.posterPath?.isNotEmpty == true)
        .toList(growable: false);
    final theme = ListTheme.detect(list.name);
    final franchise = ListTheme.detectFranchiseForCover(
      list.name,
      list.items.map((item) => item.title),
    );
    return <_CoverChoice>[
      if (person != null)
        _CoverChoice(
          kind: NamedList.coverKindPerson,
          value: person.profilePath,
          label: person.name,
          caption: person.role,
          preview: list.copyWith(
            coverKind: NamedList.coverKindPerson,
            coverValue: person.profilePath,
          ),
        ),
      if (franchise != null)
        _CoverChoice(
          kind: NamedList.coverKindFranchise,
          value: franchise.id,
          label: franchise.franchiseLabel,
          caption: franchise.displayName,
          preview: list.copyWith(
            coverKind: NamedList.coverKindFranchise,
            coverValue: franchise.id,
          ),
        ),
      if (posters.length >= 2)
        _CoverChoice(
          kind: NamedList.coverKindCollage,
          value: null,
          label: tr('cover_collage'),
          caption: tr('cover_collage_desc'),
          preview:
              list.copyWith(coverKind: NamedList.coverKindCollage),
        ),
      if (posters.length >= 6)
        _CoverChoice(
          kind: NamedList.coverKindCollage2,
          value: null,
          label: tr('cover_collage_2'),
          caption: tr('cover_collage_2_desc'),
          preview:
              list.copyWith(coverKind: NamedList.coverKindCollage2),
        ),
      if (theme != null)
        _CoverChoice(
          kind: NamedList.coverKindThemed,
          value: null,
          label: tr('cover_themed'),
          caption: theme.displayName,
          preview: list.copyWith(coverKind: NamedList.coverKindThemed),
        ),
      for (final item in posters)
        _CoverChoice(
          kind: NamedList.coverKindPoster,
          value: item.posterPath,
          label: item.title,
          preview: list.copyWith(
            coverKind: NamedList.coverKindPoster,
            coverValue: item.posterPath,
          ),
        ),
      if (list.hasCustomCover)
        _CoverChoice(
          kind: null,
          value: null,
          label: tr('cover_default'),
          preview: list.copyWith(clearCover: true),
        ),
    ];
  }

  /// Whether [choice] is the list's current cover: the kind matches,
  /// and the value matches when the kind carries one (a poster or a
  /// person; the collages and the themed cover carry none).
  static bool _isSelected(NamedList list, _CoverChoice choice) {
    if (list.coverKind != choice.kind) return false;
    if (choice.kind == null || choice.value == null) return true;
    return list.coverValue == choice.value;
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final palette = TvPalette.of(context);
    final lists = context.watch<NamedListsProvider>();
    // The list as it stands now: applying a cover pops this screen, but
    // a change made elsewhere still shows the current choice.
    final list = lists.listById(widget.list.id) ?? widget.list;
    final choices = _choices(list);
    return Scaffold(
      backgroundColor: palette.page,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final metrics = TvShellMetrics.fromConstraints(constraints);
          return Padding(
            padding: EdgeInsets.all(metrics.safeInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _Header(
                  kicker: list.name,
                  title: tr('change_cover'),
                  metrics: metrics,
                ),
                SizedBox(height: metrics.compact ? 10 : 18),
                Expanded(
                  child: choices.isEmpty && !_personLoading
                      ? TvStatePanel(
                          title: tr('change_cover'),
                          message: tr('list_is_empty'),
                          icon: PhosphorIcons.image(),
                        )
                      : TvContentGrid<_CoverChoice>(
                          scopeId: 'named-list-cover-${list.id}',
                          items: choices,
                          autofocus: true,
                          itemId: (choice) => choice.id,
                          semanticLabel: (choice) => choice.label,
                          targetItemWidth: metrics.mediaCardWidth,
                          itemAspectRatio: TvMediaCard.artworkAspectRatio,
                          itemDetailsExtent: 48,
                          itemBuilder: (_, choice, width) =>
                              _CoverChoiceCard(
                            choice: choice,
                            width: width,
                            selected: _isSelected(list, choice),
                          ),
                          onItemActivated: (choice) =>
                              _apply(choice.kind, choice.value),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CoverChoice {
  const _CoverChoice({
    required this.kind,
    required this.value,
    required this.label,
    required this.preview,
    this.caption,
  });

  final String? kind;
  final String? value;
  final String label;
  final String? caption;

  /// The list as it would look with this cover, for the tile's preview.
  final NamedList preview;

  String get id => '${kind ?? 'default'}:${value ?? ''}';
}

/// One cover choice as a poster tile with its label under it; the
/// current cover carries a gold edge and a check, as the phone's sheet
/// marks it with an accent edge.
class _CoverChoiceCard extends StatelessWidget {
  const _CoverChoiceCard({
    required this.choice,
    required this.width,
    required this.selected,
  });

  final _CoverChoice choice;
  final double width;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final palette = TvPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final caption = choice.caption;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // The cover carries its own poster aspect ratio; the gold
          // edge and check sit over it when it is the current cover.
          AspectRatio(
            aspectRatio: TvMediaCard.artworkAspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                _TvListCover(list: choice.preview),
                if (selected)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          TvDesign.cardRadius,
                        ),
                        border: Border.all(color: colors.primary, width: 3),
                      ),
                    ),
                  ),
                if (selected)
                  PositionedDirectional(
                    top: 6,
                    end: 6,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.primary,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          PhosphorIcons.check(PhosphorIconsStyle.bold),
                          size: 14,
                          color: palette.onFocus,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            choice.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? colors.primary : palette.foreground,
              fontFamily: 'FigtreeSB',
              fontSize: 15,
            ),
          ),
          if (caption != null)
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.mutedText, fontSize: 13),
            ),
        ],
      ),
    );
  }
}
