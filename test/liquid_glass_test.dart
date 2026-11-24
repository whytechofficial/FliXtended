import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Beta93: the gloss is a 2 dp highlight sitting ON the card's border
  /// line, never the old 18 dp white wash inside the card (which read as
  /// a glow/dark band behind header rows). The top-anchored [Positioned]
  /// in a [GlassCard]'s subtree is the gloss; it must be thin.
  List<Positioned> topEdgeGloss(WidgetTester tester) => tester
      .widgetList<Positioned>(
        find.descendant(
          of: find.byType(GlassCard),
          matching: find.byType(Positioned),
        ),
      )
      .where((positioned) => positioned.top == 0)
      .toList();

  Future<void> pumpCard(
    WidgetTester tester, {
    required Brightness brightness,
    bool gloss = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: GlassCard(
            gloss: gloss,
            child: const Text('x'),
          ),
        ),
      ),
    );
  }

  testWidgets('dark mode: gloss is a thin top-edge highlight, not an inner band',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark);
    final gloss = topEdgeGloss(tester);
    expect(gloss, hasLength(1));
    expect(gloss.first.height, 2);
  });

  testWidgets('light mode: gloss is a thin top-edge highlight, not an inner band',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.light);
    final gloss = topEdgeGloss(tester);
    expect(gloss, hasLength(1));
    expect(gloss.first.height, 2);
  });

  testWidgets('gloss: false drops the top-edge highlight entirely',
      (tester) async {
    await pumpCard(tester, brightness: Brightness.dark, gloss: false);
    expect(topEdgeGloss(tester), isEmpty);
  });
}
