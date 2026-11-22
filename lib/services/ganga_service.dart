import 'package:flutter/services.dart';

import '../models/live_tv.dart';
import 'daddylive_service.dart';

/// One entry of the bundled Ganga playlist: the channel as viewers see it,
/// the stream URL to play, and any headers the stream's host requires.
class GangaChannel {
  const GangaChannel({
    required this.channel,
    required this.url,
    this.headers = const <String, String>{},
  });

  final Channel channel;
  final String url;
  final Map<String, String> headers;
}

/// Parses a curated M3U playlist into [GangaChannel]s.
///
/// Each entry is an `#EXTINF` line carrying `tvg-id`, `tvg-logo`,
/// `group-title` and optionally `http-user-agent`, followed by the stream
/// URL on the next non-comment line. Entries without an id, a name or a
/// usable http(s) URL are skipped, as are later entries repeating an id.
List<GangaChannel> parseGangaPlaylist(String playlist) {
  final channels = <GangaChannel>[];
  final seenIds = <String>{};
  final lines = playlist.split('\n');
  var index = 0;
  while (index < lines.length) {
    final line = lines[index].trim();
    index++;
    if (!line.startsWith('#EXTINF:')) continue;
    final attributes = <String, String>{};
    for (final match
        in RegExp(r'''([\w-]+)\s*=\s*"([^"]*)"''').allMatches(line)) {
      attributes[match.group(1)!] = match.group(2)!;
    }
    final name = line.contains(',')
        ? line.substring(line.lastIndexOf(',') + 1).trim()
        : '';
    final id = attributes['tvg-id']?.trim() ?? '';
    var url = '';
    while (index < lines.length) {
      final candidate = lines[index].trim();
      // A new entry starts here: this one has no URL of its own.
      if (candidate.startsWith('#EXTINF:')) break;
      index++;
      if (candidate.startsWith('#') || candidate.isEmpty) continue;
      url = candidate;
      break;
    }
    if (id.isEmpty || name.isEmpty || url.isEmpty) continue;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      continue;
    }
    if (!seenIds.add(id)) continue;
    final logo = attributes['tvg-logo']?.trim();
    final category = attributes['group-title']?.trim();
    final userAgent = attributes['http-user-agent']?.trim();
    channels.add(
      GangaChannel(
        channel: Channel(
          id: '${GangaService.idPrefix}$id',
          name: name,
          categories: category == null || category.isEmpty
              ? const <String>[]
              : <String>[category],
          logo: logo == null || logo.isEmpty ? null : logo,
        ),
        url: url,
        headers: userAgent == null || userAgent.isEmpty
            ? const <String, String>{}
            : <String, String>{'User-Agent': userAgent},
      ),
    );
  }
  return channels;
}

/// Ganga: free Indian channels from public playlists.
///
/// Unlike Awash and Abay, there is no server behind this source at all. The
/// catalog is a curated subset bundled with the app
/// (`assets/live_tv/ganga.m3u`); every stream in it was probe-verified
/// working. It started in beta81 as clean streams only — Doordarshan, free
/// news on the broadcasters' own CDNs, and ad-supported FAST movies and
/// music — and beta82 added restreams of pay channels (only after Aadil
/// approved restreams) plus more Malayalam and Tamil channels swept from
/// the public iptv-org language lists. There is no EPG yet, like Abay.
/// Streams rot fast, so entries must be re-verified periodically rather
/// than assumed working forever.
class GangaService implements LiveTvService {
  GangaService({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  /// Marks Ganga's channel IDs, which would otherwise collide with Awash's
  /// and Abay's in favourites, recents and the player.
  static const idPrefix = 'ganga:';

  static const assetPath = 'assets/live_tv/ganga.m3u';

  static const _noStream = 'The channel returned no playable stream.';

  final AssetBundle _bundle;
  List<GangaChannel>? _entries;

  @override
  Future<DaddyLiveCatalog> getCatalog({bool refresh = false}) async {
    final entries = await _load();
    final categories = <String>{};
    for (final entry in entries) {
      categories.addAll(entry.channel.categories);
    }
    final sortedCategories = categories.toList()..sort();
    return DaddyLiveCatalog(
      channels: <Channel>[for (final entry in entries) entry.channel],
      epg: const DaddyLiveEpg(timezone: '', days: <DaddyLiveEpgDay>[]),
      categories: sortedCategories,
    );
  }

  /// Plays the playlist URL as it comes: most entries are direct HLS
  /// streams, and NTV already proves direct URLs play fine.
  ///
  /// A handful of entries are raw MPEG-TS streams served over HTTP (no
  /// .m3u8 playlist). Those must not be handed to the HLS source, which
  /// expects a playlist and never loads them — they are marked 'ts' so the
  /// player feeds them to the progressive source (TS extractor) instead.
  @override
  Future<DaddyLiveStream> getStream(String channelId) async {
    final entries = await _load();
    final id = channelId.startsWith(idPrefix)
        ? channelId.substring(idPrefix.length)
        : channelId;
    final entry = entries
        .where((candidate) => candidate.channel.id == '$idPrefix$id')
        .firstOrNull;
    if (entry == null || entry.url.isEmpty) {
      throw const DaddyLiveException(_noStream);
    }
    final isHls = entry.url.toLowerCase().contains('.m3u8');
    return DaddyLiveStream(
      url: entry.url,
      headers: entry.headers,
      embedUrl: '',
      mediaType: isHls ? 'hls' : 'ts',
    );
  }

  Future<List<GangaChannel>> _load() async {
    final cached = _entries;
    if (cached != null) return cached;
    final parsed = parseGangaPlaylist(await _bundle.loadString(assetPath));
    _entries = parsed;
    return parsed;
  }

  @override
  void close() {}
}
