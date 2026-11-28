import 'dart:convert';

import 'package:http/http.dart' as http;

import 'common.dart';
import 'ddl.dart';

/// Thanjavur — HDHub4u direct provider (Indian DDL index).
///
/// Ported from the Vega providers repo (`Zenda-Cross/vega-providers`,
/// `providers/hdhub4u` + `providers/extractors/hubcloud.ts`): the
/// pingora Typesense search, per-quality HubCloud/HubDrive links
/// from the post page (with the `s('o','...')` base64-ROT13-base64
/// hop), file-host resolution through HubCloud (see `ddl.dart`).
///
/// Live status 2026-11-28 (beta124 re-base): the search request now
/// replicates the site's own `search.html` page exactly — plain fetch
/// of `search.pingora.fyi/collections/post/documents/search` with the
/// page's own parameters (`limit=15` included) and NO cookie, NO API
/// key. The beta123 request sent a hardcoded Vega-era `xla=s4t`
/// cookie and no `limit`; on-device it answered "no match found" for
/// Pushpa 2 and Avatar while the page itself returns results. The
/// sandbox cannot verify the search (Cloudflare 403s the endpoint
/// from the sandbox IP), so the search step is on-device-only.
/// The post-page chain IS verified end-to-end from the sandbox:
/// post page -> hubdrive.blog/file/ID -> HubCloud drive page
/// (hubcloud.mov) -> vcloud page -> direct file URL (R2 storage).
/// The visible file host is HubDrive; "HubCloud" as a label does not
/// appear on the post pages — the hubdrive.blog landing page's
/// `.success1` button points at the HubCloud drive link.
abstract final class HDHub4u {
  static const _searchBase =
      'https://search.pingora.fyi/collections/post/documents/search';

