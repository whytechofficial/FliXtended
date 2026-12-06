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
///     The title gets the full list; the full description only the
///     strong narrated-story phrases (beta145) — a real movie
///     channel's description legitimately mentions songs and scenes.
/// If nothing passes every check, this provider reports not-found —
/// it never surfaces a narrated-story video as the movie.
///
/// Beta124: official channels bypass the resolve-time (full
/// description) blocklist gate — their own descriptions trip it
/// (song lists, synopses) — and the provider now tries up to 5
/// passing candidates instead of 2, so one narrated video on top no
/// longer decides the whole lookup.
///
/// Beta145: the beta144 log showed the 1080p Central Talkies
/// Ravanaprabhu upload dying at gate 2 on the word "songs" in its
/// description, and no manifest URL ever returned (dash=false
/// hls=false on every upload) — so the best-quality score now counts
/// the adaptive ladder too, and the first guard's drops are logged.
///
/// Languages: a film is often on YouTube in several language versions
/// (Malayalam original, Hindi / Tamil dubs, ...). loadMovie also
/// searches "<title> <language> full movie" for each language in
/// [languageNames], runs every hit through the same filters,
/// keeps the best upload per language, and returns one link per
/// language labelled "<Language> · <quality>" (e.g. "Malayalam · 360p").
/// The viewer chooses the language in the player's Sound menu (see
/// [languageOfSourceKey]) or in its quality menu. The best-ranked
/// upload comes first, so it is the default. If only one language is
/// found the labels are plain qualities ("360p", "720p").
///
/// Quality: every direct MP4 the clients offer is returned
/// (one per height), plus an "Adaptive" entry when YouTube gives out
/// a manifest — DASH preferred, HLS as fallback — so the quality menu
/// has real choices. The manifest is what carries the higher
/// qualities (720p/1080p/2160p): the ready-made MP4s top out at 360p,
/// sometimes 720p. And when several uploads of the same film exist in
/// one language, the provider plays the best-quality one: it tries the
/// top uploads, reads each manifest's real ladder (presence alone
/// proves nothing — a 360p upload has a manifest too), and picks the
/// tallest stream, stopping once it has 1080p or better.
abstract final class YouTube {
  // InnerTube search uses the public WEB key; the ANDROID player
  // client needs no key at all (youtube_explode_dart's androidSdkless
  // client). Sending the WEB key with a mobile clientName answers
  // HTTP 400 — the key is client-scoped.
  static const _searchUrl =
      'https://www.youtube.com/youtubei/v1/search?key=AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8&prettyPrint=false';
  static const _playerUrl =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  /// Language names the provider searches for and recognises in an
  /// upload's title. Each one gets its own "<title> <language> full
  /// movie" search. Add a name here to cover another language.
  static const languageNames = <String>[
    'Malayalam',
    'Hindi',
    'Tamil',
    'Telugu',
    'Kannada',
    'Bengali',
    'Marathi',
    'Gujarati',
    'Punjabi',
    'Odia',
    'Urdu',
    'Assamese',
    'Bhojpuri',
    'English',
  ];

  /// Label for an upload whose title names no language.
  static const originalLabel = 'Original';

  /// At most this many language versions are returned for one film.
  static const _maxLanguages = 8;

  /// Resolve attempts for each language beyond the first two groups
  /// (the first two keep [_maxResolveAttempts]). Beta142: raised from
  /// 2 — on Jio a language version can vanish for one run when its
  /// top uploads fail to resolve (slow player calls), so the group
  /// gets more chances before it is dropped.
  static const _maxOtherLanguageAttempts = 4;

  static final _languagePatterns = <String, RegExp>{
    for (final name in languageNames)
      name: RegExp('\\b${name.toLowerCase()}\\b', caseSensitive: false),
  };

  /// "English subtitles", "with Hindi sub", "subtitles in English":
  /// these name the subtitle language, not the audio language, so
  /// they are removed before language detection.
  static final _subtitleMention = RegExp(
    r'\b(?:with\s+)?(?:malayalam|hindi|tamil|telugu|kannada|bengali|marathi|'
    r'gujarati|punjabi|odia|urdu|assamese|bhojpuri|english)'
    r'\s+(?:subs?|subtitles?|cc|captions?)\b'
    r'|\b(?:subs?|subtitles?)\s+in\s+\w+\b',
    caseSensitive: false,
  );

