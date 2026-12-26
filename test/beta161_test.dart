import 'dart:convert';

import 'package:flixquest/screens/common/player/player_feedback_ui.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flixquest/video_providers/youtube.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _b64Url(Uint8List bytes) => base64UrlEncode(bytes).replaceAll('=', '');

Uint8List _seqBytes(int length, [int start = 1]) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = (_) => Duration.zero;
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = null;
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
  });

  test('Fix 1: Kanchipuram.defaultResolveHost points to netmirror.film', () {
    expect(Kanchipuram.defaultResolveHost, 'https://netmirror.film');
  });

  test('Fix 1: Nalanda persists last-known-good base, falls through on failure, and clears after repeated failure', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'nalanda_last_good_base': 'https://stale.example',
    });
    final probed = <String>[];
    final failoverClient = MockClient((req) async {
      probed.add(req.url.host);
      if (req.url.host == 'stale.example') {
        return http.Response('down', 503);
      }
      if (req.url.host == 'netmirror.film') {
        return http.Response(
          '{"ok":false,"mode":"none","noSource":true,"needToken":true}',
          200,
        );
      }
      return http.Response('down', 500);
    });

    final winner = await NetMirror.resolveBaseForTesting(client: failoverClient);
    expect(winner, 'https://netmirror.film');
    expect(probed, containsAll(['stale.example', 'netmirror.film']));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('nalanda_last_good_base'), 'https://netmirror.film');

    // Clear only in-memory cache (simulating app relaunch), then fail ALL hosts twice.
    NetMirror.clearCachedBase();
    var allFailCalls = 0;
    final deadClient = MockClient((req) async {
      allFailCalls++;
      return http.Response('dead', 503);
    });

    final firstFail = await NetMirror.resolveBaseForTesting(client: deadClient);
    expect(firstFail, isNull);
    // Single retry round ran (2 rounds × 3 default hosts = 6 calls).
    expect(allFailCalls, 6);
    expect(
      NetMirror.lastFailedBasesForTesting,
      containsAll(['netmirror.film', 'netmirror.movie', 'netmirror.live']),
    );
    // First failure keeps persisted base; second consecutive failure clears it.
    expect(prefs.getString('nalanda_last_good_base'), 'https://netmirror.film');

    final secondFail = await NetMirror.resolveBaseForTesting(client: deadClient);
    expect(secondFail, isNull);
    expect(prefs.getString('nalanda_last_good_base'), isNull);
  });

  test('Fix 2: Kanchipuram suppresses raw DASH/HLS rows when measured stream exists, keeps manifest when sole stream', () async {
    Future<http.Client> makeClient(Map<String, dynamic> decryptedPayload) async {
      final serverPair = Kanchipuram.generateEcdhP256KeyPair();
      final kid16 = _b64Url(_seqBytes(16, 2));
      final salt32Bytes = _seqBytes(32, 9);
      final salt32 = _b64Url(salt32Bytes);
      Uint8List? aesKey;
      return MockClient((req) async {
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
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final shared = Kanchipuram.computeEcdhSharedSecret(
            privateKey: serverPair.privateKey,
            serverPublicKeyB64Url: body['client_public_key'] as String,
          );
          aesKey = Kanchipuram.derivePlayV2Keys(
            sharedSecret: shared,
            salt: salt32Bytes,
            kid: kid16,
            site: 'mzfi.me',
          ).aesKey;
          return http.Response(
            jsonEncode({
              'code': 0,
              'message': 'ok',
              'mode': 'encrypted',
              'crypto': {
                'status': 'ok',
                'v': 1,
                'kid': kid16,
                'site': 'mzfi.me',
                'server_public_key': serverPair.publicKeyB64Url,
                'salt': salt32,
                'expires_at': '1797993533',
                'server_time': '1797991733',
              },
            }),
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
          final enc = Kanchipuram.encryptPlayV2ForTest(
            aesKey: aesKey!,
            iv: _seqBytes(12, 3),
            aad: aad,
            plaintext: jsonEncode(decryptedPayload),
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
        return http.Response('not found', 404);
      });
    }

    const dub = (
      label: 'Original',
      lanCode: 'ml',
      sid: '10',
      dp: 'scene',
      isOriginal: true,
    );

    final withBoth = await makeClient({
      'playConfig': {'maxResolution': 480},
      'streams': [
        {'id': 's1', 'resolutions': '480', 'url': 'https://cdn.example/480.mp4'},
      ],
      'dash': [
        {'url': 'https://cdn.example/master.mpd'},
      ],
      'hls': [
        {'url': 'https://cdn.example/master.m3u8'},
      ],
    });
    final resBoth = await Kanchipuram.playDubs(
      dubs: const [dub],
      isTv: false,
      client: withBoth,
    );
    expect(resBoth.success, isTrue);
    expect(resBoth.videoLinks!.map((l) => l.quality).toList(), ['480p']);

    Kanchipuram.clearSession();
    final manifestOnly = await makeClient({
      'dash': [
        {'url': 'https://cdn.example/master.mpd'},
      ],
    });
    final resManifest = await Kanchipuram.playDubs(
      dubs: const [dub],
      isTv: false,
      client: manifestOnly,
    );
    expect(resManifest.success, isTrue);
    expect(resManifest.videoLinks!.map((l) => l.quality).toList(), ['DASH']);
  });

  testWidgets('Fix 3: PlayerErrorView renders copyable diagnostic text', (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const sampleDiag =
        'Travancore: unplayable (abc123) | ANDROID http=200 play=UNPLAYABLE f=0/0/0 mux=none:none ad=0/0 hls=false dash=false sabr=unknown n=0';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PlayerErrorView(
            title: 'Playback failed',
            message: 'Try another provider',
            diagnostic: sampleDiag,
            actions: [],
          ),
        ),
      ),
    );

    expect(find.text(sampleDiag), findsOneWidget);
    await tester.tap(find.byTooltip('Copy diagnostic'));
    await tester.pump();
    expect(copiedText, sampleDiag);
  });

  test('Fix 3: YouTube.loadMovie includes compact per-client diagnostic on failure', () async {
    final fakeClient = MockClient((req) async {
      if (req.url.path.contains('/search')) {
        return http.Response(
          jsonEncode({
            'contents': {
              'twoColumnSearchResultsRenderer': {
                'primaryContents': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [
                            {
                              'videoRenderer': {
                                'videoId': 'vid12345678',
                                'title': {
                                  'runs': [
                                    {'text': 'TestFilm 2024 Full Movie'},
                                  ],
                                },
                                'lengthText': {'simpleText': '2:00:00'},
                                'ownerText': {
                                  'runs': [
                                    {'text': 'Test Channel'},
                                  ],
                                },
                              },
                            },
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'playabilityStatus': {'status': 'LOGIN_REQUIRED'},
        }),
        200,
      );
    });

    final result = await YouTube.loadMovie(
      tmdbId: 999999,
      title: 'TestFilm',
      releaseYear: 2024,
      runtimeMinutes: 120,
      client: fakeClient,
    );
    expect(result.success, isFalse);
    expect(result.diagnostic, isNotNull);
    expect(result.diagnostic, contains('Travancore:'));
    expect(result.diagnostic, contains('ANDROID http=200 play=LOGIN_REQUIRED'));
    expect(result.diagnostic, contains('f=0/0/0'));
  });
}
