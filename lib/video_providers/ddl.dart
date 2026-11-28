import 'dart:convert';

import 'package:http/http.dart' as http;

import 'common.dart';

/// Shared download-site (DDL) plumbing for the Indian resolvers
/// (MoviesDrive / HDHub4u), ported from the Vega providers repo
/// (`Zenda-Cross/vega-providers`): the HubCloud and GDFlix extractors
/// plus the archive-page unwrapping both providers share.
///
/// What it deliberately does NOT port:
///  - Vega's hardcoded `cf_clearance` cookie (stale — February 2026)
///    and its WebView captcha solver: the app has no in-app solver,
///    so a Cloudflare challenge on HubCloud/GDFlix means not-found
///    here, not a prompt. Sending a stale clearance would be worse
///    than sending none.
///  - Gofile links: Vega resolves them by executing gofile's
///    `wt.obf.js` in a JS engine (`new Function`), which Dart cannot
///    do. Gofile links are skipped, not faked.
///  - The DDL post pages link to per-quality archive pages; the
///    quality preference below picks a streamable 1080p first — a
///    2160p file is 20-30 GB and a 480p file is a last resort.
abstract final class Ddl {
  static const _timeout = Duration(seconds: 20);
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static Map<String, String> _headers(String referer) => {
        'User-Agent': _userAgent,
        'Referer': referer,
      };

  static Future<http.Response?> _get(
    String url,
    String referer, {
    http.Client? client,
  }) async {
    try {
      final response = await (client == null
              ? http.get(Uri.parse(url), headers: _headers(referer))
              : client.get(Uri.parse(url), headers: _headers(referer)))
          .timeout(_timeout);
      return response;
    } catch (_) {
      return null;
    }
  }

  /// Follows redirects manually (up to [maxHops]) and returns the
  /// final URL, so a redirect chain that lands on a Google user-
  /// content link can be read — `http.get` follows redirects but
  /// does not expose the final URL.
  static Future<String> _followRedirects(
    String url,
    String referer, {
    http.Client? client,
    int maxHops = 5,
  }) async {
    var current = url;
    for (var hop = 0; hop < maxHops; hop++) {
      try {
        final request = http.Request('GET', Uri.parse(current))
          ..headers.addAll(_headers(referer))
          ..followRedirects = false;
        final streamed = await (client == null
                ? request.send()
                : client.send(request))
            .timeout(_timeout);
        final location = streamed.headers['location'];
        if ((streamed.statusCode == 301 ||
                streamed.statusCode == 302 ||
                streamed.statusCode == 303 ||
                streamed.statusCode == 307 ||
                streamed.statusCode == 308) &&
            location != null &&
            location.isNotEmpty) {
          await streamed.stream.drain<void>();
          final next = Uri.parse(location);
          current = next.hasScheme
              ? location
              : Uri.parse(current).resolve(location).toString();
          continue;
        }
        await streamed.stream.drain<void>();
        return current;
      } catch (_) {
        return current;
      }
    }
    return current;
  }

