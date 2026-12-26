import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'common.dart';

/// Somnath (MoonFlix `orion` source) direct HLS provider.
///
/// Display name: **Somnath**
/// Caption: "Movies & Series | Multi-audio dubs | 1080p"
///
/// Uses only the `orion` source (HLS 1080p master with `EXT-X-MEDIA`
/// multi-audio renditions, no login, no guest cap). `vega`/`quantum`/other
/// sources are NEVER surfaced — if `orion` is absent, falls through honestly.
class Somnath {
  static const defaultApiBase = 'https://moon2377-001-site1.itempurl.com';
  static const defaultReferer = 'https://embed.filmu.in/';

  static const _maxDubs = 6;
  static const _timeout = Duration(seconds: 20);
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36';
  static const _genericError = 'Not available on Somnath';

  static final Random _rng = Random.secure();

  /// Optional test hook overriding the jittered backoff delay on 429/reset.
  @visibleForTesting
  static Duration Function(int seed)? retryDelayOverride;

  static const _priorityLanOrder = <String>[
    'hi',
    'ta',
    'te',
    'ml',
    'kn',
    'en',
  ];

  static const _lanNames = <String, String>{
    'hi': 'Hindi',
    'hin': 'Hindi',
    'ta': 'Tamil',
    'tam': 'Tamil',
    'te': 'Telugu',
    'tel': 'Telugu',
    'ml': 'Malayalam',
    'mal': 'Malayalam',
    'kn': 'Kannada',
    'kan': 'Kannada',
    'bn': 'Bengali',
    'ben': 'Bengali',
    'mr': 'Marathi',
    'mar': 'Marathi',
    'pa': 'Punjabi',
    'pan': 'Punjabi',
    'gu': 'Gujarati',
    'guj': 'Gujarati',
    'en': 'English',
    'eng': 'English',
    'ja': 'Japanese',
    'jpn': 'Japanese',
    'ko': 'Korean',
    'kor': 'Korean',
  };

  static const _nameToCode = <String, String>{
    'hindi': 'hi',
    'tamil': 'ta',
    'telugu': 'te',
    'malayalam': 'ml',
    'kannada': 'kn',
    'bengali': 'bn',
    'marathi': 'mr',
    'punjabi': 'pa',
    'gujarati': 'gu',
    'english': 'en',
    'japanese': 'ja',
    'korean': 'ko',
  };

  static String _configuredApiBase = defaultApiBase;
  static String _configuredReferer = defaultReferer;
  static bool _enabled = true;
  static String? _discoveredApiBase;

  static String get apiBase => _discoveredApiBase ?? _configuredApiBase;
  static String get referer => _configuredReferer;
  static bool get enabled => _enabled;

  /// Updates Remote Config–controlled base URL, referer, and kill-switch.
  static void configure({
    String? apiBase,
    String? referer,
    bool? enabled,
  }) {
    if (apiBase != null) {
      final norm = _normalizeBase(apiBase);
      if (norm.isNotEmpty) {
        _configuredApiBase = norm;
        _discoveredApiBase = null;
      }
    }
    if (referer != null) {
      final norm = _normalizeReferer(referer);
      if (norm.isNotEmpty) _configuredReferer = norm;
    }
    if (enabled != null) {
      _enabled = enabled;
    }
  }

  static void clearDiscoveredBase() {
    _discoveredApiBase = null;
  }

  static String _normalizeBase(String raw) {
    var v = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (v.isEmpty) return '';
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = 'https://$v';
    }
    final uri = Uri.tryParse(v);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  static String _normalizeReferer(String raw) {
    final base = _normalizeBase(raw);
    return base.isEmpty ? '' : '$base/';
  }

  static String get _origin => _normalizeBase(_configuredReferer);

  static Map<String, String> get streamHeaders => <String, String>{
        'Referer': _configuredReferer,
        'Origin': _origin,
        'User-Agent': _userAgent,
      };

