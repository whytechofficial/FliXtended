import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Recognized award bodies bundled from Wikidata (CC0).
///
/// Priority:
/// - Movies: Oscar > Emmy > Globe
/// - TV series: Emmy > Globe
enum AwardBody {
  oscar(code: 'oscar', shortLabel: 'Oscar', rowTitle: '🏆 Oscar Winners'),
  emmy(code: 'emmy', shortLabel: 'Emmy', rowTitle: '🏆 Emmy Winners'),
  globe(code: 'globe', shortLabel: 'Globe', rowTitle: '🏆 Golden Globe Winners');

  const AwardBody({
    required this.code,
    required this.shortLabel,
    required this.rowTitle,
  });

  final String code;
  final String shortLabel;
  final String rowTitle;

  static AwardBody? fromCode(String? code) {
    switch (code) {
      case 'oscar':
        return AwardBody.oscar;
      case 'emmy':
        return AwardBody.emmy;
      case 'globe':
        return AwardBody.globe;
      default:
        return null;
    }
  }

  /// Lower number = higher priority.
  int priorityFor(String mediaType) {
    if (mediaType == 'tv') {
      return switch (this) {
        AwardBody.emmy => 0,
        AwardBody.globe => 1,
        AwardBody.oscar => 2,
      };
    }
    return switch (this) {
      AwardBody.oscar => 0,
      AwardBody.emmy => 1,
      AwardBody.globe => 2,
    };
  }
}

/// One winning award entry for a TMDB movie or TV series.
class AwardEntry {
  const AwardEntry({
    required this.tmdbId,
    required this.mediaType,
    required this.body,
    required this.category,
    required this.year,
  });

  final int tmdbId;
  final String mediaType; // 'movie' | 'tv'
  final AwardBody body;
  final String category;
  final int year;

  String get lookupKey => '$mediaType:$tmdbId';

  /// Formatted chip copy, e.g. `"Oscar — Best Picture (2024)"`.
  String get formattedChip => '${body.shortLabel} — $category ($year)';

  static AwardEntry? fromCompactJson(Map<String, dynamic> map) {
    final tmdbId = (map['t'] as num?)?.toInt() ?? (map['tmdbId'] as num?)?.toInt();
    final mediaType = (map['m'] ?? map['mediaType'])?.toString().trim();
    final body = AwardBody.fromCode((map['b'] ?? map['body'])?.toString());
    final category = (map['c'] ?? map['category'])?.toString().trim() ?? '';
    final year = (map['y'] as num?)?.toInt() ?? (map['year'] as num?)?.toInt();
    if (tmdbId == null ||
        tmdbId <= 0 ||
        (mediaType != 'movie' && mediaType != 'tv') ||
        body == null ||
        category.isEmpty ||
        year == null) {
      return null;
    }
    return AwardEntry(
      tmdbId: tmdbId,
      mediaType: mediaType!,
      body: body,
      category: category,
      year: year,
    );
  }
}

/// Recognized Indian award bodies (Beta 158, Fix 7).
/// DETAIL PAGE ONLY — never shown on Home rows, poster badges, or search.
enum IndianAwardBody {
  national(code: 'national', displayLabel: 'National Film Award'),
  keralaState(code: 'kerala_state', displayLabel: 'Kerala State Film Award'),
  filmfare(code: 'filmfare', displayLabel: 'Filmfare Award'),
  filmfareSouth(code: 'filmfare_south', displayLabel: 'Filmfare South');

  const IndianAwardBody({
    required this.code,
    required this.displayLabel,
  });

  final String code;
  final String displayLabel;

  static IndianAwardBody? fromCode(String? code) {
    switch (code?.trim().toLowerCase()) {
      case 'national':
        return IndianAwardBody.national;
      case 'kerala_state':
        return IndianAwardBody.keralaState;
      case 'filmfare':
        return IndianAwardBody.filmfare;
      case 'filmfare_south':
        return IndianAwardBody.filmfareSouth;
      default:
        return null;
    }
  }
}

/// One Indian film award entry from `assets/awards/indian_awards.json`.
class IndianAwardEntry {
  const IndianAwardEntry({
    required this.tmdbId,
    required this.title,
    required this.year,
    required this.body,
    required this.category,
    required this.winner,
  });

