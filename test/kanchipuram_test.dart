import 'dart:convert';
import 'dart:typed_data';

import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
    Kanchipuram.configure(
      hosts: Kanchipuram.defaultApiHosts,
      identities: Kanchipuram.defaultHostIdentities,
      playerDomainFallback: Kanchipuram.defaultPlayerDomainFallback,
      resolveHost: Kanchipuram.defaultResolveHost,
      enabled: true,
    );
  });

  tearDown(() {
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
    Kanchipuram.nowOverride = null;
  });

  test('provider metadata matches Aadil spec', () {
    expect(VideoProvider.directKanchipuram.displayName, 'Kanchipuram');
    expect(
      VideoProvider.directKanchipuram.contentDescription,
      'Movies & Series | Multi-audio dubs | Hindi · Tamil · Telugu · Malayalam · Kannada',
    );
    expect(VideoProvider.defaultOrder, contains('direct:kanchipuram'));
    expect(
      Kanchipuram.configuredIdentities.any((h) => h.contains('moviebox.ph')),
      isFalse,
    );
  });

  test('HKDF-SHA256, key derivation, HMAC signature, and AES-256-GCM round-trip', () {
    final shared = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final salt = Uint8List.fromList(List<int>.generate(16, (i) => 0xa0 + i));
    final keys = Kanchipuram.derivePlayV2Keys(
      sharedSecret: shared,
      salt: salt,
      kid: 'kid-1',
      site: 'h5.aoneroom.com',
    );
    expect(keys.aesKey.length, 32);
    expect(keys.signKey.length, 32);
    expect(keys.aesKey, isNot(equals(keys.signKey)));

    // Deterministic output for identical vector inputs.
    final keys2 = Kanchipuram.derivePlayV2Keys(
      sharedSecret: shared,
      salt: salt,
      kid: 'kid-1',
      site: 'h5.aoneroom.com',
    );
    expect(keys2.aesKey, equals(keys.aesKey));
    expect(keys2.signKey, equals(keys.signKey));

    final session = PlayV2CryptoSession(
      kid: 'kid-1',
      site: 'h5.aoneroom.com',
      aesKey: keys.aesKey,
      signKey: keys.signKey,
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
    );
    final headers = Kanchipuram.buildPlayV2Headers(
      session: session,
      method: 'GET',
      pathAndQuery: '/wefeed-h5api-bff/subject/play/v2?subjectId=1&se=0&ep=0&detailPath=x&streamSignType=1',
      requestId: 'req-fixed-1',
      timestamp: '1700000000',
      fingerprint: 'fp-fixed-1',
    );
    expect(headers['X-Play-Key-Id'], 'kid-1');
    expect(headers['X-Play-Request-Id'], 'req-fixed-1');
    expect(headers['X-Play-Sign-Version'], '1');
    expect(headers['X-Play-Timestamp'], '1700000000');
    expect(headers['X-Play-Fingerprint'], 'fp-fixed-1');
    expect(headers['X-Play-Signature'], isNotEmpty);

    final iv = Uint8List.fromList(List<int>.generate(12, (i) => i + 5));
    final aad = Kanchipuram.encodePlayV2Aad(
      kid: 'kid-1',
      site: 'h5.aoneroom.com',
      requestId: 'req-fixed-1',
    );
    final enc = Kanchipuram.encryptPlayV2ForTest(
      aesKey: keys.aesKey,
      iv: iv,
      aad: aad,
      plaintext: jsonEncode({
        'streams': [
          {'id': 's1', 'resolutions': '480', 'url': 'https://cdn.example/v.mp4'},
        ],
      }),
    );
    final dec = Kanchipuram.decryptPlayV2Payload(
      session: session,
      requestId: 'req-fixed-1',
      payload: {'iv': enc.ivB64Url, 'ciphertext': enc.ciphertextB64Url},
    );
    expect(dec, isNotNull);
    expect((dec!['streams'] as List).first['resolutions'], '480');

    // Wrong requestId in AAD must fail decryption.
    final wrongAad = Kanchipuram.decryptPlayV2Payload(
      session: session,
      requestId: 'req-other',
      payload: {'iv': enc.ivB64Url, 'ciphertext': enc.ciphertextB64Url},
    );
    expect(wrongAad, isNull);
  });

  test('stripSuffixTags removes [Language] and [CAM] while keeping language label', () {
    final s1 = Kanchipuram.stripSuffixTags('Manjummel Boys [Hindi] [CAM]');
    expect(s1.cleanTitle, 'Manjummel Boys');
    expect(s1.dubLanguage, 'Hindi');

    final s2 = Kanchipuram.stripSuffixTags('Scene [Malayalam]');
    expect(s2.cleanTitle, 'Scene');
    expect(s2.dubLanguage, 'Malayalam');
  });

  test('pickMatchingSubjects rejects subjectType 6 (music) and year mismatch', () {
    final matches = Kanchipuram.pickMatchingSubjects(
      [
        {'subjectId': '1', 'subjectType': 6, 'title': 'Premalu', 'releaseDate': '2024-02-09', 'detailPath': 'song'},
        {'subjectId': '2', 'subjectType': 1, 'title': 'Premalu', 'releaseDate': '2018-01-01', 'detailPath': 'old'},
        {'subjectId': '3', 'subjectType': 1, 'title': 'Premalu [Hindi]', 'releaseDate': '2024-02-09', 'detailPath': 'premalu-hi'},
      ],
      title: 'Premalu',
      isTv: false,
      releaseYear: 2024,
    );
    expect(matches, hasLength(1));
    expect(matches.first['subjectId'], '3');
  });

  test('parseDubs keeps audio only, Original first, hi/ta/te/ml/kn/en order, cap 6', () {
    final dubs = Kanchipuram.parseDubs([
      {'subjectId': '1', 'lanName': 'Arabic sub', 'lanCode': 'ar', 'original': false, 'type': 1, 'detailPath': 'a-sub'},
      {'subjectId': '2', 'lanName': 'Russian dub', 'lanCode': 'ru', 'original': false, 'type': 0, 'detailPath': 'ru'},
      {'subjectId': '3', 'lanName': 'Kannada dub', 'lanCode': 'kn', 'original': false, 'type': 0, 'detailPath': 'kn'},
      {'subjectId': '4', 'lanName': 'Malayalam dub', 'lanCode': 'ml', 'original': false, 'type': 0, 'detailPath': 'ml'},
      {'subjectId': '5', 'lanName': 'Original Audio', 'lanCode': 'ta', 'original': true, 'type': 0, 'detailPath': 'orig'},
      {'subjectId': '6', 'lanName': 'Hindi dub', 'lanCode': 'hi', 'original': false, 'type': 0, 'detailPath': 'hi'},
      {'subjectId': '7', 'lanName': 'Tamil dub', 'lanCode': 'ta', 'original': false, 'type': 0, 'detailPath': 'ta'},
      {'subjectId': '8', 'lanName': 'Telugu dub', 'lanCode': 'te', 'original': false, 'type': 0, 'detailPath': 'te'},
    ]);

    expect(dubs.map((d) => d.label).toList(), [
      'Original',
      'Hindi',
      'Tamil',
      'Telugu',
      'Malayalam',
      'Kannada',
    ]);
  });

  test('full Play v2 flow: JWT bootstrap, keyword-only search, signed play/v2, never calls legacy /subject/play', () async {
    final calls = <String>[];
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 3));
    final saltB64 = base64UrlEncode(salt).replaceAll('=', '');
    String? activeKid;
    Uint8List? serverAesKey;
    var domainCalls = 0;

    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      expect(req.url.path, isNot(equals('/wefeed-h5api-bff/subject/play')));
      expect(req.headers['x-client-info'], '{"timezone":"Asia/Kolkata"}');
      expect(req.headers['x-request-lang'], 'en');

      if (req.url.path == '/wefeed-h5api-bff/subject/ranking-list') {
        return http.Response('{}', 200, headers: {'x-client-token': 'ct-1'});
      }
      if (req.url.path == '/wefeed-h5api-bff/home') {
        expect(req.headers['X-Client-Token'], 'ct-1');
        return http.Response(
          '{}',
          200,
          headers: {'x-user': jsonEncode({'token': 'jwt-abc'})},
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/search') {
        expect(req.headers['Authorization'], 'Bearer jwt-abc');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body.keys.toList(), ['keyword']);
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'items': [
                {
                  'subjectId': '100',
                  'subjectType': 1,
                  'title': 'Oppenheimer',
                  'releaseDate': '2023-07-21',
                  'detailPath': 'opp-en',
                },
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/detail') {
        return http.Response('missing', 404); // detail must NOT gate play
      }
      if (req.url.path == '/wefeed-h5api-bff/media-player/get-domain') {
        domainCalls++;
        final d = domainCalls == 1 ? 'https://old-player.example' : 'https://mzfi.me';
        return http.Response(jsonEncode({'code': 0, 'data': d}), 200);
      }
      if (req.url.path == '/wefeed-h5api-bff/play/crypto/session') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['v'], 1);
        final clientPub = body['client_public_key'] as String;
        activeKid = 'kid-live';
        final shared = Kanchipuram.computeEcdhSharedSecret(
          privateKey: serverPair.privateKey,
          serverPublicKeyB64Url: clientPub,
        );
        serverAesKey = Kanchipuram.derivePlayV2Keys(
          sharedSecret: shared,
          salt: salt,
          kid: activeKid!,
          site: 'h5.aoneroom.com',
        ).aesKey;
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'kid': activeKid,
              'salt': saltB64,
              'server_public_key': serverPair.publicKeyB64Url,
              'site': 'h5.aoneroom.com',
              'ttl': 1800,
            },
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/play/v2') {
        expect(req.url.queryParameters['streamSignType'], '1');
        expect(req.headers['X-Play-Key-Id'], 'kid-live');
        expect(req.headers['X-Play-Request-Id'], isNotEmpty);
        expect(req.headers['X-Play-Sign-Version'], '1');
        expect(req.headers['X-Play-Timestamp'], isNotEmpty);
        expect(req.headers['X-Play-Signature'], isNotEmpty);
        expect(req.headers['X-Play-Fingerprint'], isNotEmpty);
        // Simulate first play 403 forcing player-domain rediscovery once.
        if (req.headers['Origin'] == 'https://old-player.example') {
          return http.Response('forbidden', 403);
        }
        expect(req.headers['Origin'], 'https://mzfi.me');
        expect(req.headers['Referer'], contains('https://mzfi.me/movies/opp-en?id=100&type=/movie/detail'));
        final reqId = req.headers['X-Play-Request-Id']!;
        final aad = Kanchipuram.encodePlayV2Aad(
          kid: activeKid!,
          site: 'h5.aoneroom.com',
          requestId: reqId,
        );
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: Uint8List.fromList(List<int>.generate(12, (i) => i + 1)),
          aad: aad,
          plaintext: jsonEncode({
            'streams': [
              {'id': 'st-100', 'resolutions': '480', 'url': 'https://cdn.example/480.mp4'},
            ],
          }),
        );
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {'iv': enc.ivB64Url, 'ciphertext': enc.ciphertextB64Url},
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/caption') {
        expect(req.url.queryParameters['id'], 'st-100');
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'captions': [
                {'lan': 'en', 'lanName': 'English', 'url': 'https://cdn.example/en.srt'},
              ],
            },
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final result = await Kanchipuram.loadMovie(
      tmdbId: 872585,
      title: 'Oppenheimer',
      releaseYear: 2023,
      client: client,
    );

    expect(result.success, isTrue);
    expect(result.videoLinks, hasLength(1));
    expect(result.videoLinks!.first.quality, '480p');
    expect(result.videoLinks!.first.server, 'Original');
    expect(result.subtitleLinks, hasLength(1));
    expect(domainCalls, 2);
    expect(
      calls.indexOf('GET /wefeed-h5api-bff/subject/ranking-list'),
      lessThan(calls.indexOf('GET /wefeed-h5api-bff/home')),
    );
  });

  test('search-miss falls back to NetMirror resolve and retries once on 429', () async {
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 7));
    final saltB64 = base64UrlEncode(salt).replaceAll('=', '');
    Uint8List? serverAesKey;
    var searchCalls = 0;

    final client = MockClient((req) async {
      if (req.url.path == '/wefeed-h5api-bff/subject/ranking-list') {
        return http.Response('{}', 200, headers: {'x-user': jsonEncode({'token': 'jwt'})});
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/search') {
        searchCalls++;
        if (searchCalls == 1) return http.Response('rate limited', 429);
        // Only returns music (subjectType 6) — must trigger resolve fallback!
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'items': [
                {'subjectId': 'm1', 'subjectType': 6, 'title': 'Premalu'},
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path == '/api/aoneroom/resolve') {
        return http.Response(
          jsonEncode({
            'dubs': [
              {'language': 'Malayalam', 'lanCode': 'ml', 'sid': '200', 'dp': 'premalu-ml', 'isOriginal': true},
              {'language': 'Hindi', 'lanCode': 'hi', 'sid': '201', 'dp': 'premalu-hi'},
            ],
          }),
          200,
        );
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
          kid: 'kid-r',
          site: 'h5.aoneroom.com',
        ).aesKey;
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'kid': 'kid-r',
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
          kid: 'kid-r',
          site: 'h5.aoneroom.com',
          requestId: reqId,
        );
        final sid = req.url.queryParameters['subjectId'];
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: Uint8List.fromList(List<int>.generate(12, (i) => i + 2)),
          aad: aad,
          plaintext: jsonEncode({
            'streams': [
              {'id': 's-$sid', 'resolutions': '480', 'url': 'https://cdn.example/$sid.mp4'},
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

    final result = await Kanchipuram.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(searchCalls, 2); // 429 retry happened once.
    expect(result.success, isTrue);
    expect(result.videoLinks!.map((l) => l.server).toList(), ['Original', 'Hindi']);
  });
}
