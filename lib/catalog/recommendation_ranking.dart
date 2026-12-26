import 'dart:math' as math;

import '../models/credits.dart';
import '../models/movie.dart';
import 'media_item.dart';

/// Candidate record for pure language > year-era > genre > cast ranking
/// (Beta 163 Fix 4).
class RecommendationCandidate {
  const RecommendationCandidate({
    required this.id,
    required this.originalLanguage,
    required this.genreIds,
    required this.castMatch,
    required this.popularity,
    required this.firstSeenIndex,
    this.releaseDate,
    this.posterPath,
    this.voteAverage,
    this.voteCount,
    this.castOverlapCount,
  });

  final int id;
  final String? originalLanguage;
  final Set<int> genreIds;
  final bool castMatch;
  final num popularity;
  final int firstSeenIndex;
  final String? releaseDate;
  final String? posterPath;
  final num? voteAverage;
  final int? voteCount;
  final int? castOverlapCount;
}

/// Extracts a 4-digit release year from a TMDB date string (`YYYY-MM-DD` or `YYYY`).
int? parseReleaseYear(String? rawDate) {
  final s = rawDate?.trim() ?? '';
  if (s.length < 4) return null;
  final m = RegExp(r'^(\d{4})').firstMatch(s);
  return m != null ? int.tryParse(m.group(1)!) : null;
}

/// True when [rawDate] parses cleanly as a date on or before [today].
/// Empty, null, unparseable, or future dates return false (Beta 163 Fix 4).
bool isReleasedDate(String? rawDate, {DateTime? now}) {
  final s = rawDate?.trim() ?? '';
  if (s.isEmpty) return false;
  DateTime? parsed;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s)) {
    parsed = DateTime.tryParse(s.substring(0, 10));
  } else if (RegExp(r'^\d{4}$').hasMatch(s)) {
    final y = int.tryParse(s);
    if (y != null) parsed = DateTime(y, 1, 1);
  } else {
    parsed = DateTime.tryParse(s);
  }
  if (parsed == null) return false;
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final candidateDay = DateTime(parsed.year, parsed.month, parsed.day);
  return !candidateDay.isAfter(today);
}

/// True when [posterPath] is non-null and non-empty.
bool hasPosterPath(String? posterPath) =>
    posterPath != null && posterPath.trim().isNotEmpty;

/// Era bucket by `|candidateYear - sourceYear|`:
/// - `0`: within ±5 years
/// - `1`: within ±10 years
/// - `2`: >10 years away or unknown source/candidate year
int eraBucket(int? candidateYear, int? sourceYear) {
  if (candidateYear == null || sourceYear == null) return 2;
  final diff = (candidateYear - sourceYear).abs();
  if (diff <= 5) return 0;
  if (diff <= 10) return 1;
  return 2;
}

/// Extracts up to 5 top-billed cast member IDs sorted by `order` ascending.
List<int> topBilledCastIds(Credits? credits, {int limit = 5}) {
  final cast = credits?.cast;
  if (cast == null || cast.isEmpty) return const <int>[];
  final sorted = cast.where((c) => c.id != null).toList()
    ..sort((a, b) => (a.order ?? 9999).compareTo(b.order ?? 9999));
  return sorted.map((c) => c.id!).toSet().take(limit).toList(growable: false);
}

