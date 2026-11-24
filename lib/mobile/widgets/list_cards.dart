import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/list_theme.dart';
import '../../models/named_list.dart';
import '../../widgets/franchise_cover.dart';
import '../../widgets/liquid_glass.dart';
import '../../models/offline_download.dart';
import 'media_art.dart';
import 'poster_card.dart';

/// "3 titles" / "1 title" for a list, as the rows already say.
String listCountLabel(NamedList list) => list.items.length == 1
    ? tr('list_count_one')
    : tr(
        'list_count_many',
        namedArgs: <String, String>{'count': '${list.items.length}'},
      );

/// A list's cover: its first title's poster, or a quiet panel with a list
/// mark when the list is empty or the first title has no artwork.
///
/// A custom cover (beta89 item 6) wins over the default: a chosen poster
/// or person photo from TMDB, a live 2x2 collage of the list's first four
/// posters, or an image picked from the device gallery. The collage is
/// composed by layout, not baked into a bitmap, so it always shows the
/// list's current first four posters. Beta90 item 19 adds two more kinds:
/// [NamedList.coverKindCollage2] (the next four posters, items 5-8) and
/// [NamedList.coverKindThemed] (the first poster under the list's keyword
/// theme from [ListTheme]) and [NamedList.coverKindFranchise] (beta91
/// item 7: a black thumbnail with the franchise's drawn mark, e.g.
/// "MCU").
class NamedListCover extends StatelessWidget {
  const NamedListCover({required this.list, super.key});

  final NamedList list;

  @override
  Widget build(BuildContext context) {
    final first = list.items.isEmpty ? null : list.items.first;
    final kind = list.coverKind;
    if (kind == NamedList.coverKindCollage) {
      return AspectRatio(
        aspectRatio: PosterCard.aspectRatio,
        child: NamedListCollage(list: list),
      );
    }
    if (kind == NamedList.coverKindCollage2) {
      return AspectRatio(
        aspectRatio: PosterCard.aspectRatio,
        child: NamedListCollage(list: list, start: 4),
      );
    }
    if (kind == NamedList.coverKindThemed) {
      return _ThemedCover(list: list);
    }
    if (kind == NamedList.coverKindFranchise) {
      return _FranchiseCover(list: list);
    }
    if (kind == NamedList.coverKindFile) {
      final path = list.coverValue;
      final file = path == null || path.isEmpty ? null : File(path);
      if (file != null && file.existsSync()) {
        return AspectRatio(
          aspectRatio: PosterCard.aspectRatio,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.card),
            child: Image.file(file, fit: BoxFit.cover),
          ),
        );
      }
      // The stored file is gone (gallery copy removed, reinstall): fall
      // through to the default poster rather than a blank cover.
    }
    if (kind == NamedList.coverKindPoster && list.coverValue != null) {
      return _PosterCover(list: list, posterPath: list.coverValue);
    }
    if (kind == NamedList.coverKindPerson && list.coverValue != null) {
      return _PosterCover(
        list: list,
        posterPath: list.coverValue,
        size: 'w185',
      );
    }
    return AspectRatio(
      aspectRatio: PosterCard.aspectRatio,
      child: first == null
          ? GlassCard(
              borderRadius: BorderRadius.circular(AppRadii.card),
              blur: false,
              child: Center(
                child: Icon(
                  PhosphorIcons.listDashes(),
                  color: AppPalette.of(context).mutedText,
                  size: 28,
                ),
              ),
            )
          : _PosterCover(list: list, posterPath: first.posterPath),
    );
  }
}

/// One TMDB image path as a poster-shaped cover: a poster, or a person
/// photo ([size] 'w185' for faces). Falls back to the list mark when the
/// path is missing.
class _PosterCover extends StatelessWidget {
  const _PosterCover({
    required this.list,
    required this.posterPath,
    this.size,
  });