  static String _normalizeTitle(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static bool _isGrossMismatch({
    required Map<String, dynamic> payload,
    String? expectedTitle,
    int? expectedYear,
  }) {
    final returnedYearRaw = (payload['year'] ?? payload['releaseYear'])?.toString();
    final returnedYear = returnedYearRaw != null && returnedYearRaw.length >= 4
        ? int.tryParse(returnedYearRaw.substring(0, 4))
        : null;
    if (expectedYear != null &&
        returnedYear != null &&
        (returnedYear - expectedYear).abs() > 2) {
      debugPrint(
        '[Somnath] rejecting gross year mismatch expected=$expectedYear got=$returnedYear',
      );
      return true;
    }
    final returnedTitle = payload['title']?.toString().trim() ?? '';
    if (expectedTitle != null &&
        expectedTitle.trim().isNotEmpty &&
        returnedTitle.isNotEmpty) {
      final a = _normalizeTitle(expectedTitle);
      final b = _normalizeTitle(returnedTitle);
      if (a.isNotEmpty && b.isNotEmpty && !a.contains(b) && !b.contains(a)) {
        final ta = a.split(' ').toSet();
        final tb = b.split(' ').toSet();
        final overlap = ta.intersection(tb).length;
        if (overlap == 0) {
          debugPrint(
            '[Somnath] rejecting gross title mismatch expected="$expectedTitle" got="$returnedTitle"',
          );
          return true;
        }
      }
    }
    return false;
  }

  /// Extracts the `orion` source entry from MoonFlix `/api/stream` JSON.
  ///
  /// Supports BOTH shapes:
  /// - (a) Live shape (Dec 23, 2026 probe): top-level `server: "orion"` +
  ///   `sources: [{url, quality}]` (without per-source name).
  /// - (b) Per-source name shape: `sources: [{source|server|name|id: "orion", url}]`.
  /// - Also accepts single-source envelope `{"server":"orion","url":"..."}`.
  ///
  /// Returns `null` if `available == false` or if only `vega`/`quantum`/other
  /// sources exist.
  static Map<String, dynamic>? extractOrionSource(Object? decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['available'] == false) return null;

    final topLevelServer = (decoded['server'] ?? decoded['source'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final dataMap = decoded['data'] is Map<String, dynamic>
        ? decoded['data'] as Map<String, dynamic>
        : null;
    final dataServer = (dataMap?['server'] ?? dataMap?['source'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final envelopeServer =
        topLevelServer.isNotEmpty ? topLevelServer : dataServer;

    final candidates = <dynamic>[
      decoded['sources'],
      dataMap?['sources'],
      decoded['streams'],
      decoded['results'],
    ];

    for (final list in candidates) {
      if (list is List) {
        // First pass: explicit per-source name match (`orion`).
        for (final entry in list.whereType<Map<String, dynamic>>()) {
          final id = (entry['source'] ??
                  entry['server'] ??
                  entry['name'] ??
                  entry['id'] ??
                  '')
              .toString()
              .trim()
              .toLowerCase();
          if (id == 'orion') {
            final url = (entry['url'] ?? entry['file'] ?? entry['src'] ?? '')
                .toString()
                .trim();
            if (url.isNotEmpty) return entry;
          }
        }
        // Second pass (live shape): top-level `server: "orion"` with unnamed
        // entries `{url, quality}` inside `sources[]`.
        if (envelopeServer == 'orion') {
          for (final entry in list.whereType<Map<String, dynamic>>()) {
            final entryId = (entry['source'] ??
                    entry['server'] ??
                    entry['name'] ??
                    entry['id'] ??
                    '')
                .toString()
                .trim()
                .toLowerCase();
            if (entryId.isNotEmpty && entryId != 'orion') continue;
            final url = (entry['url'] ?? entry['file'] ?? entry['src'] ?? '')
                .toString()
                .trim();
            if (url.isNotEmpty) {
              return <String, dynamic>{...entry, 'server': 'orion'};
            }
          }
        }
      } else if (list is Map<String, dynamic>) {
        for (final entry in list.entries) {
          if (entry.key.trim().toLowerCase() == 'orion') {
            if (entry.value is Map<String, dynamic>) {
              return entry.value as Map<String, dynamic>;
            }
            if (entry.value is String &&
                (entry.value as String).trim().isNotEmpty) {
              return <String, dynamic>{'source': 'orion', 'url': entry.value};
            }
          }
        }
      }
    }

    // Single-source envelope shape: {"source":"orion","url":"..."}
    if (envelopeServer == 'orion') {
      final url = (decoded['url'] ??
              decoded['file'] ??
              dataMap?['url'] ??
              dataMap?['file'] ??
              '')
          .toString()
          .trim();
      if (url.isNotEmpty) return decoded;
    }
    return null;
  }

  /// Counts total entries inside `sources`/`data.sources`/`streams`/`results`.
  static int _countSources(Map<String, dynamic> decoded) {
    final dataMap = decoded['data'] is Map<String, dynamic>
        ? decoded['data'] as Map<String, dynamic>
        : null;
    for (final candidate in <dynamic>[
      decoded['sources'],
      dataMap?['sources'],
      decoded['streams'],
      decoded['results'],
    ]) {
      if (candidate is List) return candidate.length;
      if (candidate is Map) return candidate.length;
    }
    return 0;
  }

  /// Extracts safe top-level server label for diagnostics (never URLs).
  static String _topLevelServerLabel(Map<String, dynamic> decoded) {
    final dataMap = decoded['data'] is Map<String, dynamic>
        ? decoded['data'] as Map<String, dynamic>
        : null;
    final raw = (decoded['server'] ??
            decoded['source'] ??
            dataMap?['server'] ??
            dataMap?['source'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    if (raw.isEmpty) {
      final sources = decoded['sources'] ?? dataMap?['sources'];
      if (sources is List) {
        final names = sources
            .whereType<Map<String, dynamic>>()
            .map((e) => (e['source'] ?? e['server'] ?? e['name'] ?? '')
                .toString()
                .trim()
                .toLowerCase())
            .where((n) => n.isNotEmpty)
            .toSet();
        if (names.isNotEmpty) return names.join(',');
      }
      return 'none';
    }
    return raw;
  }

  /// Parses an HLS master playlist for max variant quality label (e.g. `1080p`)
  /// and `EXT-X-MEDIA:TYPE=AUDIO` renditions, ordered `Original` first, then
  /// `hi/ta/te/ml/kn/en`, capped at [_maxDubs].
  static ({
    String qualityLabel,
    List<({String label, String lanCode, bool isOriginal})> audioDubs,
  }) parseHlsMaster(String playlist) {
    var maxHeight = 0;
    final resRegex = RegExp(r'RESOLUTION=\d+x(\d+)', caseSensitive: false);
    final attrRegex = RegExp(r'([A-Z-]+)=("([^"]*)"|[^,]*)');

    final dubs = <({String label, String lanCode, bool isOriginal, int priority})>[];
    final seenLabels = <String>{};

    for (final rawLine in const LineSplitter().convert(playlist)) {
      final line = rawLine.trim();
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        final m = resRegex.firstMatch(line);
        final h = m != null ? (int.tryParse(m.group(1)!) ?? 0) : 0;
        if (h > maxHeight) maxHeight = h;
      } else if (line.startsWith('#EXT-X-MEDIA:') &&
          line.toUpperCase().contains('TYPE=AUDIO')) {
        final attrs = <String, String>{};
        for (final m in attrRegex.allMatches(line.substring('#EXT-X-MEDIA:'.length))) {
          final key = m.group(1)!.toUpperCase();
          final value = (m.group(3) ?? m.group(2) ?? '').trim();
          attrs[key] = value;
        }
        final rawLang = (attrs['LANGUAGE'] ?? '').trim().toLowerCase();
        final rawName = (attrs['NAME'] ?? '').trim();
        final isDefault = (attrs['DEFAULT'] ?? '').toUpperCase() == 'YES';
        final code = _lanNames.containsKey(rawLang)
            ? (_nameToCode[_lanNames[rawLang]!.toLowerCase()] ?? rawLang)
            : (_nameToCode[rawName.toLowerCase()] ?? rawLang);
        final friendly = _lanNames[rawLang] ??
            _lanNames[code] ??
            (rawName.isNotEmpty ? rawName : (rawLang.isNotEmpty ? rawLang : 'Audio'));
        final label = isDefault ? 'Original' : friendly;
        final dedupe = isDefault ? 'original' : label.toLowerCase();
        if (!seenLabels.add(dedupe)) continue;
        final priority = isDefault
            ? -1
            : (_priorityLanOrder.contains(code)
                ? _priorityLanOrder.indexOf(code)
                : _priorityLanOrder.length);
        dubs.add((
          label: label,
          lanCode: code,
          isOriginal: isDefault,
          priority: priority,
        ));
      }
    }

    dubs.sort((a, b) => a.priority.compareTo(b.priority));
    final quality = maxHeight > 0 ? '${maxHeight}p' : '1080p';
    return (
      qualityLabel: quality,
      audioDubs: dubs
          .take(_maxDubs)
          .map((d) => (label: d.label, lanCode: d.lanCode, isOriginal: d.isOriginal))
          .toList(growable: false),
    );
  }

  /// Extracts a MoonFlix API base host from `media.js` script text.
  static String? parseApiHostFromMediaJs(String script) {
    final match = RegExp(
      r'''https?://[a-zA-Z0-9.-]+(?:\.itempurl\.com|\.moonflix\.[a-z]+|[a-zA-Z0-9.-]*moon[a-zA-Z0-9.-]*)''',
      caseSensitive: false,
    ).firstMatch(script);
    if (match == null) return null;
    final candidate = _normalizeBase(match.group(0)!);
    return candidate.isEmpty ? null : candidate;
  }

  /// Attempts to discover the current MoonFlix API host via the player page's
  /// `media.js` script when the configured base fails.
  static Future<String?> discoverApiBase({http.Client? client}) async {
    final playerOrigin = _origin;
    if (playerOrigin.isEmpty) return null;
    try {
      final pageRes = await (client != null
              ? client.get(Uri.parse(_configuredReferer), headers: streamHeaders)
              : http.get(Uri.parse(_configuredReferer), headers: streamHeaders))
          .timeout(const Duration(seconds: 10));
      if (pageRes.statusCode != 200) {
        debugPrint('[Somnath] discovery player page status=${pageRes.statusCode}');
        return null;
      }
      final scriptMatch = RegExp(
        r'''src=["']([^"']*media\.js[^"']*)["']''',
        caseSensitive: false,
      ).firstMatch(pageRes.body);
      final scriptPath = scriptMatch?.group(1) ?? '/media.js';
      final scriptUri = scriptPath.startsWith('http')
          ? Uri.parse(scriptPath)
          : Uri.parse('$playerOrigin${scriptPath.startsWith('/') ? '' : '/'}$scriptPath');
      final jsRes = await (client != null
              ? client.get(scriptUri, headers: streamHeaders)
              : http.get(scriptUri, headers: streamHeaders))
          .timeout(const Duration(seconds: 10));
      if (jsRes.statusCode != 200) {
        debugPrint('[Somnath] discovery media.js status=${jsRes.statusCode}');
        return null;
      }
      final found = parseApiHostFromMediaJs(jsRes.body);
      if (found != null) {
        _discoveredApiBase = found;
        debugPrint('[Somnath] discovered apiBase host=${Uri.parse(found).host}');
        return found;
      }
      debugPrint('[Somnath] discovery media.js had no matching API host');
    } catch (e) {
      debugPrint('[Somnath] discovery failed: ${e.runtimeType}');
    }
    return null;
  }

  static Uri buildStreamUri({
    required String base,
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
  }) {
    final params = <String, String>{
      'tmdb': '$tmdbId',
      if (!isTv) 'type': 'movie',
      if (isTv && seasonNumber != null) 's': '$seasonNumber',
      if (isTv && episodeNumber != null) 'e': '$episodeNumber',
    };
    return Uri.parse('$base/api/stream').replace(queryParameters: params);
  }

  static Future<http.Response?> _getWithRetry(
    Uri uri, {
    required String step,
    required Duration timeout,
    http.Client? client,
  }) async {
    final host = ProviderDiag.hostOnly(uri.toString());
    for (var attempt = 0; attempt < 2; attempt++) {
      final sw = Stopwatch()..start();
      try {
        final res = await (client != null
                ? client.get(uri, headers: streamHeaders)
                : http.get(uri, headers: streamHeaders))
            .timeout(timeout);
        sw.stop();
        if (ProviderDiag.isRetryableStatus(res.statusCode) && attempt == 0) {
          ProviderDiag.log(
            provider: 'Somnath',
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
          provider: 'Somnath',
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
            provider: 'Somnath',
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
          provider: 'Somnath',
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

  static Future<ProviderLoadResult> _load({
    required int tmdbId,
    required bool isTv,
    int? seasonNumber,
    int? episodeNumber,
    String? title,
    int? releaseYear,
    http.Client? client,
  }) async {
    if (!_enabled) {
      return const ProviderLoadResult(
        errorMessage: 'Somnath is temporarily disabled',
        diagnostic: 'Somnath: disabled',
      );
    }

    var currentBase = apiBase;
    http.Response? res;
    String lastApiDiag = 'api network-error';
    for (var discoveryAttempt = 0; discoveryAttempt < 2; discoveryAttempt++) {
      final uri = buildStreamUri(
        base: currentBase,
        tmdbId: tmdbId,
        isTv: isTv,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
      );
      res = await _getWithRetry(
        uri,
        step: 'api_get',
        timeout: _timeout,
        client: client,
      );
      if (res != null && res.statusCode == 200) break;
      final apiHost = ProviderDiag.hostOnly(currentBase);
      if (res != null && res.statusCode == 404) {
        return ProviderLoadResult(
          errorMessage: _genericError,
          diagnostic: 'Somnath: $apiHost HTTP 404',
        );
      }
      lastApiDiag = res == null
          ? 'api $apiHost network-error'
          : 'api $apiHost ${ProviderDiag.classifyStatus(res.statusCode)}';
      if (discoveryAttempt == 0) {
        final discovered = await discoverApiBase(client: client);
        if (discovered != null && discovered != currentBase) {
          currentBase = discovered;
          continue;
        }
      }
      break;
    }

    if (res == null || res.statusCode != 200) {
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Somnath: $lastApiDiag',
      );
    }

    final parseSw = Stopwatch()..start();
    Map<String, dynamic>? decoded;
    try {
      final obj = jsonDecode(utf8.decode(res.bodyBytes));
      if (obj is Map<String, dynamic>) decoded = obj;
    } catch (e) {
      parseSw.stop();
      ProviderDiag.log(
        provider: 'Somnath',
        step: 'parse',
        host: currentBase,
        status: 200,
        errorClass: 'parse-reject',
        elapsedMs: parseSw.elapsedMilliseconds,
      );
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Somnath: HTTP 200 parse-reject',
      );
    }
    parseSw.stop();
    if (decoded == null) {
      ProviderDiag.log(
        provider: 'Somnath',
        step: 'parse',
        host: currentBase,
        status: 200,
        errorClass: 'parse-reject',
        elapsedMs: parseSw.elapsedMilliseconds,
      );
      return const ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic: 'Somnath: HTTP 200 parse-reject',
      );
    }

    final serverLabel = _topLevelServerLabel(decoded);
    final sourceCount = _countSources(decoded);
    final available = decoded['available'];
    ProviderDiag.log(
      provider: 'Somnath',
      step: 'parse',
      host: currentBase,
      status: 200,
      elapsedMs: parseSw.elapsedMilliseconds,
      detail: 'server=$serverLabel sources=$sourceCount available=${available ?? '-'}',
    );

    if (_isGrossMismatch(
      payload: decoded,
      expectedTitle: title,
      expectedYear: releaseYear,
    )) {
      ProviderDiag.log(
        provider: 'Somnath',
        step: 'orion_check',
        host: currentBase,
        status: 200,
        errorClass: 'parse-reject',
        detail: 'reason=mismatch',
      );
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic:
            'Somnath: HTTP 200 server=$serverLabel sources=$sourceCount mismatch',
      );
    }

    final orionSw = Stopwatch()..start();
    final orion = extractOrionSource(decoded);
    orionSw.stop();
    if (orion == null) {
      final errClass = available == false
          ? 'noSource'
          : (sourceCount == 0 ? 'empty-streams' : 'parse-reject');
      ProviderDiag.log(
        provider: 'Somnath',
        step: 'orion_check',
        host: currentBase,
        status: 200,
        errorClass: errClass,
        elapsedMs: orionSw.elapsedMilliseconds,
        detail: 'server=$serverLabel sources=$sourceCount',
      );
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic:
            'Somnath: HTTP 200 server=$serverLabel sources=$sourceCount $errClass',
      );
    }
    ProviderDiag.log(
      provider: 'Somnath',
      step: 'orion_check',
      host: currentBase,
      status: 200,
      elapsedMs: orionSw.elapsedMilliseconds,
      detail: 'server=orion sources=$sourceCount',
    );

    final streamUrl =
        (orion['url'] ?? orion['file'] ?? orion['src'] ?? '').toString().trim();
    if (streamUrl.isEmpty) {
      ProviderDiag.log(
        provider: 'Somnath',
        step: 'stream_headers',
        host: currentBase,
        status: 200,
        errorClass: 'empty-streams',
      );
      return ProviderLoadResult(
        errorMessage: _genericError,
        diagnostic:
            'Somnath: HTTP 200 server=$serverLabel sources=$sourceCount empty-streams',
      );
    }

    var qualityLabel = (orion['quality'] ?? '').toString().trim();
    if (qualityLabel.isEmpty) qualityLabel = '1080p';
    var audioDubs = const <({String label, String lanCode, bool isOriginal})>[];

    // Fetch master playlist to extract EXT-X-MEDIA audio renditions + variant height.
    final streamUri = Uri.tryParse(streamUrl);
    if (streamUri != null) {
      final m3u8Res = await _getWithRetry(
        streamUri,
        step: 'stream_headers',
        timeout: const Duration(seconds: 12),
        client: client,
      );
      if (m3u8Res != null && m3u8Res.statusCode == 403) {
        return ProviderLoadResult(
          errorMessage: _genericError,
          diagnostic:
              'Somnath: stream ${ProviderDiag.hostOnly(streamUrl)} HTTP 403',
        );
      }
      if (m3u8Res != null &&
          m3u8Res.statusCode == 200 &&
          m3u8Res.body.contains('#EXTM3U')) {
        final parsed = parseHlsMaster(m3u8Res.body);
        qualityLabel = parsed.qualityLabel;
        audioDubs = parsed.audioDubs;
      }
    }

    final links = <RegularVideoLinks>[];
    if (audioDubs.isNotEmpty) {
      for (final dub in audioDubs) {
        links.add(
          RegularVideoLinks(
            url: streamUrl,
            quality: qualityLabel,
            server: dub.label,
            isM3U8: true,
            headers: streamHeaders,
          ),
        );
      }
    } else {
      links.add(
        RegularVideoLinks(
          url: streamUrl,
          quality: qualityLabel,
          server: 'Original',
          isM3U8: streamUrl.contains('.m3u8') || true,
          headers: streamHeaders,
        ),
      );
    }

    return ProviderLoadResult(success: true, videoLinks: links);
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    int? releaseYear,
    http.Client? client,
  }) =>
      _load(
        tmdbId: tmdbId,
        isTv: false,
        title: title,
        releaseYear: releaseYear,
        client: client,
      );

  static Future<ProviderLoadResult> loadEpisode({
    required int tmdbId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    int? releaseYear,
    http.Client? client,
  }) =>
      _load(
        tmdbId: tmdbId,
        isTv: true,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        title: title,
        releaseYear: releaseYear,
        client: client,
      );
}