  /// Languages named in [text], in the order they appear.
  static List<String> _languagesIn(String text) {
    final cleaned = text.replaceAll(_subtitleMention, ' ');
    final found = <(String, int)>[];
    for (final entry in _languagePatterns.entries) {
      final match = entry.value.firstMatch(cleaned);
      if (match != null) found.add((entry.key, match.start));
    }
    found.sort((a, b) => a.$2.compareTo(b.$2));
    return found.map((entry) => entry.$1).toList(growable: false);
  }

  /// The audio language of an upload: the first language named in its
  /// title; failing that, the language its description names when it
  /// names exactly one; otherwise [originalLabel].
  static String _detectLanguage(_YouTubeCandidate candidate) {
    final fromTitle = _languagesIn(candidate.title);
    if (fromTitle.isNotEmpty) return fromTitle.first;
    final fromDescription = _languagesIn(candidate.description);
    if (fromDescription.length == 1) return fromDescription.first;
    return originalLabel;
  }

  /// The language a link label belongs to ("Malayalam · 360p" gives
  /// "Malayalam"), or null when the label is not a language version.
  /// The player uses this to list the language versions in its Sound
  /// menu.
  static String? languageOfSourceKey(String key) {
    final separator = key.indexOf(' · ');
    if (separator < 0) return null;
    final prefix = key.substring(0, separator).trim();
    return languageNames.contains(prefix) || prefix == originalLabel
        ? prefix
        : null;
  }

  static const _searchTimeout = Duration(seconds: 15);
  static const _playerTimeout = Duration(seconds: 15);

  /// Player resolve attempts: the best passing candidate first, then
  /// the next ones if the first ones are unplayable or rejected at
  /// resolve time. Bounded so one slow YouTube lookup cannot stall
  /// title loads. Raised 2 -> 5 in beta124: the on-device log showed
  /// the real film was sometimes the 3rd+ candidate while the top 2
  /// were narrated videos, so stopping at 2 made playback a lottery.
  /// Raised 5 -> 8 in beta144: the 2160p Matinee Now HD upload of
  /// Vettam ranks below the 360p one (its duration is further from
  /// the TMDB runtime), so the cap has to reach it.
  static const _maxResolveAttempts = 8;

  /// A full film must be at least this long when the TMDB runtime is
  /// unknown (strict fallback mode).
  static const _minFeatureSeconds = 3600;

  /// How close a candidate's duration must be to the TMDB runtime.
  static const _runtimeTolerance = Duration(minutes: 30);

  static const _androidUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

  static const _iosUserAgent =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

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

  /// The narrated-story phrases that also count when they appear only
  /// in a video's full description (gate 2). The full list above is
  /// too wide for descriptions: a real movie channel's description
  /// legitimately mentions "songs", "scenes", "climax" or a "review",
  /// and beta144's on-device log showed the 1080p Central Talkies
  /// Ravanaprabhu upload dying at gate 2 on the word "songs". The
  /// title still gets the full list, so a video CALLED "... songs"
  /// or "... scenes" is still caught — only the description check is
  /// narrowed, to phrases that actually mean "someone telling the
  /// story".
  static const _descriptionBlockedPhrases = <String>[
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
    'narration',
    'narrated',
  ];

  static final _descriptionBlockedPatterns = _descriptionBlockedPhrases
      .map((phrase) => RegExp(
            '\\b${RegExp.escape(phrase)}\\b',
            caseSensitive: false,
          ))
      .toList(growable: false);

  /// The first strong narrated-story phrase matching [text], or null.
  static String? _matchedDescriptionBlockedPhrase(String text) {
    for (var i = 0; i < _descriptionBlockedPhrases.length; i++) {
      if (_descriptionBlockedPatterns[i].hasMatch(text)) {
        return _descriptionBlockedPhrases[i];
      }
    }
    return null;
  }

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

