import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flixquest/constants/app_theme_mode.dart';
import 'constants/theme_data.dart';
import 'functions/function.dart';
import 'provider/app_dependency_provider.dart';
import 'provider/recently_watched_provider.dart';
import 'provider/settings_provider.dart';
import 'screens/user/user_state.dart';
import 'widgets/occasional_effect_overlay.dart';
import 'widgets/app_presentation.dart';
import 'provider/bookmark_provider.dart';
import 'provider/named_lists_provider.dart';
import 'provider/offline_download_provider.dart';
import 'provider/wellness_provider.dart';
import 'services/in_app_messaging_service.dart';
import 'services/firebase_analytics_service.dart';
import 'services/deep_link_dispatcher.dart';
import 'services/home_widget_service.dart';
import 'services/recently_watched_sync_service.dart';
import 'services/app_remote_config.dart';
import 'services/awards_service.dart';
import 'services/release_reminder_service.dart';
import 'services/tmdb_connectivity.dart';
import 'services/remote_config_refresh_controller.dart';
import 'mobile/app/mobile_shell.dart';
import 'mobile/app/mobile_update_gate.dart';
import 'tv/platform/device_presentation.dart';
import 'tv/navigation/tv_back_key_guard.dart';
import 'tv/widgets/tv_update_gate.dart';

class FlixQuest extends StatefulWidget {
  const FlixQuest(
      {required this.settingsProvider,
      required this.recentProvider,
      required this.bookmarkProvider,
      required this.namedListsProvider,
      required this.appDependencyProvider,
      required this.devicePresentation,
      super.key});

  final SettingsProvider settingsProvider;
  final RecentProvider recentProvider;
  final BookmarkProvider bookmarkProvider;
  final NamedListsProvider namedListsProvider;
  final AppDependencyProvider appDependencyProvider;
  final DevicePresentation devicePresentation;

  @override
  State<FlixQuest> createState() => _FlixQuestState();
}

