import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';

/// Beta113: Discover's heading pill is the New & Hot wide pill — centred
/// with equal space on both sides, and it shrinks when a filter is chosen
/// so Clear All appears on the right (item 2); the Movies/Series rail is
/// smaller still and further down (item 1 — the numbers are pinned in
/// beta110_header_pills_test.dart); the My Flix sign-out button is a
/// bright red solid button when glassmorphism is off (item 3).
void main() {
  setUp(() async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=<redacted>\n'
        'FLIXQUEST_API_URL=https://example.com\n'
        'TMDB_ACCESS_TOKEN=token\n');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  group('beta113 item 2: Discover heading pill wide and centred, shrinks for Clear All',
      () {
    Future<void> pumpDiscover(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider()),
            ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: DiscoverScreen(
              openResults: (_, __) {},
              countResults: (_) async => 1234,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    testWidgets('nothing chosen: no Clear All, pill centred on the screen',
        (tester) async {
      await pumpDiscover(tester);
      // The Clear All pill is not in the tree until a filter is
      // chosen — beta112 laid it out while hidden, which made the
      // right slot wider than the left and the heading looked
      // off-centre on-device.
      expect(find.text('clear_all'), findsNothing);
      expect(_titlePill, findsOneWidget);
      // Row 390 - gutter 16 each side, 40 dp slots + 10 dp gaps on
      // both sides: the pill is 258 dp, centred on the screen.
      expect(tester.getSize(_titlePill).width, 258.0);
      expect(tester.getCenter(_titlePill).dx, closeTo(195, 1));
    });

    testWidgets('a filter chosen: pill shrinks, Clear All appears on the right',
        (tester) async {
      await pumpDiscover(tester);
      final before = tester.getSize(_titlePill).width;
      await tester.tap(find.text('least_popular'));
      await tester.pumpAndSettle();
      expect(find.text('clear_all'), findsOneWidget);
      // The pill gives up its right-side space to Clear All.
      final after = tester.getSize(_titlePill).width;
      expect(after, lessThan(before));
      expect(tester.getCenter(_titlePill).dx, lessThan(195));
      // And clearing puts it back: wide, centred, no Clear All.
      await tester.tap(find.text('clear_all'));
      await tester.pumpAndSettle();
      expect(find.text('clear_all'), findsNothing);
      expect(tester.getSize(_titlePill).width, before);
      expect(tester.getCenter(_titlePill).dx, closeTo(195, 1));
    });
  });

  group('beta113 item 3: solid sign-out button', () {
    Future<void> pumpButton(WidgetTester tester, {required bool solid}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: GlassPillButton(
                label: 'sign_out',
                icon: PhosphorIcons.signOut(),
                destructive: true,
                solid: solid,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('solid: bright red fill, white label and icon',
        (tester) async {
      await pumpButton(tester, solid: true);
      final red = find.byWidgetPredicate(
        (widget) =>
            widget is Material &&
            widget.color == const Color(0xFFD32F2F),
      );
      expect(red, findsOneWidget);
      final label = tester.widget<Text>(find.text('sign_out'));
      expect(label.style?.color, Colors.white);
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.color, Colors.white);
    });

    testWidgets('not solid: no bright red fill, label in the error colour',
        (tester) async {
      await pumpButton(tester, solid: false);
      final red = find.byWidgetPredicate(
        (widget) =>
            widget is Material &&
            widget.color == const Color(0xFFD32F2F),
      );
      expect(red, findsNothing);
      final label = tester.widget<Text>(find.text('sign_out'));
      expect(label.style?.color, ThemeData.dark().colorScheme.error);
    });
  });
}

/// The Discover heading pill: the LiquidGlass holding the
/// "Browse with filters" title.
Finder get _titlePill => find.ancestor(
      of: find.text('browse_with_filters'),
      matching: find.byType(LiquidGlass),
    );
