import 'dart:convert';

import 'package:http/http.dart' as http;

import 'common.dart';
import 'crypto_js.dart';

/// Dwaraka — FlixHQ direct provider (general movies/TV).
///
/// Ported from the movie-web providers repo (`sussy-code/providers`,
/// `src/providers/sources/flixhq` + `src/providers/embeds/upcloud`):
/// title search on the FlixHQ app, server listing through its
/// `/ajax/` endpoints, stream resolution through the UpCloud/VidCloud
/// embed (rabbitstream.net `getSources`, AES-encrypted `sources`
/// payload when it is not plain JSON).
///
/// Live status 2026-11-28: the movie-web base `flixhq.to` is
/// unreachable from this sandbox (the egress proxy refuses the
/// tunnel) and dead on Jio too (on-device log: Wonka / Dune: Part
/// Two "no match found"). The beta124 re-base to `flixhqz.com`
/// FAILED and was NOT shipped: the live mirror's search page is a
/// JS-rendered SPA whose search API endpoint could not be
/// identified from the page or its scripts, and its detail page
/// exposes server buttons (srv-1/2/5) plus a player host
/// (ployan.live) but no stream URL path could be established from
/// the sandbox — shipping a search-only Dwaraka (titles that never
/// play) was rejected as worse than not-found. This port follows
/// the maintained movie-web source exactly and fails gracefully
/// (not-found, never a throw) when the base does not answer. A
/// future re-base needs the flixhqz.com search/stream endpoints
/// reversed from a live browser session with network logging.
abstract final class FlixHQ {
  static const _base = 'https://flixhq.to';
  static const _rabbitStream = 'https://rabbitstream.net';

  static const _timeout = Duration(seconds: 15);
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static Map<String, String> _headers(String referer) => {
        'User-Agent': _userAgent,
        'Referer': referer,
      };

