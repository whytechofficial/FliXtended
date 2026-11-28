import 'dart:convert';

import 'package:flixquest/video_providers/ddl.dart';
import 'package:flixquest/video_providers/hdhub4u.dart';
import 'package:flixquest/video_providers/moviesdrive.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Fixtures model the real pages probed 2026-11-28: MoviesDrive's
/// Typesense search (relative permalinks), archive pages, and the
/// HubCloud drive page's `var url`; HDHub4u's pingora search and
/// per-quality HubCloud links. The `s('o')` hop value was built from
/// `{"o":"https://example.com/next"}` with the app's own
/// base64 -> base64 -> ROT13 -> base64 order.

const _hopValue =
    'Y214WGFWWjNZblp1VlVVd2NGVmFObGxzT1hseVZGTm5jRlJyZVZsNlFXbHZSamxvVFV0MU1GWmhNRDA9';

String _moviesDriveSearchJson() => jsonEncode({
      'found': 2,
      'hits': [
        {
          'document': {
            'post_title':
                'Avatar Aang: The Last Airbender (2026) WEB-DL [Hindi DD5.1 + English DD5.1] 480p | 720p | 1080p | 4K 2160p SDR [x264/ESubs] | Full Movie',
            'permalink':
                '/avatar-aang-the-last-airbender-2026-web-dl-hindi-dd5-1-english-dd5-1-480p-720p-1080p-x264-esubs-full-movie/',
          },
        },
        {
          'document': {
            'post_title':
                'Avatar: Seven Havens (Season 1) 2026 [English] AMZN Series 720p 1080p - WEB-DL',
            'permalink': '/avatar-seven-havens-season-1-2026/',
          },
        },
      ],
    });

const _moviesDrivePostHtml = '''
<div class="entry-content">
<a href="https://mdrive.lol/archive/9781/">1080p HEVC [3.02 GB]</a>
<a href="https://mdrive.lol/archive/9771/">IMAX 2160p DV HDR H265 10bit HEVC [51.66 GB]</a>
<a href="https://mdrive.lol/archive/9772/">720p H264 [1.2 GB]</a>
</div>
''';

const _archiveHtml = '''
<div class="entry-content">
<a href="https://hubcloud.mov/drive/abc123">Download [1080p]</a>
</div>
''';

const _archiveHtmlGdFlix = '''
<div class="entry-content">
<a href="https://gdflix.vip/file/xyz789">Download [1080p]</a>
</div>
''';

const _hubCloudDriveHtml = '''
<html><body><script>var url = 'https://vcloud.example/xyz';</script></body></html>
''';

const _vcloudHtml = '''
<html><body>
<a class="btn btn-success" href="https://cloudflarestorage.example/avatar.mp4">Download File</a>
<a class="btn btn-secondary" href="https://gofile.io/d/abc">Gofile</a>
</body></html>
''';

const _gdFlixHtml = '''
<html><body>
<a class="btn btn-danger" href="https://gdflix.vip/download?url=https%3A%2F%2Fexample.com%2Favatar.mp4">Instant Download</a>
</body></html>
''';

String _hdHubSearchJson() => jsonEncode({
      'hits': [
        {
          'document': {
            'post_title': 'Avatar (2009) Hindi Dubbed 1080p',
            'permalink': 'https://new17.hdhub4u.cl/avatar-2009-hindi/',
          },
        },
      ],
    });

const _hdHubPostHtml = '''
<div class="entry-content">
<a href="https://hubcloud.mov/drive/hd1">1080p</a>
<a href="https://hubcloud.mov/drive/hd2">720p</a>
</div>
''';

const _hdHubPostHtmlReurl = '''
<html><body><script>var reurl = 'https://new17.hdhub4u.cl/avatar-2009-hindi/2';</script></body></html>
''';

MockClient _moviesDriveClient({
  String archiveHtml = _archiveHtml,
  List<String>? requested,
}) {
  return MockClient((http.Request request) async {
    final url = request.url.toString();
    requested?.add(url);
    final uri = request.url;
    if (uri.host == 'new5.moviesdrive.cyou' &&
        uri.path == '/search.php') {
      return http.Response(_moviesDriveSearchJson(), 200);
    }
    if (uri.host == 'new5.moviesdrive.cyou') {
      return http.Response(_moviesDrivePostHtml, 200);
    }
    if (uri.host == 'mdrive.lol') {
      return http.Response(archiveHtml, 200);
    }
    if (uri.host == 'hubcloud.mov') {
      return http.Response(_hubCloudDriveHtml, 200);
    }
    if (uri.host == 'vcloud.example') {
      return http.Response(_vcloudHtml, 200);
    }
    if (uri.host == 'gdflix.vip') {
      return http.Response(_gdFlixHtml, 200);
    }
    return http.Response('not found', 404);
  });
}

