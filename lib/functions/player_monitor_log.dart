/// Throttle for the playback-monitor diagnostic lines (beta120).
///
/// The 1-second monitor tick in the online player never logged what the
/// Dart side saw, so the beta118 log could not tell "the monitor never
/// saw the playback" from "playback never reached the monitor": zero
/// `[Player]` lines across 144 s of real playback. The tick now logs a
/// state line and its two silent early returns through this gate, so the
/// log stays readable: a state line at most once per 5 s (or immediately
/// when the playback state changes), and an early-return reason once
/// until it changes.
class PlaybackMonitorLog {
  /// Longest gap between periodic state lines while the state is steady.
  static const stateInterval = Duration(seconds: 5);

  DateTime? _lastStateAt;
  String? _lastStateKey;
  String? _lastExitReason;

  /// Whether to print the periodic state line for this tick.
  ///
  /// [stateKey] describes the playback state WITHOUT the position (it
  /// advances every second, so it must not trigger a line on its own):
  /// `initialized|playing|buffering|preRoll|durationSeconds`.
  bool shouldLogState({required DateTime now, required String stateKey}) {
    if (_lastStateAt == null ||
        now.difference(_lastStateAt!) >= stateInterval ||
        _lastStateKey != stateKey) {
      _lastStateAt = now;
      _lastStateKey = stateKey;
      // A state line means playback is visible again, so a later return
      // to the same early exit logs again instead of staying silent.
      _lastExitReason = null;
      return true;
    }
    return false;
  }

  /// Whether to print an early-return reason line. A reason prints once
  /// until it changes, so a monitor stuck before playback starts does
  /// not spam the log one line per second.
  bool shouldLogExit(String reason) {
    if (_lastExitReason == reason) return false;
    _lastExitReason = reason;
    return true;
  }
}
