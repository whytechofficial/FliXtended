import 'package:better_player_plus/better_player_plus.dart';

import '../models/live_tv.dart';
import '../translations/locale_keys.g.dart';

/// The manifest determines the live offset; these are only loading ceilings.
const liveBufferingConfiguration = BetterPlayerBufferingConfiguration(
  minBufferMs: 10000,
  maxBufferMs: 30000,
  bufferForPlaybackMs: 1500,
  bufferForPlaybackAfterRebufferMs: 3000,
  backBufferDurationMs: 0,
  retainBackBufferFromKeyframe: false,
  prioritizeTimeOverSizeThresholds: true,
);

/// Detect freezes even when the native player reports no error. Pass a
/// monotonic elapsed time; live timestamps may move backwards with the window.
class LivePlaybackWatchdog {
  Duration? _position;
  Duration _bufferedAhead = Duration.zero;
  Duration? _lastPlaybackAt;
  Duration? _lastActivityAt;

  void reset() {
    _position = null;
    _bufferedAhead = Duration.zero;
    _lastPlaybackAt = null;
    _lastActivityAt = null;
  }

  bool observe({
    required Duration elapsed,
    required Duration position,
    required Duration bufferedAhead,
    required bool shouldPlay,
  }) {
    if (!shouldPlay) {
      reset();
      return false;
    }
    if (_position == null || position != _position) {
      _lastPlaybackAt = elapsed;
      _lastActivityAt = elapsed;
    } else if (bufferedAhead >
        _bufferedAhead + const Duration(milliseconds: 250)) {
      _lastActivityAt = elapsed;
    }
    _position = position;
    _bufferedAhead = bufferedAhead;
    final stalled = elapsed - _lastActivityAt! >= const Duration(seconds: 25) ||
        elapsed - _lastPlaybackAt! >= const Duration(seconds: 60);
    if (stalled) reset();
    return stalled;
  }
}

/// Detects a live source that never produces a first frame.
///
/// The native player can sit forever on a dead HLS URL: the resolve
/// returns a URL and the source sets up, so no error is ever raised, and
/// the stall watchdog never runs because it skips players that never
/// initialized. This watchdog only watches for *any* sign of life — the
/// player initializing, a buffering transition, the buffer growing, or
/// the position moving — and reports dead only after [timeout] with none
/// of those. A slow channel that is actually loading keeps resetting the
/// clock and is never killed for being slow.
class LiveFirstFrameWatchdog {
  DateTime? _setupAt;
  DateTime? _lastProgressAt;

  /// A new source finished setting up. The clock starts here.
  void noteSetup(DateTime now) {
    _setupAt = now;
    _lastProgressAt = now;
  }

  /// Any sign of life restarts the clock.
  void noteProgress(DateTime now) {
    if (_setupAt != null) {
      _lastProgressAt = now;
    }
  }

  /// The time the current source was set up, if any.
  DateTime? get lastSetupAt => _setupAt;

  /// True only when a setup exists and nothing has stirred since it (or
  /// since the last noted progress) for at least [timeout].
  bool isDead(DateTime now, Duration timeout) {
    final lastProgressAt = _lastProgressAt;
    if (_setupAt == null || lastProgressAt == null) return false;
    return now.difference(lastProgressAt) >= timeout;
  }

  void reset() {
    _setupAt = null;
    _lastProgressAt = null;
  }
}

/// Which terminal message a dead channel shows, as a translation key.
///
/// A channel that never showed a picture was unavailable — its panel was
/// down, its playlist never loaded — so it says so plainly instead of
/// reporting the last attempt's timeout. A channel that played and then
/// dropped keeps the no-playable-streams message: its stream broke
/// mid-play, which is a different failure to retry from.
String liveTerminalMessageKey({required bool hasPlayedFrame}) => hasPlayedFrame
    ? LocaleKeys.player_no_playable_streams
    : LocaleKeys.player_channel_temporarily_unavailable;

/// Keeps backup live streams in their advertised order across player errors.
///
/// The currently playing URL is treated as consumed. Each [next] call advances
/// once and never loops back, so a broken provider cannot trap recovery on the
/// same source. A fresh device-side resolution replaces the queue and starts a
/// new pass through the providers.
class LiveStreamFailoverQueue {
  List<LiveStreamVariant> _variants = const <LiveStreamVariant>[];
  int _currentIndex = -1;

  void replace(
    List<LiveStreamVariant> variants, {
    required String currentUrl,
  }) {
    _variants = variants
        .where((variant) => variant.url.trim().isNotEmpty)
        .toList(growable: false);
    _currentIndex = _variants.indexWhere(
      (variant) => variant.url == currentUrl,
    );
  }

  LiveStreamVariant? next() {
    final nextIndex = _currentIndex + 1;
    if (nextIndex < 0 || nextIndex >= _variants.length) return null;
    _currentIndex = nextIndex;
    return _variants[nextIndex];
  }

  /// Extend a running pass without replaying servers already attempted.
  void add(List<LiveStreamVariant> variants) {
    final added = variants.where((variant) =>
        variant.url.trim().isNotEmpty && !_variants.contains(variant));
    _variants = [..._variants, ...added];
  }

  void select(LiveStreamVariant selected) {
    final index = _variants.indexWhere(
      (variant) =>
          variant.url == selected.url &&
          variant.title == selected.title &&
          variant.mediaType == selected.mediaType &&
          variant.clearKey == selected.clearKey &&
          _sameHeaders(variant.headers, selected.headers),
    );
    if (index >= 0) _currentIndex = index;
  }

  bool _sameHeaders(Map<String, String> left, Map<String, String> right) {
    if (left.length != right.length) return false;
    return left.entries.every((entry) => right[entry.key] == entry.value);
  }
}
