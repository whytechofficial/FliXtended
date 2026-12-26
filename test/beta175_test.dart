import 'package:flixquest/screens/common/player.dart';
import 'package:flixquest/services/aoneroom_playback_proxy.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Beta 175 Audio Switch Proxy & Ladder', () {
    test(
        'proxyAoneroomPlaybackSources proxies direct:kanchipuram & direct:netmirror MP4s to 127.0.0.1, clears headers per-entry, leaves mixed HLS & raw input untouched',
        () async {
      final proxy = AoneroomPlaybackProxy.forTest();
      addTearDown(proxy.closeForTest);

      final rawSources = <String, String>{
        'Hindi · 1080p': 'https://bcdnw.hakunaymatata.com/res/hi_1080.mp4',
        'Hindi · 480p': 'https://bcdnxw.hakunaymatata.com/res/hi_480.mp4',
        'Hindi · HLS': 'https://bcdnw.hakunaymatata.com/res/hi_master.m3u8',
      };
      final rawHeaders = <String, Map<String, String>>{
        'Hindi · 1080p': {
          'Referer': 'https://h5.aoneroom.com/',
          'Cookie': 'account=secret',
        },
        'Hindi · 480p': {
          'Referer': 'https://h5.aoneroom.com/',
        },
        'Hindi · HLS': {
          'Referer': 'https://h5.aoneroom.com/',
        },
      };

      final res = await proxyAoneroomPlaybackSources(
        providerCode: 'direct:netmirror',
        sources: rawSources,
        headers: rawHeaders,
        proxyOverride: proxy,
      );

      expect(res.anyProxied, isTrue);
      expect(res.bindFailed, isFalse);
      expect(proxy.isProxyUrl(res.sources['Hindi · 1080p']!), isTrue);
      expect(proxy.isProxyUrl(res.sources['Hindi · 480p']!), isTrue);
      expect(res.sources['Hindi · 1080p'], endsWith('/video.mp4'));
      expect(res.headers.containsKey('Hindi · 1080p'), isFalse);
      expect(res.headers.containsKey('Hindi · 480p'), isFalse);

      // Mixed HLS stays direct with its original headers.
      expect(
        res.sources['Hindi · HLS'],
        'https://bcdnw.hakunaymatata.com/res/hi_master.m3u8',
      );
      expect(
        res.headers['Hindi · HLS']?['Referer'],
        'https://h5.aoneroom.com/',
      );

      // Raw _activeSources map must never be mutated.
      expect(
        rawSources['Hindi · 1080p'],
        'https://bcdnw.hakunaymatata.com/res/hi_1080.mp4',
      );
    });

    test(
        'orderLanguageSwitchSources preserves current quality first then descending ladder within target language',
        () {
      final activeSources = <String, String>{
        'Original · 1080p': 'https://bcdnw.hakunaymatata.com/orig_1080.mp4',
        'Original · 480p': 'https://bcdnw.hakunaymatata.com/orig_480.mp4',
        'Hindi · 360p': 'https://bcdnw.hakunaymatata.com/hi_360.mp4',
        'Hindi · 1080p': 'https://bcdnw.hakunaymatata.com/hi_1080.mp4',
        'Hindi · 480p': 'https://bcdnw.hakunaymatata.com/hi_480.mp4',
        'Malayalam · 720p': 'https://bcdnw.hakunaymatata.com/ml_720.mp4',
      };

      final ordered = orderLanguageSwitchSources(
        activeSources: activeSources,
        targetLanguage: 'Hindi',
        currentResolutionKey: 'Original · 1080p',
      );

      expect(
        ordered.keys.toList(),
        ['Hindi · 1080p', 'Hindi · 480p', 'Hindi · 360p'],
      );
    });

    test('buildLanguageSwitchDiag formats ok and fail payloads with proxy/error details',
        () {
      final ok = buildLanguageSwitchDiag(
        language: 'Hindi',
        ok: true,
        proxied: true,
        proxyDiag:
            'proxy=on referer_try=123mn->h5 cdn_status=403->200 host=bcdnw.hakunaymatata.com range=no',
      );
      expect(ok, contains('switch=Hindi:ok'));
      expect(ok, contains('proxy=on'));
      expect(ok, contains('url_class=proxy'));
      expect(ok, contains('referer_try=123mn->h5'));

      final errDiag = formatPlaybackSetupError(
        errorText: 'PlatformException(VideoError, ...)',
        peCode: 'VideoError',
        peDetails: {'errorCode': 2004},
        url: 'https://bcdnw.hakunaymatata.com/ml_1080.mp4',
      );
      final fail = buildLanguageSwitchDiag(
        language: 'Malayalam',
        ok: false,
        proxied: true,
        errorDiag: errDiag,
      );
      expect(fail, contains('switch=Malayalam:fail'));
      expect(fail, contains('pe_code=VideoError'));
      expect(fail, contains('pe_error_code=2004'));
    });

    test('Hampi & Somnath controls pass through proxyAoneroomPlaybackSources untouched',
        () async {
      final proxy = AoneroomPlaybackProxy.forTest();
      addTearDown(proxy.closeForTest);

      final hampiRes = await proxyAoneroomPlaybackSources(
        providerCode: 'hampi',
        sources: const {
          'Telugu · 1080p': 'https://cdn.castle.example/stream.ts',
        },
        headers: const {
          'Telugu · 1080p': {'Referer': 'https://castle.example/'},
        },
        proxyOverride: proxy,
      );
      expect(hampiRes.anyProxied, isFalse);
      expect(
        hampiRes.sources['Telugu · 1080p'],
        'https://cdn.castle.example/stream.ts',
      );
      expect(
        hampiRes.headers['Telugu · 1080p']?['Referer'],
        'https://castle.example/',
      );

      final somnathRes = await proxyAoneroomPlaybackSources(
        providerCode: 'somnath',
        sources: const {
          'Original · HLS': 'https://cdn.somnath.example/master.m3u8',
        },
        headers: const {
          'Original · HLS': {'Origin': 'https://somnath.example'},
        },
        proxyOverride: proxy,
      );
      expect(somnathRes.anyProxied, isFalse);
      expect(
        somnathRes.sources['Original · HLS'],
        'https://cdn.somnath.example/master.m3u8',
      );
    });
  });
}