  static const _timeout = Duration(seconds: 20);
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static Future<String?> _getBody(
    String url, {
    http.Client? client,
    Map<String, String>? extraHeaders,
    String? referer,
  }) async {
    try {
      final headers = {
        'User-Agent': _userAgent,
        'Referer': referer ?? 'https://google.com/',
        ...?extraHeaders,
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

  static List<_HdHubHit> _parseSearch(String body) {
    final out = <_HdHubHit>[];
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
        if (link.startsWith('/')) {
          link = 'https://new17.hdhub4u.cl$link';
        }
        out.add(_HdHubHit(title: title, link: link));
      }
    } catch (_) {}
    return out;
  }

  static Future<_HdHubHit?> _searchTitle(
    String title, {
    http.Client? client,
  }) async {
    final today = DateTime.now().toUtc();
    final tag = '${today.year}-${today.month.toString().padLeft(2, '0')}'
        '-${today.day.toString().padLeft(2, '0')}';
    // The exact request the site's own search.html page makes
    // (read from its inline script 2026-11-28): plain GET, no
    // cookie, no API key, `limit` included. The beta123 request
    // sent a hardcoded `xla=s4t` cookie and no `limit`, and
    // answered "no match found" on-device for titles the page
    // itself returns.
    final params = {
      'q': title,
      'query_by': 'post_title,category,stars,director,imdb_id',
      'query_by_weights': '4,2,2,2,4',
      'sort_by': 'sort_by_date:desc',
      'limit': '15',
      'highlight_fields': 'none',
      'use_cache': 'true',
      'page': '1',
      'analytics_tag': tag,
    };
    final query = params.entries
        .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
        .join('&');
    final body = await _getBody(
      '$_searchBase?$query',
      client: client,
      extraHeaders: {
        'Accept': 'application/json',
      },
    );
    if (body == null) return null;
    final hits = _parseSearch(body);
    if (hits.isEmpty) return null;
    _HdHubHit? best;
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

  /// The `s('o','...')` page hop: base64 -> base64 -> ROT13 ->
  /// base64 -> JSON with an `o` key holding the next URL. Returns
  /// the URL or null. Exposed for tests.
  static String? decodeObfuscatedHop(String value) {
    try {
      final step1 = utf8.decode(base64Decode(value.trim()));
      final step2 = utf8.decode(base64Decode(step1.trim()));
      final step3 = Ddl.rot13(step2);
      final step4 = utf8.decode(base64Decode(step3.trim()));
      final obj = jsonDecode(step4);
      if (obj is Map<String, dynamic>) {
        return obj['o']?.toString();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Resolves one post page to playable file links, following the
  /// `var reurl` redirect and the `s('o')` hop when present.
  static Future<List<RegularVideoLinks>> _resolvePostPage(
    String url, {
    http.Client? client,
  }) async {
    var html = await _getBody(url, client: client);
    if (html == null) return const [];
    final reurl = RegExp(
      r"""var\s+reurl\s*=\s*['"]([^'"]+)['"]""",
    ).firstMatch(html)?.group(1);
    if (reurl != null && reurl.isNotEmpty && reurl != url) {
      final next = await _getBody(reurl, client: client);
      if (next != null) html = next;
    }
    final hop = RegExp(
      r"""s\('o','([^']+)'\)""",
    ).firstMatch(html)?.group(1);
    if (hop != null) {
      final nextUrl = decodeObfuscatedHop(hop);
      if (nextUrl != null && nextUrl.isNotEmpty && nextUrl != url) {
        final next = await _getBody(nextUrl, client: client);
        if (next != null) html = next;
      }
    }
    // A direct r2.dev file link on the page plays as-is (unless it
    // is an archive — ExoPlayer cannot play .zip files).
    final direct = RegExp(
      r'href="?(https://[^\s">]*\.r2\.dev/[^\s">]*)"',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    if (direct != null && !Ddl.isZipUrl(direct)) {
      return [
        RegularVideoLinks(
          url: direct,
          quality: 'auto',
          server: 'HDHub4u',
          isM3U8: direct.contains('.m3u8'),
        ),
      ];
    }
    final links = <(_HubLink, String)>[];
    for (final (href, text) in Ddl.anchors(html)) {
      final lowerHref = href.toLowerCase();
      final isDrive = lowerHref.contains('hubcloud') &&
          lowerHref.contains('/drive/');
      final isHubDrive = lowerHref.contains('hubdrive');
      if (!isDrive && !isHubDrive) continue;
      final quality = Ddl.qualityOf(text);
      links.add((_HubLink(href: href, isHubDrive: isHubDrive), quality));
    }
    if (links.isEmpty) return const [];
    // Prefer the best streaming quality, then the next best.
    final byQuality = Ddl.preferQuality(
      links.map((entry) => (entry.$1.href, entry.$2)).toList(),
    );
    for (final driveUrl in byQuality) {
      final isHubDrive =
          links.firstWhere((e) => e.$1.href == driveUrl).$1.isHubDrive;
      final resolved = isHubDrive
          ? await _resolveHubDrive(driveUrl, client: client)
          : await HubCloud.resolve(driveUrl, client: client);
      if (resolved.isNotEmpty) return resolved;
    }
    return const [];
  }

  /// HubDrive is a landing page whose primary button points at a
  /// HubCloud drive link (or a meta-refresh page that does).
  static Future<List<RegularVideoLinks>> _resolveHubDrive(
    String url, {
    http.Client? client,
  }) async {
    final html = await _getBody(url, client: client);
    if (html == null) return const [];
    final button = RegExp(
      r'''<a[^>]*class="[^"]*success1[^"]*"[^>]*href="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    if (button != null && button.isNotEmpty) {
      return HubCloud.resolve(button, client: client);
    }
    final refresh = RegExp(
      r'''<meta[^>]*content="\d+;\s*url=([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    if (refresh != null && refresh.isNotEmpty) {
      return HubCloud.resolve(refresh, client: client);
    }
    return const [];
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
        errorMessage: 'Thanjavur: title is required for search',
      );
    }
    try {
      final hit = await _searchTitle(wantedTitle, client: client);
      if (hit == null) {
        return ProviderLoadResult(
          errorMessage: 'Thanjavur: no match found for "$wantedTitle"',
        );
      }
      final links = await _resolvePostPage(hit.link, client: client);
      if (links.isEmpty) {
        return const ProviderLoadResult(
          errorMessage:
              'Thanjavur: no playable link found for this title',
        );
      }
      return ProviderLoadResult(success: true, videoLinks: links);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Thanjavur: $error');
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
        errorMessage: 'Thanjavur: title is required for search',
      );
    }
    if (seasonNumber <= 0 || episodeNumber <= 0) {
      return const ProviderLoadResult(
        errorMessage: 'Thanjavur: invalid season/episode number',
      );
    }
    try {
      // HDHub4u posts are usually full-season packs; a single
      // episode plays only when the post lists per-episode links.
      final hit = await _searchTitle(wantedTitle, client: client);
      if (hit == null) {
        return ProviderLoadResult(
          errorMessage: 'Thanjavur: no match found for "$wantedTitle"',
        );
      }
      final episodeTag =
          's${seasonNumber.toString().padLeft(2, '0')}'
          'e${episodeNumber.toString().padLeft(2, '0')}';
      final html = await _getBody(hit.link, client: client);
      if (html == null) {
        return const ProviderLoadResult(
          errorMessage: 'Thanjavur: the post page did not answer',
        );
      }
      final lower = html.toLowerCase();
      final hasEpisode = lower.contains(episodeTag) ||
          lower.contains('episode $episodeNumber');
      if (!hasEpisode) {
        return ProviderLoadResult(
          errorMessage:
              'Thanjavur: episode $episodeNumber is not listed separately '
              'for "$wantedTitle"',
        );
      }
      final links = await _resolvePostPage(hit.link, client: client);
      if (links.isEmpty) {
        return const ProviderLoadResult(
          errorMessage:
              'Thanjavur: no playable link found for this title',
        );
      }
      return ProviderLoadResult(success: true, videoLinks: links);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Thanjavur: $error');
    }
  }
}

class _HubLink {
  const _HubLink({required this.href, required this.isHubDrive});

  final String href;
  final bool isHubDrive;
}

class _HdHubHit {
  const _HdHubHit({required this.title, required this.link});

  final String title;
  final String link;
}
