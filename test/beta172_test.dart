import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/services/aoneroom_playback_proxy.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Beta 172 AoneroomPlaybackProxy', () {
    test('retries referer ladder h5 -> none on 403, sends no Cookie, records diag',
        () async {
      final seenRequests = <http.BaseRequest>[];
      final proxy = AoneroomPlaybackProxy.forTest(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          seenRequests.add(request);
          if (seenRequests.length == 1) {
            expect(request.headers['Referer'], 'https://123movienow.cc/');
            expect(request.headers.containsKey('Cookie'), isFalse);
            expect(request.headers.containsKey('cookie'), isFalse);
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              403,
              headers: {'content-type': 'text/plain'},
            );
          }
          expect(request.headers['Referer'], 'https://h5.aoneroom.com/');
          expect(request.headers.containsKey('Cookie'), isFalse);
          final payload = utf8.encode('MP4DATA');
          return http.StreamedResponse(
            Stream<List<int>>.value(payload),
            200,
            contentLength: payload.length,
            headers: {
              'content-type': 'application/octet-stream',
              'accept-ranges': 'bytes',
            },
          );
        }),
      );

      final proxyUrl = await proxy.registerUrl(
        'https://bcdnw.hakunaymatata.com/resource/sample.mp4?sign=abc',
        userAgent: 'TestUA/1.0',
      );
      expect(proxy.isProxyUrl(proxyUrl), isTrue);

      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(proxyUrl));
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        expect(res.statusCode, 200);
        expect(res.headers.contentType?.mimeType, 'video/mp4');
        expect(body, 'MP4DATA');
      } finally {
        client.close(force: true);
      }
      final diag = proxy.diagForProxyUrl(proxyUrl);
      await proxy.closeForTest();

      expect(seenRequests.length, 2);
      expect(diag, isNotNull);
      expect(diag, contains('referer_try=123mn->h5'));
      expect(diag, contains('cdn_status=403->200'));
      expect(diag, contains('host=bcdnw.hakunaymatata.com'));
      expect(diag, contains('range=no'));
    });

    test('forwards Range header and returns 206 with Content-Range', () async {
      String? upstreamRange;
      final proxy = AoneroomPlaybackProxy.forTest(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          upstreamRange = request.headers['Range'];
          final slice = utf8.encode('0123');
          return http.StreamedResponse(
            Stream<List<int>>.value(slice),
            206,
            contentLength: slice.length,
            headers: {
              'content-type': 'video/mp4',
              'content-range': 'bytes 0-3/100',
              'accept-ranges': 'bytes',
            },
          );
        }),
      );

      final proxyUrl = await proxy.registerUrl(
        'https://cdn.aoneroom.com/media/clip.mp4',
      );

      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(proxyUrl));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-3');
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        expect(res.statusCode, 206);
        expect(res.headers.value(HttpHeaders.contentRangeHeader),
            'bytes 0-3/100');
        expect(body, '0123');
      } finally {
        client.close(force: true);
      }

      expect(upstreamRange, 'bytes=0-3');
      final diag = proxy.diagForProxyUrl(proxyUrl);
      await proxy.closeForTest();
      expect(diag, contains('range=yes'));
      expect(diag, contains('cdn_status=206'));
    });

    test('handles HEAD requests via upstream GET without body', () async {
      String? upstreamMethod;
      final proxy = AoneroomPlaybackProxy.forTest(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          upstreamMethod = request.method;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            200,
            contentLength: 1024,
            headers: {'content-type': 'video/mp4'},
          );
        }),
      );

      final proxyUrl = await proxy.registerUrl(
        'https://cdn.aoneroom.com/media/head.mp4',
      );

      final client = HttpClient();
      try {
        final req = await client.headUrl(Uri.parse(proxyUrl));
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, 200);
      } finally {
        client.close(force: true);
        await proxy.closeForTest();
      }

      expect(upstreamMethod, 'GET');
    });

    test('Kanchipuram h5CdnHeaders omits Cookie by default', () {
      final headers = Kanchipuram.h5CdnHeaders(dp: 'dp', sid: 'sid');
      expect(
        headers.keys.any((k) => k.toLowerCase() == 'cookie'),
        isFalse,
      );
      expect(headers['Referer'], 'https://h5.aoneroom.com/');
    });
  });

  group('Beta 172 Diagnostics formatters', () {
    test('formatPlaybackSetupError captures PlatformException and redacts URLs',
        () {
      final diag = formatPlaybackSetupError(
        errorText: 'PlatformException(VIDEO_ERROR, Response code: 403, null)',
        peCode: 'VIDEO_ERROR',
        peMessage: 'Response code: 403',
        url: 'https://cdn.example.com/path/video.mp4?token=secret123',
        headers: const {'User-Agent': 'UA'},
        proxyDiag:
            'referer_try=h5>none cdn_status=403>200 host=cdn.example.com range=no',
      );

      expect(diag, contains('pe_code=VIDEO_ERROR'));
      expect(diag, contains('pe_http=403'));
      expect(diag, contains('cdn_host=cdn.example.com'));
      expect(diag, contains('fmt=mp4'));
      expect(diag, contains('sign=no'));
      expect(diag, contains('referer_try=h5>none'));
      expect(diag, isNot(contains('secret123')));
      expect(diag, isNot(contains('https://')));

      final signedDiag = formatPlaybackSetupError(
        errorText: 'HttpDataSourceException',
        url: 'https://cdn.example.com/live/stream.m3u8',
        headers: const {'Cookie': 'session=xyz'},
      );
      expect(signedDiag, contains('fmt=hls'));
      expect(signedDiag, contains('sign=yes'));
    });

    test('buildLiveTvDiagCopy formats success and failure payloads safely', () {
      final okPayload = buildLiveTvDiagCopy(
        channelName: 'Sports One',
        channelId: 'ch-1',
        sourceName: 'DaddyLive',
        status: 'ok',
        stage: 'done',
        diagnostic: 'status=ok host=tv.example.com',
      );
      expect(okPayload, contains('provider: DaddyLive (live_tv:ch-1)'));
      expect(okPayload, contains('status: ok stage=done'));
      expect(okPayload, contains('version: 4.5.0+177'));
      expect(okPayload, contains('diag: status=ok host=tv.example.com'));

      final errPayload = buildLiveTvDiagCopy(
        channelName: 'News HD',
        channelId: 'ch-2',
        sourceName: 'DaddyLive',
        status: 'error',
        stage: 'setupDataSource',
        diagnostic: 'pe_code=SOURCE_ERROR pe_http=403 cdn_host=edge.tv fmt=hls sign=no',
      );
      expect(errPayload, contains('status: error stage=setupDataSource'));
      expect(errPayload, contains('pe_code=SOURCE_ERROR'));
      expect(errPayload, contains('pe_http=403'));
    });
  });
}
