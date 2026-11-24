import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/title_details_source.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/list_theme.dart';
import '../../models/named_list.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/named_lists_provider.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/liquid_glass.dart';
import 'list_cards.dart';
import 'media_art.dart';
import 'page_kit.dart';
import 'poster_card.dart';

/// Change a named list's cover, like a playlist cover in Spotify or
/// YouTube Music (beta89 item 6): the default stays the first/latest
/// title's poster, and this sheet offers (a) a gallery image, (b) a
/// poster from the list's own titles, (c) app suggestions — a photo of
/// the person who turns up most across the list's titles (director or
/// actor, from TMDB credits the app already fetches) and a live 2x2
/// collage of the list's first four posters. The sheet itself is glass
/// ([showAppSheet]); the choice is saved per list through
/// [NamedListsProvider.setCover] and survives restarts (SQLite) and
/// sync (the cover rides the list's map).
Future<void> showChangeCoverSheet(BuildContext context, NamedList list) {
  return showAppSheet<void>(
    context,
    builder: (_) => _ChangeCoverSheet(list: list),
  );
}

/// One suggested person: the name to show under the photo, the TMDB
/// profile path for it, and how many of the list's titles they are in.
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

class _ChangeCoverSheet extends StatefulWidget {
  const _ChangeCoverSheet({required this.list});

  final NamedList list;

  @override
  State<_ChangeCoverSheet> createState() => _ChangeCoverSheetState();
}

