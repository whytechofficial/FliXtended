import 'package:flixquest/functions/player_recent_checkpoint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 10, 23, 0, 0);

  bool check({
    bool isPlaying = true,
    bool isBuffering = false,
    bool preRollActive = false,
    DateTime? lastSaveAt,
    int positionMs = 60000,
    int? lastSavePositionMs,
  }) {
    return shouldSaveRecentProgressCheckpoint(
      isPlaying: isPlaying,
      isBuffering: isBuffering,
      preRollActive: preRollActive,
      now: now,
      lastSaveAt: lastSaveAt,
      positionMs: positionMs,
      lastSavePositionMs: lastSavePositionMs,
    );
  }

  test('saves on first checkpoint while playing', () {
    expect(check(), isTrue);
  });

  test('does not save while paused', () {
    expect(check(isPlaying: false), isFalse);
  });

  test('does not save while buffering', () {
    expect(check(isBuffering: true), isFalse);
  });

  test('does not save during a pre-roll ad', () {
    expect(check(preRollActive: true), isFalse);
  });

  test('does not save again within 30s of the last save', () {
    expect(
      check(
        lastSaveAt: now.subtract(const Duration(seconds: 29)),
        lastSavePositionMs: 0,
      ),
      isFalse,
    );
  });

  test('does not save at 30s when the position advanced less than 10s', () {
    expect(
      check(
        lastSaveAt: now.subtract(const Duration(seconds: 30)),
        positionMs: 69000,
        lastSavePositionMs: 60000,
      ),
      isFalse,
    );
  });

  test('saves at 30s once the position advanced at least 10s', () {
    expect(
      check(
        lastSaveAt: now.subtract(const Duration(seconds: 30)),
        positionMs: 70000,
        lastSavePositionMs: 60000,
      ),
      isTrue,
    );
  });

  test('saves after 30s when no position was saved before', () {
    expect(
      check(lastSaveAt: now.subtract(const Duration(seconds: 45))),
      isTrue,
    );
  });
}
