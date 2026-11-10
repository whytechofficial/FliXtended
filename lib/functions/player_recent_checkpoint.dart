/// Pure decision for the periodic Continue Watching checkpoint in the
/// online player: whether a progress save should run on this 1-second
/// monitor tick.
///
/// A straight-through watch otherwise only saves on play, pause,
/// fullscreen change, backgrounding or exit, so closing the app
/// mid-episode leaves Continue Watching stale for the whole episode.
/// The checkpoint saves at most once per 30s, only while actually playing
/// (never paused, buffering or during a pre-roll ad), and only once the
/// position has advanced 10s since the last save.
bool shouldSaveRecentProgressCheckpoint({
  required bool isPlaying,
  required bool isBuffering,
  required bool preRollActive,
  required DateTime now,
  required DateTime? lastSaveAt,
  required int positionMs,
  required int? lastSavePositionMs,
}) {
  if (!isPlaying || isBuffering || preRollActive) return false;
  if (lastSaveAt != null && now.difference(lastSaveAt).inSeconds < 30) {
    return false;
  }
  if (lastSavePositionMs != null &&
      positionMs - lastSavePositionMs < 10000) {
    return false;
  }
  return true;
}
