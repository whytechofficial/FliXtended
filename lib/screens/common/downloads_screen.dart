import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/season_source.dart';
import '../../functions/download_grouping.dart';
import '../../models/offline_download.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/offline_download_provider.dart';
import '../../provider/settings_provider.dart';
import '../../services/analytics_service.dart';
import '../../services/offline_download_service.dart';
import '../../ui_components/app_ui_components.dart';
import '../../video_providers/common.dart';
import '../../widgets/liquid_glass.dart';
import 'offline_player_screen.dart';
import '../../widgets/hosted_ads_banner.dart';
import '../../widgets/playback_action.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OfflineDownloadProvider>();
    final palette = AppPalette.of(context);
    // Completed episodes of one show-season collapse into a single group
    // card; active downloads stay individual rows at the top.
    final items = groupDownloadsForList(provider.downloads);
    final content = RefreshIndicator(
      color: palette.foreground,
      backgroundColor: palette.raisedSurface,
      onRefresh: provider.refresh,
      child: provider.downloads.isEmpty
          ? _EmptyDownloads(loading: provider.loading)
          : CustomScrollView(
              slivers: <Widget>[
                SliverReadableWidth(
                  slivers: <Widget>[
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpace.gutter(context),
                        embedded ? 20 : 12,
                        AppSpace.gutter(context),
                        112 + MediaQuery.paddingOf(context).bottom,
                      ),
                      sliver: SliverList.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return switch (item) {
                            SingleDownloadItem(:final download) =>
                              _DownloadCard(download: download),
                            EpisodeGroupItem(:final group) => _EpisodeGroupCard(
                                key: ValueKey('group-${group.key}'),
                                group: group,
                              ),
                          };
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );

    if (embedded) {
      return SafeArea(
        // Beta110 item 5: the header floats over the scrolling
        // downloads, transparent like Home's — the title pill floats,
        // and the list runs under it. The content starts below the
        // floating block (16 + 48 + 4).
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              top: 16.0 + 48.0 + 4.0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (provider.error != null)
                    _ErrorBanner(message: provider.error!),
                  RemoteHostedAdsBanner(
                    placement: 'downloads',
                  ),
                  Expanded(child: content),
                ],
              ),
            ),
            Positioned(
              top: 16,
              left: 20,
              right: 20,
              child: GlassHeaderRow(
                glass: true,
                title: tr('downloads'),
                leading: const SizedBox.square(dimension: 48),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        // Beta110 item 5: the header floats over the scrolling
        // downloads, transparent like Home's — the back circle and the
        // "Downloads" title pill float, and the list runs under them.
        // The content starts below the floating block (8 + 48),
        // keeping its 12 dp gap under the header.
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              top: AppSpace.sm + 48.0,
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  if (provider.error != null)
                    _ErrorBanner(message: provider.error!),
                  RemoteHostedAdsBanner(
                    placement: 'downloads',
                  ),
                  Expanded(child: content),
                ],
              ),
            ),
            Positioned(
              top: AppSpace.sm,
              left: AppSpace.gutter(context),
              right: AppSpace.gutter(context),
              // Header model: back circle / "Downloads" title pill. No
              // right-side action, so the title pill stretches to the
              // right edge (beta89 item 16 + Nov 24 header variant).
              child: GlassHeaderRow(
                glass: true,
                title: tr('downloads'),
                leading: Navigator.of(context).canPop()
                    ? const GlassBackButton(size: 40)
                    : const SizedBox.square(dimension: 48),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyDownloads extends StatelessWidget {
  const _EmptyDownloads({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        SizedBox(height: MediaQuery.sizeOf(context).height * .18),
        Icon(
          loading ? PhosphorIcons.cloudArrowDown() : PhosphorIcons.download(),
          size: 48,
          color: palette.mutedText,
        ),
        const SizedBox(height: 20),
        Text(
          loading ? tr('loading_downloads') : tr('no_downloads_yet'),
          textAlign: TextAlign.center,
          style: AppType.sectionHeader.copyWith(color: palette.foreground),
        ),
        if (!loading) ...[
          const SizedBox(height: 8),
          Text(
            _localized(
              context,
              'downloads_empty_hint',
              'Download a movie or episode from its details page to watch it offline.',
            ),
            textAlign: TextAlign.center,
            style: AppType.body.copyWith(color: palette.mutedText),
          ),
        ],
      ],
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final export =
        context.select<OfflineDownloadProvider, OfflineExportProgress?>(
      (provider) => provider.exportFor(download.id),
    );
    // Glass off the download cards (beta89 item 16): grouping stays,
    // the card is a plain surface with a hairline border.
    return PlainGroupCard(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: download.isComplete ? () => _playOffline(context) : null,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Poster(url: download.posterUrl),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        download.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                      ),
                      if (download.subtitle?.isNotEmpty == true) ...[
                        const SizedBox(height: 2),
                        Text(
                          download.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 7,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _StatusChip(download: download),
                          _DownloadMetadata(
                            icon: PhosphorIcons.gauge(),
                            label: download.quality,
                          ),
                          if (download.audioTrackName?.isNotEmpty == true)
                            _DownloadMetadata(
                              icon: PhosphorIcons.speakerHigh(),
                              label: download.audioTrackName!,
                            ),
                          _DownloadMetadata(
                            icon: PhosphorIcons.hardDrive(),
                            label: _totalSizeText(download),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (export != null) ...[
                        Row(
                          children: [
                            Icon(
                              PhosphorIcons.filmReel(),
                              size: 14,
                              color: palette.mutedText,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              export.progress == null
                                  ? 'Preparing export…'
                                  : 'Preparing export ${export.progress}%',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: palette.mutedText,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                      ],
                      LinearProgressIndicator(
                        value: export != null
                            ? export.progress == null
                                ? null
                                : export.progress! / 100
                            : download.isComplete
                                ? 1
                                : download.progress > 0
                                    ? download.progress / 100
                                    : null,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(10),
                        color: LiquidGlass.accentOf(context),
                        backgroundColor: palette.idleFill,
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _progressText(download),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ),
                          if (download.state ==
                              OfflineDownloadState.downloading) ...[
                            const SizedBox(width: 8),
                            Icon(
                              PhosphorIcons.speedometer(),
                              size: 14,
                              color: palette.mutedText,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              download.networkRateBytesPerSecond > 0
                                  ? formatDownloadSpeed(
                                      download.networkRateBytesPerSecond,
                                    )
                                  : 'Starting…',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: palette.mutedText,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                _DownloadActions(download: download),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _progressText(OfflineDownload item) {
    final downloaded = _formatBytes(item.bytesDownloaded);
    if (item.isComplete) return downloaded;
    if (item.progress > 0) {
      return '${item.progress.toStringAsFixed(0)}%  •  $downloaded downloaded';
    }
    return '$downloaded downloaded';
  }

  Future<void> _playOffline(BuildContext context) =>
      _playOfflineDownload(context, download);
}

/// Plays a completed download in the offline player. Shared by the single
/// download card and the episode rows inside a group card, so both take
/// exactly the same path.
Future<void> _playOfflineDownload(
  BuildContext context,
  OfflineDownload download,
) =>
    PlaybackAction.run(context, () async {
      AnalyticsService.instance.trackDownload(
        action: 'play_offline',
        mediaType: download.mediaType,
        outcome: 'started',
        quality: download.quality,
      );
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OfflinePlayerScreen(download: download),
        ),
      );
    });

/// The saved offline playback position for a download, in milliseconds, or
/// null when there is nothing to resume. Reads the same per-download store
/// the offline player uses; a missing SettingsProvider degrades to "no
/// progress known" instead of failing the screen.
int? _resumePositionMs(BuildContext context, String downloadId) {
  try {
    return context.read<SettingsProvider>().getOfflineResumePosition(
          downloadId,
        );
  } catch (_) {
    return null;
  }
}

/// Formats a resume position as m:ss or h:mm:ss.
String _formatResumeTime(int positionMs) {
  final totalSeconds = positionMs ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

String _seasonLabel(EpisodeDownloadGroup group) {
  final first = group.firstEpisodeNumber;
  final last = group.lastEpisodeNumber;
  final count = group.count;
  final episodes = (first != null && last != null)
      ? first == last
          ? 'Episode $first'
          : last - first + 1 == count
              ? 'Episodes $first–$last'
              : '$count episodes ($first–$last)'
      : '$count episode${count == 1 ? '' : 's'}';
  return 'Season ${group.seasonNumber} • $episodes';
}

/// The group's overall watch progress, from the same per-download resume
/// positions the offline player saves. Null when no episode in the group
/// has a saved position. Durations are not stored anywhere, so progress is
/// the furthest episode reached plus how many episodes have been started.
({int startedCount, String label})? _groupWatchProgress(
  BuildContext context,
  EpisodeDownloadGroup group,
) {
  var startedCount = 0;
  OfflineDownload? furthest;
  var furthestMs = 0;
  for (final episode in group.episodes) {
    final positionMs = _resumePositionMs(context, episode.id);
    if (positionMs == null || positionMs <= 0) continue;
    startedCount++;
    final episodeNumber = episode.episodeNumber;
    final furthestNumber = furthest?.episodeNumber;
    if (furthest == null ||
        (episodeNumber != null &&
            (furthestNumber == null || episodeNumber > furthestNumber))) {
      furthest = episode;
      furthestMs = positionMs;
    }
  }
  if (furthest == null) return null;
  final episodeNumber = furthest.episodeNumber;
  final leftOff = episodeNumber == null
      ? 'Left off at ${_formatResumeTime(furthestMs)}'
      : 'Left off S${group.seasonNumber} E$episodeNumber · '
          '${_formatResumeTime(furthestMs)}';
  final label = startedCount < group.count
      ? '$leftOff  •  $startedCount of ${group.count} started'
      : leftOff;
  return (startedCount: startedCount, label: label);
}

/// One card per show-season of completed episode downloads. Tapping the
/// header expands the card in place to list its downloaded episodes.
class _EpisodeGroupCard extends StatefulWidget {
  const _EpisodeGroupCard({required this.group, super.key});

  final EpisodeDownloadGroup group;

  @override
  State<_EpisodeGroupCard> createState() => _EpisodeGroupCardState();
}

class _EpisodeGroupCardState extends State<_EpisodeGroupCard> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final progress = _groupWatchProgress(context, group);
    // An export running for a grouped episode is only visible on its row,
    // so surface it on the header while the group is collapsed.
    final exporting = context.select<OfflineDownloadProvider, bool>(
      (provider) => group.episodes.any(
        (episode) => provider.exportFor(episode.id) != null,
      ),
    );
    // Glass off the group cards too (beta89 item 16) — same plain
    // surface as the single-download cards above.
    return PlainGroupCard(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Poster(url: group.posterUrl),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _seasonLabel(group),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 10,
                            runSpacing: 7,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _DownloadMetadata(
                                icon: PhosphorIcons.stack(),
                                label:
                                    '${group.count} episode${group.count == 1 ? '' : 's'}',
                              ),
                              _DownloadMetadata(
                                icon: PhosphorIcons.hardDrive(),
                                label: _formatBytes(group.totalBytes),
                              ),
                              _DownloadMetadata(
                                icon: PhosphorIcons.checkCircle(),
                                label: 'Downloaded',
                              ),
                            ],
                          ),
                          if (progress != null) ...[
                            const SizedBox(height: 10),
                            LinearProgressIndicator(
                              value: progress.startedCount / group.count,
                              minHeight: 5,
                              borderRadius: BorderRadius.circular(10),
                              color: LiquidGlass.accentOf(context),
                              backgroundColor: palette.idleFill,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              progress.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                          if (exporting) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Preparing an export…',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: palette.mutedText,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        PhosphorIcons.caretDown(),
                        color: palette.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              Divider(height: 1, color: Theme.of(context).dividerColor),
              ...group.episodes.map(
                (episode) => _GroupedEpisodeRow(download: episode),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One downloaded episode inside an expanded group card. Tapping the row
/// plays it; the menu keeps the same actions as a download card.
class _GroupedEpisodeRow extends StatelessWidget {
  const _GroupedEpisodeRow({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final export =
        context.select<OfflineDownloadProvider, OfflineExportProgress?>(
      (provider) => provider.exportFor(download.id),
    );
    final resumeMs = _resumePositionMs(context, download.id);
    final details = [
      _totalSizeText(download),
      if (resumeMs != null && resumeMs > 0)
        'Resumes at ${_formatResumeTime(resumeMs)}',
      if (export != null)
        export.progress == null
            ? 'Preparing export…'
            : 'Preparing export ${export.progress}%',
    ].join('  •  ');
    return InkWell(
      onTap: () => _playOfflineDownload(context, download),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            _EpisodeStill(download: download),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    download.subtitle?.isNotEmpty == true
                        ? download.subtitle!
                        : download.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            GlassRoundButton(
              glass: true,
              size: 40,
              iconSize: 26,
              icon: PhosphorIcons.playCircle(PhosphorIconsStyle.fill),
              tooltip: 'Play',
              onPressed: () => _playOfflineDownload(context, download),
            ),
            _DownloadActions(download: download),
          ],
        ),
      ),
    );
  }
}

/// The episode's still in an expanded group row, 16:9 like the stills on
/// the episode lists. New downloads carry the URL stored at enqueue time.
/// An older download has none, so the first time its row is shown the
/// still is resolved on demand from the episode's TMDB data and cached;
/// until it resolves — and when TMDB has no still at all, or the image
/// fails to load — the row falls back to the E-number badge.
class _EpisodeStill extends StatefulWidget {
  const _EpisodeStill({required this.download});

  final OfflineDownload download;

  @override
  State<_EpisodeStill> createState() => _EpisodeStillState();
}

class _EpisodeStillState extends State<_EpisodeStill> {
  @override
  void initState() {
    super.initState();
    _maybeResolveStill();
  }

  @override
  void didUpdateWidget(covariant _EpisodeStill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.download.id != widget.download.id) {
      _maybeResolveStill();
      return;
    }
    // A slow or failed lookup must not strand the badge: whenever the
    // row rebuilds with the still still unknown, try again. The provider
    // no-ops when the lookup already settled or is still in flight.
    _maybeResolveStill();
  }

  /// Asks the provider to resolve the still of an older download. A
  /// missing Settings/AppDependency provider — e.g. in a bare widget
  /// test — just leaves the badge; it never breaks the row.
  void _maybeResolveStill() {
    final download = widget.download;
    if (download.stillUrl?.isNotEmpty ?? false) return;
    try {
      final source = TmdbSeasonSource(
        settings: context.read<SettingsProvider>(),
        dependencies: context.read<AppDependencyProvider>(),
      );
      unawaited(
        context.read<OfflineDownloadProvider>().resolveStill(download, source),
      );
    } catch (_) {
      // No TMDB source available: the E-number badge stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = context.select<OfflineDownloadProvider, String?>(
      (provider) => provider.stillFor(widget.download),
    );
    if (url == null || url.isEmpty) {
      return _EpisodeBadge(number: widget.download.episodeNumber);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: SizedBox(
        width: 96,
        height: 54,
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          placeholder: (_, __) => const AppCachedImagePlaceholder(),
          errorWidget: (_, __, ___) =>
              _EpisodeBadge(number: widget.download.episodeNumber),
        ),
      ),
    );
  }
}

class _EpisodeBadge extends StatelessWidget {
  const _EpisodeBadge({required this.number});

  final int? number;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.idleFill,
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
      child: Text(
        number == null ? '–' : 'E$number',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: palette.foreground,
            ),
      ),
    );
  }
}

class _DownloadMetadata extends StatelessWidget {
  const _DownloadMetadata({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: colors.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
        ),
      ],
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(child: Icon(PhosphorIcons.filmSlate(), size: 28)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: SizedBox(
        width: 76,
        height: 112,
        child: url == null || url!.isEmpty
            ? fallback
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                placeholder: (_, __) => const AppCachedImagePlaceholder(),
                errorWidget: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final (label, color) = switch (download.state) {
      OfflineDownloadState.completed => (
          _localized(context, 'download_status_completed', 'Downloaded'),
          palette.mutedText
        ),
      OfflineDownloadState.downloading => (
          _localized(context, 'download_status_downloading', 'Downloading'),
          palette.mutedText
        ),
      OfflineDownloadState.queued => (
          _localized(context, 'download_status_queued', 'Queued'),
          palette.mutedText
        ),
      // Beta93 item 2: waiting for the network is not a failure and not a
      // pause — the download resumes on its own when the network returns.
      OfflineDownloadState.stopped when download.waitingForNetwork => (
          _localized(
            context,
            'download_status_waiting_network',
            'Waiting for network — resumes automatically',
          ),
          palette.mutedText
        ),
      OfflineDownloadState.stopped => (
          _localized(context, 'download_status_stopped', 'Paused'),
          palette.mutedText
        ),
      OfflineDownloadState.failed => (
          _localized(context, 'download_status_failed', 'Failed'),
          error
        ),
      OfflineDownloadState.removing => (
          _localized(context, 'download_status_removing', 'Removing'),
          palette.mutedText
        ),
      OfflineDownloadState.restarting => (
          _localized(context, 'download_status_restarting', 'Restarting'),
          palette.mutedText
        ),
      OfflineDownloadState.unknown => (
          _localized(context, 'download_status_unknown', 'Unknown'),
          palette.mutedText
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(AppRadii.chip),
        border: Border.all(color: color.withValues(alpha: .35)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

/// The translation of [key], or [fallback] where no localization is loaded.
String _localized(BuildContext context, String key, String fallback) {
  if (EasyLocalization.of(context) == null) return fallback;
  final localized = context.tr(key);
  return localized == key ? fallback : localized;
}

class _DownloadActions extends StatelessWidget {
  const _DownloadActions({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<OfflineDownloadProvider>();
    return GlassRoundButton(
      glass: true,
      size: 40,
      key: ValueKey('download-actions-${download.id}'),
      tooltip: 'Download options',
      icon: PhosphorIcons.dotsThreeVertical(PhosphorIconsStyle.bold),
      onPressed: () async {
        final action = await showAppSheet<_DownloadAction>(
          context,
          builder: (_) => _DownloadActionsSheet(download: download),
        );
        switch (action) {
          case _DownloadAction.pause:
            await provider.pause(download.id);
            if (context.mounted) _track(context, 'pause', 'success');
          case _DownloadAction.resume:
            await provider.resume(download.id);
            if (context.mounted) _track(context, 'resume', 'success');
          case _DownloadAction.retry:
            await provider.retry(download.id);
            if (context.mounted) _track(context, 'retry', 'success');
          case _DownloadAction.openExternal:
            if (context.mounted) await _openExternal(context, provider);
          case _DownloadAction.saveCopy:
            if (context.mounted) await _saveCopy(context, provider);
          case _DownloadAction.delete:
            await provider.remove(download.id);
            if (context.mounted) _track(context, 'delete', 'success');
          case null:
            break;
        }
      },
    );
  }

  Future<void> _openExternal(
    BuildContext context,
    OfflineDownloadProvider provider,
  ) async {
    await _runExportAction(
      context,
      analyticsAction: 'open_external',
      operation: () async {
        await provider.openExternal(download.id);
        return false;
      },
    );
  }

  Future<void> _saveCopy(
    BuildContext context,
    OfflineDownloadProvider provider,
  ) async {
    await _runExportAction(
      context,
      analyticsAction: 'save_copy',
      operation: () => provider.saveCopy(download.id),
      successMessage: 'Video copy saved',
    );
  }

  Future<void> _runExportAction(
    BuildContext context, {
    required String analyticsAction,
    required Future<bool> Function() operation,
    String? successMessage,
  }) async {
    try {
      final completed = await operation();
      if (context.mounted) _track(context, analyticsAction, 'success');
      if (completed && successMessage != null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(successMessage)));
      }
    } catch (error) {
      if (context.mounted) {
        _track(
          context,
          analyticsAction,
          'error',
          // Analytics truncates long errors; keep the code and the cause.
          error: error is PlatformException
              ? '${error.code}: ${error.details ?? error.message}'
              : error,
        );
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_exportErrorMessage(error))));
    }
  }

  void _track(
    BuildContext context,
    String action,
    String outcome, {
    Object? error,
  }) {
    AnalyticsService.instance.trackDownload(
      action: action,
      mediaType: download.mediaType,
      outcome: outcome,
      quality: download.quality,
      error: error?.toString(),
    );
  }
}

enum _DownloadAction { pause, resume, retry, openExternal, saveCopy, delete }

String _exportErrorMessage(Object error) => error is PlatformException
    ? error.message ?? 'Could not prepare this video.'
    : 'Could not prepare this video.';

class _DownloadActionsSheet extends StatelessWidget {
  const _DownloadActionsSheet({required this.download});

  final OfflineDownload download;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .82,
      ),
      child: SingleChildScrollView(
        // Beta90 item 11: the rows breathe — generous padding from the
        // sheet's edges on every side, not 20px hugging the border line.
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 46,
                  child: GlassCard(
                    borderRadius: BorderRadius.circular(999),
                    blur: false,
                    child: Center(
                      child: Icon(
                        PhosphorIcons.downloadSimple(PhosphorIconsStyle.bold),
                        color: palette.foreground,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        download.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${download.quality}  •  ${_totalSizeText(download)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (download.isComplete) ...[
              _DownloadActionTile(
                icon: PhosphorIcons.playCircle(PhosphorIconsStyle.fill),
                title: 'Open with another player',
                subtitle: 'Choose any compatible video player on this device',
                onTap: () =>
                    Navigator.pop(context, _DownloadAction.openExternal),
              ),
              const SizedBox(height: 12),
              _DownloadActionTile(
                icon: PhosphorIcons.folderOpen(PhosphorIconsStyle.bold),
                title: 'Save a copy',
                subtitle: 'Choose a folder using your device file explorer',
                onTap: () => Navigator.pop(context, _DownloadAction.saveCopy),
              ),
              const SizedBox(height: 12),
            ],
            if (download.isActive)
              _DownloadActionTile(
                icon: PhosphorIcons.pause(PhosphorIconsStyle.fill),
                title: 'Pause download',
                subtitle: 'You can continue from the same point later',
                onTap: () => Navigator.pop(context, _DownloadAction.pause),
              ),
            // Beta93 item 2: a download waiting for the network resumes on
            // its own — Resume would be a no-op tap, so it is not offered.
            if (download.state == OfflineDownloadState.stopped &&
                !download.waitingForNetwork)
              _DownloadActionTile(
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                title: 'Resume download',
                subtitle: 'Continue saving this video',
                onTap: () => Navigator.pop(context, _DownloadAction.resume),
              ),
            if (download.state == OfflineDownloadState.failed)
              _DownloadActionTile(
                icon: PhosphorIcons.arrowClockwise(PhosphorIconsStyle.bold),
                title: 'Retry download',
                subtitle: 'Try downloading this video again',
                onTap: () => Navigator.pop(context, _DownloadAction.retry),
              ),
            _DownloadActionTile(
              icon: PhosphorIcons.copy(),
              title: 'Copy diagnostic',
              subtitle: download.error?.trim().isNotEmpty == true
                  ? download.error!.trim()
                  : 'Copy download diagnostic to clipboard',
              onTap: () async {
                unawaited(ProviderDiag.refreshNetworkLabel());
                final errText = download.error?.trim() ?? '';
                final diag = 'state=${download.state.name} '
                    'progress=${(download.progress * 100).round()}%'
                    '${errText.isNotEmpty ? ' err=$errText' : ''}';
                final payload = buildProviderDiagCopy(
                  providerName: 'Download',
                  providerCode: 'download:${download.id}',
                  status: download.state == OfflineDownloadState.failed
                      ? 'error'
                      : download.state.name,
                  stage: 'download',
                  title: download.title,
                  diagnostic: diag,
                );
                await Clipboard.setData(ClipboardData(text: payload));
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(
                      duration: Duration(seconds: 2),
                      content: Text('Diagnostic copied'),
                    ),
                  );
                }
              },
            ),
            if (download.isActive ||
                download.state == OfflineDownloadState.stopped ||
                download.state == OfflineDownloadState.failed)
              const SizedBox(height: 12),
            _DownloadActionTile(
              icon: PhosphorIcons.trash(PhosphorIconsStyle.bold),
              title: 'Delete download',
              subtitle: download.isComplete
                  ? 'Remove the saved video from this device'
                  : 'Cancel and remove downloaded data',
              destructive: true,
              onTap: () => Navigator.pop(context, _DownloadAction.delete),
            ),
            const SizedBox(height: 16),
            GlassPillButton(
              label: _localized(context, 'cancel', 'Cancel'),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadActionTile extends StatelessWidget {
  const _DownloadActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final accent = destructive ? colors.error : palette.foreground;
    // Beta90 item 11: a true pill (stadium shape, radius 999), not a
    // rounded rectangle — the glass panel, the ink splash and the icon
    // chip inside it are all pills/circles.
    return GlassCard(
      borderRadius: BorderRadius.circular(999),
      blur: false,
      tint: destructive ? colors.error.withValues(alpha: .08) : null,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 42,
                  child: GlassCard(
                    borderRadius: BorderRadius.circular(999),
                    blur: false,
                    tint: destructive
                        ? colors.error.withValues(alpha: .13)
                        : null,
                    child: Center(
                      child: Icon(icon, size: 21, color: accent),
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: destructive ? colors.error : null,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  PhosphorIcons.caretRight(),
                  size: 18,
                  color: destructive ? colors.error : colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _totalSizeText(OfflineDownload download) {
  final total = download.totalBytes;
  if (total <= 0) return 'Calculating size';
  final prefix = download.totalBytesIsEstimated ? '~' : '';
  return '$prefix${_formatBytes(total)}';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialBanner(
      content: Text(message),
      leading: Icon(
        PhosphorIcons.warningCircle(),
        color: Theme.of(context).colorScheme.error,
      ),
      actions: [
        TextButton(
          onPressed: context.read<OfflineDownloadProvider>().refresh,
          child: Text(_localized(context, 'retry', 'Retry')),
        ),
      ],
    );
  }
}
