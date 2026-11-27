import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/about.dart';
import 'package:flixquest/screens/common/player_settings.dart';
import 'package:flixquest/widgets/liquid_glass.dart';

/// Beta110: the transparent-header round (items 2-5), the login wordmark
/// (item 1), the player gesture pill (item 6, fork-side — see the fork's
/// better_player_glass_blur_test.dart), the Continue sheet card (item 7)
/// and the popup pill treatment (item 8).
///
/// What these tests pin down:
/// - a non-primary glass PillButton no longer renders in the sheet's own
///   fill with no border (item 8: the title sheet's Watchlist/Details
///   were invisible because LiquidGlass's flat fill IS surfaceContainer,
///   the sheet skin's fill);
/// - the shared SheetOptionRow is a pill with a border (item 8);
/// - showAppSheet's floating-card options actually reach the sheet
///   (item 7);
/// - Discover's heading is back in its pill, big, and the rail is the
///   rectangle selection button again — smaller, down from the heading
///   and close to the Sort By pills (beta112 item 2, which revises
///   beta111 item 3's Home filter pills on-device: the rectangle is
///   back, smaller); the spacer matches the new floating block;
/// - Player Settings and About float their headers over the scrolling
///   list with the right clearance (item 5).
void main() {
  setUp(() async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=<redacted>\n'
        'FLIXQUEST_API_URL=https://example.com\n'
        'TMDB_ACCESS_TOKEN=token\n');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  /// A dark scheme where the container roles are all distinct, so a fill
  /// of surfaceContainerHigh can't be confused with surfaceContainer.
  ColorScheme scheme() => const ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xFFD89838),
        onPrimary: Colors.black,
        secondary: Color(0xFFD89838),
        onSecondary: Colors.black,
        error: Colors.red,
        onError: Colors.white,
        surface: Color(0xFF141516),
        onSurface: Color(0xFFE6E6E6),
        surfaceContainerLowest: Color(0xFF0E0F10),
        surfaceContainerLow: Color(0xFF17181A),
        surfaceContainer: Color(0xFF1E1F22),
        surfaceContainerHigh: Color(0xFF26272B),
        surfaceContainerHighest: Color(0xFF2E2F33),
      );

  group('beta110 item 8: popup controls get pills', () {
    testWidgets('non-primary glass PillButton: unselected fill + hairline',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: PillButton(
              glass: true,
              label: 'Watchlist',
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      // The unselected background one step up the container ladder, so
      // the button reads on the page AND on a sheet's surfaceContainer
      // skin — and a hairline marking the edge.
      expect(glass.tint, scheme().surfaceContainerHigh);
      expect(glass.borderColor, isNotNull);
      // Glass itself is off for it: an opaque tint has no blur to show.
      expect(glass.glass, isFalse);
    });

    testWidgets('primary glass PillButton keeps its own treatment',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: PillButton(
              primary: true,
              glass: true,
              label: 'Play',
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass.tint, isNot(scheme().surfaceContainerHigh));
      expect(glass.borderColor, isNotNull);
    });

    testWidgets('glass PillButton over artwork is unchanged', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: PillButton(
              glass: true,
              onArtwork: true,
              label: 'Watchlist',
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass.tint, isNull);
      expect(glass.glass, isTrue);
    });

    testWidgets('SheetOptionRow: pill fill + border + label', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: SheetOptionRow(
              icon: Icons.info,
              label: 'Details',
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);
      final decoration = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(SheetOptionRow),
              matching: find.byType(Container),
            ),
          )
          .first
          .decoration as BoxDecoration;
      expect(decoration.color, scheme().surfaceContainerHigh);
      expect(decoration.border, isNotNull);
      expect(decoration.borderRadius, BorderRadius.circular(999));
    });
  });

  group('beta110 item 7: Continue sheet floats as a card', () {
    testWidgets('showAppSheet margin + border reach the sheet',
        (tester) async {
      const margin = EdgeInsets.only(top: 16, left: 12, right: 12);
      const border = Color(0x47D89838);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAppSheet<void>(
                  context,
                  margin: margin,
                  showDragHandle: false,
                  borderColor: border,
                  builder: (_) => const Text('sheet body'),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('sheet body'), findsOneWidget);
      final sheet =
          tester.widget<LiquidGlassSheet>(find.byType(LiquidGlassSheet));
      expect(sheet.borderColor, border);
      final padding = tester
          .widgetList<Padding>(
            find.ancestor(
              of: find.byType(LiquidGlassSheet),
              matching: find.byType(Padding),
            ),
          )
          .first;
      expect(padding.padding, margin);
    });
  });

  group('beta111 item 3 + beta112 item 2 + beta113 item 1: Discover heading in a pill, smaller rectangle rail', () {
    Future<void> pumpDiscover(WidgetTester tester) async {
      // A phone surface.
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
            theme: ThemeData(colorScheme: scheme()),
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

    testWidgets('heading is a big title pill again, rail is a smaller rectangle',
        (tester) async {
      await pumpDiscover(tester);
      // The heading is back in the 56 dp / 20 sp pill (beta109's
      // size), not bare text.
      final header =
          tester.widget<GlassHeaderRow>(find.byType(GlassHeaderRow));
      expect(header.titleHeight, 56);
      expect(header.titleFontSize, 20);
      expect(find.text('browse_with_filters'), findsOneWidget);
      final title = tester.widget<Text>(find.text('browse_with_filters'));
      expect(title.style?.fontSize, 20);
      // Beta113 item 1: the rail is the rectangle selection button
      // again — the previous model, SegmentSwitch — but SMALLER
      // still (240 dp at most, centred, was 280). Beta111's Home
      // filter pills are gone. The rail stays 48 dp tall: the
      // tap-target floor.
      final railFinder = find.byWidgetPredicate(
        (widget) => widget is SegmentSwitch,
      );
      expect(railFinder, findsOneWidget);
      final rail = tester.widget<SegmentSwitch<MediaKind>>(railFinder);
      expect(rail.railHeight, 48);
      expect(rail.selected, MediaKind.movie);
      expect(
        tester
            .widgetList<ChoicePill>(find.byType(ChoicePill))
            .where((pill) =>
                pill.spec.label == 'movies' || pill.spec.label == 'series'),
        isEmpty,
      );
    });

    testWidgets('spacer matches the floating block', (tester) async {
      await pumpDiscover(tester);
      final slivers = tester.widgetList<SliverToBoxAdapter>(
        find.byType(SliverToBoxAdapter),
      );
      final spacer = slivers.first.child as SizedBox;
      // Header (8 + 56) only. Beta114 item 1: the rail left the
      // floating block and scrolls with the content, so the spacer
      // clears the heading alone (was 148 with the rail in it).
      expect(spacer.height, 64.0);
    });

    testWidgets('rail sits down from the heading, close to Sort By',
        (tester) async {
      await pumpDiscover(tester);
      final railFinder = find.byWidgetPredicate(
        (widget) => widget is SegmentSwitch,
      );
      // Heading pill bottom (8 + 56) to rail top: 28 dp, so the
      // heading stands independent above it.
      final headerBottom =
          tester.getBottomRight(find.byType(GlassHeaderRow)).dy;
      final railTop = tester.getTopLeft(railFinder).dy;
      expect(railTop - headerBottom, 28.0);
      // Rail bottom to the Sort By kicker: 8 + 12 = 20 dp.
      final railBottom = tester.getBottomRight(railFinder).dy;
      final sortTop = tester.getTopLeft(find.text('SORT_BY')).dy;
      expect(sortTop - railBottom, 20.0);
      // The rail is smaller and centred: 240 dp on a 390 dp screen.
      expect(tester.getSize(railFinder).width, 240.0);
      expect(tester.getCenter(railFinder).dx, closeTo(195, 1));
    });
  });

  group('beta110 item 5: floating headers on settings screens', () {
    Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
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
            theme: ThemeData(colorScheme: scheme()),
            home: screen,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Player Settings: pill header + 64 dp clearance',
        (tester) async {
      await pumpScreen(tester, const PlayerSettings());
      expect(find.byType(GlassHeaderRow), findsOneWidget);
      expect(find.text('player_settings'), findsOneWidget);
      final list = tester.widget<ListView>(find.byType(ListView).first);
      final padding = list.padding as EdgeInsets;
      expect(padding.top, 64.0);
    });

    testWidgets('About: pill header + 72 dp clearance', (tester) async {
      await pumpScreen(tester, const AboutPage());
      expect(find.byType(GlassHeaderRow), findsOneWidget);
      expect(find.text('about'), findsOneWidget);
      final list = tester.widget<ListView>(find.byType(ListView).first);
      final padding = list.padding as EdgeInsets;
      expect(padding.top, 72.0);
    });
  });
}
