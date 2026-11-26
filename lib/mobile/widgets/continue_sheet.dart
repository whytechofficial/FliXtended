import 'package:flixquest/services/adsterra_playback_ads_service.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/continue_watching.dart';
import '../../catalog/details_controller.dart';
import '../../catalog/media_item.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../functions/function.dart';
import '../../models/tv.dart';
import '../../provider/recently_watched_provider.dart';
import '../../screens/tv/tv_episode_picker_sheet.dart';
import '../../screens/tv/tv_video_loader.dart';
import '../../widgets/playback_action.dart';
import '../playback.dart';
import 'media_art.dart';
import 'page_kit.dart';
import 'pill_button.dart';

/// "S2:E4 · 23m left", "S2:E5 · Next episode", "S2:E6 · Watched", or
/// "1h 04m left".
String continueSubtitle(MediaItem item) {
  final finished = item.finishedHistory;
  if (finished != null) {
    return <String>[
      if (finished.label case final label?) label,
      tr('watched'),
    ].join('  ·  ');
  }
  final next = item.upNext;
  if (next != null) return '${next.label}  ·  ${tr('next_episode')}';
  final remaining =
      item.recentMovie?.remaining ?? item.recentEpisode?.remaining;
  final left = remaining != null && remaining > 0
      ? tr(
          'time_left',
          namedArgs: <String, String>{
            'time': formatRuntime(Duration(seconds: remaining)),
          },
        )
      : null;
  final season = item.recentEpisode?.seasonNum;
  final episode = item.recentEpisode?.episodeNum;
  return <String>[
    if (season != null && episode != null) 'S$season:E$episode',
    if (left != null) left,
  ].join('  ·  ');
}

/// What the main button says: "Play S2:E5" for a next episode, "Resume" for
/// one in progress.
String continueAction(MediaItem item) {
  final next = item.upNext;
  if (next != null) {
    return tr('play_episode',
        namedArgs: <String, String>{'episode': next.label});
  }
  return tr('resume_title');
}

/// A Continue Watching title's options, from its ⋮ or a long press: resume
/// it, pick an episode, open its details, or take it off the row (with Undo).
Future<void> showContinueSheet(BuildContext context, MediaItem item) {
  // Sized to its options, and scrolling when a short screen can't fit
  // them.
  //
  // Beta110 item 7: the sheet floats as a complete card — a 16 dp gap
  // above it and 12 dp at the sides, so its edge never slices through
  // the heading or poster behind it, and a theme-accent hairline for
  // the edge itself (the player glass hairline's 0.28, so the border
  // reads in both themes). The route's drag handle is off — it would
  // sit detached in the top gap — and the sheet draws its own handle
  // inside the card, as the named-lists "+" sheet does.
  return showAppSheet<void>(
    context,
    margin: const EdgeInsets.only(top: 16, left: 12, right: 12),
    showDragHandle: false,
    borderColor:
        Theme.of(context).colorScheme.primary.withValues(alpha: 0.28),
    builder: (_) => _ContinueSheet(item: item, host: context),
  );
}

class _ContinueSheet extends StatelessWidget {
  const _ContinueSheet({required this.item, required this.host});

  final MediaItem item;

  /// The page the sheet opened over, which outlives the sheet: routes and
  /// the Undo snackbar go there.
  final BuildContext host;

  Future<void> _remove(BuildContext context) async {
    final recent = context.read<RecentProvider>();
    final messenger = ScaffoldMessenger.maybeOf(host);
    Navigator.of(context).pop();
    final undo = await removeFromContinueWatching(recent, item);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('removed_from_row')),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(label: tr('undo'), onPressed: undo),
        ),
      );
  }

  Future<void> _episodes(BuildContext context) async {
    Navigator.of(context).pop();
    final picked = await showTVEpisodePickerSheet(
      host,
      series: item.series ?? TV(id: item.id, name: item.title),
    );
    if (picked == null || !host.mounted) return;
    await PlaybackAction.run(host, () async {
      if (!await checkConnection() || !host.mounted) return;
      if (!await AdsterraPlaybackAdsService.instance.beforeLoader(host) ||
          !host.mounted) {
        return;
      }
      await Navigator.of(host).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => TVVideoLoader(download: false, metadata: picked),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final progress = item.upNext == null ? item.progress ?? 0 : 0.0;
    final canPlay = MobilePlayback.canPlay(context);
    // Beta110 item 8: each option is its own pill (SheetOptionRow) —
    // the bare ListTiles had no background and no border between them.
    // The 8 dp gaps below separate one option from the next.
    final options = <Widget>[
      if (item.kind == MediaKind.series && canPlay)
        SheetOptionRow(
          icon: PhosphorIcons.listNumbers(),
          label: tr('episodes'),
          onTap: () => _episodes(context),
        ),
      SheetOptionRow(
        icon: PhosphorIcons.info(),
        label: tr('details'),
        onTap: () {
          Navigator.of(context).pop();
          MobilePlayback.openDetails(host, item);
        },
      ),
      SheetOptionRow(
        icon: PhosphorIcons.xCircle(),
        label: tr('remove_from_row'),
        onTap: () => _remove(context),
      ),
    ];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Beta110 item 7: the sheet's own drag handle, inside the
            // card — the route's handle is off (see showContinueSheet).
            const SizedBox(height: AppSpace.md),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.mutedText,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Row(
                children: <Widget>[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.card),
                    child: SizedBox(
                      width: 112,
                      height: 63,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          MediaArt(
                            item: item,
                            path: item.backdropPath ?? item.posterPath,
                            width: 112,
                            size: item.backdropPath == null
                                ? null
                                : ArtSize.still,
                            placeholder: MediaArt.darkPlaceholder,
                          ),
                          if (progress > 0)
                            Align(
                              alignment: AlignmentDirectional.bottomStart,
                              child: FractionallySizedBox(
                                widthFactor: progress.clamp(0.0, 1.0),
                                child: Container(height: 3, color: accent),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.sectionHeader.copyWith(
                            fontFamily: AppType.bold,
                            fontSize: 17,
                            color: palette.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          continueSubtitle(item),
                          style: AppType.metadata.copyWith(
                            color: palette.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (canPlay && item.finishedHistory == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: PlaybackAction(
                  onStart: () => MobilePlayback.play(host, item, onReady: () {
                    if (!context.mounted) return false;
                    final route = ModalRoute.of(context);
                    if (route?.isCurrent != true) return false;
                    Navigator.of(context).removeRoute(route!);
                    return true;
                  }),
                  builder: (context, busy, start) => PillButton(
                    primary: true,
                    glass: true,
                    busy: busy,
                    icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                    label: continueAction(item),
                    onPressed: start,
                  ),
                ),
              ),
            // A finished title has nothing to resume: its main action
            // opens the details page, where Play starts it over.
            if (item.finishedHistory != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: PillButton(
                  primary: true,
                  glass: true,
                  icon: PhosphorIcons.info(),
                  label: tr('details'),
                  onPressed: () {
                    Navigator.of(context).pop();
                    MobilePlayback.openDetails(host, item);
                  },
                ),
              ),
            for (var i = 0; i < options.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: AppSpace.sm),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: options[i],
              ),
            ],
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
  }
}
