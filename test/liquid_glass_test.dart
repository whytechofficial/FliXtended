import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Beta96: the reflection is GONE — totally. Beta95's soft border
  /// glow (a blurred 5 dp stroke around the full perimeter) read
  /// on-device as a bright RING around every glass surface — Aadil:
  /// "it made everything worse". So the glow painter is deleted, and
  /// with it the LiquidGlass gloss switch that gated it: there is no
  /// painted highlight of any kind left. The glass
  /// look is 100% the Instagram/Telegram model — a translucent fill +
  /// the backdrop blur of the content behind, a faint neutral
  /// hairline, and a soft drop shadow. The border is one plain uniform
  /// hairline on all four sides: white at 0.14 in dark mode, onSurface
  /// at 0.14 in light mode (0.18 on the solid panel). Selected states
  /// are soft translucent-fill capsules, never strokes — [GlassChip]
  /// keeps its accent tint and drops the stronger accent edge.
  ///
  /// Beta104 revises the model (Aadil, Nov 26, refined twice the same
  /// morning): the beta100 shared blur read as one huge pill, and the
  /// blur cost frames on the home screen too, on his phone and a
  /// friend's — so the PLAYER gets zero blur, the HOME SCREEN keeps a
  /// light blur at sigma 6 (a touch down from the 7–8 it was), and
  /// everywhere else the blur drops much more, to the light standard
  /// (3). The dark tint is gone: the fill is a light, near-clear white
  /// in both modes. The fill + hairline + shadow carry the glass look
  /// alone where the filter went.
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

  Border panelBorder(WidgetTester tester, Type rootType) =>
      panelDecoration(tester, rootType).border as Border;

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
    final border = panelBorder(tester, rootType);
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
  }) async {
    const card = GlassCard(child: Text('x'));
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
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: GlassChip(
            selected: selected,
            child: const Text('x'),
          ),
        ),
      ),
    );
  }

  testWidgets('dark mode: blur-through glass, no ring, no line',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark);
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
      panelBorder(tester, GlassCard).top.color,
      Colors.white.withValues(alpha: 0.14),
    );
  });

  testWidgets('light mode: blur-through glass, no ring, no line',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.light);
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
      panelBorder(tester, GlassCard).top.color,
      ThemeData(brightness: Brightness.light)
          .colorScheme
          .onSurface
          .withValues(alpha: 0.14),
    );
  });

  testWidgets('reduced motion: solid panel, still no painted highlight',
      (tester) async {
    await pumpCard(
      tester,
      brightness: Brightness.dark,
      reduceMotion: true,
    );
    expect(innerStrips(tester, GlassCard), isEmpty);
    expectNoPaintedHighlight(tester, GlassCard);
    // No blur at all under reduced motion — the solid opaque panel.
    expect(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    final decoration = panelDecoration(tester, GlassCard);
    expect(decoration.color, const Color(0xFF17181A));
    expectUniformFaintBorder(tester, GlassCard);
  });

  testWidgets('selected chip: soft tint capsule, never a stroke',
      (tester) async {
    await pumpChip(tester, brightness: Brightness.dark, selected: true);
    expectNoPaintedHighlight(tester, GlassChip);
    // The selection is the accent tint fill only.
    final fills = tester.widgetList<ColoredBox>(
      find.descendant(
        of: find.byType(GlassChip),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(fills, hasLength(1));
    expect(
      fills.single.color,
      ThemeData(brightness: Brightness.dark)
          .colorScheme
          .primary
          .withValues(alpha: 0.22),
    );
    // And the border stays the faint neutral hairline — no stronger
    // accent edge on the selected chip.
    expectUniformFaintBorder(tester, GlassChip);
    expect(
      panelBorder(tester, GlassChip).top.color,
      Colors.white.withValues(alpha: 0.14),
    );
  });

  testWidgets('unselected chip: no tint, same faint hairline',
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
    expectUniformFaintBorder(tester, GlassChip);
    expect(
      panelBorder(tester, GlassChip).top.color,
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
            child: GlassPillButton(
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
            blur: false,
            child: GlassCard(child: Text('x')),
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
    await pumpCard(tester, brightness: Brightness.dark);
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

  testWidgets('beta104: home surfaces keep their light blur at sigma 6',
      (tester) async {
    // Aadil, Nov 26 (refined twice): the home screen keeps a light
    // blur — first "eight or seven, something like that", then "bring
    // it a little further down" — picked 6, a touch down from the 7–8
    // it was — while the rest of the app drops to the light standard
    // (3). Home surfaces opt out of the light clamp with maxSigma.
    expect(LiquidGlass.homeBlurSigma, 6);
    expect(LiquidGlass.lightBlurSigma, 3);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: LiquidGlassPill(
            maxSigma: LiquidGlass.homeBlurSigma,
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  // Beta106 item 1: the shared solid gold is the accent's own hue
  // lifted to the vivid mid-tone the icon golds live at — one gold
  // in both themes, never the accent's own tones (a dark bronze in
  // light, a pale beige as a container). A near-grey accent
  // (monochrome) stays grey.
  testWidgets('beta106: solidGoldOf is one vivid gold in both themes',
      (tester) async {
    const seed = Color(0xFFC5A577);
    Color? goldLight;
    Color? goldDark;
    Color? greyGold;
    // Each pump settles the AnimatedTheme transition first, so the
    // captured gold is the pumped theme's, not the previous one's.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: seed, brightness: Brightness.light),
        ),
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
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: seed, brightness: Brightness.dark),
        ),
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
    // Both themes land on the same yellow gold: hue in the gold band,
    // vivid, mid-tone — far from the light primary's bronze and the
    // container's pale beige.
    for (final gold in <Color>[goldLight!, goldDark!]) {
      final hsl = HSLColor.fromColor(gold);
      expect(hsl.hue, inInclusiveRange(30, 50));
      expect(hsl.saturation, greaterThan(0.5));
      expect(hsl.lightness, inInclusiveRange(0.45, 0.65));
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
