import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:flixquest/core/config/app_secrets.dart';
import 'package:flixquest/flixquest_main.dart';
import '../models/translation.dart';
import '../provider/app_dependency_provider.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_downloader/flutter_downloader.dart';
// import 'package:media_kit/media_kit.dart';
import 'constants/app_constants.dart';
import 'functions/function.dart';
import 'provider/bookmark_provider.dart';
import 'provider/named_lists_provider.dart';
import 'provider/recently_watched_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'provider/settings_provider.dart';
import 'widgets/animated_splash.dart';
import 'provider/wellness_provider.dart';
import 'services/bookmark_sync_service.dart';
import 'services/firebase_analytics_service.dart';
import 'services/named_lists_sync_service.dart';
import 'services/recently_watched_sync_service.dart';
import 'services/media_link_navigation_service.dart';
import 'services/device_presentation_service.dart';
import 'services/start_io_ads_service.dart';
import 'services/home_widget_navigation_service.dart';
import 'singleton/sharedpreferences_singleton.dart';
import 'tv/platform/device_presentation.dart';
import 'tv/platform/device_presentation_detector.dart';

@pragma('vm:entry-point')
Future<void> _messageHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

bool isTablet(BuildContext context) {
  double screenWidth = MediaQuery.of(context).size.width;
  double threshold = 1000.0;
  return screenWidth > threshold;
}

SettingsProvider settingsProvider = SettingsProvider();
RecentProvider recentProvider = RecentProvider();
BookmarkProvider bookmarkProvider = BookmarkProvider();
NamedListsProvider namedListsProvider = NamedListsProvider();
AppDependencyProvider appDependencyProvider = AppDependencyProvider();
// WellnessProvider moved to local to avoid top-level Firebase access.
bool _firebaseReady = false;
Future<void> _initFirebase() async {
  try {
    // Timeout after 5 seconds — if Firebase hangs (no network/play services),
    // don't block app startup.
    await Firebase.initializeApp().timeout(const Duration(seconds: 5));
    _firebaseReady = true;
  } catch (e) {
    // Try with dummy options so FirebaseAuth.instance etc. don't throw
    // during widget creation. The app won't use Firebase features.
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: 'dummy',
          appId: 'dummy',
          messagingSenderId: 'dummy',
          projectId: 'dummy',
        ),
      ).timeout(const Duration(seconds: 5));
    } catch (e2) {
    }
  }
}

bool _isRecoverableImageError(FlutterErrorDetails details) {
  final context = details.context?.toString() ?? '';
  final stack = details.stack?.toString() ?? '';

  // cached_network_image reports failed downloads and evicted cache files
  // through Flutter's image error channel. These are expected per-image
  // failures and widgets already provide their own fallback content.
  return context.contains('resolving an image codec') ||
      context.contains('loading an image') ||
      stack.contains('MultiImageStreamCompleter');
}

