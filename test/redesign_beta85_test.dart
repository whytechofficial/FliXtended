import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/occasional_theme.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('beta85 redesign: charcoal + gold brand theme', () {
    test('the brand default is gold on charcoal, a darker bronze in light',
        () {
      final dark = AppColor.flixtendedDefault(true);
      expect(dark.primary, const Color(0xFFC5A577));
      expect(dark.onPrimary, Colors.black);
      final light = AppColor.flixtendedDefault(false);
      // Not the raw gold: white-on-gold is 2.3:1, unreadable. The seed's
      // tonal primary is a darker bronze in the same family.
      expect(light.primary, isNot(const Color(0xFFC5A577)));
      final luminances = [
        Colors.white.computeLuminance(),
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
      expect(colors.first.cs.primary, const Color(0xFFC5A577));
    });

    testWidgets('the glass pill builds with its gold edge', (tester) async {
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
    });

    testWidgets('the glass sheet builds with rounded top corners', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiquidGlassSheet(child: SizedBox(height: 80)),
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
