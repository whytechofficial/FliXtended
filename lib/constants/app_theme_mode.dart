import 'package:flutter/material.dart';

/// Stored theme-preference values.
///
/// 'light', 'dark' and 'amoled' are fixed manual choices. 'system' follows
/// the device's system brightness and deliberately never resolves to
/// 'amoled': a dark system means the regular dark theme, a light system
/// means the light theme.
const String kSystemThemeMode = 'system';

/// The stored theme values, in the order the theme picker shows them:
/// System default first, then the three manual choices.
const List<String> kAppThemeModes = <String>[
  kSystemThemeMode,
  'light',
  'dark',
  'amoled',
];

/// Resolves a stored theme preference to the concrete mode the UI builds.
///
/// Only [kSystemThemeMode] depends on [systemBrightness]: dark system
/// resolves to 'dark', light system to 'light'. Every other stored value
/// (including unknown legacy values) passes through unchanged, so existing
/// Light/Dark/AMOLED behaviour — and the dark fallback for unknown values
/// in [Styles.themeData] — is untouched.
String resolveAppThemeMode(String storedMode, Brightness systemBrightness) {
  if (storedMode == kSystemThemeMode) {
    return systemBrightness == Brightness.dark ? 'dark' : 'light';
  }
  return storedMode;
}

/// Whether a *resolved* theme mode (see [resolveAppThemeMode]) renders dark.
bool isDarkResolvedThemeMode(String resolvedMode) =>
    resolvedMode == 'dark' || resolvedMode == 'amoled';