  /// Numeric quality of a label ("1080p" -> 1080, "4k" -> 2160).
  /// Unknown labels score 0.
  static int qualityValue(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('2160') || lower.contains('4k')) return 2160;
    final match = RegExp(r'(\d{3,4})p').firstMatch(lower);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    return 0;
  }

  /// Picks the streaming quality: 1080p first, then 720p, then the
  /// highest available below 1080p, then 2160p (huge files) last.
  /// [links] are (url, anchorText) pairs. Beta124: the codec is the
  /// primary key — an H.264 file wins over an HEVC one at any
  /// quality, because the target phone has no 10-bit HEVC decoder
  /// (on-device log 2026-11-28: Avatar Seven Havens 1080p 10-bit
  /// fails NO_EXCEEDS_CAPABILITIES).
  static String? pickStreamingLink(List<(String, String)> links) {
    if (links.isEmpty) return null;
    String? best;
    var bestCodec = 1 << 30;
    var bestScore = -1;
    for (final (url, text) in links) {
      final codec = codecRank(text);
      final q = qualityValue(text);
      var score = q;
      if (q == 1080) score = 10000;
      if (q == 720) score = 9000;
      if (q == 2160) score = 100;
      if (codec < bestCodec ||
          (codec == bestCodec && score > bestScore)) {
        bestCodec = codec;
        bestScore = score;
        best = url;
      }
    }
    return best ?? links.first.$1;
  }

  /// Codec preference of a label or URL: 0 = H.264/AVC (x264, h264,
  /// avc) — the codec guaranteed to play on the target phone;
  /// 1 = unknown; 2 = HEVC (x265, h265, hevc); 3 = 10-bit HEVC
  /// (the phone has no 10-bit HEVC decoder). Used as the primary
  /// key when choosing among per-quality links.
  static int codecRank(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('10bit') ||
        lower.contains('10-bit') ||
        lower.contains('10 bit')) {
      return 3;
    }
    if (lower.contains('x264') ||
        lower.contains('h264') ||
        lower.contains('h.264') ||
        lower.contains('avc')) {
      return 0;
    }
    if (lower.contains('hevc') ||
        lower.contains('x265') ||
        lower.contains('h265') ||
        lower.contains('h.265')) {
      return 2;
    }
    return 1;
  }

  /// True when [url] points at a .zip archive (path before any query
  /// string ends in .zip). ExoPlayer cannot play archives — the
  /// on-device log showed Avatar: Fire and Ash resolving to a .zip
  /// (error 3003). Such links are skipped, never returned.
  static bool isZipUrl(String url) {
    final path = url.split('?').first.toLowerCase();
    return path.endsWith('.zip');
  }

  /// Canonical quality label of a piece of anchor text: "1080p",
  /// "720p", "2160p", "480p", "360p", or "Unknown".
  static String qualityOf(String text) {
    final value = qualityValue(text);
    if (value > 0) return '${value}p';
    return 'Unknown';
  }

  /// Orders (url, qualityLabel) pairs by streaming preference —
  /// 1080p first, then 720p, then 2160p, then the rest descending —
  /// and returns just the URLs, best first. Beta124: the codec is
  /// the primary key (H.264 first, 10-bit HEVC last), so a 720p
  /// H.264 link outranks a 1080p HEVC one.
  static List<String> preferQuality(List<(String, String)> links) {
    final ranked = links.map((entry) {
      final value = qualityValue(entry.$2);
      var rank = 5;
      if (value == 1080) rank = 0;
      if (value == 720) rank = 1;
      if (value == 2160) rank = 2;
      if (value == 480) rank = 3;
      if (value == 360) rank = 4;
      return (entry.$1, codecRank(entry.$2), rank, value);
    }).toList(growable: false);
    ranked.sort((a, b) {
      if (a.$2 != b.$2) return a.$2.compareTo(b.$2);
      if (a.$3 != b.$3) return a.$3.compareTo(b.$3);
      return b.$4.compareTo(a.$4);
    });
    return ranked.map((entry) => entry.$1).toList(growable: false);
  }

  /// ROT13 of [value]: A-Z and a-z each rotate 13 places; anything
  /// else passes through. Used by the HDHub4u `s('o')` page hop.
  static String rot13(String value) {
    final out = StringBuffer();
    for (final code in value.codeUnits) {
      if (code >= 65 && code <= 90) {
        out.writeCharCode(65 + (code - 65 + 13) % 26);
      } else if (code >= 97 && code <= 122) {
        out.writeCharCode(97 + (code - 97 + 13) % 26);
      } else {
        out.writeCharCode(code);
      }
    }
    return out.toString();
  }

  /// All `<a href="...">text</a>` pairs in [html], with the anchor
  /// text whitespace-collapsed. A tiny regex parser — the app has no
  /// HTML package, and these pages are regular enough for it.
  static List<(String, String)> anchors(String html) {
    final out = <(String, String)>[];
    final pattern = RegExp(
      r'<a\s[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    for (final match in pattern.allMatches(html)) {
      final href = match.group(1)?.trim() ?? '';
      if (href.isEmpty) continue;
      final text = (match.group(2) ?? '')
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      out.add((href, text));
    }
    return out;
  }

  /// Archive-page links (`mdrive.lol/archive/<id>/`) on a DDL post
  /// page, as (url, anchorText) pairs.
  static List<(String, String)> archiveLinks(String html) {
    return anchors(html)
        .where((entry) => entry.$1.contains('/archive/'))
        .toList(growable: false);
  }
}

