import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Beta94: the light sits ON the border — the top border stroke
  /// itself carries the highlight, painted by [TopBorderLightPainter]
  /// along the top edge of the same rounded rect, centred on the
  /// border's centreline. There is no strip, wash or hard edge inside
  /// the card at all: no 2 dp [Positioned] (beta93's strip, which sat
  /// inside the card's bounds and still read as a line alongside the
  /// text), and the panel's [BoxDecoration] border stays one uniform
  /// hairline (Flutter throws at paint time on a non-uniform border
  /// with a border radius, so the light is a painter, not a brighter
  /// top border side).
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

  TopBorderLightPainter? borderLight(WidgetTester tester) {
    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(CustomPaint),
      ),
    );
    final lights = paints
        .map((p) => p.painter)
        .whereType<TopBorderLightPainter>()
        .toList();
    if (lights.isEmpty) return null;
    expect(lights, hasLength(1));
    return lights.single;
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

  testWidgets('dark mode: light is painted on the border, no strip inside',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark);
    // No strip inside the card at all.
    expect(innerStrips(tester), isEmpty);
    // The light is the border painter, on the border line.
    final light = borderLight(tester);
    expect(light, isNotNull);
    expect(light!.color, Colors.white.withValues(alpha: 0.45));
    expect(light.width, 1.0);
    // The decoration border itself stays one uniform hairline.
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
    expect(border.left.color, border.right.color);
    expect(border.right.color, border.bottom.color);
  });

  testWidgets('light mode: light is painted on the border, no strip inside',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.light);
    expect(innerStrips(tester), isEmpty);
    final light = borderLight(tester);
    expect(light, isNotNull);
    expect(light!.color, Colors.white.withValues(alpha: 0.55));
    expect(light.width, 1.0);
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
  });

  testWidgets('gloss: false removes the border light entirely',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark, gloss: false);
    expect(innerStrips(tester), isEmpty);
    expect(borderLight(tester), isNull);
    final border = panelBorder(tester);
    expect(border.top.color, border.left.color);
  });

  testWidgets('reduced motion drops the border light too',
      (tester) async {
    await pumpCard(
      tester,
      brightness: Brightness.dark,
      reduceMotion: true,
    );
    expect(innerStrips(tester), isEmpty);
    expect(borderLight(tester), isNull);
  });
}
