import 'package:flixquest/functions/player_monitor_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlaybackMonitorLog', () {
    test('first state line logs, then throttled to 5s', () {
      final log = PlaybackMonitorLog();
      final at = DateTime(2026, 11, 27, 19, 0, 0);
      const key = 'true|true|false|false|5400';
      expect(log.shouldLogState(now: at, stateKey: key), isTrue);
      expect(
        log.shouldLogState(
          now: at.add(const Duration(seconds: 1)),
          stateKey: key,
        ),
        isFalse,
      );
      expect(
        log.shouldLogState(
          now: at.add(const Duration(seconds: 4)),
          stateKey: key,
        ),
        isFalse,
      );
      expect(
        log.shouldLogState(
          now: at.add(const Duration(seconds: 5)),
          stateKey: key,
        ),
        isTrue,
      );
    });

    test('a state change logs immediately', () {
      final log = PlaybackMonitorLog();
      final at = DateTime(2026, 11, 27, 19, 0, 0);
      expect(
        log.shouldLogState(now: at, stateKey: 'true|true|false|false|5400'),
        isTrue,
      );
      expect(
        log.shouldLogState(
          now: at.add(const Duration(seconds: 1)),
          stateKey: 'true|false|false|false|5400',
        ),
        isTrue,
      );
    });

    test('an exit reason logs once until it changes', () {
      final log = PlaybackMonitorLog();
      expect(log.shouldLogExit('not-initialized'), isTrue);
      expect(log.shouldLogExit('not-initialized'), isFalse);
      expect(log.shouldLogExit('pre-roll'), isTrue);
      expect(log.shouldLogExit('pre-roll'), isFalse);
    });

    test('a state line clears the exit reason', () {
      final log = PlaybackMonitorLog();
      expect(log.shouldLogExit('not-initialized'), isTrue);
      expect(log.shouldLogExit('not-initialized'), isFalse);
      final at = DateTime(2026, 11, 27, 19, 0, 0);
      expect(
        log.shouldLogState(now: at, stateKey: 'true|true|false|false|5400'),
        isTrue,
      );
      expect(log.shouldLogExit('not-initialized'), isTrue);
    });
  });
}
