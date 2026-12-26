import 'dart:convert';

import 'package:flixquest/video_providers/castle.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    Kanchipuram.clearSession();
    Kanchipuram.retryDelayOverride = null;
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = null;
  });

  group('Fix 1 — Kanchipuram H5 primary + dummy guard', () {
    test('(a) H5 primary serves 1080p with H5 headers and skips Play v2', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.toString());
        if (req.url.path == '/wefeed-h5api-bff/media-player/get-domain') {
          return http.Response(jsonEncode({'code': 0, 'data': 'https://mzfi.me'}), 200);
        }
        if (req.url.path == '/wefeed-h5api-bff/home') {
          return http.Response(
            '{}',
            200,
            headers: {'x-user': jsonEncode({'token': 'jwt-h5'})},
          );
        }
        if (req.url.path == '/wefeed-h5api-bff/subject/search') {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'items': [
                  {
                    'subjectId': '701',
                    'subjectType': 1,
                    'title': 'Manjummel Boys',
                    'releaseDate': '2024-02-22',
                    'detailPath': 'manjummel-boys-701',
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/detail') {
          expect(req.headers['X-No-High-Risk-Restrict'], '1');
          expect(req.headers['Referer'], 'https://h5.aoneroom.com/');
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'subject': {
                  'dubs': [
                    {
                      'lanName': 'Malayalam',
                      'lanCode': 'ml',
                      'subjectId': '701',
                      'detailPath': 'manjummel-boys-701',
                      'isOriginal': true,
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/play') {
          expect(req.headers['X-No-High-Risk-Restrict'], '1');
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'durationSeconds': 8100,
                'streams': [
                  {
                    'resolution': '1080',
                    'resourceLink': 'https://cdn.example/manjummel-1080.mp4',
                    'signCookie': 'cf_edge=abc',
                  },
                  {
                    'resolution': '720',
                    'resourceLink': 'https://cdn.example/manjummel-720.mp4',
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/wefeed-h5-bff/web/subject/caption') {
          return http.Response(jsonEncode({'code': 0, 'data': {'captions': []}}), 200);
        }
        return http.Response('not found', 404);
      });

      final res = await Kanchipuram.loadMovie(
        tmdbId: 1200001,
        title: 'Manjummel Boys',
        releaseYear: 2024,
        runtimeMinutes: 135,
        client: client,
      );

      expect(res.success, isTrue);
      expect(res.diagnostic, anyOf(contains('backend=h5'), contains('backend=web-play')));
      expect(res.diagnostic, contains('max=1080p'));
      expect(res.videoLinks!.map((l) => l.quality).toList(), ['1080p', '720p']);
      expect(
        res.videoLinks!.first.headers?['Referer'],
        'https://h5.aoneroom.com/',
      );
      expect(res.videoLinks!.first.headers?['Cookie'], 'cf_edge=abc');
      expect(calls.any((u) => u.contains('/subject/play/v2')), isFalse);
    });

    test('(b) dummy guard rejects <5 min legacy trap and runtime mismatch', () {
      expect(
        Kanchipuram.detectDummyReason(
          {
            'durationSeconds': 18,
            'streams': [
              {'url': 'https://cdn.example/legacy-promo.mp4', 'resolutions': '480'},
            ],
          },
          isTv: false,
          runtimeMinutes: 135,
        ),
        isNotNull,
      );

      expect(
        Kanchipuram.detectDummyReason(
          {
            'durationSeconds': 600, // 10 min vs 135 min (>15% mismatch)
            'streams': [
              {'url': 'https://cdn.example/short.mp4', 'resolutions': '480'},
            ],
          },
          isTv: false,
          runtimeMinutes: 135,
        ),
        contains('vs runtime='),
      );

      expect(
        Kanchipuram.detectDummyReason(
          {
            'durationSeconds': 8100, // exact 135 min
            'streams': [
              {'url': 'https://cdn.example/movie.mp4', 'resolutions': '1080'},
            ],
          },
          isTv: false,
          runtimeMinutes: 135,
        ),
        isNull,
      );
    });
  });

  group('Fix 2 — Nalanda never returns Kanchipuram links', () {
    test('(c) embed fail + dubs fail = honest Nalanda failure with reason', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.toString());
        if (req.url.path.startsWith('/watch-tmdb/')) {
          return http.Response('<html><body>challenge</body></html>', 200);
        }
        if (req.url.path == '/api/embed-tmdb/555') {
          return http.Response('<html>blocked</html>', 200);
        }
        if (req.url.path == '/api/aoneroom/resolve') {
          return http.Response('{"ok":false}', 200);
        }
        return http.Response('not found', 404);
      });

      final res = await NetMirror.loadMovie(
        tmdbId: 555,
        title: 'Scene',
        releaseYear: 2026,
        client: client,
      );

      expect(res.success, isFalse);
      expect(res.diagnostic, contains('reason=html'));
      expect(calls.any((u) => u.contains('wefeed-h5api-bff/subject/search')), isFalse);
      expect(calls.any((u) => u.contains('wefeed-h5-bff/web/subject/play')), isFalse);
    });
  });

  group('Fix 3 — Hampi original-language default', () {
    test('(d) Saripodhaa-shaped fixture without isOriginal ranks Telugu first', () {
      final rawTracks = <Map<String, dynamic>>[
        {'languageName': 'Hindi', 'existIndividualVideo': false},
        {'languageName': 'Kannada', 'existIndividualVideo': false},
        {'languageName': 'Malayalam', 'existIndividualVideo': false},
        {'languageName': 'Tamil', 'existIndividualVideo': false},
        {'languageName': 'Telugu', 'existIndividualVideo': false},
      ];
      final sharedStreams = <RegularVideoLinks>[
        RegularVideoLinks(
          url: 'https://cdn.example/saripodhaa/720.m3u8',
          quality: '720p',
          isM3U8: true,
        ),
        RegularVideoLinks(
          url: 'https://cdn.example/saripodhaa/480.m3u8',
          quality: '480p',
          isM3U8: true,
        ),
      ];

      final expanded = Castle.expandSharedMuxTracks(
        rawTracks: rawTracks,
        sharedStreams: sharedStreams,
        originalLanguage: 'te',
      );

      final orderedLangs = expanded.map((e) => e.server).toSet().toList();
      expect(orderedLangs.first, 'Telugu');
      expect(expanded.first.muxedAudioLanguage, 'tel');
      expect(expanded.length, 10);
      expect(Castle.isoLanguageCodeForCastleTrack('Klingon'), isNull);
    });
  });
}
