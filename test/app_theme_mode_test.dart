import 'package:flixquest/constants/app_theme_mode.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThemeData _themeFor(
  BuildContext context,
  String mode,
) =>
    Styles.themeData(
      appThemeMode: mode,
      isM3Enabled: false,
      lightDynamicColor: null,
      darkDynamicColor: null,
      context: context,
      appColor: AppColorsList().appColors(mode != 'light').first,
    );

void main() {
  group('resolveAppThemeMode', () {
    test('system follows the device brightness, never AMOLED', () {
      expect(
        resolveAppThemeMode('system', Brightness.dark),
        'dark',
      );
      expect(
        resolveAppThemeMode('system', Brightness.light),
        'light',
      );
    });

    test('manual choices pass through unchanged', () {
      for (final mode in const <String>['light', 'dark', 'amoled']) {
        expect(resolveAppThemeMode(mode, Brightness.dark), mode);
        expect(resolveAppThemeMode(mode, Brightness.light), mode);
      }
    });

    test('unknown legacy values pass through to the existing dark fallback',
        () {
      expect(resolveAppThemeMode('unknown', Brightness.light), 'unknown');
    });

    test('picker order is System default, Light, Dark, AMOLED', () {
      expect(
        kAppThemeModes,
        const <String>['system', 'light', 'dark', 'amoled'],
      );
    });
  });

  group('Styles.themeData with system mode', () {
    testWidgets('dark system builds the dark theme', (tester) async {
      late ThemeData theme;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.dark),
          child: Builder(
            builder: (context) {
              theme = _themeFor(context, 'system');
              return const SizedBox();
            },
          ),
        ),
      );
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, isNot(Colors.black));
    });

    testWidgets('light system builds the light theme', (tester) async {
      late ThemeData theme;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.light),
          child: Builder(
            builder: (context) {
              theme = _themeFor(context, 'system');
              return const SizedBox();
            },
          ),
        ),
      );
      expect(theme.brightness, Brightness.light);
    });

    testWidgets('AMOLED stays true black and is untouched by system',
        (tester) async {
      late ThemeData theme;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.light),
          child: Builder(
            builder: (context) {
              theme = _themeFor(context, 'amoled');
              return const SizedBox();
            },
          ),
        ),
      );
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, Colors.black);
    });
  });
}
