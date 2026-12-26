import 'dart:async';
import 'dart:convert';

import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    Kanchipuram.resetWebCachesForTesting();
    Kanchipuram.retryDelayOverride = (_) => Duration.zero;
  });

  tearDown(() {
    Kanchipuram.retryDelayOverride = null;
  });

  group('Beta 171 Fix 1 & 4: Copy diagnostic payload', () {
    test('header format, version=4.4.4+171, and verbatim diag', () {
      final copy = buildProviderDiagCopy(
        providerName: 'Kanchipuram',
        providerCode: 'directKanchipuram',
        status: 'load_fail',
        stage: 'load',
        elapsedMs: 1420,
        title: 'Scene',
        year: 2025,
        tmdbId: 99999,
        version: '4.4.4+171',
        network: 'unknown (fill: Jio/Airtel/Wi-Fi)',
        diagnostic: 'Kanchipuram: h5_play=(403/-/-/-/120ms) cdn_cookie=no',
      );
      expect(copy, contains('provider: Kanchipuram (directKanchipuram)'));
      expect(copy, contains('status: load_fail stage=load elapsed=1420ms gate=true'));
      expect(copy, contains('title: Scene (2025) tmdb=99999'));
      expect(copy, contains('version: 4.4.4+171'));
      expect(copy, contains('network: unknown (fill: Jio/Airtel/Wi-Fi)'));
      expect(copy, contains('diag: Kanchipuram: h5_play=(403/-/-/-/120ms) cdn_cookie=no'));
    });

    test('missing-diag payload is honest and never returns generic literal alone', () {
      final copy = buildProviderDiagCopy(
        providerName: 'Nalanda',
        providerCode: 'directNetMirror',
        status: 'catch',
        stage: 'setupDataSource',
        elapsedMs: 850,
        title: 'Scene',
        year: 2025,
        tmdbId: 123,
        diagnostic: null,
        exceptionClass: 'PlatformException',
      );
      expect(copy, isNot('Failed to switch provider'));
      expect(
        copy,
        contains('diag: missing stage=setupDataSource exception=PlatformException hasDiag=false gate=true'),
      );
    });

    test('prefetched-failure and setup-throw diag retention + URL/token scrubbing', () {
      final prefetchCopy = buildProviderDiagCopy(
        providerName: 'Nalanda',
        providerCode: 'directNetMirror',
        status: 'prefetch_fail',
        stage: 'prefetch',
        elapsedMs: 310,
        diagnostic: 'Nalanda: base=netmirror.film resolve miss https://secret.example/tok?a=1 cookie=abc',
      );
      expect(prefetchCopy, contains('status: prefetch_fail stage=prefetch'));
      expect(prefetchCopy, isNot(contains('https://secret.example')));
      expect(prefetchCopy, isNot(contains('cookie=abc')));

      final setupThrowCopy = buildProviderDiagCopy(
        providerName: 'Kanchipuram',
        providerCode: 'directKanchipuram',
        status: 'setup_fail',
        stage: 'setupDataSource',
        elapsedMs: 900,
        diagnostic: 'Kanchipuram: backend=web-play max=1080p | stage=setupDataSource exception=ExoPlaybackException',
        exceptionClass: 'ExoPlaybackException',
      );
      expect(setupThrowCopy, contains('backend=web-play'));
      expect(setupThrowCopy, contains('stage=setupDataSource'));
    });

    test('initial stage meta + diagnostic seeding formats cleanly', () {
      const meta = ProviderDiagMeta(status: 'ok', stage: 'initial', elapsedMs: 0);
      final copy = buildProviderDiagCopy(
        providerName: 'Hampi',
        providerCode: 'directCastle',
        status: meta.status,
        stage: meta.stage,
        elapsedMs: meta.elapsedMs,
        title: 'Saripodhaa',
        diagnostic: 'Hampi: lang=tel pidmap=order',
      );
      expect(copy, contains('status: ok stage=initial elapsed=0ms gate=true'));
      expect(copy, contains('diag: Hampi: lang=tel pidmap=order'));
    });
  });

  group('Beta 171 Fix 2 & 4: Web play, signCookie, concurrency, non-blocking', () {
    test('top-level data.signCookie reaches CDN headers and per-stream fallback works', () async {
      String? capturedUa;
      final client = MockClient((req) async {
        capturedUa = req.headers['User-Agent'];
        final path = req.url.path;
        if (path.endsWith('/subject/play')) {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'signCookie': 'cf_top=abc123; Path=/',
                'streams': [
                  {
                    'id': 's1',
                    'resolutions': '1080',
                    'resourceLink': 'https://cdn.example/movie_1080.mp4',
                    'durationSeconds': 7200,
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Original', lanCode: 'te', sid: '1', dp: 'scene-1', isOriginal: true),
        ],
        isTv: false,
        client: client,
      );
      expect(res.success, isTrue);
      expect(res.videoLinks, isNotEmpty);
      expect(res.videoLinks!.first.headers?['Cookie'], 'cf_top=abc123; Path=/');
      expect(res.diagnostic, contains('cdn_cookie=yes'));
      expect(capturedUa, contains('Chrome/120.0.0.0'));
      expect(capturedUa, contains('Pixel 8'));
    });

    test('hanging h5_dl, hanging dubs, and hanging captions do NOT block original success, and request count <= 6', () async {
      var requestCount = 0;
      var inFlight = 0;
      var maxInFlight = 0;
      final hangDl = Completer<http.Response>();
      final hangDub2 = Completer<http.Response>();
      final hangCaptions = Completer<http.Response>();

      final client = MockClient((req) async {
        requestCount++;
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        try {
          final path = req.url.path;
          final sid = req.url.queryParameters['subjectId'];
          if (req.url.host.contains('h5-api')) {
            return await hangDl.future;
          }
          if (path.endsWith('/subject/caption')) {
            return await hangCaptions.future;
          }
          if (path.endsWith('/subject/play')) {
            if (sid == '2') {
              return await hangDub2.future;
            }
            return http.Response(
              jsonEncode({
                'code': 0,
                'data': {
                  'signCookie': 'top=1',
                  'streams': [
                    {
                      'id': 's1',
                      'resolutions': '720',
                      'resourceLink': 'https://cdn.example/orig_720.mp4',
                      'durationSeconds': 7200,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        } finally {
          inFlight--;
        }
      });

      Kanchipuram.dubGraceTimeoutOverride = const Duration(milliseconds: 200);
      addTearDown(() {
        if (!hangDl.isCompleted) hangDl.complete(http.Response('{}', 404));
        if (!hangDub2.isCompleted) hangDub2.complete(http.Response('{}', 404));
        if (!hangCaptions.isCompleted) {
          hangCaptions.complete(http.Response('{}', 404));
        }
        Kanchipuram.resetWebCachesForTesting();
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Hindi', lanCode: 'hi', sid: '2', dp: 'scene-hi', isOriginal: false),
          (label: 'Original', lanCode: 'te', sid: '1', dp: 'scene-1', isOriginal: true),
        ],
        isTv: false,
        client: client,
      ).timeout(const Duration(seconds: 2));

      expect(res.success, isTrue);
      expect(res.videoLinks!.first.server, 'Original');
      expect(res.diagnostic, contains('pending=1'));
      expect(requestCount, lessThanOrEqualTo(6));
      expect(maxInFlight, lessThanOrEqualTo(3));
    });

    test('playConfig.maxResolution cap never drops ALL streams', () async {
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subject/play')) {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                'playConfig': {'maxResolution': 480},
                'streams': [
                  {
                    'id': 's1',
                    'resolutions': '1080',
                    'resourceLink': 'https://cdn.example/1080.mp4',
                    'durationSeconds': 7200,
                  },
                  {
                    'id': 's2',
                    'resolutions': '720',
                    'resourceLink': 'https://cdn.example/720.mp4',
                    'durationSeconds': 7200,
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final res = await Kanchipuram.playDubsH5(
        dubs: const [
          (label: 'Original', lanCode: 'te', sid: '1', dp: 'scene-1', isOriginal: true),
        ],
        isTv: false,
        client: client,
      );
      expect(res.success, isTrue);
      expect(res.videoLinks, isNotEmpty);
      expect(res.diagnostic, contains('cap_bypassed=1'));
    });
  });
}
