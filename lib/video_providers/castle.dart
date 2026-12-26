import 'dart:convert';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;
import 'common.dart';

/// Castle TV direct provider (api.fstcy.com).
///
/// India-focused streaming API: title search, AES-128-CBC encrypted JSON
/// envelopes, per-episode stream resolution with language tracks and
/// 1080p/720p/480p variants. Follows the public Castle provider reference.
///
/// Unlike VixSrc (which addresses titles by TMDB id), Castle is searched by
/// title, so callers pass the TMDB title through [title]; the best
/// title match is picked before resolving streams.
abstract final class Castle {
  static const String _base = 'https://api.fstcy.com';
  static const String _package = 'com.external.castle';
  static const String _channel = 'IndiaA';
  static const String _apkSignKey =
      'ED0955EB04E67A1D9F3305B95454FED485261475';
  static const String _pepper = 'T!BgJB';
  static const String _userAgent = 'okhttp/4.9.3';

  static const Duration _timeout = Duration(seconds: 20);
  static const List<int> _resolutions = [3, 2, 1];
  static const Map<int, String> _qualityLabels = {
    3: '1080p',
    2: '720p',
    1: '480p',
  };

  static String? _cachedKey;

  /// Optional HTTP client override for unit testing (no live network).
  @visibleForTesting
  static http.Client? httpClientOverride;

  static Future<http.Response> _httpGet(Uri uri, {Map<String, String>? headers}) {
    final c = httpClientOverride;
    return (c != null ? c.get(uri, headers: headers) : http.get(uri, headers: headers))
        .timeout(_timeout);
  }

  static Future<http.Response> _httpPost(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) {
    final c = httpClientOverride;
    return (c != null
            ? c.post(uri, headers: headers, body: body)
            : http.post(uri, headers: headers, body: body))
        .timeout(_timeout);
  }

  static Map<String, String> get _headers => {
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        'Accept-Language': 'en-US,en;q=0.9',
        'Referer': '$_base/',
      };

  // -----------------------------------------------------------------
  // Crypto + envelope
  // -----------------------------------------------------------------

  static Future<String> _securityKey() async {
    if (_cachedKey != null) return _cachedKey!;
    try {
      final url = Uri.parse(
        '$_base/v0.1/system/getSecurityKey/1'
        '?channel=$_channel&clientType=1&lang=en-US',
      );
      final res = await _httpGet(url, headers: _headers);
      if (res.statusCode != 200) {
        throw Exception(
          'Castle servers unreachable (HTTP ${res.statusCode}) — '
          'the network may be blocking api.fstcy.com',
        );
      }
      final obj = jsonDecode(res.body);
      if (obj is! Map<String, dynamic>) {
        throw Exception('Castle servers returned an unexpected response');
      }
      final key = obj['data']?.toString() ?? '';
      if (key.isEmpty) {
        throw Exception('Castle servers refused the handshake');
      }
      _cachedKey = key;
      return key;
    } on Exception {
      rethrow;
    } catch (error) {
      throw Exception(
        'cannot reach Castle servers ($error) — '
        'the network may be blocking api.fstcy.com',
      );
    }
  }

  /// AES-128-CBC decrypt of Castle's envelope. The key material is
  /// base64(securityKey) + pepper, first 16 bytes; the IV is the key itself.
  static String? _decrypt(String blobB64, String keyB64) {
    try {
      final keyBytes = base64Decode(keyB64);
      final material = Uint8List.fromList(
        [...keyBytes, ...utf8.encode(_pepper)],
      );
      final aesBytes = material.sublist(0, 16);
      final encrypter = Encrypter(
        AES(Key(aesBytes), mode: AESMode.cbc),
      );
      final blob = base64Decode(blobB64.trim());
      return encrypter.decrypt(Encrypted(blob), iv: IV(aesBytes));
    } catch (_) {
      return null;
    }
  }

