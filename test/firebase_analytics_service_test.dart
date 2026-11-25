import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/preferences/setting_preferences.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/services/firebase_analytics_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('FirebaseAnalyticsService (minimal: counts and screens only)', () {
    test('init does not throw when Firebase is unavailable', () async {
      // Unit tests run without a Firebase app: the service must degrade
      // to a no-op instead of crashing startup.
      await FirebaseAnalyticsService.instance.init(enabled: true);
      expect(FirebaseAnalyticsService.instance.isAvailable, isFalse);
      expect(FirebaseAnalyticsService.instance.isEnabled, isTrue);
      expect(FirebaseAnalyticsService.instance.observer, isNull);
    });

    test('logScreenView is a no-op when the SDK is unavailable', () async {
      await FirebaseAnalyticsService.instance.init(enabled: true);
      await FirebaseAnalyticsService.instance.logScreenView('home');
      await FirebaseAnalyticsService.instance
          .logScreenView('live_tv', screenClass: 'tv');
    });

    test('setEnabled flips the opt-out without the SDK', () async {
      await FirebaseAnalyticsService.instance.init(enabled: true);
      await FirebaseAnalyticsService.instance.setEnabled(false);
      expect(FirebaseAnalyticsService.instance.isEnabled, isFalse);
      // Off means off: a screen view while disabled sends nothing and
      // does not throw.
      await FirebaseAnalyticsService.instance.logScreenView('home');
      await FirebaseAnalyticsService.instance.setEnabled(true);
      expect(FirebaseAnalyticsService.instance.isEnabled, isTrue);
    });
  });

  group('SettingsProvider firebaseAnalyticsEnabled', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
    });

    test('defaults on and persists the opt-out', () async {
      final settings = SettingsProvider();
      addTearDown(settings.dispose);
      await settings.getFirebaseAnalyticsEnabled();
      expect(settings.firebaseAnalyticsEnabled, isTrue);
      settings.firebaseAnalyticsEnabled = false;
      expect(
        sharedPrefsSingleton
            .getBool(SettingsPreferences.FIREBASE_ANALYTICS_ENABLED),
        isFalse,
      );
      expect(FirebaseAnalyticsService.instance.isEnabled, isFalse);
      settings.firebaseAnalyticsEnabled = true;
      expect(
        sharedPrefsSingleton
            .getBool(SettingsPreferences.FIREBASE_ANALYTICS_ENABLED),
        isTrue,
      );
      expect(FirebaseAnalyticsService.instance.isEnabled, isTrue);
    });
  });
}
