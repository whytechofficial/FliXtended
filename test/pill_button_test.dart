import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/widgets/details_header.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('right to left, Play still points forward; other icons mirror',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            children: <Widget>[
              PillButton(
                label: 'Play',
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                onPressed: () {},
              ),
              PillButton(
                label: 'My List',
                icon: PhosphorIcons.plus(),
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );
    TextDirection directionOf(IconData icon) => Directionality.of(
          tester.element(find.byIcon(icon)),
        );
    expect(directionOf(PhosphorIcons.play(PhosphorIconsStyle.fill)),
        TextDirection.ltr);
    expect(directionOf(PhosphorIcons.plus()), TextDirection.rtl);
  });

  /// Beta92 item 2: with glassmorphism off in light mode the glass fill is
  /// an opaque near-white panel, so a white label/icon on artwork vanishes
  /// on it. The three on-artwork glass buttons fall back to dark ink there
  /// and keep white otherwise.
  Future<void> pumpArtworkButton(
    WidgetTester tester,
    Widget child, {
    required bool glassOff,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final settings = SettingsProvider();
    settings.glassmorphismEnabled = !glassOff;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('glass off + light mode: hero Watchlist label goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Watchlist',
        icon: PhosphorIcons.plus(),
        glass: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color = tester.widget<Text>(find.text('Watchlist')).style!.color!;
    expect(color.computeLuminance(), lessThan(0.5));
    // The primary Play button keeps its black label in both states.
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Play',
        icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
        glass: true,
        primary: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    expect(tester.widget<Text>(find.text('Play')).style!.color,
        const Color(0xFF000000));
  });

  testWidgets('glass on + light mode: hero Watchlist label stays white',
      (tester) async {
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Watchlist',
        icon: PhosphorIcons.plus(),
        glass: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: false,
    );
    expect(tester.widget<Text>(find.text('Watchlist')).style!.color,
        const Color(0xFFFFFFFF));
  });

  // Beta107 item 4(b): the primary glass button on artwork is liquid
  // glass with the blur — the title gold as a strong tint (0.70) over
  // the blurred artwork, so it reads as gold and the blur still shows
  // through. Beta106's solid gold is superseded by Aadil's "Bring
  // liquid glass blur here".
  testWidgets('glass on + light mode: hero Play button is liquid glass gold',
      (tester) async {
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Play',
        icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
        glass: true,
        primary: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: false,
    );
    final context = tester.element(find.byType(PillButton));
    final gold = LiquidGlass.solidGoldOf(context);
    // The LiquidGlass tint around the button is the title gold, strong
    // enough to read as gold, translucent enough for the blur to show.
    final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
    expect(glass.tint, gold.withValues(alpha: 0.70));
    // And the blur runs under it: liquid glass, not solid gold.
    expect(find.byType(BackdropFilter), findsOneWidget);
    // The label stays black on the gold.
    expect(tester.widget<Text>(find.text('Play')).style!.color,
        const Color(0xFF000000));
  });

  // Beta107 item 4(b), brand theme: the gold reads as a yellow gold,
  // not the accent's dark bronze and not a pale beige — translucent
  // now, over the blur.
  testWidgets('brand theme: hero Play button is a yellow gold, not brown',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final settings = SettingsProvider();
    // Glass ON: the beta107 approved look — the title gold as a
    // strong translucent tint (0.70) over the blurred artwork.
    settings.glassmorphismEnabled = true;
    const seed = Color(0xFFC5A577);
    final scheme = ColorScheme.fromSeed(
        seedColor: seed, brightness: Brightness.light);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          theme: ThemeData(colorScheme: scheme),
          home: Scaffold(
            body: Center(
              child: PillButton(
                label: 'Play',
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                glass: true,
                primary: true,
                onArtwork: true,
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
    final tint = glass.tint!;
    // Translucent (8-bit alpha 0.70 * 255), not opaque: the blur
    // shows through the gold.
    expect((tint.a * 255).round(), (0.70 * 255).round());
    // A yellow gold: hue in the gold band, vivid, mid-tone — not the
    // accent's dark bronze (#7E570E) and not a pale beige.
    final hsl = HSLColor.fromColor(tint);
    expect(hsl.hue, inInclusiveRange(30, 50));
    expect(hsl.saturation, greaterThan(0.5));
    expect(hsl.lightness, inInclusiveRange(0.45, 0.65));
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets(
      'beta108: hero Play button is solid gold with glass off', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final settings = SettingsProvider();
    // Glass OFF (set explicitly — beta115 flipped the default to
    // on): no stored value, so the provider starts on; turning it
    // off here keeps the beta108 assertion — the hero button is
    // solid gold instead of the translucent glass tint — the same
    // gold, black label, no blur behind it.
    settings.glassmorphismEnabled = false;
    expect(settings.glassmorphismEnabled, isFalse);
    const seed = Color(0xFFC5A577);
    final scheme = ColorScheme.fromSeed(
        seedColor: seed, brightness: Brightness.light);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          theme: ThemeData(colorScheme: scheme),
          home: Scaffold(
            body: Center(
              child: PillButton(
                label: 'Play',
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                glass: true,
                primary: true,
                onArtwork: true,
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
    final tint = glass.tint!;
    final context = tester.element(find.byType(PillButton));
    expect(tint, LiquidGlass.solidGoldOf(context));
    expect((tint.a * 255).round(), 255);
    final hsl = HSLColor.fromColor(tint);
    expect(hsl.hue, inInclusiveRange(30, 50));
    expect(hsl.saturation, greaterThan(0.5));
    expect(hsl.lightness, inInclusiveRange(0.45, 0.65));
    expect(find.byType(BackdropFilter), findsNothing);
    final label = tester.widget<Text>(find.text('Play'));
    expect(label.style?.color, const Color(0xFF000000));
  });

  testWidgets('glass off + light mode: white round-button icon goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      GlassRoundButton(
        icon: PhosphorIcons.trash(),
        iconColor: const Color(0xFFFFFFFF),
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color =
        tester.widget<Icon>(find.byIcon(PhosphorIcons.trash())).color!;
    expect(color.computeLuminance(), lessThan(0.5));
  });

  testWidgets('glass off + light mode: details back button goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      DetailsRoundButton(
        icon: PhosphorIcons.caretLeft(),
        tooltip: 'Back',
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color = tester.widget<IconButton>(find.byType(IconButton)).color!;
    expect(color.computeLuminance(), lessThan(0.5));
  });
}
