import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hardware/software video decoder capabilities reported by Android's
/// `MediaCodecList` (cached once per app session).
///
/// Defaults are deliberately conservative so unknown or non-Android hosts
/// stick to universally playable H.264/AVC at or below 1080p for auto-start.
class DecoderCapabilities {
  const DecoderCapabilities({
    this.maxAvcHeight = 1080,
    this.maxVp9Height = 0,
    this.supportsAv1 = false,
  });

  final int maxAvcHeight;
  final int maxVp9Height;
  final bool supportsAv1;

  static const conservative = DecoderCapabilities();

  static const MethodChannel _channel =
      MethodChannel('dev.beamlak.flixquest/decoder_capabilities');

  static DecoderCapabilities? _cached;

  /// Returns true when a stream with [codecs] / [mimeType] at [height] is safe
  /// for default/auto playback on this device.
  bool supportsAutoStart({
    required String codecs,
    required String mimeType,
    required int height,
  }) {
    final lowerCodecs = codecs.toLowerCase();
    final lowerMime = mimeType.toLowerCase();
    final isAv1 = lowerCodecs.contains('av01') || lowerMime.contains('av01');
    if (isAv1) {
      return supportsAv1 && height > 0 && height <= 1080;
    }
    final isVp9 = lowerCodecs.startsWith('vp9') ||
        lowerCodecs.startsWith('vp09') ||
        lowerMime.contains('webm');
    if (isVp9) {
      return maxVp9Height > 0 && height > 0 && height <= maxVp9Height;
    }
    // H.264 / AVC (or unspecified mp4): cap auto-start to 1080p unless device
    // explicitly reports higher AVC support.
    final cap = maxAvcHeight > 0 ? maxAvcHeight : 1080;
    return height <= 0 || height <= cap;
  }

  /// Queries the platform once and caches the result.
  static Future<DecoderCapabilities> load() async {
    final existing = _cached;
    if (existing != null) return existing;
    if (defaultTargetPlatform != TargetPlatform.android) {
      return _cached = conservative;
    }
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getVideoDecoderCapabilities',
      );
      if (raw == null) return _cached = conservative;
      final maxAvc = (raw['maxAvcHeight'] as num?)?.toInt() ?? 1080;
      final maxVp9 = (raw['maxVp9Height'] as num?)?.toInt() ?? 0;
      final av1 = raw['supportsAv1'] == true;
      final caps = DecoderCapabilities(
        maxAvcHeight: maxAvc > 0 ? maxAvc : 1080,
        maxVp9Height: maxVp9 > 0 ? maxVp9 : 0,
        supportsAv1: av1,
      );
      debugPrint(
        'DecoderCapabilities: maxAvcHeight=${caps.maxAvcHeight} '
        'maxVp9Height=${caps.maxVp9Height} supportsAv1=${caps.supportsAv1}',
      );
      return _cached = caps;
    } catch (error) {
      debugPrint('DecoderCapabilities: fallback to conservative ($error)');
      return _cached = conservative;
    }
  }

  @visibleForTesting
  static void setForTesting(DecoderCapabilities? value) {
    _cached = value;
  }
}
