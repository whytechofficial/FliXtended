import 'dart:async';
import 'dart:convert';

import 'package:flixquest/functions/video_utils.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flixquest/video_providers/youtube.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _playOk(String sid, {String q = '1080'}) => http.Response(
      jsonEncode({
        'code': 0,
        'data': {
          'streams': [
            {
              'id': 's_$sid',
              'resolutions': q,
              'resourceLink': 'https://cdn.example/$sid/$q.mp4',
              'durationSeconds': 7200,
            },
          ],
        },
      }),
      200,
    );

http.Response _playEmpty() => http.Response(
      jsonEncode({
        'code': 0,
        'data': {'streams': <dynamic>[]},
      }),
      200,
    );

void main() {
  setUp(Kanchipuram.resetWebCachesForTesting);
  tearDown(Kanchipuram.resetWebCachesForTesting);

  group('Beta 174 Multi-Audio Dubs', () {
    test('1. 5 succeeding dubs -> 5 server labels and dubs=5/5', () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subject/play')) {
          final sid = req.url.queryParameters['subjectId'] ?? '';
          return _playOk(sid);
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Hindi', lanCode: 'hi', sid: '2', dp: 'dp-hi', isOriginal: false),
          (label: 'Tamil', lanCode: 'ta', sid: '3', dp: 'dp-ta', isOriginal: false),
          (label: 'Original', lanCode: 'te', sid: '1', dp: 'dp-orig', isOriginal: true),
          (label: 'Telugu', lanCode: 'te', sid: '4', dp: 'dp-te', isOriginal: false),
          (label: 'Malayalam', lanCode: 'ml', sid: '5', dp: 'dp-ml', isOriginal: false),
        ],
        isTv: false,
        client: client,
      );

      expect(res.success, isTrue);
      final servers = res.videoLinks!.map((l) => l.server).toSet();
      expect(servers, {'Original', 'Hindi', 'Tamil', 'Telugu', 'Malayalam'});
      expect(res.diagnostic, contains('dubs=5/5'));
      expect(res.diagnostic, contains('pending=0'));
    });

    test('2. hanging dub + fast dubs -> returns by deadline with fast labels and pending counted',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(milliseconds: 250);
      final hangDub3 = Completer<http.Response>();

      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subject/play')) {
          final sid = req.url.queryParameters['subjectId'] ?? '';
          if (sid == '3') return await hangDub3.future;
          return _playOk(sid);
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Original', lanCode: 'te', sid: '1', dp: 'dp-1', isOriginal: true),
          (label: 'Hindi', lanCode: 'hi', sid: '2', dp: 'dp-2', isOriginal: false),
          (label: 'Tamil', lanCode: 'ta', sid: '3', dp: 'dp-3', isOriginal: false),
        ],
        isTv: false,
        client: client,
      ).timeout(const Duration(seconds: 2));

      expect(res.success, isTrue);
      expect(res.videoLinks!.map((l) => l.server).toSet(), {'Original', 'Hindi'});
      expect(res.diagnostic, contains('dubs=2/3'));
      expect(res.diagnostic, contains('pending=1'));
    });

    test('3. Original fails, Hindi+Telugu succeed -> both labels collected, Hindi first',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subject/play')) {
          final sid = req.url.queryParameters['subjectId'] ?? '';
          if (sid == '1') return _playEmpty();
          return _playOk(sid);
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Original', lanCode: 'en', sid: '1', dp: 'dp-1', isOriginal: true),
          (label: 'Telugu', lanCode: 'te', sid: '3', dp: 'dp-3', isOriginal: false),
          (label: 'Hindi', lanCode: 'hi', sid: '2', dp: 'dp-2', isOriginal: false),
        ],
        isTv: false,
        client: client,
      );

      expect(res.success, isTrue);
      final servers = res.videoLinks!.map((l) => l.server).toList();
      expect(servers.first, 'Hindi');
      expect(servers.toSet(), {'Hindi', 'Telugu'});
    });

    test('4. Standalone: anchored resolve adds 5 dubs; anchor mismatch rejects foreign links',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);

      // 4a: Anchored resolve
      final anchoredClient = MockClient((req) async {
        if (req.url.path.endsWith('/subject/search')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final kw = (body['keyword'] ?? '').toString();
          if (kw == 'Scene') {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '100',
                      'detailPath': 'scene-orig',
                      'title': 'Scene',
                      'releaseDate': '2024-01-01',
                      'subjectType': 1,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'code': 0, 'data': {'items': []}}), 200);
        }
        if (req.url.path.endsWith('/api/aoneroom/resolve')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'dubs': [
                {'label': 'Original', 'lanCode': 'en', 'sid': '100', 'dp': 'scene-orig', 'isOriginal': true},
                {'label': 'Hindi', 'lanCode': 'hi', 'sid': '101', 'dp': 'scene-hi', 'isOriginal': false},
                {'label': 'Tamil', 'lanCode': 'ta', 'sid': '102', 'dp': 'scene-ta', 'isOriginal': false},
                {'label': 'Telugu', 'lanCode': 'te', 'sid': '103', 'dp': 'scene-te', 'isOriginal': false},
                {'label': 'Malayalam', 'lanCode': 'ml', 'sid': '104', 'dp': 'scene-ml', 'isOriginal': false},
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/subject/play')) {
          return _playOk(req.url.queryParameters['subjectId'] ?? '100');
        }
        return http.Response('{}', 404);
      });

      final anchoredRes = await Kanchipuram.loadMovie(
        tmdbId: 12345,
        title: 'Scene',
        releaseYear: 2024,
        hostsOverride: const ['https://h5-api.aoneroom.com'],
        resolveHostOverride: 'https://netmirror.film',
        client: anchoredClient,
      );
      expect(anchoredRes.success, isTrue);
      expect(anchoredRes.videoLinks!.map((l) => l.server).toSet().length, 5);
      expect(anchoredRes.diagnostic, contains('enrich=resolve'));

      Kanchipuram.resetWebCachesForTesting();
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);

      // 4b: Anchor mismatch -> reject foreign links
      final unanchoredClient = MockClient((req) async {
        if (req.url.path.endsWith('/subject/search')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final kw = (body['keyword'] ?? '').toString();
          if (kw == 'Scene') {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '100',
                      'detailPath': 'scene-orig',
                      'title': 'Scene',
                      'releaseDate': '2024-01-01',
                      'subjectType': 1,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'code': 0, 'data': {'items': []}}), 200);
        }
        if (req.url.path.endsWith('/api/aoneroom/resolve')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'dubs': [
                {'label': 'Hindi', 'lanCode': 'hi', 'sid': '999', 'dp': 'foreign-hi', 'isOriginal': false},
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/subject/play')) {
          final sid = req.url.queryParameters['subjectId'] ?? '';
          expect(sid, isNot('999'));
          return _playOk(sid);
        }
        return http.Response('{}', 404);
      });

      final rejectedRes = await Kanchipuram.loadMovie(
        title: 'Scene',
        tmdbId: 12345,
        releaseYear: 2024,
        hostsOverride: const ['https://h5-api.aoneroom.com'],
        resolveHostOverride: 'https://netmirror.film',
        client: unanchoredClient,
      );
      expect(rejectedRes.success, isTrue);
      expect(rejectedRes.videoLinks!.map((l) => l.server).toSet(), {'Original'});
      expect(rejectedRes.diagnostic, contains('enrich=reject-no-anchor'));
    });

    test('5. Resolve fail + language search exact matches -> dubs found; non-exact/year mismatch rejected',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subject/search')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final kw = (body['keyword'] ?? '').toString();
          if (kw == 'Scene') {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '100',
                      'detailPath': 'scene-orig',
                      'title': 'Scene',
                      'releaseDate': '2024-01-01',
                      'subjectType': 1,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (kw == 'Scene Hindi') {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '101',
                      'detailPath': 'scene-hi',
                      'title': 'Scene [Hindi]',
                      'releaseDate': '2024-02-01',
                      'subjectType': 1,
                    },
                    {
                      'subjectId': '102',
                      'detailPath': 'scene-2-hi',
                      'title': 'Scene 2 [Hindi]',
                      'releaseDate': '2024-02-01',
                      'subjectType': 1,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (kw == 'Scene Tamil') {
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'subjectId': '103',
                      'detailPath': 'scene-old-ta',
                      'title': 'Scene [Tamil]',
                      'releaseDate': '1999-01-01',
                      'subjectType': 1,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'code': 0, 'data': {'items': []}}), 200);
        }
        if (req.url.path.endsWith('/api/aoneroom/resolve')) {
          return http.Response('{}', 500);
        }
        if (req.url.path.endsWith('/subject/play')) {
          return _playOk(req.url.queryParameters['subjectId'] ?? '100');
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.loadMovie(
        title: 'Scene',
        tmdbId: 12345,
        releaseYear: 2024,
        hostsOverride: const ['https://h5-api.aoneroom.com'],
        resolveHostOverride: 'https://netmirror.film',
        client: client,
      );

      expect(res.success, isTrue);
      expect(res.videoLinks!.map((l) => l.server).toSet(), {'Original', 'Hindi'});
      expect(res.diagnostic, contains('enrich=langsearch'));
    });

    test('6. Concurrency <= 3, out-of-order completion -> Original first, zero opp h5_dl on play success',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);
      var inFlight = 0;
      var maxInFlight = 0;
      var dlCount = 0;

      final client = MockClient((req) async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        try {
          if (req.url.host.contains('h5-api')) {
            dlCount++;
          }
          if (req.url.path.endsWith('/subject/play')) {
            final sid = req.url.queryParameters['subjectId'] ?? '';
            if (sid == '1') {
              await Future<void>.delayed(const Duration(milliseconds: 60));
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            return _playOk(sid);
          }
          return http.Response('{}', 404);
        } finally {
          inFlight--;
        }
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Original', lanCode: 'ml', sid: '1', dp: 'dp-1', isOriginal: true),
          (label: 'Hindi', lanCode: 'hi', sid: '2', dp: 'dp-2', isOriginal: false),
          (label: 'Tamil', lanCode: 'ta', sid: '3', dp: 'dp-3', isOriginal: false),
          (label: 'Telugu', lanCode: 'te', sid: '4', dp: 'dp-4', isOriginal: false),
          (label: 'Kannada', lanCode: 'kn', sid: '5', dp: 'dp-5', isOriginal: false),
        ],
        isTv: false,
        client: client,
      );

      expect(res.success, isTrue);
      expect(maxInFlight, lessThanOrEqualTo(3));
      expect(dlCount, 0);
      expect(res.videoLinks!.first.server, 'Original');
      expect(res.videoLinks!.map((l) => l.server).toSet().length, 5);
    });

    test('7. Nalanda shape + languageOfSourceKey recognizes all _lanNames including Japanese/Korean',
        () async {
      Kanchipuram.dubGraceTimeoutOverride = const Duration(seconds: 2);
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/api/aoneroom/resolve')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'dubs': [
                {'label': 'Original', 'lanCode': 'en', 'sid': '1', 'dp': 'dp-1', 'isOriginal': true},
                {'label': 'Hindi', 'lanCode': 'hi', 'sid': '2', 'dp': 'dp-2', 'isOriginal': false},
                {'label': 'Japanese', 'lanCode': 'ja', 'sid': '3', 'dp': 'dp-3', 'isOriginal': false},
                {'label': 'Korean', 'lanCode': 'ko', 'sid': '4', 'dp': 'dp-4', 'isOriginal': false},
                {'label': 'Tamil', 'lanCode': 'ta', 'sid': '5', 'dp': 'dp-5', 'isOriginal': false},
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/subject/play')) {
          return _playOk(req.url.queryParameters['subjectId'] ?? '1');
        }
        return http.Response('{}', 404);
      });

      final nalanda = await NetMirror.loadMovie(
        tmdbId: 12345,
        title: 'Anime Film',
        releaseYear: 2024,
        client: client,
      );
      expect(nalanda.success, isTrue);
      final map = VideoUtils.convertVideoLinksToMap(nalanda.videoLinks!);
      final langs = map.keys
          .map(YouTube.languageOfSourceKey)
          .whereType<String>()
          .toSet();
      expect(langs, {'Original', 'Hindi', 'Japanese', 'Korean', 'Tamil'});
    });
  });
}