class _FlixQuestState extends State<FlixQuest>
    with ChangeNotifier, WidgetsBindingObserver {
  FirebaseRemoteConfig? _remoteConfig;
  StreamSubscription<RemoteConfigUpdate>? _remoteConfigSubscription;
  Timer? _widgetRefreshDebounce;
  StreamSubscription<List<ConnectivityResult>>? _tmdbNetworkSubscription;

  final Connectivity _connectivity = Connectivity();
  RemoteConfigRefreshController? _configRefresh;

  Future<void> _initConfig() async {
    try {
      // Firebase may be unavailable in custom builds; skip remote config.
      _remoteConfig = FirebaseRemoteConfig.instance;
      await AppRemoteConfig.configure(_remoteConfig!);
      await _remoteConfig!.ensureInitialized();
      if (!mounted) return;
      // A slow fetch must not leave playback using the disabled defaults
      // while the last activated settings are already stored on the device.
      final rcInit = _remoteConfig;
      if (rcInit != null) {
        AppRemoteConfig.apply(rcInit, widget.appDependencyProvider);
        unawaited(_checkTmdb());
        _configRefresh = RemoteConfigRefreshController(
          fetch: _fetchConfig,
          lastFetchTime: () => rcInit.lastFetchTime,
          connectivityChanges: _connectivity.onConnectivityChanged.map(
              (results) => results.any((r) => r != ConnectivityResult.none)),
          checkConnectivity: () async =>
              (await _connectivity.checkConnectivity())
                  .any((r) => r != ConnectivityResult.none),
        );
        if (WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          _configRefresh!.pause();
        }
        await _configRefresh!.refresh();
      }
      // Notification permission is requested on-demand when the user taps
      // "Notify me" for a release reminder (with a one-line rationale).
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[PlaybackAdConfig] initialization failed: $error');
      }
      // The persisted app configuration remains usable while Firebase is
      // temporarily unavailable.
      _remoteConfig = null;
    }
    if (mounted && _remoteConfig != null) {
      _remoteConfigSubscription = _remoteConfig!.onConfigUpdated.listen(
        _onRemoteConfigUpdated,
        onError: (Object error) {
          if (kDebugMode) {
            debugPrint('[PlaybackAdConfig] real-time update error: $error');
          }
        },
      );
    }
  }

  Future<bool> _fetchConfig() async {
    var fetched = false;
    try {
      final rc = _remoteConfig;
      if (rc == null) return false;
      final activated = await rc.fetchAndActivate();
      fetched = rc.lastFetchStatus == RemoteConfigFetchStatus.success;
      if (kDebugMode) {
        debugPrint('[PlaybackAdConfig] fetch '
            'status=${rc.lastFetchStatus.name} '
            'lastFetch=${rc.lastFetchTime.toUtc().toIso8601String()} '
            'activated=$activated');
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[PlaybackAdConfig] fetch failed: $error; '
            'using previously activated/default values');
      }
      // Cached/default values still provide a safe startup when offline.
    }
    if (mounted) {
      final rc = _remoteConfig;
      if (rc != null) {
        AppRemoteConfig.apply(rc, widget.appDependencyProvider);
      }
      unawaited(_checkTmdb());
    }
    return fetched;
  }

  Future<void> _onRemoteConfigUpdated(RemoteConfigUpdate update) async {
    try {
      final rc = _remoteConfig;
      final activated = await rc?.activate() ?? false;
      if (kDebugMode && rc != null) {
        debugPrint('[PlaybackAdConfig] real-time update '
            'keys=${update.updatedKeys.join(',')} activated=$activated');
      }
      if (mounted) {
        final rc = _remoteConfig;
        if (rc != null) {
          AppRemoteConfig.apply(rc, widget.appDependencyProvider);
        }
        unawaited(_checkTmdb());
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[PlaybackAdConfig] real-time activation failed: $error');
      }
      // Keep the last successfully activated configuration.
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    if (kDebugMode) unawaited(_refreshConfigAfterReload());
  }

  Future<void> _refreshConfigAfterReload() async {
    try {
      // Hot reload preserves initState and the provider's old catalog. Fetch
      // and apply the current remote values without repeating permissions.
      final rc = _remoteConfig;
      if (rc == null) return;
      await AppRemoteConfig.configure(rc);
      await _configRefresh?.refresh();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[PlaybackAdConfig] reload refresh failed: $error');
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WellnessProvider.instance.addListener(_scheduleLocalWidgetRefresh);
    widget.bookmarkProvider.addListener(_scheduleLocalWidgetRefresh);
    TmdbConnectivity.instance.proxyUrlSource =
        () => widget.appDependencyProvider.tmdbProxy;
    unawaited(_checkTmdb());
    _tmdbNetworkSubscription = _connectivity.onConnectivityChanged.listen(
      (results) {
        final available =
            results.any((result) => result != ConnectivityResult.none);
        TmdbConnectivity.instance.updateNetworkAvailability(available);
        if (available) unawaited(_checkTmdb());
      },
      onError: (Object _) {},
    );
    _initConfig();
    unawaited(AwardsService.instance.ensureLoaded());
    unawaited(
      ReleaseReminderService.instance.initialize(
        navigatorKey: InAppMessagingService.navigatorKey,
      ),
    );
    fileDelete();
    InAppMessagingService.initialize();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DeepLinkDispatcher.onAppReady();
      unawaited(_refreshHomeWidgets());
    });
  }

  Future<void> _checkTmdb({bool networkChanged = false}) =>
      TmdbConnectivity.instance.check(
        widget.appDependencyProvider.tmdbProxy,
        networkChanged: networkChanged,
      );

  void _scheduleLocalWidgetRefresh() {
    _widgetRefreshDebounce?.cancel();
    _widgetRefreshDebounce = Timer(const Duration(seconds: 3), () {
      unawaited(HomeWidgetService.instance.refreshLocal(
        wellness: WellnessProvider.instance,
        bookmarks: widget.bookmarkProvider,
      ));
    });
  }

  Future<void> _refreshHomeWidgets() => HomeWidgetService.instance.refreshAll(
        settings: widget.settingsProvider,
        dependencies: widget.appDependencyProvider,
        wellness: WellnessProvider.instance,
        bookmarks: widget.bookmarkProvider,
      );

  @override
  void didChangePlatformBrightness() {
    // The only mode that follows the device is 'system': a system theme
    // change while the app is running rebuilds so the resolved theme
    // (read fresh from the platform dispatcher in the build below) flips
    // between light and dark. Manual Light/Dark/AMOLED choices ignore it.
    if (widget.settingsProvider.appTheme == kSystemThemeMode && mounted) {
      setState(() {});
    }
    super.didChangePlatformBrightness();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _configRefresh?.pause();
      // Leaving the app is the last chance to hand off progress saved by the
      // player, so push it now instead of waiting out the debounce.
      unawaited(RecentlyWatchedSyncService.instance.flushPending());
      return;
    }
    DeepLinkDispatcher.onAppReady();
    unawaited(_checkTmdb());
    unawaited(_refreshHomeWidgets());
    unawaited(RecentlyWatchedSyncService.instance.autoSyncIfSignedIn());
    unawaited(_configRefresh?.resume());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WellnessProvider.instance.removeListener(_scheduleLocalWidgetRefresh);
    widget.bookmarkProvider.removeListener(_scheduleLocalWidgetRefresh);
    _widgetRefreshDebounce?.cancel();
    _configRefresh?.dispose();
    _remoteConfigSubscription?.cancel();
    _tmdbNetworkSubscription?.cancel();
    TmdbConnectivity.instance.proxyUrlSource = null;
    super.dispose();
  }

  @override
  @override
  Widget build(BuildContext context) {
    // SystemChrome.setPreferredOrientations([
    //   isTablet(context)
    //       ? DeviceOrientation.landscapeLeft
    //       : DeviceOrientation.portraitUp,
    // ]);
    return MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) {
            return widget.settingsProvider;
          }),
          ChangeNotifierProvider(create: (_) {
            return widget.recentProvider;
          }),
          ChangeNotifierProvider(create: (_) {
            return widget.bookmarkProvider;
          }),
          ChangeNotifierProvider(create: (_) {
            return widget.namedListsProvider;
          }),
          ChangeNotifierProvider(create: (_) {
            return widget.appDependencyProvider;
          }),
          ChangeNotifierProvider(
            create: (_) => OfflineDownloadProvider()..initialize(),
          ),
          ChangeNotifierProvider.value(value: WellnessProvider.instance),
        ],
        child:
            Consumer3<SettingsProvider, RecentProvider, AppDependencyProvider>(
                builder: (context, settingsProvider, recentProvider,
                    appDependencyProvider, snapshot) {
          return AppPresentation(
            settings: settingsProvider,
            detectedPresentation: widget.devicePresentation,
            navigatorKey: InAppMessagingService.navigatorKey,
            builder: (context, devicePresentation) => DynamicColorBuilder(
              builder: (lightDynamic, darkDynamic) {
                // No MediaQuery exists above this MaterialApp, so the
                // system brightness comes from the platform dispatcher;
                // didChangePlatformBrightness above rebuilds on change.
                final resolvedThemeMode =
                    settingsProvider.resolvedAppTheme(
                  WidgetsBinding.instance.platformDispatcher.platformBrightness,
                );
                final isDarkTheme =
                    isDarkResolvedThemeMode(resolvedThemeMode);
                final palette = AppColorsList().appColors(
                  isDarkTheme,
                  customColor: settingsProvider.customAppColor > 0
                      ? settingsProvider.customAppColor
                      : null,
                );
                final selectedAppColor = palette.firstWhere(
                  (color) => color.index == settingsProvider.appColorIndex,
                  orElse: () => palette.first,
                );
                final appTheme = Styles.themeData(
                  appThemeMode: resolvedThemeMode,
                  isM3Enabled: settingsProvider.isMaterial3Enabled,
                  lightDynamicColor: lightDynamic,
                  darkDynamicColor: darkDynamic,
                  context: context,
                  appColor: selectedAppColor,
                  compactCorners:
                      devicePresentation != DevicePresentation.television,
                  occasionalTheme: appDependencyProvider.activeOccasionalTheme,
                  ambientColor: appDependencyProvider.activeAmbientColor,
                );
                unawaited(
                  HomeWidgetService.instance.syncResolvedTheme(appTheme),
                );
                final app = MaterialApp(
                  restorationScopeId: 'flixquest',
                  navigatorKey: InAppMessagingService.navigatorKey,
                  // Beta100 item 1: Firebase Analytics screen views for
                  // named routes (the update gates). The shell tabs and
                  // pushed full screens log their static names explicitly;
                  // the observer is null when the SDK is unavailable.
                  navigatorObservers: [
                    if (FirebaseAnalyticsService.instance.observer
                        case final observer?)
                      observer,
                  ],
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) =>
                      AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle(
                      // Beta93 item 5: the engine sets a 25%-opaque black
                      // status-bar scrim (0x40000000) and only re-sets the
                      // colour when a Dart style supplies a non-null
                      // statusBarColor — the fork never did (except the
                      // watch page), so a dark strip sat behind the status
                      // bar on Android 14 and below (API ≤ 34; on 15+ the
                      // OS forces a transparent bar). Transparent here,
                      // with the icon brightness paired per theme so white
                      // icons never land on a light background.
                      statusBarColor: Colors.transparent,
                      statusBarIconBrightness:
                          isDarkTheme ? Brightness.light : Brightness.dark,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarDividerColor: Colors.transparent,
                      systemNavigationBarIconBrightness:
                          isDarkTheme ? Brightness.light : Brightness.dark,
                      systemNavigationBarContrastEnforced: false,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (devicePresentation == DevicePresentation.television)
                          TvUpdateGate(child: child ?? const SizedBox.shrink())
                        else
                          MobileUpdateGate(
                              child: child ?? const SizedBox.shrink()),
                        // Mounted for television too, same as mobile: the
                        // overlay is non-interactive and its visibility
                        // wiring (shouldShowOccasionalEffects) already
                        // suppresses it where effects do not belong, so TV
                        // gets the seasonal effects (Diwali from Nov 6)
                        // that mobile already shows.
                        OccasionalEffectOverlay(
                          theme: appDependencyProvider.activeOccasionalTheme,
                          enabled: appDependencyProvider
                              .shouldShowOccasionalEffects,
                          visibilityListenable: appDependencyProvider,
                          visibilityResolver: () => appDependencyProvider
                              .shouldShowOccasionalEffects,
                        ),
                      ],
                    ),
                  ),
                  theme: appTheme,
                  home: UserState(
                    key: ValueKey<DevicePresentation>(devicePresentation),
                    devicePresentation: devicePresentation,
                  ),
                );
                // Wraps the app itself: it has to hear about system Backs
                // before the navigator does. Keep the wrapper mounted in both
                // modes so the navigator's home builder stays up to date.
                return TvBackKeyGuard(
                  enabled: devicePresentation == DevicePresentation.television,
                  child: app,
                );
              },
            ),
          );
        }));
  }
}

/// The phone and tablet app, under its bottom bar.
class FlixQuestHomePage extends StatelessWidget {
  const FlixQuestHomePage({
    super.key,
  });

  @override
  Widget build(BuildContext context) => const MobileShell();
}

/*

String? appVersion = _remoteConfig.getString('latest_version');
      SharedPreferences sharedPrefsSingleton = await SharedPreferences.getInstance();
      String? ignoreVersion = sharedPrefsSingleton.getString('ignore_version') ?? '';
      if (mounted &&
          appVersion != currentAppVersion &&
          (ignoreVersion == '' || ignoreVersion != currentAppVersion)) {
        showBottomSheet(
          context: context,
          builder: (context) {
            return Builder(
              builder: (BuildContext innerContext) {
                return UpdateBottom(
                  appVersion: appVersion,
                  ignoreVersion: ignoreVersion,
                  sharedPrefsSingleton: sharedPrefsSingleton,
                );
              },
            );
          },
        );
      }


*/
