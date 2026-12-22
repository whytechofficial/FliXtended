import 'dart:convert';
import 'dart:typed_data';

import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    Kanchipuram.clearSession();
  });

  tearDown(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    Kanchipuram.clearSession();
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

  test('defaultBases uses net78.cc only (never net11.cc / net79.cc / netmirrorr.net)', () {
    expect(NetMirror.defaultBases, ['https://net78.cc']);
  });

  test('fallback chain: embed noSource -> resolve -> shared Play v2, noSource NOT cached', () async {
    final calls = <String>[];
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
    final saltB64 = base64UrlEncode(salt).replaceAll('=', '');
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
      if (req.url.path == '/wefeed-h5api-bff/subject/ranking-list') {
        return http.Response('{}', 200, headers: {'x-user': jsonEncode({'token': 'jwt'})});
      }
      if (req.url.path == '/wefeed-h5api-bff/media-player/get-domain') {
        return http.Response(jsonEncode({'code': 0, 'data': 'https://mzfi.me'}), 200);
      }
      if (req.url.path == '/wefeed-h5api-bff/play/crypto/session') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final shared = Kanchipuram.computeEcdhSharedSecret(
          privateKey: serverPair.privateKey,
          serverPublicKeyB64Url: body['client_public_key'] as String,
        );
        serverAesKey = Kanchipuram.derivePlayV2Keys(
          sharedSecret: shared,
          salt: salt,
          kid: 'kid-n',
          site: 'h5.aoneroom.com',
        ).aesKey;
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'kid': 'kid-n',
              'salt': saltB64,
              'server_public_key': serverPair.publicKeyB64Url,
              'site': 'h5.aoneroom.com',
            },
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/play/v2') {
        final reqId = req.headers['X-Play-Request-Id']!;
        final aad = Kanchipuram.encodePlayV2Aad(
          kid: 'kid-n',
          site: 'h5.aoneroom.com',
          requestId: reqId,
        );
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: Uint8List.fromList(List<int>.generate(12, (i) => i + 4)),
          aad: aad,
          plaintext: jsonEncode({
            'streams': [
              {'id': 's1', 'resolutions': '480', 'url': 'https://cdn.example/p.mp4'},
            ],
          }),
        );
        return http.Response(
          jsonEncode({'code': 0, 'data': {'iv': enc.ivB64Url, 'ciphertext': enc.ciphertextB64Url}}),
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

  test('embed noSource -> resolve miss -> classic search returns honest not found', () async {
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
