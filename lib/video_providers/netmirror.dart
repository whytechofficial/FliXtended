import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'common.dart';
import 'kanchipuram.dart';

/// Nalanda (NetMirror) direct provider.
///
/// Fallback chain (Dec 22, 2026):
/// (a) Family A embed: `GET /watch-tmdb/{id}?type=` scrape `data-et` →
///     `GET /api/embed-tmdb/{id}?et=` → streams. `noSource` is NEVER cached.
/// (b) On `noSource`/error: Family A resolve
///     `GET /api/aoneroom/resolve?type=&title=&year=` across title variants
///     (TMDB title, original title, punctuation-stripped) → cache stable
///     `subjectId`/`detailPath` dubs per TMDB id → play directly via the shared
///     Fix 1 [Kanchipuram.playDubs] Play v2 flow (no duplicated play logic).
/// (c) On resolve miss: classic family search
///     `GET {classicSearchHost}/api/search2/{query}?page=0` for exact title+year
///     per-language subject discovery. Does NOT hardcode any watchbox JS bundle
///     token (forbidden by policy); if classic subjects cannot be played cleanly
///     without that token, returns an honest not-found so Kanchipuram/Somnath
///     cover the title.
class NetMirror {
  static const defaultBases = <String>[
    'https://net78.cc',
  ];

  static const defaultClassicSearchHost = 'https://api2.imdb4.shop';
  static const defaultClassicPlayHosts = <String>[
    'https://bet.watch22.shop',
    'https://play3.watch21.shop',
  ];

  static List<String> _remoteBases = const <String>[];
  static String _classicSearchHost = defaultClassicSearchHost;
  static List<String> _classicPlayHosts =
      List<String>.of(defaultClassicPlayHosts);

  /// Stable in-memory cache of resolved `subjectId`/`detailPath` dubs per
  /// TMDB key (`movie:<id>` or `tv:<id>`). Embed `noSource` is NEVER cached.
  static final Map<
      String,
      List<
          ({
            String label,
            String lanCode,
            String sid,
            String dp,
            bool isOriginal,
          })>> _resolveCache = <String,
      List<
          ({
            String label,
            String lanCode,
            String sid,
            String dp,
            bool isOriginal,
          })>>{};

  static String? _cachedBase;

  static String get classicSearchHost => _classicSearchHost;
  static List<String> get classicPlayHosts =>
      List<String>.unmodifiable(_classicPlayHosts);

  /// Overrides candidate Family A bases from Remote Config (`nalanda_api_hosts`).
  static void configureHosts(List<String> hosts) {
    final cleaned = hosts
        .map(_normalizeHost)
        .where((h) => h.isNotEmpty)
        .where((h) => !h.contains('net11.cc'))
        .toList(growable: false);
    if (cleaned.isNotEmpty) {
      _remoteBases = cleaned;
      _cachedBase = null;
    }
  }

  /// Configures classic family hosts from Remote Config.
  static void configureClassic({
    String? searchHost,
    List<String>? playHosts,
  }) {
    if (searchHost != null) {
      final norm = _normalizeHost(searchHost);
      if (norm.isNotEmpty && !norm.contains('net11.cc')) {
        _classicSearchHost = norm;
      }
    }
    if (playHosts != null) {
      final cleaned = playHosts
          .map(_normalizeHost)
          .where((h) => h.isNotEmpty && !h.contains('net11.cc'))
          .toList(growable: false);
      if (cleaned.isNotEmpty) _classicPlayHosts = cleaned;
    }
  }

