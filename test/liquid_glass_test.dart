import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Beta107 (Aadil, Nov 26, "let the Material D3 completely take over
  /// the app"): the app is Material 3 now — flat tonal surfaces, NO
  /// glass blur and NO glass fill anywhere, EXCEPT the surfaces that
  /// opt in with [LiquidGlass.glass]: the hero Play button, the
  /// details action chips, and (in the fork) the player controls. The
  /// DEFAULT [LiquidGlass] / [GlassCard] / [GlassChip] /
  /// [LiquidGlassPill] is a flat opaque M3 tonal surface
  /// ([ColorScheme.surfaceContainer]) with no BackdropFilter, no
  /// translucent fill, no hairline and no shadow. A selected chip is
  /// the SOLID gold fill (beta108 item 2 — the old 22% accent tint
  /// read brown over dark charcoal), and a caller-passed borderColor
  /// still draws its edge. The [solid] panel (the bottom nav pill,
  /// beta106) keeps its exact opaque colours, hairline and shadow.
  /// Beta108 item 2e: the glass toggle ships OFF by default — these
  /// pumps have no SettingsProvider, so the no-provider fallback
  /// (glass on) applies wherever a test needs the glass path.
  ///
  /// Before beta107 this widget was glass by default (the Instagram/
  /// Telegram model, beta96: translucent fill + backdrop blur + faint
  /// neutral hairline + soft shadow; light blur sigma 3, home sigma 6,
  /// beta104). The glass assertions below now pump with `glass: true`;
  /// the flat-default assertions pump without it. The beta96 "no
  /// painted highlight" rule still holds in both modes: there is no
  /// glare, no ring, no top light anywhere.
  BoxDecoration panelDecoration(WidgetTester tester, Type rootType) {
    final containers = tester.widgetList<Container>(
      find.descendant(
        of: find.byType(rootType),
        matching: find.byType(Container),
      ),
    );
    final decorated =
        containers.where((c) => c.decoration is BoxDecoration).toList();
    expect(decorated, hasLength(1));
    return decorated.single.decoration as BoxDecoration;
  }

  Border? panelBorder(WidgetTester tester, Type rootType) =>
      panelDecoration(tester, rootType).border as Border?;

  List<Positioned> innerStrips(WidgetTester tester, Type rootType) => tester
      .widgetList<Positioned>(
        find.descendant(
          of: find.byType(rootType),
          matching: find.byType(Positioned),
        ),
      )
      .where((positioned) => positioned.height == 2)
      .toList();

  /// No painted highlight anywhere in the surface: with the glow
  /// deleted, a bare card/chip paints nothing at all (the snow cap is
  /// the only CustomPaint a glass surface can ever draw, and these
  /// pumps never enable it). A CustomPaint with neither a painter nor
  /// a foreground painter — the no-op placeholder Material/InkWell
  /// leaves behind — paints nothing and does not count. (A Material
  /// child paints its own rounded shape through a foregroundPainter;
  /// that is Material's shape rendering, not a glass highlight, so
  /// tests with Material children do not use this helper.)
  void expectNoPaintedHighlight(WidgetTester tester, Type rootType) {
    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(rootType),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      paints.where(
        (p) => p.painter != null || p.foregroundPainter != null,
      ),
      isEmpty,
    );
  }

  void expectUniformFaintBorder(WidgetTester tester, Type rootType) {
    final border = panelBorder(tester, rootType)!;
    expect(border.top.color, border.left.color);
    expect(border.left.color, border.right.color);
    expect(border.right.color, border.bottom.color);
    expect(border.top.width, border.left.width);
    expect(border.left.width, border.bottom.width);
  }

  Future<void> pumpCard(
    WidgetTester tester, {
    required Brightness brightness,
    bool reduceMotion = false,
    bool glass = false,
  }) async {
    final card = GlassCard(glass: glass, child: const Text('x'));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: reduceMotion
              ? MediaQuery(
                  data: const MediaQueryData(disableAnimations: true),
                  child: card,
                )
              : card,
        ),
      ),
    );
  }

  Future<void> pumpChip(
    WidgetTester tester, {
    required Brightness brightness,
    required bool selected,
    bool glass = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: GlassChip(
            selected: selected,
            glass: glass,
            child: const Text('x'),
          ),
        ),
      ),
    );
  }

  testWidgets('beta107: the default card is flat M3, no blur, no glass fill',
      (tester) async {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      await pumpCard(tester, brightness: brightness);
      // Settle the AnimatedTheme transition, so the panel reads the
      // pumped theme's surfaceContainer, not the previous theme's.
      await tester.pumpAndSettle();
      expect(innerStrips(tester, GlassCard), isEmpty);
      expectNoPaintedHighlight(tester, GlassCard);
      // No blur at all by default: the flat tonal surface.
      expect(
        find.descendant(
          of: find.byType(GlassCard),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      final decoration = panelDecoration(tester, GlassCard);
      expect(
        decoration.color,
        ThemeData(brightness: brightness).colorScheme.surfaceContainer,
      );
      // No hairline and no shadow on the flat surface: the tonal
      // fill is the edge.
      expect(panelBorder(tester, GlassCard), isNull);
      expect(decoration.boxShadow, isNull);
    }
  });

  testWidgets('beta107: glass:true dark mode blurs, no ring, no line',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark, glass: true);
    // No strip inside the card at all, and no painted highlight of
    // any kind — no glow, no ring, no top light.
    expect(innerStrips(tester, GlassCard), isEmpty);
    expectNoPaintedHighlight(tester, GlassCard);
    // The glass look is the blur: the content behind shows through
    // the translucent fill, blurred by the BackdropFilter.
    expect(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    final decoration = panelDecoration(tester, GlassCard);
    // Beta104: the dark tint is gone — the fill is a light, near-clear
    // white in dark mode too (was 0xFF1B1C1E at 0.62), so the page
    // shows through almost untouched. The edge is carried by the
    // hairline and the shadow.
    expect(
      decoration.color,
      Colors.white.withValues(alpha: 0.16),
    );
    // One uniform faint neutral hairline on all four sides — the
    // edge is defined by the fill difference and the barely-visible
    // line, never by a bright or accent stroke.
    expectUniformFaintBorder(tester, GlassCard);
    expect(
      panelBorder(tester, GlassCard)!.top.color,
      Colors.white.withValues(alpha: 0.14),
    );
  });

  testWidgets('beta107: glass:true light mode blurs, no ring, no line',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.light, glass: true);
    expect(innerStrips(tester, GlassCard), isEmpty);
    expectNoPaintedHighlight(tester, GlassCard);
    expect(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    final decoration = panelDecoration(tester, GlassCard);
    expect(decoration.color, Colors.white.withValues(alpha: 0.55));
    expectUniformFaintBorder(tester, GlassCard);
    expect(
      panelBorder(tester, GlassCard)!.top.color,
      ThemeData(brightness: Brightness.light)
          .colorScheme
          .onSurface
          .withValues(alpha: 0.14),
    );
  });

  testWidgets('beta107: glass:true + reduced motion falls back to flat',
      (tester) async {
    await pumpCard(
      tester,
      brightness: Brightness.dark,
      reduceMotion: true,
      glass: true,
    );
    expect(innerStrips(tester, GlassCard), isEmpty);
    expectNoPaintedHighlight(tester, GlassCard);
    // No blur at all under reduced motion — the flat opaque panel.
    expect(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    final decoration = panelDecoration(tester, GlassCard);
    expect(
      decoration.color,
      ThemeData(brightness: Brightness.dark).colorScheme.surfaceContainer,
    );
    expect(panelBorder(tester, GlassCard), isNull);
  });

  testWidgets('beta108: selected chip is a solid gold capsule, never a stroke',
      (tester) async {
    await pumpChip(tester, brightness: Brightness.dark, selected: true);
    expectNoPaintedHighlight(tester, GlassChip);
    // No blur by default, and the selection is the SOLID gold fill
    // over the flat tonal surface — not the old 22% accent tint,
    // which read brown over dark charcoal (beta108 item 2).
    expect(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(
      panelDecoration(tester, GlassChip).color,
      ThemeData(brightness: Brightness.dark).colorScheme.surfaceContainer,
    );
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
    // And no border on the flat chip — the solid fill is the selection.
    expect(panelBorder(tester, GlassChip), isNull);
  });

  testWidgets('beta107: unselected chip is a plain flat capsule',
      (tester) async {
    await pumpChip(tester, brightness: Brightness.dark, selected: false);
    expectNoPaintedHighlight(tester, GlassChip);
    expect(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(panelBorder(tester, GlassChip), isNull);
  });

  testWidgets('beta119: glass:true selected chip is the frosted accent',
      (tester) async {
    await pumpChip(
      tester,
      brightness: Brightness.dark,
      selected: true,
      glass: true,
    );
    expectNoPaintedHighlight(tester, GlassChip);
    final fills = tester.widgetList<ColoredBox>(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(fills, hasLength(1));
    // Beta119 supersedes beta108's "solid gold with the glass on or
    // off": with the toggle on, the selected chip is the frosted
    // accent — the solid accent at 0.70 — with the pill blur, so the
    // blurred content behind shows through the tint. The toggle-off
    // state keeps the opaque solid (see beta119_test); these pumps
    // have no SettingsProvider, so the no-provider fallback (glass
    // on) applies here.
    final context = tester.element(find.byType(GlassChip));
    expect(
      fills.single.color,
      LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
    );
    expect(fills.single.color.a, 0.70);
    expect(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    // And the border stays the faint neutral hairline in the
    // decoration — no stronger accent edge on the selected chip —
    // even though the fill covers it at the very edge.
    expectUniformFaintBorder(tester, GlassChip);
    expect(
      panelBorder(tester, GlassChip)!.top.color,
      Colors.white.withValues(alpha: 0.14),
    );
  });

  testWidgets('nested glass never stacks BackdropFilters', (tester) async {
    // Beta96 (performance): a glass surface inside a glass surface —
    // a dialog's card + its pill buttons, a sheet + its cards — must
    // not stack blurs. The outer blur already covers the backdrop, so
    // the inner surface renders its translucent fill only.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: GlassCard(
            glass: true,
            child: GlassPillButton(
              glass: true,
              label: 'Confirm',
              onPressed: null,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    // (No painted-highlight assertion here: the pill button's Material
    // paints its rounded shape through a CustomPaint foregroundPainter
    // — that is Material's own shape rendering, not a glass highlight.
    // The no-highlight claim is covered by the bare-card tests above.)
  });

  testWidgets('a blur:false container does not suppress an inner blur',
      (tester) async {
    // The scope is provided only by a surface that actually filters:
    // a dense-list card (blur off) containing a glass card still lets
    // the inner card blur.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: GlassCard(
            glass: true,
            blur: false,
            child: GlassCard(glass: true, child: Text('x')),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('beta104: light blur standard is 3, dark fill is light',
      (tester) async {
    // Aadil, Nov 26: remove the blur where possible, otherwise decrease
    // it much more, app-wide — and lose the dark tint. The standard
    // dropped 8 → 3, and the dark-mode fill is a near-clear white now.
    expect(LiquidGlass.lightBlurSigma, 3);
    await pumpCard(tester, brightness: Brightness.dark, glass: true);
    final decoration = panelDecoration(tester, GlassCard);
    expect(decoration.color, Colors.white.withValues(alpha: 0.16));
    expect(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
  });

  testWidgets('beta104: a blur:false pill keeps the light fill, no filter',
      (tester) async {
    // The blur:false path is for dense scrolling lists: the
    // translucent fill without a BackdropFilter, so blurring every
    // visible card does not cost frames on scroll. The light fill +
    // hairline carry the glass look alone.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: LiquidGlassPill(
            glass: true,
            blur: false,
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    final decoration = panelDecoration(tester, LiquidGlassPill);
    expect(decoration.color, Colors.white.withValues(alpha: 0.16));
    expectUniformFaintBorder(tester, LiquidGlassPill);
  });

  testWidgets('beta115: a default pill is frosted at the pill standard',
      (tester) async {
    // Beta115 reverses the beta107 flat default: every pill is glass
    // by default — the Android 17 frosted blur at pillBlurSigma when
    // the toggle is on (a bare widget test leaves the toggle on, the
    // same try/catch default-on pattern LiquidGlass uses). The
    // translucent fill + faint hairline carry the glass look; the
    // blur is the frosted strength, not the old light sigma.
    // Beta121 cut the standard 12 → 8: sigma 12 was too laggy on his
    // phone ("too laggy" with blur on, "smooth like butter" with it
    // off) — weaker, not gone.
    expect(LiquidGlass.pillBlurSigma, 8);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: LiquidGlassPill(
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    final decoration = panelDecoration(tester, LiquidGlassPill);
    expect(decoration.color, Colors.white.withValues(alpha: 0.16));
    expectUniformFaintBorder(tester, LiquidGlassPill);
  });

  testWidgets('beta104: home surfaces keep their light blur at sigma 6',
      (tester) async {
    // Aadil, Nov 26 (refined twice): the home screen keeps a light
    // blur — first "eight or seven, something like that", then "bring
    // it a little further down" — picked 6, a touch down from the 7–8
    // it was — while the rest of the app drops to the light standard
    // (3). Home surfaces opt out of the light clamp with maxSigma.
    // Beta107: the home header itself went flat with the M3 migration,
    // but the constant and the glass opt-in path keep the sigma-6
    // standard for the surfaces that still blur at it. Beta115: the
    // hero Play button moved to the pill standard (8 since beta121);
    // this test pins the explicit-maxSigma path itself, not the hero
    // button.
    expect(LiquidGlass.homeBlurSigma, 6);
    expect(LiquidGlass.lightBlurSigma, 3);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: LiquidGlassPill(
            glass: true,
            maxSigma: LiquidGlass.homeBlurSigma,
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  // Beta106 item 1, beta107: the shared solid gold is the accent's
  // own hue at the Rings of Power title gold's saturation/lightness
  // — so the brand theme lands on the title gold itself (#D89838),
  // one gold in both themes. A near-grey accent (monochrome) stays
  // grey.
  testWidgets('beta106: solidGoldOf is one vivid gold in both themes',
      (tester) async {
    // The brand theme (whose accent IS the title gold in both
    // themes, beta107), so the solid gold is the title gold itself.
    const titleGold = Color(0xFFD89838);
    Color? goldLight;
    Color? goldDark;
    Color? greyGold;
    // Each pump settles the AnimatedTheme transition first, so the
    // captured gold is the pumped theme's, not the previous one's.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: AppColor.flixtendedDefault(false)),
        home: Builder(
          builder: (context) {
            goldLight = LiquidGlass.solidGoldOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: AppColor.flixtendedDefault(true)),
        home: Builder(
          builder: (context) {
            goldDark = LiquidGlass.solidGoldOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: const ColorScheme.light(primary: Color(0xFF808080)),
        ),
        home: Builder(
          builder: (context) {
            greyGold = LiquidGlass.solidGoldOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Both themes land on the title gold itself: hue in the gold
    // band, vivid, mid-tone — and bit-close to #D89838 (the HSL
    // round-trip may shift a channel by 1).
    for (final gold in <Color>[goldLight!, goldDark!]) {
      final hsl = HSLColor.fromColor(gold);
      expect(hsl.hue, inInclusiveRange(30, 50));
      expect(hsl.saturation, greaterThan(0.5));
      expect(hsl.lightness, inInclusiveRange(0.45, 0.65));
      expect(((gold.r * 255).round() - (titleGold.r * 255).round()).abs(),
          lessThanOrEqualTo(2));
      expect(((gold.g * 255).round() - (titleGold.g * 255).round()).abs(),
          lessThanOrEqualTo(2));
      expect(((gold.b * 255).round() - (titleGold.b * 255).round()).abs(),
          lessThanOrEqualTo(2));
    }
    // And the two themes agree with each other at a glance: same
    // hue, same vividness, same tone (the accent's hue differs a
    // touch between the seed's light and dark tones, so the golds
    // are close, not bit-identical).
    final hslLight = HSLColor.fromColor(goldLight!);
    final hslDark = HSLColor.fromColor(goldDark!);
    expect((hslLight.hue - hslDark.hue).abs(), lessThan(5));
    expect((hslLight.saturation - hslDark.saturation).abs(),
        lessThan(0.05));
    expect((hslLight.lightness - hslDark.lightness).abs(), lessThan(0.05));
    // A near-grey accent stays grey: no invented colour.
    expect(greyGold, const Color(0xFF808080));
  });

  // Beta106 item 3: a solid pill is opaque with no BackdropFilter,
  // whatever the glass toggle says — the nav panel's form.
  testWidgets('beta106: a solid pill is opaque, no filter, toggle-proof',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: const Scaffold(
          body: LiquidGlassPill(
            solid: true,
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(panelDecoration(tester, LiquidGlassPill).color,
        const Color(0xFFF1F1F3));
    expectUniformFaintBorder(tester, LiquidGlassPill);
  });
}
