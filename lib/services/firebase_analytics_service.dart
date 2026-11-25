import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/widgets.dart';

/// Firebase Analytics, minimal — counts and screens only.
///
/// Deliberately separate from the Mixpanel AnalyticsService: this one
/// sends nothing but the SDK's automatic user/session counts and the
/// screen names logged below. No watch history, no searches, no titles,
/// no event properties at all. The observer covers named routes; the
/// shell tabs and the pushed full screens log their static names
/// explicitly because the app navigates mostly through unnamed routes.
///
/// Off is fully off: [setEnabled] calls
/// `setAnalyticsCollectionEnabled(false)`, which stops all collection
/// (including the automatic counts) until it is turned back on. Every
/// method is a no-op when Firebase is unavailable, so the app never
/// depends on analytics being present.
class FirebaseAnalyticsService {
  FirebaseAnalyticsService._();

  static FirebaseAnalyticsService? _instance;

  static FirebaseAnalyticsService get instance =>
      _instance ??= FirebaseAnalyticsService._();

  FirebaseAnalytics? _analytics;

  /// The navigator observer, created once with the SDK so the app's
  /// [MaterialApp] keeps the same observer across rebuilds.
  NavigatorObserver? _observer;

  /// The persisted opt-out, default on. Mirrors the Settings toggle.
  bool _enabled = true;

  bool get isEnabled => _enabled;

  /// Whether the SDK is reachable (Firebase initialized successfully).
  bool get isAvailable => _analytics != null;

  /// Binds the SDK and applies the persisted opt-out. Safe to call when
  /// Firebase failed to initialize — the service then stays unavailable
  /// and every other method is a no-op.
  Future<void> init({required bool enabled}) async {
    _enabled = enabled;
    try {
      _analytics = FirebaseAnalytics.instance;
      _observer = FirebaseAnalyticsObserver(analytics: _analytics!);
      await _analytics!.setAnalyticsCollectionEnabled(enabled);
    } catch (_) {
      _analytics = null;
      _observer = null;
    }
  }

  /// Turns collection fully off (`false`) or back on (`true`). The
  /// Settings toggle calls this; the preference itself lives in
  /// SettingsProvider.
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    try {
      await _analytics?.setAnalyticsCollectionEnabled(enabled);
    } catch (_) {}
  }

  /// The navigator observer for the app's [MaterialApp]. Null when the
  /// SDK is unavailable. Only named routes produce a screen view (the
  /// observer reads `RouteSettings.name`); the shell tabs and pushed
  /// full screens log explicitly through [logScreenView].
  NavigatorObserver? get observer => _observer;

  /// Logs a screen view for a static screen name — a tab id or a screen
  /// name, never a content title. No-op when collection is off or the
  /// SDK is unavailable.
  Future<void> logScreenView(String screenName, {String? screenClass}) async {
    if (!_enabled) return;
    try {
      await _analytics?.logScreenView(
        screenName: screenName,
        screenClass: screenClass,
      );
    } catch (_) {}
  }
}
