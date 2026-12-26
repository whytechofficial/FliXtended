import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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
    'https://netmirror.film',
    'https://netmirror.movie',
    'https://netmirror.live',
  ];

  static const defaultClassicSearchHost = 'https://api2.imdb4.shop';
  static const defaultClassicPlayHosts = <String>[
    'https://bet.watch22.shop',
    'https://play3.watch21.shop',
  ];

  static final Random _rng = Random.secure();

  /// Optional test hook overriding the jittered backoff delay on 429/reset.
  @visibleForTesting
  static Duration Function(int seed)? retryDelayOverride;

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

  static const _lastGoodBasePrefKey = 'nalanda_last_good_base';
  static String? _cachedBase;
  static int _consecutiveBaseFailures = 0;
  static List<String> _lastFailedBases = const <String>[];

  static String get classicSearchHost => _classicSearchHost;
  static List<String> get classicPlayHosts =>
      List<String>.unmodifiable(_classicPlayHosts);

  static bool _isExcludedHost(String h) =>
      h.contains('net11.cc') || h.contains('netmirror.fast');

  /// Overrides candidate Family A bases from Remote Config (`nalanda_api_hosts`).
  static void configureHosts(List<String> hosts) {
    final cleaned = hosts
        .map(_normalizeHost)
        .where((h) => h.isNotEmpty)
        .where((h) => !_isExcludedHost(h))
        .toList(growable: false);
    if (cleaned.isNotEmpty) {
      _remoteBases = cleaned;
      _cachedBase = null;
      _consecutiveBaseFailures = 0;
      _lastFailedBases = const <String>[];
    }
  }

  /// Configures classic family hosts from Remote Config.
  static void configureClassic({
    String? searchHost,
    List<String>? playHosts,
  }) {
    if (searchHost != null) {
      final norm = _normalizeHost(searchHost);
      if (norm.isNotEmpty && !_isExcludedHost(norm)) {
        _classicSearchHost = norm;
      }
    }
    if (playHosts != null) {
      final cleaned = playHosts
          .map(_normalizeHost)
          .where((h) => h.isNotEmpty && !_isExcludedHost(h))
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
            .where((h) => h.isNotEmpty && !_isExcludedHost(h))
            .toList(growable: false);
      }
    } catch (_) {}
    return trimmed
        .split(RegExp(r'[\s,]+'))
        .map(_normalizeHost)
        .where((h) => h.isNotEmpty && !_isExcludedHost(h))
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
    _consecutiveBaseFailures = 0;
    _lastFailedBases = const <String>[];
    if (includeResolveCache) {
      _resolveCache.clear();
    }
  }

  @visibleForTesting
  static void clearResolveCacheForTesting() => _resolveCache.clear();

  @visibleForTesting
  static int get resolveCacheSize => _resolveCache.length;

  static Future<String?> _readPersistedBase() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_lastGoodBasePrefKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final norm = _normalizeHost(raw);
      if (norm.isEmpty || _isExcludedHost(norm)) return null;
      return norm;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _savePersistedBase(String base) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastGoodBasePrefKey, base);
    } catch (_) {}
  }

  static Future<void> _clearPersistedBase() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_lastGoodBasePrefKey);
    } catch (_) {}
  }

  /// Resolves the active Family A base by racing ALL candidates in PARALLEL
  /// (persisted last-known-good, `nalanda_api_hosts`, and `defaultBases`
  /// (`netmirror.film`, `netmirror.movie`, `netmirror.live`)). First candidate
  /// returning status 200/403 with valid JSON (`ok == true || needToken == true`)
  /// wins; HTML 200 bodies fail. Each candidate has a ~3s timeout.
  static Future<String?> _resolveBase({
    http.Client? client,
    bool probeWithClient = false,
  }) async {
    if (_cachedBase != null) return _cachedBase;
    final persisted = await _readPersistedBase();
    final candidates = <String>{
      if (persisted != null) persisted,
      ..._remoteBases,
      ...defaultBases,
    }.where((h) => !_isExcludedHost(h)).toList(growable: false);

    if (candidates.isEmpty) return null;

    if (client != null && !probeWithClient) {
      final chosen = candidates.first;
      _cachedBase = chosen;
      return chosen;
    }

    for (var round = 0; round < 2; round++) {
      final winner = Completer<String?>();
      final failedHosts = <String>[];
      var remaining = candidates.length;

      for (final base in candidates) {
        final host = ProviderDiag.hostOnly(base);
        () async {
          try {
            final uri = Uri.parse('$base/api/embed-tmdb/857598');
            final res = await (client != null
                    ? client.get(uri, headers: _jsonHeaders)
                    : http.get(uri, headers: _jsonHeaders))
                .timeout(const Duration(seconds: 3));
            if (res.statusCode == 200 || res.statusCode == 403) {
              final bodyTrimmed = res.body.trimLeft().toLowerCase();
              if (!bodyTrimmed.startsWith('<')) {
                final obj = jsonDecode(res.body);
                if (obj is Map<String, dynamic> &&
                    (obj['ok'] == true || obj['needToken'] == true)) {
                  if (!winner.isCompleted) {
                    _cachedBase = base;
                    _consecutiveBaseFailures = 0;
                    _lastFailedBases = const <String>[];
                    winner.complete(base);
                    debugPrint(
                      '[Nalanda] resolved base=$base status=${res.statusCode}',
                    );
                    unawaited(_savePersistedBase(base));
                  }
                  return;
                }
              }
            }
          } catch (_) {}
          failedHosts.add(host);
          remaining--;
          if (remaining == 0 && !winner.isCompleted) {
            winner.complete(null);
          }
        }();
      }

      final resolved = await winner.future;
      if (resolved != null) return resolved;

      _lastFailedBases = failedHosts;
      if (round == 0) {
        final delay = retryDelayOverride != null
            ? retryDelayOverride!(0)
            : const Duration(milliseconds: 500);
        if (delay > Duration.zero) await Future<void>.delayed(delay);
      }
    }

    _consecutiveBaseFailures++;
    if (_consecutiveBaseFailures >= 2 && persisted != null) {
      await _clearPersistedBase();
    }
    debugPrint('[Nalanda] failed to resolve any Family A base from $candidates');
    return null;
  }

  @visibleForTesting
  static Future<String?> resolveBaseForTesting({http.Client? client}) =>
      _resolveBase(client: client, probeWithClient: client != null);

  @visibleForTesting
  static List<String> get lastFailedBasesForTesting =>
      List<String>.unmodifiable(_lastFailedBases);

  static Future<http.Response?> _getWithRetry(
    Uri uri, {
    required Map<String, String> headers,
    required String step,
    required Duration timeout,
    http.Client? client,
  }) async {
    final host = ProviderDiag.hostOnly(uri.toString());
    for (var attempt = 0; attempt < 2; attempt++) {
      final sw = Stopwatch()..start();
      try {
        final res = await (client != null
                ? client.get(uri, headers: headers)
                : http.get(uri, headers: headers))
            .timeout(timeout);
        sw.stop();
        if (ProviderDiag.isRetryableStatus(res.statusCode) && attempt == 0) {
          ProviderDiag.log(
            provider: 'Nalanda',
            step: step,
            host: host,
            status: res.statusCode,
            errorClass: '429',
            elapsedMs: sw.elapsedMilliseconds,
            detail: 'retry=1',
          );
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(0)
              : Duration(milliseconds: 350 + _rng.nextInt(450));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        ProviderDiag.log(
          provider: 'Nalanda',
          step: step,
          host: host,
          status: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
        );
        return res;
      } catch (e) {
        sw.stop();
        final errClass = ProviderDiag.classifyError(e);
        if (ProviderDiag.isRetryableError(e) && attempt == 0) {
          ProviderDiag.log(
            provider: 'Nalanda',
            step: step,
            host: host,
            errorClass: errClass,
            elapsedMs: sw.elapsedMilliseconds,
            detail: 'retry=1',
          );
          final delay = retryDelayOverride != null
              ? retryDelayOverride!(1)
              : Duration(milliseconds: 300 + _rng.nextInt(400));
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        ProviderDiag.log(
          provider: 'Nalanda',
          step: step,
          host: host,
          errorClass: errClass,
          elapsedMs: sw.elapsedMilliseconds,
        );
        return null;
      }
    }
    return null;
  }

  static Future<String?> _fetchEmbedToken({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    Duration? timeout,
    http.Client? client,
  }) async {
    final query = isTv
        ? 'type=tv${seasonNumber != null ? '&s=$seasonNumber' : ''}${episodeNumber != null ? '&e=$episodeNumber' : ''}'
        : 'type=movie';
    final uri = Uri.parse('$base/watch-tmdb/$tmdbId?$query');
    final res = await _getWithRetry(
      uri,
      headers: _htmlHeaders,
      step: 'embed_data_et',
      timeout: timeout ?? _timeout,
      client: client,
    );
    if (res == null) return null;
    final token = (res.statusCode == 200 && res.body.isNotEmpty)
        ? parseEmbedToken(res.body)
        : null;
    if (res.statusCode == 200 && token == null) {
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed_data_et',
        host: base,
        status: 200,
        errorClass: 'parse-reject',
        detail: 'hasEt=false',
      );
    }
    return token;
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
    Duration? timeout,
    http.Client? client,
  }) async {
    final headers = <String, String>{..._jsonHeaders, 'Referer': referer};
    final res = await _getWithRetry(
      Uri.parse(url),
      headers: headers,
      step: 'embed',
      timeout: timeout ?? _timeout,
      client: client,
    );
    if (res == null) {
      return (
        json: null,
        needsTokenRetry: false,
        unreachable: true,
        statusCode: null,
      );
    }
    try {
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
      final bodyTrimmed = res.body.trimLeft();
      if (bodyTrimmed.startsWith('<')) {
        ProviderDiag.log(
          provider: 'Nalanda',
          step: 'embed',
          host: url,
          status: 200,
          errorClass: 'html-body',
        );
        return (
          json: null,
          needsTokenRetry: false,
          unreachable: false,
          statusCode: 200,
        );
      }
      final obj = jsonDecode(res.body);
      if (obj is! Map<String, dynamic>) {
        ProviderDiag.log(
          provider: 'Nalanda',
          step: 'embed',
          host: url,
          status: 200,
          errorClass: 'parse-reject',
        );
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
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: url,
        status: 200,
        errorClass: 'parse-reject',
      );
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
    Duration? timeout,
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
          timeout: timeout,
          client: client,
        );
    var first = await _fetchJson(
      buildUrl(token),
      referer: referer,
      timeout: timeout,
      client: client,
    );
    if (first.needsTokenRetry) {
      final freshToken = await _fetchEmbedToken(
        base: base,
        tmdbId: tmdbId,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        timeout: timeout,
        client: client,
      );
      if (freshToken != null && freshToken.isNotEmpty) {
        first = await _fetchJson(
          buildUrl(freshToken),
          referer: referer,
          timeout: timeout,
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

  /// Parses dub entries from `/api/aoneroom/resolve` or `/api/variants-tmdb`
  /// JSON using the shared Fix 1/2 label cleaner & deduper. Capped at 6,
  /// original language first. Pure for unit testing.
  static List<
      ({
        String label,
        String lanCode,
        String sid,
        String dp,
        bool isOriginal,
      })> parseVariantsResponse(Object? obj) {
    final rawList = <Map<String, dynamic>>[];
    if (obj is Map<String, dynamic>) {
      if (obj['ok'] == false) return const [];
      for (final key in [
        'dubs',
        'variants',
        'subjects',
        'results',
        'items',
        'data',
      ]) {
        final v = obj[key];
        if (v is List) {
          rawList.addAll(v.whereType<Map<String, dynamic>>());
          if (rawList.isNotEmpty) break;
        } else if (v is Map<String, dynamic>) {
          for (final subKey in ['dubs', 'variants', 'subjects', 'items']) {
            final sv = v[subKey];
            if (sv is List) {
              rawList.addAll(sv.whereType<Map<String, dynamic>>());
              if (rawList.isNotEmpty) break;
            }
          }
          if (rawList.isNotEmpty) break;
        }
      }
    } else if (obj is List) {
      rawList.addAll(obj.whereType<Map<String, dynamic>>());
    }
    if (rawList.isEmpty) return const [];
    return Kanchipuram.cleanAndDedupeDubs(rawList);
  }

  /// Parses dub entries from `/api/aoneroom/resolve` JSON. Capped at 6,
  /// original language first, cleaned labels. Pure for unit testing.
  static List<({String label, String sid, String dp})> parseDubsResponse(
    Object? obj,
  ) =>
      parseVariantsResponse(obj)
          .take(_maxDubs)
          .map((e) => (label: e.label, sid: e.sid, dp: e.dp))
          .toList(growable: false);

  static Future<
      List<
          ({
            String label,
            String lanCode,
            String sid,
            String dp,
            bool isOriginal,
          })>> _fetchVariants({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    http.Client? client,
  }) async {
    final kind = isTv ? 'tv' : 'movie';
    final params = <String, String>{
      if (isTv && seasonNumber != null) 'se': '$seasonNumber',
      if (isTv && episodeNumber != null) 'ep': '$episodeNumber',
    };
    final uri = Uri.parse('$base/api/variants-tmdb/$kind/$tmdbId')
        .replace(queryParameters: params.isEmpty ? null : params);
    final res = await _getWithRetry(
      uri,
      headers: _jsonHeaders,
      step: 'variants',
      timeout: const Duration(seconds: 12),
      client: client,
    );
    if (res == null || res.statusCode != 200) return const [];
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      return parseVariantsResponse(decoded);
    } catch (_) {
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'variants',
        host: base,
        status: 200,
        errorClass: 'parse-reject',
      );
      return const [];
    }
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
    final res = await _getWithRetry(
      uri,
      headers: _jsonHeaders,
      step: 'classic_search',
      timeout: const Duration(seconds: 12),
      client: client,
    );
    if (res == null || res.statusCode != 200) {
      return const <Map<String, dynamic>>[];
    }
    try {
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
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'classic_search',
        host: _classicSearchHost,
        status: 200,
        errorClass: 'parse-reject',
        detail: 'errType=${e.runtimeType}',
      );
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

  static int? _parseResolutionHeight(String quality) {
    final m = RegExp(r'(\d{3,4})\s*p?', caseSensitive: false).firstMatch(quality);
    return m != null ? int.tryParse(m.group(1)!) : null;
  }

  /// Merges embed streams with height > 480 onto the `Original` language
  /// without mutating dub streams. Surfaces 2160p honestly while keeping
  /// non-2160p heights (<=1080) ordered ahead of 2160p.
  static List<RegularVideoLinks> mergeDubsAndEmbed({
    required List<RegularVideoLinks> dubLinks,
    required List<RegularVideoLinks> embedLinks,
  }) {
    final out = <RegularVideoLinks>[...dubLinks];
    final seen = <String>{
      for (final l in dubLinks)
        '${(l.server ?? '').trim().toLowerCase()}|${(l.quality ?? '').trim().toLowerCase()}',
    };
    for (final e in embedLinks) {
      final h = _parseResolutionHeight(e.quality ?? '');
      if (h == null || h <= 480) continue;
      final label = '${h}p';
      if (!seen.add('original|${label.toLowerCase()}')) continue;
      out.add(
        RegularVideoLinks(
          url: e.url,
          quality: label,
          server: 'Original',
          isM3U8: e.isM3U8,
          isDash: e.isDash,
          headers: e.headers,
        ),
      );
    }
    // Keep 2160p surfaced, never first/default ahead of <=1080p.
    out.sort((a, b) {
      final ah = _parseResolutionHeight(a.quality ?? '') ?? 0;
      final bh = _parseResolutionHeight(b.quality ?? '') ?? 0;
      final a4k = ah > 1080;
      final b4k = bh > 1080;
      if (a4k != b4k) return a4k ? 1 : -1;
      return 0;
    });
    return out;
  }

  static const Duration primaryEmbedTimeout = Duration(seconds: 30);
  static const Duration upgradeEmbedTimeout = Duration(seconds: 8);
  static const Duration embedSubtitleTimeout = Duration(seconds: 4);

  /// Beta 164 PRIMARY embed loader (restored verbatim, 30s timeout,
  /// single resolved base, one `mode=none`/`noSource` retry).
  static Future<
      ({
        List<RegularVideoLinks> links,
        List<RegularSubtitleLinks> subs,
        int embedMax,
        Map<String, dynamic>? data,
        String trailNote,
      })> _loadEmbedParallel({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    Duration timeout = primaryEmbedTimeout,
    http.Client? client,
  }) async {
    var primary = await _fetchEmbedWithToken(
      base: base,
      tmdbId: tmdbId,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      timeout: timeout,
      client: client,
    );
    var data = primary.data;
    // One embed retry on mode=none / noSource (Beta 162 Fix 1 item 6).
    if (data != null &&
        (data['noSource'] == true || data['mode']?.toString() == 'none')) {
      primary = await _fetchEmbedWithToken(
        base: base,
        tmdbId: tmdbId,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        timeout: timeout,
        client: client,
      );
      data = primary.data;
    }

    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    String trailNote;
    if (data != null && data['ok'] == true && data['noSource'] != true) {
      _appendLinksFromData(data, base, links, seen);
      if (links.isEmpty) {
        trailNote = 'embed empty-streams';
        ProviderDiag.log(
          provider: 'Nalanda',
          step: 'embed',
          host: base,
          status: primary.statusCode,
          errorClass: 'empty-streams',
        );
      } else {
        trailNote = 'embed ok';
      }
    } else if (primary.statusCode == 403) {
      trailNote = 'status=403';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: base,
        status: 403,
        errorClass: 'HTTP 4xx',
      );
    } else if (data?['noSource'] == true) {
      trailNote = 'noSource';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: base,
        status: primary.statusCode,
        errorClass: 'noSource',
        detail: 'cached=false',
      );
    } else if (primary.statusCode == 200 && data == null) {
      trailNote = 'html';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: base,
        status: 200,
        errorClass: 'html-body',
      );
    } else if (primary.unreachable) {
      trailNote = 'timeout';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: base,
        status: primary.statusCode,
        errorClass: 'network-error',
        detail: 'reason=timeout-or-unreachable',
      );
    } else {
      trailNote = 'status=${primary.statusCode ?? 'err'}';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        host: base,
        status: primary.statusCode,
        errorClass: 'HTTP ${primary.statusCode ?? 'err'}',
      );
    }

    var embedMax = 0;
    for (final l in links) {
      final h = _parseResolutionHeight(l.quality ?? '') ?? 0;
      if (h > embedMax) embedMax = h;
    }

    // Order <=1080 ahead of 2160 so 2160 is surfaced honestly but never default.
    links.sort((a, b) {
      final ah = _parseResolutionHeight(a.quality ?? '') ?? 0;
      final bh = _parseResolutionHeight(b.quality ?? '') ?? 0;
      final a4k = ah > 1080;
      final b4k = bh > 1080;
      if (a4k != b4k) return a4k ? 1 : -1;
      return bh.compareTo(ah);
    });

    final subtitles = links.isNotEmpty
        ? await _downloadEmbedSubtitles(base, data)
        : const <RegularSubtitleLinks>[];

    return (
      links: links,
      subs: subtitles,
      embedMax: embedMax,
      data: data,
      trailNote: trailNote,
    );
  }

  /// Downloads embed subtitles with a hard 4s cap so caption fetches never
  /// block playback unbounded on the load path.
  static Future<List<RegularSubtitleLinks>> _downloadEmbedSubtitles(
    String base,
    Map<String, dynamic>? data,
  ) async {
    final subtitles = <RegularSubtitleLinks>[];
    final captions = data?['captions'];
    if (captions is! List || captions.isEmpty) return subtitles;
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
        _downloadSubtitle(url)
            .then<RegularSubtitleLinks?>(
              (content) => RegularSubtitleLinks(
                url: url,
                language: language,
                headers: {
                  'Referer': _streamReferer,
                  'User-Agent': _jsonHeaders['User-Agent']!,
                },
                content: content,
              ),
            )
            .timeout(embedSubtitleTimeout, onTimeout: () => null),
      );
    }
    try {
      final results = await Future.wait(pending).timeout(embedSubtitleTimeout);
      for (final s in results) {
        if (s != null) subtitles.add(s);
      }
    } catch (_) {
      // Bounded subtitle timeout: proceed with playback without waiting.
    }
    return subtitles;
  }

  /// In-memory redirect-equivalent host map (`origin host -> final host`).
  /// Never persisted to disk so a transient mirror redirect cannot poison
  /// later loads.
  static final Map<String, String> _redirectEquivalentHosts = {};

  static List<String> _distinctUpgradeCandidates({
    required String primaryBase,
    required List<String> candidateBases,
  }) {
    final primaryHost = ProviderDiag.hostOnly(primaryBase).toLowerCase();
    final seenFinalHosts = <String>{primaryHost};
    final result = <String>[];
    for (final raw in candidateBases) {
      final base = raw.trim().replaceAll(RegExp(r'/+$'), '');
      if (base.isEmpty || _isExcludedHost(base)) continue;
      final host = ProviderDiag.hostOnly(base).toLowerCase();
      final mapped = _redirectEquivalentHosts[host] ?? host;
      if (seenFinalHosts.contains(mapped)) continue;
      seenFinalHosts.add(mapped);
      result.add(base);
    }
    return result;
  }

  /// Runs primary embed load alongside dubs, and — ONLY when primary returns
  /// `embedMax < 1080` while dubs are still in flight — fires non-blocking
  /// upgrade probes (8s timeout/window) against distinct other bases.
  ///
  /// Merge NEVER waits for upgrade probes: only an upgrade that already
  /// completed with `embedMax > primary.embedMax` before [dubsReady] resolves
  /// is adopted (its full height set only, never merged across bases, never
  /// persisted as last-known-good). Late probes are ignored/abandoned.
  static Future<
      ({
        String effectiveBase,
        List<RegularVideoLinks> links,
        List<RegularSubtitleLinks> subs,
        int embedMax,
        int primaryMax,
        int? upgradedTo,
        int validProbes,
        int firedProbes,
        String diag,
        String trailNote,
      })> _loadPrimaryWithNonBlockingUpgrade({
    required String primaryBase,
    required List<String> candidateBases,
    required int tmdbId,
    required bool isTv,
    required Future<void> dubsReady,
    int? seasonNumber,
    int? episodeNumber,
    Duration primaryTimeout = primaryEmbedTimeout,
    Duration upgradeTimeout = upgradeEmbedTimeout,
    http.Client? client,
  }) async {
    final primaryHost = ProviderDiag.hostOnly(primaryBase);
    final primaryFuture = _loadEmbedParallel(
      base: primaryBase,
      tmdbId: tmdbId,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      timeout: primaryTimeout,
      client: client,
    );

    var dubsDone = false;
    unawaited(
      dubsReady.whenComplete(() {
        dubsDone = true;
      }),
    );

    var closed = false;
    var firedProbes = 0;
    var validProbes = 0;
    ({
      String base,
      List<RegularVideoLinks> links,
      int embedMax,
      Map<String, dynamic>? data,
    })? bestUpgrade;

    void startUpgradeProbes(int primaryMax) {
      if (primaryMax >= 1080 || closed || dubsDone) return;
      final others = _distinctUpgradeCandidates(
        primaryBase: primaryBase,
        candidateBases: candidateBases,
      );
      if (others.isEmpty) return;
      firedProbes = others.length;
      final deadline = DateTime.now().add(upgradeTimeout);
      for (final base in others) {
        unawaited(
          () async {
            try {
              final probe = await _fetchEmbedWithToken(
                base: base,
                tmdbId: tmdbId,
                isTv: isTv,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                timeout: upgradeTimeout,
                client: client,
              ).timeout(upgradeTimeout);
              if (closed || DateTime.now().isAfter(deadline)) return;
              final data = probe.data;
              if (data == null) return;
              validProbes++;
              if (data['ok'] != true || data['noSource'] == true) return;
              final links = <RegularVideoLinks>[];
              final seen = <String>{};
              _appendLinksFromData(data, base, links, seen);
              if (links.isEmpty) return;
              var maxH = 0;
              for (final l in links) {
                final h = _parseResolutionHeight(l.quality ?? '') ?? 0;
                if (h > maxH) maxH = h;
              }
              links.sort((a, b) {
                final ah = _parseResolutionHeight(a.quality ?? '') ?? 0;
                final bh = _parseResolutionHeight(b.quality ?? '') ?? 0;
                final a4k = ah > 1080;
                final b4k = bh > 1080;
                if (a4k != b4k) return a4k ? 1 : -1;
                return bh.compareTo(ah);
              });
              if (maxH > primaryMax &&
                  (bestUpgrade == null || maxH > bestUpgrade!.embedMax)) {
                bestUpgrade = (
                  base: base,
                  links: links,
                  embedMax: maxH,
                  data: data,
                );
              }
            } catch (_) {
              // Non-blocking upgrade failure: primary always stands.
            }
          }(),
        );
      }
    }

    // Start upgrade probes right after primary finishes ONLY if primary < 1080
    // and dubs are still running (0ms added delay!).
    final primaryOutcome = await primaryFuture;
    if (!dubsDone && primaryOutcome.embedMax < 1080) {
      startUpgradeProbes(primaryOutcome.embedMax);
    }
    await dubsReady;
    // Close collection synchronously at merge time: never wait on probes!
    closed = true;

    final adopted = bestUpgrade;
    if (adopted != null && adopted.embedMax > primaryOutcome.embedMax) {
      final adoptedSubs =
          await _downloadEmbedSubtitles(adopted.base, adopted.data);
      final diag =
          'embed primary base=$primaryHost embedMax=${primaryOutcome.embedMax} '
          'upgrade=${adopted.embedMax} probes=$validProbes/$firedProbes';
      debugPrint('Nalanda: $diag');
      return (
        effectiveBase: adopted.base,
        links: adopted.links,
        subs: adoptedSubs.isNotEmpty ? adoptedSubs : primaryOutcome.subs,
        embedMax: adopted.embedMax,
        primaryMax: primaryOutcome.embedMax,
        upgradedTo: adopted.embedMax,
        validProbes: validProbes,
        firedProbes: firedProbes,
        diag: diag,
        trailNote: diag,
      );
    }

    final reasonPart = primaryOutcome.embedMax == 0
        ? ' reason=${primaryOutcome.trailNote}'
        : '';
    final diag =
        'embed primary base=$primaryHost embedMax=${primaryOutcome.embedMax} '
        'upgrade=none probes=$validProbes/$firedProbes$reasonPart';
    debugPrint('Nalanda: $diag');
    return (
      effectiveBase: primaryBase,
      links: primaryOutcome.links,
      subs: primaryOutcome.subs,
      embedMax: primaryOutcome.embedMax,
      primaryMax: primaryOutcome.embedMax,
      upgradedTo: null,
      validProbes: validProbes,
      firedProbes: firedProbes,
      diag: diag,
      trailNote: diag,
    );
  }

  /// Exposes primary + non-blocking upgrade loader for Beta 166 Fix 1 tests.
  @visibleForTesting
  static Future<
      ({
        String effectiveBase,
        List<RegularVideoLinks> links,
        int embedMax,
        int primaryMax,
        int? upgradedTo,
        int validProbes,
        int firedProbes,
        String diag,
      })> loadPrimaryWithUpgradeForTesting({
    required String primaryBase,
    required List<String> candidateBases,
    required int tmdbId,
    required Future<void> dubsReady,
    bool isTv = false,
    int? seasonNumber,
    int? episodeNumber,
    Duration primaryTimeout = primaryEmbedTimeout,
    Duration upgradeTimeout = upgradeEmbedTimeout,
    http.Client? client,
  }) async {
    final out = await _loadPrimaryWithNonBlockingUpgrade(
      primaryBase: primaryBase,
      candidateBases: candidateBases,
      tmdbId: tmdbId,
      isTv: isTv,
      dubsReady: dubsReady,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      primaryTimeout: primaryTimeout,
      upgradeTimeout: upgradeTimeout,
      client: client,
    );
    return (
      effectiveBase: out.effectiveBase,
      links: out.links,
      embedMax: out.embedMax,
      primaryMax: out.primaryMax,
      upgradedTo: out.upgradedTo,
      validProbes: out.validProbes,
      firedProbes: out.firedProbes,
      diag: out.diag,
    );
  }

  static Future<
      ({
        ProviderLoadResult? result,
        String? pathLabel,
        int dubCount,
        List<String> notes,
      })> _loadDubsParallel({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    String? title,
    String? originalTitle,
    int? releaseYear,
    int? runtimeMinutes,
    http.Client? client,
  }) async {
    final notes = <String>[];
    final cacheKey = '${isTv ? 'tv' : 'movie'}:$tmdbId';
    var resolvedDubs = _resolveCache[cacheKey];
    String? pathLabel;

    if (resolvedDubs != null && resolvedDubs.isNotEmpty) {
      pathLabel = 'resolve cache ok dubs=${resolvedDubs.length}';
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'resolve',
        host: base,
        status: 200,
        detail: 'dubs=${resolvedDubs.length} cache=hit',
      );
    } else {
      // 1. TMDB-exact variants endpoint.
      final varSw = Stopwatch()..start();
      final variantDubs = await _fetchVariants(
        base: base,
        tmdbId: tmdbId,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        client: client,
      );
      varSw.stop();
      if (variantDubs.isNotEmpty) {
        resolvedDubs = variantDubs;
        _resolveCache[cacheKey] = variantDubs;
        pathLabel = 'variants ok dubs=${variantDubs.length}';
        ProviderDiag.log(
          provider: 'Nalanda',
          step: 'variants',
          host: base,
          status: 200,
          elapsedMs: varSw.elapsedMilliseconds,
          detail: 'dubs=${variantDubs.length} cached=true',
        );
      } else {
        // 2. /api/aoneroom/resolve across title variants (pre-colon head LAST).
        final cleanTitle = title?.trim() ?? '';
        final variants = cleanTitle.isNotEmpty
            ? Kanchipuram.buildTitleVariants(
                title: cleanTitle,
                originalTitle: originalTitle,
              )
            : const <String>[];
        final heads = <String>{
          if (cleanTitle.isNotEmpty &&
              Kanchipuram.extractTitleHead(cleanTitle) != null)
            Kanchipuram.extractTitleHead(cleanTitle)!.toLowerCase(),
          if (originalTitle != null &&
              Kanchipuram.extractTitleHead(originalTitle) != null)
            Kanchipuram.extractTitleHead(originalTitle)!.toLowerCase(),
        };
        for (final variant in variants) {
          final resolveSw = Stopwatch()..start();
          var hit = await Kanchipuram.resolveAoneroomDubs(
            title: variant,
            isTv: isTv,
            releaseYear: releaseYear,
            resolveHostOverride: base,
            client: client,
          );
          resolveSw.stop();
          if (hit.isEmpty) continue;

          final isHeadVariant = heads.contains(variant.toLowerCase()) &&
              variant.toLowerCase() != cleanTitle.toLowerCase() &&
              (originalTitle == null ||
                  variant.toLowerCase() != originalTitle.toLowerCase());
          Map<String, dynamic>? detail;
          if (isHeadVariant || hit.length <= 1) {
            detail = await Kanchipuram.fetchDetailPublic(
              detailPath: hit.first.dp,
              client: client,
            );
          }
          if (isHeadVariant) {
            if (detail == null ||
                !Kanchipuram.verifyHeadMatch(
                  detail: detail,
                  fullTitle: cleanTitle,
                  head: variant,
                  releaseYear: releaseYear,
                  runtimeMinutes: runtimeMinutes,
                )) {
              ProviderDiag.log(
                provider: 'Nalanda',
                step: 'resolve_head_guard',
                host: base,
                errorClass: 'mismatch',
                detail: detail == null
                    ? 'reason=detail-fail'
                    : 'reason=guard-reject',
              );
              continue;
            }
          }
          if (hit.length <= 1 && detail != null) {
            final subject = detail['subject'] is Map<String, dynamic>
                ? detail['subject'] as Map<String, dynamic>
                : detail;
            final rawDetailDubs = subject['dubs'];
            if (rawDetailDubs is List) {
              final enriched = Kanchipuram.cleanAndDedupeDubs(
                rawDetailDubs.whereType<Map<String, dynamic>>().toList(),
              );
              if (enriched.isNotEmpty) hit = enriched;
            }
          }

          resolvedDubs = hit;
          _resolveCache[cacheKey] = hit;
          pathLabel = isHeadVariant
              ? 'resolve head ok dubs=${hit.length}'
              : 'resolve ok dubs=${hit.length}';
          ProviderDiag.log(
            provider: 'Nalanda',
            step: 'resolve',
            host: base,
            status: 200,
            elapsedMs: resolveSw.elapsedMilliseconds,
            detail:
                '${isHeadVariant ? 'head=true ' : ''}dubs=${hit.length} cached=true',
          );
          break;
        }
      }
    }

    if (resolvedDubs != null && resolvedDubs.isNotEmpty) {
      notes.add(pathLabel ?? 'resolve ok');
      final playSw = Stopwatch()..start();
      final played = await Kanchipuram.playDubsH5(
        dubs: resolvedDubs,
        isTv: isTv,
        seasonNumber: seasonNumber ?? 0,
        episodeNumber: episodeNumber ?? 0,
        client: client,
      );
      playSw.stop();
      if (played.success && (played.videoLinks?.isNotEmpty ?? false)) {
        ProviderDiag.log(
          provider: 'Nalanda',
          step: 'play',
          host: base,
          status: 200,
          elapsedMs: playSw.elapsedMilliseconds,
          detail: 'via=web-play links=${played.videoLinks!.length}',
        );
        final baseLabel = pathLabel ?? 'resolve ok dubs=${resolvedDubs.length}';
        final dlDiag = (played.diagnostic ?? '').trim();
        final fullLabel = dlDiag.isNotEmpty ? '$baseLabel [$dlDiag]' : baseLabel;
        return (
          result: played,
          pathLabel: fullLabel,
          dubCount: resolvedDubs.length,
          notes: notes,
        );
      }
      final playDiag = (played.diagnostic ?? 'web-play fail')
          .replaceFirst(RegExp(r'^Kanchipuram:\s*'), '');
      notes.add(playDiag);
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'play',
        host: base,
        errorClass: 'noSource',
        elapsedMs: playSw.elapsedMilliseconds,
        detail: 'via=web-play',
      );
    } else {
      notes.add('resolve miss');
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'resolve',
        host: base,
        errorClass: 'noSource',
        detail: 'reason=miss',
      );
    }

    // Nalanda never falls back to Kanchipuram search (Beta 167 Fix 2):
    // provider race already tries Kanchipuram separately under its own pill.
    return (result: null, pathLabel: null, dubCount: 0, notes: notes);
  }

  static Future<ProviderLoadResult> _load({
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    String? title,
    String? originalTitle,
    int? releaseYear,
    int? runtimeMinutes,
    http.Client? client,
  }) async {
    final trail = <String>[];
    final base = await _resolveBase(client: client);
    if (base == null) {
      final failedLabel = _lastFailedBases.isNotEmpty
          ? _lastFailedBases.join(', ')
          : defaultBases.map(ProviderDiag.hostOnly).join(', ');
      ProviderDiag.log(
        provider: 'Nalanda',
        step: 'embed',
        errorClass: 'noSource',
        detail: 'reason=base-unreachable hosts=$failedLabel',
      );
      return ProviderLoadResult(
        errorMessage: _genericNotFound,
        diagnostic: 'Nalanda: base unreachable ($failedLabel)',
      );
    }

    final baseHost = ProviderDiag.hostOnly(base);
    final persistedBase = await _readPersistedBase();
    final embedCandidates = <String>{
      if (persistedBase != null) persistedBase,
      ..._remoteBases,
      ...defaultBases,
    }.where((h) => !_isExcludedHost(h)).toList(growable: false);

    // Run dub path (variants -> resolve -> searchAndPlay) AND beta164 primary
    // embed concurrently. Only if primary embedMax < 1080 while dubs are still
    // running do non-blocking upgrade probes fire (0ms added delay on merge).
    final dubFuture = _loadDubsParallel(
      base: base,
      tmdbId: tmdbId,
      isTv: isTv,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      title: title,
      originalTitle: originalTitle,
      releaseYear: releaseYear,
      runtimeMinutes: runtimeMinutes,
      client: client,
    );
    final embedFuture = _loadPrimaryWithNonBlockingUpgrade(
      primaryBase: base,
      candidateBases: embedCandidates,
      tmdbId: tmdbId,
      isTv: isTv,
      dubsReady: dubFuture.then<void>((_) {}, onError: (_) {}),
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      client: client,
    );

    final dubOutcome = await dubFuture;
    final embedOutcome = await embedFuture;
    trail.addAll(dubOutcome.notes);
    trail.add(embedOutcome.trailNote);

    final dubRes = dubOutcome.result;
    if (dubRes != null &&
        dubRes.success &&
        (dubRes.videoLinks?.isNotEmpty ?? false)) {
      final merged = mergeDubsAndEmbed(
        dubLinks: dubRes.videoLinks!,
        embedLinks: embedOutcome.links,
      );
      final subs = (dubRes.subtitleLinks?.isNotEmpty ?? false)
          ? dubRes.subtitleLinks
          : embedOutcome.subs;
      final diag =
          'Nalanda: base=$baseHost ${dubOutcome.pathLabel ?? 'dubs ok'} ${embedOutcome.diag}';
      return ProviderLoadResult(
        success: true,
        videoLinks: merged,
        subtitleLinks: subs,
        diagnostic: diag,
      );
    }

    if (embedOutcome.links.isNotEmpty) {
      return ProviderLoadResult(
        success: true,
        videoLinks: embedOutcome.links,
        subtitleLinks: embedOutcome.subs,
        diagnostic:
            'Nalanda: ${embedOutcome.diag} embed fallback (single audio)',
      );
    }

    return ProviderLoadResult(
      errorMessage: _genericNotFound,
      diagnostic: 'Nalanda: base=$baseHost ${trail.join(' → ')}',
    );
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    String? originalTitle,
    int? releaseYear,
    int? runtimeMinutes,
    http.Client? client,
  }) =>
      _load(
        tmdbId: tmdbId,
        isTv: false,
        title: title,
        originalTitle: originalTitle,
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
        client: client,
      );

  static Future<ProviderLoadResult> loadEpisode({
    required int tmdbId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    String? originalTitle,
    int? releaseYear,
    int? runtimeMinutes,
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
        runtimeMinutes: runtimeMinutes,
        client: client,
      );
}