  final int? tmdbId;
  final String title;
  final int year;
  final IndianAwardBody body;
  final String category;
  final String winner;

  /// Chip copy, e.g. `"National Film Award · Best Feature Film"`.
  String get formattedChip => '${body.displayLabel} · $category';

  static String normalizeTitle(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static IndianAwardEntry? fromJson(Map<String, dynamic> map) {
    final title = map['title']?.toString().trim() ?? '';
    final year = (map['year'] as num?)?.toInt();
    final body = IndianAwardBody.fromCode(map['body']?.toString());
    final category = map['category']?.toString().trim() ?? '';
    final winner = map['winner']?.toString().trim() ?? '';
    final rawId = map['tmdbId'];
    final tmdbId = rawId is num ? rawId.toInt() : null;
    if (title.isEmpty || year == null || body == null || category.isEmpty) {
      return null;
    }
    return IndianAwardEntry(
      tmdbId: (tmdbId != null && tmdbId > 0) ? tmdbId : null,
      title: title,
      year: year,
      body: body,
      category: category,
      winner: winner.isNotEmpty ? winner : title,
    );
  }
}

/// Offline, lazy-loaded awards lookup backed by `assets/awards/awards.json`
/// and `assets/awards/indian_awards.json`.
///
/// Makes zero network calls and requires no permissions.
class AwardsService extends ChangeNotifier {
  AwardsService._();

  static final AwardsService instance = AwardsService._();

  static const assetPath = 'assets/awards/awards.json';
  static const indianAssetPath = 'assets/awards/indian_awards.json';

  Map<String, List<AwardEntry>>? _byKey;
  List<AwardEntry> _allEntries = const [];
  Map<int, List<IndianAwardEntry>> _indianByTmdb = const {};
  Map<String, List<IndianAwardEntry>> _indianByTitleYear = const {};
  Future<void>? _loading;

  bool get isLoaded => _byKey != null;

  /// Loads both bundled awards JSON assets lazily once. Safe to call repeatedly.
  Future<void> ensureLoaded() {
    if (_byKey != null) return Future.value();
    return _loading ??= _loadAsset();
  }