  /// Unwraps Castle's response: either a JSON `{code,msg,data}` envelope
  /// holding the encrypted blob, or the raw blob itself. Returns the inner
  /// `data` object on success.
  static Map<String, dynamic>? _unwrap(String raw, String key) {
    var blob = raw.trim();
    try {
      final obj = jsonDecode(raw);
      if (obj is Map<String, dynamic> && obj['data'] is String) {
        blob = obj['data'] as String;
      }
    } catch (_) {
      // raw body is the blob itself
    }
    final plain = _decrypt(blob, key);
    if (plain == null) return null;
    try {
      final obj = jsonDecode(plain);
      if (obj is Map<String, dynamic>) {
        final inner = obj['data'];
        if (inner is Map<String, dynamic>) return inner;
        return obj;
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> _apiGet(String url) async {
    final key = await _securityKey();
    try {
      final res = await _httpGet(Uri.parse(url), headers: _headers);
      if (res.statusCode != 200) {
        throw Exception('Castle request failed (HTTP ${res.statusCode})');
      }
      return _unwrap(res.body, key);
    } catch (error) {
      if (error is Exception) rethrow;
      throw Exception('Castle request failed ($error)');
    }
  }

  static Future<Map<String, dynamic>?> _apiPost(
    String url,
    Map<String, dynamic> body,
  ) async {
    final key = await _securityKey();
    try {
      final res = await _httpPost(
        Uri.parse(url),
        headers: {
          ..._headers,
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: jsonEncode(body),
      );
      if (res.statusCode != 200) {
        throw Exception('Castle request failed (HTTP ${res.statusCode})');
      }
      return _unwrap(res.body, key);
    } catch (error) {
      if (error is Exception) rethrow;
      throw Exception('Castle request failed ($error)');
    }
  }

  @visibleForTesting
  static void clearCachedKeyForTesting() => _cachedKey = null;

  // -----------------------------------------------------------------
  // Catalog: search / detail
  // -----------------------------------------------------------------

  static String _searchUrl(String title) {
    final q = Uri.encodeComponent(title).replaceAll('+', '%20');
    return '$_base/film-api/v1.1.0/movie/searchByKeyword'
        '?channel=$_channel&clientType=1'
        '&keyword=$q&lang=en-US&mode=1&packageName=$_package'
        '&page=1&size=30';
  }

  static String _detailUrl(String castleId) {
    return '$_base/film-api/v1.9.9/movie'
        '?channel=$_channel&clientType=1&lang=en-US'
        '&movieId=$castleId&packageName=$_package';
  }

  static int? _extractYear(Map<String, dynamic> row) {
    for (final key in ['publishTime', 'releaseDate', 'year', 'releaseYear']) {
      final raw = row[key]?.toString().trim() ?? '';
      final m = RegExp(r'\b(19|20)\d{2}\b').firstMatch(raw);
      if (m != null) return int.tryParse(m.group(0)!);
    }
    return null;
  }

  static int? _extractRuntimeMinutes(Map<String, dynamic> row) {
    for (final key in ['duration', 'runtime', 'minutes']) {
      final v = row[key];
      if (v is num && v > 0) {
        // Duration > 600 is likely seconds.
        return v > 600 ? (v / 60).round() : v.round();
      }
      if (v is String) {
        final parsed = num.tryParse(v.trim());
        if (parsed != null && parsed > 0) {
          return parsed > 600 ? (parsed / 60).round() : parsed.round();
        }
      }
    }
    return null;
  }

  static String _normalizeForExact(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// Collects up to [maxCandidates] exact-title rows passing year (±1) and
  /// runtime (±20 min) filters (Beta 162 Fix 4 item 5).
  static List<Map<String, dynamic>> collectExactMatches(
    List<dynamic> rows,
    String title, {
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
    int maxCandidates = 5,
  }) {
    final target = _normalizeForExact(title);
    if (target.isEmpty) return const <Map<String, dynamic>>[];
    final origLang = originalLanguage?.trim().toLowerCase() ?? '';

    final scored = <({Map<String, dynamic> row, double score, int index})>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row is! Map<String, dynamic>) continue;
      final name = row['title']?.toString() ?? '';
      if (name.isEmpty) continue;
      final candNorm = _normalizeForExact(name);
      if (candNorm != target) continue;

      final candYear = _extractYear(row);
      if (releaseYear != null && candYear != null) {
        final diff = (candYear - releaseYear).abs();
        if (diff > 1) {
          debugPrint(
            '[Hampi] rejected "$name" year=$candYear (expected $releaseYear)',
          );
          continue;
        }
      }

      final candRuntime = _extractRuntimeMinutes(row);
      if (runtimeMinutes != null &&
          runtimeMinutes > 0 &&
          candRuntime != null &&
          candRuntime > 0) {
        final diff = (candRuntime - runtimeMinutes).abs();
        if (diff > 20) {
          debugPrint(
            '[Hampi] rejected "$name" runtime=${candRuntime}m '
            '(expected ${runtimeMinutes}m)',
          );
          continue;
        }
      }

      var score = 100.0;
      if (releaseYear != null && candYear == releaseYear) score += 20;
      if (runtimeMinutes != null && candRuntime != null) {
        score += (20 - (candRuntime - runtimeMinutes).abs()).clamp(0, 20);
      }
      final candLang =
          (row['language'] ?? row['lang'] ?? '').toString().toLowerCase();
      if (origLang.isNotEmpty && candLang.contains(origLang)) {
        score += 15;
      }
      if (!name.contains('[')) score += 5;

      scored.add((row: row, score: score, index: i));
    }
    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.index.compareTo(b.index);
    });
    return scored
        .take(maxCandidates)
        .map((e) => e.row)
        .toList(growable: false);
  }

  /// Strict Castle/Hampi candidate matching (Fix 5 — prevents wrong Premalu
  /// Aha movie mismatch). Keeps single-row selection compatibility while
  /// [_searchTitle] inspects details across exact-title ties.
  static Map<String, dynamic>? pickBestMatch(
    List<dynamic> rows,
    String title, {
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
  }) {
    final matches = collectExactMatches(
      rows,
      title,
      releaseYear: releaseYear,
      runtimeMinutes: runtimeMinutes,
      originalLanguage: originalLanguage,
    );
    return matches.isEmpty ? null : matches.first;
  }

  /// Tolerant check for Castle's `existIndividualVideo` flag (Beta 162 Fix 4).
  static bool isIndividualFlag(Object? value) {
    if (value == true || value == 1) return true;
    final s = value?.toString().trim().toLowerCase() ?? '';
    return s == 'true' || s == '1';
  }

  static const List<String> _languagePriority = <String>[
    'hindi',
    'tamil',
    'malayalam',
    'kannada',
    'english',
  ];

  static final RegExp _trailingOriginalTag =
      RegExp(r'\s*[\[(]\s*original\s*[\])]\s*$', caseSensitive: false);

  /// Cleans, dedupes (keeping original), and orders Castle episode tracks:
  /// original first, then Hindi/Tamil/Malayalam/Kannada/English, then A–Z.
  static List<
      ({
        String? id,
        String name,
        bool isOriginal,
        bool isIndividual,
      })> cleanAndOrderTracks(
    List<Map<String, dynamic>> rawTracks, {
    String? originalLanguage,
  }) {
    final targetOrigIso = originalLanguage != null
        ? isoLanguageCodeForCastleTrack(originalLanguage)
        : null;
    final byLang = <String, ({
      String? id,
      String name,
      bool isOriginal,
      bool isIndividual,
    })>{};

    for (final t in rawTracks) {
      final rawLang = (t['languageName']?.toString() ?? '').trim();
      final fallbackAbbr = (t['abbreviate']?.toString() ?? '').trim();
      final rawName = rawLang.isNotEmpty ? rawLang : fallbackAbbr;
      final explicitOriginal = t['isOriginal'] == true ||
          _trailingOriginalTag.hasMatch(rawName) ||
          rawName.toLowerCase() == 'original';
      var cleaned = rawName.replaceAll(_trailingOriginalTag, '').trim();
      if (cleaned.isEmpty && explicitOriginal) cleaned = 'Original';
      final matchesOrig = targetOrigIso != null &&
          isoLanguageCodeForCastleTrack(cleaned) == targetOrigIso;
      final isOriginal = explicitOriginal || matchesOrig;
      final id = t['languageId']?.toString().trim();
      final isIndividual = isIndividualFlag(t['existIndividualVideo']);
      final entry = (
        id: (id != null && id.isNotEmpty) ? id : null,
        name: cleaned,
        isOriginal: isOriginal,
        isIndividual: isIndividual,
      );
      final key = cleaned.isNotEmpty ? cleaned.toLowerCase() : '__id:${id ?? ''}';
      final existing = byLang[key];
      if (existing == null ||
          (entry.isOriginal && !existing.isOriginal) ||
          (entry.isIndividual && !existing.isIndividual)) {
        byLang[key] = entry;
      }
    }

    final list = byLang.values.toList(growable: false);
    int rank(({String? id, String name, bool isOriginal, bool isIndividual}) t) {
      if (targetOrigIso != null &&
          isoLanguageCodeForCastleTrack(t.name) == targetOrigIso) {
        return -2;
      }
      if (t.isOriginal) return -1;
      final idx = _languagePriority.indexOf(t.name.toLowerCase());
      return idx >= 0 ? idx : 100;
    }

    list.sort((a, b) {
      final ra = rank(a);
      final rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// Plans Castle stream requests for an episode:
  /// - Individual branch (any track individual): every deduped track by its
  ///   `languageId` labelled with cleaned language name.
  /// - Shared-only branch: ordered attempts `(no languageId)` -> `(original id)`
  ///   -> `(first track id)` with no language label claim.
  static ({
    bool hasIndividual,
    List<({String? id, String name, String via})> requests,
    int trackCount,
  }) planCastleTracks(
    List<Map<String, dynamic>> rawTracks, {
    String? originalLanguage,
  }) {
    final cleaned = cleanAndOrderTracks(
      rawTracks,
      originalLanguage: originalLanguage,
    );
    final hasIndividual = cleaned.any((t) => t.isIndividual);
    if (hasIndividual) {
      return (
        hasIndividual: true,
        requests: cleaned
            .map((t) => (id: t.id, name: t.name, via: 'individual'))
            .toList(growable: false),
        trackCount: cleaned.length,
      );
    }

    final attempts = <({String? id, String name, String via})>[
      (id: null, name: '', via: 'no-language-id'),
    ];
    final seenIds = <String>{};
    final original = cleaned.where((t) => t.isOriginal && t.id != null).firstOrNull;
    if (original != null && seenIds.add(original.id!)) {
      attempts.add((id: original.id, name: '', via: 'original-id'));
    }
    final firstId = rawTracks
        .map((t) => t['languageId']?.toString().trim())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .firstOrNull;
    if (firstId != null && seenIds.add(firstId)) {
      attempts.add((id: firstId, name: '', via: 'first-id'));
    }
    return (
      hasIndividual: false,
      requests: attempts,
      trackCount: cleaned.length,
    );
  }

  /// Picks the episode with the most cleaned tracks (tie: has original track,
  /// then first in list order). Used for `loadMovie` and multi-match tiebreak.
  static Map<String, dynamic>? pickBestEpisode(List<dynamic> episodes) {
    Map<String, dynamic>? best;
    var bestCount = -1;
    var bestHasOrig = false;
    for (final ep in episodes) {
      if (ep is! Map<String, dynamic>) continue;
      final rawTracks = ep['tracks'] is List
          ? (ep['tracks'] as List).whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];
      final cleaned = cleanAndOrderTracks(rawTracks);
      final count = cleaned.length;
      final hasOrig = cleaned.any((t) => t.isOriginal);
      if (best == null ||
          count > bestCount ||
          (count == bestCount && hasOrig && !bestHasOrig)) {
        best = ep;
        bestCount = count;
        bestHasOrig = hasOrig;
      }
    }
    return best;
  }

  /// Chooses the best exact-title match using fetched details: most tracks in
  /// best episode wins (tie: has original track, then search order).
  static Map<String, dynamic>? pickBestDetailedCandidate(
    List<({Map<String, dynamic> row, Map<String, dynamic>? detail})> candidates,
  ) {
    Map<String, dynamic>? bestRow;
    var bestCount = -1;
    var bestHasOrig = false;
    for (final c in candidates) {
      final eps = c.detail?['episodes'];
      var count = 0;
      var hasOrig = false;
      if (eps is List) {
        final bestEp = pickBestEpisode(eps);
        if (bestEp != null && bestEp['tracks'] is List) {
          final cleaned = cleanAndOrderTracks(
            (bestEp['tracks'] as List)
                .whereType<Map<String, dynamic>>()
                .toList(),
          );
          count = cleaned.length;
          hasOrig = cleaned.any((t) => t.isOriginal);
        }
      }
      if (bestRow == null ||
          count > bestCount ||
          (count == bestCount && hasOrig && !bestHasOrig)) {
        bestRow = c.row;
        bestCount = count;
        bestHasOrig = hasOrig;
      }
    }
    return bestRow;
  }

  static Future<({Map<String, dynamic> row, Map<String, dynamic>? detail})?>
      _searchTitle(
    String title, {
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
  }) async {
    final data = await _apiGet(_searchUrl(title));
    final rows = data?['rows'];
    if (rows is! List || rows.isEmpty) return null;
    final candidates = collectExactMatches(
      rows,
      title,
      releaseYear: releaseYear,
      runtimeMinutes: runtimeMinutes,
      originalLanguage: originalLanguage,
    );
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) {
      return (row: candidates.first, detail: null);
    }

    final detailed =
        <({Map<String, dynamic> row, Map<String, dynamic>? detail})>[];
    for (final row in candidates) {
      final id = _castleIdOf(row);
      Map<String, dynamic>? detail;
      if (id.isNotEmpty) {
        try {
          detail = await _apiGet(_detailUrl(id));
        } catch (_) {
          detail = null;
        }
      }
      detailed.add((row: row, detail: detail));
    }
    final winnerRow = pickBestDetailedCandidate(detailed);
    if (winnerRow == null) return null;
    return detailed.firstWhere((e) => identical(e.row, winnerRow));
  }

  static String _castleIdOf(Map<String, dynamic> row) {
    final id = row['id']?.toString() ?? '';
    if (id.isNotEmpty) return id;
    return row['redirectId']?.toString() ?? '';
  }

  // -----------------------------------------------------------------
  // Stream resolution
  // -----------------------------------------------------------------

  static Map<String, dynamic> _videoBody({
    required String movieId,
    required String episodeId,
    required int resolution,
    String? languageId,
  }) {
    return {
      'mode': '1',
      'appMarket': 'GuanWang',
      'clientType': '1',
      'woolUser': 'false',
      'apkSignKey': _apkSignKey,
      'androidVersion': '13',
      'movieId': movieId,
      'episodeId': episodeId,
      'isNewUser': 'true',
      'resolution': resolution.toString(),
      'packageName': _package,
      if (languageId != null) 'languageId': languageId,
    };
  }

  static String get _videoUrl => '$_base/film-api/v2.0.1/movie/getVideo2'
      '?clientType=1&packageName=$_package&channel=$_channel&lang=en-US';

  static List<RegularSubtitleLinks> _parseSubtitles(Map<String, dynamic> data) {
    final out = <RegularSubtitleLinks>[];
    final subs = data['subtitles'];
    if (subs is! List) return out;
    for (final s in subs) {
      if (s is! Map<String, dynamic>) continue;
      final url = s['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      out.add(
        RegularSubtitleLinks(
          url: url,
          language: (s['abbreviate']?.toString() ?? '').isNotEmpty
              ? s['abbreviate'].toString()
              : (s['title']?.toString().isNotEmpty == true
                  ? s['title'].toString()
                  : 'Unknown'),
        ),
      );
    }
    return out;
  }

  /// Resolves playable streams for one Castle episode.
  static Future<ProviderLoadResult> _resolveEpisodeStreams({
    required String movieId,
    required String episodeId,
    Map<String, dynamic>? prefetchedDetail,
    String? originalLanguage,
  }) async {
    final detail = prefetchedDetail ?? await _apiGet(_detailUrl(movieId));
    final episodes = detail?['episodes'];
    if (episodes is! List) {
      return const ProviderLoadResult(
        errorMessage: 'Castle: episode list not found',
        diagnostic: 'castle download none branch=unknown',
      );
    }

    Map<String, dynamic>? episode;
    for (final ep in episodes) {
      if (ep is Map<String, dynamic> && ep['id']?.toString() == episodeId) {
        episode = ep;
        break;
      }
    }
    if (episode == null) {
      return const ProviderLoadResult(
        errorMessage: 'Castle: episode not found',
        diagnostic: 'castle download none branch=unknown',
      );
    }

    final rawTrackList = episode['tracks'] is List
        ? (episode['tracks'] as List)
            .whereType<Map<String, dynamic>>()
            .toList()
        : const <Map<String, dynamic>>[];
    final plan = planCastleTracks(
      rawTrackList,
      originalLanguage: originalLanguage,
    );

    final streams = <RegularVideoLinks>[];
    var subtitles = <RegularSubtitleLinks>[];
    var subtitlesCollected = false;
    final seen = <String>{};
    var dropped = 0;
    String? sharedVia;

    for (final track in plan.requests) {
      final langId = track.id;
      final langName = track.name;
      var trackFoundStream = false;
      for (final res in _resolutions) {
        Map<String, dynamic>? data;
        try {
          data = await _apiPost(
            _videoUrl,
            _videoBody(
              movieId: movieId,
              episodeId: episodeId,
              resolution: res,
              languageId: langId,
            ),
          );
        } catch (_) {
          continue; // flaky attempt; try the next resolution
        }
        if (data == null) continue;
        final videoUrl = (data['videoUrl']?.toString() ?? '').isNotEmpty
            ? data['videoUrl'].toString()
            : data['url']?.toString() ?? '';
        if (videoUrl.isEmpty) continue;

        trackFoundStream = true;
        if (!subtitlesCollected) {
          subtitles = _parseSubtitles(data);
          subtitlesCollected = true;
        }

        final quality = _qualityLabels[res] ?? '${res}p';
        final dedupeKey =
            langName.isNotEmpty ? '$langName|$quality' : quality;
        if (!seen.add(dedupeKey)) continue;
        streams.add(
          RegularVideoLinks(
            url: videoUrl,
            quality: quality,
            server: langName.isNotEmpty ? langName : null,
            isM3U8: videoUrl.contains('m3u8'),
            headers: {
              'Referer': '$_base/',
              'User-Agent': _userAgent,
            },
          ),
        );
      }
      if (plan.hasIndividual) {
        if (!trackFoundStream) dropped++;
      } else if (trackFoundStream) {
        sharedVia = track.via;
        break;
      }
    }

    if (streams.isEmpty) {
      final branch = plan.hasIndividual ? 'individual' : 'shared';
      return ProviderLoadResult(
        errorMessage:
            'Castle: no playable streams for this title (it may not be '
            'on Castle, or this quality/language is blocked)',
        diagnostic: 'castle download none branch=$branch',
      );
    }

    final orderedTracks = cleanAndOrderTracks(
      rawTrackList,
      originalLanguage: originalLanguage,
    );
    final origName = orderedTracks
        .where((t) => t.isOriginal && t.name.isNotEmpty)
        .map((t) => t.name)
        .firstOrNull;
    final finalStreams = (!plan.hasIndividual && orderedTracks.length > 1)
        ? expandSharedMuxTracks(
            rawTracks: rawTrackList,
            sharedStreams: streams,
            originalLanguage: originalLanguage,
          )
        : streams;
    final expandedCount = finalStreams
        .map((s) => s.server ?? '')
        .where((s) => s.isNotEmpty)
        .toSet()
        .length;
    final origLangTag = 'origLang=${originalLanguage ?? 'null'}';
    final diag = plan.hasIndividual
        ? (dropped > 0
            ? 'castle individual tracks=${plan.trackCount} streams=${finalStreams.length} dropped=$dropped $origLangTag'
            : 'castle individual tracks=${plan.trackCount} streams=${finalStreams.length} $origLangTag')
        : 'castle shared-mux tracks=${plan.trackCount} langs=$expandedCount via=${sharedVia ?? 'no-language-id'}'
            '${origName != null ? ' orig=$origName' : ''} $origLangTag';
    return ProviderLoadResult(
      success: true,
      videoLinks: finalStreams,
      subtitleLinks: subtitles,
      diagnostic: diag,
    );
  }

  static const Map<String, String> _castleLangToIso3 = <String, String>{
    'hindi': 'hin',
    'hi': 'hin',
    'hin': 'hin',
    'kannada': 'kan',
    'kn': 'kan',
    'kan': 'kan',
    'malayalam': 'mal',
    'ml': 'mal',
    'mal': 'mal',
    'tamil': 'tam',
    'ta': 'tam',
    'tam': 'tam',
    'telugu': 'tel',
    'te': 'tel',
    'tel': 'tel',
    'english': 'eng',
    'en': 'eng',
    'eng': 'eng',
    'bengali': 'ben',
    'bn': 'ben',
    'ben': 'ben',
    'marathi': 'mar',
    'mr': 'mar',
    'mar': 'mar',
    'gujarati': 'guj',
    'gu': 'guj',
    'guj': 'guj',
    'punjabi': 'pan',
    'pa': 'pan',
    'pan': 'pan',
    'odia': 'ori',
    'oriya': 'ori',
    'or': 'ori',
    'ori': 'ori',
    'assamese': 'asm',
    'as': 'asm',
    'asm': 'asm',
    'urdu': 'urd',
    'ur': 'urd',
    'urd': 'urd',
  };

  /// Maps a Castle cleaned language name or code to its ISO 639-2/3 code.
  static String? isoLanguageCodeForCastleTrack(String rawName) {
    final key = rawName.trim().toLowerCase();
    if (key.isEmpty || key == 'original') return null;
    return _castleLangToIso3[key];
  }

  /// Beta 166 Fix 2: when Castle serves shared-mux MPEG-TS segments
  /// (`existIndividualVideo=false`, >1 language), expand each shared quality
  /// into grouped language entries carrying `muxedAudioLanguage` so the
  /// fork's `TsAudioPidFilterDataSource` isolates the chosen audio PID.
  /// Original language comes first. Single-language titles stay untouched.
  static List<RegularVideoLinks> expandSharedMuxTracks({
    required List<Map<String, dynamic>> rawTracks,
    required List<RegularVideoLinks> sharedStreams,
    String? originalLanguage,
  }) {
    final ordered = cleanAndOrderTracks(
      rawTracks,
      originalLanguage: originalLanguage,
    );
    if (ordered.length <= 1 || sharedStreams.isEmpty) return sharedStreams;
    final candidates = ordered
        .map((t) => (name: t.name, iso: isoLanguageCodeForCastleTrack(t.name)))
        .where((e) => e.name.isNotEmpty && e.iso != null)
        .toList(growable: false);
    if (candidates.length <= 1) return sharedStreams;

    final rawOrderIsos = <String>[];
    for (final t in rawTracks) {
      final rawLang = (t['languageName']?.toString() ?? '').trim();
      final fallbackAbbr = (t['abbreviate']?.toString() ?? '').trim();
      final rawName = (rawLang.isNotEmpty ? rawLang : fallbackAbbr)
          .replaceAll(_trailingOriginalTag, '')
          .trim();
      final iso = isoLanguageCodeForCastleTrack(rawName);
      if (iso != null && !rawOrderIsos.contains(iso)) {
        rawOrderIsos.add(iso);
      }
    }

    final out = <RegularVideoLinks>[];
    final seen = <String>{};
    for (final lang in candidates) {
      for (final s in sharedStreams) {
        final quality = s.quality ?? 'unknown quality';
        if (!seen.add('${lang.name}|$quality')) continue;
        out.add(
          RegularVideoLinks(
            url: s.url,
            quality: quality,
            server: lang.name,
            isM3U8: s.isM3U8,
            isDash: s.isDash,
            headers: s.headers,
            sizeToken: s.sizeToken,
            muxedAudioLanguage: lang.iso,
            muxedAudioOrder: rawOrderIsos.length > 1 ? rawOrderIsos : null,
          ),
        );
      }
    }
    return out.isNotEmpty ? out : sharedStreams;
  }

  // -----------------------------------------------------------------
  // Public entry points (mirror VixSrc's contract)
  // -----------------------------------------------------------------

  @visibleForTesting
  static Future<ProviderLoadResult> Function({
    required int movieId,
    String? title,
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
  })? loadMovieOverrideForTesting;

  static Future<ProviderLoadResult> loadMovie({
    required int movieId,
    String? title,
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
  }) async {
    final override = loadMovieOverrideForTesting;
    if (override != null) {
      return override(
        movieId: movieId,
        title: title,
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
        originalLanguage: originalLanguage,
      );
    }
    if (title == null || title.trim().isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Castle: title is required for search',
      );
    }
    try {
      final found = await _searchTitle(
        title.trim(),
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
        originalLanguage: originalLanguage,
      );
      if (found == null) {
        return ProviderLoadResult(
          errorMessage: 'Castle: no match found for "${title.trim()}"',
        );
      }
      final castleId = _castleIdOf(found.row);
      if (castleId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: invalid match',
        );
      }
      final detail = found.detail ?? await _apiGet(_detailUrl(castleId));
      final episodes = detail?['episodes'];
      if (episodes is! List || episodes.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: no episodes found',
          diagnostic: 'castle download none branch=unknown',
        );
      }
      final ep = pickBestEpisode(episodes);
      if (ep == null) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: invalid episode',
        );
      }
      final episodeId = ep['id']?.toString() ?? '';
      if (episodeId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: invalid episode id',
        );
      }
      return _resolveEpisodeStreams(
        movieId: castleId,
        episodeId: episodeId,
        prefetchedDetail: detail,
        originalLanguage: originalLanguage,
      );
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Castle: $error');
    }
  }

  static Future<ProviderLoadResult> loadEpisode({
    required int tvId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    String? originalLanguage,
  }) async {
    if (title == null || title.trim().isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Castle: title is required for search',
      );
    }
    if (seasonNumber <= 0 || episodeNumber <= 0) {
      return const ProviderLoadResult(
        errorMessage: 'Castle: invalid season/episode number',
      );
    }
    try {
      final found = await _searchTitle(
        title.trim(),
        originalLanguage: originalLanguage,
      );
      if (found == null) {
        return ProviderLoadResult(
          errorMessage: 'Castle: no match found for "${title.trim()}"',
        );
      }
      var seriesId = _castleIdOf(found.row);
      if (seriesId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: invalid match',
        );
      }

      // Seasons on Castle carry their own ids; resolve the target season.
      var detail = found.detail ?? await _apiGet(_detailUrl(seriesId));
      final seasons = detail?['seasons'];
      if (seasons is List && seasons.length > 1) {
        for (final s in seasons) {
          if (s is Map<String, dynamic> &&
              (s['number']?.toString() == seasonNumber.toString())) {
            final seasonId = s['movieId']?.toString() ?? '';
            if (seasonId.isNotEmpty) {
              seriesId = seasonId;
              detail = await _apiGet(_detailUrl(seriesId));
              break;
            }
          }
        }
      }

      final episodes = detail?['episodes'];
      if (episodes is! List || episodes.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: no episodes found',
        );
      }
      String episodeId = '';
      for (final ep in episodes) {
        if (ep is Map<String, dynamic> &&
            ep['number']?.toString() == episodeNumber.toString()) {
          episodeId = ep['id']?.toString() ?? '';
          break;
        }
      }
      if (episodeId.isEmpty) {
        return const ProviderLoadResult(
          errorMessage: 'Castle: episode not found',
        );
      }
      return _resolveEpisodeStreams(
        movieId: seriesId,
        episodeId: episodeId,
        prefetchedDetail: detail,
        originalLanguage: originalLanguage,
      );
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Castle: $error');
    }
  }
}
