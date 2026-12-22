import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/functions/live_playback_policy.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/bookmark_provider.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A feed source that answers nothing: the header renders over the
/// loading skeleton either way, which is all the header test needs.
class _EmptySource implements HomeFeedSource {
  @override
  Future<List<MediaItem>> list(MediaKind kind, HomeList list) async =>
      throw Exception('offline');

  @override
  Future<List<MediaItem>> discover(
    MediaKind kind, {
    required int page,
    required int year,
    required int genreId,
  }) async =>
      const <MediaItem>[];

  @override
  Future<List<MediaItem>> genre(MediaKind kind, int genreId) async =>
      const <MediaItem>[];

  @override
  Future<List<MediaItem>> service(MediaKind kind, int providerId) async =>
      const <MediaItem>[];

  @override
  Future<List<Genres>> genres(MediaKind kind) async => const <Genres>[];

  @override
  Future<List<MediaItem>> regionalMovies(String languageCode) async =>
      const <MediaItem>[];

  @override
  Future<List<MediaItem>> regionalSeries(String languageCode) async =>
      const <MediaItem>[];
}

Widget _homeApp(Widget child) => MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
        // ListenableProvider.value, not a ChangeNotifierProvider: the
        // real RecentProvider's dispose reaches the sync service, which
        // needs a Firebase app the tests don't have. The header test
        // never needs its change notifications.
        ListenableProvider<RecentProvider>.value(value: RecentProvider()),
        ListenableProvider<BookmarkProvider>.value(value: BookmarkProvider()),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: child),
      ),
    );

