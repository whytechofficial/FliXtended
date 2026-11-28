import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'common.dart';

/// Travancore — YouTube direct provider (display name Travancore, an
/// old-city name like Hampi / Nalanda / Dholavira).
///
/// Plays full movies uploaded to YouTube, preferring the official
/// (rights-holder) channels. Search + match over InnerTube (YouTube's
/// private JSON API, the same API the official clients use); streams
/// are the muxed MP4 formats the ANDROID client returns directly, so
/// no signature deciphering is needed. Muxed tops out at 720p on this
/// path; the ANDROID client usually returns 360p for these old films.
///
/// Two filters keep narrated-story videos out. A static poster with a
/// 2.5-4h voiceover is as long as a real movie, so a duration floor
/// alone cannot catch it:
///  1. Duration must be close to the TMDB runtime (within 30 minutes)
///     when the runtime is known; a 60-minute floor when it is not.
///  2. A title + description blocklist (explained, full story, katha,
///     vivaranam, review, narration, trailer, songs, scenes, ...).
/// If nothing passes every check, this provider reports not-found —
/// it never surfaces a narrated-story video as the movie.
///
/// Beta124: official channels bypass the resolve-time (full
/// description) blocklist gate — their own descriptions trip it
/// (song lists, synopses) — and the provider now tries up to 5
/// passing candidates instead of 2, so one narrated video on top no
/// longer decides the whole lookup.
abstract final class YouTube {
  // InnerTube search uses the public WEB key; the ANDROID player
  // client needs no key at all (youtube_explode_dart's androidSdkless
  // client). Sending the WEB key with a mobile clientName answers
  // HTTP 400 — the key is client-scoped.
  static const _searchUrl =
      'https://www.youtube.com/youtubei/v1/search?key=AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8&prettyPrint=false';
  static const _playerUrl =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  static const _searchTimeout = Duration(seconds: 15);
  static const _playerTimeout = Duration(seconds: 15);

  /// Player resolve attempts: the best passing candidate first, then
  /// the next ones if the first ones are unplayable or rejected at
  /// resolve time. Bounded so one slow YouTube lookup cannot stall
  /// title loads. Raised 2 -> 5 in beta124: the on-device log showed
  /// the real film was sometimes the 3rd+ candidate while the top 2
  /// were narrated videos, so stopping at 2 made playback a lottery.
  static const _maxResolveAttempts = 5;

  /// A full film must be at least this long when the TMDB runtime is
  /// unknown (strict fallback mode).
  static const _minFeatureSeconds = 3600;

  /// How close a candidate's duration must be to the TMDB runtime.
  static const _runtimeTolerance = Duration(minutes: 30);

  static const _androidUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

  static const _webUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  /// Official (rights-holder) channels, by channel id. A preference,
  /// not a filter: an unofficial full movie still plays if it passes
  /// the title / duration / blocklist checks. Resolved 2026-11-28
  /// from the verified uploads (player videoDetails.channelId) and
  /// channel search; a wrong id here only affects ranking, never
  /// correctness.
  static const _officialChannelIds = <String>{
    'UCrtwzlQDYRs4vReNd_Ro91w', // Millennium Cinemas
    'UCvANYBOSmq2IasMM-djF-cQ', // Millennium Audios
    'UCD85jumzboZE1k_tsbPzuVQ', // Vee Malayalam (Movie World)
    'UCWNylFF5xSiHkUgLBAkrg7Q', // Latest Malayalam Comedy (Movie World)
    'UCcGv6BE6dGAzgVGf0Ds-SXw', // Movie World Entertainments
    'UCohACvzMUuJhJ7llReBHRag', // TVNXT Malayalam
    'UCGH6FMbhlmVDUP96nQVYe2Q', // API Malayalam Movies
    'UCBOmfqgTZi7yDp4-3Lr_3lA', // Shemaroo Movies
    'UCEKWXRsfUHkan-D_ljU8Asw', // Rajshri
    'UCYauDsl-rswjQGpA0_-Z9Pw', // Ultra Movie Parlour
    'UCpcsv3Ow-8IhoUGDEfPetsQ', // Venus Movies
    'UCyoXW-Dse7fURq30EWl_CUA', // Goldmines
    'UCzqUBVAHHK6vz2e7z94tBuQ', // Satyam Audios
  };