  Future<void> _loadAsset() async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      loadFromJsonString(raw);
    } catch (error) {
      debugPrint('AwardsService: failed to load $assetPath ($error)');
      _byKey = const {};
      _allEntries = const [];
    }
    try {
      final rawIndian = await rootBundle.loadString(indianAssetPath);
      loadIndianFromJsonString(rawIndian);
    } catch (error) {
      debugPrint('AwardsService: failed to load $indianAssetPath ($error)');
      _indianByTmdb = const {};
      _indianByTitleYear = const {};
    }
    notifyListeners();
    _loading = null;
  }

  /// Parses Indian awards JSON into memory indexes. Pure for unit testing.
  void loadIndianFromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    final rawEntries = decoded is Map<String, dynamic>
        ? (decoded['entries'] as List? ?? const [])
        : (decoded is List ? decoded : const []);
    final byTmdb = <int, List<IndianAwardEntry>>{};
    final byTitleYear = <String, List<IndianAwardEntry>>{};
    for (final item in rawEntries) {
      if (item is! Map) continue;
      final entry = IndianAwardEntry.fromJson(item.cast<String, dynamic>());
      if (entry == null) continue;
      if (entry.tmdbId != null) {
        (byTmdb[entry.tmdbId!] ??= <IndianAwardEntry>[]).add(entry);
      }
      final key = '${IndianAwardEntry.normalizeTitle(entry.title)}|${entry.year}';
      (byTitleYear[key] ??= <IndianAwardEntry>[]).add(entry);
    }
    _indianByTmdb = byTmdb;
    _indianByTitleYear = byTitleYear;
  }

  /// Looks up Indian award wins for the detail page (keyed by TMDB id when
  /// known, else normalized title + year). Never used for Home/badges/search.
  List<IndianAwardEntry> indianAwardsFor({
    int? tmdbId,
    required String title,
    int? year,
  }) {
    if (tmdbId != null && tmdbId > 0) {
      final hit = _indianByTmdb[tmdbId];
      if (hit != null && hit.isNotEmpty) return hit;
    }
    if (year != null) {
      final key = '${IndianAwardEntry.normalizeTitle(title)}|$year';
      final hit = _indianByTitleYear[key];
      if (hit != null && hit.isNotEmpty) return hit;
    }
    return const <IndianAwardEntry>[];
  }

  /// Parses [raw] JSON into the in-memory index. Pure for unit testing.
  void loadFromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    final rawEntries = decoded is Map<String, dynamic>
        ? (decoded['entries'] as List? ?? const [])
        : (decoded is List ? decoded : const []);
    final map = <String, List<AwardEntry>>{};
    final all = <AwardEntry>[];
    for (final item in rawEntries) {
      if (item is! Map) continue;
      final entry = AwardEntry.fromCompactJson(item.cast<String, dynamic>());
      if (entry == null) continue;
      all.add(entry);
      (map[entry.lookupKey] ??= <AwardEntry>[]).add(entry);
    }
    for (final list in map.values) {
      list.sort((a, b) {
        final p = a.body.priorityFor(a.mediaType).compareTo(
              b.body.priorityFor(b.mediaType),
            );
        if (p != 0) return p;
        final yc = b.year.compareTo(a.year);
        if (yc != 0) return yc;
        return a.category.compareTo(b.category);
      });
    }
    all.sort((a, b) {
      final yc = b.year.compareTo(a.year);
      if (yc != 0) return yc;
      return a.body.priorityFor(a.mediaType).compareTo(
            b.body.priorityFor(b.mediaType),
          );
    });
    _byKey = map;
    _allEntries = all;
  }

  @visibleForTesting
  void resetForTesting() {
    _byKey = null;
    _allEntries = const [];
    _indianByTmdb = const {};
    _indianByTitleYear = const {};
    _loading = null;
  }

  /// All winning entries for `movie:<tmdbId>` or `tv:<tmdbId>`.
  List<AwardEntry> awardsFor({
    required String mediaType,
    required int tmdbId,
  }) {
    final map = _byKey;
    if (map == null) return const [];
    return map['$mediaType:$tmdbId'] ?? const [];
  }

  /// Highest-priority winning award body for poster badges, or null.
  /// Movies: Oscar > Emmy > Globe. TV: Emmy > Globe.
  AwardBody? highestAward({
    required String mediaType,
    required int tmdbId,
  }) {
    final entries = awardsFor(mediaType: mediaType, tmdbId: tmdbId);
    if (entries.isEmpty) return null;
    return entries.first.body;
  }

  /// Unique winning works for [body], newest first, capped at [limit].
  /// Prefers major categories (Best Picture, Outstanding Series, etc.) when
  /// breaking ties within the same year.
  List<({String mediaType, int tmdbId, int year})> topWinners(
    AwardBody body, {
    int limit = 20,
  }) {
    if (_allEntries.isEmpty) return const [];
    final matching = _allEntries.where((e) => e.body == body).toList();
    bool isHeadline(AwardEntry e) {
      final c = e.category.toLowerCase();
      return c.contains('best picture') ||
          c.contains('best motion picture') ||
          c.contains('outstanding drama') ||
          c.contains('outstanding comedy') ||
          c.contains('best television series') ||
          c.contains('best director');
    }

    matching.sort((a, b) {
      final yc = b.year.compareTo(a.year);
      if (yc != 0) return yc;
      final ha = isHeadline(a) ? 0 : 1;
      final hb = isHeadline(b) ? 0 : 1;
      return ha.compareTo(hb);
    });

    final seen = <String>{};
    final result = <({String mediaType, int tmdbId, int year})>[];
    for (final entry in matching) {
      if (!seen.add(entry.lookupKey)) continue;
      result.add((
        mediaType: entry.mediaType,
        tmdbId: entry.tmdbId,
        year: entry.year,
      ));
      if (result.length >= limit) break;
    }
    return result;
  }

  /// Counts of bundled entries per award body (for diagnostics/reporting).
  Map<AwardBody, int> get countsByBody {
    final counts = <AwardBody, int>{};
    for (final e in _allEntries) {
      counts[e.body] = (counts[e.body] ?? 0) + 1;
    }
    return counts;
  }
}
