/// Watches playback progress on Travancore adaptive streams and triggers a
/// loop-protected fallback to the muxed progressive MP4 source on stalls,
/// continuous buffering, or seek/403 failures.
class TravancoreWatchdog {
  TravancoreWatchdog({this.maxAttemptsPerTitle = 2});

  final int maxAttemptsPerTitle;

  bool _armed = false;
  int _attemptsUsed = 0;
  DateTime? _lastSeekAt;
  Duration? _pendingSeekTarget;
  Duration? _anchorPosition;
  DateTime? _anchorAt;
  DateTime? _bufferingStartedAt;

  bool get isArmed => _armed;
  int get attemptsUsed => _attemptsUsed;

  /// Arms or disarms the watchdog for the active Travancore source without
  /// resetting [_attemptsUsed] (only an explicit user pick resets attempts).
  void configureSource({
    required bool isAdaptive,
    required bool hasMuxedFallback,
  }) {
    _armed = isAdaptive && hasMuxedFallback;
    _clearTransientState();
  }

  /// Disarms monitoring (for example after switching onto muxed).
  void disarm() {
    _armed = false;
    _clearTransientState();
  }

  /// Resets the attempt counter and arms the watchdog when the user manually
  /// chooses a higher adaptive resolution.
  void resetAttemptsOnManualPick({required bool hasMuxedFallback}) {
    _attemptsUsed = 0;
    _armed = hasMuxedFallback;
    _clearTransientState();
  }

  void _clearTransientState() {
    _lastSeekAt = null;
    _pendingSeekTarget = null;
    _anchorPosition = null;
    _anchorAt = null;
    _bufferingStartedAt = null;
  }

  /// Records a user seek so the first 5s of normal seek buffering are ignored
  /// and a subsequent seek stall resumes at the seek target position.
  void noteUserSeek({required DateTime at, Duration? target}) {
    _lastSeekAt = at;
    _pendingSeekTarget = target;
    _anchorPosition = null;
    _anchorAt = null;
    _bufferingStartedAt = null;
  }

  /// Records an immediate exception/403 fallback trigger if armed and below
  /// [maxAttemptsPerTitle].
  ({String trigger, Duration position, int attempt})? requestImmediateFallback({
    Duration? fallbackPosition,
    DateTime? at,
  }) {
    if (!_armed || _attemptsUsed >= maxAttemptsPerTitle) return null;
    final seekRecent = _lastSeekAt != null &&
        at != null &&
        at.difference(_lastSeekAt!) <= const Duration(seconds: 15);
    final trigger = (seekRecent && _pendingSeekTarget != null)
        ? 'seekError'
        : 'exception';
    final pos = (trigger == 'seekError' && _pendingSeekTarget != null)
        ? _pendingSeekTarget!
        : (fallbackPosition ?? _anchorPosition ?? Duration.zero);
    _attemptsUsed++;
    disarm();
    return (trigger: trigger, position: pos, attempt: _attemptsUsed);
  }

  /// Evaluates a 2s watchdog sample on an adaptive Travancore stream.
  ({String trigger, Duration position, int attempt})? evaluateSample({
    required DateTime now,
    required Duration position,
    required bool isPlayingIntent,
    required bool isBuffering,
  }) {
    if (!_armed || _attemptsUsed >= maxAttemptsPerTitle) return null;

    if (!isPlayingIntent) {
      _anchorPosition = null;
      _anchorAt = null;
      _bufferingStartedAt = null;
      return null;
    }

    final lastSeekAt = _lastSeekAt;
    if (lastSeekAt != null &&
        now.difference(lastSeekAt) < const Duration(seconds: 5)) {
      return null;
    }

    if (_anchorPosition == null ||
        position - _anchorPosition! >= const Duration(milliseconds: 500) ||
        position < _anchorPosition!) {
      if (_anchorPosition != null &&
          position - _anchorPosition! >= const Duration(milliseconds: 500)) {
        _pendingSeekTarget = null;
      }
      _anchorPosition = position;
      _anchorAt = now;
    }

    if (isBuffering) {
      _bufferingStartedAt ??= now;
    } else {
      _bufferingStartedAt = null;
    }

    final anchorAt = _anchorAt;
    if (anchorAt != null &&
        now.difference(anchorAt) >= const Duration(seconds: 8)) {
      final isSeekFailure = _pendingSeekTarget != null &&
          lastSeekAt != null &&
          now.difference(lastSeekAt) <= const Duration(seconds: 20);
      final targetPos = isSeekFailure
          ? _pendingSeekTarget!
          : (position > (_anchorPosition ?? Duration.zero)
              ? position
              : (_anchorPosition ?? Duration.zero));
      _attemptsUsed++;
      disarm();
      return (
        trigger: isSeekFailure ? 'seekError' : 'watchdogStall',
        position: targetPos,
        attempt: _attemptsUsed,
      );
    }

    final bufStarted = _bufferingStartedAt;
    if (isBuffering &&
        bufStarted != null &&
        position >= const Duration(seconds: 30) &&
        now.difference(bufStarted) >= const Duration(seconds: 10)) {
      _attemptsUsed++;
      disarm();
      return (
        trigger: 'watchdogStall',
        position: position,
        attempt: _attemptsUsed,
      );
    }

    return null;
  }
}