MockClient _hdHubClient({String postHtml = _hdHubPostHtml}) {
  return MockClient((http.Request request) async {
    final uri = request.url;
    if (uri.host == 'search.pingora.fyi') {
      return http.Response(_hdHubSearchJson(), 200);
    }
    if (uri.host == 'new17.hdhub4u.cl' &&
        uri.path == '/avatar-2009-hindi/2') {
      return http.Response(_hdHubPostHtml, 200);
    }
    if (uri.host == 'new17.hdhub4u.cl') {
      return http.Response(postHtml, 200);
    }
    if (uri.host == 'hubcloud.mov') {
      return http.Response(_hubCloudDriveHtml, 200);
    }
    if (uri.host == 'vcloud.example') {
      return http.Response(_vcloudHtml, 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  group('shared DDL helpers', () {
    test('rot13 rotates letters only', () {
      expect(Ddl.rot13('Hello, World!'), 'Uryyb, Jbeyq!');
      expect(Ddl.rot13(Ddl.rot13('abcXYZ019')), 'abcXYZ019');
    });

    test('qualityOf reads the label', () {
      expect(Ddl.qualityOf('1080p HEVC [3.02 GB]'), '1080p');
      expect(Ddl.qualityOf('IMAX 2160p DV HDR'), '2160p');
      expect(Ddl.qualityOf('Download'), 'Unknown');
    });

    test('pickStreamingLink prefers H.264 over HEVC at any quality '
        '(beta124)', () {
      final links = <(String, String)>[
        ('https://x/2160', 'IMAX 2160p DV HDR H265 10bit HEVC'),
        ('https://x/720', '720p H264'),
        ('https://x/1080', '1080p HEVC'),
      ];
      // 720p H.264 wins over 1080p HEVC: the phone cannot decode
      // 10-bit HEVC, and H.264 is the safe codec.
      expect(Ddl.pickStreamingLink(links), 'https://x/720');
      expect(
        Ddl.pickStreamingLink(links.sublist(0, 1)),
        'https://x/2160',
      );
    });

    test('pickStreamingLink keeps quality order within one codec', () {
      expect(
        Ddl.pickStreamingLink([
          ('https://x/720', '720p H264'),
          ('https://x/1080', '1080p x264'),
          ('https://x/480', '480p x264'),
        ]),
        'https://x/1080',
      );
      expect(
        Ddl.pickStreamingLink([
          ('https://x/1080hevc', '1080p HEVC'),
          ('https://x/720hevc', '720p HEVC'),
        ]),
        'https://x/1080hevc',
      );
    });

    test('codecRank orders AVC, unknown, HEVC, 10-bit HEVC', () {
      expect(Ddl.codecRank('1080p x264'), 0);
      expect(Ddl.codecRank('720p H264'), 0);
      expect(Ddl.codecRank('1080p H.264'), 0);
      expect(Ddl.codecRank('1080p'), 1);
      expect(Ddl.codecRank('Download'), 1);
      expect(Ddl.codecRank('1080p HEVC'), 2);
      expect(Ddl.codecRank('720p x265'), 2);
      expect(Ddl.codecRank('1080p 10Bit-HEVC'), 3);
      expect(Ddl.codecRank('2160p 10bit HEVC'), 3);
    });

    test('isZipUrl only matches archive paths', () {
      expect(Ddl.isZipUrl('https://x/file.mkv.zip'), isTrue);
      expect(
          Ddl.isZipUrl('https://x/file.mkv.zip?token=abc'), isTrue);
      expect(Ddl.isZipUrl('https://x/file.mkv'), isFalse);
      expect(Ddl.isZipUrl('https://x/zip/file.mp4'), isFalse);
      expect(Ddl.isZipUrl('https://x/FILE.MKV.ZIP'), isTrue);
    });

    test('preferQuality orders best first', () {
      expect(
        Ddl.preferQuality([
          ('https://x/720', '720p'),
          ('https://x/2160', '2160p'),
          ('https://x/1080', '1080p'),
          ('https://x/480', '480p'),
        ]),
        ['https://x/1080', 'https://x/720', 'https://x/2160',
            'https://x/480'],
      );
    });

    test('preferQuality puts H.264 first, 10-bit HEVC last (beta124)',
        () {
      expect(
        Ddl.preferQuality([
          ('https://x/1080hevc', '1080p HEVC'),
          ('https://x/720', '720p H264'),
          ('https://x/2160', '2160p x264'),
          ('https://x/1080bit', '1080p 10Bit-HEVC'),
        ]),
        [
          'https://x/720',
          'https://x/2160',
          'https://x/1080hevc',
          'https://x/1080bit',
        ],
      );
    });

    test('extractVcloudLink prefers var url over the button', () {
      const html = '''
<script>var url = 'https://vcloud.example/xyz';</script>
<a class="btn fa-file-download" href="https://other.example/file">DL</a>
''';
      expect(
        HubCloud.extractVcloudLink(html, 'https://hubcloud.mov/drive/x'),
        'https://vcloud.example/xyz',
      );
      expect(
        HubCloud.extractVcloudLink(
            '<a class="btn fa-file-download" href="https://other.example/file">DL</a>',
            'https://hubcloud.mov/drive/x'),
        'https://other.example/file',
      );
      expect(
        HubCloud.extractVcloudLink(
            '<p>nothing here</p>', 'https://hubcloud.mov/drive/x'),
        'https://hubcloud.mov/drive/x',
      );
    });
  });

  group('Ujjain (MoviesDrive)', () {
    test('resolves a movie through HubCloud (real fixture shapes)',
        () async {
      final result = await MoviesDrive.loadMovie(
        tmdbId: 1,
        title: 'Avatar Aang: The Last Airbender',
        client: _moviesDriveClient(),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks, isNotEmpty);
      expect(result.videoLinks!.single.url,
          'https://cloudflarestorage.example/avatar.mp4');
      expect(result.videoLinks!.single.server, 'CF Storage');
    });

    test('picks the H.264 archive over HEVC at any quality (beta124)',
        () async {
      // Fixture post: 1080p HEVC, 2160p 10-bit HEVC, 720p H264.
      // 720p H.264 wins: the phone has no 10-bit HEVC decoder.
      final requested = <String>[];
      await MoviesDrive.loadMovie(
        tmdbId: 1,
        title: 'Avatar Aang: The Last Airbender',
        client: _moviesDriveClient(requested: requested),
      );
      expect(
        requested.any((url) => url == 'https://mdrive.lol/archive/9772/'),
        isTrue,
      );
      expect(
        requested.any((url) => url.contains('/archive/9781/')),
        isFalse,
      );
      expect(
        requested.any((url) => url.contains('/archive/9771/')),
        isFalse,
      );
    });

    test('falls back to GDFlix when HubCloud is absent', () async {
      final result = await MoviesDrive.loadMovie(
        tmdbId: 1,
        title: 'Avatar Aang: The Last Airbender',
        client: _moviesDriveClient(archiveHtml: _archiveHtmlGdFlix),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/avatar.mp4');
      expect(result.videoLinks!.single.server, 'Instant Download');
    });

    test('no search match is a graceful not-found', () async {
      final client = MockClient((http.Request request) async {
        if (request.url.host == 'new5.moviesdrive.cyou') {
          return http.Response('{"found":0,"hits":[]}', 200);
        }
        return http.Response('not found', 404);
      });
      final result = await MoviesDrive.loadMovie(
        tmdbId: 1,
        title: 'No Such Movie',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Ujjain: no match'));
    });

    test('a search failure is a graceful not-found, not a throw', () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      final result = await MoviesDrive.loadMovie(
        tmdbId: 1,
        title: 'Avatar',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Ujjain'));
    });
  });

  group('HubCloud zip filtering (beta124)', () {
    test('a .zip file link is skipped, a playable link is kept',
        () async {
      const vcloudHtml = '''
<html><body>
<a class="btn btn-success" href="https://example.com/movie.mkv.zip">Download Zip</a>
<a class="btn btn-success" href="https://cloudflarestorage.example/avatar.mp4">Download File</a>
</body></html>
''';
      final client = MockClient((http.Request request) async {
        if (request.url.host == 'hubcloud.mov') {
          return http.Response(_hubCloudDriveHtml, 200);
        }
        if (request.url.host == 'vcloud.example') {
          return http.Response(vcloudHtml, 200);
        }
        return http.Response('not found', 404);
      });
      final links = await HubCloud.resolve(
        'https://hubcloud.mov/drive/abc123',
        client: client,
      );
      expect(links, hasLength(1));
      expect(links.single.url,
          'https://cloudflarestorage.example/avatar.mp4');
    });

    test('a zip-only page resolves to no links', () async {
      const vcloudHtml = '''
<html><body>
<a class="btn btn-success" href="https://example.com/movie.mkv.zip">Download Zip</a>
</body></html>
''';
      final client = MockClient((http.Request request) async {
        if (request.url.host == 'hubcloud.mov') {
          return http.Response(_hubCloudDriveHtml, 200);
        }
        if (request.url.host == 'vcloud.example') {
          return http.Response(vcloudHtml, 200);
        }
        return http.Response('not found', 404);
      });
      final links = await HubCloud.resolve(
        'https://hubcloud.mov/drive/abc123',
        client: client,
      );
      expect(links, isEmpty);
    });
  });

  group('Thanjavur (HDHub4u)', () {
    test('search replicates the site\'s own request: no cookie, '
        'limit=15 (beta124)', () async {
      http.Request? searchRequest;
      final client = MockClient((http.Request request) async {
        final uri = request.url;
        if (uri.host == 'search.pingora.fyi') {
          searchRequest = request;
          return http.Response(_hdHubSearchJson(), 200);
        }
        if (uri.host == 'new17.hdhub4u.cl') {
          return http.Response(_hdHubPostHtml, 200);
        }
        if (uri.host == 'hubcloud.mov') {
          return http.Response(_hubCloudDriveHtml, 200);
        }
        if (uri.host == 'vcloud.example') {
          return http.Response(_vcloudHtml, 200);
        }
        return http.Response('not found', 404);
      });
      final result = await HDHub4u.loadMovie(
        tmdbId: 1,
        title: 'Avatar',
        client: client,
      );
      expect(result.success, isTrue);
      expect(searchRequest, isNotNull);
      expect(searchRequest!.url.queryParameters['limit'], '15');
      expect(searchRequest!.url.queryParameters['q'], 'Avatar');
      // The beta123 request sent a hardcoded Vega-era cookie; the
      // site's own search.html sends no cookie at all.
      expect(searchRequest!.headers.containsKey('cookie'), isFalse);
      expect(
        searchRequest!.headers.values
            .any((value) => value.contains('xla=')),
        isFalse,
      );
    });

    test('resolves a movie through HubCloud', () async {
      final result = await HDHub4u.loadMovie(
        tmdbId: 1,
        title: 'Avatar',
        client: _hdHubClient(),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://cloudflarestorage.example/avatar.mp4');
    });

    test('follows a var reurl hop to the link page', () async {
      final result = await HDHub4u.loadMovie(
        tmdbId: 1,
        title: 'Avatar',
        client: _hdHubClient(postHtml: _hdHubPostHtmlReurl),
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://cloudflarestorage.example/avatar.mp4');
    });

    test('decodeObfuscatedHop round-trips the s(o) encoding', () {
      expect(HDHub4u.decodeObfuscatedHop(_hopValue),
          'https://example.com/next');
      expect(HDHub4u.decodeObfuscatedHop('garbage'), isNull);
      expect(HDHub4u.decodeObfuscatedHop(''), isNull);
    });

    test('a search failure is a graceful not-found, not a throw', () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      final result = await HDHub4u.loadMovie(
        tmdbId: 1,
        title: 'Avatar',
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Thanjavur'));
    });
  });

  group('loader routing', () {
    test('the loader routes Ujjain and Thanjavur for movies', () async {
      final ujjain = await ProviderLoader.loadMovieFromProvider(
        provider: VideoProvider.directMoviesDrive,
        movieId: 1,
        scraperApiUrl: 'https://scraper.example',
        title: 'Avatar Aang: The Last Airbender',
        client: _moviesDriveClient(),
      );
      expect(ujjain.success, isTrue);
      final thanjavur = await ProviderLoader.loadMovieFromProvider(
        provider: VideoProvider.directHdHub4u,
        movieId: 1,
        scraperApiUrl: 'https://scraper.example',
        title: 'Avatar',
        client: _hdHubClient(),
      );
      expect(thanjavur.success, isTrue);
    });

    test('Ujjain and Thanjavur are single constants', () {
      expect(VideoProvider.directMoviesDrive.displayName, 'Ujjain');
      expect(VideoProvider.directMoviesDrive.codeName, 'direct:moviesdrive');
      expect(VideoProvider.directMoviesDrive.type,
          VideoProviderType.directMoviesDrive);
      expect(VideoProvider.defaultOrder, contains('direct:moviesdrive'));
      expect(VideoProvider.directHdHub4u.displayName, 'Thanjavur');
      expect(VideoProvider.directHdHub4u.codeName, 'direct:hdhub4u');
      expect(VideoProvider.directHdHub4u.type,
          VideoProviderType.directHdHub4u);
      expect(VideoProvider.defaultOrder, contains('direct:hdhub4u'));
    });
  });
}