  /// Narrated-story / clip / promo markers, matched as whole words or
  /// phrases (case-insensitive) against a candidate's title and
  /// description. Bare "story" is deliberately NOT in the list: real
  /// film titles contain it ("Love Story"), so it is only blocked as
  /// part of a narrated-story phrase ("full story", "audio story",
  /// "story in malayalam", ...). The duration check is the primary
  /// filter for narrated stories; this list is the second gate.
  static const _blockedPhrases = <String>[
    'explained',
    'explanation',
    'full story',
    'audio story',
    'movie story',
    'story in malayalam',
    'story in hindi',
    'story in tamil',
    'story explained',
    'movie explained',
    'explained in malayalam',
    'explained in hindi',
    'explained in tamil',
    'katha',
    'kadhay',
    'vivaranam',
    'summary',
    'review',
    'narration',
    'narrated',
    'trailer',
    'teaser',
    'songs',
    'scenes',
    'climax',
    'comedy scenes',
  ];

  static final _blockedPatterns = _blockedPhrases
      .map((phrase) => RegExp(
            '\\b${RegExp.escape(phrase)}\\b',
            caseSensitive: false,
          ))
      .toList(growable: false);

  /// The first blocked phrase matching [text], or null. Used by the
  /// resolve-time gate so a rejection can log which phrase killed
  /// which upload (beta124: the on-device log only ever said
  /// "narrated story", never which video or phrase).
  static String? _matchedBlockedPhrase(String text) {
    for (var i = 0; i < _blockedPhrases.length; i++) {
      if (_blockedPatterns[i].hasMatch(text)) return _blockedPhrases[i];
    }
    return null;
  }

  static bool _isBlocked(String text) =>
      _matchedBlockedPhrase(text) != null;

  static List<String> _tokens(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList();

  static String _normalized(String value) => _tokens(value).join(' ');

  static String _runsText(Object? node) {
    if (node is! Map<String, dynamic>) return '';
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .whereType<Map<String, dynamic>>()
          .map((run) => run['text']?.toString() ?? '')
          .join();
    }
    return '';
  }