class _ChangeCoverSheetState extends State<_ChangeCoverSheet> {
  _SuggestedPerson? _person;
  bool _personLoading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSuggestion();
  }

  /// The person in the most of the list's titles, directors and cast
  /// counted together: a Nolan list suggests Nolan, a Mohanlal list
  /// suggests Mohanlal. Credits fetch per title and fail on their own,
  /// so one bad title never sinks the suggestion; with no usable
  /// credits the section simply stays hidden.
  ///
  /// Beta90 item 19a — only suggest a person who appears in MOST of the
  /// sampled titles: count >= 2 AND count*2 >= sampled (sample = first
  /// 8). A Brendan Fraser list passes; a Robert Zemeckis who directed
  /// only 1 of 12 films fails, and the sheet falls back to the themed
  /// cover / collages instead. A person is counted once per title, even
  /// when they both directed it and appear in its top cast.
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
      // Eight titles is enough to find the list's centre of gravity
      // without firing a request per title on a long list.
      final sampled = items.take(8).length;
      for (final item in items.take(8)) {
        try {
          final credits = await source.credits(item.toMediaItem());
          final seenThisTitle = <int>{};
          for (final crew in credits.crew ?? const []) {
            if (crew.job != 'Director') continue;
            _count(
              counts,
              seenThisTitle,
              crew.id,
              crew.name,
              crew.profilePath,
              'Director',
            );
          }
          for (final cast in (credits.cast ?? const []).take(3)) {
            _count(
              counts,
              seenThisTitle,
              cast.id,
              cast.name,
              cast.profilePath,
              'Actor',
            );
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
      // The dominance threshold (beta90 item 19a): a single appearance
      // in a long list is not a suggestion.
      if (best != null && (best.count < 2 || best.count * 2 < sampled)) {
        best = null;
      }
      if (mounted) {
        setState(() {
          _person = best;
          _personLoading = false;
        });
      }
    } catch (_) {
      // No TMDB access from here (providers absent in a test, offline):
      // the sheet still offers posters, the collage and the gallery.
      if (mounted) setState(() => _personLoading = false);
    }
  }

  void _count(
    Map<int, _SuggestedPerson> counts,
    Set<int> seenThisTitle,
    int? id,
    String? name,
    String? profilePath,
    String role,
  ) {
    if (id == null || name == null || name.isEmpty) return;
    // One title, one vote: a director who also acts in the same film
    // must not count twice for it.
    if (!seenThisTitle.add(id)) return;
    final previous = counts[id];
    counts[id] = _SuggestedPerson(
      name: name,
      profilePath: profilePath ?? previous?.profilePath ?? '',
      count: (previous?.count ?? 0) + 1,
      role: previous?.role ?? role,
    );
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

  /// A gallery image becomes the list's cover: picked, then copied into
  /// the app's own documents folder, because the gallery path itself
  /// may not survive (scoped storage, a moved or deleted photo).
  Future<void> _pickFromGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      final directory = await getApplicationDocumentsDirectory();
      final covers = Directory('${directory.path}/list_covers');
      await covers.create(recursive: true);
      final extension = path.split('.').last.toLowerCase();
      final stored = File(
        '${covers.path}/${widget.list.id}.$extension',
      );
      await File(path).copy(stored.path);
      // _apply guards on _busy, so clear it before handing the cover over.
      if (mounted) setState(() => _busy = false);
      await _apply(NamedList.coverKindFile, stored.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(tr('cover_pick_failed'))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final list = widget.list;
    final posters = list.items
        .where((item) => item.posterPath?.isNotEmpty == true)
        .toList(growable: false);
    final person = _person;
    // Beta90 item 19b/c: when no person dominates, the themed cover
    // (from the list title's keywords) is the fallback, and the row
    // always offers more than one collage when the list is long enough.
    // Beta91 item 7: a franchise cover — the franchise in the list
    // name, or most of the list's titles being that franchise's movies
    // (title-keyword majority, see ListTheme.detectFranchiseForCover).
    // It needs no posters: a black thumbnail with the franchise's
    // drawn mark ("MCU", "DC"…), so a Marvel list finally shows one
    // instead of two collages and a red-tinted poster.
    final theme = ListTheme.detect(list.name);
    final franchise = ListTheme.detectFranchiseForCover(
      list.name,
      list.items.map((item) => item.title),
    );
    final hasSuggestions = _personLoading ||
        person != null ||
        franchise != null ||
        (theme != null && posters.isNotEmpty) ||
        posters.length >= 2;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpace.gutter(context),
          AppSpace.lg,
          AppSpace.gutter(context),
          AppSpace.xxl + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              tr('change_cover'),
              style: AppType.sectionHeader.copyWith(
                fontFamily: AppType.bold,
                color: palette.foreground,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              list.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.body.copyWith(color: palette.mutedText),
            ),
            if (hasSuggestions) ...<Widget>[
              const SizedBox(height: AppSpace.xl),
              _SectionLabel(tr('cover_suggested')),
              const SizedBox(height: AppSpace.md),
              if (_personLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else
                _OptionsGrid(
                  children: <Widget>[
                    if (person != null)
                      _CoverOption(
                        label: person.name,
                        caption: person.role,
                        selected: list.coverKind ==
                                NamedList.coverKindPerson &&
                            list.coverValue == person.profilePath,
                        onTap: () => _apply(
                          NamedList.coverKindPerson,
                          person.profilePath,
                        ),
                        child: _PersonPhoto(profilePath: person.profilePath),
                      ),
                    if (franchise != null)
                      _CoverOption(
                        label: franchise.franchiseLabel,
                        caption: franchise.displayName,
                        selected: list.coverKind ==
                                NamedList.coverKindFranchise &&
                            list.coverValue == franchise.id,
                        onTap: () => _apply(
                          NamedList.coverKindFranchise,
                          franchise.id,
                        ),
                        child: NamedListCover(
                          list: list.copyWith(
                            coverKind: NamedList.coverKindFranchise,
                            coverValue: franchise.id,
                          ),
                        ),
                      ),
                    if (theme != null && posters.isNotEmpty)
                      _CoverOption(
                        label: tr('cover_themed'),
                        caption: theme.displayName,
                        selected:
                            list.coverKind == NamedList.coverKindThemed,
                        onTap: () => _apply(
                          NamedList.coverKindThemed,
                          null,
                        ),
                        child: NamedListCover(
                          list: list.copyWith(
                            coverKind: NamedList.coverKindThemed,
                          ),
                        ),
                      ),
                    if (posters.length >= 2)
                      _CoverOption(
                        label: tr('cover_collage'),
                        caption: tr('cover_collage_desc'),
                        selected:
                            list.coverKind == NamedList.coverKindCollage,
                        onTap: () =>
                            _apply(NamedList.coverKindCollage, null),
                        child: NamedListCollage(list: list),
                      ),
                    if (posters.length >= 5)
                      _CoverOption(
                        label: tr('cover_collage_2'),
                        caption: tr('cover_collage_2_desc'),
                        selected:
                            list.coverKind == NamedList.coverKindCollage2,
                        onTap: () =>
                            _apply(NamedList.coverKindCollage2, null),
                        child: NamedListCollage(list: list, start: 4),
                      ),
                  ],
                ),
            ],
            if (posters.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpace.xl),
              _SectionLabel(tr('cover_posters')),
              const SizedBox(height: AppSpace.md),
              _OptionsGrid(
                children: <Widget>[
                  for (final item in posters)
                    _CoverOption(
                      label: item.title,
                      selected: list.coverKind ==
                              NamedList.coverKindPoster &&
                          list.coverValue == item.posterPath,
                      onTap: () => _apply(
                        NamedList.coverKindPoster,
                        item.posterPath,
                      ),
                      child: MediaArt(
                        item: item.toMediaItem(),
                        path: item.posterPath,
                        width: 120,
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpace.xl),
            SizedBox(
              width: double.infinity,
              child: GlassPillButton(
                label: tr('cover_from_gallery'),
                icon: PhosphorIcons.image(),
                onPressed: _busy ? null : _pickFromGallery,
                busy: _busy,
              ),
            ),
            if (list.hasCustomCover) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              SizedBox(
                width: double.infinity,
                child: GlassPillButton(
                  label: tr('cover_default'),
                  icon: PhosphorIcons.arrowCounterClockwise(),
                  onPressed: _busy ? null : () => _apply(null, null),
                ),
              ),
            ],
            const SizedBox(height: AppSpace.md),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Text(
        label.toUpperCase(),
        style: AppType.kicker.copyWith(
          color: AppPalette.of(context).mutedText,
        ),
      );
}

/// The option tiles in a row of four: a poster-shaped tile with a label
/// under it, an accent edge and a check when it is the list's cover.
class _OptionsGrid extends StatelessWidget {
  const _OptionsGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppSpace.gutter(context);
    final columns = width >= AppBreakpoints.tablet ? 5 : 4;
    final cellWidth =
        (width - gutter * 2 - 10.0 * (columns - 1)) / columns;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 12,
        crossAxisSpacing: 10,
        // Poster plus its label line(s) underneath.
        mainAxisExtent: cellWidth / PosterCard.aspectRatio + 38,
      ),
      itemCount: children.length,
      itemBuilder: (context, index) => children[index],
    );
  }
}

class _CoverOption extends StatelessWidget {
  const _CoverOption({
    required this.label,
    required this.child,
    required this.onTap,
    this.caption,
    this.selected = false,
  });

  final String label;
  final String? caption;
  final Widget child;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final caption = this.caption;
    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AspectRatio(
            aspectRatio: PosterCard.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.card),
                  child: child,
                ),
                if (selected)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadii.card),
                        border: Border.all(
                          color: LiquidGlass.accentOf(context),
                          width: 2,
                        ),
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
                        color: LiquidGlass.accentOf(context),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          PhosphorIcons.check(PhosphorIconsStyle.bold),
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.body.copyWith(
              fontSize: 13,
              color: selected
                  ? LiquidGlass.accentOf(context)
                  : palette.foreground,
            ),
          ),
          if (caption != null)
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
        ],
      ),
    );
  }
}

/// A TMDB person photo in a poster-shaped tile, through the same image
/// path posters use (proxy-aware, quality-aware).
class _PersonPhoto extends StatelessWidget {
  const _PersonPhoto({required this.profilePath});

  final String profilePath;

  @override
  Widget build(BuildContext context) {
    final url = tmdbImageUrl(context, profilePath, size: 'w185');
    if (url == null) {
      return ColoredBox(color: AppPalette.of(context).raisedSurface);
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      placeholder: (_, __) =>
          ColoredBox(color: AppPalette.of(context).raisedSurface),
      errorWidget: (_, __, ___) =>
          ColoredBox(color: AppPalette.of(context).raisedSurface),
    );
  }
}
