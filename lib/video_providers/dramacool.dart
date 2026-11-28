import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:http/http.dart' as http;

import 'common.dart';

/// Madurai — Dramacool direct provider (Asian drama: K/C/J-drama).
///
/// Ported from the Vega providers repo (`Zenda-Cross/vega-providers`,
/// `providers/dramacool`): title search on asianc.id, episode listing
/// from the drama detail page, stream resolution through the VidBasic
/// embed (AES-256-CBC `script[data-name='crypto']` payload).
///
/// Verified live from the sandbox 2026-11-28: search returns
/// Crash Landing on You in full, the detail page lists all 16
/// episodes, episode pages carry the vidbasic iframe. One honest
/// caveat, also verified: the embed pages checked (episodes 1 and
/// 16) list Streamwish / Vidhide / Doodstream / Streamtape /
/// Mixdrop / Mp4upload as servers and NO VidBasic "3rdplayer"
/// server — Vega's Standard Server path is currently absent, so
/// this provider resolves a stream only when a 3rdplayer entry or a
/// direct .m3u8/.mp4 server link is present. Anything else is a
/// graceful not-found, never a crash.
abstract final class Dramacool {
  static const _base = 'https://asianc.id';
  static const _fallbackBase = 'https://asianctv.do';
  static const _vidBasicOrigin = 'https://vidbasic.top';

  // VidBasic AES-256-CBC key/IV, from Vega's dramacool/aes.ts.
  static const _vidBasicKey = '94588293375053432799222445521289';
  static const _vidBasicIv = '5259228356829423';

  static const _timeout = Duration(seconds: 15);
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static Map<String, String> _headers(String referer) => {
        'User-Agent': _userAgent,
        'Referer': referer,
      };

