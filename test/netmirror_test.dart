import 'dart:convert';
import 'dart:typed_data';

import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String _b64Url(Uint8List bytes) => base64UrlEncode(bytes).replaceAll('=', '');

Uint8List _seqBytes(int length, [int start = 1]) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

Map<String, dynamic> _liveSessionResponse({
  required String kidB64,
  required String saltB64,
  required String serverPubB64,
  String site = 'mzfi.me',
}) =>
    <String, dynamic>{
      'code': 0,
      'message': 'ok',
      'mode': 'encrypted',
      'crypto': <String, dynamic>{
        'status': 'ok',
        'v': 1,
        'kid': kidB64,
        'site': site,
        'server_public_key': serverPubB64,
        'salt': saltB64,
        'expires_at': '1797993533',
        'server_time': '1797991733',
      },
    };

void main() {
  setUp(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
  });

  test('parseEmbedToken scrapes data-et attribute', () {
    expect(
      NetMirror.parseEmbedToken('<div id="player" data-et="abc123.xyz"></div>'),
      'abc123.xyz',
    );
    expect(NetMirror.parseEmbedToken('<html><body>none</body></html>'), isNull);
  });

  test('parseDiscoveredBase accepts plain URL, bare host, and JSON payload', () {
    expect(NetMirror.parseDiscoveredBase('https://net81.cc/'), 'https://net81.cc');
    expect(NetMirror.parseDiscoveredBase('net82.cc'), 'https://net82.cc');
    expect(
      NetMirror.parseDiscoveredBase('{"domain":"https://net83.cc/watch"}'),
      'https://net83.cc',
    );
    expect(NetMirror.parseDiscoveredBase(''), isNull);
  });

  test('defaultBases uses netmirror.film/.movie/.live (never net11.cc / netmirror.fast)', () {
    expect(
      NetMirror.defaultBases,
      [
        'https://netmirror.film',
        'https://netmirror.movie',
        'https://netmirror.live',
      ],
    );
    expect(NetMirror.defaultBases.any((b) => b.contains('net11.cc')), isFalse);
    expect(NetMirror.defaultBases.any((b) => b.contains('netmirror.fast')), isFalse);
  });

  test('embed fallback runs when dub path misses and labels diagnostic', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add(req.url.path);
      if (req.url.path.startsWith('/watch-tmdb/')) {
        return http.Response('<div data-et="tok123"></div>', 200);
      }
      if (req.url.path == '/api/embed-tmdb/1165067') {
        return http.Response(
          jsonEncode({
            'ok': true,
            'streams': [
              {'url': 'https://cdn.example/master.m3u8', 'resolution': 1080},
            ],
          }),
          200,
        );
      }
      if (req.url.path.startsWith('/api/variants-tmdb/')) {
        return http.Response('{"ok":false}', 200);
      }
      if (req.url.path == '/api/aoneroom/resolve') {
        return http.Response('{"ok":false}', 200);
      }
      return http.Response('not found', 404);
    });

    final res = await NetMirror.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(res.success, isTrue);
    expect(calls, contains('/api/variants-tmdb/movie/1165067'));
    expect(res.diagnostic, contains('embed fallback (single audio)'));
    expect(res.diagnostic, contains('embedMax=1080'));
    expect(res.diagnostic, contains('base=netmirror.film'));
  });

  test('fallback chain: embed noSource -> resolve -> shared Play v2, noSource NOT cached', () async {
    final calls = <String>[];
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final kid16 = _b64Url(_seqBytes(16, 4));
    final salt32Bytes = _seqBytes(32, 11);
    final salt32 = _b64Url(salt32Bytes);
    Uint8List? serverAesKey;

    final client = MockClient((req) async {
      calls.add(req.url.path);
      if (req.url.path.startsWith('/watch-tmdb/')) {
        return http.Response('<div data-et="tok123"></div>', 200);
      }
      if (req.url.path == '/api/embed-tmdb/1165067') {
        return http.Response('{"ok":true,"noSource":true}', 200);
      }
      if (req.url.path == '/api/aoneroom/resolve') {
        return http.Response(
          jsonEncode({
            'dubs': [
              {'language': 'Original', 'sid': '200', 'dp': 'premalu-ml', 'isOriginal': true},
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/media-player/get-domain') {
        return http.Response(jsonEncode({'code': 0, 'data': 'https://mzfi.me'}), 200);
      }
      if (req.url.path == '/wefeed-h5api-bff/home') {
        final h = req.url.queryParameters['host']!;
        return http.Response(
          '{}',
          200,
          headers: {'x-user': jsonEncode({'token': 'jwt-$h'})},
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/play/crypto/session') {
        expect(req.headers['Origin'], 'https://mzfi.me');
        expect(req.headers['Referer'], 'https://mzfi.me/');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final shared = Kanchipuram.computeEcdhSharedSecret(
          privateKey: serverPair.privateKey,
          serverPublicKeyB64Url: body['client_public_key'] as String,
        );
        serverAesKey = Kanchipuram.derivePlayV2Keys(
          sharedSecret: shared,
          salt: salt32Bytes,
          kid: kid16,
          site: 'mzfi.me',
        ).aesKey;
        return http.Response(
          jsonEncode(
            _liveSessionResponse(
              kidB64: kid16,
              saltB64: salt32,
              serverPubB64: serverPair.publicKeyB64Url,
              site: 'mzfi.me',
            ),
          ),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/download') {
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'downloads': [
                {
                  'id': 's1',
                  'resolutions': 480,
                  'url': 'https://cdn.example/p.mp4',
                  'size': 800000000,
                  'vipLocked': false,
                },
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/play/v2') {
        expect(req.headers['Origin'], 'https://mzfi.me');
        final reqId = req.headers['X-Play-Request-Id']!;
        final aad = Kanchipuram.encodePlayV2Aad(
          kid: kid16,
          site: 'mzfi.me',
          requestId: reqId,
        );
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: _seqBytes(12, 4),
          aad: aad,
          plaintext: jsonEncode({
            'streams': [
              {'id': 's1', 'resolutions': '480', 'url': 'https://cdn.example/p.mp4'},
            ],
          }),
        );
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'v': 1,
              'kid': kid16,
              'request_id': reqId,
              'iv': enc.ivB64Url,
              'ciphertext': enc.ciphertextB64Url,
            },
          }),
          200,
        );
      }
      return http.Response('ok', 200);
    });

    final first = await NetMirror.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(first.success, isTrue);
    expect(NetMirror.resolveCacheSize, 1);

    // Second open retries embed (noSource NOT cached) and reuses cached resolve.
    calls.clear();
    final second = await NetMirror.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(second.success, isTrue);
    expect(calls, contains('/api/embed-tmdb/1165067'));
    expect(calls, isNot(contains('/api/aoneroom/resolve')));
  });

  test('Beta 167 Fix 2: embed noSource -> resolve miss never calls Kanchipuram search and fails honestly', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add(req.url.toString());
      if (req.url.path.startsWith('/watch-tmdb/')) {
        return http.Response('<div data-et="tok123"></div>', 200);
      }
      if (req.url.path == '/api/embed-tmdb/1402181') {
        return http.Response('{"ok":true,"noSource":true}', 200);
      }
      if (req.url.path == '/api/aoneroom/resolve') {
        return http.Response('{"ok":false}', 200);
      }
      return http.Response('not found', 404);
    });

    final result = await NetMirror.loadMovie(
      tmdbId: 1402181,
      title: 'Scene',
      releaseYear: 2026,
      client: client,
    );
    expect(result.success, isFalse);
    expect(result.diagnostic, contains('reason=noSource'));
    expect(calls.any((u) => u.contains('wefeed-h5api-bff/subject/search')), isFalse);
    expect(calls.any((u) => u.contains('wefeed-h5-bff/web/subject/play')), isFalse);
  });

  test('embed noSource -> resolve miss -> classic token-gated', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add(req.url.toString());
      if (req.url.path.startsWith('/watch-tmdb/')) {
        return http.Response('<div data-et="tok123"></div>', 200);
      }
      if (req.url.path == '/api/embed-tmdb/1402181') {
        return http.Response('{"ok":true,"noSource":true}', 200);
      }
      if (req.url.path == '/api/aoneroom/resolve') {
        return http.Response('{"ok":false}', 200);
      }
      if (req.url.host == 'api2.imdb4.shop' && req.url.path.startsWith('/api/search2/')) {
        return http.Response(
          jsonEncode({
            'searchResult': [
              {'id': 'c1', 't': 'Scene [Hindi]', 'y': '2025'},
            ],
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final result = await NetMirror.loadMovie(
      tmdbId: 1402181,
      title: 'Scene',
      releaseYear: 2025,
      client: client,
    );
    expect(result.success, isFalse);
    expect(result.errorMessage, 'Not available on Nalanda');
    expect(
      result.diagnostic,
      'Nalanda: base=netmirror.film resolve miss → embed primary base=netmirror.film embedMax=0 upgrade=none probes=0/0 reason=noSource → classic token-gated',
    );
    expect(calls.any((u) => u.contains('api2.imdb4.shop/api/search2/Scene')), isTrue);
  });

  test('parseDubsResponse puts Original first and caps at 6', () {
    final dubs = NetMirror.parseDubsResponse({
      'dubs': [
        {'language': 'Hindi', 'sid': '1', 'dp': '/hi'},
        {'language': 'Tamil', 'sid': '2', 'dp': '/ta'},
        {'language': 'Original', 'sid': '3', 'dp': '/orig', 'isOriginal': true},
        {'language': 'Telugu', 'sid': '4', 'dp': '/te'},
        {'language': 'Malayalam', 'sid': '5', 'dp': '/ml'},
        {'language': 'Kannada', 'sid': '6', 'dp': '/kn'},
        {'language': 'Bengali', 'sid': '7', 'dp': '/bn'},
      ],
    });
    expect(dubs.length, 6);
    expect(dubs.first.label, 'Original');
    expect(dubs.any((d) => d.label == 'Bengali'), isFalse);
  });
}
