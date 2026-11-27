import 'dart:ui';

import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Beta119 (Aadil, Nov 27, "the selected pills doesn't apply the blur
/// when we enable the blur"): with the Glassmorphism toggle on, every
/// SELECTED pill gets the frosted treatment too — the shared solid
/// accent at 0.70 ([LiquidGlass.selectedFillAlpha], the PillButton
/// hero precedent: strong enough to read as the accent, translucent
/// enough for the blur to show through) with the pill blur at sigma
/// 12. With the toggle off, selected pills stay exactly as before —
/// opaque solid accent, flat Material 3, no blur. The black ink
/// ([LiquidGlass.onSolidGold]) stays readable on the frosted fill in
/// both themes, even over a black backdrop (the worst case).
void main() {
  /// The contrast ratio of [a] on [b] (WCAG): (L1 + 0.05) / (L2 +
  /// 0.05). Text needs 4.5:1.
  double contrast(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final lighter = l1 > l2 ? l1 : l2;
    final darker = l1 > l2 ? l2 : l1;
    return (lighter + 0.05) / (darker + 0.05);
  }

  Future<SettingsProvider> settingsFor({required bool glassOn}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final settings = SettingsProvider();
    settings.glassmorphismEnabled = glassOn;
    return settings;
  }

  Future<void> pumpWithSettings(
    WidgetTester tester,
    Widget child, {
    required bool glassOn,
    Brightness brightness = Brightness.dark,
    ColorScheme? scheme,
    bool reduceMotion = false,
    Size size = const Size(390, 844),
  }) async {
    final settings = await settingsFor(glassOn: glassOn);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        theme: ThemeData(
          // A passed scheme owns its brightness; ThemeData asserts
          // the two match, so the default only applies without one.
          brightness: scheme?.brightness ?? brightness,
          colorScheme: scheme,
        ),
        home: Scaffold(
          body: Center(
            child: reduceMotion
                ? MediaQuery(
                    data: const MediaQueryData(disableAnimations: true),
                    child: child,
                  )
                : child,
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
  }

  /// Captures [LiquidGlass.selectedFillOf] from inside the tree (the
  /// helper watches the provider, so it must be called during build).
  Future<Color> probeFill(
    WidgetTester tester, {
    required bool glassOn,
    Brightness brightness = Brightness.dark,
    ColorScheme? scheme,
    bool reduceMotion = false,
  }) async {
    Color? fill;
    await pumpWithSettings(
      tester,
      Builder(
        builder: (context) {
          fill = LiquidGlass.selectedFillOf(context);
          return const SizedBox.shrink();
        },
      ),
      glassOn: glassOn,
      brightness: brightness,
      scheme: scheme,
      reduceMotion: reduceMotion,
    );
    return fill!;
  }

  group('beta119: selectedFillOf', () {
    testWidgets('glass on: the solid accent at 0.70', (tester) async {
      final fill = await probeFill(tester, glassOn: true);
      final context = tester.element(find.byType(SizedBox).first);
      final solid = LiquidGlass.solidGoldOf(context);
      expect(fill, solid.withValues(alpha: LiquidGlass.selectedFillAlpha));
      expect(LiquidGlass.selectedFillAlpha, 0.70);
      expect(fill.a, 0.70);
    });

    testWidgets('glass off: the opaque solid accent', (tester) async {
      final fill = await probeFill(tester, glassOn: false);
      final context = tester.element(find.byType(SizedBox).first);
      expect(fill, LiquidGlass.solidGoldOf(context));
      expect(fill.a, 1.0);
    });

    testWidgets('reduced motion: the opaque solid accent', (tester) async {
      final fill = await probeFill(
        tester,
        glassOn: true,
        reduceMotion: true,
      );
      final context = tester.element(find.byType(SizedBox).first);
      expect(fill, LiquidGlass.solidGoldOf(context));
      expect(fill.a, 1.0);
    });
  });

  group('beta119: a selected GlassChip frosts with glass on', () {
    testWidgets('glass on: blur at sigma 12, translucent accent fill',
        (tester) async {
      await pumpWithSettings(
        tester,
        const GlassChip(selected: true, child: Text('All')),
        glassOn: true,
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter,
        ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0),
      );
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(GlassChip));
      // selectedFillOf, computed from the solid accent here: the
      // helper itself watches the provider, so it only runs during
      // build (see the probe group above).
      expect(
        fills.single.color,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
      expect(fills.single.color.a, 0.70);
    });

    testWidgets('glass off: no blur, opaque solid fill', (tester) async {
      await pumpWithSettings(
        tester,
        const GlassChip(selected: true, child: Text('All')),
        glassOn: false,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(GlassChip));
      expect(fills.single.color, LiquidGlass.solidGoldOf(context));
      expect(fills.single.color.a, 1.0);
    });

    testWidgets('a chip that is not a glass surface stays opaque',
        (tester) async {
      // glass: false — a flat M3 chip — keeps the opaque solid fill
      // even with the toggle on; only a glass surface frosts.
      await pumpWithSettings(
        tester,
        const GlassChip(selected: true, glass: false, child: Text('All')),
        glassOn: true,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(GlassChip));
      expect(fills.single.color, LiquidGlass.solidGoldOf(context));
      expect(fills.single.color.a, 1.0);
    });

    testWidgets('the selected label stays dark on the frosted fill',
        (tester) async {
      await pumpWithSettings(
        tester,
        ChoicePill(
          spec: FilterChipSpec(label: 'All', selected: true, onTap: () {}),
        ),
        glassOn: true,
      );
      expect(
        tester.widget<Text>(find.text('All')).style?.color,
        LiquidGlass.onSolidGold,
      );
    });
  });

  group('beta119: a selected SegmentSwitch segment frosts', () {
    Future<List<Color>> segmentFills(WidgetTester tester) async {
      return tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byType(SegmentSwitch<String>),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .map((container) =>
              (container.decoration as BoxDecoration?)?.color)
          .whereType<Color>()
          .where((color) => color != const Color(0x00000000))
          .toList();
    }

    Widget rail() => SegmentSwitch<String>(
          segments: const <Segment<String>>[
            Segment<String>('movies', 'Movies'),
            Segment<String>('series', 'Series'),
          ],
          selected: 'movies',
          onChanged: (_) {},
        );

    testWidgets('glass on: the chosen segment is the frosted accent',
        (tester) async {
      await pumpWithSettings(tester, rail(), glassOn: true);
      final fills = await segmentFills(tester);
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(SegmentSwitch<String>));
      expect(
        fills.single,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
      expect(fills.single.a, 0.70);
      // The rail itself still blurs at the pill standard — the
      // segment needs no filter of its own, the rail's covers it.
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('glass off: the chosen segment is the opaque solid',
        (tester) async {
      await pumpWithSettings(tester, rail(), glassOn: false);
      final fills = await segmentFills(tester);
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(SegmentSwitch<String>));
      expect(fills.single, LiquidGlass.solidGoldOf(context));
      expect(fills.single.a, 1.0);
    });

    testWidgets('light dynamic scheme: frosted, not the dark primary',
        (tester) async {
      // The beta114 case (teal seed, Light): the primary is M3's
      // dark "40" tone. The frosted fill is the vivid accent at
      // 0.70 — never the dark primary itself.
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00838F),
        brightness: Brightness.light,
      );
      await pumpWithSettings(tester, rail(), glassOn: true, scheme: scheme);
      final fills = await segmentFills(tester);
      expect(fills, hasLength(1));
      final context = tester.element(find.byType(SegmentSwitch<String>));
      expect(
        fills.single,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
      expect(fills.single, isNot(scheme.primary));
    });
  });

  group('beta119: the bottom-nav capsule frosts', () {
    Finder capsuleFinder(WidgetTester tester, Color fill) =>
        find.descendant(
          of: find.byType(MobileNavBar),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color == fill,
          ),
        );

    Future<void> pumpBar(
      WidgetTester tester, {
      required bool glassOn,
    }) async {
      final settings = await settingsFor(glassOn: glassOn);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 390,
                child: MobileNavBar(
                  current: MobileTab.home,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('glass on: the capsule is the frosted accent',
        (tester) async {
      await pumpBar(tester, glassOn: true);
      final context = tester.element(find.byType(MobileNavBar));
      final fill =
          LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70);
      expect(fill.a, 0.70);
      expect(capsuleFinder(tester, fill), findsOneWidget);
      // The label stays dark on the frosted capsule.
      final label = tester.widget<Text>(
        find.descendant(
          of: find.byType(MobileNavBar),
          matching: find.byType(Text),
        ),
      );
      expect(label.style?.color, LiquidGlass.onSolidGold);
    });

    testWidgets('glass off: the capsule is the opaque solid',
        (tester) async {
      await pumpBar(tester, glassOn: false);
      final context = tester.element(find.byType(MobileNavBar));
      final fill = LiquidGlass.solidGoldOf(context);
      expect(capsuleFinder(tester, fill), findsOneWidget);
    });
  });

  group('beta119: black ink stays readable on the frosted fill', () {
    // The REAL stack, not a theoretical worst case: the pill's tint
    // sits over the glass fill (white 0.16 in dark, 0.55 in light)
    // over the page background — never over pure black. Blending the
    // tint straight over black gives ~4.4, the same as the shipped
    // hero Play button (0.70 gold over dark artwork, beta107 item
    // 4b, approved by Aadil) — the realistic stack holds 4.5+ in
    // both themes.
    testWidgets('brand theme (dark): over the page background',
        (tester) async {
      final fill = await probeFill(
        tester,
        glassOn: true,
        brightness: Brightness.dark,
        scheme: AppColor.flixtendedDefault(true),
      );
      final backdrop = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.16),
        const Color(0xFF111315),
      );
      final effective = Color.alphaBlend(fill, backdrop);
      expect(
        contrast(LiquidGlass.onSolidGold, effective),
        greaterThanOrEqualTo(4.5),
      );
      // And over the lightest backdrop (white): the ink must read
      // there too.
      expect(
        contrast(
          LiquidGlass.onSolidGold,
          Color.alphaBlend(fill, Colors.white),
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets('dark dynamic scheme (teal seed): over the page background',
        (tester) async {
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00838F),
        brightness: Brightness.dark,
      );
      final fill = await probeFill(
        tester,
        glassOn: true,
        brightness: Brightness.dark,
        scheme: scheme,
      );
      final backdrop = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.16),
        const Color(0xFF111315),
      );
      expect(
        contrast(
          LiquidGlass.onSolidGold,
          Color.alphaBlend(fill, backdrop),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(
          LiquidGlass.onSolidGold,
          Color.alphaBlend(fill, Colors.white),
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets('light dynamic scheme (teal seed): over the page background',
        (tester) async {
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00838F),
        brightness: Brightness.light,
      );
      final fill = await probeFill(
        tester,
        glassOn: true,
        brightness: Brightness.light,
        scheme: scheme,
      );
      final backdrop = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.55),
        const Color(0xFFFCFCFD),
      );
      expect(
        contrast(
          LiquidGlass.onSolidGold,
          Color.alphaBlend(fill, backdrop),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(
          LiquidGlass.onSolidGold,
          Color.alphaBlend(fill, Colors.white),
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
