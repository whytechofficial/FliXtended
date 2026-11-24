import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Beta95: the line is GONE and the glare is back — as a soft
  /// reflection hugging the whole border, never a hard line. The glow
  /// is painted by [BorderGlowPainter]: a blurred stroke around the
  /// full rounded rect, centred on the border's centreline, so the top
  /// edge looks exactly like the other three sides — one uniform
  /// hairline border, the glow on it, nothing brighter or different at
  /// the top. Beta94's [TopBorderLightPainter] stroked a crisp 1 dp
  /// line along the top edge and that line is exactly what Aadil
  /// circled in red, so the hard stroke is deleted: there is no top
  /// light, no strip, no wash and no hard edge inside the card at
  /// all, and the panel's [BoxDecoration] border stays one uniform
  /// hairline (Flutter throws at paint time on a non-uniform border
  /// with a border radius, so the glow is a painter, not a brighter
  /// border side).
  Border panelBorder(WidgetTester tester) {
    final containers = tester.widgetList<Container>(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(Container),
      ),
    );
    final decorated =
        containers.where((c) => c.decoration is BoxDecoration).toList();
    expect(decorated, hasLength(1));
    return (decorated.single.decoration as BoxDecoration).border as Border;
  }

  List<Positioned> innerStrips(WidgetTester tester) => tester
      .widgetList<Positioned>(
        find.descendant(
          of: find.byType(GlassCard),
          matching: find.byType(Positioned),
        ),
      )
      .where((positioned) => positioned.height == 2)
      .toList();

  BorderGlowPainter? borderGlow(WidgetTester tester) {
    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(CustomPaint),
      ),
    );
    final glows = paints
        .map((p) => p.painter)
        .whereType<BorderGlowPainter>()
        .toList();
    if (glows.isEmpty) return null;
    expect(glows, hasLength(1));
    return glows.single;
  }

  Future<void> pumpCard(
    WidgetTester tester, {
    required Brightness brightness,
    bool gloss = true,
    bool reduceMotion = false,
  }) async {
    final card = GlassCard(
      gloss: gloss,
      child: const Text('x'),
    );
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

  testWidgets('dark mode: soft border glow, no line, no strip inside',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark);
    // No strip inside the card at all.
    expect(innerStrips(tester), isEmpty);
    // The glare is the border glow: a blurred stroke around the whole
    // rounded rect, so the top reads exactly like the other sides.
    final glow = borderGlow(tester);
    expect(glow, isNotNull);
    expect(glow!.color, Colors.white.withValues(alpha: 0.35));
    // A blur, not a crisp stroke: the stroke can never resolve into a
    // line — that is the whole difference from beta94's hard 1 dp top
    // light.
    expect(BorderGlowPainter.width, 5.0);
    expect(BorderGlowPainter.blurSigma, 2.5);
    // The decoration border itself stays one uniform hairline on all
    // four sides — nothing brighter or different at the top.
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
    expect(border.left.color, border.right.color);
    expect(border.right.color, border.bottom.color);
    expect(border.top.width, border.left.width);
    expect(border.left.width, border.bottom.width);
  });

  testWidgets('light mode: soft border glow, no line, no strip inside',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.light);
    expect(innerStrips(tester), isEmpty);
    final glow = borderGlow(tester);
    expect(glow, isNotNull);
    expect(glow!.color, Colors.white.withValues(alpha: 0.42));
    expect(BorderGlowPainter.width, 5.0);
    expect(BorderGlowPainter.blurSigma, 2.5);
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
  });

  testWidgets('gloss: false removes the border glow entirely',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark, gloss: false);
    expect(innerStrips(tester), isEmpty);
    expect(borderGlow(tester), isNull);
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
  });

  testWidgets('reduced motion drops the border glow too',
      (tester) async {
    await pumpCard(
      tester,
      brightness: Brightness.dark,
      reduceMotion: true,
    );
    expect(innerStrips(tester), isEmpty);
    expect(borderGlow(tester), isNull);
  });
}
