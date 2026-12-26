import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/services/aoneroom_playback_proxy.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Beta 173 Proxy Gate (real codeNames & host-class)', () {
    test('matches direct:kanchipuram, direct:netmirror, and host-class, skips HLS & loopback',
        () {
      const mp4 = 'https://bcdnw.hakunaymatata.com/resource/movie.mp4?sign=1';
      expect(
        shouldProxyAoneroomSource(providerCode: 'direct:kanchipuram', url: mp4),
        isTrue,
      );
      expect(
        shouldProxyAoneroomSource(providerCode: 'direct:netmirror', url: mp4),
        isTrue,
      );
      expect(
        shouldProxyAoneroomSource(
          providerCode: 'unknown_provider',
          url: 'https://bcdnxw.hakunaymatata.com/resource/ep1.mp4',
        ),
        isTrue,
      );
      expect(
        shouldProxyAoneroomSource(
          providerCode: 'unknown_provider',
          url: 'https://cdn.aoneroom.com/media/clip.mp4',
        ),
        isTrue,
      );
      expect(
        shouldProxyAoneroomSource(
          providerCode: 'unknown_provider',
          url: 'https://edge.macdn.xyz/video.mp4',
        ),
        isTrue,
      );
      expect(
        shouldProxyAoneroomSource(
          providerCode: 'direct:kanchipuram',
          url: 'https://bcdnw.hakunaymatata.com/hls/master.m3u8',
        ),
        isFalse,
      );
      expect(
        shouldProxyAoneroomSource(
          providerCode: 'direct:kanchipuram',
          url: 'http://127.0.0.1:43210/stream/s1/video.mp4',
        ),
        isFalse,
      );
    });
  });

  group('Beta 173 AoneroomPlaybackProxy hardening', () {
    test(
        'retries 123movienow -> h5 -> none across 403 and exception, sends identity, whitelists headers, .mp4 suffix',
        () async {
      final seenRequests = <http.BaseRequest>[];
      final proxy = AoneroomPlaybackProxy.forTest(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          seenRequests.add(request);
          expect(request.headers['Accept-Encoding'], 'identity');
          expect(request.headers.containsKey('Cookie'), isFalse);

          if (seenRequests.length == 1) {
            expect(request.headers['Referer'], 'https://123movienow.cc/');
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              403,
              headers: {'content-type': 'text/plain'},
            );
          }
          if (seenRequests.length == 2) {
            expect(request.headers['Referer'], 'https://h5.aoneroom.com/');
            throw const SocketException('Simulated upstream reset');
          }
          expect(request.headers.containsKey('Referer'), isFalse);
          final payload = utf8.encode('MP4STREAM');
          return http.StreamedResponse(
            Stream<List<int>>.value(payload),
            200,
            headers: {
              'content-type': 'application/octet-stream',
              'content-encoding': 'gzip',
              'content-length': '999999',
              'x-custom-drop': 'should-not-leak',
              'accept-ranges': 'bytes',
            },
          );
        }),
      );

      const upstream =
          'https://bcdnw.hakunaymatata.com/resource/sample.mp4?sign=abc&t=1';
      final proxyUrl = await proxy.registerUrl(upstream, userAgent: 'TestUA/1');
      expect(proxy.isProxyUrl(proxyUrl), isTrue);
      expect(proxyUrl, endsWith('/video.mp4'));
      expect(proxy.originalUrlForProxyUrl(proxyUrl), upstream);

      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(proxyUrl));
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        expect(res.statusCode, 200);
        expect(res.headers.contentType?.mimeType, 'video/mp4');
        expect(res.headers.value('content-encoding'), isNull);
        expect(res.headers.value('x-custom-drop'), isNull);
        expect(res.headers.value(HttpHeaders.connectionHeader), 'close');
        expect(body, 'MP4STREAM');
      } finally {
        client.close(force: true);
      }

      final diag = proxy.diagForProxyUrl(proxyUrl);
      await proxy.closeForTest();
      expect(seenRequests.length, 3);
      expect(diag, contains('proxy=on'));
      expect(diag, contains('referer_try=123mn->h5->none'));
      expect(diag, contains('cdn_status=403->err->200'));
      expect(diag, contains('host=bcdnw.hakunaymatata.com'));
      expect(diag, contains('range=no'));
    });

    test('converts incoming HEAD to upstream GET and suppresses body', () async {
      String? upstreamMethod;
      final proxy = AoneroomPlaybackProxy.forTest(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          upstreamMethod = request.method;
          final body = utf8.encode('SHOULD_NOT_BE_SENT');
          return http.StreamedResponse(
            Stream<List<int>>.value(body),
            200,
            contentLength: body.length,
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
        final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        expect(res.statusCode, 200);
        expect(bytes, isEmpty);
      } finally {
        client.close(force: true);
        await proxy.closeForTest();
      }
      expect(upstreamMethod, 'GET');
    });

    test('Kanchipuram h5CdnHeaders omits Cookie by default and preserves signCookie when provided',
        () {
      final unsignedHeaders = Kanchipuram.h5CdnHeaders(dp: 'dp', sid: 'sid');
      expect(
        unsignedHeaders.keys.any((k) => k.toLowerCase() == 'cookie'),
        isFalse,
      );
      final signedHeaders = Kanchipuram.h5CdnHeaders(
        dp: 'dp',
        sid: 'sid',
        signCookie: 'account=abc',
      );
      expect(signedHeaders['Cookie'], 'account=abc');
    });
  });

  group('Beta 173 Real Fork Contract & Diag Everywhere', () {
    test('formatPlaybackSetupError parses BetterPlayer.kt VideoError + details.errorCode and query_keys only',
        () {
      final diag = formatPlaybackSetupError(
        errorText:
            'PlatformException(VideoError, Video player had error ExoPlaybackException, {key: k1, recoverable: false, errorCode: 2004}, null)',
        peCode: 'VideoError',
        peMessage: 'Video player had error androidx.media3.exoplayer.ExoPlaybackException',
        peDetails: <String, Object?>{
          'key': 'k1',
          'recoverable': false,
          'errorCode': 2004,
        },
        url:
            'https://bcdnxw.hakunaymatata.com/resource/ep1.mp4?sign=secret_tok&t=1700000',
        headers: const {'User-Agent': 'UA'},
        proxyDiag:
            'proxy=on referer_try=123mn->h5 cdn_status=403->200 host=bcdnxw.hakunaymatata.com range=no',
      );

      expect(diag, contains('pe_code=VideoError'));
      expect(diag, contains('pe_error_code=2004'));
      expect(diag, contains('cdn_host=bcdnxw.hakunaymatata.com'));
      expect(diag, contains('fmt=mp4'));
      expect(diag, contains('sign=no'));
      expect(diag, contains('query_keys=sign,t'));
      expect(diag, contains('proxy=on'));
      expect(diag, isNot(contains('secret_tok')));
      expect(diag, isNot(contains('1700000')));
      expect(diag, isNot(contains('https://')));
    });

    test('seedProviderResultDiagnostic seeds non-empty safe diag on success and failure for all providers',
        () {
      final dummyProvider = VideoProvider(
        codeName: 'madurai',
        fullName: 'Madurai',
        type: VideoProviderType.scraperApi,
      );
      final okLink = RegularVideoLinks()
        ..url = 'https://stream.vixsrc.to/playlist.m3u8?token=secret'
        ..isM3U8 = true;
      final okSeeded = seedProviderResultDiagnostic(
        dummyProvider,
        ProviderLoadResult(success: true, videoLinks: [okLink]),
      );
      expect(okSeeded.diagnostic, contains('status=ok'));
      expect(okSeeded.diagnostic, contains('host=stream.vixsrc.to'));
      expect(okSeeded.diagnostic, contains('fmt=hls'));
      expect(okSeeded.diagnostic, isNot(contains('secret')));

      final failSeeded = seedProviderResultDiagnostic(
        dummyProvider,
        const ProviderLoadResult(success: false, errorMessage: 'SocketException'),
      );
      expect(failSeeded.diagnostic, contains('status=fail'));
      expect(failSeeded.diagnostic, isNotEmpty);
    });

    test('buildLiveTvDiagCopy supports Ganga/Kaveri, resolve/recovery stages, and permanent gate',
        () async {
      expect(ProviderDiag.showBetaProviderDiagnostics, isTrue);
      await ProviderDiag.refreshNetworkLabel();

      final ganga = buildLiveTvDiagCopy(
        channelName: 'DD Sports',
        channelId: 'ganga:1',
        sourceName: 'Ganga',
        status: 'error',
        stage: 'resolve',
        diagnostic: 'status=fail err=timeout',
      );
      expect(ganga, contains('provider: Ganga (live_tv:ganga:1)'));
      expect(ganga, contains('status: error stage=resolve'));
      expect(ganga, contains('version: 4.5.0+177'));

      final kaveri = buildLiveTvDiagCopy(
        channelName: 'Star Sports',
        channelId: 'kaveri:2',
        sourceName: 'Kaveri',
        status: 'error',
        stage: 'recovery',
        diagnostic: 'pe_code=VideoError pe_error_code=2004',
      );
      expect(kaveri, contains('provider: Kaveri (live_tv:kaveri:2)'));
      expect(kaveri, contains('status: error stage=recovery'));
      expect(kaveri, contains('pe_error_code=2004'));
    });
  });
}
