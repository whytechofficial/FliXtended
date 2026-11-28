import 'dart:convert';

import 'package:http/http.dart' as http;

import 'common.dart';
import 'ddl.dart';

/// Ujjain — MoviesDrive direct provider (Indian DDL index).
///
/// Ported from the Vega providers repo (`Zenda-Cross/vega-providers`,
/// `providers/drive` + `providers/extractors/hubcloud.ts` +
/// `providers/extractors/gdflix.ts`): Typesense `search.php` JSON,
/// per-quality archive pages, file-host resolution through HubCloud
/// and GDFlix (see `ddl.dart`).
///
/// Verified live from the sandbox 2026-11-28: search returns real
/// posts (Avatar: Fire and Ash with Hindi audio), the post page
/// lists per-quality archive links, and an archive page serves both
/// a HubCloud and a GDFlix link. The chain past the archive page
/// could NOT be verified here — the HubCloud redirector is refused
/// by this sandbox's egress policy and GDFlix answers with a
/// Cloudflare challenge — so stream resolution is live-unverified
/// and reported as such; the provider fails gracefully when a host
/// does not answer.
abstract final class MoviesDrive {
  static const _base = 'https://new5.moviesdrive.cyou';

  static const _timeout = Duration(seconds: 20);
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static Future<String?> _getBody(
    String url, {
    http.Client? client,
    String? referer,
  }) async {
    try {
      final headers = {
        'User-Agent': _userAgent,
        'Referer': referer ?? '$_base/',
      };
      final response = await (client == null
              ? http.get(Uri.parse(url), headers: headers)
              : client.get(Uri.parse(url), headers: headers))
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      return response.body;
    } catch (_) {
      return null;
    }
  }