Future<DevicePresentation> appInitialize({
  DevicePresentationDetector? devicePresentationDetector,
}) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Let Flutter paint behind Android's transparent gesture-navigation area.
  // Individual surfaces remain responsible for applying SafeArea padding to
  // interactive content.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // Firebase-dependent services and providers must not be accessed until the
  // default app has finished initializing. Wrapped so the app still launches
  // if Firebase config is missing/invalid (e.g. custom builds).
  await _initFirebase();

  // Surface uncaught Dart and platform errors to Crashlytics. Installed only
  // after Firebase initialization so the recorder is always ready.
  // Guarded: Crashlytics is only available if Firebase initialized successfully.
  FlutterError.onError = (details) {
    if (_isRecoverableImageError(details)) return;
    if (!_firebaseReady) return;
    try {
      FirebaseCrashlytics.instance.recordFlutterFatalError(details);
    } catch (_) {}
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    if (_firebaseReady) {
      try {
        FirebaseCrashlytics.instance.recordError(error, stackTrace, fatal: true);
      } catch (_) {}
    }
    return true;
  };

  // Detect the presentation via the native channel (UiModeManager /
  // Leanback feature). Guarded with a short timeout so a slow or missing
  // native handler can never stall startup; any failure falls back to
  // handheld (the previous behaviour), and the Settings > App mode
  // override still wins over the detected value.
  DevicePresentation devicePresentation;
  try {
    devicePresentation = await resolveDevicePresentation(
      detector: devicePresentationDetector,
    ).timeout(const Duration(seconds: 3));
  } catch (_) {
    devicePresentation = DevicePresentation.handheld;
  }

  // Initialize MediaKit for video playback with multiple codec support
  // MediaKit.ensureInitialized();

  // Reset orientation to all orientations on app start
  // This is CRITICAL for handling ungraceful app termination (force-close, system kill)
  // When the app is killed while streaming in landscape mode, this ensures
  // orientation is reset on next app launch since dispose() never gets called
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Android 7.0 predates ISRG Root X1, which anchors the API's certificate.
  try {
    final root = await rootBundle.load('assets/ca/isrg-root-x1.pem');
    SecurityContext.defaultContext
        .setTrustedCertificatesBytes(root.buffer.asUint8List());
  } catch (_) {/* The platform already trusts it. */}
  AppSecrets.install();
  await EasyLocalization.ensureInitialized();
  // Seed the shared version with the installed build so any synchronous reader
  // matches the binary instead of a hardcoded string that drifts.
  final packageInfo = await PackageInfo.fromPlatform();
  currentAppVersion = packageInfo.version;
  currentAppBuildNumber = packageInfo.buildNumber;
  sharedPrefsSingleton = await SharedPreferencesSingleton.getInstance();
  await settingsProvider.getCurrentAppMode();
  DevicePresentationService.instance.isTelevision =
      settingsProvider.appMode.resolve(devicePresentation) ==
          DevicePresentation.television;
  StartIoAdsService.instance
      .setTelevision(DevicePresentationService.instance.isTelevision);
  try {
    await clearStaleCachesOnUpdate(
      currentAppBuildNumber,
      prefs: sharedPrefsSingleton,
    ).timeout(const Duration(seconds: 10));
    await clearVideoPlaybackCache().timeout(const Duration(seconds: 10));
  } catch (_) {}
  // Guarded: requires Firebase to be initialized.
  if (_firebaseReady) {
    try {
      FirebaseMessaging.onBackgroundMessage(_messageHandler);
    } catch (_) {}
  }
  // Timeout: don't let downloader init hang startup.
  try {
    await FlutterDownloader.initialize(debug: true, ignoreSsl: true)
        .timeout(const Duration(seconds: 10));
  } catch (_) {}

  await settingsProvider.getCurrentThemeMode();
  await settingsProvider.getCurrentMaterial3Mode();
  // Timeout: Mixpanel init does network I/O, don't hang startup.
  try {
    await settingsProvider.initMixpanel().timeout(const Duration(seconds: 10));
  } catch (_) {}
  await settingsProvider.getCurrentAdultMode();
  await settingsProvider.getCurrentDefaultScreen();
  await settingsProvider.getCurrentImageQuality();
  await settingsProvider.getCurrentWatchCountry();
  await settingsProvider.getSeekDuration();
  await settingsProvider.getHoldSpeeds();
  await settingsProvider.getMaxBufferDuration();
  await settingsProvider.getVideoResolution();
  await settingsProvider.getSubtitleLanguage();
  await settingsProvider.getSubtitleMode();
  await settingsProvider.getViewMode();
  await settingsProvider.getSubtitleSize();
  await settingsProvider.getForegroundSubtitleColor();
  await settingsProvider.getBackgroundSubtitleColor();
  await settingsProvider.getAppLanguage();
  await settingsProvider.getAppColorIndex();
  await settingsProvider.getCustomAppColor();
  await settingsProvider.getStreamProviderOrder();
  await settingsProvider.getPlayerTimeStyle();
  await settingsProvider.getUseProxyMode();
  await settingsProvider.getSubtitleStyle();
  await settingsProvider.getEnableNextEpisodeButton();
  await settingsProvider.getIntroDbSettings();
  await settingsProvider.getPlayerAmbientGlowEnabled();
  await settingsProvider.getAutoPipOnLeave();
  await settingsProvider.getStreamingDnd();
  await settingsProvider.getAutoLoadSources();
  await settingsProvider.getGlassmorphismEnabled();
  await settingsProvider.getFirebaseAnalyticsEnabled();
  settingsProvider.completeHydration();
  // Beta100 item 1: Firebase Analytics, counts and screens only. The
  // service no-ops when Firebase is unavailable, so a failed init here
  // never blocks startup; the timeout guards a hanging native call.
  if (_firebaseReady) {
    try {
      await FirebaseAnalyticsService.instance
          .init(enabled: settingsProvider.firebaseAnalyticsEnabled)
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }
  try {
    await recentProvider.fetchMovies().timeout(const Duration(seconds: 10));
  } catch (_) {}
  try {
    await recentProvider.fetchEpisodes().timeout(const Duration(seconds: 10));
  } catch (_) {}
  try {
    await bookmarkProvider.fetchBookmarks().timeout(const Duration(seconds: 10));
  } catch (_) {}
  try {
    await namedListsProvider.fetchLists().timeout(const Duration(seconds: 10));
  } catch (_) {}
  try {
    final wp = WellnessProvider.instance;
    await wp.initialize().timeout(const Duration(seconds: 15));
  } catch (_) {}
  await appDependencyProvider.getFlixQuestLogo();
  await appDependencyProvider.getOccasionalTheme(preserveSelection: true);
  await appDependencyProvider.getAmbientMode();
  await appDependencyProvider.getFQUrl();
  await appDependencyProvider.getTmdbProxy();
  await appDependencyProvider.getUpdateConfiguration();

  // Sync services require Firebase. Skip if not available.
  if (_firebaseReady) {
    try {
      await BookmarkSyncService.instance.init().timeout(const Duration(seconds: 10));
    } catch (_) {}
    try {
      await RecentlyWatchedSyncService.instance.init().timeout(const Duration(seconds: 10));
    } catch (_) {}
    try {
      await NamedListsSyncService.instance.init().timeout(const Duration(seconds: 10));
    } catch (_) {}
  } else {
  }

  return devicePresentation;
}