/// HubCloud file-host resolution, ported from Vega's
/// `providers/extractors/hubcloud.ts`.
///
/// Flow: hubcloud drive page -> `var url = '...'` (or a double-atob
/// script) gives the vcloud link -> the vcloud page's download
/// buttons give file-host links, mapped to direct URLs per host.
/// A Cloudflare challenge anywhere in the chain returns no links.
abstract final class HubCloud {
  static String _baseOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return url;
    return '${uri.scheme}://${uri.host}';
  }

  static String _decodeBase64(String value) {
    try {
      return utf8.decode(base64Decode(value.trim()));
    } catch (_) {
      return '';
    }
  }

  /// The vcloud link hidden in a HubCloud drive page: a double-atob
  /// script, a `var url = '...'` (optionally `...?r=<base64>`), or the
  /// big download button's parent link. Returns '' when none is found.
  static String extractVcloudLink(String html, String fallbackUrl) {
    final doubleAtob = RegExp(
      r'''(?:var|let|const)\s+\w+\s*=\s*atob\(atob\(['"]([^'"]+)['"]\)\)''',
    ).firstMatch(html);
    if (doubleAtob != null) {
      final decoded = _decodeBase64(_decodeBase64(doubleAtob.group(1)!));
      if (decoded.isNotEmpty) return decoded;
    }
    final varUrl = RegExp(
      r"""var\s+url\s*=\s*['"]([^'"]+)['"]""",
    ).firstMatch(html);
    if (varUrl != null) {
      final raw = varUrl.group(1)!;
      final rPart = raw.split('r=').length > 1
          ? raw.split('r=').last
          : '';
      final decoded = rPart.isNotEmpty ? _decodeBase64(rPart) : '';
      if (decoded.isNotEmpty) return decoded;
      return raw;
    }
    final button = RegExp(
      r'''<a[^>]*class="[^"]*fa-file-download[^"]*"[^>]*href="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(html);
    if (button != null) return button.group(1)!;
    return fallbackUrl;
  }

  static int _priority(String server) {
    final s = server.toLowerCase();
    if (s.contains('cf storage') || s.contains('storage')) return 1;
    if (s.contains('cf worker') || s.contains('worker')) return 2;
    if (s.contains('pixeldrain')) return 3;
    if (s.contains('fastdl') || s.contains('fsl')) return 4;
    if (s.contains('hubcdn')) return 5;
    if (s.contains('gdrive') || s.contains('google')) return 6;
    return 10;
  }

  /// Resolves one HubCloud drive link to playable file links.
  static Future<List<RegularVideoLinks>> resolve(
    String url, {
    http.Client? client,
  }) async {
    final base = _baseOf(url);
    final first = await Ddl._get(url, '$base/', client: client);
    if (first == null || first.statusCode != 200) {
      return const [];
    }
    final firstHtml = first.body;

    // Gofile buttons are skipped: resolving them needs gofile's
    // wt.obf.js executed in a JS engine, which Dart cannot do.
    var vcloudLink = extractVcloudLink(firstHtml, url);
    if (vcloudLink.startsWith('/')) vcloudLink = '$base$vcloudLink';
    if (vcloudLink.contains('gofile.io')) return const [];

    var vcloudHtml = '';
    if (vcloudLink.isNotEmpty && vcloudLink != url) {
      final vcloud = await Ddl._get(vcloudLink, '$base/', client: client);
      if (vcloud != null && vcloud.statusCode == 200) {
        vcloudHtml = vcloud.body;
      }
    }

    // Download buttons on the vcloud page: success (file hosts),
    // danger (instant), secondary (resume). The class attribute may
    // list btn-success/btn-danger/btn-secondary in any order.
    final links = <({String url, String server})>[];
    final seen = <String>{};
    void addLink(String link, String server) {
      if (link.isEmpty || !seen.add(link)) return;
      links.add((url: link, server: server));
    }

    final buttonPattern = RegExp(
      r'''<a\s[^>]*href="([^"]+)"[^>]*>''',
      caseSensitive: false,
      dotAll: true,
    );
    for (final match in buttonPattern.allMatches(vcloudHtml)) {
      final whole = match.group(0)!;
      final href = match.group(1)!;
      final cls = RegExp(r'''class="([^"]*)"''', caseSensitive: false)
              .firstMatch(whole)
              ?.group(1)
              ?.toLowerCase() ??
          '';
      if (!cls.contains('btn-success') &&
          !cls.contains('btn-danger') &&
          !cls.contains('btn-secondary')) {
        continue;
      }
      final link = _mapButtonLink(href, firstHtml, vcloudHtml);
      if (link == null) continue;
      addLink(link.$1, link.$2);
    }

    // A Pixeldrain redirect token on either page overrides the plain
    // link with the direct API download URL.
    final pixelDrain = _pixelDrainRedirect(firstHtml) ??
        _pixelDrainRedirect(vcloudHtml);
    if (pixelDrain != null) {
      addLink(pixelDrain, 'Pixeldrain');
    }

    links.sort((a, b) => _priority(a.server).compareTo(_priority(b.server)));
    // Archives never play in ExoPlayer (beta124: Avatar Fire and
    // Ash resolved to a .zip); drop them before returning.
    return links
        .where((entry) => !Ddl.isZipUrl(entry.url))
        .map((entry) => RegularVideoLinks(
              url: entry.url,
              quality: entry.server,
              server: entry.server,
              isM3U8: entry.url.contains('.m3u8'),
              headers: {
                'User-Agent': Ddl._userAgent,
                'Referer': '$base/',
              },
            ))
        .toList(growable: false);
  }

  static String? _pixelDrainRedirect(String html) {
    final match = RegExp(
      r"""var\s+pxl\s*=\s*['"]([^'"]+)['"];?""",
      caseSensitive: false,
    ).firstMatch(html);
    return match?.group(1);
  }

  /// Maps one vcloud download-button href to (directUrl, server).
  /// Returns null when the href is not a known file host.
  static (String, String)? _mapButtonLink(
    String href,
    String firstHtml,
    String vcloudHtml,
  ) {
    if (href.contains('pixeld')) {
      if (href.contains('api')) return (href, 'Pixeldrain');
      final redirected =
          _pixelDrainRedirect(firstHtml) ?? _pixelDrainRedirect(vcloudHtml);
      if (redirected != null) return (redirected, 'Pixeldrain');
      final token = href.split('/').last.split('?').first;
      final base = href.split('/').sublist(0, href.split('/').length - 2).join('/');
      return ('$base/api/file/$token?download', 'Pixeldrain');
    }
    if (href.contains('.dev') && !href.contains('/?id=')) {
      return (href, 'CF Worker');
    }
    if (href.contains('hubcloud') || href.contains('/?id=')) {
      // Resolved lazily by the caller via _followRedirects; keep the
      // link itself — the player follows it. Marked GDrive because
      // these chains usually land on a Google user-content file.
      return (href, 'GDrive (download only)');
    }
    if (href.contains('gofile.io')) return null; // needs JS, skipped
    if (href.contains('cloudflarestorage')) return (href, 'CF Storage');
    if (href.contains('fastdl') || href.contains('fsl.')) {
      return (href, 'FastDl');
    }
    if (href.contains('hubcdn') && !href.contains('/?id=')) {
      return (href, 'HubCdn');
    }
    if (href.contains('.mkv') || href.contains('?token=')) {
      return (href, 'CF Worker');
    }
    return null;
  }

  /// Follows a hubcloud `/?id=` chain to its final URL (usually a
  /// Google user-content file). Used by callers that need the real
  /// file URL rather than the redirector.
  static Future<String> followIdLink(
    String url, {
    http.Client? client,
  }) async {
    final resolved = await Ddl._followRedirects(url, '${_baseOf(url)}/',
        client: client);
    if (resolved.contains('?link=')) {
      return resolved.split('?link=').last;
    }
    return resolved;
  }
}

