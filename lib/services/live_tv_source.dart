import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/live_tv_database_controller.dart';
import 'daddylive_service.dart';
import 'dlhd_browser_session.dart';
import 'ganga_service.dart';
import 'kaveri_service.dart';
import 'ntv_service.dart';

/// The live TV catalogs offered side by side. Each keeps its own favourites,
/// recents and cached catalog.
enum LiveTvSource {
  daddyLive(
    id: 'daddylive',
    label: 'Awash',
    analyticsName: 'DaddyLive',
    reportId: 'dlhd',
    hasSchedule: true,
  ),
  ntv(
    id: 'ntv',
    label: 'Abay',
    analyticsName: 'NTV',
    reportId: 'ntv',
    hasSchedule: false,
  ),
  ganga(
    id: 'ganga',
    label: 'Ganga',
    analyticsName: 'IptvOrg',
    reportId: 'ganga',
    hasSchedule: false,
  ),
  kaveri(
    id: 'kaveri',
    label: 'Kaveri',
    analyticsName: 'Kaveri',
    reportId: 'kaveri',
    hasSchedule: true,
  );

  const LiveTvSource({
    required this.id,
    required this.label,
    required this.analyticsName,
    required this.reportId,
    required this.hasSchedule,
  });

  /// Whether the source offers a schedule beside its channels; without one,
  /// only the channels are shown.
  final bool hasSchedule;

  /// Names its local store; DaddyLive's predates the others and keeps its
  /// original name.
  final String id;

  /// The name viewers see. Like the movie sources' aliases from the scraper,
  /// a river name rather than the upstream's brand.
  final String label;

  /// The upstream's own name, for analytics only.
  final String analyticsName;

  /// The provider named in stream reports.
  final String reportId;

  static const _lastUsedKey = 'live_tv_source_v1';

  /// The sources the picker offers. Kaveri is hidden while its kill-switch
  /// is off; the others are always offered.
  static List<LiveTvSource> available({required bool kaveriEnabled}) =>
      <LiveTvSource>[
        for (final source in values)
          if (source != kaveri || kaveriEnabled) source,
      ];

  /// The source a channel ID belongs to.
  static LiveTvSource forChannel(String channelId) {
    if (channelId.startsWith(NtvService.idPrefix)) return ntv;
    if (channelId.startsWith(GangaService.idPrefix)) return ganga;
    if (channelId.startsWith(KaveriService.idPrefix)) return kaveri;
    return daddyLive;
  }

  LiveTvService createService(
    String baseUrl, {
    required String Function() kaveriApiHost,
    required bool Function() kaveriEnabled,
    DlhdTicketSource? dlhdTicketSource,
  }) =>
      switch (this) {
        daddyLive => DaddyLiveService(
              baseUrl: baseUrl,
              ticketSource: dlhdTicketSource,
            ),
        ntv => NtvService(baseUrl: baseUrl),
        // Ganga needs no server at all: its catalog is bundled with the app.
        ganga => GangaService(),
        // Kaveri reads its host and kill-switch live, so flipping the
        // Remote Config flag takes effect without an app restart.
        kaveri => KaveriService(
              apiHost: kaveriApiHost,
              enabled: kaveriEnabled,
            ),
      };

  LiveTVDatabaseController database() =>
      LiveTVDatabaseController(namespace: id);

  /// The source the viewer last browsed, DaddyLive at first.
  static Future<LiveTvSource> lastUsed() async {
    final preferences = await SharedPreferences.getInstance();
    final id = preferences.getString(_lastUsedKey);
    return values.where((source) => source.id == id).firstOrNull ?? daddyLive;
  }

  Future<void> remember() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_lastUsedKey, id);
  }
}
