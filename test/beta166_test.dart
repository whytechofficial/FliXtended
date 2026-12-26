import 'dart:async';
import 'dart:convert';

import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/video_providers/castle.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    NetMirror.clearCachedBase(includeResolveCache: true);
    NetMirror.retryDelayOverride = null;
  });

  group('Fix 1 — Nalanda beta164 primary + non-blocking best-height upgrade', () {
    const primary = 'https://netmirror.film';
    const candidates = <String>[
      'https://netmirror.film',
      'https://netmirror.movie',
      'https://netmirror.live',
    ];

    http.Response embedJson(String host, List<int> heights) => http.Response(
          jsonEncode({
            'ok': true,
            'streams': [
              for (final h in heights)
                {
                  'url': 'https://$host/stream/$h.m3u8',
                  'resolution': h,
                },
            ],
          }),
          200,
        );

    http.Response htmlToken() => http.Response(
          '<div id="player" data-et="tok.123"></div>',
          200,
        );

    test('(a) primary with 4s latency (> old 2.5s window) succeeds without discarding',
        () async {
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        if (req.url.host == 'netmirror.film') {
          await Future<void>.delayed(const Duration(milliseconds: 2600));
          return embedJson(req.url.host, [480, 360]);
        }
        await Future<void>.delayed(const Duration(seconds: 4));
        return embedJson(req.url.host, [1080]);
      });

      final dubsReady = Future<void>.delayed(const Duration(milliseconds: 2700));
      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: dubsReady,
        client: client,
      );

      expect(out.effectiveBase, primary);
      expect(out.primaryMax, 480);
      expect(out.embedMax, 480);
      expect(out.upgradedTo, isNull);
      expect(out.diag, contains('embed primary base=netmirror.film'));
      expect(out.diag, contains('upgrade=none'));
    });

    test('(b) primary 480 + probe 1080 arriving before merge adopts 1080',
        () async {
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        if (req.url.host == 'netmirror.film') {
          return embedJson(req.url.host, [480, 360]);
        }
        if (req.url.host == 'netmirror.movie') {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return embedJson(req.url.host, [1080, 720, 480]);
        }
        return embedJson(req.url.host, [360]);
      });

      final dubsReady = Future<void>.delayed(const Duration(milliseconds: 350));
      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: dubsReady,
        client: client,
      );

      expect(out.effectiveBase, 'https://netmirror.movie');
      expect(out.primaryMax, 480);
      expect(out.upgradedTo, 1080);
      expect(out.embedMax, 1080);
      expect(out.diag, contains('upgrade=1080'));
      expect(out.validProbes, 2);
      expect(out.firedProbes, 2);
      expect(out.links.map((l) => l.quality).toList(), ['1080p', '720p', '480p']);
    });

    test('(c) hanging upgrade probes add zero delay past primary+dubs', () async {
      final hang = Completer<http.Response>();
      addTearDown(() {
        if (!hang.isCompleted) hang.complete(http.Response('done', 504));
      });
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        if (req.url.host == 'netmirror.film') {
          return embedJson(req.url.host, [480]);
        }
        return hang.future;
      });

      final sw = Stopwatch()..start();
      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: Future<void>.delayed(const Duration(milliseconds: 120)),
        client: client,
      );
      sw.stop();

      expect(out.effectiveBase, primary);
      expect(out.embedMax, 480);
      expect(out.upgradedTo, isNull);
      expect(sw.elapsedMilliseconds, lessThan(600));
    });

    test('(d) primary >= 1080 fires zero upgrade probes', () async {
      final hostsHit = <String>{};
      final client = MockClient((req) async {
        hostsHit.add(req.url.host);
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        return embedJson(req.url.host, [1080, 720, 480]);
      });

      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: Future<void>.delayed(const Duration(milliseconds: 200)),
        client: client,
      );

      expect(out.embedMax, 1080);
      expect(out.firedProbes, 0);
      expect(out.validProbes, 0);
      expect(out.upgradedTo, isNull);
      expect(hostsHit, {'netmirror.film'});
    });

    test('(e) late probe arriving after merge is ignored and primary stands',
        () async {
      final lateCompleter = Completer<http.Response>();
      addTearDown(() {
        if (!lateCompleter.isCompleted) {
          lateCompleter.complete(embedJson('netmirror.movie', [1080]));
        }
      });
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        if (req.url.host == 'netmirror.film') {
          return embedJson(req.url.host, [480]);
        }
        return lateCompleter.future;
      });

      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: Future<void>.delayed(const Duration(milliseconds: 80)),
        client: client,
      );
      // Complete probe AFTER merge returned.
      lateCompleter.complete(embedJson('netmirror.movie', [1080]));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(out.effectiveBase, primary);
      expect(out.embedMax, 480);
      expect(out.upgradedTo, isNull);
    });

    test('(f) HTML-200 upgrade probe counts failure and is never adopted',
        () async {
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/watch-tmdb/')) return htmlToken();
        if (req.url.host == 'netmirror.film') {
          return embedJson(req.url.host, [480]);
        }
        return http.Response('<html><body>challenge</body></html>', 200);
      });

      final out = await NetMirror.loadPrimaryWithUpgradeForTesting(
        primaryBase: primary,
        candidateBases: candidates,
        tmdbId: 857598,
        dubsReady: Future<void>.delayed(const Duration(milliseconds: 200)),
        client: client,
      );

      expect(out.effectiveBase, primary);
      expect(out.embedMax, 480);
      expect(out.validProbes, 0);
      expect(out.firedProbes, 2);
      expect(out.upgradedTo, isNull);
    });
  });

  group('Fix 2 — Castle shared-mux grouped entries & non-Castle pass-through', () {
    test('(c) expands 5 shared-mux languages x 2 qualities with Telugu original first',
        () {
      final rawTracks = <Map<String, dynamic>>[
        {'languageName': 'Hindi', 'abbreviate': 'hin', 'languageId': '1', 'existIndividualVideo': false},
        {'languageName': 'Kannada', 'abbreviate': 'kan', 'languageId': '2', 'existIndividualVideo': false},
        {'languageName': 'Malayalam', 'abbreviate': 'mal', 'languageId': '3', 'existIndividualVideo': false},
        {'languageName': 'Tamil', 'abbreviate': 'tam', 'languageId': '4', 'existIndividualVideo': false},
        {'languageName': 'Telugu[Original]', 'abbreviate': 'tel', 'languageId': '5', 'existIndividualVideo': false},
      ];
      final shared = <RegularVideoLinks>[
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
        sharedStreams: shared,
      );
      expect(expanded.length, 10);
      // Original language (Telugu) must be first.
      expect(expanded.first.server, 'Telugu');
      expect(expanded.first.muxedAudioLanguage, 'tel');
      expect(expanded.first.quality, '720p');
      expect(
        expanded.map((l) => l.server).toSet(),
        {'Telugu', 'Hindi', 'Kannada', 'Malayalam', 'Tamil'},
      );
      expect(
        expanded.map((l) => l.muxedAudioLanguage).toSet(),
        {'tel', 'hin', 'kan', 'mal', 'tam'},
      );
      expect(
        expanded.map((l) => l.quality).toSet(),
        {'720p', '480p'},
      );

      // Single-language title stays untouched (no muxedAudioLanguage filter).
      final single = Castle.expandSharedMuxTracks(
        rawTracks: [rawTracks.first],
        sharedStreams: shared,
      );
      expect(single.length, 2);
      expect(single.every((l) => l.muxedAudioLanguage == null), isTrue);
    });

    test('(d) OfflineDownloadRequest omits muxedAudioLanguage when unset (non-Castle unchanged)',
        () {
      const plain = OfflineDownloadRequest(
        id: 'movie_1',
        url: 'https://somnath.example/master.m3u8',
        format: 'hls',
        title: 'Premalu',
        mediaType: 'movie',
        quality: '1080p',
      );
      expect(plain.toMap().containsKey('muxedAudioLanguage'), isFalse);

      const filtered = OfflineDownloadRequest(
        id: 'movie_2',
        url: 'https://castle.example/720.m3u8',
        format: 'hls',
        title: 'Saripodhaa',
        mediaType: 'movie',
        quality: '720p',
        muxedAudioLanguage: 'tel',
      );
      expect(filtered.toMap()['muxedAudioLanguage'], 'tel');
    });
  });
}