  static Future<http.Response?> _get(
    String url, {
    http.Client? client,
    Map<String, String>? extraHeaders,
  }) async {
    try {
      final headers = {..._headers('$_base/'), ...?extraHeaders};
      final response = await (client == null
              ? http.get(Uri.parse(url), headers: headers)
              : client.get(Uri.parse(url), headers: headers))
          .timeout(_timeout);
      return response;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _getBody(
    String url, {
    http.Client? client,
    Map<String, String>? extraHeaders,
  }) async {
    final response =
        await _get(url, client: client, extraHeaders: extraHeaders);
    if (response == null || response.statusCode != 200) return null;
    return response.body;
  }

  static String _normalized(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .split(' ')
      .where((token) => token.isNotEmpty)
      .join(' ');

  static List<_FlixHqHit> _parseSearchResults(String html) {
    final out = <_FlixHqHit>[];
    final seen = <String>{};
    // One .flw-item block carries poster link, title and year. The
    // href may be quoted or bare and relative or absolute.
    final itemPattern = RegExp(
      r'''<div class="film-poster">.*?<a[^>]*href=["']?([^"'\s>]+)["']?[^>]*>.*?<h2[^>]*>\s*<a[^>]*title="([^"]*)"[^>]*>.*?<span[^>]*>(\d{4})''',
      caseSensitive: false,
      dotAll: true,
    );
    for (final match in itemPattern.allMatches(html)) {
      var id = match.group(1) ?? '';
      final title = match.group(2)?.trim() ?? '';
      final year = int.tryParse(match.group(3) ?? '');
      if (id.isEmpty || title.isEmpty) continue;
      if (id.startsWith('/')) id = id.substring(1);
      if (!id.startsWith('http')) id = '$_base/$id';
      if (!seen.add(id)) continue;
      out.add(_FlixHqHit(id: id, title: title, year: year));
    }
    return out;
  }

  static _FlixHqHit? _pickMatch(
    List<_FlixHqHit> hits,
    String title,
    int? releaseYear,
  ) {
    final wanted = _normalized(title);
    _FlixHqHit? loose;
    for (final hit in hits) {
      final candidate = _normalized(hit.title);
      final yearOk = releaseYear == null ||
          hit.year == null ||
          (hit.year! - releaseYear).abs() <= 1;
      if (candidate == wanted && yearOk) return hit;
      if (loose == null &&
          yearOk &&
          (candidate.contains(wanted) || wanted.contains(candidate))) {
        loose = hit;
      }
    }
    return loose ?? (hits.isNotEmpty ? hits.first : null);
  }

  static Future<String?> _searchId(
    String title,
    int? releaseYear, {
    http.Client? client,
  }) async {
    final slug = title.replaceAll(RegExp(r'[^a-z0-9A-Z]'), '-');
    final html = await _getBody('$_base/search/$slug', client: client);
    if (html == null) return null;
    final hits = _parseSearchResults(html);
    if (hits.isEmpty) return null;
    return _pickMatch(hits, title, releaseYear)?.id;
  }

  /// `.nav-item > a` server rows: title + data-linkid (movie) or
  /// data-id (show). Attribute order varies, so each anchor tag is
  /// scanned for both attributes.
  static List<_FlixHqServer> _parseServers(String html) {
    final out = <_FlixHqServer>[];
    final tagPattern = RegExp(r'<a\s[^>]*>', caseSensitive: false);
    for (final match in tagPattern.allMatches(html)) {
      final tag = match.group(0)!;
      final title = RegExp(r'''title="([^"]*)"''')
          .firstMatch(tag)
          ?.group(1)
          ?.trim();
      final linkId = RegExp(r'''data-(?:linkid|id)="([^"]*)"''')
          .firstMatch(tag)
          ?.group(1);
      if (title == null || title.isEmpty) continue;
      if (linkId == null || linkId.isEmpty) continue;
      out.add(_FlixHqServer(embed: title, episodeId: linkId));
    }
    return out;
  }

  static Future<String?> _sourceLink(
    String episodeId, {
    http.Client? client,
  }) async {
    final body = await _getBody(
      '$_base/ajax/sources/$episodeId',
      client: client,
      extraHeaders: {'X-Requested-With': 'XMLHttpRequest'},
    );
    if (body == null) return null;
    try {
      final obj = jsonDecode(body);
      if (obj is Map<String, dynamic>) {
        final link = obj['link']?.toString() ?? '';
        return link.isNotEmpty ? link : null;
      }
    } catch (_) {}
    return null;
  }

  static Future<ProviderLoadResult> _resolveEmbed(
    String embedUrl, {
    http.Client? client,
  }) async {
    // UpCloud and VidCloud share the rabbitstream embed; only the
    // host differs. embed-5 behaves as embed-4 for getSources.
    final normalized = embedUrl.replaceAll('embed-5', 'embed-4');
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: invalid embed link',
      );
    }
    final segments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: invalid embed link',
      );
    }
    final dataId = segments.last;
    final origin = '${uri.scheme}://${uri.host}';
    final sourcesBody = await _getBody(
      '$origin/ajax/embed-4/getSources?id=$dataId',
      client: client,
      extraHeaders: {
        'Referer': origin,
        'X-Requested-With': 'XMLHttpRequest',
      },
    );
    if (sourcesBody == null) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: the embed did not answer',
      );
    }
    Map<String, dynamic>? sourcesJson;
    try {
      final obj = jsonDecode(sourcesBody);
      if (obj is Map<String, dynamic>) sourcesJson = obj;
    } catch (_) {}
    if (sourcesJson == null) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: the embed returned an unexpected response',
      );
    }
    final rawSources = sourcesJson['sources']?.toString() ?? '';
    String? playlist;
    try {
      final parsed = jsonDecode(rawSources);
      if (parsed is List && parsed.isNotEmpty) {
        playlist = parsed.first['file']?.toString();
      }
    } catch (_) {
      // Not plain JSON: the encrypted path below.
    }
    playlist ??= await _decryptUpCloudSources(rawSources, client: client);
    if (playlist == null || playlist.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: no stream found in the embed',
      );
    }
    final subtitles = <RegularSubtitleLinks>[];
    final tracks = sourcesJson['tracks'];
    if (tracks is List) {
      for (final track in tracks) {
        if (track is! Map<String, dynamic>) continue;
        if (track['kind']?.toString() != 'captions') continue;
        final file = track['file']?.toString() ?? '';
        if (file.isEmpty) continue;
        subtitles.add(RegularSubtitleLinks(
          url: file,
          language: track['label']?.toString() ?? 'Unknown',
        ));
      }
    }
    return ProviderLoadResult(
      success: true,
      videoLinks: [
        RegularVideoLinks(
          url: playlist,
          quality: 'auto',
          server: 'UpCloud',
          isM3U8: true,
          headers: {
            'Referer': '$_rabbitStream/',
            'Origin': _rabbitStream,
          },
        ),
      ],
      subtitleLinks: subtitles,
    );
  }

  static Future<String?> _decryptUpCloudSources(
    String encrypted,
    {
    http.Client? client,
  }) async {
    try {
      final script = await _getBody(
        '$_rabbitStream/js/player/prod/e4-player.min.js'
        '?v=${DateTime.now().millisecondsSinceEpoch}',
        client: client,
      );
      if (script == null) return null;
      final keyParts = extractUpCloudKey(script);
      if (keyParts == null) return null;
      var extractedKey = '';
      var stripped = encrypted;
      var offset = 0;
      for (final (start, length) in keyParts) {
        final s = start + offset;
        final e = s + length;
        if (s < 0 || e > encrypted.length) return null;
        extractedKey += encrypted.substring(s, e);
        stripped = stripped.replaceFirst(encrypted.substring(s, e), '');
        offset += length;
      }
      final decrypted = decryptCryptoJsAes(stripped, extractedKey);
      if (decrypted == null) return null;
      final parsed = jsonDecode(decrypted);
      if (parsed is List && parsed.isNotEmpty) {
        return parsed.first['file']?.toString();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<ProviderLoadResult> _resolveServers(
    List<_FlixHqServer> servers, {
    http.Client? client,
  }) async {
    for (final server in servers) {
      final embed = server.embed.toLowerCase();
      if (embed != 'upcloud' &&
          embed != 'vidcloud' &&
          embed != 'server upcloud' &&
          embed != 'server vidcloud') {
        continue;
      }
      final link = await _sourceLink(server.episodeId, client: client);
      if (link == null) continue;
      final result = await _resolveEmbed(link, client: client);
      if (result.success && result.videoLinks?.isNotEmpty == true) {
        return result;
      }
    }
    return const ProviderLoadResult(
      errorMessage: 'Dwaraka: no playable UpCloud/VidCloud server found',
    );
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    int? releaseYear,
    int? runtimeMinutes,
    http.Client? client,
  }) async {
    final wantedTitle = title?.trim() ?? '';
    if (wantedTitle.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: title is required for search',
      );
    }
    try {
      final id = await _searchId(wantedTitle, releaseYear, client: client);
      if (id == null) {
        return ProviderLoadResult(
          errorMessage: 'Dwaraka: no match found for "$wantedTitle"',
        );
      }
      final parts = id.split('-');
      final episodeId = parts.isNotEmpty ? parts.last : '';
      if (episodeId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: invalid match',
        );
      }
      final episodesHtml = await _getBody(
        '$_base/ajax/movie/episodes/$episodeId',
        client: client,
      );
      if (episodesHtml == null) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: the episode list did not answer',
        );
      }
      return _resolveServers(_parseServers(episodesHtml), client: client);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Dwaraka: $error');
    }
  }

  static Future<ProviderLoadResult> loadEpisode({
    required int tvId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    http.Client? client,
  }) async {
    final wantedTitle = title?.trim() ?? '';
    if (wantedTitle.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: title is required for search',
      );
    }
    if (seasonNumber <= 0 || episodeNumber <= 0) {
      return const ProviderLoadResult(
        errorMessage: 'Dwaraka: invalid season/episode number',
      );
    }
    try {
      final id = await _searchId(wantedTitle, null, client: client);
      if (id == null) {
        return ProviderLoadResult(
          errorMessage: 'Dwaraka: no match found for "$wantedTitle"',
        );
      }
      final parts = id.split('-');
      final showId = parts.isNotEmpty ? parts.last : '';
      if (showId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: invalid match',
        );
      }
      final seasonsHtml = await _getBody(
        '$_base/ajax/season/list/$showId',
        client: client,
      );
      if (seasonsHtml == null) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: the season list did not answer',
        );
      }
      String? seasonId;
      final seasonPattern = RegExp(
        r'''<a[^>]*class="[^"]*dropdown-item[^"]*"[^>]*data-id="([^"]+)"[^>]*>([^<]*)</a>''',
        caseSensitive: false,
      );
      for (final match in seasonPattern.allMatches(seasonsHtml)) {
        if (match.group(2)?.trim() == 'Season $seasonNumber') {
          seasonId = match.group(1);
          break;
        }
      }
      if (seasonId == null) {
        return ProviderLoadResult(
          errorMessage: 'Dwaraka: season $seasonNumber not found',
        );
      }
      final seasonHtml = await _getBody(
        '$_base/ajax/season/episodes/$seasonId',
        client: client,
      );
      if (seasonHtml == null) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: the episode list did not answer',
        );
      }
      String? episodeId;
      for (final server in _parseServers(seasonHtml)) {
        if (server.embed.startsWith('Eps $episodeNumber')) {
          episodeId = server.episodeId;
          break;
        }
      }
      if (episodeId == null) {
        return ProviderLoadResult(
          errorMessage:
              'Dwaraka: episode $episodeNumber not found in season $seasonNumber',
        );
      }
      final serversHtml = await _getBody(
        '$_base/ajax/episode/servers/$episodeId',
        client: client,
      );
      if (serversHtml == null) {
        return const ProviderLoadResult(
          errorMessage: 'Dwaraka: the server list did not answer',
        );
      }
      return _resolveServers(_parseServers(serversHtml), client: client);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Dwaraka: $error');
    }
  }
}