/// GDFlix file-host resolution, ported from Vega's
/// `providers/extractors/gdflix.ts`.
///
/// ResumeCloud: the secondary button leads to a resume page whose
/// success button is the file. Instant: the danger button is either
/// a direct `?url=` link or a redirect chain to the file.
abstract final class GdFlix {
  static Future<List<RegularVideoLinks>> resolve(
    String url, {
    http.Client? client,
  }) async {
    final base = HubCloud._baseOf(url);
    final first = await Ddl._get(url, '$base/', client: client);
    if (first == null || first.statusCode != 200) return const [];
    var html = first.body;
    final links = <RegularVideoLinks>[];
    final seen = <String>{};
    void addLink(String link, String server) {
      if (link.isEmpty || Ddl.isZipUrl(link) || !seen.add(link)) return;
      links.add(RegularVideoLinks(
        url: link,
        quality: server,
        server: server,
        isM3U8: link.contains('.m3u8'),
        headers: {'User-Agent': Ddl._userAgent, 'Referer': '$base/'},
      ));
    }

    // The page may bounce through a location.replace first.
    final onload = RegExp(
      r'''onload[^>]*location\.replace\(['"]([^'"]+)['"]\)''',
      caseSensitive: false,
    ).firstMatch(html);
    if (onload != null) {
      final next = await Ddl._get(onload.group(1)!, '$base/',
          client: client);
      if (next != null && next.statusCode == 200) html = next.body;
    }

    // ResumeCloud: .btn-secondary -> resume page -> .btn-success.
    final secondary = _buttonHref(html, 'btn-secondary');
    if (secondary != null && secondary.isNotEmpty) {
      if (secondary.contains('indexbot')) {
        final resume = await _resumeBot(secondary, client: client);
        if (resume != null) addLink(resume, 'ResumeBot');
      } else {
        final resumeUrl =
            secondary.startsWith('http') ? secondary : '$base$secondary';
        final resumePage =
            await Ddl._get(resumeUrl, url, client: client);
        if (resumePage != null && resumePage.statusCode == 200) {
          final success = _buttonHref(resumePage.body, 'btn-success');
          if (success != null) addLink(success, 'ResumeCloud');
        }
      }
    }

    // Instant: .btn-danger -> direct ?url=, or a redirect chain.
    final danger = _buttonHref(html, 'btn-danger');
    if (danger != null && danger.startsWith('http')) {
      if (danger.contains('url=')) {
        final direct = Uri.decodeComponent(danger.split('url=').last);
        if (direct.startsWith('http')) {
          addLink(direct, 'Instant Download');
        }
      } else {
        final resolved = await Ddl._followRedirects(danger, url,
            client: client);
        if (resolved != danger && resolved.startsWith('http')) {
          addLink(resolved, 'Instant Download');
        }
      }
    }
    return links;
  }

