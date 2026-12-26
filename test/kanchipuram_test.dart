import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/names.dart';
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
  String mode = 'encrypted',
  String status = 'ok',
  int v = 1,
  String site = 'mzfi.me',
  String expiresAt = '1797993533',
  String serverTime = '1797991733',
}) =>
    <String, dynamic>{
      'code': 0,
      'message': 'ok',
      'mode': mode,
      'crypto': <String, dynamic>{
        'status': status,
        'v': v,
        'kid': kidB64,
        'site': site,
        'server_public_key': serverPubB64,
        'salt': saltB64,
        'expires_at': expiresAt,
        'server_time': serverTime,
      },
    };

void main() {
  setUp(() {
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
    Kanchipuram.nowOverride = null;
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

  test('Fix 1: parseCryptoSessionResponse handles live crypto{} shape, validates fields, clamps TTL, anchors server_time', () {
    final clientPair = Kanchipuram.generateEcdhP256KeyPair();
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final kid16 = _b64Url(_seqBytes(16, 10));
    final salt32 = _b64Url(_seqBytes(32, 40));
    final fixedNow = DateTime.utc(2026, 12, 23, 2, 0, 0);

    // Valid exact live shape (string epochs, no data, no ttl).
    final ok = Kanchipuram.parseCryptoSessionResponse(
      _liveSessionResponse(
        kidB64: kid16,
        saltB64: salt32,
        serverPubB64: serverPair.publicKeyB64Url,
        site: 'mzfi.me',
        expiresAt: '1797993533',
        serverTime: '1797991733',
      ),
      privateKey: clientPair.privateKey,
      now: fixedNow,
    );
    expect(ok, isNotNull);
    expect(ok!.kid, kid16);
    expect(ok.site, 'mzfi.me');
    expect(ok.expiresAt.difference(fixedNow).inSeconds, 1800);
    expect(ok.timestampSeconds(fixedNow), '1797991733');
    expect(
      ok.timestampSeconds(fixedNow.add(const Duration(seconds: 42))),
      '1797991775',
    );

    // TTL clamped down to 1800 max.
    final clampedHigh = Kanchipuram.parseCryptoSessionResponse(
      _liveSessionResponse(
        kidB64: kid16,
        saltB64: salt32,
        serverPubB64: serverPair.publicKeyB64Url,
        expiresAt: '1797999999',
        serverTime: '1797991733',
      ),
      privateKey: clientPair.privateKey,
      now: fixedNow,
    );
    expect(clampedHigh!.expiresAt.difference(fixedNow).inSeconds, 1800);

    // TTL clamped up to 60 min.
    final clampedLow = Kanchipuram.parseCryptoSessionResponse(
      _liveSessionResponse(
        kidB64: kid16,
        saltB64: salt32,
        serverPubB64: serverPair.publicKeyB64Url,
        expiresAt: '1797991743',
        serverTime: '1797991733',
      ),
      privateKey: clientPair.privateKey,
      now: fixedNow,
    );
    expect(clampedLow!.expiresAt.difference(fixedNow).inSeconds, 60);

    // Reject wrong mode, status, v, kid length, salt length.
    expect(
      Kanchipuram.parseCryptoSessionResponse(
        _liveSessionResponse(
          kidB64: kid16,
          saltB64: salt32,
          serverPubB64: serverPair.publicKeyB64Url,
          mode: 'plain',
        ),
        privateKey: clientPair.privateKey,
        now: fixedNow,
      ),
      isNull,
    );
    expect(
      Kanchipuram.parseCryptoSessionResponse(
        _liveSessionResponse(
          kidB64: kid16,
          saltB64: salt32,
          serverPubB64: serverPair.publicKeyB64Url,
          status: 'disabled',
        ),
        privateKey: clientPair.privateKey,
        now: fixedNow,
      ),
      isNull,
    );
    expect(
      Kanchipuram.parseCryptoSessionResponse(
        _liveSessionResponse(
          kidB64: kid16,
          saltB64: salt32,
          serverPubB64: serverPair.publicKeyB64Url,
          v: 2,
        ),
        privateKey: clientPair.privateKey,
        now: fixedNow,
      ),
      isNull,
    );
    expect(
      Kanchipuram.parseCryptoSessionResponse(
        _liveSessionResponse(
          kidB64: _b64Url(_seqBytes(15)),
          saltB64: salt32,
          serverPubB64: serverPair.publicKeyB64Url,
        ),
        privateKey: clientPair.privateKey,
        now: fixedNow,
      ),
      isNull,
    );
    expect(
      Kanchipuram.parseCryptoSessionResponse(
        _liveSessionResponse(
          kidB64: kid16,
          saltB64: _b64Url(_seqBytes(16)),
          serverPubB64: serverPair.publicKeyB64Url,
        ),
        privateKey: clientPair.privateKey,
        now: fixedNow,
      ),
      isNull,
    );
  });

  test('Fix 2: binary canonical bytes fixed vector, HMAC signature, requestId, fingerprint, envelope checks', () {
    final queryParams = <String, String>{
      'subjectId': '100',
      'se': '0',
      'ep': '0',
      'detailPath': 'scene-GFSj4NrKu17',
      'streamSignType': '1',
    };
    const kid = 'AQIDBAUGBwgJCgsMDQ4PEA';
    const requestId = 'ERITFRYXGBkaGxwdHh8gIQ';
    const timestamp = '1797991733';

    final canonical = Kanchipuram.buildPlayV2CanonicalBytes(
      queryParams: queryParams,
      kid: kid,
      requestId: requestId,
      timestamp: timestamp,
    );

    // Independently build the exact spec byte sequence:
    // utf8("wefeed-play-sign-v1") || u32BE(count) || sorted(lp(k)||lp(v)) ||
    // lp(kid) || lp(requestId) || lp("1") || lp(timestamp)
    final expected = BytesBuilder(copy: false);
    Uint8List u32be(int n) =>
        (ByteData(4)..setUint32(0, n, Endian.big)).buffer.asUint8List();
    void lp(String s) {
      final b = utf8.encode(s);
      expected.add(u32be(b.length));
      expected.add(b);
    }

    expected.add(utf8.encode('wefeed-play-sign-v1'));
    expected.add(u32be(5));
    for (final kv in const [
      ('detailPath', 'scene-GFSj4NrKu17'),
      ('ep', '0'),
      ('se', '0'),
      ('streamSignType', '1'),
      ('subjectId', '100'),
    ]) {
      lp(kv.$1);
      lp(kv.$2);
    }
    lp(kid);
    lp(requestId);
    lp('1');
    lp(timestamp);
    final expectedBytes = expected.takeBytes();
    expect(canonical, equals(expectedBytes));

    final signKey = _seqBytes(32, 0x20);
    final expectedSig = _b64Url(
      Uint8List.fromList(
        crypto.Hmac(crypto.sha256, signKey).convert(expectedBytes).bytes,
      ),
    );
    expect(
      Kanchipuram.signPlayV2Request(signKey: signKey, canonicalBytes: canonical),
      expectedSig,
    );

    // Generated request ID must be 22-char unpadded base64url (16 random bytes).
    final genId = Kanchipuram.generatePlayV2RequestId();
    expect(genId.length, 22);
    expect(RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(genId), isTrue);
    expect(base64Url.decode(base64Url.normalize(genId)).length, 16);

    // Structured fingerprint shape.
    final fp = Kanchipuram.buildPlayV2Fingerprint('https://mzfi.me');
    final fpJson =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(fp))))
            as Map<String, dynamic>;
    expect(fpJson, <String, dynamic>{
      'v': 1,
      'd': <String, dynamic>{},
      'url': 'https://mzfi.me',
      'pId': 'spa-mb-videoplay',
    });

    // Header builder uses binary canonical + server time.
    final aesKey = _seqBytes(32, 0x50);
    final session = PlayV2CryptoSession(
      kid: kid,
      site: 'mzfi.me',
      aesKey: aesKey,
      signKey: signKey,
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      serverTimeSeconds: 1797991733,
      createdAt: DateTime.utc(2026, 12, 23, 2, 0, 0),
    );
    final headers = Kanchipuram.buildPlayV2Headers(
      session: session,
      queryParams: queryParams,
      playerDomain: 'https://mzfi.me',
      requestId: requestId,
      timestamp: timestamp,
    );
    expect(headers['X-Play-Key-Id'], kid);
    expect(headers['X-Play-Request-Id'], requestId);
    expect(headers['X-Play-Sign-Version'], '1');
    expect(headers['X-Play-Timestamp'], timestamp);
    expect(headers['X-Play-Signature'], expectedSig);
    expect(headers['X-Play-Fingerprint'], fp);

    // AES-256-GCM decrypt round-trip + v/kid/request_id envelope validation.
    final iv = _seqBytes(12, 5);
    final aad = Kanchipuram.encodePlayV2Aad(
      kid: kid,
      site: 'mzfi.me',
      requestId: requestId,
    );
    final enc = Kanchipuram.encryptPlayV2ForTest(
      aesKey: aesKey,
      iv: iv,
      aad: aad,
      plaintext: jsonEncode({
        'streams': [
          {'id': 's1', 'resolutions': '480', 'url': 'https://cdn.example/v.mp4'},
        ],
      }),
    );
    expect(
      Kanchipuram.decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: {
          'v': 1,
          'kid': kid,
          'request_id': requestId,
          'iv': enc.ivB64Url,
          'ciphertext': enc.ciphertextB64Url,
        },
      ),
      isNotNull,
    );
    expect(
      Kanchipuram.decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: {
          'v': 2,
          'kid': kid,
          'request_id': requestId,
          'iv': enc.ivB64Url,
          'ciphertext': enc.ciphertextB64Url,
        },
      ),
      isNull,
    );
    expect(
      Kanchipuram.decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: {
          'v': 1,
          'kid': 'wrong-kid',
          'request_id': requestId,
          'iv': enc.ivB64Url,
          'ciphertext': enc.ciphertextB64Url,
        },
      ),
      isNull,
    );
    expect(
      Kanchipuram.decryptPlayV2Payload(
        session: session,
        requestId: requestId,
        payload: {
          'v': 1,
          'kid': kid,
          'request_id': 'wrong-req',
          'iv': enc.ivB64Url,
          'ciphertext': enc.ciphertextB64Url,
        },
      ),
      isNull,
    );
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

  test('Fix 3: discovers domain first, retries next identity before resolve fallback, caches JWT per identity, sends Origin/Referer everywhere, enforces 480p guest cap', () async {
    final calls = <String>[];
    final homeHosts = <String>[];
    final searchAuths = <String>[];
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final kid16 = _b64Url(_seqBytes(16, 1));
    final salt32Bytes = _seqBytes(32, 20);
    final salt32 = _b64Url(salt32Bytes);
    Uint8List? serverAesKey;

    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      expect(req.url.path, isNot(equals('/wefeed-h5api-bff/subject/play')));
      expect(req.headers['x-client-info'], '{"timezone":"Asia/Kolkata"}');
      expect(req.headers['x-request-lang'], 'en');

      if (req.url.path == '/wefeed-h5api-bff/subject/ranking-list') {
        return http.Response('gone', 404);
      }
      if (req.url.path == '/wefeed-h5api-bff/media-player/get-domain') {
        return http.Response(jsonEncode({'code': 0, 'data': 'https://mzfi.me'}), 200);
      }
      if (req.url.path == '/wefeed-h5api-bff/home') {
        final h = req.url.queryParameters['host']!;
        homeHosts.add(h);
        expect(req.headers['Origin'], 'https://$h');
        expect(req.headers['Referer'], 'https://$h/');
        return http.Response(
          '{}',
          200,
          headers: {'x-user': jsonEncode({'token': 'jwt-$h'})},
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/subject/search') {
        expect(req.headers['Origin'], 'https://mzfi.me');
        expect(req.headers['Referer'], 'https://mzfi.me/');
        final auth = req.headers['Authorization']!;
        searchAuths.add(auth);
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body.keys.toList(), ['keyword']);
        // Miss on first identity (mzfi.me), hit on second identity (movieboxonline.net).
        if (auth == 'Bearer jwt-mzfi.me') {
          return http.Response(
            jsonEncode({'code': 0, 'data': {'items': []}}),
            200,
          );
        }
        expect(auth, 'Bearer jwt-movieboxonline.net');
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'items': [
                {
                  'subjectId': '100',
                  'subjectType': 1,
                  'title': 'Scene',
                  'releaseDate': '2026-11-06',
                  'detailPath': 'scene-GFSj4NrKu17',
                },
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path == '/wefeed-h5api-bff/detail') {
        expect(req.headers['Origin'], 'https://mzfi.me');
        expect(req.headers['Referer'], 'https://mzfi.me/');
        expect(req.headers['Authorization'], 'Bearer jwt-movieboxonline.net');
        return http.Response('missing', 404);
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
      if (req.url.path == '/wefeed-h5api-bff/subject/play/v2') {
        expect(req.headers['Origin'], 'https://mzfi.me');
        expect(req.headers['Referer'], contains('https://mzfi.me/movies/scene-GFSj4NrKu17?id=100&type=/movie/detail'));
        final reqId = req.headers['X-Play-Request-Id']!;
        expect(reqId.length, 22);
        final aad = Kanchipuram.encodePlayV2Aad(
          kid: kid16,
          site: 'mzfi.me',
          requestId: reqId,
        );
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: _seqBytes(12, 1),
          aad: aad,
          plaintext: jsonEncode({
            'playConfig': {'maxResolution': 480},
            'streams': [
              {'id': 'st-1080', 'resolutions': '1080', 'url': 'https://cdn.example/1080.mp4'},
              {'id': 'st-480', 'resolutions': '480', 'url': 'https://cdn.example/480.mp4'},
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
      if (req.url.path == '/wefeed-h5api-bff/subject/caption') {
        expect(req.headers['Origin'], 'https://mzfi.me');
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
      tmdbId: 1402181,
      title: 'Scene',
      releaseYear: 2026,
      client: client,
    );

    expect(result.success, isTrue);
    // Guest maxResolution=480 must drop leaked 1080 stream.
    expect(result.videoLinks, hasLength(1));
    expect(result.videoLinks!.first.quality, '480p');
    expect(result.videoLinks!.first.url, 'https://cdn.example/480.mp4');
    // Domain discovered BEFORE /home bootstrap.
    expect(
      calls.indexOf('GET /wefeed-h5api-bff/media-player/get-domain'),
      lessThan(calls.indexOf('GET /wefeed-h5api-bff/home')),
    );
    // Never hit resolve fallback because second identity matched.
    expect(calls, isNot(contains('GET /api/aoneroom/resolve')));
    // Tried mzfi.me then movieboxonline.net and cached JWT per identity.
    expect(homeHosts, ['mzfi.me', 'movieboxonline.net']);
    expect(searchAuths, ['Bearer jwt-mzfi.me', 'Bearer jwt-movieboxonline.net']);
    expect(calls, isNot(contains('GET /wefeed-h5api-bff/subject/ranking-list')));
  });

  test('search-miss falls back to NetMirror resolve and retries once on 429', () async {
    final serverPair = Kanchipuram.generateEcdhP256KeyPair();
    final kid16 = _b64Url(_seqBytes(16, 3));
    final salt32Bytes = _seqBytes(32, 7);
    final salt32 = _b64Url(salt32Bytes);
    Uint8List? serverAesKey;
    var firstIdentitySearchCalls = 0;

    final client = MockClient((req) async {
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
      if (req.url.path == '/wefeed-h5api-bff/subject/search') {
        if (req.headers['Authorization'] == 'Bearer jwt-mzfi.me') {
          firstIdentitySearchCalls++;
          if (firstIdentitySearchCalls == 1) {
            return http.Response('rate limited', 429);
          }
        }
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
      if (req.url.path == '/wefeed-h5api-bff/play/crypto/session') {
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
      if (req.url.path == '/wefeed-h5api-bff/subject/play/v2') {
        final reqId = req.headers['X-Play-Request-Id']!;
        final aad = Kanchipuram.encodePlayV2Aad(
          kid: kid16,
          site: 'mzfi.me',
          requestId: reqId,
        );
        final sid = req.url.queryParameters['subjectId'];
        final enc = Kanchipuram.encryptPlayV2ForTest(
          aesKey: serverAesKey!,
          iv: _seqBytes(12, 2),
          aad: aad,
          plaintext: jsonEncode({
            'streams': [
              {'id': 's-$sid', 'resolutions': '480', 'url': 'https://cdn.example/$sid.mp4'},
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

    final result = await Kanchipuram.loadMovie(
      tmdbId: 1165067,
      title: 'Premalu',
      releaseYear: 2024,
      client: client,
    );
    expect(firstIdentitySearchCalls, 2); // 429 retry happened once.
    expect(result.success, isTrue);
    expect(result.videoLinks!.map((l) => l.server).toList(), ['Original', 'Hindi']);
  });
}