  static Future<String?> _get(
    String url, {
    http.Client? client,
    Map<String, String>? extraHeaders,
  }) async {
    try {
      final headers = {
        ..._headers('$_base/'),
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

  static String _resolveUrl(String href, String base) {
    if (href.startsWith('http')) return href;
    if (href.startsWith('//')) return 'https:$href';
    final cleanBase = base.replaceAll(RegExp(r'/+$'), '');
    return '$cleanBase${href.startsWith('/') ? '' : '/'}$href';
  }

  /// True when the URL's path is a direct media file. A plain
  /// `contains('.mp4')` is wrong: `mp4upload.com` hosts a player
  /// page, not a file, and its domain alone contains ".mp4".
  static bool _isDirectMedia(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    return path.endsWith('.m3u8') || path.endsWith('.mp4');
  }

  static bool _isDirectMediaM3U8(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    return path.endsWith('.m3u8');
  }

  static List<String> _tokens(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList();

  /// Title match score, same shape as Castle's: exact wins, then
  /// prefix, containment, and token overlap. The year suffix
  /// ("(2019)") is stripped before scoring.
  static double _matchScore(String wantRaw, String candRaw) {
    final cand = candRaw.replaceAll(RegExp(r'\(\d{4}\)'), '').trim();
    final want = _tokens(wantRaw).join();
    final candJoined = _tokens(cand).join();
    if (want.isEmpty || candJoined.isEmpty) return 0;
    if (candJoined == want) return 100;
    var score = 0.0;
    if (candJoined.startsWith(want) || want.startsWith(candJoined)) {
      score += 40;
    } else if (candJoined.contains(want) || want.contains(candJoined)) {
      score += 25;
    }
    final wantToks = _tokens(wantRaw).toSet();
    final candToks = _tokens(cand).toSet();
    if (wantToks.isNotEmpty && candToks.isNotEmpty) {
      final inter = wantToks.intersection(candToks).length;
      final union = wantToks.union(candToks).length;
      score += 35 * inter / union;
    }
    return score;
  }

  static List<_DramaHit> _parseSearchResults(String html) {
    final out = <_DramaHit>[];
    final seen = <String>{};
    final itemPattern = RegExp(
      r'<li[^>]*>(.*?)</li>',
      caseSensitive: false,
      dotAll: true,
    );
    for (final item in itemPattern.allMatches(html)) {
      final block = item.group(1)!;
      final link = RegExp(
        r'''<a\s[^>]*href="(/drama-detail/[^"]+)"''',
        caseSensitive: false,
      ).firstMatch(block)?.group(1);
      if (link == null || !seen.add(link)) continue;
      final titleAttr = RegExp(
        r'''<a\s[^>]*title="([^"]*)"''',
        caseSensitive: false,
      ).firstMatch(block)?.group(1);
      final h3 = RegExp(
        r'<h3[^>]*>([^<]*)</h3>',
        caseSensitive: false,
      ).firstMatch(block)?.group(1);
      final title = (titleAttr?.trim().isNotEmpty == true
              ? titleAttr!.trim()
              : h3?.trim() ?? '')
          .trim();
      if (title.isEmpty) continue;
      out.add(_DramaHit(link: _resolveUrl(link, _base), title: title));
    }
    return out;
  }

  static _DramaHit? _pickBestMatch(List<_DramaHit> hits, String title) {
    _DramaHit? best;
    var bestScore = 0.0;
    for (final hit in hits) {
      final score = _matchScore(title, hit.title);
      if (score > bestScore) {
        bestScore = score;
        best = hit;
        if (score >= 100) break;
      }
    }
    return bestScore > 0 ? best : null;
  }

  static Future<_DramaHit?> _searchTitle(
    String title, {
    http.Client? client,
  }) async {
    for (final base in [_base, _fallbackBase]) {
      final url =
          '$base/search?type=drama&keyword=${Uri.encodeComponent(title)}';
      final html = await _get(url, client: client);
      if (html == null) continue;
      final hits = _parseSearchResults(html);
      if (hits.isEmpty) continue;
      final best = _pickBestMatch(hits, title);
      if (best != null) return best;
      return hits.first;
    }
    return null;
  }

  static _DramaDetail _parseDetail(String html, String url) {
    final title = RegExp(
      r'<h1[^>]*>([^<]*)</h1>',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim() ?? '';
    final isMovie = url.contains('/drama-movie') ||
        RegExp(r'Genre:[^<]*\bMovie\b', caseSensitive: false)
            .hasMatch(html);
    final episodes = <_DramaEpisode>[];
    final listStart = html.indexOf('all-episode');
    if (listStart >= 0) {
      final listEnd = html.indexOf('</ul>', listStart);
      final block = listEnd >= 0
          ? html.substring(listStart, listEnd)
          : html.substring(listStart);
      final itemPattern = RegExp(
        r'<li[^>]*>(.*?)</li>',
        caseSensitive: false,
        dotAll: true,
      );
      for (final item in itemPattern.allMatches(block)) {
        final itemHtml = item.group(1)!;
        final href = RegExp(
          r'''<a\s[^>]*href="([^"]+)"''',
          caseSensitive: false,
        ).firstMatch(itemHtml)?.group(1);
        if (href == null || href.isEmpty) continue;
        final epTitle = RegExp(
          r'<h3[^>]*>([^<]*)</h3>',
          caseSensitive: false,
        ).firstMatch(itemHtml)?.group(1)?.trim() ?? '';
        final type = RegExp(
          r'''<span[^>]*class="[^"]*type[^"]*"[^>]*>([^<]*)</span>''',
          caseSensitive: false,
        ).firstMatch(itemHtml)?.group(1)?.trim() ?? '';
        final number = RegExp(r'episode\s*([0-9.]+)', caseSensitive: false)
            .firstMatch(epTitle)
            ?.group(1);
        episodes.add(_DramaEpisode(
          link: _resolveUrl(href, _base),
          title: epTitle.isNotEmpty ? epTitle : href,
          type: type,
          number: number == null
              ? null
              : int.tryParse(number.split('.').first),
        ));
      }
    }
    // The site lists the newest episode first; episode 1 goes first.
    return _DramaDetail(
      title: title,
      isMovie: isMovie,
      episodes: episodes.reversed.toList(growable: false),
    );
  }

  /// AES-256-CBC decrypt of a VidBasic crypto payload (base64).
  static String? _decryptVidBasic(String ciphertextB64) {
    try {
      final encrypter = Encrypter(
        AES(
          Key(Uint8List.fromList(utf8.encode(_vidBasicKey))),
          mode: AESMode.cbc,
        ),
      );
      return encrypter.decrypt(
        Encrypted(base64Decode(ciphertextB64.trim())),
        iv: IV(Uint8List.fromList(utf8.encode(_vidBasicIv))),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<ProviderLoadResult> _resolveVidBasic(
    String playerUrl,
    String embedUrl, {
    http.Client? client,
  }) async {
    final html = await _get(
      playerUrl,
      client: client,
      extraHeaders: {
        'Referer': embedUrl,
        'Origin': _vidBasicOrigin,
      },
    );
    if (html == null) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: the VidBasic player did not answer',
      );
    }
    final crypto = RegExp(
      r'''data-name=['"]crypto['"][^>]*data-value=['"]([^'"]+)['"]''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1) ??
        RegExp(
          r'''data-value=['"]([^'"]+)['"][^>]*data-name=['"]crypto['"]''',
          caseSensitive: false,
        ).firstMatch(html)?.group(1);
    if (crypto == null || crypto.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: the VidBasic player has no stream data',
      );
    }
    final streamUrl = _decryptVidBasic(crypto);
    if (streamUrl == null || !streamUrl.startsWith('http')) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: the VidBasic stream could not be decoded',
      );
    }
    final subtitles = <RegularSubtitleLinks>[];
    final subParam = Uri.tryParse(playerUrl)?.queryParameters['sub'];
    if (subParam != null && subParam.isNotEmpty) {
      final subUrl = _decryptVidBasic(subParam);
      if (subUrl != null && subUrl.startsWith('http')) {
        subtitles.add(RegularSubtitleLinks(
          url: subUrl,
          language: 'English',
        ));
      }
    }
    return ProviderLoadResult(
      success: true,
      videoLinks: [
        RegularVideoLinks(
          url: streamUrl,
          quality: 'auto',
          server: 'VidBasic',
          isM3U8: streamUrl.contains('.m3u8'),
          headers: {
            'Referer': '$_vidBasicOrigin/',
            'Origin': _vidBasicOrigin,
          },
        ),
      ],
      subtitleLinks: subtitles,
    );
  }

  static Future<ProviderLoadResult> _resolveEpisode(
    String episodeUrl, {
    http.Client? client,
  }) async {
    final episodeHtml = await _get(episodeUrl, client: client);
    if (episodeHtml == null) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: the episode page did not answer',
      );
    }
    final iframe = RegExp(
      r'''<iframe[^>]*src="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(episodeHtml)?.group(1);
    if (iframe == null || iframe.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: no player found on the episode page',
      );
    }
    final embedUrl = _resolveUrl(iframe, _vidBasicOrigin);
    final embedHtml = await _get(embedUrl, client: client);
    if (embedHtml == null) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: the embed page did not answer',
      );
    }
    final serverPattern = RegExp(
      r'''<li[^>]*data-video="([^"]+)"[^>]*>(.*?)</li>''',
      caseSensitive: false,
      dotAll: true,
    );
    String? thirdPlayer;
    String? direct;
    for (final match in serverPattern.allMatches(embedHtml)) {
      final video = match.group(1) ?? '';
      if (video.isEmpty) continue;
      if (video.contains('3rdplayer')) {
        thirdPlayer = video;
        break;
      }
      if (direct == null && _isDirectMedia(video)) {
        direct = video;
      }
    }
    if (thirdPlayer != null) {
      final playerUrl = _resolveUrl(thirdPlayer, _vidBasicOrigin);
      return _resolveVidBasic(playerUrl, embedUrl, client: client);
    }
    if (direct != null) {
      return ProviderLoadResult(
        success: true,
        videoLinks: [
          RegularVideoLinks(
            url: direct,
            quality: 'auto',
            isM3U8: _isDirectMediaM3U8(direct),
            headers: {'Referer': embedUrl},
          ),
        ],
      );
    }
    return const ProviderLoadResult(
      errorMessage:
          'Madurai: no playable server for this episode right now',
    );
  }