  static int? _parseLength(String? text) {
    if (text == null || text.isEmpty) return null;
    final parts = text.split(':');
    if (parts.length > 3) return null;
    var seconds = 0;
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null) return null;
      seconds = seconds * 60 + value;
    }
    return seconds;
  }

  static Future<Map<String, dynamic>?> _postJson(
    String url,
    Map<String, dynamic> body,
    String userAgent, {
    http.Client? client,
    required Duration timeout,
  }) async {
    try {
      final response = await (client == null
              ? http.post(
                  Uri.parse(url),
                  headers: {
                    'Content-Type': 'application/json',
                    'User-Agent': userAgent,
                  },
                  body: jsonEncode(body),
                )
              : client.post(
                  Uri.parse(url),
                  headers: {
                    'Content-Type': 'application/json',
                    'User-Agent': userAgent,
                  },
                  body: jsonEncode(body),
                ))
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final obj = jsonDecode(response.body);
      return obj is Map<String, dynamic> ? obj : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _androidContext() => {
        'clientName': 'ANDROID',
        'clientVersion': '20.10.38',
        'userAgent': _androidUserAgent,
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
        'osName': 'Android',
        'osVersion': '11',
      };

  static Map<String, dynamic> _webContext() => {
        'clientName': 'WEB',
        'clientVersion': '2.20240111.09.00',
        'hl': 'en',
        'gl': 'US',
      };

  static List<_YouTubeCandidate> _parseSearchResults(
    Map<String, dynamic> json,
  ) {
    final out = <_YouTubeCandidate>[];
    final contents = json['contents']?['twoColumnSearchResultsRenderer']
        ?['primaryContents']?['sectionListRenderer']?['contents'];
    if (contents is! List) return out;
    for (final section in contents) {
      if (section is! Map<String, dynamic>) continue;
      final items = section['itemSectionRenderer']?['contents'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final renderer = item['videoRenderer'];
        if (renderer is! Map<String, dynamic>) continue;
        final videoId = renderer['videoId']?.toString() ?? '';
        if (videoId.isEmpty) continue;
        final title = _runsText(renderer['title']);
        if (title.isEmpty) continue;
        final duration =
            _parseLength(renderer['lengthText']?['simpleText']?.toString());
        // No duration (live / upcoming) means the full-film check
        // cannot run, so the candidate is unusable.
        if (duration == null) continue;
        var channelId = '';
        final ownerRuns = renderer['ownerText']?['runs'];
        if (ownerRuns is List && ownerRuns.isNotEmpty) {
          final first = ownerRuns.first;
          if (first is Map<String, dynamic>) {
            channelId = first['navigationEndpoint']?['browseEndpoint']
                        ?['browseId']
                    ?.toString() ??
                '';
          }
        }
        if (channelId.isEmpty) {
          final bylineRuns = renderer['longBylineText']?['runs'];
          if (bylineRuns is List && bylineRuns.isNotEmpty) {
            final first = bylineRuns.first;
            if (first is Map<String, dynamic>) {
              channelId = first['navigationEndpoint']?['browseEndpoint']
                          ?['browseId']
                      ?.toString() ??
                  '';
            }
          }
        }
        final description = _runsText(renderer['descriptionSnippet']);
        out.add(_YouTubeCandidate(
          videoId: videoId,
          title: title,
          durationSeconds: duration,
          channelId: channelId,
          description: description,
        ));
      }
    }
    return out;
  }

  /// Scores and filters search candidates. Returns the passing
  /// candidates best-first, or an empty list when nothing passes.
  static List<_YouTubeCandidate> _rankCandidates({
    required List<_YouTubeCandidate> candidates,
    required String title,
    int? runtimeMinutes,
  }) {
    final wantedTokens = _tokens(title).toSet();
    if (wantedTokens.isEmpty) return const [];
    final wantedNormalized = _normalized(title);
    final runtimeSeconds =
        runtimeMinutes == null ? null : runtimeMinutes * 60;
    final scored = <(_YouTubeCandidate, int)>[];
    for (final candidate in candidates) {
      final candidateTokens = _tokens(candidate.title).toSet();
      // Every word of the film title must appear in the video title.
      if (!wantedTokens.every(candidateTokens.contains)) continue;
      final haystack = '${candidate.title} ${candidate.description}';
      if (_isBlocked(haystack)) continue;
      if (runtimeSeconds != null) {
        // Close to the TMDB runtime: a narrated story runs 2.5-4h
        // for a 2h film and is rejected here even when its title
        // says "full movie".
        final diff =
            (candidate.durationSeconds - runtimeSeconds).abs();
        if (diff > _runtimeTolerance.inSeconds) continue;
      } else {
        // Strict fallback: feature-length, and either an official
        // channel or a title that starts with the film title.
        if (candidate.durationSeconds < _minFeatureSeconds) continue;
        final isOfficial =
            _officialChannelIds.contains(candidate.channelId);
        final startsWithTitle =
            _normalized(candidate.title).startsWith(wantedNormalized);
        if (!isOfficial && !startsWithTitle) continue;
      }
      var rank = 0;
      if (_officialChannelIds.contains(candidate.channelId)) rank += 100;
      if (_normalized(candidate.title).startsWith(wantedNormalized)) {
        rank += 10;
      }
      if (runtimeSeconds != null) {
        // Closest to the TMDB runtime wins among passing candidates.
        rank -= (candidate.durationSeconds - runtimeSeconds).abs() ~/ 60;
      } else {
        // Closest to a typical feature length wins, so a 4h outlier
        // does not outrank a 2h film when the runtime is unknown.
        rank -= (candidate.durationSeconds - 7200).abs() ~/ 60;
      }
      scored.add((candidate, rank));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.map((entry) => entry.$1).toList(growable: false);
  }

  static Future<ProviderLoadResult> _resolveCandidate(
    _YouTubeCandidate candidate, {
    http.Client? client,
  }) async {
    final player = await _postJson(
      _playerUrl,
      {
        'context': {'client': _androidContext()},
        'videoId': candidate.videoId,
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      _androidUserAgent,
      client: client,
      timeout: _playerTimeout,
    );
    if (player == null) {
      return const ProviderLoadResult(
        errorMessage: 'Travancore: YouTube did not answer',
      );
    }
    final playability = player['playabilityStatus'];
    if (playability is! Map<String, dynamic> ||
        playability['status'] != 'OK') {
      return const ProviderLoadResult(
        errorMessage: 'Travancore: this title is not playable on YouTube',
      );
    }
    // Second blocklist gate on the video's full description: the
    // search snippet is short and a narrated story can hide its
    // wording there. Official (rights-holder) channels bypass this
    // gate entirely — a narrated-story video never comes from
    // Millennium / Movie World / TVNXT, and their own descriptions
    // routinely trip it (song lists contain "songs", synopses contain
    // "scenes"). Beta124: the on-device log showed the real Kireedam
    // upload dying here while unofficial narrated videos were the
    // only candidates left to try.
    final details = player['videoDetails'];
    final isOfficial = _officialChannelIds.contains(candidate.channelId);
    if (!isOfficial && details is Map<String, dynamic>) {
      final description = details['shortDescription']?.toString() ?? '';
      final phrase = description.isNotEmpty
          ? _matchedBlockedPhrase('${candidate.title} $description')
          : null;
      if (phrase != null) {
        debugPrint(
          'Travancore: gate-2 rejection videoId=${candidate.videoId} '
          'phrase=$phrase',
        );
        return const ProviderLoadResult(
          errorMessage: 'Travancore: this upload is a narrated story',
        );
      }
    }
    final formats = player['streamingData']?['formats'];
    if (formats is! List) {
      return const ProviderLoadResult(
        errorMessage: 'Travancore: no playable streams found',
      );
    }
    var bestUrl = '';
    var bestHeight = -1;
    var bestLabel = '';
    for (final format in formats) {
      if (format is! Map<String, dynamic>) continue;
      // Only direct URLs: a signatureCipher would need the player JS
      // to decipher, which this provider does not do.
      final url = format['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final mimeType = format['mimeType']?.toString() ?? '';
      if (!mimeType.startsWith('video/mp4')) continue;
      final height = (format['height'] as num?)?.toInt() ?? 0;
      if (height <= bestHeight) continue;
      bestUrl = url;
      bestHeight = height;
      bestLabel = format['qualityLabel']?.toString() ?? '${height}p';
    }
    if (bestUrl.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Travancore: no direct stream found for this title',
      );
    }
    final subtitles = <RegularSubtitleLinks>[];
    final captionTracks = player['captions']
        ?['playerCaptionsTracklistRenderer']?['captionTracks'];
    if (captionTracks is List) {
      for (final track in captionTracks) {
        if (track is! Map<String, dynamic>) continue;
        final baseUrl = track['baseUrl']?.toString() ?? '';
        if (baseUrl.isEmpty) continue;
        final trackName = _runsText(track['name']);
        final language = trackName.isNotEmpty
            ? trackName
            : (track['languageCode']?.toString() ?? 'Unknown');
        subtitles.add(RegularSubtitleLinks(
          url: '$baseUrl&fmt=vtt',
          language: language,
          headers: {'User-Agent': _androidUserAgent},
        ));
      }
    }
    return ProviderLoadResult(
      success: true,
      videoLinks: [
        RegularVideoLinks(
          url: bestUrl,
          quality: bestLabel.isNotEmpty ? bestLabel : 'YouTube',
          isM3U8: false,
          headers: {'User-Agent': _androidUserAgent},
        ),
      ],
      subtitleLinks: subtitles,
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
        errorMessage: 'Travancore: title is required for search',
      );
    }
    try {
      final queryParts = <String>[wantedTitle];
      if (releaseYear != null && releaseYear > 0) {
        queryParts.add(releaseYear.toString());
      }
      queryParts.add('full movie');
      final search = await _postJson(
        _searchUrl,
        {
          'context': {'client': _webContext()},
          'query': queryParts.join(' '),
        },
        _webUserAgent,
        client: client,
        timeout: _searchTimeout,
      );
      if (search == null) {
        return const ProviderLoadResult(
          errorMessage: 'Travancore: YouTube search did not answer',
        );
      }
      final candidates = _rankCandidates(
        candidates: _parseSearchResults(search),
        title: wantedTitle,
        runtimeMinutes: runtimeMinutes,
      );
      if (candidates.isEmpty) {
        return const ProviderLoadResult(
          errorMessage:
              'Travancore: no full-movie match found on YouTube',
        );
      }
      var lastError =
          'Travancore: no full-movie match found on YouTube';
      for (final candidate
          in candidates.take(_maxResolveAttempts)) {
        final result =
            await _resolveCandidate(candidate, client: client);
        if (result.success && result.videoLinks?.isNotEmpty == true) {
          return result;
        }
        lastError = result.errorMessage ?? lastError;
      }
      return ProviderLoadResult(errorMessage: lastError);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Travancore: $error');
    }
  }

  static Future<ProviderLoadResult> loadEpisode({
    required int tvId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
  }) async {
    // This lane carries films only; series episodes have no YouTube
    // source here. Fail fast so the provider race moves on.
    return const ProviderLoadResult(
      errorMessage: 'Travancore: TV episodes are not available on YouTube',
    );
  }
}

class _YouTubeCandidate {
  const _YouTubeCandidate({
    required this.videoId,
    required this.title,
    required this.durationSeconds,
    required this.channelId,
    required this.description,
  });

  final String videoId;
  final String title;
  final int durationSeconds;
  final String channelId;
  final String description;
}