/// Filters out self, unreleased/empty-date titles, and missing-poster titles,
/// then ranks recommendation candidates lexicographically:
/// 1. `sameLanguage` DESC (exact lowercased `original_language` match)
/// 2. `eraBucket` ASC (0 = ±5y, 1 = ±10y, 2 = any/unknown)
/// 3. `genreOverlapCount` DESC
/// 4. `castOverlapCount` (or `castMatch ? 1 : 0`) DESC
/// 5. `voteAverage * log(voteCount)` DESC (0 when missing/non-positive)
/// 6. `popularity` DESC
/// 7. `firstSeenIndex` ASC (deterministic tie-break, no shuffle)
List<RecommendationCandidate> rankRecommendationCandidates({
  required Iterable<RecommendationCandidate> candidates,
  required int? currentId,
  required String? currentOriginalLanguage,
  required Set<int> currentGenreIds,
  int? currentReleaseYear,
  DateTime? now,
  bool filterUnreleasedAndPoster = true,
  int? cap,
}) {
  final targetLang = currentOriginalLanguage?.trim().toLowerCase() ?? '';
  final hasTargetLang = targetLang.isNotEmpty;

  final filtered = candidates.where((c) {
    if (currentId != null && c.id == currentId) return false;
    if (filterUnreleasedAndPoster) {
      if (!isReleasedDate(c.releaseDate, now: now)) return false;
      if (!hasPosterPath(c.posterPath)) return false;
    }
    return true;
  }).toList(growable: false);

  final scored = filtered.map((c) {
    final candLang = c.originalLanguage?.trim().toLowerCase() ?? '';
    final sameLang =
        hasTargetLang && candLang.isNotEmpty && candLang == targetLang;
    final candYear = parseReleaseYear(c.releaseDate);
    final bucket = eraBucket(candYear, currentReleaseYear);
    final genreOverlap = currentGenreIds.isEmpty || c.genreIds.isEmpty
        ? 0
        : c.genreIds.intersection(currentGenreIds).length;
    final castOverlap = c.castOverlapCount ?? (c.castMatch ? 1 : 0);
    final avg = c.voteAverage?.toDouble() ?? 0.0;
    final count = c.voteCount ?? 0;
    final weightedVote = (avg > 0 && count > 0) ? avg * math.log(count + 1) : 0.0;
    return (
      candidate: c,
      sameLang: sameLang ? 1 : 0,
      eraBucket: bucket,
      genreOverlap: genreOverlap,
      castOverlap: castOverlap,
      weightedVote: weightedVote,
      popularity: c.popularity.toDouble(),
    );
  }).toList(growable: false);

  scored.sort((a, b) {
    final langCmp = b.sameLang.compareTo(a.sameLang);
    if (langCmp != 0) return langCmp;
    final eraCmp = a.eraBucket.compareTo(b.eraBucket);
    if (eraCmp != 0) return eraCmp;
    final genreCmp = b.genreOverlap.compareTo(a.genreOverlap);
    if (genreCmp != 0) return genreCmp;
    final castCmp = b.castOverlap.compareTo(a.castOverlap);
    if (castCmp != 0) return castCmp;
    final voteCmp = b.weightedVote.compareTo(a.weightedVote);
    if (voteCmp != 0) return voteCmp;
    final popCmp = b.popularity.compareTo(a.popularity);
    if (popCmp != 0) return popCmp;
    return a.candidate.firstSeenIndex.compareTo(b.candidate.firstSeenIndex);
  });

  final ranked = scored.map((e) => e.candidate);
  return cap != null
      ? ranked.take(cap).toList(growable: false)
      : ranked.toList(growable: false);
}

/// Merges P1 (recommendations) -> P2 (similar) -> P3 (language+genre) ->
/// P4 (cast) for `MediaItem` lists, filters self/unreleased/no-poster, dedupes
/// by `stableId` while OR-ing `castMatch` from P4, ranks by language > era >
/// genre > cast, and caps to [cap].
List<MediaItem> mergeAndRankMediaItems({
  required MediaItem current,
  required List<MediaItem> recommendationsPool,
  required List<MediaItem> similarPool,
  List<MediaItem> languageGenrePool = const <MediaItem>[],
  List<MediaItem> castPool = const <MediaItem>[],
  String? currentOriginalLanguage,
  Set<int>? currentGenreIds,
  int? currentReleaseYear,
  DateTime? now,
  int cap = 40,
}) {
  final targetLang = currentOriginalLanguage ?? current.originalLanguage;
  final targetGenres = currentGenreIds ?? current.genreIds.toSet();
  final targetYear = currentReleaseYear ?? parseReleaseYear(current.releaseDate);

  final byKey = <String, ({MediaItem item, bool castMatch, int index})>{};
  var nextIndex = 0;

  void addAll(List<MediaItem> pool, {required bool isCastPool}) {
    for (final item in pool) {
      if (item.kind == current.kind && item.id == current.id) continue;
      if (!isReleasedDate(item.releaseDate, now: now)) continue;
      if (!hasPosterPath(item.posterPath)) continue;
      final key = item.stableId;
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = (item: item, castMatch: isCastPool, index: nextIndex++);
      } else if (isCastPool && !existing.castMatch) {
        byKey[key] = (
          item: existing.item,
          castMatch: true,
          index: existing.index,
        );
      }
    }
  }

  addAll(recommendationsPool, isCastPool: false);
  addAll(similarPool, isCastPool: false);
  addAll(languageGenrePool, isCastPool: false);
  addAll(castPool, isCastPool: true);

  final candidateToItem = <int, MediaItem>{};
  final candidates = <RecommendationCandidate>[];
  for (final entry in byKey.values) {
    candidateToItem[entry.index] = entry.item;
    candidates.add(
      RecommendationCandidate(
        id: entry.item.id,
        originalLanguage: entry.item.originalLanguage,
        genreIds: entry.item.genreIds.toSet(),
        castMatch: entry.castMatch,
        popularity: entry.item.popularity ?? 0,
        firstSeenIndex: entry.index,
        releaseDate: entry.item.releaseDate,
        posterPath: entry.item.posterPath,
        voteAverage: entry.item.rating,
        voteCount: entry.item.voteCount,
      ),
    );
  }

  final ranked = rankRecommendationCandidates(
    candidates: candidates,
    currentId: current.id,
    currentOriginalLanguage: targetLang,
    currentGenreIds: targetGenres,
    currentReleaseYear: targetYear,
    now: now,
    cap: cap,
  );
  return ranked
      .map((c) => candidateToItem[c.firstSeenIndex]!)
      .toList(growable: false);
}

