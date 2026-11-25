import 'package:flixquest/widgets/animated_splash.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SplashGate', () {
    testWidgets(
      'builds without throwing when no Directionality ancestor exists',
      (tester) async {
        // Regression test for the beta98 log: the gate sits above the
        // MaterialApp (main.dart), so its Stack has no Directionality
        // ancestor, and the first frame threw
        // `Null check operator used on a null value` in
        // RenderStack._resolvedAlignment. Pumping with no Directionality
        // at all reproduces the production layout exactly.
        await tester.pumpWidget(
          const SplashGate(
            child: SizedBox(
              key: Key('gate-child'),
              width: 10,
              height: 10,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('gate-child')), findsOneWidget);
        expect(find.byType(AnimatedSplash), findsOneWidget);
      },
    );

    testWidgets('shows the child once the splash finishes', (tester) async {
      await tester.pumpWidget(
        const SplashGate(
          child: SizedBox(
            key: Key('gate-child'),
            width: 10,
            height: 10,
          ),
        ),
      );
      // Past the ~1.8s animation plus the fade-out.
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('gate-child')), findsOneWidget);
      expect(find.byType(AnimatedSplash), findsNothing);
    });
  });
}