/// Extracts the (start, length) key slices from rabbitstream's
/// e4-player.min.js, ported from movie-web's upcloud `extractKey`:
/// the last `switch` before `partKeyStartPosition` maps case values
/// to two variables each, and each variable's last `=0x...`
/// assignment in the script is the number. Returns null when the
/// switch or any variable assignment cannot be found. Exposed for
/// tests; the player JS changes shape when rabbitstream updates it.
List<(int, int)>? extractUpCloudKey(String script) {
  final startOfSwitch = script.lastIndexOf('switch');
  final endOfCases = script.indexOf('partKeyStartPosition');
  if (startOfSwitch < 0 || endOfCases < 0 || endOfCases <= startOfSwitch) {
    return null;
  }
  final switchBody = script.substring(startOfSwitch, endOfCases);
  final pairs = <(int, int)>[];
  final casePattern = RegExp(
    r':[a-zA-Z0-9]+=([a-zA-Z0-9]+),[a-zA-Z0-9]+=([a-zA-Z0-9]+);',
  );
  for (final match in casePattern.allMatches(switchBody)) {
    final numbers = <int>[];
    for (final varName in [match.group(1)!, match.group(2)!]) {
      final varPattern =
          RegExp('${RegExp.escape(varName)}=0x([a-zA-Z0-9]+)');
      final varMatches = varPattern.allMatches(script).toList();
      if (varMatches.isEmpty) return null;
      final number =
          int.tryParse(varMatches.last.group(1)!, radix: 16);
      if (number == null) return null;
      numbers.add(number);
    }
    pairs.add((numbers[0], numbers[1]));
  }
  return pairs.isEmpty ? null : pairs;
}

class _FlixHqHit {
  const _FlixHqHit({
    required this.id,
    required this.title,
    required this.year,
  });

  final String id;
  final String title;
  final int? year;
}

class _FlixHqServer {
  const _FlixHqServer({required this.embed, required this.episodeId});

  final String embed;
  final String episodeId;
}
