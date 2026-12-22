import 'package:flixquest/functions/travancore_watchdog.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/services/app_remote_config.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    dotenv.testLoad(fileInput: '''
      TMDB_API_KEY=test
      MIXPANEL_API_KEY=test
      FLIXQUEST_API_URL=https://example.invalid
    ''');
  });

  group('TravancoreWatchdog (§6)', () {
    test('triggers watchdogStall once after 8s continuous no-advance and disarms on muxed',
        () {
      final watchdog = TravancoreWatchdog();
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final t0 = DateTime.utc(2026, 12, 11, 20, 0, 0);

      // Playing normally past 50s -> 58s.
      expect(
        watchdog.evaluateSample(
          now: t0,
          position: const Duration(seconds: 50),
          isPlayingIntent: true,
          isBuffering: false,
        ),
        isNull,
      );
      expect(
        watchdog.evaluateSample(
          now: t0.add(const Duration(seconds: 2)),
          position: const Duration(seconds: 58),
          isPlayingIntent: true,
          isBuffering: false,
        ),
        isNull,
      );

      // Stalls at 59s for 2s, 4s, 6s (<8s -> no fallback yet).
      final stallAt = t0.add(const Duration(seconds: 4));
      for (final offset in [0, 2, 4, 6]) {
        expect(
          watchdog.evaluateSample(
            now: stallAt.add(Duration(seconds: offset)),
            position: const Duration(seconds: 59),
            isPlayingIntent: true,
            isBuffering: true,
          ),
          isNull,
        );
      }

      // 8s continuous stall triggers once at 59s and disarms.
      final decision = watchdog.evaluateSample(
        now: stallAt.add(const Duration(seconds: 8)),
        position: const Duration(seconds: 59),
        isPlayingIntent: true,
        isBuffering: true,
      );
      expect(decision, isNotNull);
      expect(decision!.trigger, 'watchdogStall');
      expect(decision.position, const Duration(seconds: 59));
      expect(decision.attempt, 1);
      expect(watchdog.isArmed, isFalse);

      // Second stall while now on muxed does NOT loop.
      watchdog.configureSource(isAdaptive: false, hasMuxedFallback: true);
      expect(watchdog.isArmed, isFalse);
      expect(
        watchdog.evaluateSample(
          now: stallAt.add(const Duration(seconds: 30)),
          position: const Duration(seconds: 59),
          isPlayingIntent: true,
          isBuffering: true,
        ),
        isNull,
      );
    });

    test('triggers watchdogStall on >=10s continuous buffering after >=30s', () {
      final watchdog = TravancoreWatchdog();
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final t0 = DateTime.utc(2026, 12, 11, 20, 0, 0);

      // Small 500ms creeps keep position advancing so only continuous buffering fires at 10s.
      for (var i = 0; i < 5; i++) {
        expect(
          watchdog.evaluateSample(
            now: t0.add(Duration(seconds: i * 2)),
            position: Duration(seconds: 35, milliseconds: i * 600),
            isPlayingIntent: true,
            isBuffering: true,
          ),
          isNull,
        );
      }
      final decision = watchdog.evaluateSample(
        now: t0.add(const Duration(seconds: 10)),
        position: const Duration(seconds: 38),
        isPlayingIntent: true,
        isBuffering: true,
      );
      expect(decision, isNotNull);
      expect(decision!.trigger, 'watchdogStall');
      expect(decision.position, const Duration(seconds: 38));
    });

    test('ignores first 5s after user seek; triggers seekError at target on seek stall or exception',
        () {
      final watchdog = TravancoreWatchdog();
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final t0 = DateTime.utc(2026, 12, 11, 20, 0, 0);

      watchdog.noteUserSeek(at: t0, target: const Duration(minutes: 30));
      // Buffering at t0+2s and t0+4s must not trigger fallback.
      expect(
        watchdog.evaluateSample(
          now: t0.add(const Duration(seconds: 2)),
          position: const Duration(seconds: 59),
          isPlayingIntent: true,
          isBuffering: true,
        ),
        isNull,
      );
      expect(
        watchdog.evaluateSample(
          now: t0.add(const Duration(seconds: 4)),
          position: const Duration(minutes: 30),
          isPlayingIntent: true,
          isBuffering: true,
        ),
        isNull,
      );

      // Immediate exception (c) during seek still triggers seekError at seek target.
      final decision = watchdog.requestImmediateFallback(
        fallbackPosition: const Duration(seconds: 59),
        at: t0.add(const Duration(seconds: 4)),
      );
      expect(decision, isNotNull);
      expect(decision!.trigger, 'seekError');
      expect(decision.position, const Duration(minutes: 30));
      expect(decision.attempt, 1);
    });

    test('enforces max 2 attempts per title unless manually re-picked', () {
      final watchdog = TravancoreWatchdog();
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final t0 = DateTime.utc(2026, 12, 11, 20, 0, 0);

      final first = watchdog.requestImmediateFallback(
        fallbackPosition: const Duration(seconds: 59),
        at: t0,
      );
      expect(first?.attempt, 1);

      // Re-arming without manual pick (e.g. non-user switch) keeps attempt count.
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final second = watchdog.requestImmediateFallback(
        fallbackPosition: const Duration(seconds: 65),
        at: t0.add(const Duration(seconds: 10)),
      );
      expect(second?.attempt, 2);

      // Third attempt without explicit user pick is refused.
      watchdog.configureSource(isAdaptive: true, hasMuxedFallback: true);
      final third = watchdog.requestImmediateFallback(
        fallbackPosition: const Duration(seconds: 70),
        at: t0.add(const Duration(seconds: 20)),
      );
      expect(third, isNull);

      // Explicit user pick resets counter to 0 and re-arms.
      watchdog.resetAttemptsOnManualPick(hasMuxedFallback: true);
      final afterManual = watchdog.requestImmediateFallback(
        fallbackPosition: const Duration(seconds: 80),
        at: t0.add(const Duration(seconds: 30)),
      );
      expect(afterManual?.attempt, 1);
    });
  });

  group('Token kill switch (§7.1)', () {
    test('travancore_token_enabled defaults false on AppDependencyProvider', () {
      expect(
        AppRemoteConfig.travancoreTokenEnabledKey,
        'travancore_token_enabled',
      );
      final provider = AppDependencyProvider();
      expect(provider.travancoreTokenEnabled, isFalse);
      provider.travancoreTokenEnabled = true;
      expect(provider.travancoreTokenEnabled, isTrue);
    });
  });
}
