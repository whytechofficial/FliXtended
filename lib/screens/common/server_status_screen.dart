// ignore_for_file: use_build_context_synchronously

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../provider/app_dependency_provider.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/skeleton.dart';
import '../../mobile/widgets/details_parts.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../video_providers/scraper_api.dart';
import '../../widgets/liquid_glass.dart';

class ServerStatusScreen extends StatefulWidget {
  const ServerStatusScreen({super.key});

  @override
  State<ServerStatusScreen> createState() => _ServerStatusScreenState();
}

class _ServerStatusScreenState extends State<ServerStatusScreen> {
  bool _checking = true;
  String? _error;
  ProviderHealthSnapshot? _snapshot;
  final Set<String> _revealedProviderIds = <String>{};
  final http.Client _directCheckClient = http.Client();

  @override
  void dispose() {
    _directCheckClient.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _checkServer();
  }

  Future<void> _checkServer() async {
    if (mounted) {
      setState(() {
        _checking = true;
        _error = null;
      });
    }

    try {
      final scraperApiUrl =
          context.read<AppDependencyProvider>().flixquestAPIURLV2;
      final snapshot =
          await ScraperApi(scraperApiUrl).getProviderHealthStatus();
      // Check direct providers (Hampi, Nalanda, Dholavira, Travancore)
      // in parallel —
      // these don't go through the scraper API, so they need their own check.
      final directResults = await _checkDirectProviders();
      final allProviders = [...snapshot.providers, ...directResults];
      final online = allProviders.where((p) => p.online).length;
      final merged = ProviderHealthSnapshot(
        interval: snapshot.interval,
        total: allProviders.length,
        online: online,
        offline: allProviders.length - online,
        providers: allProviders,
        startedAt: snapshot.startedAt,
        updatedAt: snapshot.updatedAt,
        methodology: snapshot.methodology,
      );
      if (!mounted) return;
      setState(() => _snapshot = merged);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// Pings the eight direct providers (Hampi, Nalanda, Dholavira,
  /// Travancore, Madurai, Dwaraka, Ujjain, Thanjavur) and returns a
  /// health result for each. Any HTTP response (even 4xx) means the
  /// server is up; only connection failures, timeouts, or 5xx =
  /// offline.
  Future<List<ProviderHealthResult>> _checkDirectProviders() async {
    const checks = <MapEntry<String, String>>[
      MapEntry('direct:castle', 'https://api.fstcy.com'),
      MapEntry('direct:netmirror', 'https://net79.cc'),
      MapEntry('direct:mxplayer', 'https://api.mxplayer.in'),
      MapEntry('direct:youtube', 'https://www.youtube.com'),
      MapEntry('direct:dramacool', 'https://asianc.id'),
      MapEntry('direct:flixhq', 'https://flixhq.to'),
      MapEntry('direct:moviesdrive', 'https://new5.moviesdrive.cyou'),
      MapEntry('direct:hdhub4u', 'https://new17.hdhub4u.cl'),
    ];
    const names = <String, String>{
      'direct:castle': 'Hampi',
      'direct:netmirror': 'Nalanda',
      'direct:mxplayer': 'Dholavira',
      'direct:youtube': 'Travancore',
      'direct:dramacool': 'Madurai',
      'direct:flixhq': 'Dwaraka',
      'direct:moviesdrive': 'Ujjain',
      'direct:hdhub4u': 'Thanjavur',
    };
    final results = await Future.wait(
      checks.map((check) async {
        final stopwatch = Stopwatch()..start();
        var online = false;
        try {
          final response = await _directCheckClient
              .get(Uri.parse(check.value))
              .timeout(const Duration(seconds: 10));
          online = response.statusCode < 500;
        } catch (_) {
          online = false;
        } finally {
          stopwatch.stop();
        }
        return ProviderHealthResult(
          id: check.key,
          alias: names[check.key] ?? check.key,
          name: names[check.key],
          online: online,
          requestTime: stopwatch.elapsed,
        );
      }),
    );
    return results;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        top: true,
        bottom: false,
        // Beta110 item 5: the header floats over the scrolling status,
        // transparent like Home's — the back circle, the "Check server
        // status" title pill (centre aligned) and the refresh circle
        // float, and the list runs under them. The scroll view's top
        // padding clears the floating block (8 + 48 + 8). The header
        // keeps the old bar's 760 content width on tablets.
        child: Stack(
          children: <Widget>[
            SkeletonSwitcher(
              loading: _snapshot == null && _checking,
              skeleton: const _StatusSkeleton(),
              child: _buildBody(),
            ),
            Positioned(
              top: AppSpace.sm,
              left: 0,
              right: 0,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: GlassHeaderRow(
                      glass: true,
                      title: tr('check_server'),
                      trailing: GlassRoundButton(
                        glass: true,
                        size: 40,
                        tooltip: tr('check'),
                        icon: PhosphorIcons.arrowsClockwise(),
                        onPressed: _checking ? null : _checkServer,
                      ),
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

  Widget _buildBody() {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return EmptyState.error(
        title: tr('provider_health_unavailable'),
        message: tr('check_connection'),
        onRetry: _checkServer,
      );
    }
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return RefreshIndicator(
      color: palette.foreground,
      backgroundColor: palette.raisedSurface,
      onRefresh: _checkServer,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverReadableWidth(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.only(
                  top: AppSpace.sm + 48.0 + AppSpace.sm,
                  bottom: AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
                ),
                sliver: SliverList.list(children: [
                  if (_error != null)
                    Padding(
                      padding:
                          EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
                      child: DetailsMessage(
                        message: tr('check_connection'),
                        onRetry: _checkServer,
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: _buildOverview(snapshot),
                  ),
                  // Beta91 item 2 (correction of beta90 item 14): the
                  // "Providers list" pill and the total are SEPARATE —
                  // the list name in its own pill, and the total in its
                  // own separate glassmorphic circle beside it, NOT
                  // nested inside the pill. The double-tap still reveals
                  // the providers' real names, as before — it now lives
                  // on the whole header row.
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      AppSpace.xxl,
                      gutter,
                      AppSpace.md,
                    ),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () {
                        setState(() {
                          if (_revealedProviderIds.length ==
                              snapshot.providers.length) {
                            _revealedProviderIds.clear();
                          } else {
                            _revealedProviderIds
                                .addAll(snapshot.providers.map((p) => p.id));
                          }
                        });
                      },
                      child: _ProvidersListHeader(
                        total: snapshot.providers.length,
                      ),
                    ),
                  ),
                  if (snapshot.providers.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: gutter),
                      child:
                          DetailsMessage(message: tr('provider_health_empty')),
                    )
                  else ...[
                    ..._buildProviderGroup(
                      label: tr('provider_online_servers'),
                      providers: snapshot.providers
                          .where((p) => p.online)
                          .toList(growable: false),
                    ),
                    ..._buildProviderGroup(
                      label: tr('provider_offline_servers'),
                      providers: snapshot.providers
                          .where((p) => !p.online)
                          .toList(growable: false),
                    ),
                  ],
                ]),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Beta91 item 2 (correction of beta90 item 14): one provider group —
  /// a muted small-caps heading in the old "PROVIDER HEALTH" style, with
  /// the group's count on the right, then that group's rows in ONE
  /// One UI-style grouped block — the same plain grouped-rows model as
  /// the My Flix Settings group ([PlainGroupCard] with hairline dividers),
  /// NOT one glass pill per row. An empty group renders nothing.
  List<Widget> _buildProviderGroup({
    required String label,
    required List<ProviderHealthResult> providers,
  }) {
    if (providers.isEmpty) return const <Widget>[];
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return <Widget>[
      KickerHeading(
        label,
        padding: EdgeInsetsDirectional.fromSTEB(
          gutter,
          AppSpace.lg,
          gutter,
          AppSpace.xs,
        ),
        trailing: Text(
          '${providers.length}',
          style: AppType.metadata.copyWith(color: palette.mutedText),
        ),
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: PlainGroupCard(
          borderRadius: BorderRadius.circular(16),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                for (var i = 0; i < providers.length; i++) ...<Widget>[
                  _buildProviderRow(providers[i]),
                  if (i != providers.length - 1)
                    Divider(height: 1, thickness: 1, color: palette.hairline),
                ],
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildOverview(ProviderHealthSnapshot snapshot) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final healthy = snapshot.offline == 0 && snapshot.total > 0;
    final unavailable = snapshot.online == 0;
    final statusText = healthy
        ? tr('server_working')
        : unavailable
            ? tr('server_down')
            : tr('provider_health_degraded');
    final percentage = (snapshot.availability * 100).round();
    final updatedAt = snapshot.updatedAt?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final updatedText = updatedAt == null
        ? null
        : '${localizations.formatMediumDate(updatedAt)} · '
            '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(updatedAt))}';
    final intervalMinutes = snapshot.interval.inMinutes;
    // Beta90 item 14: the flat status card is glass now.
    return GlassCard(
      borderRadius: BorderRadius.circular(AppRadii.hero),
      // Beta93 item 4: Christmas snow settles on the status card.
      snowCap: true,
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox.square(
                dimension: 84,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 78,
                      child: CircularProgressIndicator(
                        value: snapshot.availability.clamp(0.0, 1.0),
                        strokeWidth: 7,
                        strokeCap: StrokeCap.round,
                        color: unavailable ? error : palette.foreground,
                        backgroundColor: palette.idleFill,
                      ),
                    ),
                    Text(
                      '$percentage%',
                      style: AppType.sectionHeader.copyWith(
                        fontFamily: AppType.bold,
                        color: palette.foreground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.xl),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusText,
                      style: AppType.sectionHeader.copyWith(
                        fontFamily: AppType.bold,
                        fontSize: 20,
                        color: unavailable ? error : palette.foreground,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      tr(
                        'provider_availability',
                        namedArgs: {'percentage': '$percentage'},
                      ),
                      style: AppType.body.copyWith(color: palette.mutedText),
                    ),
                    if (updatedText != null) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        '${tr('last_updated')}: $updatedText',
                        style: AppType.metadata.copyWith(
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xl),
          Row(
            children: [
              Expanded(
                child: _buildMetric(tr('provider_online'), snapshot.online),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: _buildMetric(
                  tr('provider_offline'),
                  snapshot.offline,
                  warn: snapshot.offline > 0,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: _buildMetric(tr('provider_total'), snapshot.total),
              ),
            ],
          ),
          if (intervalMinutes > 0) ...[
            const SizedBox(height: AppSpace.lg),
            Text(
              tr(
                'provider_health_interval',
                namedArgs: {'minutes': '$intervalMinutes'},
              ),
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetric(String label, int value, {bool warn = false}) {
    final palette = AppPalette.of(context);
    // Beta90 item 14: the metric tiles are glass, not flat fills.
    return GlassCard(
      borderRadius: BorderRadius.circular(AppRadii.card),
      blur: false,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Column(
        children: [
          Text(
            '$value',
            style: AppType.sectionHeader.copyWith(
              fontFamily: AppType.bold,
              color: warn
                  ? Theme.of(context).colorScheme.error
                  : palette.foreground,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.metadata.copyWith(color: palette.mutedText),
          ),
        ],
      ),
    );
  }

  Widget _buildProviderRow(ProviderHealthResult provider) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final revealed = _revealedProviderIds.contains(provider.id);
    // Beta91 item 2: the row is a bare row inside the group's
    // [PlainGroupCard] — no glass card of its own, no outer margins.
    // The double-tap still reveals this provider's real name.
    return GestureDetector(
      onDoubleTap: () => setState(() {
        if (!_revealedProviderIds.remove(provider.id)) {
          _revealedProviderIds.add(provider.id);
        }
      }),
      child: ListRow(
        icon: provider.online
            ? PhosphorIcons.checkCircle()
            : PhosphorIcons.warningCircle(),
        label: revealed ? provider.originalName : provider.displayName,
        subtitle: tr(
          'provider_response_time',
          namedArgs: {
            'milliseconds': '${provider.requestTime.inMilliseconds}',
          },
        ),
        trailing: Text(
          provider.online ? tr('provider_online') : tr('provider_offline'),
          style: AppType.cardTitle.copyWith(
            fontSize: 13,
            color: provider.online ? palette.mutedText : error,
          ),
        ),
      ),
    );
  }
}

/// Beta91 item 2 (correction of beta90 item 14): the providers list
/// header as TWO separate pieces — "Providers list" in its own glass
/// pill, and the total provider count in its own separate glassmorphic
/// circle beside it (48dp, matching the pill's height). The circle is
/// NOT nested inside the pill. The circle keeps the beta90 accent tint
/// so it still reads as the total badge.
class _ProvidersListHeader extends StatelessWidget {
  const _ProvidersListHeader({required this.total});

  final int total;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox(
      height: 48,
      child: Row(
        children: <Widget>[
          Expanded(
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 12,
              // Beta115: the provider-list title pill is frosted at
              // the pill standard when the toggle is on.
              glass: true,
              maxSigma: LiquidGlass.pillBlurSigma,
              child: Center(
                child: Text(
                  tr('provider_list'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppType.semiBold,
                    fontSize: 17,
                    height: 1.2,
                    color: palette.foreground,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.md),
          SizedBox.square(
            dimension: 48,
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 12,
              tint:
                  LiquidGlass.accentOf(context).withValues(alpha: 0.22),
              borderColor:
                  LiquidGlass.accentOf(context).withValues(alpha: 0.5),
              // Beta115: the accent circle is a frosted pill at the
              // pill standard when the toggle is on.
              glass: true,
              maxSigma: LiquidGlass.pillBlurSigma,
              child: Center(
                child: Text(
                  '$total',
                  style: TextStyle(
                    fontFamily: AppType.bold,
                    fontSize: 16,
                    color: palette.foreground,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The status page's shape while the first check runs.
class _StatusSkeleton extends StatelessWidget {
  const _StatusSkeleton();

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return SkeletonPulse(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppSpace.xs, gutter, 0),
              child: const SkeletonBlock(height: 210, radius: AppRadii.hero),
            ),
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                gutter,
                AppSpace.xxl,
                gutter,
                AppSpace.sm,
              ),
              child: const SkeletonBlock.line(width: 120, height: 11),
            ),
            const ListSkeleton(
              rows: 6,
              leadingWidth: 22,
              leadingHeight: 22,
              circle: true,
            ),
          ],
        ),
      ),
    );
  }
}