  static Map<String, dynamic> _iosContext() => {
        'clientName': 'IOS',
        'clientVersion': '20.10.4',
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'userAgent': _iosUserAgent,
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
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
      // Beta145: log the drop, so the on-device log shows whether a
      // 2160p upload died here (its snippet tripped the blocklist) or
      // never came back from search at all.
      final blockedPhrase = _matchedBlockedPhrase(haystack);
      if (blockedPhrase != null) {
        debugPrint(
          'Travancore: gate-1 rejection videoId=${candidate.videoId} '
          'phrase=$blockedPhrase',
        );
        continue;
      }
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

  /// Fetches an adaptive manifest and returns the tallest stream it
  /// lists, or 0 when the fetch or parse fails. The manifest is the
  /// only honest measure of an upload's top quality: a DASH manifest
  /// exists for a 360p-only upload too, so presence alone says nothing
  /// about the ladder. DASH manifests list `height="N"`, HLS masters
  /// list `RESOLUTION=WxH`.
  /// Tallest video-only stream in the clients' adaptive formats, or
  /// 0 when none list any. The manifest URL is not the only place the
  /// ladder lives — the adaptive formats carry it too — and this is
  /// what the beta144 log reports per upload.
  static int _maxAdaptiveHeight(List<Map<String, dynamic>?> players) {
    var max = 0;
    for (final player in players) {
      final adaptive = player?['streamingData']?['adaptiveFormats'];
      if (adaptive is! List) continue;
      for (final format in adaptive) {
        if (format is! Map<String, dynamic>) continue;
        final mimeType = format['mimeType']?.toString() ?? '';
        if (!mimeType.startsWith('video/')) continue;
        final height = (format['height'] as num?)?.toInt() ?? 0;
        if (height > max) max = height;
      }
    }
    return max;
  }

  static Future<int> _manifestMaxHeight(
    String url, {
    required bool isDash,
    http.Client? client,
  }) async {
    try {
      final response = await (client == null
              ? http.get(Uri.parse(url))
              : client.get(Uri.parse(url)))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return 0;
      final pattern = isDash
          ? RegExp(r'height="(\d+)"')
          : RegExp(r'RESOLUTION=\d+x(\d+)');
      var max = 0;
      for (final match in pattern.allMatches(response.body)) {
        final height = int.tryParse(match.group(1) ?? '') ?? 0;
        if (height > max) max = height;
      }
      return max;
    } catch (_) {
      return 0;
    }
  }

  /// Small tiebreak from the video title alone: a remastered upload
  /// usually says so. Only breaks ties — the manifest ladder and the
  /// muxed heights dominate the score.
  static int _titleQualityHint(String title) {
    final lower = title.toLowerCase();
    if (lower.contains('4k') || lower.contains('2160')) return 3;
    if (lower.contains('1080')) return 2;
    if (lower.contains('720') || lower.contains('remaster')) return 1;
    return 0;
  }

  static Future<({ProviderLoadResult result, int score})> _resolveCandidate(
    _YouTubeCandidate candidate, {
    http.Client? client,
  }) async {
    // The Android client gives the ready-to-play MP4 files. The iOS
    // client is asked in parallel for an adaptive (HLS) manifest, which
    // carries every quality; if it does not answer, only the MP4 files
    // are offered. Beta142: the WEB client is asked too — on-device,
    // the Vettam uploads gave neither mobile client a manifest at all,
    // so the quality stayed locked at 360p; the WEB response is the
    // third chance at a manifest, and it sometimes also lists a 720p
    // MP4 the mobile clients do not.
    final responses = await Future.wait([
      _postJson(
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
      ),
      _postJson(
        _playerUrl,
        {
          'context': {'client': _iosContext()},
          'videoId': candidate.videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        _iosUserAgent,
        client: client,
        timeout: _playerTimeout,
      ),
      _postJson(
        _playerUrl,
        {
          'context': {'client': _webContext()},
          'videoId': candidate.videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        _webUserAgent,
        client: client,
        timeout: _playerTimeout,
      ),
    ]);
    final player = responses[0];
    final iosPlayer = responses[1];
    final webPlayer = responses[2];
    if (player == null) {
      return (
        result: const ProviderLoadResult(
          errorMessage: 'Travancore: YouTube did not answer',
        ),
        score: -1,
      );
    }
    final playability = player['playabilityStatus'];
    if (playability is! Map<String, dynamic> ||
        playability['status'] != 'OK') {
      return (
        result: const ProviderLoadResult(
          errorMessage: 'Travancore: this title is not playable on YouTube',
        ),
        score: -1,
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
    // only candidates left to try. Beta145: the title gets the full
    // blocklist, but the description only the strong narrated-story
    // phrases — the beta144 log showed the 1080p Central Talkies
    // Ravanaprabhu upload dying here on the word "songs" in its
    // description, and a movie channel's description legitimately
    // mentions songs, scenes and climaxes.
    final details = player['videoDetails'];
    final isOfficial = _officialChannelIds.contains(candidate.channelId);
    if (!isOfficial && details is Map<String, dynamic>) {
      final description = details['shortDescription']?.toString() ?? '';
      final phrase = _matchedBlockedPhrase(candidate.title) ??
          (description.isNotEmpty
              ? _matchedDescriptionBlockedPhrase(description)
              : null);
      if (phrase != null) {
        debugPrint(
          'Travancore: gate-2 rejection videoId=${candidate.videoId} '
          'phrase=$phrase',
        );
        return (
          result: const ProviderLoadResult(
            errorMessage: 'Travancore: this upload is a narrated story',
          ),
          score: -1,
        );
      }
    }
    final formatLists = <List>[
      if (player['streamingData']?['formats'] is List)
        player['streamingData']!['formats'] as List,
      if (webPlayer?['streamingData']?['formats'] is List)
        webPlayer!['streamingData']!['formats'] as List,
    ];
    if (formatLists.isEmpty) {
      return (
        result: const ProviderLoadResult(
          errorMessage: 'Travancore: no playable streams found',
        ),
        score: -1,
      );
    }
    // Every direct MP4 the clients offer, one per height (usually
    // 360p, sometimes 720p), so the player's quality menu can switch
    // between them. Android wins a height both clients list.
    final byHeight = <int, ({String url, String label})>{};
    for (final formats in formatLists) {
      for (final format in formats) {
      if (format is! Map<String, dynamic>) continue;
      // Only direct URLs: a signatureCipher would need the player JS
      // to decipher, which this provider does not do.
      final url = format['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final mimeType = format['mimeType']?.toString() ?? '';
      if (!mimeType.startsWith('video/mp4')) continue;
      final height = (format['height'] as num?)?.toInt() ?? 0;
      if (byHeight.containsKey(height)) continue;
      final label = format['qualityLabel']?.toString() ?? '';
      byHeight[height] = (
        url: url,
        label: label.isNotEmpty
            ? label
            : (height > 0 ? '${height}p' : 'YouTube'),
      );
      }
    }
    if (byHeight.isEmpty) {
      return (
        result: const ProviderLoadResult(
          errorMessage: 'Travancore: no direct stream found for this title',
        ),
        score: -1,
      );
    }
    final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    final links = <RegularVideoLinks>[
      for (final height in heights)
        RegularVideoLinks(
          url: byHeight[height]!.url,
          quality: byHeight[height]!.label,
          isM3U8: false,
          headers: {'User-Agent': _androidUserAgent},
        ),
    ];
    // Last, so the plain MP4 stays the default: the adaptive manifest,
    // when YouTube hands one out, lets the player pick any quality.
    // The manifest is the only route to the higher qualities YouTube
    // shows (720p/1080p/2160p): the ready-made MP4s top out at 360p,
    // sometimes 720p, while everything above lives in the adaptive
    // streams. DASH is preferred — it carries the full ladder — with
    // HLS as the fallback, since the iOS client does not always hand
    // out an HLS manifest for a video.
    final dashUrl =
        player['streamingData']?['dashManifestUrl']?.toString() ??
            iosPlayer?['streamingData']?['dashManifestUrl']?.toString() ??
            webPlayer?['streamingData']?['dashManifestUrl']?.toString() ??
            '';
    final hlsUrl = iosPlayer?['streamingData']?['hlsManifestUrl']?.toString() ??
        player['streamingData']?['hlsManifestUrl']?.toString() ??
        webPlayer?['streamingData']?['hlsManifestUrl']?.toString() ??
        '';
    // The manifest's ladder, not its mere presence, is the upload's
    // real top quality — fetch it and read the tallest stream.
    var ladderHeight = 0;
    if (dashUrl.isNotEmpty) {
      links.add(RegularVideoLinks(
        url: dashUrl,
        quality: 'Adaptive',
        isM3U8: false,
        isDash: true,
        headers: {'User-Agent': _androidUserAgent},
      ));
      ladderHeight = await _manifestMaxHeight(
        dashUrl,
        isDash: true,
        client: client,
      );
    } else if (hlsUrl.isNotEmpty) {
      links.add(RegularVideoLinks(
        url: hlsUrl,
        quality: 'Adaptive',
        isM3U8: true,
        headers: {'User-Agent': _iosUserAgent},
      ));
      ladderHeight = await _manifestMaxHeight(
        hlsUrl,
        isDash: false,
        client: client,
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
    // Beta144 diagnostics: what each client actually handed us for
    // this upload — the log is the only way to see why an upload with
    // a 2160p menu (Matinee Now HD) still resolves at 360p.
    final adaptiveMax = _maxAdaptiveHeight([player, iosPlayer, webPlayer]);
    debugPrint(
      'Travancore: resolve ${candidate.videoId} '
      'dash=${dashUrl.isNotEmpty} hls=${hlsUrl.isNotEmpty} '
      'muxedMax=${heights.isEmpty ? 0 : heights.first} '
      'adaptiveMax=$adaptiveMax '
      'ladder=$ladderHeight',
    );
    // Best-quality score: the tallest stream anywhere in the upload
    // dominates — the adaptive ladder counts too, because no manifest
    // URL is ever returned (beta144 log: dash=false hls=false on
    // every upload) and the adaptive formats are where 1080p lives.
    // Until the player can play the adaptive streams (beta146's
    // built manifest), the score picks the best SOURCE; the muxed
    // file still decides what actually plays.
    final maxHeight = [
      heights.first,
      ladderHeight,
      adaptiveMax,
    ].reduce((a, b) => a > b ? a : b);
    final score = maxHeight * 10 +
        (dashUrl.isNotEmpty ? 2 : hlsUrl.isNotEmpty ? 1 : 0) +
        _titleQualityHint(candidate.title);
    return (
      result: ProviderLoadResult(
        success: true,
        videoLinks: links,
        subtitleLinks: subtitles,
      ),
      score: score,
    );
  }

  /// Tries [candidates] in order and returns the best-quality playable
  /// result, or the last error when none resolve. A remastered 1080p
  /// upload beats the first-ranked 360p one: the old behaviour played
  /// whichever upload resolved first, so Vettam played the 360p Sree
  /// Movies copy while the 2160p Matinee Now copy sat behind it.
  /// Stops early once an upload with a 1080p-or-better top stream is
  /// found — good enough on a phone screen, and chasing 4K would cost
  /// more player calls than it is worth.
  static Future<ProviderLoadResult> _resolveBestPlayable(
    Iterable<_YouTubeCandidate> candidates, {
    http.Client? client,
  }) async {
    var lastError = 'Travancore: no full-movie match found on YouTube';
    ProviderLoadResult? best;
    var bestScore = -1;
    String? bestVideoId;
    for (final candidate in candidates) {
      final resolved = await _resolveCandidate(candidate, client: client);
      final result = resolved.result;
      if (result.success && result.videoLinks?.isNotEmpty == true) {
        debugPrint(
          'Travancore: try ${candidate.videoId} score=${resolved.score}',
        );
        if (resolved.score > bestScore) {
          best = result;
          bestScore = resolved.score;
          bestVideoId = candidate.videoId;
        }
        if (bestScore ~/ 10 >= 1080) {
          debugPrint(
            'Travancore: chose $bestVideoId score=$bestScore',
          );
          return best!;
        }
      } else {
        debugPrint(
          'Travancore: try ${candidate.videoId} failed: '
          '${result.errorMessage}',
        );
        lastError = result.errorMessage ?? lastError;
      }
    }
    if (best != null) {
      debugPrint('Travancore: chose $bestVideoId score=$bestScore');
      return best;
    }
    return ProviderLoadResult(errorMessage: lastError);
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
      // The plain query first, then one query per language. They run
      // in parallel; a failed search simply contributes nothing.
      final queries = <String>[
        queryParts.join(' '),
        for (final language in languageNames)
          '$wantedTitle $language full movie',
      ];
      final responses = await Future.wait(
        queries.map(
          (query) => _postJson(
            _searchUrl,
            {
              'context': {'client': _webContext()},
              'query': query,
            },
            _webUserAgent,
            client: client,
            timeout: _searchTimeout,
          ),
        ),
      );
      if (responses.every((response) => response == null)) {
        return const ProviderLoadResult(
          errorMessage: 'Travancore: YouTube search did not answer',
        );
      }
      final seenVideoIds = <String>{};
      final merged = <_YouTubeCandidate>[];
      for (final response in responses) {
        if (response == null) continue;
        for (final candidate in _parseSearchResults(response)) {
          if (seenVideoIds.add(candidate.videoId)) merged.add(candidate);
        }
      }
      final ranked = _rankCandidates(
        candidates: merged,
        title: wantedTitle,
        runtimeMinutes: runtimeMinutes,
      );
      if (ranked.isEmpty) {
        return const ProviderLoadResult(
          errorMessage:
              'Travancore: no full-movie match found on YouTube',
        );
      }

      // Group the passing uploads by language, best-ranked first. The
      // first group is the language of the best overall upload.
      final groups = <String, List<_YouTubeCandidate>>{};
      for (final candidate in ranked) {
        groups
            .putIfAbsent(_detectLanguage(candidate), () => [])
            .add(candidate);
      }
      final entries = groups.entries.take(_maxLanguages).toList();
      final primaryLanguage = entries.first.key;
      // Beta144 diagnostics: which uploads the app even considers,
      // in rank order — if the 2160p copy is missing here, no
      // resolver change can ever pick it.
      debugPrint(
        'Travancore: ${entries.length} languages, primary $primaryLanguage '
        'candidates: ${entries.first.value.take(8).map((c) => '${c.videoId}(${c.durationSeconds}s)').join(', ')}',
      );

      // Beta145: the deeper cap goes to the first TWO groups, not just
      // the first. The first group is the language of the best-ranked
      // upload, and a dubbed upload from an official channel can
      // outrank the film's own language (Vettam: a Hindi dub ranked
      // first, leaving Malayalam — the film's language — at 4 tries).
      // The film's own language is usually the second group in that
      // case, so both get the deeper cap.
      final deepCapLanguages = entries.take(2).map((e) => e.key).toSet();
      final results = await Future.wait([
        for (final entry in entries)
          _resolveBestPlayable(
            entry.value.take(
              deepCapLanguages.contains(entry.key)
                  ? _maxResolveAttempts
                  : _maxOtherLanguageAttempts,
            ),
            client: client,
          ),
      ]);

      var lastError = 'Travancore: no full-movie match found on YouTube';
      final playable = <(String, ProviderLoadResult)>[];
      for (var i = 0; i < entries.length; i++) {
        final result = results[i];
        if (result.success && result.videoLinks?.isNotEmpty == true) {
          playable.add((entries[i].key, result));
        } else {
          // A language version dropping out of the menu (beta141:
          // Tamil vanished for one run) leaves no trace otherwise.
          debugPrint(
            'Travancore: dropped language ${entries[i].key}: '
            '${result.errorMessage ?? lastError}',
          );
          lastError = result.errorMessage ?? lastError;
        }
      }
      if (playable.isEmpty) return ProviderLoadResult(errorMessage: lastError);
      // One language: identical to the pre-language behaviour.
      if (playable.length == 1) return playable.first.$2;

      final links = <RegularVideoLinks>[];
      for (final (language, result) in playable) {
        for (final link in result.videoLinks!) {
          final quality = (link.quality ?? '').trim();
          link.quality = quality.isEmpty
              ? language
              : '$language \u00b7 $quality';
          links.add(link);
        }
      }
      debugPrint(
        'Travancore: ${playable.length} language versions: '
        '${playable.map((entry) => entry.$1).join(', ')}',
      );
      return ProviderLoadResult(
        success: true,
        videoLinks: links,
        // Subtitles come from the best-ranked upload only, so they
        // always match one of the listed videos.
        subtitleLinks: playable.first.$2.subtitleLinks,
      );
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
