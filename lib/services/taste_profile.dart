import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/media_item.dart';
import '../catalog/regional_language.dart';
import '../catalog/watch_history.dart';
import '../models/movie.dart';
import '../models/recently_watched.dart';
import '../models/tv.dart';

/// Language choices for the "Top 10 in India Today" shelf, in the exact
/// order shown in the JioHotstar reference screenshot.
class IndiaTopTenLanguage {
  const IndiaTopTenLanguage(this.code, this.name);

  final String code;
  final String name;
}

const List<IndiaTopTenLanguage> kIndiaTopTenLanguages = <IndiaTopTenLanguage>[
  IndiaTopTenLanguage('ml', 'Malayalam'),
  IndiaTopTenLanguage('en', 'English'),
  IndiaTopTenLanguage('ta', 'Tamil'),
  IndiaTopTenLanguage('hi', 'Hindi'),
  IndiaTopTenLanguage('te', 'Telugu'),
  IndiaTopTenLanguage('bn', 'Bengali'),
  IndiaTopTenLanguage('mr', 'Marathi'),
  IndiaTopTenLanguage('kn', 'Kannada'),
  IndiaTopTenLanguage('ja', 'Japanese'),
  IndiaTopTenLanguage('ko', 'Korean'),
];

/// Cached language & genre metadata for a watched/saved title so local rows
/// that lack `original_language` or `genre_ids` (such as legacy SQLite
/// Continue Watching rows) still feed the local taste profile.
class TasteMeta {
  const TasteMeta({
    this.originalLanguage,
    this.genreIds = const <int>[],
  });

  final String? originalLanguage;
  final List<int> genreIds;

  bool get isEmpty =>
      (originalLanguage == null || originalLanguage!.trim().isEmpty) &&
      genreIds.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        if (originalLanguage != null && originalLanguage!.trim().isNotEmpty)
          'l': originalLanguage!.trim().toLowerCase(),
        if (genreIds.isNotEmpty) 'g': genreIds,
      };

  static TasteMeta? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final lang = raw['l']?.toString().trim().toLowerCase();
    final rawGenres = raw['g'];
    final genres = rawGenres is List
        ? rawGenres.whereType<num>().map((e) => e.toInt()).toList(growable: false)
        : const <int>[];
    final meta = TasteMeta(
      originalLanguage: (lang == null || lang.isEmpty) ? null : lang,
      genreIds: genres,
    );
    return meta.isEmpty ? null : meta;
  }
}

/// Pure local snapshot of a user's viewing taste. Never leaves the device.
class TasteProfile {
  const TasteProfile({
    this.languageWeights = const <String, double>{},
    this.genreWeights = const <int, double>{},
    this.watchedKeys = const <String>{},
  });

  static const empty = TasteProfile();

  /// Normalized-or-raw positive scores keyed by ISO 639-1 `original_language`.
  final Map<String, double> languageWeights;

  /// Positive scores keyed by TMDB genre id.
  final Map<int, double> genreWeights;

  /// Stable title keys (`movie:<id>`, `series:<id>`) that should be excluded
  /// from the "For You" row because the user is already watching or finished
  /// them.
  final Set<String> watchedKeys;

  bool get hasProfile =>
      languageWeights.isNotEmpty || genreWeights.isNotEmpty;

  /// Top original language codes sorted highest weight first.
  List<String> get topLanguages {
    final entries = languageWeights.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.map((e) => e.key).toList(growable: false);
  }

  /// Top TMDB genre ids sorted highest weight first.
  List<int> get topGenres {
    final entries = genreWeights.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.map((e) => e.key).toList(growable: false);
  }

  String? get topLanguage => topLanguages.firstOrNull;

  /// Default chip for "Top 10 in India Today": the user's highest-weighted
  /// language that appears in [kIndiaTopTenLanguages], else Malayalam.
  String get defaultIndiaTopTenLanguage {
    final allowed = <String>{
      for (final lang in kIndiaTopTenLanguages) lang.code,
    };
    for (final code in topLanguages) {
      if (allowed.contains(code)) return code;
    }
    return kIndiaTopTenLanguages.first.code;
  }