void main() async {
  final devicePresentation = await appInitialize().timeout(
    const Duration(seconds: 30),
    onTimeout: () {
      return DevicePresentation.handheld;
    },
  );
  HttpOverrides.global = MyHttpOverrides();
  HomeWidgetNavigationService.configure(
    source: () => (
      language: settingsProvider.appLanguage,
      useProxy: settingsProvider.enableProxy,
      proxy: appDependencyProvider.tmdbProxy,
    ),
  );
  try {
    await MediaLinkNavigationService.initialize().timeout(
      const Duration(seconds: 10),
    );
  } catch (_) {}
  HttpOverrides.global = MyHttpOverrides();
  HomeWidgetNavigationService.configure(
    source: () => (
      language: settingsProvider.appLanguage,
      useProxy: settingsProvider.enableProxy,
      proxy: appDependencyProvider.tmdbProxy,
    ),
  );
  try {
    await MediaLinkNavigationService.initialize().timeout(
      const Duration(seconds: 10),
    );
  } catch (_) {}
  runApp(EasyLocalization(
    supportedLocales: Translation.all,
    path: 'assets/translations',
    fallbackLocale: Translation.all[0],
    startLocale: Locale(settingsProvider.appLanguage),
    child: SplashGate(
      child: FlixQuest(
        settingsProvider: settingsProvider,
        recentProvider: recentProvider,
        bookmarkProvider: bookmarkProvider,
        namedListsProvider: namedListsProvider,
        appDependencyProvider: appDependencyProvider,
        devicePresentation: devicePresentation,
      ),
    ),
  ));
}