  static String? _buttonHref(String html, String buttonClass) {
    final pattern = RegExp(
      r'''<a\s[^>]*class="[^"]*''' +
          buttonClass +
          r'''[^"]*"[^>]*href="([^"]+)"''',
      caseSensitive: false,
    );
    return pattern.firstMatch(html)?.group(1);
  }

  /// The indexbot ResumeBot flow: fetch the token + download path
  /// from the bot page, then POST the token for the file URL. The
  /// session cookie comes from the bot page response when present.
  static Future<String?> _resumeBot(
    String botUrl, {
    http.Client? client,
  }) async {
    try {
      final page = await Ddl._get(botUrl, botUrl, client: client);
      if (page == null || page.statusCode != 200) return null;
      final token = RegExp(r"""formData\.append\('token', '([a-f0-9]+)'\)""")
          .firstMatch(page.body)
          ?.group(1);
      final path = RegExp(r'''/download\?id=([a-zA-Z0-9/+]+)''')
          .firstMatch(page.body)
          ?.group(1);
      if (token == null || path == null) return null;
      final baseUrl = botUrl.split('/download').first;
      final uri = Uri.parse('$baseUrl/download?id=$path');
      final headers = <String, String>{
        'Referer': botUrl,
        'Content-Type': 'application/x-www-form-urlencoded',
      };
      final setCookie = page.headers['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty) {
        headers['Cookie'] = setCookie.split(';').first;
      }
      final response = await (client == null
              ? http.post(uri, headers: headers, body: {'token': token})
              : client.post(uri, headers: headers, body: {'token': token}))
          .timeout(Ddl._timeout);
      if (response.statusCode != 200) return null;
      final obj = jsonDecode(response.body);
      final downloadUrl = obj is Map<String, dynamic>
          ? obj['url']?.toString()
          : null;
      return downloadUrl?.isNotEmpty == true ? downloadUrl : null;
    } catch (_) {
      return null;
    }
  }
}

/// ROT13, used by HDHub4u's `s('o','...')` link encoding.
String rot13(String input) => input.replaceAllMapped(
      RegExp(r'[a-zA-Z]'),
      (match) {
        final code = match.group(0)!.codeUnitAt(0);
        final base = code <= 0x5A ? 0x41 : 0x61;
        return String.fromCharCode(((code - base + 13) % 26) + base);
      },
    );

/// HDHub4u's post-page link encoding: base64 -> base64 -> ROT13 ->
/// base64 -> JSON, whose `o` field is itself base64 for the next URL.
/// Returns null when the payload does not decode.
String? decodeHdHub4uString(String encoded) {
  try {
    var decoded = utf8.decode(base64Decode(encoded));
    decoded = utf8.decode(base64Decode(decoded));
    decoded = rot13(decoded);
    decoded = utf8.decode(base64Decode(decoded));
    final obj = jsonDecode(decoded);
    if (obj is! Map<String, dynamic>) return null;
    final inner = obj['o']?.toString() ?? '';
    if (inner.isEmpty) return null;
    return utf8.decode(base64Decode(inner));
  } catch (_) {
    return null;
  }
}
