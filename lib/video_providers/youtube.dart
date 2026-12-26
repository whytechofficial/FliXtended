import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/decoder_capabilities.dart';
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
  static const _reelUrl =
      'https://www.youtube.com/youtubei/v1/reel/reel_item_watch?prettyPrint=false';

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

  static const _priorityDubLanguages = <String>{
    'Malayalam',
    'Hindi',
    'Tamil',
    'Telugu',
    'Kannada',
    'English',
  };

  static const _isoLanguageNames = <String, String>{
    'ml': 'Malayalam',
    'mal': 'Malayalam',
    'ta': 'Tamil',
    'tam': 'Tamil',
    'hi': 'Hindi',
    'hin': 'Hindi',
    'te': 'Telugu',
    'tel': 'Telugu',
    'kn': 'Kannada',
    'kan': 'Kannada',
    'bn': 'Bengali',
    'ben': 'Bengali',
    'mr': 'Marathi',
    'mar': 'Marathi',
    'gu': 'Gujarati',
    'guj': 'Gujarati',
    'pa': 'Punjabi',
    'pan': 'Punjabi',
    'or': 'Odia',
    'ori': 'Odia',
    'ur': 'Urdu',
    'urd': 'Urdu',
    'as': 'Assamese',
    'asm': 'Assamese',
    'bho': 'Bhojpuri',
    'en': 'English',
    'eng': 'English',
    'ko': 'Korean',
    'kor': 'Korean',
    'ja': 'Japanese',
    'jpn': 'Japanese',
    'es': 'Spanish',
    'spa': 'Spanish',
    'fr': 'French',
    'fre': 'French',
    'fra': 'French',
    'de': 'German',
    'deu': 'German',
    'ger': 'German',
    'it': 'Italian',
    'ita': 'Italian',
    'pt': 'Portuguese',
    'por': 'Portuguese',
    'ru': 'Russian',
    'rus': 'Russian',
    'ar': 'Arabic',
    'ara': 'Arabic',
    'tr': 'Turkish',
    'tur': 'Turkish',
    'zh': 'Chinese',
    'zho': 'Chinese',
    'chi': 'Chinese',
    'th': 'Thai',
    'tha': 'Thai',
    'id': 'Indonesian',
    'ind': 'Indonesian',
  };

  /// Maps a TMDB ISO 639-1/639-2 language code or language name (e.g.
  /// `'ml'` or `'Malayalam'`) to its canonical display name, or null when
  /// blank.
  static String? normalizeLanguageName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    final mapped = _isoLanguageNames[lower];
    if (mapped != null) return mapped;
    for (final name in languageNames) {
      if (name.toLowerCase() == lower) return name;
    }
    if (RegExp(r'^[a-zA-Z]+$').hasMatch(trimmed) && trimmed.length > 2) {
      return '${trimmed[0].toUpperCase()}${trimmed.substring(1).toLowerCase()}';
    }
    return null;
  }

  static String? _languageIsoCode(String languageName) {
    for (final entry in _isoLanguageNames.entries) {
      if (entry.key.length == 2 && entry.value == languageName) {
        return entry.key;
      }
    }
    return null;
  }

  /// Label for an upload whose title names no language when TMDB
  /// original language is unknown.
  static const originalLabel = 'Original';

  /// At most this many language versions are returned for one film.
  static const _maxLanguages = 15;

  /// Resolve attempts for each language beyond the primary/core groups.
  static const _maxOtherLanguageAttempts = 6;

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

  static final _explicitDubPattern = RegExp(
    r'\b(?:malayalam|hindi|tamil|telugu|kannada|bengali|marathi|'
    r'gujarati|punjabi|odia|urdu|assamese|bhojpuri|english)'
    r'\s+dub(?:bed)?\b'
    r'|\bdub(?:bed)?\s+in\s+(?:malayalam|hindi|tamil|telugu|kannada|'
    r'bengali|marathi|gujarati|punjabi|odia|urdu|assamese|bhojpuri|english)\b',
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

  /// The audio language of an upload: an explicit "<Language> dubbed"
  /// tag wins first, then the first language named in its title, then a
  /// matching/single language in its description, otherwise the TMDB
  /// [originalLanguage] (never `'Original'` when known).
  static String _detectLanguage(
    _YouTubeCandidate candidate, {
    String? originalLanguage,
  }) {
    final cleanedTitle = candidate.title.replaceAll(_subtitleMention, ' ');
    final dubMatch = _explicitDubPattern.firstMatch(cleanedTitle);
    if (dubMatch != null) {
      final dubLangs = _languagesIn(dubMatch.group(0)!);
      if (dubLangs.isNotEmpty) return dubLangs.first;
    }
    final fromTitle = _languagesIn(candidate.title);
    if (fromTitle.isNotEmpty) return fromTitle.first;
    final fromDescription = _languagesIn(candidate.description);
    if (fromDescription.length == 1) return fromDescription.first;
    if (originalLanguage != null &&
        fromDescription.contains(originalLanguage)) {
      return originalLanguage;
    }
    return originalLanguage ?? originalLabel;
  }

  /// The language a link label belongs to ("Malayalam · 360p" gives
  /// "Malayalam"), or null when the label is not a language version.
  /// The player uses this to list the language versions in its Audio
  /// menu.
  static String? languageOfSourceKey(String key) {
    final separator = key.indexOf(' · ');
    if (separator < 0) return null;
    final prefix = key.substring(0, separator).trim();
    if (prefix.isEmpty) return null;
    if (prefix == originalLabel ||
        languageNames.contains(prefix) ||
        _isoLanguageNames.values.contains(prefix)) {
      return prefix;
    }
    final lower = prefix.toLowerCase();
    for (final v in _isoLanguageNames.values) {
      if (v.toLowerCase() == lower) return v;
    }
    for (final v in languageNames) {
      if (v.toLowerCase() == lower) return v;
    }
    return null;
  }

  /// Strips any leading "<Language> · " prefix from a source key so the
  /// player's Quality sheet shows only clean resolution labels.
  static String stripLanguageFromSourceKey(String key) {
    if (languageOfSourceKey(key) == null) return key;
    final separator = key.indexOf(' · ');
    final stripped = key.substring(separator + 3).trim();
    return stripped.isEmpty ? key : stripped;
  }

  static const _searchTimeout = Duration(seconds: 15);
  static const _playerTimeout = Duration(seconds: 10);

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
  /// unknown or non-positive (50 minutes strict floor).
  static const _minFeatureSeconds = 3000;

  /// Minimum runtime tolerance (+/- 4 minutes).
  static const _minRuntimeToleranceSeconds = 240;

  /// Tight runtime tolerance: +/- 4 minutes, or +/- 4.5% of the TMDB
  /// runtime to allow standard 25fps PAL TV/DVD speed-up (~4% shorter)
  /// without ever admitting shortened cuts, 20-minute clips, or songs.
  /// Maximum runtime shortfall (25 minutes) allowed specifically for an
  /// explicitly tagged dub in a different language (Indian TV/YouTube dubs
  /// routinely trim 1–3 songs from a 2.5h original film).
  static const _maxDubTrimSeconds = 1500;

  static int _runtimeToleranceSeconds(int targetSeconds) =>
      math.max(_minRuntimeToleranceSeconds, (targetSeconds * 0.045).round());

  static bool _isExplicitDifferentLanguageDub(
    _YouTubeCandidate candidate, {
    required String? originalLanguage,
  }) {
    if (originalLanguage == null) return false;
    final cleanedTitle = candidate.title.replaceAll(_subtitleMention, ' ');
    if (!_explicitDubPattern.hasMatch(cleanedTitle)) return false;
    final detected = _detectLanguage(
      candidate,
      originalLanguage: originalLanguage,
    );
    return detected != originalLanguage && detected != originalLabel;
  }

  static bool _hasExplicitShortFilmRuntime(int? runtimeMinutes) =>
      runtimeMinutes != null && runtimeMinutes > 0 && runtimeMinutes < 50;

  static final _yearPattern = RegExp(
    r'(?<!\d)(19[2-9]\d|20[0-2]\d)(?!\d|[pk]\b)',
    caseSensitive: false,
  );

  static Set<int> _extractYears(String text) => {
        for (final match in _yearPattern.allMatches(text))
          if (int.tryParse(match.group(1) ?? '') case final year?) year,
      };

  static final _suppressedYearRules = <({String label, RegExp pattern})>[
    (
      label: 'remaster',
      pattern: RegExp(
        r'\b(?:remaster(?:ed)?|restored|re-?release|4k\s+remaster|hd\s+remaster|digital\s+version)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'copyright',
      pattern: RegExp(
        r'(?:©|\(c\)|\bcopyright\b|\ball\s+rights\s+reserved\b)',
        caseSensitive: false,
      ),
    ),
    (
      label: 'upload_ott',
      pattern: RegExp(
        r'\b(?:uploaded|premiered|ott|streaming\s+on|digital\s+release|youtube\s+release|published)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'award',
      pattern: RegExp(
        r'\b(?:award|oscar|national\s+award|filmfare|winner)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'plot',
      pattern: RegExp(
        r'\b(?:set\s+in|takes\s+place\s+in|in\s+the\s+year|story\s+of|based\s+on)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'remake',
      pattern: RegExp(
        r'\b(?:remake\s+of|adapted\s+from|inspired\s+by)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'filmography',
      pattern: RegExp(
        r'\b(?:filmography|previous\s+movies|other\s+movies|also\s+starred)\b',
        caseSensitive: false,
      ),
    ),
  ];

  static final _parenYearPattern = RegExp(
    r'[\(\[\{]\s*((?:19[2-9]\d|20[0-2]\d))\s*[\)\]\}]',
    caseSensitive: false,
  );
  static final _trailingFullMovieYearPattern = RegExp(
    r'\bfull\s+movie\b.{0,28}?(?<!#)\b((?:19[2-9]\d|20[0-2]\d))\b',
    caseSensitive: false,
  );
  static final _labelledYearPattern = RegExp(
    r'(?:original\s+release\s+year|release\s+year|released\s+on|released|release\s+date|year)\s*[:\-–]?\s*(?:\d{1,2}[\/\-\.]\d{1,2}[\/\-\.])?((?:19[2-9]\d|20[0-2]\d))\b',
    caseSensitive: false,
  );
  static final _proseYearPattern = RegExp(
    r'(?:\b(?:is\s+a|was\s+a)\s+((?:19[2-9]\d|20[0-2]\d))\s+(?:indian|malayalam|tamil|telugu|kannada|hindi|bengali|marathi|english|korean|japanese)\b|\b((?:19[2-9]\d|20[0-2]\d))\s+(?:indian|malayalam|tamil|telugu|kannada|hindi|english)\b.{0,24}?\b(?:film|movie)\b)',
    caseSensitive: false,
  );
  static final _hashtagYearPattern = RegExp(
    r'#((?:19[2-9]\d|20[0-2]\d))\b',
    caseSensitive: false,
  );

  static String _stripNumericTitlePhrase(String text, String? wantedTitle) {
    final t = wantedTitle?.trim() ?? '';
    if (t.isEmpty || !_yearPattern.hasMatch(t)) return text;
    var out = text;
    final prefixRe = RegExp(
      '^\\s*${RegExp.escape(t)}(?=\\s|\\(|\\[|\\||\\-|–|:|\$)',
      caseSensitive: false,
    );
    out = out.replaceFirst(prefixRe, ' ');
    final wordRe = RegExp(
      '\\b${RegExp.escape(t)}\\b',
      caseSensitive: false,
    );
    out = out.replaceAll(wordRe, ' ');
    return out;
  }

  static String? _suppressedClassAt(String text, int start, int end) {
    final winStart = math.max(0, start - 40);
    final winEnd = math.min(text.length, end + 28);
    final window = text.substring(winStart, winEnd);
    for (final rule in _suppressedYearRules) {
      if (rule.pattern.hasMatch(window)) return rule.label;
    }
    return null;
  }

  /// Extracts TMDB-blind year claims and suppressed classes from [title] + [description].
  @visibleForTesting
  static ({
    List<({int year, String source, String strength})> claims,
    Set<String> suppressed,
  }) classifyYearEvidence({
    required String title,
    required String description,
    String? wantedTitle,
  }) {
    final cleanTitle = _stripNumericTitlePhrase(title, wantedTitle);
    final cleanDesc = _stripNumericTitlePhrase(description, wantedTitle);
    final claims = <({int year, String source, String strength})>[];
    final suppressed = <String>{};
    final strongRangesTitle = <(int, int)>[];

    void addMatches(
      String text,
      RegExp pattern,
      String source,
      String strength, {
      List<(int, int)>? recordRanges,
    }) {
      for (final m in pattern.allMatches(text)) {
        final yearStr = (m.groupCount >= 1 ? m.group(1) : null) ??
            (m.groupCount >= 2 ? m.group(2) : null);
        final y = int.tryParse(yearStr ?? '');
        if (y == null) continue;
        final sup = _suppressedClassAt(text, m.start, m.end);
        if (sup != null) {
          suppressed.add(sup);
          continue;
        }
        recordRanges?.add((m.start, m.end));
        claims.add((year: y, source: source, strength: strength));
      }
    }

    addMatches(cleanTitle, _parenYearPattern, 'title_paren', 'strong',
        recordRanges: strongRangesTitle);
    addMatches(cleanTitle, _trailingFullMovieYearPattern, 'title_trailing',
        'strong',
        recordRanges: strongRangesTitle);
    addMatches(cleanTitle, _labelledYearPattern, 'title_label', 'strong',
        recordRanges: strongRangesTitle);

    addMatches(cleanDesc, _labelledYearPattern, 'desc_label', 'strong');
    addMatches(cleanDesc, _proseYearPattern, 'desc_prose', 'strong');

    addMatches(cleanTitle, _hashtagYearPattern, 'title_hashtag', 'weak');
    addMatches(cleanDesc, _hashtagYearPattern, 'desc_hashtag', 'weak');

    for (final m in _yearPattern.allMatches(cleanTitle)) {
      final y = int.tryParse(m.group(1) ?? '');
      if (y == null) continue;
      final alreadyStrong = strongRangesTitle
          .any((r) => m.start >= r.$1 && m.end <= r.$2);
      if (alreadyStrong) continue;
      final sup = _suppressedClassAt(cleanTitle, m.start, m.end);
      if (sup != null) {
        suppressed.add(sup);
        continue;
      }
      claims.add((year: y, source: 'title_bare', strength: 'weak'));
    }

    // Record suppressed classes for bare description years without adding claims.
    for (final m in _yearPattern.allMatches(cleanDesc)) {
      final sup = _suppressedClassAt(cleanDesc, m.start, m.end);
      if (sup != null) suppressed.add(sup);
    }

    return (claims: claims, suppressed: suppressed);
  }

  /// Evaluates extracted year claims against [releaseYear] into a ranked tier:
  /// `5: exactStrong > 4: exactWeak > 3: nearOne > 2: unknown > 1: nearTwo > 0: conflictVeto`.
  @visibleForTesting
  static ({
    int tierRank,
    String tierName,
    bool veto,
    String winningClaim,
    Set<String> suppressed,
  }) evaluateYearVerdict({
    required String title,
    required String description,
    String? wantedTitle,
    int? releaseYear,
  }) {
    final evidence = classifyYearEvidence(
      title: title,
      description: description,
      wantedTitle: wantedTitle,
    );
    if (releaseYear == null || releaseYear <= 0 || evidence.claims.isEmpty) {
      return (
        tierRank: 2,
        tierName: 'unknown',
        veto: false,
        winningClaim: 'none',
        suppressed: evidence.suppressed,
      );
    }

    final strong =
        evidence.claims.where((c) => c.strength == 'strong').toList();
    if (strong.isNotEmpty) {
      final strongYears = strong.map((c) => c.year).toSet();
      final hasExact = strong.any((c) => c.year == releaseYear);
      final hasHardConflict =
          strong.any((c) => (c.year - releaseYear).abs() >= 3);
      if (strongYears.length > 1) {
        if (!hasExact && hasHardConflict) {
          final worst = strong.firstWhere(
              (c) => (c.year - releaseYear).abs() >= 3);
          return (
            tierRank: 0,
            tierName: 'conflictVeto',
            veto: true,
            winningClaim: '${worst.year}(${worst.source})',
            suppressed: evidence.suppressed,
          );
        }
        // Conflicting strong claims: demote below unknown (tier 1) and diag it.
        return (
          tierRank: 1,
          tierName: 'conflictDemoted',
          veto: false,
          winningClaim:
              'conflicting-strong-claims:${strongYears.join('/')}',
          suppressed: evidence.suppressed,
        );
      }
      final best = strong.first;
      final diff = (best.year - releaseYear).abs();
      if (diff == 0) {
        return (
          tierRank: 5,
          tierName: 'exactStrong',
          veto: false,
          winningClaim: '${best.year}(${best.source})',
          suppressed: evidence.suppressed,
        );
      }
      if (diff == 1) {
        return (
          tierRank: 3,
          tierName: 'nearOne',
          veto: false,
          winningClaim: '${best.year}(${best.source})',
          suppressed: evidence.suppressed,
        );
      }
      if (diff == 2) {
        return (
          tierRank: 1,
          tierName: 'nearTwo',
          veto: false,
          winningClaim: '${best.year}(${best.source})',
          suppressed: evidence.suppressed,
        );
      }
      return (
        tierRank: 0,
        tierName: 'conflictVeto',
        veto: true,
        winningClaim: '${best.year}(${best.source})',
        suppressed: evidence.suppressed,
      );
    }

    // Weak claims only: never veto; weak mismatch maps to unknown.
    final weak = evidence.claims;
    for (final c in weak) {
      if (c.year == releaseYear) {
        return (
          tierRank: 4,
          tierName: 'exactWeak',
          veto: false,
          winningClaim: '${c.year}(${c.source})',
          suppressed: evidence.suppressed,
        );
      }
    }
    for (final c in weak) {
      if ((c.year - releaseYear).abs() == 1) {
        return (
          tierRank: 3,
          tierName: 'nearOne',
          veto: false,
          winningClaim: '${c.year}(${c.source})',
          suppressed: evidence.suppressed,
        );
      }
    }
    return (
      tierRank: 2,
      tierName: 'unknown',
      veto: false,
      winningClaim: 'weak-mismatch(${weak.first.year})',
      suppressed: evidence.suppressed,
    );
  }

  static const _androidClientVersion = '21.26.364';
  static const _androidUserAgent =
      'com.google.android.youtube/21.26.364 (Linux; U; Android 11) gzip';

  static const _androidReelClientVersion = '21.03.36';
  static const _androidReelUserAgent =
      'com.google.android.youtube/21.03.36 (Linux; U; Android 11) gzip';

  static const _visionOsClientVersion = '1.02';
  static const _visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const _webUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  /// Memory-only anonymous session visitorData obtained from player responses.
  /// Never logged or persisted to disk.
  static String? _sessionVisitorData;

  @visibleForTesting
  static void resetSessionVisitorDataForTesting() {
    _sessionVisitorData = null;
  }

  static const _maxStoredManifests = 512;
  static const _maxProxySessions = 64;
  static const _proactiveDashRefreshAge = Duration(seconds: 35);
  static const _awaitDashRefreshAge = Duration(seconds: 48);
  static const _proactiveMuxedRefreshAge = Duration(seconds: 38);
  static const _minRefreshInterval = Duration(seconds: 25);

  static HttpServer? _mpdServer;
  static Future<HttpServer>? _mpdServerStarting;
  static HttpClient? _proxyHttpClient;
  static int _mpdManifestSequence = 0;
  static int _proxySessionSequence = 0;
  static final Map<String, String> _mpdManifests = <String, String>{};
  static final Map<String, _YouTubeStreamSession> _proxySessions =
      <String, _YouTubeStreamSession>{};
  static final Map<String, String> _urlToProxyPath = <String, String>{};
  static final Map<String, ({String videoId, String? audioLanguage})>
      _urlToVideoInfo = <String, ({String videoId, String? audioLanguage})>{};
  static final Map<
      String,
      ({String codecs, String mimeType, int height, bool isAvc1})>
      _urlToCodecInfo = <String,
          ({String codecs, String mimeType, int height, bool isAvc1})>{};

  /// Consistent honest download error message shown by both entry points.
  static const downloadUnavailableMessage =
      'Download unavailable: no downloadable stream for this title.';

  static HttpClient _ensureProxyHttpClient() {
    final existing = _proxyHttpClient;
    if (existing != null) return existing;
    final client = HttpClient()
      ..idleTimeout = const Duration(seconds: 30)
      ..connectionTimeout = const Duration(seconds: 15)
      ..autoUncompress = false;
    _proxyHttpClient = client;
    return client;
  }

  static Future<HttpServer> _ensureMpdServer() async {
    final existing = _mpdServer;
    if (existing != null) return existing;
    final inFlight = _mpdServerStarting;
    if (inFlight != null) return inFlight;

    final starting = HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((
      server,
    ) {
      _mpdServer = server;
      _mpdServerStarting = null;
      server.listen((request) async {
        try {
          if (request.method != 'GET' && request.method != 'HEAD') {
            request.response.statusCode = HttpStatus.methodNotAllowed;
            await request.response.close();
            return;
          }
          final segments = request.uri.pathSegments;
          if (segments.length == 2 && segments[0] == 'mpd') {
            await _handleMpdManifestRequest(request, segments[1]);
            return;
          }
          if (segments.length == 3 && segments[0] == 'seg') {
            await _handleDashSegmentRequest(request, segments[1], segments[2]);
            return;
          }
          if (segments.length == 3 && segments[0] == 'muxed') {
            await _handleMuxedRequest(request, segments[1], segments[2]);
            return;
          }
          if (segments.length >= 3 && segments[0] == 'hls') {
            await _handleHlsRequest(request, segments);
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } catch (_) {
          try {
            await request.response.close();
          } catch (_) {}
        }
      });
      return server;
    }, onError: (Object error, StackTrace stackTrace) {
      _mpdServerStarting = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
    _mpdServerStarting = starting;
    return starting;
  }

  static Future<void> _handleMpdManifestRequest(
    HttpRequest request,
    String rawName,
  ) async {
    final key = rawName.endsWith('.mpd')
        ? rawName.substring(0, rawName.length - 4)
        : rawName;
    final xml = _mpdManifests[key];
    if (xml == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType =
        ContentType('application', 'dash+xml', charset: 'utf-8');
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (request.method == 'GET') {
      request.response.write(xml);
    }
    await request.response.close();
  }

  static _YouTubeStreamSession? _touchSession(String sessionId) {
    final session = _proxySessions.remove(sessionId);
    if (session == null) return null;
    _proxySessions[sessionId] = session;
    return session;
  }

  static void _storeSession(_YouTubeStreamSession session) {
    _proxySessions[session.sessionId] = session;
    while (_proxySessions.length > _maxProxySessions) {
      final oldestKey = _proxySessions.keys.first;
      final removed = _proxySessions.remove(oldestKey);
      if (removed != null) {
        for (final originalUrl in removed.registeredOriginalUrls) {
          _urlToProxyPath.remove(originalUrl);
          _urlToVideoInfo.remove(originalUrl);
          _urlToCodecInfo.remove(originalUrl);
        }
      }
    }
  }

  static void _rememberVideoUrl(
    String url,
    String videoId,
    String? audioLanguage, {
    String? codecs,
    String? mimeType,
    int? height,
    bool? isAvc1,
  }) {
    _urlToVideoInfo[url] = (videoId: videoId, audioLanguage: audioLanguage);
    while (_urlToVideoInfo.length > _maxStoredManifests) {
      _urlToVideoInfo.remove(_urlToVideoInfo.keys.first);
    }
    if (codecs != null || mimeType != null) {
      _urlToCodecInfo[url] = (
        codecs: codecs ?? '',
        mimeType: mimeType ?? '',
        height: height ?? 0,
        isAvc1: isAvc1 ?? false,
      );
      while (_urlToCodecInfo.length > _maxStoredManifests) {
        _urlToCodecInfo.remove(_urlToCodecInfo.keys.first);
      }
    }
  }

  /// Codec metadata remembered for a resolved Travancore [url], if known.
  static ({String codecs, String mimeType, int height, bool isAvc1})?
      codecInfoForUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    final direct = _urlToCodecInfo[url];
    if (direct != null) return direct;
    // Reverse-map local proxy URL back to its original URL if needed.
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host == '127.0.0.1') {
      for (final entry in _urlToProxyPath.entries) {
        if (uri.path == entry.value) {
          return _urlToCodecInfo[entry.key];
        }
      }
    }
    return null;
  }

  /// Translates a resolved Travancore playback [url] to its local auto-refreshing
  /// proxy URL when running on-device with the local proxy server active.
  ///
  /// External Player / Cast / Downloads continue using the original URLs.
  static String proxiedPlaybackUrl(String url) {
    final server = _mpdServer;
    if (server == null) return url;
    final proxyPath = _urlToProxyPath[url];
    if (proxyPath == null) return url;
    return 'http://127.0.0.1:${server.port}$proxyPath';
  }

  /// Returns whether [url] points at a local synthesized DASH MPD manifest.
  static bool isLocalDashManifestUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.host == '127.0.0.1' &&
        uri.path.toLowerCase().endsWith('.mpd');
  }

  /// Returns whether [url] / [videoFormat] represents a Travancore adaptive
  /// stream (DASH MPD or HLS playlist) rather than a progressive muxed MP4.
  static bool isAdaptiveStreamUrl(String? url, {Object? videoFormat}) {
    final fmt = videoFormat?.toString().toLowerCase() ?? '';
    if (fmt.contains('dash') || fmt.contains('hls')) return true;
    if (url == null || url.isEmpty) return false;
    if (isLocalDashManifestUrl(url)) return true;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.mpd');
  }

  /// Picks the default muxed progressive MP4 source (itag 22 / 720p preferred,
  /// then itag 18 / 360p, else tallest <=720p) from [sources], returning null
  /// if no muxed source exists.
  static MapEntry<String, String>? preferredMuxedSource(
    Map<String, String> sources, {
    Map<String, Object?>? videoFormats,
  }) {
    MapEntry<String, String>? best;
    var bestRank = -1;
    for (final entry in sources.entries) {
      if (isAdaptiveStreamUrl(
        entry.value,
        videoFormat: videoFormats?[entry.key],
      )) {
        continue;
      }
      final hMatch = RegExp(r'(\d{3,4})\s*p\b', caseSensitive: false)
          .firstMatch(entry.key);
      final height = int.tryParse(hMatch?.group(1) ?? '') ?? 0;
      final rank = height == 720
          ? 2000000
          : height == 360
              ? 1500000
              : (height > 0 && height <= 720 ? 1000000 + height : height);
      if (best == null || rank > bestRank) {
        best = entry;
        bestRank = rank;
      }
    }
    return best;
  }

  /// Picks the safest default playback source for Travancore, respecting
  /// device decoder [capabilities]:
  /// 1. Existing muxed progressive MP4 default (keeps Moto fast-start unchanged).
  /// 2. Highest H.264/AVC adaptive stream at or below 1080p.
  /// 3. Highest adaptive stream explicitly supported by [capabilities].
  /// 4. Lowest available resolution as last-resort safe start.
  static MapEntry<String, String>? preferredDefaultSource(
    Map<String, String> sources, {
    Map<String, Object?>? videoFormats,
    DecoderCapabilities? capabilities,
  }) {
    if (sources.isEmpty) return null;
    final muxed = preferredMuxedSource(sources, videoFormats: videoFormats);
    if (muxed != null) return muxed;

    final caps = capabilities ?? DecoderCapabilities.conservative;
    final nonAlias = [
      for (final entry in sources.entries)
        if (!const {'auto', 'automatic', 'adaptive'}
            .contains(entry.key.trim().toLowerCase()))
          entry,
    ];
    final pool = nonAlias.isNotEmpty ? nonAlias : sources.entries.toList();

    int heightOf(MapEntry<String, String> entry) {
      final info = codecInfoForUrl(entry.value);
      if (info != null && info.height > 0) return info.height;
      final hMatch = RegExp(r'(\d{3,4})\s*p\b', caseSensitive: false)
          .firstMatch(entry.key);
      return int.tryParse(hMatch?.group(1) ?? '') ?? 0;
    }

    // 1. Prefer H.264/AVC <= 1080p.
    MapEntry<String, String>? bestAvc;
    var bestAvcHeight = -1;
    final avcCap = math.min(caps.maxAvcHeight > 0 ? caps.maxAvcHeight : 1080, 1080);
    for (final entry in pool) {
      final info = codecInfoForUrl(entry.value);
      final h = heightOf(entry);
      final isAvc = info?.isAvc1 ?? false;
      if (isAvc && h > 0 && h <= avcCap && h > bestAvcHeight) {
        bestAvc = entry;
        bestAvcHeight = h;
      }
    }
    if (bestAvc != null) return bestAvc;

    // 2. Otherwise pick the highest resolution the device reports supporting.
    MapEntry<String, String>? bestSupported;
    var bestSupportedHeight = -1;
    for (final entry in pool) {
      final info = codecInfoForUrl(entry.value);
      final h = heightOf(entry);
      final supported = info != null
          ? caps.supportsAutoStart(
              codecs: info.codecs,
              mimeType: info.mimeType,
              height: h,
            )
          : (h > 0 && h <= 1080);
      if (supported && h > bestSupportedHeight) {
        bestSupported = entry;
        bestSupportedHeight = h;
      }
    }
    if (bestSupported != null) return bestSupported;

    // 3. Last resort: pick the lowest available resolution (never 4K first).
    MapEntry<String, String>? lowest;
    var lowestHeight = 1 << 30;
    for (final entry in pool) {
      final h = heightOf(entry);
      final comparable = h > 0 ? h : 1 << 29;
      if (lowest == null || comparable < lowestHeight) {
        lowest = entry;
        lowestHeight = comparable;
      }
    }
    return lowest;
  }

  /// Returns the next strictly lower quality entry below [currentKey] (down to
  /// 360p), or null if no lower fallback exists.
  static MapEntry<String, String>? nextLowerQualitySource(
    Map<String, String> sources, {
    required String? currentKey,
    int minHeight = 360,
  }) {
    int parseHeight(String key, String url) {
      final hMatch =
          RegExp(r'(\d{3,4})\s*p\b', caseSensitive: false).firstMatch(key);
      if (hMatch != null) return int.tryParse(hMatch.group(1) ?? '') ?? 0;
      return codecInfoForUrl(url)?.height ?? 0;
    }

    final currentUrl = currentKey != null ? sources[currentKey] ?? '' : '';
    final currentHeight =
        currentKey != null ? parseHeight(currentKey, currentUrl) : 0;
    if (currentHeight > 0 && currentHeight <= minHeight) return null;

    MapEntry<String, String>? next;
    var nextHeight = -1;
    for (final entry in sources.entries) {
      if (entry.key == currentKey) continue;
      if (const {'auto', 'automatic', 'adaptive'}
          .contains(entry.key.trim().toLowerCase())) {
        continue;
      }
      final h = parseHeight(entry.key, entry.value);
      if (h < minHeight) continue;
      if (currentHeight > 0 && h >= currentHeight) continue;
      if (next == null || h > nextHeight) {
        next = entry;
        nextHeight = h;
      }
    }
    return next;
  }

  /// Returns true when [error] looks like an Android MediaCodec / decoder
  /// capability failure that a lower quality step can recover from.
  static bool isDecoderCapabilityError(String error) {
    final lower = error.toLowerCase();
    return lower.contains('no_exceeds_capabilities') ||
        lower.contains('mediacodecvideorenderer') ||
        lower.contains('decoderinitializationexception') ||
        lower.contains('exceeds_capabilities') ||
        lower.contains('decoder init') ||
        lower.contains('error_code_decoder_init_failed') ||
        lower.contains('error_code_decoding_format_exceeds_capabilities');
  }

  /// Returns download resolution maps for Travancore including progressive
  /// MP4s and adaptive DASH/HLS streams. Only drops blank URLs (and redundant
  /// generic `adaptive`/`auto` aliases when explicit heights exist).
  static ({
    Map<String, String> sources,
    Map<String, T?> videoFormats,
    Map<String, Map<String, String>> videoHeaders,
    Map<String, String> videoSizeTokens,
  }) downloadableSources<T>({
    required Map<String, String> sources,
    required Map<String, T?>? videoFormats,
    required Map<String, Map<String, String>> videoHeaders,
    required Map<String, String> videoSizeTokens,
  }) {
    final validKeys = <String>[
      for (final entry in sources.entries)
        if (entry.value.trim().isNotEmpty) entry.key,
    ];
    if (validKeys.isEmpty) {
      return (
        sources: <String, String>{},
        videoFormats: <String, T?>{},
        videoHeaders: <String, Map<String, String>>{},
        videoSizeTokens: <String, String>{},
      );
    }
    final explicitHeightKeys = [
      for (final k in validKeys)
        if (!const {'auto', 'automatic', 'adaptive'}
            .contains(k.trim().toLowerCase()))
          k,
    ];
    final chosenKeys =
        explicitHeightKeys.isNotEmpty ? explicitHeightKeys : validKeys;
    return (
      sources: {for (final k in chosenKeys) k: sources[k]!},
      videoFormats: {
        for (final k in chosenKeys)
          if (videoFormats != null && videoFormats.containsKey(k))
            k: videoFormats[k],
      },
      videoHeaders: {
        for (final k in chosenKeys)
          if (videoHeaders.containsKey(k)) k: videoHeaders[k]!,
      },
      videoSizeTokens: {
        for (final k in chosenKeys)
          if (videoSizeTokens.containsKey(k)) k: videoSizeTokens[k]!,
      },
    );
  }

  /// Returns whether [url] points at Travancore's local auto-refreshing proxy
  /// or MPD server.
  static bool isLocalProxyUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.host == '127.0.0.1' &&
        (uri.path.startsWith('/mpd/') ||
            uri.path.startsWith('/muxed/') ||
            uri.path.startsWith('/hls/') ||
            uri.path.startsWith('/seg/'));
  }

  static Future<HttpClientResponse> _openUpstream(
    String url, {
    required String method,
    required String userAgent,
    String? rangeHeader,
  }) async {
    final client = _ensureProxyHttpClient();
    final upstreamReq = await client.openUrl(method, Uri.parse(url));
    upstreamReq.headers.set(HttpHeaders.userAgentHeader, userAgent);
    if (rangeHeader != null && rangeHeader.isNotEmpty) {
      upstreamReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
    }
    return upstreamReq.close().timeout(const Duration(seconds: 20));
  }

  static void _copyUpstreamHeaders(
    HttpClientResponse upstream,
    HttpResponse downstream,
  ) {
    downstream.statusCode = upstream.statusCode;
    final contentType = upstream.headers.contentType;
    if (contentType != null) {
      downstream.headers.contentType = contentType;
    }
    final contentRange = upstream.headers.value(HttpHeaders.contentRangeHeader);
    if (contentRange != null) {
      downstream.headers.set(HttpHeaders.contentRangeHeader, contentRange);
    }
    final acceptRanges = upstream.headers.value(HttpHeaders.acceptRangesHeader);
    downstream.headers.set(
      HttpHeaders.acceptRangesHeader,
      acceptRanges ?? 'bytes',
    );
    if (upstream.contentLength >= 0) {
      downstream.headers.contentLength = upstream.contentLength;
    }
    downstream.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  }

  static Future<void> _pipeResponseBody(
    HttpClientResponse upstream,
    HttpResponse downstream,
  ) async {
    var buffered = 0;
    await for (final chunk in upstream) {
      downstream.add(chunk);
      buffered += chunk.length;
      if (buffered >= 256 * 1024) {
        await downstream.flush();
        buffered = 0;
      }
    }
    if (buffered > 0) {
      await downstream.flush();
    }
  }

  static Future<void> _handleDashSegmentRequest(
    HttpRequest request,
    String sessionId,
    String trackId,
  ) async {
    final session = _touchSession(sessionId);
    final track = session?.dashTracks[trackId];
    if (session == null || track == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final age = DateTime.now().difference(session.lastRefreshedAt);
    if (age >= _awaitDashRefreshAge) {
      await _refreshSession(session);
    } else if (age >= _proactiveDashRefreshAge) {
      unawaited(_refreshSession(session));
    }

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    var currentTrack = session.dashTracks[trackId] ?? track;
    var upstream = await _openUpstream(
      currentTrack.url,
      method: request.method,
      userAgent: currentTrack.userAgent,
      rangeHeader: rangeHeader,
    );
    if (upstream.statusCode == HttpStatus.forbidden ||
        upstream.statusCode == HttpStatus.gone ||
        upstream.statusCode == HttpStatus.unauthorized) {
      await upstream.drain<void>();
      final refreshed = await _refreshSession(session, force: true);
      if (refreshed) {
        currentTrack = session.dashTracks[trackId] ?? currentTrack;
        upstream = await _openUpstream(
          currentTrack.url,
          method: request.method,
          userAgent: currentTrack.userAgent,
          rangeHeader: rangeHeader,
        );
      }
    }

    _copyUpstreamHeaders(upstream, request.response);
    if (request.method == 'GET') {
      await _pipeResponseBody(upstream, request.response);
    } else {
      await upstream.drain<void>();
    }
    await request.response.close();
  }

  static ({int start, int? end}) _parseRangeHeader(String? header) {
    if (header == null || header.isEmpty) return (start: 0, end: null);
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(header);
    if (match == null) return (start: 0, end: null);
    final start = int.tryParse(match.group(1) ?? '') ?? 0;
    final rawEnd = match.group(2) ?? '';
    final end = rawEnd.isEmpty ? null : int.tryParse(rawEnd);
    return (start: start, end: end);
  }

  static ({int start, int end, int total})? _parseContentRange(String? header) {
    if (header == null || header.isEmpty) return null;
    final match = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(header);
    if (match == null) return null;
    final start = int.tryParse(match.group(1) ?? '');
    final end = int.tryParse(match.group(2) ?? '');
    final total = int.tryParse(match.group(3) ?? '');
    if (start == null || end == null) return null;
    return (start: start, end: end, total: total ?? (end + 1));
  }

  static Future<void> _handleMuxedRequest(
    HttpRequest request,
    String sessionId,
    String rawKey,
  ) async {
    final session = _touchSession(sessionId);
    final muxKey = rawKey.endsWith('.mp4')
        ? rawKey.substring(0, rawKey.length - 4)
        : rawKey;
    final stream = session?.muxedStreams[muxKey];
    if (session == null || stream == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final age = DateTime.now().difference(session.lastRefreshedAt);
    if (age >= _awaitDashRefreshAge) {
      await _refreshSession(session);
    }

    final incomingRange = request.headers.value(HttpHeaders.rangeHeader);
    final parsedRange = _parseRangeHeader(incomingRange);
    var currentStream = session.muxedStreams[muxKey] ?? stream;
    var upstream = await _openUpstream(
      currentStream.url,
      method: request.method,
      userAgent: currentStream.userAgent,
      rangeHeader: incomingRange,
    );
    if (upstream.statusCode == HttpStatus.forbidden ||
        upstream.statusCode == HttpStatus.gone ||
        upstream.statusCode == HttpStatus.unauthorized) {
      await upstream.drain<void>();
      final refreshed = await _refreshSession(session, force: true);
      if (refreshed) {
        currentStream = session.muxedStreams[muxKey] ?? currentStream;
        upstream = await _openUpstream(
          currentStream.url,
          method: request.method,
          userAgent: currentStream.userAgent,
          rangeHeader: incomingRange,
        );
      }
    }

    _copyUpstreamHeaders(upstream, request.response);
    if (request.method == 'HEAD') {
      await upstream.drain<void>();
      await request.response.close();
      return;
    }

    if (upstream.statusCode != HttpStatus.ok &&
        upstream.statusCode != HttpStatus.partialContent) {
      await _pipeResponseBody(upstream, request.response);
      await request.response.close();
      return;
    }

    final parsedContentRange = _parseContentRange(
      upstream.headers.value(HttpHeaders.contentRangeHeader),
    );
    var currentOffset = parsedContentRange?.start ?? parsedRange.start;
    final expectedEnd = parsedRange.end ??
        parsedContentRange?.end ??
        (upstream.contentLength > 0
            ? currentOffset + upstream.contentLength - 1
            : null);

    var upstreamOpenedAt = DateTime.now();
    var iterator = StreamIterator<List<int>>(upstream);
    var buffered = 0;
    var reconnects = 0;
    const maxReconnects = 8;

    try {
      while (true) {
        bool hasNext;
        try {
          hasNext = await iterator.moveNext();
        } catch (_) {
          hasNext = false;
        }
        if (hasNext) {
          final chunk = iterator.current;
          request.response.add(chunk);
          currentOffset += chunk.length;
          buffered += chunk.length;
          if (buffered >= 256 * 1024 || currentOffset - parsedRange.start <= 65536) {
            await request.response.flush();
            buffered = 0;
          }

          if (expectedEnd != null &&
              currentOffset <= expectedEnd &&
              DateTime.now().difference(upstreamOpenedAt) >=
                  _proactiveMuxedRefreshAge) {
            final refreshed = await _refreshSession(session, force: true);
            if (refreshed) {
              final nextStream = session.muxedStreams[muxKey] ?? currentStream;
              final nextRange =
                  'bytes=$currentOffset-${parsedRange.end ?? ''}';
              try {
                final nextUpstream = await _openUpstream(
                  nextStream.url,
                  method: 'GET',
                  userAgent: nextStream.userAgent,
                  rangeHeader: nextRange,
                );
                final nextCr = _parseContentRange(
                  nextUpstream.headers.value(HttpHeaders.contentRangeHeader),
                );
                final rangeMatches = (nextUpstream.statusCode ==
                            HttpStatus.partialContent &&
                        nextCr?.start == currentOffset) ||
                    (nextUpstream.statusCode == HttpStatus.ok &&
                        currentOffset == 0);
                if (rangeMatches) {
                  await iterator.cancel();
                  currentStream = nextStream;
                  iterator = StreamIterator<List<int>>(nextUpstream);
                  upstreamOpenedAt = DateTime.now();
                } else {
                  await nextUpstream.drain<void>();
                }
              } catch (_) {}
            }
          }
          continue;
        }

        // Upstream ended: if more bytes were promised in Content-Length /
        // Content-Range, refresh the session and seamlessly continue from
        // currentOffset so ExoPlayer never hits a premature EOF or 403 wall.
        if (expectedEnd != null &&
            currentOffset <= expectedEnd &&
            reconnects < maxReconnects) {
          reconnects++;
          await iterator.cancel();
          await _refreshSession(session, force: true);
          currentStream = session.muxedStreams[muxKey] ?? currentStream;
          final nextRange = 'bytes=$currentOffset-${parsedRange.end ?? ''}';
          try {
            final nextUpstream = await _openUpstream(
              currentStream.url,
              method: 'GET',
              userAgent: currentStream.userAgent,
              rangeHeader: nextRange,
            );
            final nextCr = _parseContentRange(
              nextUpstream.headers.value(HttpHeaders.contentRangeHeader),
            );
            final rangeMatches = (nextUpstream.statusCode ==
                        HttpStatus.partialContent &&
                    nextCr?.start == currentOffset) ||
                (nextUpstream.statusCode == HttpStatus.ok &&
                    currentOffset == 0);
            if (rangeMatches) {
              iterator = StreamIterator<List<int>>(nextUpstream);
              upstreamOpenedAt = DateTime.now();
              continue;
            }
            await nextUpstream.drain<void>();
          } catch (_) {}
        }
        break;
      }
      if (buffered > 0) {
        await request.response.flush();
      }
      await request.response.close();
    } finally {
      await iterator.cancel();
    }
  }

  static Future<void> _handleHlsRequest(
    HttpRequest request,
    List<String> segments,
  ) async {
    final sessionId = segments[1];
    final session = _touchSession(sessionId);
    if (session == null || session.hlsUrl.isEmpty) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final port = _mpdServer?.port;
    if (port == null) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }

    final age = DateTime.now().difference(session.lastRefreshedAt);
    if (age >= _awaitDashRefreshAge) {
      await _refreshSession(session);
    } else if (age >= _proactiveDashRefreshAge) {
      unawaited(_refreshSession(session));
    }

    if (segments.length == 3 && segments[2] == 'master.m3u8') {
      final body = await _fetchAndRewriteHlsMaster(session, port);
      if (body == null) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType =
          ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (request.method == 'GET') {
        request.response.write(body);
      }
      await request.response.close();
      return;
    }

    if (segments.length == 4 && segments[2] == 'height') {
      final rawHeight = segments[3];
      final heightToken = rawHeight.endsWith('.m3u8')
          ? rawHeight.substring(0, rawHeight.length - 5)
          : rawHeight;
      final onlyHeight = int.tryParse(heightToken);
      if (onlyHeight == null || onlyHeight <= 0) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final body = await _fetchAndRewriteHlsMaster(
        session,
        port,
        onlyHeight: onlyHeight,
      );
      if (body == null) {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType =
          ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (request.method == 'GET') {
        request.response.write(body);
      }
      await request.response.close();
      return;
    }

    if (segments.length == 4 && segments[2] == 'v') {
      final rawVariant = segments[3];
      final variantKey = rawVariant.endsWith('.m3u8')
          ? rawVariant.substring(0, rawVariant.length - 5)
          : rawVariant;
      final body = await _fetchAndRewriteHlsVariant(session, variantKey, port);
      if (body == null) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType =
          ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (request.method == 'GET') {
        request.response.write(body);
      }
      await request.response.close();
      return;
    }

    if (segments.length == 5 && segments[2] == 'seg') {
      final variantKey = segments[3];
      final segKey = segments[4];
      var segUrl = session.hlsSegmentUrls[segKey];
      if (segUrl == null) {
        await _fetchAndRewriteHlsVariant(session, variantKey, port);
        segUrl = session.hlsSegmentUrls[segKey];
      }
      if (segUrl == null) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      var upstream = await _openUpstream(
        segUrl,
        method: request.method,
        userAgent: session.hlsUserAgent,
        rangeHeader: rangeHeader,
      );
      if (upstream.statusCode == HttpStatus.forbidden ||
          upstream.statusCode == HttpStatus.gone ||
          upstream.statusCode == HttpStatus.unauthorized) {
        await upstream.drain<void>();
        final refreshed = await _refreshSession(session, force: true);
        if (refreshed) {
          await _fetchAndRewriteHlsMaster(session, port);
          await _fetchAndRewriteHlsVariant(session, variantKey, port);
          segUrl = session.hlsSegmentUrls[segKey] ?? segUrl;
          upstream = await _openUpstream(
            segUrl,
            method: request.method,
            userAgent: session.hlsUserAgent,
            rangeHeader: rangeHeader,
          );
        }
      }
      _copyUpstreamHeaders(upstream, request.response);
      if (request.method == 'GET') {
        await _pipeResponseBody(upstream, request.response);
      } else {
        await upstream.drain<void>();
      }
      await request.response.close();
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  static Future<String?> _readUpstreamText(
    String url, {
    required String userAgent,
  }) async {
    final upstream = await _openUpstream(url, method: 'GET', userAgent: userAgent);
    if (upstream.statusCode != HttpStatus.ok) {
      await upstream.drain<void>();
      return null;
    }
    return utf8.decodeStream(upstream);
  }

  static String _hlsVariantKey(String url, int index) {
    final itagMatch = RegExp(r'/itag/(\d+)/').firstMatch(url);
    if (itagMatch != null) return 'itag_${itagMatch.group(1)}';
    return 'v_$index';
  }

  static String _hlsSegmentKey(String variantKey, String url, int index) {
    final sqMatch = RegExp(r'/sq/(\d+)/').firstMatch(url);
    if (sqMatch != null) return '${variantKey}_sq_${sqMatch.group(1)}';
    return '${variantKey}_s_$index';
  }

  static Future<String?> _fetchAndRewriteHlsMaster(
    _YouTubeStreamSession session,
    int port, {
    int? onlyHeight,
  }) async {
    var text = await _readUpstreamText(
      session.hlsUrl,
      userAgent: session.hlsUserAgent,
    );
    if (text == null) {
      if (!await _refreshSession(session, force: true)) return null;
      text = await _readUpstreamText(
        session.hlsUrl,
        userAgent: session.hlsUserAgent,
      );
      if (text == null) return null;
    }

    final baseUri = Uri.parse(session.hlsUrl);
    final out = StringBuffer();
    var variantIndex = 0;
    var mediaIndex = 0;
    String? pendingStreamInf;
    int? pendingStreamHeight;
    for (final rawLine in const LineSplitter().convert(text)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        out.writeln();
        continue;
      }
      if (line.startsWith('#EXT-X-MEDIA:')) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) {
          final resolved = baseUri.resolve(uriMatch.group(1)!).toString();
          final vKey = 'media_${mediaIndex++}';
          session.hlsVariantUrls[vKey] = resolved;
          final rewritten =
              'http://127.0.0.1:$port/hls/${session.sessionId}/v/$vKey.m3u8';
          out.writeln(line.replaceRange(
            uriMatch.start,
            uriMatch.end,
            'URI="$rewritten"',
          ));
          continue;
        }
      }
      if (onlyHeight != null && line.startsWith('#EXT-X-STREAM-INF:')) {
        pendingStreamInf = rawLine;
        final resMatch = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line);
        pendingStreamHeight = int.tryParse(resMatch?.group(1) ?? '');
        continue;
      }
      if (line.startsWith('#')) {
        out.writeln(rawLine);
        continue;
      }
      final resolved = baseUri.resolve(line).toString();
      final vKey = _hlsVariantKey(resolved, variantIndex++);
      if (onlyHeight != null && pendingStreamInf != null) {
        final keep = pendingStreamHeight == onlyHeight;
        final headerLine = pendingStreamInf;
        pendingStreamInf = null;
        pendingStreamHeight = null;
        if (!keep) continue;
        out.writeln(headerLine);
      }
      session.hlsVariantUrls[vKey] = resolved;
      out.writeln(
        'http://127.0.0.1:$port/hls/${session.sessionId}/v/$vKey.m3u8',
      );
    }
    return out.toString();
  }

  static Future<String?> _fetchAndRewriteHlsVariant(
    _YouTubeStreamSession session,
    String variantKey,
    int port,
  ) async {
    var variantUrl = session.hlsVariantUrls[variantKey];
    if (variantUrl == null) {
      await _fetchAndRewriteHlsMaster(session, port);
      variantUrl = session.hlsVariantUrls[variantKey];
      if (variantUrl == null) return null;
    }
    var text = await _readUpstreamText(
      variantUrl,
      userAgent: session.hlsUserAgent,
    );
    if (text == null) {
      if (!await _refreshSession(session, force: true)) return null;
      await _fetchAndRewriteHlsMaster(session, port);
      variantUrl = session.hlsVariantUrls[variantKey];
      if (variantUrl == null) return null;
      text = await _readUpstreamText(
        variantUrl,
        userAgent: session.hlsUserAgent,
      );
      if (text == null) return null;
    }

    final baseUri = Uri.parse(variantUrl);
    final out = StringBuffer();
    var segIndex = 0;
    for (final rawLine in const LineSplitter().convert(text)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        out.writeln();
        continue;
      }
      if (line.startsWith('#EXT-X-MAP:')) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) {
          final resolved = baseUri.resolve(uriMatch.group(1)!).toString();
          final segKey = '${variantKey}_map';
          session.hlsSegmentUrls[segKey] = resolved;
          final rewritten =
              'http://127.0.0.1:$port/hls/${session.sessionId}/seg/$variantKey/$segKey';
          out.writeln(line.replaceRange(
            uriMatch.start,
            uriMatch.end,
            'URI="$rewritten"',
          ));
          continue;
        }
      }
      if (line.startsWith('#')) {
        out.writeln(rawLine);
        continue;
      }
      final resolved = baseUri.resolve(line).toString();
      final segKey = _hlsSegmentKey(variantKey, resolved, segIndex++);
      session.hlsSegmentUrls[segKey] = resolved;
      out.writeln(
        'http://127.0.0.1:$port/hls/${session.sessionId}/seg/$variantKey/$segKey',
      );
    }
    return out.toString();
  }

  static Future<String> _registerMpdManifest(
    String videoId,
    String mpdXml,
  ) async {
    final server = await _ensureMpdServer();
    final safeId = videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final key = '${safeId}_${++_mpdManifestSequence}';
    _mpdManifests[key] = mpdXml;
    while (_mpdManifests.length > _maxStoredManifests) {
      _mpdManifests.remove(_mpdManifests.keys.first);
    }
    return 'http://127.0.0.1:${server.port}/mpd/$key.mpd';
  }

  /// Closes the local DASH MPD / stream proxy HTTP server and clears stored
  /// manifests and sessions.
  static Future<void> disposeMpdServer() async {
    _mpdManifests.clear();
    _proxySessions.clear();
    _urlToProxyPath.clear();
    _urlToVideoInfo.clear();
    _proxyHttpClient?.close(force: true);
    _proxyHttpClient = null;
    final starting = _mpdServerStarting;
    _mpdServerStarting = null;
    var server = _mpdServer;
    _mpdServer = null;
    if (server == null && starting != null) {
      try {
        server = await starting;
      } catch (_) {}
    }
    await server?.close(force: true);
  }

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
    'song',
    'songs',
    'jukebox',
    'lyrical',
    'lyrics',
    'whatsapp status',
    'status video',
    'video clip',
    'movie clip',
    'clips',
    'promo',
    'scenes',
    'comedy scene',
    'comedy scenes',
    'deleted scene',
    'deleted scenes',
    'climax',
  ];

  static final _blockedPatterns = _blockedPhrases
      .map((phrase) => RegExp(
            '\\b${RegExp.escape(phrase)}\\b',
            caseSensitive: false,
          ))
      .toList(growable: false);

  /// The narrated-story / clip phrases that also count when they appear only
  /// in a video's full description (gate 2). The full list above is
  /// too wide for descriptions: a real movie channel's description
  /// legitimately mentions "songs", "scenes", "climax" or a "review",
  /// and beta144's on-device log showed the 1080p Central Talkies
  /// Ravanaprabhu upload dying at gate 2 on the word "songs". The
  /// title still gets the full list, so a video CALLED "... songs"
  /// or "... scenes" is still caught — only the description check is
  /// narrowed, to phrases that actually mean "someone telling the
  /// story" or non-movie promos/jukeboxes/status clips.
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
    'jukebox',
    'lyrical',
    'whatsapp status',
    'status video',
  ];

  static final _descriptionBlockedPatterns = _descriptionBlockedPhrases
      .map((phrase) => RegExp(
            '\\b${RegExp.escape(phrase)}\\b',
            caseSensitive: false,
          ))
      .toList(growable: false);

  /// The first strong narrated-story phrase matching [text], or null.
  static String? _matchedDescriptionBlockedPhrase(
    String text, {
    String? ignoreTitle,
  }) {
    for (var i = 0; i < _descriptionBlockedPhrases.length; i++) {
      final pattern = _descriptionBlockedPatterns[i];
      if (ignoreTitle != null && pattern.hasMatch(ignoreTitle)) continue;
      if (pattern.hasMatch(text)) {
        return _descriptionBlockedPhrases[i];
      }
    }
    return null;
  }

  /// The first blocked phrase matching [text], or null. Used by the
  /// resolve-time gate so a rejection can log which phrase killed
  /// which upload (beta124: the on-device log only ever said
  /// "narrated story", never which video or phrase).
  static String? _matchedBlockedPhrase(
    String text, {
    String? ignoreTitle,
  }) {
    for (var i = 0; i < _blockedPhrases.length; i++) {
      final pattern = _blockedPatterns[i];
      if (ignoreTitle != null && pattern.hasMatch(ignoreTitle)) continue;
      if (pattern.hasMatch(text)) return _blockedPhrases[i];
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

  /// Test hook so unit tests can exercise the production proxy path
  /// (`client == null`) against a local mock InnerTube client without network.
  @visibleForTesting
  static http.Client? testHttpClient;

  static Future<Map<String, dynamic>?> _postJson(
    String url,
    Map<String, dynamic> body,
    String userAgent, {
    http.Client? client,
    required Duration timeout,
  }) async {
    final effectiveClient = client ?? testHttpClient;
    try {
      final response = await (effectiveClient == null
              ? http.post(
                  Uri.parse(url),
                  headers: {
                    'Content-Type': 'application/json',
                    'User-Agent': userAgent,
                  },
                  body: jsonEncode(body),
                )
              : effectiveClient.post(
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

  static Map<String, String> _playerHeaders({
    required String clientNameId,
    required String clientVersion,
    required String userAgent,
    String? visitorData,
  }) =>
      {
        'Content-Type': 'application/json',
        'X-YouTube-Client-Name': clientNameId,
        'X-YouTube-Client-Version': clientVersion,
        'User-Agent': userAgent,
        'Origin': 'https://www.youtube.com',
        'Accept-Language': 'en-US,en;q=0.5',
        if (visitorData != null && visitorData.isNotEmpty)
          'X-Goog-Visitor-Id': visitorData,
      };

  static Future<({String httpStatus, Map<String, dynamic>? json})>
      _postPlayerJson(
    String url,
    Map<String, dynamic> body,
    Map<String, String> headers, {
    http.Client? client,
    required Duration timeout,
  }) async {
    final effectiveClient = client ?? testHttpClient;
    try {
      final response = await (effectiveClient == null
              ? http.post(
                  Uri.parse(url),
                  headers: headers,
                  body: jsonEncode(body),
                )
              : effectiveClient.post(
                  Uri.parse(url),
                  headers: headers,
                  body: jsonEncode(body),
                ))
          .timeout(timeout);
      final statusStr = '${response.statusCode}';
      if (response.statusCode != 200) {
        return (httpStatus: statusStr, json: null);
      }
      final obj = jsonDecode(response.body);
      return (
        httpStatus: statusStr,
        json: obj is Map<String, dynamic> ? obj : null,
      );
    } on TimeoutException {
      return (httpStatus: 'timeout', json: null);
    } catch (_) {
      return (httpStatus: 'error', json: null);
    }
  }

  static void _captureSessionVisitorData(Map<String, dynamic>? response) {
    final extracted =
        response?['responseContext']?['visitorData']?.toString().trim() ?? '';
    if (extracted.isNotEmpty &&
        (_sessionVisitorData == null || _sessionVisitorData!.isEmpty)) {
      _sessionVisitorData = extracted;
    }
  }

  static Map<String, dynamic> _androidContext({String? visitorData}) => {
        'clientName': 'ANDROID',
        'clientVersion': _androidClientVersion,
        'androidSdkVersion': 30,
        'userAgent': _androidUserAgent,
        'osName': 'Android',
        'osVersion': '11',
        'hl': 'en',
        if (visitorData != null && visitorData.isNotEmpty)
          'visitorData': visitorData,
      };

  static Map<String, dynamic> _androidReelContext({String? visitorData}) => {
        'clientName': 'ANDROID',
        'clientVersion': _androidReelClientVersion,
        'androidSdkVersion': 30,
        'userAgent': _androidReelUserAgent,
        'osName': 'Android',
        'osVersion': '11',
        'hl': 'en',
        if (visitorData != null && visitorData.isNotEmpty)
          'visitorData': visitorData,
      };

  static Map<String, dynamic> _visionOsContext({String? visitorData}) => {
        'clientName': 'VISIONOS',
        'clientVersion': _visionOsClientVersion,
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
        'userAgent': _visionOsUserAgent,
        'hl': 'en',
        if (visitorData != null && visitorData.isNotEmpty)
          'visitorData': visitorData,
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
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
  }) {
    final wantedTokens = _tokens(title).toSet();
    if (wantedTokens.isEmpty) return const [];
    final wantedNormalized = _normalized(title);
    final runtimeSeconds =
        (runtimeMinutes != null && runtimeMinutes > 0)
            ? runtimeMinutes * 60
            : null;
    final shortFilmAllowed = _hasExplicitShortFilmRuntime(runtimeMinutes);
    final hasReleaseYear = releaseYear != null && releaseYear > 0;
    final scored = <(_YouTubeCandidate, int, int)>[];
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      final candidateTokens = _tokens(candidate.title).toSet();
      // Every word of the film title must appear in the video title.
      if (!wantedTokens.every(candidateTokens.contains)) continue;
      final haystack = '${candidate.title} ${candidate.description}';
      // Beta145: log the drop, so the on-device log shows whether a
      // 2160p upload died here (its snippet tripped the blocklist) or
      // never came back from search at all.
      final blockedPhrase =
          _matchedBlockedPhrase(haystack, ignoreTitle: title);
      if (blockedPhrase != null) {
        debugPrint(
          'Travancore: gate-1 rejection videoId=${candidate.videoId} '
          'phrase=$blockedPhrase',
        );
        continue;
      }
      if (!shortFilmAllowed &&
          candidate.durationSeconds < _minFeatureSeconds) {
        debugPrint(
          'Travancore: min-duration rejection videoId=${candidate.videoId} '
          'duration=${candidate.durationSeconds}s',
        );
        continue;
      }
      if (runtimeSeconds != null) {
        final tolerance = _runtimeToleranceSeconds(runtimeSeconds);
        final delta = candidate.durationSeconds - runtimeSeconds;
        final isExplicitDub = _isExplicitDifferentLanguageDub(
          candidate,
          originalLanguage: originalLanguage,
        );
        final lowerTolerance = isExplicitDub
            ? math.max(
                tolerance,
                math.min(_maxDubTrimSeconds, (runtimeSeconds * 0.20).round()),
              )
            : tolerance;
        if (delta > tolerance || -delta > lowerTolerance) continue;
      } else {
        // Strict fallback when TMDB runtime is missing or <= 0:
        // feature-length (>= 50 min), and either an official channel or
        // a title starting with the film title.
        final isOfficial =
            _officialChannelIds.contains(candidate.channelId);
        final startsWithTitle =
            _normalized(candidate.title).startsWith(wantedNormalized);
        if (!isOfficial && !startsWithTitle) continue;
      }

      final verdict = hasReleaseYear
          ? evaluateYearVerdict(
              title: candidate.title,
              description: candidate.description,
              wantedTitle: title,
              releaseYear: releaseYear,
            )
          : (
              tierRank: 2,
              tierName: 'unknown',
              veto: false,
              winningClaim: 'none',
              suppressed: const <String>{},
            );
      if (verdict.veto) {
        debugPrint(
          'Travancore: gate-1 year-rejection videoId=${candidate.videoId} '
          'tier=${verdict.tierName} claim=${verdict.winningClaim} '
          'expected=$releaseYear suppressed=${verdict.suppressed}',
        );
        continue;
      }

      var rank = verdict.tierRank * 10000;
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
      scored.add((candidate, rank, i));
    }
    scored.sort((a, b) {
      final byRank = b.$2.compareTo(a.$2);
      if (byRank != 0) return byRank;
      return a.$3.compareTo(b.$3);
    });
    return scored.map((entry) => entry.$1).toList(growable: false);
  }

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _extractCodecs(String mimeType) {
    final match = RegExp(
      r'codecs="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(mimeType);
    return match?.group(1)?.trim() ?? '';
  }

  static String? _parseByteRange(Object? raw) {
    if (raw is! Map) return null;
    final start = int.tryParse(raw['start']?.toString() ?? '');
    final end = int.tryParse(raw['end']?.toString() ?? '');
    if (start == null || end == null || start < 0 || end < start) return null;
    return '$start-$end';
  }

  static int? _parseIntField(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '');
  }

  static bool _isHdrVideoFormat(
    Map<String, dynamic> format,
    String codecsLower,
  ) {
    final qualityLabel =
        format['qualityLabel']?.toString().toLowerCase() ?? '';
    if (qualityLabel.contains('hdr')) return true;
    if (codecsLower.startsWith('vp9.2') ||
        codecsLower.startsWith('vp09.02') ||
        codecsLower.startsWith('dvhe') ||
        codecsLower.startsWith('dvh1') ||
        codecsLower.startsWith('hev1') ||
        codecsLower.startsWith('hvc1')) {
      return true;
    }
    final colorInfo = format['colorInfo'];
    if (colorInfo is Map) {
      final transfer =
          colorInfo['transferCharacteristics']?.toString().toUpperCase() ?? '';
      if (transfer.contains('SMPTEST2084') || transfer.contains('ARIB_STD_B67')) {
        return true;
      }
    }
    return false;
  }

  static bool _isSupportedAdaptiveVideoCodec(String codecsLower) {
    if (codecsLower.isEmpty) return true;
    if (codecsLower.contains('av01')) return false;
    return codecsLower.startsWith('avc1') ||
        codecsLower.startsWith('vp9') ||
        codecsLower.startsWith('vp09');
  }

  static int _audioRank(_AdaptiveAudioStream stream) {
    final codecsLower = stream.codecs.toLowerCase();
    final isAacLc = codecsLower == 'mp4a.40.2' ||
        codecsLower.startsWith('mp4a.40.2,');
    return (stream.isDefault ? 1000000000 : 0) +
        (isAacLc ? 100000000 : 0) +
        stream.bitrate;
  }

  static bool _preferVideoStream(
    _AdaptiveVideoStream candidate,
    _AdaptiveVideoStream current,
  ) {
    if (candidate.isAvc1 != current.isAvc1) return candidate.isAvc1;
    if (candidate.fps != current.fps) return candidate.fps > current.fps;
    return candidate.bitrate > current.bitrate;
  }

  static ({
    List<_AdaptiveVideoStream> videos,
    List<_AdaptiveVideoStream> allVideos,
    _AdaptiveAudioStream audio,
    _AdaptiveAudioStream? mp4Audio,
    _AdaptiveAudioStream? webmAudio,
    int maxHeight,
  })? _extractAdaptiveStreams(Map<String, dynamic>? player) {
    final adaptive = player?['streamingData']?['adaptiveFormats'];
    if (adaptive is! List) return null;

    final mp4ByHeight = <int, _AdaptiveVideoStream>{};
    final webmByHeight = <int, _AdaptiveVideoStream>{};
    _AdaptiveAudioStream? bestMp4Audio;
    _AdaptiveAudioStream? bestWebmAudio;

    for (var i = 0; i < adaptive.length; i++) {
      final format = adaptive[i];
      if (format is! Map<String, dynamic>) continue;
      final url = format['url']?.toString() ?? '';
      if (url.isEmpty) continue;

      final mimeRaw = format['mimeType']?.toString() ?? '';
      final containerMime = mimeRaw.split(';').first.trim().toLowerCase();
      final codecs = _extractCodecs(mimeRaw);
      final codecsLower = codecs.toLowerCase();
      final initRange = _parseByteRange(format['initRange']);
      final indexRange = _parseByteRange(format['indexRange']);
      if (initRange == null || indexRange == null) continue;

      final bitrate = _parseIntField(format['bitrate']) ??
          _parseIntField(format['averageBitrate']) ??
          0;
      final approxDurationMs = _parseIntField(format['approxDurationMs']);
      final itag = format['itag']?.toString() ?? '';

      if (containerMime == 'video/mp4' || containerMime == 'video/webm') {
        if (!_isSupportedAdaptiveVideoCodec(codecsLower)) continue;
        if (_isHdrVideoFormat(format, codecsLower)) continue;
        final width = _parseIntField(format['width']) ?? 0;
        final height = _parseIntField(format['height']) ?? 0;
        if (width <= 0 || height <= 0) continue;
        final fps = _parseIntField(format['fps']) ?? 0;
        final isAvc1 = codecsLower.startsWith('avc1') ||
            (codecsLower.isEmpty && containerMime == 'video/mp4');
        final stream = _AdaptiveVideoStream(
          id: itag.isNotEmpty ? itag : 'v$i',
          url: url,
          mimeType: containerMime,
          codecs: codecs.isNotEmpty
              ? codecs
              : (containerMime == 'video/mp4' ? 'avc1.4d401f' : 'vp9'),
          isAvc1: isAvc1,
          width: width,
          height: height,
          fps: fps,
          bitrate: bitrate > 0 ? bitrate : height * 1500,
          initRange: initRange,
          indexRange: indexRange,
          approxDurationMs: approxDurationMs,
        );
        final targetMap =
            containerMime == 'video/mp4' ? mp4ByHeight : webmByHeight;
        final existing = targetMap[height];
        if (existing == null || _preferVideoStream(stream, existing)) {
          targetMap[height] = stream;
        }
      } else if (containerMime == 'audio/mp4' || containerMime == 'audio/webm') {
        final isMp4Audio = containerMime == 'audio/mp4';
        if (isMp4Audio &&
            codecsLower.isNotEmpty &&
            !codecsLower.contains('mp4a')) {
          continue;
        }
        if (!isMp4Audio &&
            codecsLower.isNotEmpty &&
            !codecsLower.contains('opus') &&
            !codecsLower.contains('vorbis')) {
          continue;
        }
        final audioTrack = format['audioTrack'];
        final isDefault =
            audioTrack is Map && audioTrack['audioIsDefault'] == true;
        final stream = _AdaptiveAudioStream(
          id: itag.isNotEmpty ? itag : 'a$i',
          url: url,
          mimeType: containerMime,
          codecs: codecs.isNotEmpty
              ? codecs
              : (isMp4Audio ? 'mp4a.40.2' : 'opus'),
          bitrate: bitrate > 0 ? bitrate : 128000,
          sampleRate: _parseIntField(format['audioSampleRate']),
          channels: _parseIntField(format['audioChannels']),
          isDefault: isDefault,
          initRange: initRange,
          indexRange: indexRange,
          approxDurationMs: approxDurationMs,
        );
        if (isMp4Audio) {
          if (bestMp4Audio == null ||
              _audioRank(stream) > _audioRank(bestMp4Audio)) {
            bestMp4Audio = stream;
          }
        } else {
          if (bestWebmAudio == null ||
              _audioRank(stream) > _audioRank(bestWebmAudio)) {
            bestWebmAudio = stream;
          }
        }
      }
    }

    final bestAudio = bestMp4Audio ?? bestWebmAudio;
    if ((mp4ByHeight.isEmpty && webmByHeight.isEmpty) || bestAudio == null) {
      return null;
    }

    final mp4MaxHeight = mp4ByHeight.keys.fold<int>(
      0,
      (maxH, h) => h > maxH ? h : maxH,
    );
    final webmMaxHeight = webmByHeight.keys.fold<int>(
      0,
      (maxH, h) => h > maxH ? h : maxH,
    );

    // Unify into a single video container AdaptationSet when building a combined
    // MPD, and also keep all heights across MP4 (H.264) + WebM (VP9) for the
    // per-quality Quality sheet entries.
    final chosenMap = webmMaxHeight > mp4MaxHeight ? webmByHeight : mp4ByHeight;
    final videos = chosenMap.values.toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    final mergedByHeight = <int, _AdaptiveVideoStream>{
      ...webmByHeight,
      ...mp4ByHeight,
    };
    final allVideos = mergedByHeight.values.toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    return (
      videos: videos,
      allVideos: allVideos,
      audio: bestAudio,
      mp4Audio: bestMp4Audio,
      webmAudio: bestWebmAudio,
      maxHeight: allVideos.first.height,
    );
  }

  static String _buildDashMpd({
    required List<_AdaptiveVideoStream> videos,
    required _AdaptiveAudioStream audio,
    required int durationMs,
    String? audioLanguage,
    Map<String, String>? baseUrlOverrides,
  }) {
    final safeDurationMs = durationMs > 0 ? durationMs : 3600000;
    final durationSeconds = (safeDurationMs / 1000.0).toStringAsFixed(3);
    final videoMimeType = videos.first.mimeType;

    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<MPD xmlns="urn:mpeg:dash:schema:mpd:2011"')
      ..writeln('     profiles="urn:mpeg:dash:profile:isoff-on-demand:2011"')
      ..writeln('     type="static"')
      ..writeln('     minBufferTime="PT1.5S"')
      ..writeln('     mediaPresentationDuration="PT${durationSeconds}S">')
      ..writeln('  <Period id="0" start="PT0S">')
      ..writeln(
        '    <AdaptationSet id="0" '
        'mimeType="$videoMimeType" contentType="video" '
        'subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
      );
    for (final video in videos) {
      final fpsAttr = video.fps > 0 ? ' frameRate="${video.fps}"' : '';
      final videoBaseUrl = baseUrlOverrides?['v_${video.id}'] ?? video.url;
      buf
        ..writeln(
          '      <Representation id="${_xmlEscape(video.id)}" '
          'codecs="${_xmlEscape(video.codecs)}" '
          'width="${video.width}" height="${video.height}"$fpsAttr '
          'bandwidth="${video.bitrate}">',
        )
        ..writeln('        <BaseURL>${_xmlEscape(videoBaseUrl)}</BaseURL>')
        ..writeln(
          '        <SegmentBase indexRange="${video.indexRange}">',
        )
        ..writeln(
          '          <Initialization range="${video.initRange}"/>',
        )
        ..writeln('        </SegmentBase>')
        ..writeln('      </Representation>');
    }
    buf.writeln('    </AdaptationSet>');

    final sampleRateAttr = audio.sampleRate != null && audio.sampleRate! > 0
        ? ' audioSamplingRate="${audio.sampleRate}"'
        : '';
    final cleanAudioLabel =
        audioLanguage != null && audioLanguage != originalLabel
            ? audioLanguage.trim()
            : '';
    final audioLangCode =
        cleanAudioLabel.isNotEmpty ? _languageIsoCode(cleanAudioLabel) : null;
    final audioLangAttr =
        audioLangCode != null ? ' lang="${_xmlEscape(audioLangCode)}"' : '';
    final audioLabelAttr = cleanAudioLabel.isNotEmpty
        ? ' label="${_xmlEscape(cleanAudioLabel)}"'
        : '';
    final audioBaseUrl = baseUrlOverrides?['a_${audio.id}'] ?? audio.url;
    buf
      ..writeln(
        '    <AdaptationSet id="1" '
        'mimeType="${audio.mimeType}" contentType="audio" '
        'segmentAlignment="true"$audioLangAttr$audioLabelAttr '
        'subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
      )
      ..writeln(
        '      <Representation id="${_xmlEscape(audio.id)}" '
        'codecs="${_xmlEscape(audio.codecs)}"$sampleRateAttr '
        'bandwidth="${audio.bitrate}">',
      );
    if (audio.channels != null && audio.channels! > 0) {
      buf.writeln(
        '        <AudioChannelConfiguration '
        'schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" '
        'value="${audio.channels}"/>',
      );
    }
    buf
      ..writeln('        <BaseURL>${_xmlEscape(audioBaseUrl)}</BaseURL>')
      ..writeln('        <SegmentBase indexRange="${audio.indexRange}">')
      ..writeln('          <Initialization range="${audio.initRange}"/>')
      ..writeln('        </SegmentBase>')
      ..writeln('      </Representation>')
      ..writeln('    </AdaptationSet>')
      ..writeln('  </Period>')
      ..write('</MPD>');

    return buf.toString();
  }

  static Future<({
    int maxHeight,
    List<int> heights,
    Map<int, String> hlsVariantUrlsByHeight,
  })> _manifestLadderDetails(
    String url, {
    required bool isDash,
    required String userAgent,
    http.Client? client,
  }) async {
    final effectiveClient = client ?? testHttpClient;
    try {
      final response = await (effectiveClient == null
              ? http.get(
                  Uri.parse(url),
                  headers: {'User-Agent': userAgent},
                )
              : effectiveClient.get(
                  Uri.parse(url),
                  headers: {'User-Agent': userAgent},
                ))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        return (
          maxHeight: 0,
          heights: const <int>[],
          hlsVariantUrlsByHeight: const <int, String>{},
        );
      }
      final seenHeights = <int>{};
      final hlsVariants = <int, String>{};
      if (isDash) {
        for (final match in RegExp(r'height="(\d+)"').allMatches(response.body)) {
          final h = int.tryParse(match.group(1) ?? '') ?? 0;
          if (h > 0) seenHeights.add(h);
        }
      } else {
        final baseUri = Uri.parse(url);
        int? pendingHeight;
        for (final rawLine in const LineSplitter().convert(response.body)) {
          final line = rawLine.trim();
          if (line.isEmpty) continue;
          if (line.startsWith('#EXT-X-STREAM-INF:')) {
            final match = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line);
            pendingHeight = int.tryParse(match?.group(1) ?? '');
            continue;
          }
          if (line.startsWith('#')) continue;
          final h = pendingHeight;
          pendingHeight = null;
          if (h != null && h > 0) {
            seenHeights.add(h);
            hlsVariants.putIfAbsent(h, () => baseUri.resolve(line).toString());
          }
        }
      }
      final heights = seenHeights.toList()..sort((a, b) => b.compareTo(a));
      return (
        maxHeight: heights.isEmpty ? 0 : heights.first,
        heights: heights,
        hlsVariantUrlsByHeight: hlsVariants,
      );
    } catch (_) {
      return (
        maxHeight: 0,
        heights: const <int>[],
        hlsVariantUrlsByHeight: const <int, String>{},
      );
    }
  }

  static bool _isPlayableResponse(Map<String, dynamic>? response) {
    if (response == null) return false;
    final playability = response['playabilityStatus'];
    return playability is Map<String, dynamic> && playability['status'] == 'OK';
  }

  static int _rawFormatsCount(Map<String, dynamic>? response) {
    final formats = response?['streamingData']?['formats'];
    return formats is List ? formats.length : 0;
  }

  static int _rawAdaptiveCount(Map<String, dynamic>? response) {
    final adaptive = response?['streamingData']?['adaptiveFormats'];
    return adaptive is List ? adaptive.length : 0;
  }

  static String _logClientDiagnostic({
    required String clientName,
    required String videoId,
    required String httpStatus,
    required Map<String, dynamic>? clientPlayer,
  }) {
    final playability =
        clientPlayer?['playabilityStatus']?['status']?.toString().trim();
    final playabilityStr =
        (playability != null && playability.isNotEmpty) ? playability : 'none';
    final streaming = clientPlayer?['streamingData'] as Map<String, dynamic>?;
    final formats = streaming?['formats'];
    final adaptive = streaming?['adaptiveFormats'];

    var formatsRaw = 0;
    var formatsDirectUrl = 0;
    var formatsCipherOnly = 0;
    var nParamCount = 0;
    var nonMp4Count = 0;
    var heightMissingCount = 0;
    final cleanItags = <String>{};
    final cleanHeights = <int>{};

    if (formats is List) {
      formatsRaw = formats.length;
      for (final raw in formats) {
        if (raw is! Map<String, dynamic>) continue;
        final url = raw['url']?.toString() ?? '';
        final cipher = raw['signatureCipher']?.toString() ??
            raw['cipher']?.toString() ??
            '';
        if (url.isNotEmpty) {
          formatsDirectUrl++;
          final mimeType = raw['mimeType']?.toString() ?? '';
          final mimeLower = mimeType.toLowerCase();
          if (!mimeLower.startsWith('video/mp4')) {
            nonMp4Count++;
            continue;
          }
          final itag = raw['itag']?.toString() ?? '';
          final codecsLower = _extractCodecs(mimeType).toLowerCase();
          final isMuxedCandidate =
              (codecsLower.contains('avc1') && codecsLower.contains('mp4a')) ||
                  itag == '18' ||
                  itag == '22';
          if (!isMuxedCandidate) continue;
          final height = _parseIntField(raw['height']) ??
              (itag == '22'
                  ? 720
                  : itag == '18'
                      ? 360
                      : 0);
          if (height <= 0) {
            heightMissingCount++;
            continue;
          }
          final parsedUri = Uri.tryParse(url);
          final hasN = parsedUri != null &&
              (parsedUri.queryParameters['n']?.isNotEmpty ?? false);
          if (hasN) {
            nParamCount++;
            continue;
          }
          if (itag.isNotEmpty) cleanItags.add(itag);
          cleanHeights.add(height);
        } else if (cipher.isNotEmpty) {
          formatsCipherOnly++;
        }
      }
    }

    var adaptiveRaw = 0;
    var adaptiveDirectUrl = 0;
    if (adaptive is List) {
      adaptiveRaw = adaptive.length;
      for (final raw in adaptive) {
        if (raw is! Map<String, dynamic>) continue;
        final url = raw['url']?.toString() ?? '';
        if (url.isNotEmpty) adaptiveDirectUrl++;
      }
    }

    final hls = (streaming?['hlsManifestUrl']?.toString() ?? '').isNotEmpty;
    final dash = (streaming?['dashManifestUrl']?.toString() ?? '').isNotEmpty;
    final sabrUrl = streaming?['serverAbrStreamingUrl']?.toString() ?? '';
    final String sabrOnly;
    if (streaming == null) {
      sabrOnly = 'unknown';
    } else if (adaptiveDirectUrl == 0 &&
        (adaptiveRaw > 0 || sabrUrl.isNotEmpty)) {
      sabrOnly = 'true';
    } else {
      sabrOnly = 'false';
    }

    final sortedHeights = cleanHeights.toList()..sort();
    final itagsStr = cleanItags.isEmpty ? 'none' : cleanItags.join(',');
    final heightsStr = sortedHeights.isEmpty ? 'none' : sortedHeights.join(',');
    debugPrint(
      'Travancore: client=$clientName videoId=$videoId '
      'http=$httpStatus playability=$playabilityStr '
      'formats=$formatsRaw formatsDirectUrl=$formatsDirectUrl '
      'formatsCipherOnly=$formatsCipherOnly '
      'muxedItags=$itagsStr '
      'muxedHeights=$heightsStr '
      'adaptive=$adaptiveRaw adaptiveDirectUrl=$adaptiveDirectUrl '
      'hls=$hls dash=$dash sabrOnly=$sabrOnly '
      'nParam=$nParamCount nonMp4=$nonMp4Count heightMissing=$heightMissingCount',
    );
    return '$clientName http=$httpStatus play=$playabilityStr '
        'f=$formatsRaw/$formatsDirectUrl/$formatsCipherOnly '
        'mux=$itagsStr:$heightsStr ad=$adaptiveRaw/$adaptiveDirectUrl '
        'hls=$hls dash=$dash sabr=$sabrOnly n=$nParamCount';
  }

  static Future<Map<String, dynamic>?> _fetchAndroidStep(
    String videoId, {
    http.Client? client,
    List<String>? diagOut,
  }) async {
    Future<Map<String, dynamic>?> queryOnce() async {
      final visitor = _sessionVisitorData;
      final res = await _postPlayerJson(
        _playerUrl,
        {
          'context': {'client': _androidContext(visitorData: visitor)},
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        _playerHeaders(
          clientNameId: '3',
          clientVersion: _androidClientVersion,
          userAgent: _androidUserAgent,
          visitorData: visitor,
        ),
        client: client,
        timeout: _playerTimeout,
      );
      _captureSessionVisitorData(res.json);
      final summary = _logClientDiagnostic(
        clientName: 'ANDROID',
        videoId: videoId,
        httpStatus: res.httpStatus,
        clientPlayer: res.json,
      );
      diagOut?.add(summary);
      return res.json;
    }

    final hadVisitorData = _sessionVisitorData?.isNotEmpty == true;
    var response = await queryOnce();
    if (!hadVisitorData &&
        _rawFormatsCount(response) == 0 &&
        _sessionVisitorData?.isNotEmpty == true) {
      response = await queryOnce();
    }
    return response;
  }

  static Future<Map<String, dynamic>?> _fetchAndroidReelStep(
    String videoId, {
    http.Client? client,
    List<String>? diagOut,
  }) async {
    final visitor = _sessionVisitorData;
    final res = await _postPlayerJson(
      _reelUrl,
      {
        'context': {'client': _androidReelContext(visitorData: visitor)},
        'videoId': videoId,
        'playerRequest': {
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      _playerHeaders(
        clientNameId: '3',
        clientVersion: _androidReelClientVersion,
        userAgent: _androidReelUserAgent,
        visitorData: visitor,
      ),
      client: client,
      timeout: _playerTimeout,
    );
    _captureSessionVisitorData(res.json);
    Map<String, dynamic>? normalized;
    final raw = res.json;
    if (raw != null) {
      final pr = raw['playerResponse'];
      if (pr is Map<String, dynamic>) {
        if (pr['streamingData'] == null && raw['streamingData'] == null) {
          debugPrint(
            'Travancore: reel shape keys=${raw.keys.toList()} videoId=$videoId',
          );
        }
        normalized = <String, dynamic>{
          ...pr,
          if (pr['responseContext'] == null && raw['responseContext'] != null)
            'responseContext': raw['responseContext'],
        };
        _captureSessionVisitorData(normalized);
      } else if (raw['streamingData'] != null) {
        normalized = raw;
      } else {
        debugPrint(
          'Travancore: reel shape keys=${raw.keys.toList()} videoId=$videoId',
        );
        normalized = raw;
      }
    }
    final summary = _logClientDiagnostic(
      clientName: 'ANDROID_REEL',
      videoId: videoId,
      httpStatus: res.httpStatus,
      clientPlayer: normalized,
    );
    diagOut?.add(summary);
    return normalized;
  }

  static Future<Map<String, dynamic>?> _fetchVisionOsStep(
    String videoId, {
    http.Client? client,
    List<String>? diagOut,
  }) async {
    Future<Map<String, dynamic>?> queryOnce() async {
      final visitor = _sessionVisitorData;
      final res = await _postPlayerJson(
        _playerUrl,
        {
          'context': {'client': _visionOsContext(visitorData: visitor)},
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        _playerHeaders(
          clientNameId: '101',
          clientVersion: _visionOsClientVersion,
          userAgent: _visionOsUserAgent,
          visitorData: visitor,
        ),
        client: client,
        timeout: _playerTimeout,
      );
      _captureSessionVisitorData(res.json);
      final summary = _logClientDiagnostic(
        clientName: 'VISIONOS',
        videoId: videoId,
        httpStatus: res.httpStatus,
        clientPlayer: res.json,
      );
      diagOut?.add(summary);
      return res.json;
    }

    final hadVisitorData = _sessionVisitorData?.isNotEmpty == true;
    var response = await queryOnce();
    if (!hadVisitorData &&
        (!_isPlayableResponse(response) ||
            (_rawAdaptiveCount(response) == 0 &&
                _rawFormatsCount(response) == 0)) &&
        _sessionVisitorData?.isNotEmpty == true) {
      response = await queryOnce();
    }
    return response;
  }

  static Future<_PlayerClientBundle> _fetchPlayerBundle(
    String videoId, {
    http.Client? client,
    bool includeAdaptive = true,
  }) async {
    final android = await _fetchAndroidStep(videoId, client: client);
    var bundle = _PlayerClientBundle(android: android);
    final hasAndroidMuxed = _collectProgressiveMp4s(
      bundle,
      videoId: videoId,
      logMultiAudio: false,
    ).allMuxed.isNotEmpty;

    if (!hasAndroidMuxed) {
      final reel = await _fetchAndroidReelStep(videoId, client: client);
      bundle = bundle.withAndroidReel(reel);
    }

    if (includeAdaptive) {
      final existingAdaptive = _extractBestAdaptive(bundle);
      final existingHls = _extractManifest(
        bundle,
        field: 'hlsManifestUrl',
        order: bundle.hlsOrder,
      );
      if ((existingAdaptive == null || existingAdaptive.maxHeight < 1080) &&
          existingHls == null) {
        final visionOs = await _fetchVisionOsStep(videoId, client: client);
        bundle = bundle.withVisionOs(visionOs);
      }
    }
    return bundle;
  }

  static List<_ProgressiveMp4Stream> _extractProgressiveMp4s(
    Map<String, dynamic>? clientPlayer, {
    required String userAgent,
    required String clientName,
    String? videoId,
    bool logMultiAudio = true,
  }) {
    if (!_isPlayableResponse(clientPlayer)) return const [];
    final formats = clientPlayer?['streamingData']?['formats'];
    if (formats is! List) return const [];

    final deduped = <String, _ProgressiveMp4Stream>{};
    final trackIdsByItag = <String, Set<String>>{};
    for (var i = 0; i < formats.length; i++) {
      final format = formats[i];
      if (format is! Map<String, dynamic>) continue;
      final url = format['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final mimeType = format['mimeType']?.toString() ?? '';
      if (!mimeType.toLowerCase().startsWith('video/mp4')) continue;

      final itag = format['itag']?.toString() ?? 'm$i';
      final codecsLower = _extractCodecs(mimeType).toLowerCase();
      final isMuxedCandidate =
          (codecsLower.contains('avc1') && codecsLower.contains('mp4a')) ||
              itag == '18' ||
              itag == '22';
      if (!isMuxedCandidate) continue;

      final height = _parseIntField(format['height']) ??
          (itag == '22'
              ? 720
              : itag == '18'
                  ? 360
                  : 0);
      if (height <= 0) continue;

      final parsedUri = Uri.tryParse(url);
      final hasNParam = parsedUri != null &&
          (parsedUri.queryParameters['n']?.isNotEmpty ?? false);
      if (hasNParam) continue;

      final audioTrack = format['audioTrack'];
      final audioTrackId =
          audioTrack is Map ? (audioTrack['id']?.toString() ?? '') : '';
      final displayName = audioTrack is Map
          ? (audioTrack['displayName']?.toString() ?? '')
          : '';
      final audioIsDefault =
          audioTrack is Map && audioTrack['audioIsDefault'] == true;
      final isDrc = format['isDrc'] == true;
      if (audioTrackId.isNotEmpty) {
        (trackIdsByItag[itag] ??= <String>{}).add(audioTrackId);
      }

      final dedupeKey = '$itag|$audioTrackId|$isDrc';
      if (deduped.containsKey(dedupeKey)) continue;
      deduped[dedupeKey] = _ProgressiveMp4Stream(
        itag: itag,
        height: height,
        url: url,
        label: '${height}p',
        userAgent: userAgent,
        clientName: clientName,
        audioIsDefault: audioIsDefault,
        hasOriginalTrackName: displayName.toLowerCase().contains('original'),
        isDrc: isDrc,
      );
    }

    if (logMultiAudio) {
      for (final entry in trackIdsByItag.entries) {
        if (entry.value.length > 1) {
          debugPrint(
            'Travancore: muxed multi-audio videoId=${videoId ?? ''} '
            'itag=${entry.key} tracks=${entry.value.length}',
          );
        }
      }
    }

    int variantRank(_ProgressiveMp4Stream s) =>
        (!s.isDrc ? 100 : 0) +
        (s.hasOriginalTrackName ? 10 : 0) +
        (s.audioIsDefault ? 1 : 0);

    final byItag = <String, _ProgressiveMp4Stream>{};
    for (final stream in deduped.values) {
      final existing = byItag[stream.itag];
      if (existing == null || variantRank(stream) > variantRank(existing)) {
        byItag[stream.itag] = stream;
      }
    }
    return byItag.values.toList(growable: false);
  }

  static ({
    List<_ProgressiveMp4Stream> allMuxed,
    int muxedMaxHeight,
    _ProgressiveMp4Stream? defaultMuxed,
  }) _collectProgressiveMp4s(
    _PlayerClientBundle bundle, {
    String? videoId,
    bool logMultiAudio = true,
  }) {
    final byHeight = <int, _ProgressiveMp4Stream>{};
    final orderedClients = <(Map<String, dynamic>?, String, String)>[
      (bundle.android, _androidUserAgent, 'ANDROID'),
      (bundle.androidReel, _androidReelUserAgent, 'ANDROID_REEL'),
      (bundle.visionOs, _visionOsUserAgent, 'VISIONOS'),
    ];
    _ProgressiveMp4Stream? itag22;
    _ProgressiveMp4Stream? itag18;
    for (final (clientPlayer, userAgent, clientName) in orderedClients) {
      if (clientPlayer == null) continue;
      for (final stream in _extractProgressiveMp4s(
        clientPlayer,
        userAgent: userAgent,
        clientName: clientName,
        videoId: videoId,
        logMultiAudio: logMultiAudio,
      )) {
        if (stream.itag == '22') itag22 ??= stream;
        if (stream.itag == '18') itag18 ??= stream;
        final existing = byHeight[stream.height];
        if (existing == null ||
            (stream.itag == '22' && existing.itag != '22') ||
            (stream.itag == '18' &&
                existing.itag != '22' &&
                existing.itag != '18')) {
          byHeight[stream.height] = stream;
        }
      }
    }
    if (byHeight.isEmpty) {
      return (
        allMuxed: const <_ProgressiveMp4Stream>[],
        muxedMaxHeight: 0,
        defaultMuxed: null,
      );
    }
    final allHeights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    _ProgressiveMp4Stream? tallestUnder720;
    for (final h in allHeights) {
      if (h <= 720) {
        tallestUnder720 = byHeight[h];
        break;
      }
    }
    final defaultMuxed = itag22 ??
        itag18 ??
        tallestUnder720 ??
        byHeight[allHeights.first];
    final orderedMuxed = <_ProgressiveMp4Stream>[
      if (defaultMuxed != null) defaultMuxed,
      for (final h in allHeights)
        if (defaultMuxed == null || byHeight[h]!.height != defaultMuxed.height)
          byHeight[h]!,
    ];
    return (
      allMuxed: orderedMuxed,
      muxedMaxHeight: allHeights.first,
      defaultMuxed: defaultMuxed,
    );
  }

  static ({String url, String userAgent, String clientName})? _extractManifest(
    _PlayerClientBundle bundle, {
    required String field,
    required List<(Map<String, dynamic>?, String, String)> order,
  }) {
    for (final (clientPlayer, userAgent, clientName) in order) {
      if (!_isPlayableResponse(clientPlayer)) continue;
      final url = clientPlayer?['streamingData']?[field]?.toString() ?? '';
      if (url.isNotEmpty) {
        return (url: url, userAgent: userAgent, clientName: clientName);
      }
    }
    return null;
  }

  static ({
    List<_AdaptiveVideoStream> videos,
    List<_AdaptiveVideoStream> allVideos,
    _AdaptiveAudioStream audio,
    _AdaptiveAudioStream? mp4Audio,
    _AdaptiveAudioStream? webmAudio,
    int maxHeight,
    String userAgent,
    String clientName,
  })? _extractBestAdaptive(_PlayerClientBundle bundle) {
    ({
      List<_AdaptiveVideoStream> videos,
      List<_AdaptiveVideoStream> allVideos,
      _AdaptiveAudioStream audio,
      _AdaptiveAudioStream? mp4Audio,
      _AdaptiveAudioStream? webmAudio,
      int maxHeight,
    })? bestExtracted;
    String? bestUserAgent;
    String? bestClientName;
    for (final (clientPlayer, userAgent, clientName) in bundle.allClients) {
      if (!_isPlayableResponse(clientPlayer)) continue;
      final extracted = _extractAdaptiveStreams(clientPlayer);
      if (extracted == null) continue;
      if (bestExtracted == null ||
          extracted.maxHeight > bestExtracted.maxHeight) {
        bestExtracted = extracted;
        bestUserAgent = userAgent;
        bestClientName = clientName;
      }
      if (extracted.maxHeight >= 1080) break;
    }
    if (bestExtracted == null ||
        bestUserAgent == null ||
        bestClientName == null) {
      return null;
    }
    return (
      videos: bestExtracted.videos,
      allVideos: bestExtracted.allVideos,
      audio: bestExtracted.audio,
      mp4Audio: bestExtracted.mp4Audio,
      webmAudio: bestExtracted.webmAudio,
      maxHeight: bestExtracted.maxHeight,
      userAgent: bestUserAgent,
      clientName: bestClientName,
    );
  }

  static Future<bool> _refreshSession(
    _YouTubeStreamSession session, {
    bool force = false,
  }) {
    final inFlight = session.inFlightRefresh;
    if (inFlight != null) return inFlight;
    if (!force &&
        DateTime.now().difference(session.lastRefreshedAt) <
            _minRefreshInterval) {
      return Future<bool>.value(true);
    }

    final refreshFuture = _performSessionRefresh(session).whenComplete(() {
      session.inFlightRefresh = null;
    });
    session.inFlightRefresh = refreshFuture;
    return refreshFuture;
  }

  static Future<bool> _performSessionRefresh(
    _YouTubeStreamSession session,
  ) async {
    try {
      var bundle = await _fetchPlayerBundle(
        session.videoId,
        includeAdaptive:
            session.dashTracks.isNotEmpty || session.hlsUrl.isNotEmpty,
      );

      var updated = false;

      // Update adaptive DASH track URLs (match by itag, fallback by mime+height).
      if (session.dashTracks.isNotEmpty) {
        final freshVideosByKey = <String, _DashProxyTrack>{};
        final freshVideosByFallback = <String, _DashProxyTrack>{};
        final freshAudiosByKey = <String, _DashProxyTrack>{};
        _DashProxyTrack? freshAnyAudio;
        for (final (clientPlayer, userAgent, _) in bundle.allClients) {
          if (!_isPlayableResponse(clientPlayer)) continue;
          final adaptive = clientPlayer?['streamingData']?['adaptiveFormats'];
          if (adaptive is! List) continue;
          for (var i = 0; i < adaptive.length; i++) {
            final format = adaptive[i];
            if (format is! Map<String, dynamic>) continue;
            final url = format['url']?.toString() ?? '';
            if (url.isEmpty) continue;
            final mimeRaw = format['mimeType']?.toString() ?? '';
            final containerMime = mimeRaw.split(';').first.trim().toLowerCase();
            final itag = format['itag']?.toString() ?? '';
            if (containerMime == 'video/mp4' || containerMime == 'video/webm') {
              final height = _parseIntField(format['height']) ?? 0;
              final track = _DashProxyTrack(
                url: url,
                userAgent: userAgent,
                mimeType: containerMime,
                height: height,
              );
              if (itag.isNotEmpty) {
                freshVideosByKey.putIfAbsent('v_$itag', () => track);
              }
              freshVideosByFallback.putIfAbsent(
                '$containerMime|$height',
                () => track,
              );
            } else if (containerMime == 'audio/mp4' ||
                containerMime == 'audio/webm') {
              final track = _DashProxyTrack(
                url: url,
                userAgent: userAgent,
                mimeType: containerMime,
                height: 0,
              );
              if (itag.isNotEmpty) {
                freshAudiosByKey.putIfAbsent('a_$itag', () => track);
              }
              freshAnyAudio ??= track;
            }
          }
        }
        for (final entry in session.dashTracks.entries.toList()) {
          final key = entry.key;
          final existing = entry.value;
          final replacement = key.startsWith('v_')
              ? (freshVideosByKey[key] ??
                  freshVideosByFallback['${existing.mimeType}|${existing.height}'])
              : (freshAudiosByKey[key] ?? freshAnyAudio);
          if (replacement != null) {
            session.dashTracks[key] = replacement;
            updated = true;
          }
        }
      }

      // Update progressive MP4 URLs.
      if (session.muxedStreams.isNotEmpty) {
        final collected = _collectProgressiveMp4s(
          bundle,
          videoId: session.videoId,
          logMultiAudio: false,
        );
        final byItag = <String, _ProgressiveMp4Stream>{
          for (final s in collected.allMuxed) s.itag: s,
        };
        final byHeight = <int, _ProgressiveMp4Stream>{
          for (final s in collected.allMuxed) s.height: s,
        };
        for (final entry in session.muxedStreams.entries.toList()) {
          final fresh = byItag[entry.value.itag] ?? byHeight[entry.value.height];
          if (fresh != null) {
            session.muxedStreams[entry.key] = fresh;
            updated = true;
          }
        }
      }

      // Update HLS manifest URL.
      if (session.hlsUrl.isNotEmpty) {
        final freshHls = _extractManifest(
          bundle,
          field: 'hlsManifestUrl',
          order: bundle.hlsOrder,
        );
        if (freshHls != null) {
          session.hlsUrl = freshHls.url;
          session.hlsUserAgent = freshHls.userAgent;
          updated = true;
        }
      }

      if (updated) {
        session.lastRefreshedAt = DateTime.now();
        debugPrint(
          'Travancore: refreshed session ${session.sessionId} '
          'videoId=${session.videoId}',
        );
      }
      return updated;
    } catch (_) {
      return false;
    }
  }

  /// Fast single-videoId refresh used by [PlayerOne] recovery if a playback
  /// error ever fires, avoiding a full multi-query YouTube search.
  static Future<ProviderLoadResult?> refreshLinksForSources(
    Iterable<String> sourceUrls, {
    bool preserveLanguageLabels = false,
    http.Client? client,
  }) async {
    final seenVideoIds = <String>{};
    final targets = <({String videoId, String? audioLanguage})>[];
    for (final url in sourceUrls) {
      final info = _urlToVideoInfo[url];
      if (info != null && seenVideoIds.add(info.videoId)) {
        targets.add(info);
      }
    }
    if (targets.isEmpty) return null;

    final refreshedLinks = <RegularVideoLinks>[];
    List<RegularSubtitleLinks>? refreshedSubtitles;
    for (final target in targets) {
      final resolved = await _resolveCandidate(
        _YouTubeCandidate(
          videoId: target.videoId,
          title: target.videoId,
          durationSeconds: 7200,
          channelId: '',
          description: '',
        ),
        audioLanguage: target.audioLanguage,
        skipValidationGates: true,
        client: client,
      );
      if (!resolved.result.success ||
          resolved.result.videoLinks?.isNotEmpty != true) {
        continue;
      }
      refreshedSubtitles ??= resolved.result.subtitleLinks;
      for (final link in resolved.result.videoLinks!) {
        final lang = target.audioLanguage;
        if ((preserveLanguageLabels || targets.length > 1) &&
            lang != null &&
            lang.isNotEmpty) {
          final q = (link.quality ?? '').trim();
          link.quality = q.isEmpty ? lang : '$lang \u00b7 $q';
        }
        refreshedLinks.add(link);
      }
    }
    if (refreshedLinks.isEmpty) return null;
    return ProviderLoadResult(
      success: true,
      videoLinks: refreshedLinks,
      subtitleLinks: refreshedSubtitles,
    );
  }

  static ({ProviderLoadResult result, int score})? _validatePlayableCandidate(
    _YouTubeCandidate candidate,
    Map<String, dynamic> playablePlayer, {
    String? wantedTitle,
    int? releaseYear,
    int? runtimeMinutes,
  }) {
    final details = playablePlayer['videoDetails'];
    if (details is Map<String, dynamic>) {
      final detailsLengthSec =
          int.tryParse(details['lengthSeconds']?.toString() ?? '');
      if (detailsLengthSec != null && detailsLengthSec > 0) {
        final shortFilmAllowed = _hasExplicitShortFilmRuntime(runtimeMinutes);
        if (!shortFilmAllowed && detailsLengthSec < _minFeatureSeconds) {
          debugPrint(
            'Travancore: resolve min-duration rejection videoId=${candidate.videoId} '
            'duration=${detailsLengthSec}s',
          );
          return (
            result: const ProviderLoadResult(
              errorMessage: 'Travancore: upload is shorter than a feature film',
            ),
            score: -1,
          );
        }
      }
      final detailsTitle = details['title']?.toString() ?? '';
      final detailsDesc = details['shortDescription']?.toString() ?? '';
      if (releaseYear != null && releaseYear > 0) {
        final verdict = evaluateYearVerdict(
          title: detailsTitle.isNotEmpty ? detailsTitle : candidate.title,
          description:
              detailsDesc.isNotEmpty ? detailsDesc : candidate.description,
          wantedTitle: wantedTitle,
          releaseYear: releaseYear,
        );
        if (verdict.veto) {
          debugPrint(
            'Travancore: gate-2 year-rejection videoId=${candidate.videoId} '
            'tier=${verdict.tierName} claim=${verdict.winningClaim} '
            'expected=$releaseYear suppressed=${verdict.suppressed}',
          );
          return (
            result: ProviderLoadResult(
              errorMessage: 'Travancore: upload year does not match release year',
              diagnostic:
                  'Travancore: gate-2 year-rejection (${verdict.winningClaim})',
            ),
            score: -1,
          );
        }
      }
    }
    final isOfficial = _officialChannelIds.contains(candidate.channelId);
    if (!isOfficial && details is Map<String, dynamic>) {
      final description = details['shortDescription']?.toString() ?? '';
      final detailsTitle = details['title']?.toString() ?? '';
      final phrase = _matchedBlockedPhrase(
            candidate.title,
            ignoreTitle: wantedTitle,
          ) ??
          (detailsTitle.isNotEmpty
              ? _matchedBlockedPhrase(
                  detailsTitle,
                  ignoreTitle: wantedTitle,
                )
              : null) ??
          (description.isNotEmpty
              ? _matchedDescriptionBlockedPhrase(
                  description,
                  ignoreTitle: wantedTitle,
                )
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
    return null;
  }

  static Future<({ProviderLoadResult result, int score})> _resolveCandidate(
    _YouTubeCandidate candidate, {
    String? wantedTitle,
    int? releaseYear,
    int? runtimeMinutes,
    String? audioLanguage,
    bool skipValidationGates = false,
    http.Client? client,
  }) async {
    final clientDiags = <String>[];
    String formatDiag(String reason) {
      if (clientDiags.isEmpty) return 'Travancore: $reason (${candidate.videoId})';
      return 'Travancore: $reason (${candidate.videoId}) | ${clientDiags.join('; ')}';
    }

    // §4 Step 1: ANDROID 21.26.364 (retry once with visitorData if no formats).
    final android = await _fetchAndroidStep(
      candidate.videoId,
      client: client,
      diagOut: clientDiags,
    );
    var bundle = _PlayerClientBundle(android: android);
    var validated = false;
    final playableAfterAndroid = bundle.firstPlayable;
    if (!skipValidationGates && playableAfterAndroid != null) {
      validated = true;
      final rejected = _validatePlayableCandidate(
        candidate,
        playableAfterAndroid,
        wantedTitle: wantedTitle,
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
      );
      if (rejected != null) return rejected;
    }

    var muxed = _collectProgressiveMp4s(bundle, videoId: candidate.videoId);

    // §4 Step 2: ANDROID reel_item_watch 21.03.36 only if Step 1 had no clean muxed.
    if (muxed.allMuxed.isEmpty) {
      final reel = await _fetchAndroidReelStep(
        candidate.videoId,
        client: client,
        diagOut: clientDiags,
      );
      bundle = bundle.withAndroidReel(reel);
      muxed = _collectProgressiveMp4s(bundle, videoId: candidate.videoId);
      final playableAfterReel = bundle.firstPlayable;
      if (!skipValidationGates && !validated && playableAfterReel != null) {
        validated = true;
        final rejected = _validatePlayableCandidate(
          candidate,
          playableAfterReel,
          wantedTitle: wantedTitle,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
        );
        if (rejected != null) return rejected;
      }
    }

    // §4 Step 3: VISIONOS 1.02 + visitorData for higher-quality adaptive/HLS ladder
    // (and fallback muxed check if steps 1-2 returned none).
    var hls = _extractManifest(
      bundle,
      field: 'hlsManifestUrl',
      order: bundle.hlsOrder,
    );
    var bestAdaptive = _extractBestAdaptive(bundle);
    if ((bestAdaptive == null || bestAdaptive.maxHeight < 1080) &&
        hls == null) {
      final visionOs = await _fetchVisionOsStep(
        candidate.videoId,
        client: client,
        diagOut: clientDiags,
      );
      bundle = bundle.withVisionOs(visionOs);
      final playableAfterVision = bundle.firstPlayable;
      if (!skipValidationGates && !validated && playableAfterVision != null) {
        validated = true;
        final rejected = _validatePlayableCandidate(
          candidate,
          playableAfterVision,
          wantedTitle: wantedTitle,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
        );
        if (rejected != null) return rejected;
      }
      muxed = _collectProgressiveMp4s(bundle, videoId: candidate.videoId);
      hls ??= _extractManifest(
        bundle,
        field: 'hlsManifestUrl',
        order: bundle.hlsOrder,
      );
      bestAdaptive = _extractBestAdaptive(bundle) ?? bestAdaptive;
    }

    final dash = _extractManifest(
      bundle,
      field: 'dashManifestUrl',
      order: bundle.dashOrder,
    );

    final playablePlayer = bundle.firstPlayable;
    if (bundle.allNull) {
      debugPrint(
        'Travancore: resolve ${candidate.videoId} '
        'chosen=none chosenClient=none chosenItag=none chosenHeight=0 '
        'muxedMax=0 adaptivePlayableMax=0 fallbackAvailable=false',
      );
      return (
        result: ProviderLoadResult(
          errorMessage: 'Travancore: YouTube did not answer',
          diagnostic: formatDiag('no-response'),
        ),
        score: -1,
      );
    }
    if (playablePlayer == null) {
      debugPrint(
        'Travancore: resolve ${candidate.videoId} '
        'chosen=none chosenClient=none chosenItag=none chosenHeight=0 '
        'muxedMax=0 adaptivePlayableMax=0 fallbackAvailable=false',
      );
      return (
        result: ProviderLoadResult(
          errorMessage: 'Travancore: this title is not playable on YouTube',
          diagnostic: formatDiag('unplayable'),
        ),
        score: -1,
      );
    }
    final isOfficial = _officialChannelIds.contains(candidate.channelId);
    final details = playablePlayer['videoDetails'];

    final hlsDetails = hls != null
        ? await _manifestLadderDetails(
            hls.url,
            isDash: false,
            userAgent: hls.userAgent,
            client: client,
          )
        : (
            maxHeight: 0,
            heights: const <int>[],
            hlsVariantUrlsByHeight: const <int, String>{},
          );
    final dashDetails = dash != null
        ? await _manifestLadderDetails(
            dash.url,
            isDash: true,
            userAgent: dash.userAgent,
            client: client,
          )
        : (
            maxHeight: 0,
            heights: const <int>[],
            hlsVariantUrlsByHeight: const <int, String>{},
          );
    final ladderHeight = math.max(hlsDetails.maxHeight, dashDetails.maxHeight);
    final adaptivePlayableMax =
        math.max(bestAdaptive?.maxHeight ?? 0, ladderHeight);

    final links = <RegularVideoLinks>[];
    String chosenMode;
    String chosenClient = 'none';
    String chosenItag = 'none';
    var chosenHeight = 0;
    HttpServer? proxyServer;
    _YouTubeStreamSession? proxySession;
    if (client == null) {
      proxyServer = await _ensureMpdServer();
      final safeId =
          candidate.videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final sessionId = '${safeId}_${++_proxySessionSequence}';
      proxySession = _YouTubeStreamSession(
        sessionId: sessionId,
        videoId: candidate.videoId,
        audioLanguage: audioLanguage,
        lastRefreshedAt: DateTime.now(),
      );
    }

    int resolveDurationMs() {
      if (bestAdaptive == null) return candidate.durationSeconds * 1000;
      final detailsLengthSec = details is Map<String, dynamic>
          ? int.tryParse(details['lengthSeconds']?.toString() ?? '')
          : null;
      final streamDurationMs = bestAdaptive.allVideos
          .map((v) => v.approxDurationMs)
          .whereType<int>()
          .firstWhere((d) => d > 0, orElse: () => 0);
      return streamDurationMs > 0
          ? streamDurationMs
          : (bestAdaptive.audio.approxDurationMs ?? 0) > 0
              ? bestAdaptive.audio.approxDurationMs!
              : ((detailsLengthSec ?? candidate.durationSeconds) * 1000);
    }

    Map<String, String>? registerAdaptiveTracks(
      List<_AdaptiveVideoStream> videos,
      _AdaptiveAudioStream audio,
    ) {
      if (proxyServer == null || proxySession == null) return null;
      final overrides = <String, String>{};
      for (final video in videos) {
        final trackId = 'v_${video.id}';
        proxySession.dashTracks[trackId] = _DashProxyTrack(
          url: video.url,
          userAgent: bestAdaptive!.userAgent,
          mimeType: video.mimeType,
          height: video.height,
        );
        overrides[trackId] =
            'http://127.0.0.1:${proxyServer.port}/seg/${proxySession.sessionId}/$trackId';
      }
      final audioTrackId = 'a_${audio.id}';
      proxySession.dashTracks[audioTrackId] = _DashProxyTrack(
        url: audio.url,
        userAgent: bestAdaptive!.userAgent,
        mimeType: audio.mimeType,
        height: 0,
      );
      overrides[audioTrackId] =
          'http://127.0.0.1:${proxyServer.port}/seg/${proxySession.sessionId}/$audioTrackId';
      return overrides;
    }

    Future<void> appendAdaptiveHeights(Set<int> excludeHeights) async {
      final emittedHeights = <int>{...excludeHeights};
      if (bestAdaptive != null) {
        final durationMs = resolveDurationMs();
        final adaptiveUserAgent = bestAdaptive.userAgent;
        for (final video in bestAdaptive.allVideos) {
          if (!emittedHeights.add(video.height)) continue;
          final audioForVideo = video.mimeType == 'video/mp4'
              ? (bestAdaptive.mp4Audio ?? bestAdaptive.audio)
              : bestAdaptive.audio;
          final baseUrlOverrides =
              registerAdaptiveTracks([video], audioForVideo);
          final mpdXml = _buildDashMpd(
            videos: [video],
            audio: audioForVideo,
            durationMs: durationMs,
            audioLanguage: audioLanguage,
            baseUrlOverrides: baseUrlOverrides,
          );
          final mpdUrl = await _registerMpdManifest(
            '${candidate.videoId}_${video.height}',
            mpdXml,
          );
          links.add(RegularVideoLinks(
            url: mpdUrl,
            quality: '${video.height}p',
            isM3U8: false,
            isDash: true,
            headers: {'User-Agent': adaptiveUserAgent},
          ));
          if (proxySession != null) {
            proxySession.registeredOriginalUrls.add(mpdUrl);
          }
          _rememberVideoUrl(
            mpdUrl,
            candidate.videoId,
            audioLanguage,
            codecs: video.codecs,
            mimeType: video.mimeType,
            height: video.height,
            isAvc1: video.isAvc1,
          );
        }
      }
      if (hls != null && hlsDetails.heights.isNotEmpty) {
        if (proxySession != null) {
          proxySession.hlsUrl = hls.url;
          proxySession.hlsUserAgent = hls.userAgent;
        }
        for (final h in hlsDetails.heights) {
          if (!emittedHeights.add(h)) continue;
          final perHeightUrl = proxyServer != null && proxySession != null
              ? 'http://127.0.0.1:${proxyServer.port}/hls/${proxySession.sessionId}/height/$h.m3u8'
              : (hlsDetails.hlsVariantUrlsByHeight[h] ?? hls.url);
          links.add(RegularVideoLinks(
            url: perHeightUrl,
            quality: '${h}p',
            isM3U8: true,
            headers: {'User-Agent': hls.userAgent},
          ));
          if (proxySession != null) {
            proxySession.registeredOriginalUrls.add(perHeightUrl);
          }
          _rememberVideoUrl(
            perHeightUrl,
            candidate.videoId,
            audioLanguage,
            codecs: 'avc1',
            mimeType: 'application/x-mpegurl',
            height: h,
            isAvc1: true,
          );
        }
      } else if (bestAdaptive == null &&
          dash != null &&
          dashDetails.maxHeight > 0 &&
          emittedHeights.add(dashDetails.maxHeight)) {
        links.add(RegularVideoLinks(
          url: dash.url,
          quality: '${dashDetails.maxHeight}p',
          isM3U8: false,
          isDash: true,
          headers: {'User-Agent': dash.userAgent},
        ));
        _rememberVideoUrl(dash.url, candidate.videoId, audioLanguage);
      }
    }

    if (muxed.allMuxed.isNotEmpty) {
      chosenMode = 'muxed';
      final defaultMuxed = muxed.defaultMuxed ?? muxed.allMuxed.first;
      chosenClient = defaultMuxed.clientName;
      chosenItag = defaultMuxed.itag;
      chosenHeight = defaultMuxed.height;
      final muxedHeights = <int>{};
      for (final stream in muxed.allMuxed) {
        muxedHeights.add(stream.height);
        links.add(RegularVideoLinks(
          url: stream.url,
          quality: stream.label,
          isM3U8: false,
          headers: {'User-Agent': stream.userAgent},
        ));
        if (proxySession != null) {
          proxySession.muxedStreams[stream.itag] = stream;
          _urlToProxyPath[stream.url] =
              '/muxed/${proxySession.sessionId}/${stream.itag}.mp4';
          proxySession.registeredOriginalUrls.add(stream.url);
        }
        _rememberVideoUrl(
          stream.url,
          candidate.videoId,
          audioLanguage,
          codecs: 'avc1',
          mimeType: 'video/mp4',
          height: stream.height,
          isAvc1: true,
        );
      }
      await appendAdaptiveHeights(muxedHeights);
    } else {
      await appendAdaptiveHeights(<int>{});
      if (links.isNotEmpty) {
        chosenMode = 'mpd';
        if (bestAdaptive != null) {
          chosenClient = bestAdaptive.clientName;
          chosenItag = bestAdaptive.allVideos.first.id;
          chosenHeight = bestAdaptive.allVideos.first.height;
        } else if (hls != null) {
          chosenClient = hls.clientName;
          chosenItag = 'hls';
          chosenHeight = hlsDetails.maxHeight;
        } else if (dash != null) {
          chosenClient = dash.clientName;
          chosenItag = 'dash';
          chosenHeight = dashDetails.maxHeight;
        }
      } else {
        debugPrint(
          'Travancore: resolve ${candidate.videoId} '
          'chosen=none chosenClient=none chosenItag=none chosenHeight=0 '
          'muxedMax=0 adaptivePlayableMax=$adaptivePlayableMax '
          'fallbackAvailable=false',
        );
        return (
          result: ProviderLoadResult(
            errorMessage: 'Travancore: no playable streams found',
            diagnostic: formatDiag('no-playable-streams'),
          ),
          score: -1,
        );
      }
    }

    if (proxySession != null) {
      _storeSession(proxySession);
    }

    final subtitles = <RegularSubtitleLinks>[];
    List? captionTracks;
    var captionUserAgent = _androidUserAgent;
    for (final (cp, ua, _) in bundle.allClients) {
      final tracks = cp?['captions']?['playerCaptionsTracklistRenderer']
          ?['captionTracks'];
      if (tracks is List && tracks.isNotEmpty) {
        captionTracks = tracks;
        captionUserAgent = ua;
        break;
      }
    }
    if (captionTracks != null) {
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
          headers: {'User-Agent': captionUserAgent},
        ));
      }
    }

    final fallbackAvailable = muxed.allMuxed.isNotEmpty;
    debugPrint(
      'Travancore: resolve ${candidate.videoId} '
      'chosen=$chosenMode chosenClient=$chosenClient '
      'chosenItag=$chosenItag chosenHeight=$chosenHeight '
      'muxedMax=${muxed.muxedMaxHeight} '
      'adaptivePlayableMax=$adaptivePlayableMax '
      'fallbackAvailable=$fallbackAvailable',
    );
    final detailsMap = playablePlayer['videoDetails'];
    final dTitle = detailsMap is Map<String, dynamic>
        ? (detailsMap['title']?.toString() ?? '')
        : '';
    final dDesc = detailsMap is Map<String, dynamic>
        ? (detailsMap['shortDescription']?.toString() ?? '')
        : '';
    final finalVerdict = (releaseYear != null && releaseYear > 0)
        ? evaluateYearVerdict(
            title: dTitle.isNotEmpty ? dTitle : candidate.title,
            description: dDesc.isNotEmpty ? dDesc : candidate.description,
            wantedTitle: wantedTitle,
            releaseYear: releaseYear,
          )
        : (
            tierRank: 2,
            tierName: 'unknown',
            veto: false,
            winningClaim: 'none',
            suppressed: const <String>{},
          );
    final supTag = finalVerdict.suppressed.isNotEmpty
        ? ' sup=${finalVerdict.suppressed.join(',')}'
        : '';
    final score = (muxed.allMuxed.isNotEmpty ? 1 : 0) * 1000000000 +
        muxed.muxedMaxHeight * 1000000 +
        adaptivePlayableMax * 100 +
        (isOfficial ? 10 : 0) +
        (muxed.allMuxed.isNotEmpty
            ? 3
            : hls != null
                ? 2
                : 1);
    return (
      result: ProviderLoadResult(
        success: true,
        videoLinks: links,
        subtitleLinks: subtitles,
        diagnostic:
            '${finalVerdict.tierName}:${finalVerdict.winningClaim}$supTag',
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
  static Future<List<R>> _mapBounded<T, R>(
    List<T> items,
    int concurrency,
    Future<R> Function(T item) task,
  ) async {
    if (items.isEmpty) return <R>[];
    final results = List<R?>.filled(items.length, null);
    var nextIndex = 0;
    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= items.length) return;
        results[index] = await task(items[index]);
      }
    }

    final workerCount = math.min(concurrency, items.length);
    await Future.wait([
      for (var i = 0; i < workerCount; i++) worker(),
    ]);
    return results.cast<R>();
  }

  static int _tierRankFromDiag(String? diag) {
    final d = diag ?? '';
    if (d.startsWith('exactStrong:')) return 5;
    if (d.startsWith('exactWeak:')) return 4;
    if (d.startsWith('nearOne:')) return 3;
    if (d.startsWith('unknown:')) return 2;
    if (d.startsWith('nearTwo:') || d.startsWith('conflictDemoted:')) return 1;
    return 2;
  }

  static Future<ProviderLoadResult> _resolveBestPlayable(
    Iterable<_YouTubeCandidate> candidates, {
    String? wantedTitle,
    int? releaseYear,
    int? runtimeMinutes,
    String? audioLanguage,
    http.Client? client,
  }) async {
    var lastError = 'Travancore: no full-movie match found on YouTube';
    String? lastDiag;
    ProviderLoadResult? best;
    var bestTierRank = -1;
    var bestScore = -1;
    String? bestVideoId;
    for (final candidate in candidates) {
      final resolved = await _resolveCandidate(
        candidate,
        wantedTitle: wantedTitle,
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
        audioLanguage: audioLanguage,
        client: client,
      );
      final result = resolved.result;
      if (result.success && result.videoLinks?.isNotEmpty == true) {
        final tierRank = _tierRankFromDiag(result.diagnostic);
        debugPrint(
          'Travancore: try ${candidate.videoId} tier=$tierRank score=${resolved.score} (${result.diagnostic})',
        );
        final isBetter = best == null ||
            tierRank > bestTierRank ||
            (tierRank == bestTierRank && resolved.score > bestScore);
        if (isBetter) {
          best = result;
          bestTierRank = tierRank;
          bestScore = resolved.score;
          bestVideoId = candidate.videoId;
        }
        final bestHasMuxed = bestScore >= 1000000000;
        final bestAdaptiveH = (bestScore % 1000000) ~/ 100;
        // Early-stop 1080p only for exact/±1 tier so unknown-1080p never beats exact-360p.
        if (bestTierRank >= 3 && bestHasMuxed && bestAdaptiveH >= 1080) {
          debugPrint(
            'Travancore: chose $bestVideoId score=$bestScore tier=$bestTierRank (${best?.diagnostic})',
          );
          return best!;
        }
      } else {
        debugPrint(
          'Travancore: try ${candidate.videoId} failed: '
          '${result.errorMessage}',
        );
        lastError = result.errorMessage ?? lastError;
        if (result.diagnostic?.trim().isNotEmpty == true) {
          lastDiag = result.diagnostic;
        }
      }
    }
    if (best != null) {
      debugPrint(
        'Travancore: chose $bestVideoId score=$bestScore tier=$bestTierRank (${best.diagnostic})',
      );
      return best;
    }
    return ProviderLoadResult(
      errorMessage: lastError,
      diagnostic: lastDiag ?? lastError,
    );
  }

  static Future<ProviderLoadResult> loadMovie({
    required int tmdbId,
    String? title,
    int? releaseYear,
    int? runtimeMinutes,
    String? originalLanguage,
    http.Client? client,
  }) async {
    final wantedTitle = title?.trim() ?? '';
    if (wantedTitle.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Travancore: title is required for search',
        diagnostic: 'Travancore: missing title',
      );
    }
    try {
      final mappedOriginal = normalizeLanguageName(originalLanguage);
      final hasYear = releaseYear != null && releaseYear > 0;
      final queries = <String>[];
      void addQuery(String query) {
        final normalized = query.trim();
        if (normalized.isNotEmpty && !queries.contains(normalized)) {
          queries.add(normalized);
        }
      }

      if (hasYear) {
        addQuery('$wantedTitle $releaseYear full movie');
        for (final language in languageNames) {
          addQuery('$wantedTitle $language $releaseYear full movie');
        }
      } else {
        if (mappedOriginal != null) {
          addQuery('$wantedTitle $mappedOriginal full movie');
        }
        addQuery('$wantedTitle full movie');
        for (final language in languageNames) {
          addQuery('$wantedTitle $language full movie');
        }
      }

      final responses = await _mapBounded<String, Map<String, dynamic>?>(
        queries,
        6,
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
      );
      if (responses.every((response) => response == null)) {
        return const ProviderLoadResult(
          errorMessage: 'Travancore: YouTube search did not answer',
          diagnostic: 'Travancore: search no-response',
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
        releaseYear: releaseYear,
        runtimeMinutes: runtimeMinutes,
        originalLanguage: mappedOriginal,
      );
      if (ranked.isEmpty) {
        return ProviderLoadResult(
          errorMessage: 'Travancore: no full-movie match found on YouTube',
          diagnostic: 'Travancore: search no-match (raw=${merged.length})',
        );
      }

      // Group passing uploads by detected audio language. Unlabelled
      // uploads take the TMDB original language when known, and the
      // original language is always placed at index 0.
      final groups = <String, List<_YouTubeCandidate>>{};
      for (final candidate in ranked) {
        final lang = _detectLanguage(
          candidate,
          originalLanguage: mappedOriginal,
        );
        groups.putIfAbsent(lang, () => []).add(candidate);
      }
      final orderedEntries = <MapEntry<String, List<_YouTubeCandidate>>>[];
      if (mappedOriginal != null && groups.containsKey(mappedOriginal)) {
        orderedEntries.add(MapEntry(mappedOriginal, groups[mappedOriginal]!));
      }
      for (final entry in groups.entries) {
        if (entry.key != mappedOriginal) {
          orderedEntries.add(entry);
        }
      }
      final entries = orderedEntries.take(_maxLanguages).toList();
      final primaryLanguage = entries.first.key;
      debugPrint(
        'Travancore: ${entries.length} languages, primary $primaryLanguage '
        'candidates: ${entries.first.value.take(8).map((c) => '${c.videoId}(${c.durationSeconds}s)').join(', ')}',
      );

      final deepCapLanguages = <String>{
        ...entries.take(2).map((e) => e.key),
        if (mappedOriginal != null) mappedOriginal,
        ..._priorityDubLanguages,
      };
      final results =
          await _mapBounded<MapEntry<String, List<_YouTubeCandidate>>,
              ProviderLoadResult>(
        entries,
        4,
        (entry) => _resolveBestPlayable(
          entry.value.take(
            deepCapLanguages.contains(entry.key)
                ? _maxResolveAttempts
                : _maxOtherLanguageAttempts,
          ),
          wantedTitle: wantedTitle,
          releaseYear: releaseYear,
          runtimeMinutes: runtimeMinutes,
          audioLanguage: entry.key,
          client: client,
        ),
      );

      var lastError = 'Travancore: no full-movie match found on YouTube';
      String? lastDiag;
      final playable = <(String, ProviderLoadResult)>[];
      for (var i = 0; i < entries.length; i++) {
        final result = results[i];
        if (result.success && result.videoLinks?.isNotEmpty == true) {
          playable.add((entries[i].key, result));
        } else {
          debugPrint(
            'Travancore: dropped language ${entries[i].key}: '
            '${result.errorMessage ?? lastError}',
          );
          lastError = result.errorMessage ?? lastError;
          if (result.diagnostic?.trim().isNotEmpty == true) {
            lastDiag = result.diagnostic;
          }
        }
      }
      if (playable.isEmpty) {
        return ProviderLoadResult(
          errorMessage: lastError,
          diagnostic: lastDiag ?? lastError,
        );
      }
      if (mappedOriginal != null) {
        final origIdx =
            playable.indexWhere((entry) => entry.$1 == mappedOriginal);
        if (origIdx > 0) {
          playable.insert(0, playable.removeAt(origIdx));
        }
      }
      // Preserve unlabelled links only for legacy callers without
      // originalLanguage when a single language is returned.
      if (playable.length == 1 && mappedOriginal == null) {
        return playable.first.$2;
      }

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
      final verdictSummary = playable
          .map((e) => '${e.$1}(${e.$2.diagnostic ?? 'ok'})')
          .join(', ');
      debugPrint(
        'Travancore: ${playable.length} language versions: '
        '${playable.map((entry) => entry.$1).join(', ')} [$verdictSummary]',
      );
      if (links.isNotEmpty) {
        final firstHost = Uri.tryParse(links.first.url ?? '')?.host ?? 'unknown';
        debugPrint(
          '[TravancoreDiag] resolve ok tmdb=$tmdbId links=${links.length} '
          'firstHost=$firstHost isDash=${links.first.isDash} '
          'isM3U8=${links.first.isM3U8}',
        );
      }
      return ProviderLoadResult(
        success: true,
        videoLinks: links,
        subtitleLinks: playable.first.$2.subtitleLinks,
        diagnostic: 'Travancore: langs=[$verdictSummary]',
      );
    } catch (error) {
      debugPrint('[TravancoreDiag] resolve exception tmdb=$tmdbId err=${error.runtimeType}');
      return ProviderLoadResult(
        errorMessage: 'Travancore: $error',
        diagnostic: 'Travancore: resolve exception ${error.runtimeType}',
      );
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

class _AdaptiveVideoStream {
  const _AdaptiveVideoStream({
    required this.id,
    required this.url,
    required this.mimeType,
    required this.codecs,
    required this.isAvc1,
    required this.width,
    required this.height,
    required this.fps,
    required this.bitrate,
    required this.initRange,
    required this.indexRange,
    this.approxDurationMs,
  });

  final String id;
  final String url;
  final String mimeType;
  final String codecs;
  final bool isAvc1;
  final int width;
  final int height;
  final int fps;
  final int bitrate;
  final String initRange;
  final String indexRange;
  final int? approxDurationMs;
}

class _AdaptiveAudioStream {
  const _AdaptiveAudioStream({
    required this.id,
    required this.url,
    required this.mimeType,
    required this.codecs,
    required this.bitrate,
    required this.isDefault,
    required this.initRange,
    required this.indexRange,
    this.sampleRate,
    this.channels,
    this.approxDurationMs,
  });

  final String id;
  final String url;
  final String mimeType;
  final String codecs;
  final int bitrate;
  final bool isDefault;
  final String initRange;
  final String indexRange;
  final int? sampleRate;
  final int? channels;
  final int? approxDurationMs;
}

class _PlayerClientBundle {
  const _PlayerClientBundle({
    required this.android,
    this.androidReel,
    this.visionOs,
  });

  final Map<String, dynamic>? android;
  final Map<String, dynamic>? androidReel;
  final Map<String, dynamic>? visionOs;

  bool get allNull =>
      android == null && androidReel == null && visionOs == null;

  Map<String, dynamic>? get firstPlayable {
    if (YouTube._isPlayableResponse(android)) return android;
    if (YouTube._isPlayableResponse(androidReel)) return androidReel;
    if (YouTube._isPlayableResponse(visionOs)) return visionOs;
    return null;
  }

  List<(Map<String, dynamic>?, String, String)> get allClients => [
        (android, YouTube._androidUserAgent, 'ANDROID'),
        if (androidReel != null)
          (androidReel, YouTube._androidReelUserAgent, 'ANDROID_REEL'),
        if (visionOs != null)
          (visionOs, YouTube._visionOsUserAgent, 'VISIONOS'),
      ];

  List<(Map<String, dynamic>?, String, String)> get hlsOrder => [
        if (visionOs != null)
          (visionOs, YouTube._visionOsUserAgent, 'VISIONOS'),
        (android, YouTube._androidUserAgent, 'ANDROID'),
        if (androidReel != null)
          (androidReel, YouTube._androidReelUserAgent, 'ANDROID_REEL'),
      ];

  List<(Map<String, dynamic>?, String, String)> get dashOrder => [
        if (visionOs != null)
          (visionOs, YouTube._visionOsUserAgent, 'VISIONOS'),
        (android, YouTube._androidUserAgent, 'ANDROID'),
        if (androidReel != null)
          (androidReel, YouTube._androidReelUserAgent, 'ANDROID_REEL'),
      ];

  _PlayerClientBundle withAndroidReel(Map<String, dynamic>? reel) =>
      _PlayerClientBundle(
        android: android,
        androidReel: reel,
        visionOs: visionOs,
      );

  _PlayerClientBundle withVisionOs(Map<String, dynamic>? vision) =>
      _PlayerClientBundle(
        android: android,
        androidReel: androidReel,
        visionOs: vision,
      );
}

class _ProgressiveMp4Stream {
  const _ProgressiveMp4Stream({
    required this.itag,
    required this.height,
    required this.url,
    required this.label,
    required this.userAgent,
    required this.clientName,
    this.audioIsDefault = false,
    this.hasOriginalTrackName = false,
    this.isDrc = false,
  });

  final String itag;
  final int height;
  final String url;
  final String label;
  final String userAgent;
  final String clientName;
  final bool audioIsDefault;
  final bool hasOriginalTrackName;
  final bool isDrc;
}

class _DashProxyTrack {
  const _DashProxyTrack({
    required this.url,
    required this.userAgent,
    required this.mimeType,
    required this.height,
  });

  final String url;
  final String userAgent;
  final String mimeType;
  final int height;
}

class _YouTubeStreamSession {
  _YouTubeStreamSession({
    required this.sessionId,
    required this.videoId,
    required this.audioLanguage,
    required this.lastRefreshedAt,
  });

  final String sessionId;
  final String videoId;
  final String? audioLanguage;
  DateTime lastRefreshedAt;
  Future<bool>? inFlightRefresh;
  final Map<String, _DashProxyTrack> dashTracks = <String, _DashProxyTrack>{};
  final Map<String, _ProgressiveMp4Stream> muxedStreams =
      <String, _ProgressiveMp4Stream>{};
  String hlsUrl = '';
  String hlsUserAgent = '';
  final Map<String, String> hlsVariantUrls = <String, String>{};
  final Map<String, String> hlsSegmentUrls = <String, String>{};
  final List<String> registeredOriginalUrls = <String>[];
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
