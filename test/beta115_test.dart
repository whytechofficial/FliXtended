import 'dart:ui';

import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/preferences/setting_preferences.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Beta115 (Aadil, Nov 27, "we will enable it on pills"): the pill
  // blur is ON by default, at the Android 17 frosted strength
  // (sigma 8 since beta121 — was 12, "not too heavy, but a bit
  // heavy"; beta121 cut it because sigma 12 was too laggy on his
  // phone — weaker, not gone), on EVERY pill in the app — nav bar,
  // header pills, filter pills, chips, segmented rails, action pills,
  // overlay pills, sheet pills. The player stays exactly as it is:
  // zero blur, no BackdropFilter added there.
  // The Glassmorphism toggle stays the off-switch: toggle off, the
  // app turns back into the flat Material 3 design, no blur.

  group('beta115: pill blur ships on by default', () {
    test('a fresh SettingsProvider starts with glass on', () {
      expect(SettingsProvider().glassmorphismEnabled, isTrue);
    });

    test('no stored value reads as on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      expect(await SettingsPreferences().getGlassmorphismEnabled(), isTrue);
    });

    test('a stored off stays off', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'glassmorphism_enabled': false,
      });
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      expect(await SettingsPreferences().getGlassmorphismEnabled(), isFalse);
    });

    test('the pill standard is the frosted strength, 8', () {
      expect(LiquidGlass.pillBlurSigma, 8);
    });
  });

  group('beta115: every pill blurs at the pill standard', () {
    Future<void> pumpPill(
      WidgetTester tester,
      Widget pill, {
      bool glassOn = true,
    }) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      final settings = SettingsProvider();
      settings.glassmorphismEnabled = glassOn;
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(body: Center(child: pill)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    ImageFilter backdropFilterOf(WidgetTester tester) =>
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;

    testWidgets('the nav/search pill blurs at sigma 8', (tester) async {
      await pumpPill(tester, const LiquidGlassPill(child: Text('x')));
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
    });

    testWidgets('an unselected chip blurs at sigma 8', (tester) async {
      await pumpPill(
        tester,
        const GlassChip(child: Text('All')),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
    });

    testWidgets('a selected chip blurs at sigma 8 (frosted accent, beta119)',
        (tester) async {
      // Beta119 (Aadil, Nov 27, "the selected pills doesn't apply the
      // blur"): a selected chip no longer skips its blur — it is the
      // frosted accent (the solid accent at 0.70) with the pill blur,
      // like every other pill. The old skip was beta115's settlement;
      // beta119 supersedes it.
      await pumpPill(
        tester,
        const GlassChip(selected: true, child: Text('All')),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
      final context = tester.element(find.byType(GlassChip));
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      expect(
        fills.single.color,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
    });

    testWidgets('a segmented rail blurs at sigma 8', (tester) async {
      await pumpPill(
        tester,
        SegmentSwitch<String>(
          segments: const <Segment<String>>[
            Segment<String>('movies', 'Movies'),
            Segment<String>('series', 'Series'),
          ],
          selected: 'movies',
          onChanged: (_) {},
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
    });

    testWidgets('a header title pill blurs at sigma 8', (tester) async {
      await pumpPill(
        tester,
        const GlassHeaderRow(title: 'Title', glass: true),
      );
      // Two filters: the title pill and the header's back circle —
      // both are pills, both frosted at the pill standard.
      expect(find.byType(BackdropFilter), findsNWidgets(2));
      for (final filter in tester
          .widgetList<BackdropFilter>(find.byType(BackdropFilter))
          .map((w) => w.filter)) {
        expect(filter, ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0));
      }
    });

    testWidgets('a header title pill stays flat without glass',
        (tester) async {
      // A plain leading, so the only LiquidGlass in the row is the
      // title pill: the default back circle is a frosted pill of
      // its own (covered by the round-circle test above).
      await pumpPill(
        tester,
        const GlassHeaderRow(
          title: 'Title',
          leading: SizedBox.square(dimension: 40),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('a round action circle blurs at sigma 8', (tester) async {
      await pumpPill(
        tester,
        GlassRoundButton(
          icon: PhosphorIcons.arrowsClockwise(),
          glass: true,
          onPressed: () {},
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
    });

    testWidgets('a round action circle stays flat without glass',
        (tester) async {
      await pumpPill(
        tester,
        GlassRoundButton(
          icon: PhosphorIcons.arrowsClockwise(),
          onPressed: () {},
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('a hero button on artwork blurs at sigma 8',
        (tester) async {
      await pumpPill(
        tester,
        PillButton(
          label: 'Play',
          icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
          primary: true,
          glass: true,
          onArtwork: true,
          onPressed: () {},
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 8.0, sigmaY: 8.0),
      );
    });

    testWidgets(
        'a primary button NOT on artwork keeps the light blur '
        '(the player preview Play stays exactly as it is)',
        (tester) async {
      await pumpPill(
        tester,
        PillButton(
          label: 'Play',
          icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
          primary: true,
          glass: true,
          onPressed: () {},
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        backdropFilterOf(tester),
        ImageFilter.blur(sigmaX: 3.0, sigmaY: 3.0),
      );
    });
  });

  group('beta115: toggle off is flat Material 3, no blur', () {
    testWidgets('a pill renders no blur with the toggle off',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      final settings = SettingsProvider();
      settings.glassmorphismEnabled = false;
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: const Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    LiquidGlassPill(child: Text('pill')),
                    GlassChip(child: Text('chip')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });
}