  final NamedList list;
  final String? posterPath;
  final String? size;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final path = posterPath;
    final first = list.items.isEmpty ? null : list.items.first;
    if (path == null || path.isEmpty || first == null) {
      return AspectRatio(
        aspectRatio: PosterCard.aspectRatio,
        child: GlassCard(
          borderRadius: BorderRadius.circular(AppRadii.card),
          blur: false,
          child: Center(
            child: Icon(
              PhosphorIcons.listDashes(),
              color: palette.mutedText,
              size: 28,
            ),
          ),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: PosterCard.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            children: <Widget>[
              MediaArt(
                item: first.toMediaItem(),
                path: path,
                width: constraints.maxWidth,
                size: size,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: palette.hairline, width: .5),
                  borderRadius: BorderRadius.circular(AppRadii.card),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The list's first four posters as a 2x2 grid, composed live by layout
/// (beta89 item 6b): no bitmap is baked, so removing or reordering titles
/// changes the cover on its own. Fewer than four posters leaves the rest
/// of the grid a quiet panel. [start] (beta90 item 19c) offsets the
/// window: 0 is posters 1-4, 4 is posters 5-8 (the second collage).
class NamedListCollage extends StatelessWidget {
  const NamedListCollage({required this.list, this.start = 0, super.key});

  final NamedList list;

  /// How many posters to skip before taking the four for the grid.
  final int start;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final posters = list.items
        .map((item) => item.posterPath)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .skip(start)
        .take(4)
        .toList(growable: false);
    final first = list.items.isEmpty ? null : list.items.first;
    Widget quadrant(int index) {
      if (index >= posters.length || first == null) {
        return ColoredBox(color: palette.raisedSurface);
      }
      return MediaArt(
        item: first.toMediaItem(),
        path: posters[index],
        width: 120,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: Column(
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
      ),
    );
  }
}

/// The franchise cover (beta91 item 7): a black thumbnail with the
/// franchise's drawn mark and lettering (see [FranchiseCoverArt]). The
/// theme id is stored as the cover value, so a rename does not lose
/// it; an unknown id (or no franchise for the name) falls back to the
/// plain first poster.
class _FranchiseCover extends StatelessWidget {
  const _FranchiseCover({required this.list});

  final NamedList list;

  @override
  Widget build(BuildContext context) {
    final theme = ListTheme.byId(list.coverValue) ??
        ListTheme.detectFranchiseForCover(
          list.name,
          list.items.map((item) => item.title),
        );
    if (theme == null) {
      return NamedListCover(list: list.copyWith(clearCover: true));
    }
    return AspectRatio(
      aspectRatio: PosterCard.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: FranchiseCoverArt(theme: theme),
      ),
    );
  }
}

/// The themed cover (beta90 item 19b): the list's first poster under a
/// wash of the list's keyword theme ([ListTheme]) — the theme's primary
/// rising from the foot and a theme-coloured edge, so a Marvel list reads
/// as Marvel and a horror list reads as horror at a glance. With no
/// theme for the title it falls back to the plain first poster.
class _ThemedCover extends StatelessWidget {
  const _ThemedCover({required this.list});

  final NamedList list;

  @override
  Widget build(BuildContext context) {
    final first = list.items.isEmpty ? null : list.items.first;
    final theme = ListTheme.detect(list.name);
    if (first == null || first.posterPath == null) {
      return NamedListCover(list: list.copyWith(clearCover: true));
    }
    final cover = _PosterCover(list: list, posterPath: first.posterPath);
    if (theme == null) return cover;
    return AspectRatio(
      aspectRatio: PosterCard.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Stack(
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
                borderRadius: BorderRadius.circular(AppRadii.card),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A list as a card for a sideways row: cover poster, name underneath,
/// count under that. Names run to two lines, then cut with an ellipsis.
class NamedListCard extends StatelessWidget {
  const NamedListCard({required this.list, required this.onTap, super.key});

  final NamedList list;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Pressable(
      onTap: onTap,
      child: SizedBox(
        width: posterWidth(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            NamedListCover(list: list),
            const SizedBox(height: 6),
            Text(
              list.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.body.copyWith(color: palette.foreground),
            ),
            Text(
              listCountLabel(list),
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "+" card that ends a card row or grid: a poster-sized panel with a
/// plus mark. It takes whatever width its parent gives it, so a sideways
/// row wraps it in a poster-width box and a grid cell sizes it.
/// Opens the sheet that creates a list or imports one.
class NamedListPlusCard extends StatelessWidget {
  const NamedListPlusCard({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Pressable(
      semanticLabel: tr('new_list'),
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: PosterCard.aspectRatio,
        child: GlassCard(
          borderRadius: BorderRadius.circular(AppRadii.card),
          blur: false,
          child: Center(
            child: Icon(
              PhosphorIcons.plus(),
              color: palette.foreground,
              size: 28,
            ),
          ),
        ),
      ),
    );
  }
}

/// A list as a card inside the Add-to-list grid: cover poster, name
/// underneath cut with an ellipsis, and a tick badge on the poster when
/// the title is already in the list.
class NamedListSheetCard extends StatelessWidget {
  const NamedListSheetCard({
    required this.list,
    required this.contained,
    required this.onTap,
    super.key,
  });

  final NamedList list;
  final bool contained;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Stack(
            children: <Widget>[
              NamedListCover(list: list),
              if (contained)
                PositionedDirectional(
                  top: 6,
                  end: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.primary,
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
          const SizedBox(height: 6),
          Text(
            list.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.body.copyWith(color: palette.foreground),
          ),
        ],
      ),
    );
  }
}

/// A sideways row of list cards with a "+" card at the end, as the
/// Your-lists section shows it on the tab.
class NamedListsCardRow extends StatelessWidget {
  const NamedListsCardRow({
    required this.lists,
    required this.onList,
    required this.onPlus,
    super.key,
  });

  final List<NamedList> lists;
  final void Function(NamedList list) onList;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final width = posterWidth(context);
    return SizedBox(
      height: width / PosterCard.aspectRatio + 72,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
        itemCount: lists.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          if (index == lists.length) {
            return SizedBox(
              width: width,
              child: NamedListPlusCard(onTap: onPlus),
            );
          }
          final list = lists[index];
          return NamedListCard(list: list, onTap: () => onList(list));
        },
      ),
    );
  }
}

/// A sideways row of download cards, as the tab's Downloads section
/// shows it.
class DownloadsCardRow extends StatelessWidget {
  const DownloadsCardRow({
    required this.downloads,
    required this.onDownload,
    super.key,
  });

  final List<OfflineDownload> downloads;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final width = posterWidth(context);
    return SizedBox(
      height: width / PosterCard.aspectRatio + 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
        itemCount: downloads.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) => DownloadPosterCard(
          download: downloads[index],
          onTap: onDownload,
        ),
      ),
    );
  }
}

/// A download as a card for a sideways row: poster, title underneath, and
/// its status with progress, so nothing the old row said is lost.
class DownloadPosterCard extends StatelessWidget {
  const DownloadPosterCard({
    required this.download,
    required this.onTap,
    super.key,
  });

  final OfflineDownload download;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final failed = download.state == OfflineDownloadState.failed;
    // Always determinate: a failed or queued item must not look busy.
    final progress = download.isComplete
        ? 1.0
        : (download.progress / 100).clamp(0.0, 1.0).toDouble();
    final url = download.posterUrl;
    return Pressable(
      onTap: onTap,
      child: SizedBox(
        width: posterWidth(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AspectRatio(
              aspectRatio: PosterCard.aspectRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.card),
                child: url == null || url.isEmpty
                    ? GlassCard(
                        borderRadius: BorderRadius.circular(AppRadii.card),
                        blur: false,
                        child: Center(
                          child: Icon(
                            PhosphorIcons.filmSlate(),
                            color: palette.mutedText,
                            size: 28,
                          ),
                        ),
                      )
                    : CachedNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.cover,
                        placeholder: (_, __) =>
                            ColoredBox(color: palette.surface),
                        errorWidget: (_, __, ___) => GlassCard(
                          borderRadius: BorderRadius.circular(AppRadii.card),
                          blur: false,
                          child: Center(
                            child: Icon(
                              PhosphorIcons.filmSlate(),
                              color: palette.mutedText,
                              size: 28,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              download.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.body.copyWith(color: palette.foreground),
            ),
            Text(
              download.isComplete
                  ? tr('download_status_completed')
                  : '${tr('download_status_${download.state.name}')} · ${download.progress.round()}%',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.metadata.copyWith(
                color: failed
                    ? Theme.of(context).colorScheme.error
                    : palette.mutedText,
              ),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: progress,
              minHeight: 3,
              borderRadius: BorderRadius.circular(AppRadii.chip),
              backgroundColor: palette.idleFill,
            ),
          ],
        ),
      ),
    );
  }
}