  /// Orders [languages] by the user's language weights (highest first),
  /// keeping original order on ties / cold start.
  List<RegionalLanguage> orderRegionalLanguages([
    List<RegionalLanguage> languages = RegionalLanguage.values,
  ]) {
    if (languageWeights.isEmpty) return List<RegionalLanguage>.of(languages);
    final indexed = <(int, RegionalLanguage, double)>[
      for (var i = 0; i < languages.length; i++)
        (i, languages[i], languageWeights[languages[i].code] ?? 0.0),
    ]..sort((a, b) {
        final cmp = b.$3.compareTo(a.$3);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
    return indexed.map((e) => e.$2).toList(growable: false);
  }

  /// Computes a taste profile strictly from local stores.
  ///
  /// Recency weighting: items are sorted newest-first per bucket and weighted
  /// with exponential decay (`0.88^index`), with active Continue Watching
  /// weighed slightly higher than watchlist items.
  static TasteProfile compute({
    List<RecentMovie> recentMovies = const <RecentMovie>[],
    List<RecentEpisode> recentEpisodes = const <RecentEpisode>[],
    List<WatchHistoryEntry> watchHistory = const <WatchHistoryEntry>[],
    List<Movie> bookmarkedMovies = const <Movie>[],
    List<TV> bookmarkedSeries = const <TV>[],
    Map<String, TasteMeta> metadata = const <String, TasteMeta>{},
  }) {
    final langScores = <String, double>{};
    final genreScores = <int, double>{};
    final watched = <String>{};

    void addScore(String key, double weight, {String? lang, List<int>? genres}) {
      final cached = metadata[key];
      final effectiveLang = (lang?.trim().isNotEmpty ?? false)
          ? lang!.trim().toLowerCase()
          : cached?.originalLanguage;
      final effectiveGenres =
          (genres != null && genres.isNotEmpty) ? genres : cached?.genreIds;

      if (effectiveLang != null && effectiveLang.isNotEmpty) {
        langScores[effectiveLang] =
            (langScores[effectiveLang] ?? 0.0) + weight;
      }
      if (effectiveGenres != null) {
        for (final id in effectiveGenres) {
          if (id > 0) {
            genreScores[id] = (genreScores[id] ?? 0.0) + weight;
          }
        }
      }
    }

    double decay(int index, double base) =>
        base * math.pow(0.88, index.clamp(0, 20)).toDouble();

    // 1. In-progress movies (newest first).
    final activeMovies = recentMovies.where((m) => !m.isDeleted && m.id != null).toList()
      ..sort((a, b) => (b.dateTime ?? '').compareTo(a.dateTime ?? ''));
    for (var i = 0; i < activeMovies.length; i++) {
      final m = activeMovies[i];
      final key = 'movie:${m.id}';
      watched.add(key);
      addScore(key, decay(i, 3.0));
    }

    // 2. In-progress episodes (newest first; deduplicated per series).
    final activeEpisodes = recentEpisodes
        .where((e) => !e.isDeleted && e.seriesId != null)
        .toList()
      ..sort((a, b) => (b.dateTime ?? '').compareTo(a.dateTime ?? ''));
    final seenSeries = <int>{};
    var seriesRank = 0;
    for (final e in activeEpisodes) {
      if (!seenSeries.add(e.seriesId!)) continue;
      final key = 'series:${e.seriesId}';
      watched.add(key);
      addScore(key, decay(seriesRank++, 3.0));
    }

    // 3. Watch history (already newest-first).
    for (var i = 0; i < watchHistory.length; i++) {
      final entry = watchHistory[i];
      final prefix =
          entry.kind == WatchHistoryKind.movie ? 'movie' : 'series';
      final key = '$prefix:${entry.contentId}';
      watched.add(key);
      addScore(key, decay(i, 2.2));
    }

    // 4. Bookmarks / watchlist (newest first).
    final savedMovies = List<Movie>.of(bookmarkedMovies)
      ..sort((a, b) => (b.dateAdded ?? '').compareTo(a.dateAdded ?? ''));
    for (var i = 0; i < savedMovies.length; i++) {
      final m = savedMovies[i];
      if (m.id == null) continue;
      addScore(
        'movie:${m.id}',
        decay(i, 1.5),
        lang: m.originalLanguage,
        genres: m.genreIds,
      );
    }
    final savedTv = List<TV>.of(bookmarkedSeries)
      ..sort((a, b) => (b.dateAdded ?? '').compareTo(a.dateAdded ?? ''));
    for (var i = 0; i < savedTv.length; i++) {
      final t = savedTv[i];
      if (t.id == null) continue;
      addScore(
        'series:${t.id}',
        decay(i, 1.5),
        lang: t.originalLanguage,
        genres: t.genreIds,
      );
    }

    return TasteProfile(
      languageWeights: Map<String, double>.unmodifiable(langScores),
      genreWeights: Map<int, double>.unmodifiable(genreScores),
      watchedKeys: Set<String>.unmodifiable(watched),
    );
  }
}

/// Device-local metadata cache & notifier for [TasteProfile].
/// No analytics, no network uploads, no account required.
class TasteProfileService extends ChangeNotifier {
  TasteProfileService._();

  static final TasteProfileService instance = TasteProfileService._();

  static const _prefsKey = 'taste_profile_meta_v1';
  static const _profilePrefsKey = 'taste_profile_cached_v1';
  static const _maxEntries = 200;

  final Map<String, TasteMeta> _metadata = <String, TasteMeta>{};
  TasteProfile _profile = TasteProfile.empty;
  String? _lastSignature;
  int _metaVersion = 0;
  bool _loaded = false;
  bool lastWasCacheHit = false;

  TasteProfile get profile => _profile;
  Map<String, TasteMeta> get metadata =>
      Map<String, TasteMeta>.unmodifiable(_metadata);

  Future<void> ensureLoaded([SharedPreferences? prefs]) async {
    if (_loaded) return;
    _loaded = true;
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final raw = store.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final meta = TasteMeta.fromJson(entry.value);
            if (meta != null) {
              _metadata[entry.key.toString()] = meta;
            }
          }
        }
      }
      final cachedRaw = store.getString(_profilePrefsKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final decoded = jsonDecode(cachedRaw);
        if (decoded is Map<String, dynamic>) {
          final langs = <String, double>{};
          final rawLangs = decoded['l'];
          if (rawLangs is Map) {
            for (final e in rawLangs.entries) {
              final v = e.value;
              if (v is num) langs[e.key.toString()] = v.toDouble();
            }
          }
          final genres = <int, double>{};
          final rawGenres = decoded['g'];
          if (rawGenres is Map) {
            for (final e in rawGenres.entries) {
              final k = int.tryParse(e.key.toString());
              final v = e.value;
              if (k != null && v is num) genres[k] = v.toDouble();
            }
          }
          final watched = decoded['w'] is List
              ? (decoded['w'] as List).map((e) => e.toString()).toSet()
              : <String>{};
          final sig = decoded['s']?.toString();
          _profile = TasteProfile(
            languageWeights: Map<String, double>.unmodifiable(langs),
            genreWeights: Map<int, double>.unmodifiable(genres),
            watchedKeys: Set<String>.unmodifiable(watched),
          );
          if (sig != null && sig.isNotEmpty) _lastSignature = sig;
        }
      }
    } catch (_) {
      // Corrupt/missing cache falls back cleanly to empty metadata.
    }
  }

  /// Records language/genre metadata for a title locally (e.g. when playback
  /// starts or details finish loading) and notifies listeners so Home's
  /// profile updates after playback.
  Future<void> recordMetadata({
    required MediaKind kind,
    required int id,
    String? originalLanguage,
    List<int>? genreIds,
    SharedPreferences? prefs,
  }) async {
    if (id <= 0) return;
    final meta = TasteMeta(
      originalLanguage: originalLanguage,
      genreIds: genreIds ?? const <int>[],
    );
    if (meta.isEmpty) return;
    await ensureLoaded(prefs);
    final key = '${kind.name}:$id';
    final existing = _metadata[key];
    final merged = TasteMeta(
      originalLanguage: meta.originalLanguage ?? existing?.originalLanguage,
      genreIds: meta.genreIds.isNotEmpty
          ? meta.genreIds
          : (existing?.genreIds ?? const <int>[]),
    );
    _metadata.remove(key);
    _metadata[key] = merged;
    _metaVersion++;
    while (_metadata.length > _maxEntries) {
      _metadata.remove(_metadata.keys.first);
    }
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      await store.setString(
        _prefsKey,
        jsonEncode({
          for (final entry in _metadata.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {}
    notifyListeners();
  }

  String _computeSignature({
    required List<RecentMovie> recentMovies,
    required List<RecentEpisode> recentEpisodes,
    required List<WatchHistoryEntry> watchHistory,
    required List<Movie> bookmarkedMovies,
    required List<TV> bookmarkedSeries,
  }) {
    final buf = StringBuffer()
      ..write('mv=$_metaVersion|')
      ..write('rm=${recentMovies.length}:')
      ..write(recentMovies.isNotEmpty ? '${recentMovies.first.id}:${recentMovies.first.dateTime}' : '')
      ..write('|re=${recentEpisodes.length}:')
      ..write(recentEpisodes.isNotEmpty ? '${recentEpisodes.first.seriesId}:${recentEpisodes.first.dateTime}' : '')
      ..write('|wh=${watchHistory.length}:')
      ..write(watchHistory.isNotEmpty ? '${watchHistory.first.kind.name}:${watchHistory.first.contentId}' : '')
      ..write('|bm=${bookmarkedMovies.length}:')
      ..write(bookmarkedMovies.isNotEmpty ? '${bookmarkedMovies.first.id}:${bookmarkedMovies.first.dateAdded}' : '')
      ..write('|bt=${bookmarkedSeries.length}:')
      ..write(bookmarkedSeries.isNotEmpty ? '${bookmarkedSeries.first.id}:${bookmarkedSeries.first.dateAdded}' : '');
    return buf.toString();
  }

  void _persistProfile(TasteProfile profile, String signature) {
    SharedPreferences.getInstance().then((store) {
      store.setString(
        _profilePrefsKey,
        jsonEncode(<String, Object?>{
          's': signature,
          'l': profile.languageWeights,
          'g': <String, double>{
            for (final e in profile.genreWeights.entries) '${e.key}': e.value,
          },
          'w': profile.watchedKeys.toList(growable: false),
        }),
      );
    }).catchError((Object _) {});
  }

  /// Cached recompute (Beta 158 Fix 6): returns the cached profile immediately
  /// if local viewing history/bookmarks/metadata have not changed.
  TasteProfile recomputeIfChanged({
    List<RecentMovie> recentMovies = const <RecentMovie>[],
    List<RecentEpisode> recentEpisodes = const <RecentEpisode>[],
    List<WatchHistoryEntry> watchHistory = const <WatchHistoryEntry>[],
    List<Movie> bookmarkedMovies = const <Movie>[],
    List<TV> bookmarkedSeries = const <TV>[],
  }) {
    final sig = _computeSignature(
      recentMovies: recentMovies,
      recentEpisodes: recentEpisodes,
      watchHistory: watchHistory,
      bookmarkedMovies: bookmarkedMovies,
      bookmarkedSeries: bookmarkedSeries,
    );
    if (sig == _lastSignature) {
      lastWasCacheHit = true;
      return _profile;
    }
    lastWasCacheHit = false;
    final sw = Stopwatch()..start();
    final next = TasteProfile.compute(
      recentMovies: recentMovies,
      recentEpisodes: recentEpisodes,
      watchHistory: watchHistory,
      bookmarkedMovies: bookmarkedMovies,
      bookmarkedSeries: bookmarkedSeries,
      metadata: _metadata,
    );
    sw.stop();
    debugPrint(
      '[HomePerf] tasteProfile recomputed in ${sw.elapsedMicroseconds}us '
      '(langs=${next.languageWeights.length} genres=${next.genreWeights.length})',
    );
    _lastSignature = sig;
    _profile = next;
    _persistProfile(next, sig);
    return next;
  }

  /// Recomputes and stores the latest [TasteProfile] snapshot unconditionally.
  TasteProfile recompute({
    List<RecentMovie> recentMovies = const <RecentMovie>[],
    List<RecentEpisode> recentEpisodes = const <RecentEpisode>[],
    List<WatchHistoryEntry> watchHistory = const <WatchHistoryEntry>[],
    List<Movie> bookmarkedMovies = const <Movie>[],
    List<TV> bookmarkedSeries = const <TV>[],
  }) {
    lastWasCacheHit = false;
    final next = TasteProfile.compute(
      recentMovies: recentMovies,
      recentEpisodes: recentEpisodes,
      watchHistory: watchHistory,
      bookmarkedMovies: bookmarkedMovies,
      bookmarkedSeries: bookmarkedSeries,
      metadata: _metadata,
    );
    _lastSignature = _computeSignature(
      recentMovies: recentMovies,
      recentEpisodes: recentEpisodes,
      watchHistory: watchHistory,
      bookmarkedMovies: bookmarkedMovies,
      bookmarkedSeries: bookmarkedSeries,
    );
    _profile = next;
    return next;
  }

  @visibleForTesting
  void resetForTesting() {
    _metadata.clear();
    _profile = TasteProfile.empty;
    _lastSignature = null;
    _metaVersion = 0;
    _loaded = false;
    lastWasCacheHit = false;
  }
}
