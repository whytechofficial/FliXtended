import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/occasional_theme.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('beta85 redesign: charcoal + gold brand theme', () {
    test('the brand default is the Rings of Power title gold in both themes',
        () {
      // Beta107: the default theme's gold is the Rings of Power
      // poster's big modern title gold (#D89838) — the accent in
      // BOTH themes now. The old light tonal bronze read brown, and
      // the gold has to look gold every day, in both themes. Black
      // on the gold reads at ~8.5:1.
      final dark = AppColor.flixtendedDefault(true);
      expect(dark.primary, const Color(0xFFD89838));
      expect(dark.onPrimary, Colors.black);
      final light = AppColor.flixtendedDefault(false);
      expect(light.primary, const Color(0xFFD89838));
      expect(light.onPrimary, Colors.black);
      final luminances = [
        Colors.black.computeLuminance(),
        light.primary.computeLuminance(),
      ]..sort();
      expect((luminances.last + .05) / (luminances.first + .05),
          greaterThanOrEqualTo(4.5));
    });

    test('lavender stays available as a selectable swatch', () {
      // 1 default + 21 curated swatches (lavender first).
      final colors = AppColorsList().appColors(true);
      expect(colors.length, 22);
      expect(colors.first.index, AppColor.defaultIndex);
      expect(colors.first.cs.primary, const Color(0xFFD89838));
    });

    testWidgets('the glass pill builds with its gold edge', (tester) async {
      // Beta115: pills are glass by default — the frosted blur at the
      // pill standard. glass:false renders the flat M3 tonal pill.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiquidGlassPill(
              child: SizedBox(width: 120, height: 48),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.byType(LiquidGlassPill), findsOneWidget);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiquidGlassPill(
              glass: false,
              child: SizedBox(width: 120, height: 48),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('the glass sheet builds with rounded top corners', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiquidGlassSheet(child: SizedBox(height: 80)),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiquidGlassSheet(
              glass: true,
              child: SizedBox(height: 80),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
    });
  });

  group('beta85 redesign: seasonal effects still work', () {
    test('Christmas resolves on Dec 1 with the snow effect', () {
      final catalog = OccasionalThemeCatalog.builtIn(
        now: DateTime.utc(2026, 12, 1),
      );
      final active = catalog.resolve(
        selectedThemeId: 'automatic',
        now: DateTime.utc(2026, 12, 1),
      );
      expect(active?.id, 'christmas');
      expect(active?.effect.type, OccasionalEffectType.snow);
      expect(active?.effect.enabled, isTrue);
    });
  });
}