  static Future<ProviderLoadResult> _resolveDetail(
    _DramaDetail detail, {
    http.Client? client,
  }) async {
    if (detail.episodes.isEmpty) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: no episodes listed for this title',
      );
    }
    // Movies carry a single full-movie entry; series resolve by
    // episode number in loadEpisode.
    return _resolveEpisode(detail.episodes.first.link, client: client);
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
        errorMessage: 'Madurai: title is required for search',
      );
    }
    try {
      final hit = await _searchTitle(wantedTitle, client: client);
      if (hit == null) {
        return ProviderLoadResult(
          errorMessage: 'Madurai: no match found for "$wantedTitle"',
        );
      }
      final html = await _get(hit.link, client: client);
      if (html == null) {
        return const ProviderLoadResult(
          errorMessage: 'Madurai: the drama page did not answer',
        );
      }
      final detail = _parseDetail(html, hit.link);
      if (!detail.isMovie && detail.episodes.length > 1) {
        return const ProviderLoadResult(
          errorMessage:
              'Madurai: this title is a series, not a movie',
        );
      }
      return _resolveDetail(detail, client: client);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Madurai: $error');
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
        errorMessage: 'Madurai: title is required for search',
      );
    }
    if (seasonNumber <= 0 || episodeNumber <= 0) {
      return const ProviderLoadResult(
        errorMessage: 'Madurai: invalid season/episode number',
      );
    }
    try {
      final hit = await _searchTitle(wantedTitle, client: client);
      if (hit == null) {
        return ProviderLoadResult(
          errorMessage: 'Madurai: no match found for "$wantedTitle"',
        );
      }
      final html = await _get(hit.link, client: client);
      if (html == null) {
        return const ProviderLoadResult(
          errorMessage: 'Madurai: the drama page did not answer',
        );
      }
      final detail = _parseDetail(html, hit.link);
      _DramaEpisode? episode;
      for (final ep in detail.episodes) {
        if (ep.number == episodeNumber) {
          episode = ep;
          break;
        }
      }
      episode ??= episodeNumber <= detail.episodes.length
          ? detail.episodes[episodeNumber - 1]
          : null;
      if (episode == null) {
        return ProviderLoadResult(
          errorMessage:
              'Madurai: episode $episodeNumber not listed for "$wantedTitle"',
        );
      }
      return _resolveEpisode(episode.link, client: client);
    } catch (error) {
      return ProviderLoadResult(errorMessage: 'Madurai: $error');
    }
  }
}

class _DramaHit {
  const _DramaHit({required this.link, required this.title});

  final String link;
  final String title;
}

class _DramaEpisode {
  const _DramaEpisode({
    required this.link,
    required this.title,
    required this.type,
    required this.number,
  });

  final String link;
  final String title;
  final String type;
  final int? number;
}

class _DramaDetail {
  const _DramaDetail({
    required this.title,
    required this.isMovie,
    required this.episodes,
  });

  final String title;
  final bool isMovie;
  final List<_DramaEpisode> episodes;
}
