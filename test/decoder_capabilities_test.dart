import 'package:flixquest/services/decoder_capabilities.dart';
import 'package:flixquest/video_providers/youtube.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('conservative decoder caps prefer AVC <= 1080p and reject 4K VP9', () {
    const caps = DecoderCapabilities.conservative;
    expect(
      caps.supportsAutoStart(
        codecs: 'avc1.4d4028',
        mimeType: 'video/mp4',
        height: 1080,
      ),
      isTrue,
    );
    expect(
      caps.supportsAutoStart(
        codecs: 'vp09.00.51.08',
        mimeType: 'video/webm',
        height: 1608,
      ),
      isFalse,
    );
    expect(
      caps.supportsAutoStart(
        codecs: 'av01.0.08M.08',
        mimeType: 'video/mp4',
        height: 1080,
      ),
      isFalse,
    );
  });

  test('isDecoderCapabilityError detects MediaCodec NO_EXCEEDS_CAPABILITIES', () {
    expect(
      YouTube.isDecoderCapabilityError(
        'ExoPlaybackException: MediaCodecVideoRenderer error, format_supported=NO_EXCEEDS_CAPABILITIES',
      ),
      isTrue,
    );
    expect(
      YouTube.isDecoderCapabilityError('HTTP 403 Forbidden'),
      isFalse,
    );
  });

  test('nextLowerQualitySource steps down one level to 360p max', () {
    final sources = <String, String>{
      '1608p': 'http://127.0.0.1:1/mpd/1608.mpd',
      '1080p': 'http://127.0.0.1:1/mpd/1080.mpd',
      '720p': 'http://127.0.0.1:1/mpd/720.mpd',
      '360p': 'http://127.0.0.1:1/mpd/360.mpd',
      '240p': 'http://127.0.0.1:1/mpd/240.mpd',
    };
    expect(
      YouTube.nextLowerQualitySource(sources, currentKey: '1608p')?.key,
      '1080p',
    );
    expect(
      YouTube.nextLowerQualitySource(sources, currentKey: '1080p')?.key,
      '720p',
    );
    expect(
      YouTube.nextLowerQualitySource(sources, currentKey: '720p')?.key,
      '360p',
    );
    expect(
      YouTube.nextLowerQualitySource(sources, currentKey: '360p'),
      isNull,
    );
  });

  test('downloadableSources keeps adaptive DASH MPD streams', () {
    final res = YouTube.downloadableSources<Object>(
      sources: {
        '1080p': 'http://127.0.0.1:1234/mpd/abc_1080.mpd',
        '720p': 'http://127.0.0.1:1234/mpd/abc_720.mpd',
      },
      videoFormats: {'1080p': 'dash', '720p': 'dash'},
      videoHeaders: const {},
      videoSizeTokens: const {},
    );
    expect(res.sources.length, 2);
    expect(res.sources.containsKey('1080p'), isTrue);
    expect(res.sources.containsKey('720p'), isTrue);
  });
}