  static String _normalizeHost(String raw) {
    var v = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (v.isEmpty) return '';
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = 'https://$v';
    }
    final uri = Uri.tryParse(v);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  /// Parses a Remote Config host list supplied as JSON array or CSV.
  static List<String> parseHostList(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map(_normalizeHost)
            .where((h) => h.isNotEmpty && !h.contains('net11.cc'))
            .toList(growable: false);
      }
    } catch (_) {}
    return trimmed
        .split(RegExp(r'[\s,]+'))
        .map(_normalizeHost)
        .where((h) => h.isNotEmpty && !h.contains('net11.cc'))
        .toList(growable: false);
  }

  /// Extracts a candidate base origin (`https://host`) from a discovery
  /// endpoint response (plain URL or JSON object containing `url`/`domain`/`host`).
  static String? parseDiscoveredBase(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    String? raw;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        raw = (decoded['url'] ?? decoded['domain'] ?? decoded['host'])
            ?.toString()
            .trim();
      }
    } catch (_) {
      raw = trimmed.split(RegExp(r'\s+')).first.trim();
    }
    if (raw == null || raw.isEmpty) return null;
    final norm = _normalizeHost(raw);
    return norm.isEmpty ? null : norm;
  }

  static const _maxDubs = 6;
  static const _jsonHeaders = <String, String>{
    'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36',
    'Accept': 'application/json',
  };
  static const _htmlHeaders = <String, String>{
    'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };
  static const _streamReferer = 'https://videodownloader.site/';
  static const _timeout = Duration(seconds: 25);
  static const _genericNotFound = 'Not available on Nalanda';

  static final RegExp _dataEtRegex = RegExp(r'data-et="([^"]+)"');

  static String _unwrapSubtitleUrl(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.path.contains('/api/proxy/video')) {
        final inner = uri.queryParameters['url'];
        if (inner != null && inner.isNotEmpty) return inner;
      }
    } catch (_) {}
    return url;
  }

  static Future<String?> _downloadSubtitle(String url) async {
    try {
      final res = await http
          .get(
            Uri.parse(url),
            headers: {
              'User-Agent': _jsonHeaders['User-Agent']!,
              'Referer': _streamReferer,
            },
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || res.body.isEmpty) return null;
      final head = res.body.length > 200 ? res.body.substring(0, 200) : res.body;
      final trimmed = head.trimLeft().toLowerCase();
      if (trimmed.startsWith('<html') || trimmed.startsWith('<!doctype')) {
        return null;
      }
      return res.body;
    } catch (_) {
      return null;
    }
  }

  /// Clears cached base domain and (optionally) resolve cache.
  static void clearCachedBase({bool includeResolveCache = false}) {
    _cachedBase = null;
    if (includeResolveCache) {
      _resolveCache.clear();
    }
  }

  @visibleForTesting
  static void clearResolveCacheForTesting() => _resolveCache.clear();

  @visibleForTesting
  static int get resolveCacheSize => _resolveCache.length;

  /// Resolves the active Family A base (`nalanda_api_hosts` then `net78.cc`).
  static Future<String?> _resolveBase({http.Client? client}) async {
    if (_cachedBase != null) return _cachedBase;
    final candidates = <String>{
      ..._remoteBases,
      ...defaultBases,
    };
    for (final base in candidates) {
      if (client != null) {
        _cachedBase = base;
        return base;
      }
      try {
        final uri = Uri.parse('$base/api/embed-tmdb/857598');
        final res = await http
            .get(uri, headers: _jsonHeaders)
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200 || res.statusCode == 403) {
          final obj = jsonDecode(res.body);
          if (obj is Map<String, dynamic> &&
              (obj['ok'] == true || obj['needToken'] == true)) {
            _cachedBase = base;
            debugPrint('[Nalanda] resolved base=$base status=${res.statusCode}');
            return base;
          }
        }
      } catch (_) {
        continue;
      }
    }
    debugPrint('[Nalanda] failed to resolve any Family A base from $candidates');
    return null;
  }

  static Future<String?> _fetchEmbedToken({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    http.Client? client,
  }) async {
    final query = isTv
        ? 'type=tv${seasonNumber != null ? '&s=$seasonNumber' : ''}${episodeNumber != null ? '&e=$episodeNumber' : ''}'
        : 'type=movie';
    final uri = Uri.parse('$base/watch-tmdb/$tmdbId?$query');
    try {
      final res = await (client != null
              ? client.get(uri, headers: _htmlHeaders)
              : http.get(uri, headers: _htmlHeaders))
          .timeout(_timeout);
      final token = (res.statusCode == 200 && res.body.isNotEmpty)
          ? parseEmbedToken(res.body)
          : null;
      debugPrint(
        '[Nalanda] watch-tmdb id=$tmdbId status=${res.statusCode} hasEt=${token != null}',
      );
      return token;
    } catch (e) {
      debugPrint('[Nalanda] watch-tmdb id=$tmdbId error=${e.runtimeType}');
      return null;
    }
  }

  /// Extracts `data-et="…"` from watch page HTML. Pure for unit testing.
  static String? parseEmbedToken(String html) {
    final match = _dataEtRegex.firstMatch(html);
    final token = match?.group(1)?.trim();
    return (token != null && token.isNotEmpty) ? token : null;
  }

  static Future<
      ({
        Map<String, dynamic>? json,
        bool needsTokenRetry,
        bool unreachable,
        int? statusCode,
      })> _fetchJson(
    String url, {
    required String referer,
    http.Client? client,
  }) async {
    try {
      final headers = <String, String>{..._jsonHeaders, 'Referer': referer};
      final res = await (client != null
              ? client.get(Uri.parse(url), headers: headers)
              : http.get(Uri.parse(url), headers: headers))
          .timeout(_timeout);
      if (res.statusCode == 403) {
        return (
          json: null,
          needsTokenRetry: true,
          unreachable: false,
          statusCode: 403,
        );
      }
      if (res.statusCode == 404) {
        return (
          json: null,
          needsTokenRetry: false,
          unreachable: false,
          statusCode: 404,
        );
      }
      if (res.statusCode != 200) {
        return (
          json: null,
          needsTokenRetry: false,
          unreachable: res.statusCode >= 500,
          statusCode: res.statusCode,
        );
      }
      final obj = jsonDecode(res.body);
      if (obj is! Map<String, dynamic>) {
        return (
          json: null,
          needsTokenRetry: false,
          unreachable: false,
          statusCode: 200,
        );
      }
      if (obj['needToken'] == true) {
        return (
          json: null,
          needsTokenRetry: true,
          unreachable: false,
          statusCode: 200,
        );
      }
      return (
        json: obj,
        needsTokenRetry: false,
        unreachable: false,
        statusCode: 200,
      );
    } catch (_) {
      return (
        json: null,
        needsTokenRetry: false,
        unreachable: true,
        statusCode: null,
      );
    }
  }

  /// Fetches `/api/embed-tmdb/{id}` with a scraped `data-et` token and at most
  /// ONE re-scrape + retry on `needToken` or HTTP 403.
  static Future<({Map<String, dynamic>? data, bool unreachable, int? statusCode})>
      _fetchEmbedWithToken({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    String? cachedToken,
    http.Client? client,
  }) async {
    final watchQuery = isTv
        ? 'type=tv${seasonNumber != null ? '&s=$seasonNumber' : ''}${episodeNumber != null ? '&e=$episodeNumber' : ''}'
        : 'type=movie';
    final referer = '$base/watch-tmdb/$tmdbId?$watchQuery';

    String buildUrl(String? et) {
      final params = <String, String>{
        if (isTv) 'type': 'tv',
        if (isTv && seasonNumber != null) 's': '$seasonNumber',
        if (isTv && episodeNumber != null) 'e': '$episodeNumber',
        if (et != null && et.isNotEmpty) 'et': et,
      };
      return Uri.parse('$base/api/embed-tmdb/$tmdbId')
          .replace(queryParameters: params.isEmpty ? null : params)
          .toString();
    }

    final token = cachedToken ??
        await _fetchEmbedToken(
          base: base,
          tmdbId: tmdbId,
          isTv: isTv,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          client: client,
        );
    var first = await _fetchJson(buildUrl(token), referer: referer, client: client);
    if (first.needsTokenRetry) {
      final freshToken = await _fetchEmbedToken(
        base: base,
        tmdbId: tmdbId,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        client: client,
      );
      if (freshToken != null && freshToken.isNotEmpty) {
        first = await _fetchJson(
          buildUrl(freshToken),
          referer: referer,
          client: client,
        );
      }
    }
    return (
      data: first.json,
      unreachable: first.unreachable,
      statusCode: first.statusCode,
    );
  }

  /// Parses dub entries from `/api/aoneroom/resolve` JSON. Capped at 6,
  /// original language first. Pure for unit testing.
  static List<({String label, String sid, String dp})> parseDubsResponse(
    Object? obj,
  ) {
    final rawList = <Map<String, dynamic>>[];
    if (obj is Map<String, dynamic>) {
      for (final key in ['dubs', 'subjects', 'results', 'items', 'data']) {
        final v = obj[key];
        if (v is List) {
          rawList.addAll(v.whereType<Map<String, dynamic>>());
          if (rawList.isNotEmpty) break;
        }
      }
    } else if (obj is List) {
      rawList.addAll(obj.whereType<Map<String, dynamic>>());
    }
    if (rawList.isEmpty) return const [];

    final parsed = <({String label, String sid, String dp, bool isOriginal})>[];
    final seen = <String>{};
    for (final item in rawList) {
      final sid =
          (item['sid'] ?? item['subjectId'] ?? item['id'])?.toString().trim() ??
              '';
      final dp = (item['dp'] ?? item['detailPath'] ?? item['path'])
              ?.toString()
              .trim() ??
          '';
      if (sid.isEmpty || dp.isEmpty) continue;
      final rawLang = (item['language'] ??
              item['lang'] ??
              item['label'] ??
              item['audio'] ??
              item['name'] ??
              '')
          .toString()
          .trim();
      final isOriginal = item['isOriginal'] == true ||
          rawLang.toLowerCase().contains('original');
      final label = rawLang.isNotEmpty
          ? rawLang
          : (isOriginal ? 'Original' : 'Dub ${parsed.length + 1}');
      if (!seen.add('$sid|$dp')) continue;
      parsed.add((label: label, sid: sid, dp: dp, isOriginal: isOriginal));
    }

    parsed.sort((a, b) {
      if (a.isOriginal != b.isOriginal) return a.isOriginal ? -1 : 1;
      return 0;
    });
    return parsed
        .take(_maxDubs)
        .map((e) => (label: e.label, sid: e.sid, dp: e.dp))
        .toList(growable: false);
  }

  /// Searches the classic family (`api2.imdb4.shop/api/search2/{query}?page=0`)
  /// for exact normalized title+year matches (per-language subjects like
  /// `"Scene [Hindi]"`).
  static Future<List<Map<String, dynamic>>> _searchClassicFamily({
    required String title,
    int? releaseYear,
    http.Client? client,
  }) async {
    final encoded = Uri.encodeComponent(title.trim());
    final uri = Uri.parse('$_classicSearchHost/api/search2/$encoded?page=0');
    try {
      final res = await (client != null
              ? client.get(uri, headers: _jsonHeaders)
              : http.get(uri, headers: _jsonHeaders))
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        debugPrint('[Nalanda] classic search status=${res.statusCode}');
        return const <Map<String, dynamic>>[];
      }
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      final rawList = decoded is Map<String, dynamic>
          ? (decoded['searchResult'] ??
              decoded['results'] ??
              decoded['items'] ??
              decoded['data'])
          : decoded;
      if (rawList is! List) return const <Map<String, dynamic>>[];

      final target = Kanchipuram.stripSuffixTags(title)
          .cleanTitle
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .trim();
      final matches = <Map<String, dynamic>>[];
      for (final item in rawList.whereType<Map<String, dynamic>>()) {
        final rawTitle = (item['t'] ?? item['title'] ?? '').toString();
        final candidate = Kanchipuram.stripSuffixTags(rawTitle)
            .cleanTitle
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
            .trim();
        if (candidate.isEmpty || candidate != target) continue;
        final yearStr = (item['y'] ?? item['year'] ?? '').toString();
        final itemYear = yearStr.length >= 4
            ? int.tryParse(yearStr.substring(0, 4))
            : null;
        if (releaseYear != null && itemYear != null && (itemYear - releaseYear).abs() > 1) {
          continue;
        }
        matches.add(item);
      }
      return matches;
    } catch (e) {
      debugPrint('[Nalanda] classic search error=${e.runtimeType}');
      return const <Map<String, dynamic>>[];
    }
  }

  static void _appendLinksFromData(
    Map<String, dynamic> data,
    String base,
    List<RegularVideoLinks> out,
    Set<String> seen,
  ) {
    final streams = data['streams'];
    if (streams is List) {
      final sorted = streams.whereType<Map<String, dynamic>>().toList()
        ..sort((a, b) => (b['resolution'] as num? ?? 0)
            .compareTo(a['resolution'] as num? ?? 0));
      for (final s in sorted) {
        final url = s['url']?.toString() ?? '';
        if (url.isEmpty) continue;
        final res = s['resolution']?.toString() ?? '';
        final label = res.isNotEmpty ? '${res}p' : 'Nalanda';
        if (!seen.add(label)) continue;
        out.add(
          RegularVideoLinks(
            url: url,
            quality: label,
            isM3U8: url.contains('m3u8'),
            headers: {
              'Referer': _streamReferer,
              'User-Agent': _jsonHeaders['User-Agent']!,
            },
          ),
        );
      }
    }
    for (final entry in [
      ('mp4', data['mp4']?.toString() ?? ''),
      ('fallbackHls', data['fallbackHls']?.toString() ?? ''),
    ]) {
      var url = entry.$2;
      if (url.isEmpty) continue;
      if (url.startsWith('/')) url = '$base$url';
      final label = entry.$1 == 'mp4'
          ? (data['resolution']?.toString().isNotEmpty == true
              ? "${data['resolution']}p"
              : 'Nalanda')
          : 'HLS';
      if (!seen.add(label)) continue;
      out.add(
        RegularVideoLinks(
          url: url,
          quality: label,
          isM3U8: url.contains('m3u8'),
          headers: {
            'Referer': _streamReferer,
            'User-Agent': _jsonHeaders['User-Agent']!,
          },
        ),
      );
    }
  }

  static Future<ProviderLoadResult> _load({
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    String? title,
    String? originalTitle,
    int? releaseYear,
    http.Client? client,
  }) async {
    final base = await _resolveBase(client: client);
    if (base == null) {
      debugPrint('[Nalanda] base unreachable for tmdb=$tmdbId');
      return const ProviderLoadResult(errorMessage: _genericNotFound);
    }

    // --- Step (a): Family A embed (NEVER caches noSource) ---
    final primary = await _fetchEmbedWithToken(
      base: base,
      tmdbId: tmdbId,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      client: client,
    );

    final data = primary.data;
    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    if (data != null && data['ok'] == true && data['noSource'] != true) {
      _appendLinksFromData(data, base, links, seen);
    } else if (primary.statusCode == 403) {
      debugPrint('[Nalanda] embed play 403 tmdb=$tmdbId');
    } else if (data?['noSource'] == true) {
      debugPrint('[Nalanda] embed noSource tmdb=$tmdbId (not cached)');
    } else {
      debugPrint('[Nalanda] embed error tmdb=$tmdbId status=${primary.statusCode}');
    }

    if (links.isNotEmpty) {
      final subtitles = <RegularSubtitleLinks>[];
      final captions = data?['captions'];
      if (captions is List) {
        final pending = <Future<RegularSubtitleLinks?>>[];
        for (final c in captions.whereType<Map<String, dynamic>>()) {
          var url = c['url']?.toString() ?? '';
          if (url.isEmpty) continue;
          if (url.startsWith('/')) url = '$base$url';
          url = _unwrapSubtitleUrl(url);
          final name = c['name']?.toString().trim() ?? '';
          final lang = c['lang']?.toString().trim() ?? '';
          final language =
              name.isNotEmpty ? name : (lang.isNotEmpty ? lang : 'Unknown');
          pending.add(
            _downloadSubtitle(url).then(
              (content) => RegularSubtitleLinks(
                url: url,
                language: language,
                headers: {
                  'Referer': _streamReferer,
                  'User-Agent': _jsonHeaders['User-Agent']!,
                },
                content: content,
              ),
            ),
          );
        }
        for (final s in await Future.wait(pending)) {
          if (s != null) subtitles.add(s);
        }
      }
      return ProviderLoadResult(
        success: true,
        videoLinks: links,
        subtitleLinks: subtitles,
      );
    }

    // --- Step (b): Family A resolve → shared Kanchipuram Play v2 flow ---
    final cacheKey = '${isTv ? 'tv' : 'movie'}:$tmdbId';
    var resolvedDubs = _resolveCache[cacheKey];
    if (resolvedDubs == null || resolvedDubs.isEmpty) {
      final variants = (title != null && title.trim().isNotEmpty)
          ? Kanchipuram.buildTitleVariants(
              title: title.trim(),
              originalTitle: originalTitle,
            )
          : const <String>[];
      for (final variant in variants) {
        final hit = await Kanchipuram.resolveAoneroomDubs(
          title: variant,
          isTv: isTv,
          releaseYear: releaseYear,
          resolveHostOverride: base,
          client: client,
        );
        if (hit.isNotEmpty) {
          resolvedDubs = hit;
          _resolveCache[cacheKey] = hit;
          debugPrint('[Nalanda] resolve hit tmdb=$tmdbId dubs=${hit.length} (cached)');
          break;
        }
      }
    } else {
      debugPrint('[Nalanda] resolve cache hit tmdb=$tmdbId dubs=${resolvedDubs.length}');
    }

    if (resolvedDubs != null && resolvedDubs.isNotEmpty) {
      final played = await Kanchipuram.playDubs(
        dubs: resolvedDubs,
        isTv: isTv,
        seasonNumber: seasonNumber ?? 0,
        episodeNumber: episodeNumber ?? 0,
        client: client,
      );
      if (played.success && (played.videoLinks?.isNotEmpty ?? false)) {
        return played;
      }
      debugPrint('[Nalanda] resolve play failed tmdb=$tmdbId');
    } else {
      debugPrint('[Nalanda] resolve miss tmdb=$tmdbId');
    }

    // --- Step (c): Classic family search (no hardcoded watchbox JS token) ---
    if (title != null && title.trim().isNotEmpty) {
      final classicMatches = await _searchClassicFamily(
        title: title.trim(),
        releaseYear: releaseYear,
        client: client,
      );
      if (classicMatches.isEmpty) {
        debugPrint('[Nalanda] classic miss tmdb=$tmdbId');
      } else {
        // Policy: watchbox/external.php playback requires a token embedded in
        // their public JS bundle, which is forbidden to hardcode. Surface an
        // honest not-found so Kanchipuram/Somnath cover the title.
        debugPrint(
          '[Nalanda] classic found ${classicMatches.length} subject(s) for '
          'tmdb=$tmdbId, skipping watchbox iframe play (token extraction forbidden)',
        );
      }
    }

    return const ProviderLoadResult(errorMessage: _genericNotFound);
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    String? originalTitle,
    int? releaseYear,
    http.Client? client,
  }) =>
      _load(
        tmdbId: tmdbId,
        isTv: false,
        title: title,
        originalTitle: originalTitle,
        releaseYear: releaseYear,
        client: client,
      );

  static Future<ProviderLoadResult> loadEpisode({
    required int tmdbId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    String? originalTitle,
    int? releaseYear,
    http.Client? client,
  }) =>
      _load(
        tmdbId: tmdbId,
        isTv: true,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        title: title,
        originalTitle: originalTitle,
        releaseYear: releaseYear,
        client: client,
      );
}
