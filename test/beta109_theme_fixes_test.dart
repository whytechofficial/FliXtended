import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/widgets/animated_splash.dart';

/// Beta109 problems 1 + 6: the splash must stay fixed gold, and the
/// dynamic scheme's missing container roles must be completed at the
/// source so unselected surfaces stop vanishing with M3 theming on.

/// The dynamic scheme the OS hands over, as `dynamic_color` builds it:
/// the old roles only, no surface-container roles — so Flutter's
/// [ColorScheme] getters fall back to `surface` for all five.
ColorScheme _fakeDynamicScheme({required bool dark}) {
  return ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    // Aadil's wallpaper blue (sampled from his screenshots: the selected
    // pill is (55, 189, 216)).
    primary: const Color(0xFF37BDD8),
    onPrimary: Colors.black,
    secondary: const Color(0xFF37BDD8),
    onSecondary: Colors.black,
    error: Colors.red,
    onError: Colors.white,
    // Sampled page colours from his Kaveri screenshots.
    surface: dark ? const Color(0xFF181C1D) : const Color(0xFFF9FDFE),
    onSurface: dark ? const Color(0xFFE6E6E6) : const Color(0xFF191C1D),
  );
}

Future<Set<Color>> _paintedOpaqueColors(
  CustomPainter painter,
  Size size,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final data = bytes!.buffer.asUint8List();
  final colors = <Color>{};
  for (var i = 0; i + 3 < data.length; i += 4) {
    if (data[i + 3] == 255) {
      colors.add(
        Color.fromARGB(255, data[i], data[i + 1], data[i + 2]),
      );
    }
  }
  return colors;
}

void main() {
  group('beta109 problem 1: splash F is fixed gold', () {
    const golds = <Color>[
      Color(0xFFE8C15A),
      Color(0xFFD4AF37),
      Color(0xFFB08A2E),
    ];

    testWidgets('paints gold with no Theme ancestor (the live bug)',
        (tester) async {
      // Exactly the live setup: SplashGate sits above the MaterialApp,
      // so the splash has no Theme ancestor and Theme.of falls back to
      // Flutter's default light theme (primary #6200EE, blue-violet).
      await tester.pumpWidget(const AnimatedSplash());
      await tester.pump(const Duration(milliseconds: 1000));
      // The F logo's CustomPaint — not just the first one in the tree:
      // a MaterialApp adds its debug banner (a CustomPaint with a null
      // painter) ahead of it, and painting needs the real async zone or
      // toImage never returns (beta109: the first version of this test
      // hung the full 10-minute timeout there).
      final painter = tester
          .widget<CustomPaint>(
            find
                .byWidgetPredicate(
                  (widget) => widget is CustomPaint && widget.painter != null,
                )
                .first,
          )
          .painter!;
      final colors = await tester.runAsync(
            () => _paintedOpaqueColors(painter, const Size(216, 288)),
          ) ??
          <Color>{};
      expect(colors, isNotEmpty);
      for (final color in colors) {
        expect(golds, contains(color),
            reason: 'splash painted $color, expected only fixed golds');
      }
      expect(colors, containsAll(golds));
    });

    testWidgets('paints gold even under a blue theme', (tester) async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: _fakeDynamicScheme(dark: true),
        ),
        home: const AnimatedSplash(),
      ));
      await tester.pump(const Duration(milliseconds: 1000));
      final painter = tester
          .widget<CustomPaint>(
            find
                .byWidgetPredicate(
                  (widget) => widget is CustomPaint && widget.painter != null,
                )
                .first,
          )
          .painter!;
      final colors = await tester.runAsync(
            () => _paintedOpaqueColors(painter, const Size(216, 288)),
          ) ??
          <Color>{};
      expect(colors, isNotEmpty);
      for (final color in colors) {
        expect(golds, contains(color),
            reason: 'splash painted $color under a blue theme');
      }
    });
  });

  group('beta109 problem 6: dynamic scheme container roles', () {
    Future<ThemeData> themeFor(
      WidgetTester tester, {
      required bool isM3,
      required bool dark,
    }) async {
      late ThemeData theme;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              theme = Styles.themeData(
                appThemeMode: dark ? 'dark' : 'light',
                isM3Enabled: isM3,
                lightDynamicColor: _fakeDynamicScheme(dark: false),
                darkDynamicColor: _fakeDynamicScheme(dark: true),
                context: context,
                appColor: AppColor(
                  cs: AppColor.flixtendedDefault(dark),
                  index: AppColor.defaultIndex,
                ),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return theme;
    }

    testWidgets('dynamic scheme: unselected surface is a step off the page',
        (tester) async {
      final theme = await themeFor(tester, isM3: true, dark: true);
      final colors = theme.colorScheme;
      // The page stays the dynamic surface.
      expect(theme.scaffoldBackgroundColor,
          _fakeDynamicScheme(dark: true).surface);
      // The selected colour stays the dynamic primary.
      expect(colors.primary, const Color(0xFF37BDD8));
      // The container roles are completed, not the page colour.
      expect(colors.surfaceContainer, isNot(colors.surface));
      expect(colors.surfaceContainerLow, isNot(colors.surface));
      expect(colors.surfaceContainerHigh, isNot(colors.surface));
      expect(colors.surfaceContainerHighest, isNot(colors.surface));
      // Dark: the container is LIGHTER than the page (a step up).
      expect(
        colors.surfaceContainer.computeLuminance(),
        greaterThan(colors.surface.computeLuminance()),
      );
    });

    testWidgets('dynamic scheme (light): container is a step off the page',
        (tester) async {
      final theme = await themeFor(tester, isM3: true, dark: false);
      final colors = theme.colorScheme;
      expect(theme.scaffoldBackgroundColor,
          _fakeDynamicScheme(dark: false).surface);
      expect(colors.primary, const Color(0xFF37BDD8));
      expect(colors.surfaceContainer, isNot(colors.surface));
      // Light: the container is DARKER than the page (a step down).
      expect(
        colors.surfaceContainer.computeLuminance(),
        lessThan(colors.surface.computeLuminance()),
      );
    });

    testWidgets('brand theme (M3 off) is untouched', (tester) async {
      final theme = await themeFor(tester, isM3: false, dark: true);
      expect(theme.colorScheme.surfaceContainer, const Color(0xFF1D2023));
      expect(theme.colorScheme.primary, const Color(0xFFD89838));
    });
  });
}