/// Merges P1 -> P2 -> P3 -> P4 for `Movie` lists (portrait player loader),
/// filters self/unreleased/no-poster, dedupes by `id`, ranks by language >
/// era > genre > cast, and caps to [cap].
List<({Movie movie, bool castMatch})> mergeAndRankMovies({
  required int currentMovieId,
  required List<Movie> recommendationsPool,
  required List<Movie> similarPool,
  List<Movie> languageGenrePool = const <Movie>[],
  List<Movie> castPool = const <Movie>[],
  String? currentOriginalLanguage,
  Set<int> currentGenreIds = const <int>{},
  int? currentReleaseYear,
  DateTime? now,
  int cap = 10,
}) {
  final byId = <int, ({Movie movie, bool castMatch, int index})>{};
  var nextIndex = 0;

  void addAll(List<Movie> pool, {required bool isCastPool}) {
    for (final movie in pool) {
      final id = movie.id;
      if (id == null || id == currentMovieId) continue;
      if (!isReleasedDate(movie.releaseDate, now: now)) continue;
      if (!hasPosterPath(movie.posterPath)) continue;
      final existing = byId[id];
      if (existing == null) {
        byId[id] = (movie: movie, castMatch: isCastPool, index: nextIndex++);
      } else if (isCastPool && !existing.castMatch) {
        byId[id] = (
          movie: existing.movie,
          castMatch: true,
          index: existing.index,
        );
      }
    }
  }

  addAll(recommendationsPool, isCastPool: false);
  addAll(similarPool, isCastPool: false);
  addAll(languageGenrePool, isCastPool: false);
  addAll(castPool, isCastPool: true);

  final candidateToEntry = <int, ({Movie movie, bool castMatch})>{};
  final candidates = <RecommendationCandidate>[];
  for (final entry in byId.values) {
    candidateToEntry[entry.index] = (
      movie: entry.movie,
      castMatch: entry.castMatch,
    );
    candidates.add(
      RecommendationCandidate(
        id: entry.movie.id!,
        originalLanguage: entry.movie.originalLanguage,
        genreIds: (entry.movie.genreIds ?? const <int>[]).toSet(),
        castMatch: entry.castMatch,
        popularity: entry.movie.popularity ?? 0,
        firstSeenIndex: entry.index,
        releaseDate: entry.movie.releaseDate,
        posterPath: entry.movie.posterPath,
        voteAverage: entry.movie.voteAverage,
        voteCount: entry.movie.voteCount,
      ),
    );
  }

  final ranked = rankRecommendationCandidates(
    candidates: candidates,
    currentId: currentMovieId,
    currentOriginalLanguage: currentOriginalLanguage,
    currentGenreIds: currentGenreIds,
    currentReleaseYear: currentReleaseYear,
    now: now,
    cap: cap,
  );
  return ranked
      .map((c) => candidateToEntry[c.firstSeenIndex]!)
      .toList(growable: false);
}