void main() {
  setUp(() async {
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=https://example.com');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  group('beta86: the home search bar is gone', () {
    testWidgets('the header has no search pill, only logo and chips',
        (tester) async {
      await tester.pumpWidget(
        _homeApp(
          HomeScreen(
            source: _EmptySource(),
            findTint: null,
            showTitleLogos: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The header is still there: the wordmark and the filter chips.
      expect(find.text('FLIXTENDED'), findsOneWidget);
      expect(find.text('filter_all'), findsOneWidget);
      // But the search pill went with it: no hint text, no floating
      // glass pill on Home at all. Search lives in the bottom nav.
      expect(find.text('search_hint'), findsNothing);
      expect(find.byType(LiquidGlassPill), findsNothing);
    });

    testWidgets('Search still lives in the bottom nav', (tester) async {
      // Beta105: unselected tabs carry no label text (MidoriSU-style),
      // so the tab is found by its icon.
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            bottomNavigationBar: MobileNavBar(
              current: MobileTab.home,
              onSelect: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(MobileNavBar),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                widget.icon == PhosphorIcons.magnifyingGlass(),
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(LiquidGlassPill), findsOneWidget);
    });
  });

  group('beta86: glass widgets', () {
    // Glass assertions pin to the app's brand theme (M3 off), the way the
    // app builds it: gold accent on charcoal. A bare ThemeData's primary
    // is the M3 baseline purple, and a bare MaterialApp is light — neither
    // is what the app shows, and beta89's brightness-aware glass + theme
    // accent follow the theme (item 8, item 20).
    ThemeData brandTheme(BuildContext context, String mode) =>
        Styles.themeData(
          appThemeMode: mode,
          isM3Enabled: false,
          lightDynamicColor: null,
          darkDynamicColor: null,
          context: context,
          appColor: AppColorsList().appColors(mode != 'light').first,
        );

    testWidgets('a glass card blurs, with a faint neutral hairline',
        (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (context) => MaterialApp(
            theme: brandTheme(context, 'dark'),
            home: const Scaffold(
              body: GlassCard(
                glass: true,
                child: SizedBox(width: 120, height: 48),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      final decoration = tester
          .widgetList<Container>(find.byType(Container))
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((decoration) => decoration.border is Border);
      expect(decoration.color, Colors.white.withValues(alpha: 0.16));
      // Beta96: the edge is a faint neutral hairline, not the gold
      // accent — the Instagram model: fill difference + barely-visible
      // line, never a bright or accent stroke.
      expect(
        (decoration.border! as Border).top.color,
        Colors.white.withValues(alpha: 0.14),
      );
    });

    testWidgets('a glass card in light mode is white frosted glass',
        (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (context) => MaterialApp(
            theme: brandTheme(context, 'light'),
            home: const Scaffold(
              body: GlassCard(
                glass: true,
                child: SizedBox(width: 120, height: 48),
              ),
            ),
          ),
        ),
      );
      final decoration = tester
          .widgetList<Container>(find.byType(Container))
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((decoration) => decoration.border is Border);
      expect(
        decoration.color,
        Colors.white.withValues(alpha: 0.55),
      );
    });

    testWidgets('a dense-list glass card skips the blur', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GlassCard(
              glass: true,
              blur: false,
              child: SizedBox(width: 120, height: 48),
            ),
          ),
        ),
      );
      // The same translucent fill and faint hairline, no per-frame blur cost.
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(GlassCard), findsOneWidget);
    });

    testWidgets('reduce-motion gets a solid panel, no blur', (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (context) => MaterialApp(
            theme: brandTheme(context, 'dark'),
            home: const Scaffold(
              body: MediaQuery(
                data: MediaQueryData(disableAnimations: true),
                child: GlassCard(
                  glass: true,
                  child: SizedBox(width: 120, height: 48),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      // Beta107: the reduced-motion fallback is the flat M3 tonal
      // surface, not the old opaque 0xFF17181A panel.
      final decoration = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(GlassCard),
              matching: find.byType(Container),
            ),
          )
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .single;
      expect(
        decoration.color,
        Theme.of(tester.element(find.byType(GlassCard)))
            .colorScheme
            .surfaceContainer,
      );
    });

    testWidgets('a selected chip is the frosted accent, never a stroke',
        (tester) async {
      await tester.pumpWidget(
        Builder(
          builder: (context) => MaterialApp(
            theme: brandTheme(context, 'dark'),
            home: Scaffold(
              body: GlassChip(
                selected: true,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text('All'),
                ),
              ),
            ),
          ),
        ),
      );
      final chip = tester.widget<GlassChip>(find.byType(GlassChip));
      expect(chip.selected, isTrue);
      // Beta119 supersedes beta108 item 2's opaque solid here: the
      // selection is the frosted accent — the solid accent at 0.70
      // (the PillButton hero precedent), never the old 22% tint over
      // charcoal, which read brown. The chip is frosted by default
      // (beta115), so the panel carries the faint neutral hairline
      // (beta96) — the selection is still the accent fill, never a
      // stroke; the hairline is the glass edge, not a selection
      // stroke. This pump has no SettingsProvider, so the
      // no-provider fallback (glass on) applies.
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      expect(
        fills.single.color,
        LiquidGlass.solidGoldOf(tester.element(find.byType(GlassChip)))
            .withValues(alpha: LiquidGlass.selectedFillAlpha),
      );
      // The selected chip blurs like every other pill now (beta119) —
      // the blur is the chip's own filter at the pill standard.
      expect(find.byType(BackdropFilter), findsOneWidget);
      final decorations = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(GlassChip),
              matching: find.byType(Container),
            ),
          )
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .where((decoration) => decoration.color != null)
          .toList();
      expect(decorations, hasLength(1));
      final border = decorations.single.border as Border?;
      expect(border, isNotNull);
      expect(border!.top.color, Colors.white.withValues(alpha: 0.14));
      expect(border.top.color, border.left.color);
      expect(border.left.color, border.right.color);
      expect(border.right.color, border.bottom.color);
      expect(border.top.width, 1.0);
    });

    testWidgets('a glass button keeps its label readable', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PillButton(
              label: 'Play',
              primary: true,
              glass: true,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
    });

    testWidgets('the search field is glass', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SearchPill(
              controller: controller,
              hint: 'Search',
              onChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('beta86: filter chips are glass', () {
    testWidgets('selection reads as solid gold with dark ink',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: FilterChips(
              chips: <FilterChipSpec>[
                FilterChipSpec(label: 'All', selected: true, onTap: () {}),
                FilterChipSpec(label: 'Movies', onTap: () {}),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(GlassChip), findsNWidgets(2));
      // Beta108 item 2: the selected pill is solid gold with dark ink
      // on it, and the unselected pill keeps the normal foreground —
      // the two no longer read the same. The accent stays reserved
      // for the kicker, progress and wordmark (home_screen_test
      // enforces that).
      final selectedText = tester.widget<Text>(find.text('All'));
      expect(selectedText.style?.color, LiquidGlass.onSolidGold);
      final unselectedText = tester.widget<Text>(find.text('Movies'));
      expect(unselectedText.style?.color,
          isNot(LiquidGlass.onSolidGold));
      final chips = tester.widgetList<GlassChip>(find.byType(GlassChip));
      expect(chips.first.selected, isTrue);
      expect(chips.last.selected, isFalse);
    });
  });

  group('beta86: a dead channel says it is unavailable', () {
    test('a channel that never played is temporarily unavailable', () {
      expect(
        liveTerminalMessageKey(hasPlayedFrame: false),
        'player_channel_temporarily_unavailable',
      );
    });

    test('a channel that played and dropped keeps the old message', () {
      expect(
        liveTerminalMessageKey(hasPlayedFrame: true),
        'player_no_playable_streams',
      );
    });
  });
}