  static List<String> _tokens(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList();

  static double _matchScore(String wantRaw, String candRaw) {
    final want = _tokens(wantRaw).join();
    final cand = _tokens(candRaw).join();
    if (want.isEmpty || cand.isEmpty) return 0;
    if (cand == want) return 100;
    var score = 0.0;
    if (cand.startsWith(want) || want.startsWith(cand)) {
      score += 40;
    } else if (cand.contains(want) || want.contains(cand)) {
      score += 25;
    }
    final wantToks = _tokens(wantRaw).toSet();
    final candToks = _tokens(candRaw).toSet();
    if (wantToks.isNotEmpty && candToks.isNotEmpty) {
      final inter = wantToks.intersection(candToks).length;
      final union = wantToks.union(candToks).length;
      score += 35 * inter / union;
    }
    return score;
  }

  static List<_DriveHit> _parseSearch(String body) {
    final out = <_DriveHit>[];
    try {
      final obj = jsonDecode(body);
      if (obj is! Map<String, dynamic>) return out;
      final hits = obj['hits'];
      if (hits is! List) return out;
      for (final hit in hits) {
        if (hit is! Map<String, dynamic>) continue;
        final doc = hit['document'];
        if (doc is! Map<String, dynamic>) continue;
        final title = doc['post_title']?.toString().trim() ?? '';
        var link = doc['permalink']?.toString() ?? '';
        if (title.isEmpty || link.isEmpty) continue;
        // Permalinks come back relative ("/avatar-.../").
        if (link.startsWith('/')) link = '$_base$link';
        out.add(_DriveHit(title: title, link: link));
      }
    } catch (_) {}
    return out;
  }

  static Future<_DriveHit?> _searchTitle(
    String title, {
    http.Client? client,
  }) async {
    final url = '$_base/search.php'
        '?q=${Uri.encodeComponent(title)}&page=1';
    final body = await _getBody(url, client: client);
    if (body == null) return null;
    final hits = _parseSearch(body);
    if (hits.isEmpty) return null;
    _DriveHit? best;
    var bestScore = 0.0;
    for (final hit in hits) {
      final score = _matchScore(title, hit.title);
      if (score > bestScore) {
        bestScore = score;
        best = hit;
        if (score >= 100) break;
      }
    }
    return bestScore > 0 ? best : hits.first;
  }

  /// Resolves one archive page to playable file links: HubCloud
  /// first, then GDFlix.
  static Future<List<RegularVideoLinks>> _resolveArchive(
    String archiveUrl, {
    http.Client? client,
  }) async {
    final html = await _getBody(archiveUrl,
        client: client, referer: '$_base/');
    if (html == null) return const [];
    String? hubcloud;
    String? gdflix;
    for (final (href, _) in Ddl.anchors(html)) {
      if (hubcloud == null && href.contains('hubcloud')) {
        hubcloud = href;
      }
      if (gdflix == null && href.contains('gdflix')) {
        gdflix = href;
      }
    }
    hubcloud ??= RegExp(
      r'href="?(https://hubcloud\.[^/]+/[^\s">]*)"',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    gdflix ??= RegExp(
      r'href="?(https://gdflix\.[^/]+/[^\s">]*)"',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    if (hubcloud != null) {
      final links = await HubCloud.resolve(hubcloud, client: client);
      if (links.isNotEmpty) return links;
    }
    if (gdflix != null) {
      final links = await GdFlix.resolve(gdflix, client: client);
      if (links.isNotEmpty) return links;
    }
    return const [];
  }

  /// Picks the archive link for a movie (best streaming quality)
  /// or for one episode (a single-episode / SxxExx link, if any).
  static String? _pickArchiveLink(
    List<(String, String)> archiveLinks, {
    int? seasonNumber,
    int? episodeNumber,
  }) {
    if (archiveLinks.isEmpty) return null;
    if (seasonNumber != null && episodeNumber != null) {
      final seasonTag = 'season $seasonNumber';
      final episodeTag =
          's${seasonNumber.toString().padLeft(2, '0')}'
          'e${episodeNumber.toString().padLeft(2, '0')}';
      for (final (url, text) in archiveLinks) {
        final lower = text.toLowerCase();
        final isSingle = lower.contains('single episode');
        final hasSeason = lower.contains(seasonTag);
        final hasEpisode = lower.contains(episodeTag) ||
            lower.contains('episode $episodeNumber');
        if ((isSingle || hasSeason) && hasEpisode) return url;
        if (isSingle && episodeNumber == 1 && !hasSeason) return url;
      }
      return null;
    }
    return Ddl.pickStreamingLink(archiveLinks);
  }

  static Future<ProviderLoadResult> _load(
    String title, {
    int? seasonNumber,
    int? episodeNumber,
    http.Client? client,
  }) async {
    final hit = await _searchTitle(title, client: client);
    if (hit == null) {
      return ProviderLoadResult(
        errorMessage: 'Ujjain: no match found for "$title"',
      );
    }
    final postHtml = await _getBody(hit.link, client: client);
    if (postHtml == null) {
      return const ProviderLoadResult(
        errorMessage: 'Ujjain: the post page did not answer',
      );
    }
    final archiveLinks = Ddl.archiveLinks(postHtml);
    final archiveUrl = _pickArchiveLink(
      archiveLinks,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
    if (archiveUrl == null) {
      final wanted = seasonNumber != null
          ? 'season $seasonNumber episode $episodeNumber'
          : 'a download link';
      return ProviderLoadResult(
        errorMessage: 'Ujjain: no $wanted found for "$title"',
      );
    }
    final links = await _resolveArchive(archiveUrl, client: client);
    if (links.isEmpty) {
      return const ProviderLoadResult(
        errorMessage:
            'Ujjain: the file hosts did not answer for this title',
      );
    }
    return ProviderLoadResult(
      success: true,
      videoLinks: links,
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
        errorMessage: 'Ujjain: title is required for search',
      );
    }
    try {
      return _load(wantedTitle, client: client);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Ujjain: $error');
    }
  }

  static Future<ProviderLoadResult> loadEpisode({
    required int tvId,
    required int seasonNumber,
    required int episodeNumber,
    String? title,
    http.Client? client,
  }) async {
    final wantedTitle = title?.trim() ?? '';
    if (wantedTitle.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Ujjain: title is required for search',
      );
    }
    if (seasonNumber <= 0 || episodeNumber <= 0) {
      return const ProviderLoadResult(
        errorMessage: 'Ujjain: invalid season/episode number',
      );
    }
    try {
      return _load(
        wantedTitle,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        client: client,
      );
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Ujjain: $error');
    }
  }
}

class _DriveHit {
  const _DriveHit({required this.title, required this.link});

  final String title;
  final String link;
}
