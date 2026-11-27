import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/new_and_hot.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/mobile/screens/new_and_hot_screen.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/wellness.dart';
import 'package:flixquest/models/wellness_insights.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/provider/wellness_provider.dart';
import 'package:flixquest/screens/wellness/wellness_screen.dart';
import 'package:flixquest/services/wellness_sync_service.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Beta114: Discover's heading alone floats while the Movies/Series rail
/// scrolls away (item 1); the square SegmentSwitch's selected segment
/// uses the shared solid accent in Light (item 2); New & Hot's title
/// fallback reads on its charcoal plate in Light (item 3); the Viewing
/// Insights tabs read like the bottom nav — selected shows icon +
/// label, unselected show icon only (item 4).
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=<redacted>\n'
        'FLIXQUEST_API_URL=https://example.com\n'
        'TMDB_ACCESS_TOKEN=<redacted>\n');
  });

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

  group('beta114 item 1: only the Discover heading floats, the rail scrolls away',
      () {
    testWidgets('heading stays pinned, rail leaves with the content',
        (tester) async {
      await pumpDiscover(tester);
      final railFinder = find.byWidgetPredicate(
        (widget) => widget is SegmentSwitch,
      );
      expect(railFinder, findsOneWidget);
      // At rest the rail sits where it did floating: 28 dp below the
      // heading, 240 dp wide, centred.
      expect(
        tester.getTopLeft(railFinder).dy -
            tester.getBottomRight(find.byType(GlassHeaderRow)).dy,
        28.0,
      );
      // Scroll the list down: the heading stays pinned at the top
      // (8 dp), the rail rides up with the content and off the screen.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(GlassHeaderRow)).dy, 8.0);
      if (railFinder.evaluate().isNotEmpty) {
        expect(tester.getTopLeft(railFinder).dy, lessThan(0));
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('beta114 item 2: square SegmentSwitch selected fill is the solid accent',
      () {
    testWidgets('light dynamic scheme: selected is the frosted accent, not the dark primary',
        (tester) async {
      // A light M3 scheme from a teal seed: its primary is the dark
      // "40" tone — the exact case Aadil saw (dark teal Series segment
      // next to a bright teal Most popular pill). Beta119: the
      // selected segment is the frosted accent (the vivid accent at
      // 0.70) — never the dark primary, and no longer the opaque
      // solid either. This pump has no SettingsProvider, so the
      // no-provider fallback (glass on) applies.
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00838F),
        brightness: Brightness.light,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme),
          home: Scaffold(
            body: Center(
              child: SegmentSwitch<String>(
                segments: const <Segment<String>>[
                  Segment('a', 'A'),
                  Segment('b', 'B'),
                ],
                selected: 'a',
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fills = tester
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
      expect(fills, hasLength(1));
      final expected = LiquidGlass.solidGoldOf(
        tester.element(find.byType(SegmentSwitch<String>)),
      ).withValues(alpha: LiquidGlass.selectedFillAlpha);
      expect(fills.single, expected);
      // The old fill was the raw primary — the dark tone itself.
      expect(fills.single, isNot(scheme.primary));
      expect(tester.takeException(), isNull);
    });
  });

  group('beta114 item 3: New & Hot title fallback reads on its plate in Light',
      () {
    Future<void> pumpHot(
      WidgetTester tester, {
      required String mode,
      required bool showTitleLogos,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final source = _HotSource();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider()),
            ChangeNotifierProvider(
              create: (_) => AppDependencyProvider(),
            ),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                GlobalMaterialLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
              ],
              theme: Styles.themeData(
                appThemeMode: mode,
                isM3Enabled: true,
                lightDynamicColor: null,
                darkDynamicColor: null,
                context: context,
                appColor: AppColorsList().appColors(mode != 'light').first,
              ),
              home: Scaffold(
                body: NewAndHotScreen(
                  source: source,
                  now: () => DateTime(2026, 9, 27),
                  showTitleLogos: showTitleLogos,
                  adBuilder: (_) => const Text('AD_SLOT'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('light, logos on: title without a logo is light on the plate',
        (tester) async {
      await pumpHot(tester, mode: 'light', showTitleLogos: true);
      // No TitleLogoScope in the tree, so every title shows its
      // name-as-text fallback — on the charcoal plate in Light.
      final title = tester.widget<Text>(find.text('Movie 1'));
      expect(title.style?.color, const Color(0xFFF7F7F7));
      expect(tester.takeException(), isNull);
    });

    testWidgets('light, logos off: title is dark on the light page',
        (tester) async {
      await pumpHot(tester, mode: 'light', showTitleLogos: false);
      final title = tester.widget<Text>(find.text('Movie 1'));
      expect(title.style?.color, const Color(0xff141516));
      expect(tester.takeException(), isNull);
    });

    testWidgets('dark, logos on: title is light on the dark page, no plate',
        (tester) async {
      await pumpHot(tester, mode: 'dark', showTitleLogos: true);
      final title = tester.widget<Text>(find.text('Movie 1'));
      expect(title.style?.color, const Color(0xfff7f7f7));
      expect(tester.takeException(), isNull);
    });
  });

  group('beta114 item 4: Viewing Insights tabs read like the bottom nav',
      () {
    Future<void> pumpWellness(WidgetTester tester) async {
      // Tall enough that the tab row (below the snapshot, stat grid
      // and recap shelf) is built without scrolling.
      tester.view.physicalSize = const Size(390, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final provider = _ReportProvider(_wellnessSample().sessions);
      addTearDown(provider.dispose);
      await tester.pumpWidget(_wellnessApp(
        ChangeNotifierProvider<WellnessProvider>.value(
            value: provider, child: const WellnessScreen()),
        scroll: false,
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('only the selected tab shows its label', (tester) async {
      await pumpWellness(tester);
      // Time is selected: its label shows. The rest are bare icons.
      expect(find.text('Time'), findsOneWidget);
      expect(find.text('Titles'), findsNothing);
      expect(find.text('Taste'), findsNothing);
      expect(find.text('Patterns'), findsNothing);
      expect(find.text('Playback'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a tab shows its label, hides the old one',
        (tester) async {
      await pumpWellness(tester);
      await tester.tap(find.bySemanticsLabel('Titles'));
      await tester.pumpAndSettle();
      expect(find.text('Titles'), findsOneWidget);
      expect(find.text('Time'), findsNothing);
      // The selected capsule is the frosted accent (beta114 item 2's
      // colour fix, on the new tab row; beta119's translucency) —
      // scoped to the Titles tab, since the Week/Month range picker
      // above has a solid segment of its own.
      final capsule = tester.widgetList<AnimatedContainer>(
        find.descendant(
          of: find.bySemanticsLabel('Titles'),
          matching: find.byType(AnimatedContainer),
        ),
      ).where((container) =>
          (container.decoration as BoxDecoration?)?.color ==
          LiquidGlass.solidGoldOf(
            tester.element(find.bySemanticsLabel('Titles')),
          ).withValues(alpha: LiquidGlass.selectedFillAlpha));
      expect(capsule, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  });
}

MediaItem _hotMovie(int id, String date) => MediaItem.fromMovie(Movie(
      id: id,
      title: 'Movie $id',
      releaseDate: date,
      backdropPath: '/backdrop.jpg',
      overview: 'A story about movie $id.',
    ));

class _HotSource implements NewAndHotSource {
  @override
  Future<List<MediaItem>> upcomingMovies() async =>
      <MediaItem>[_hotMovie(1, '2026-09-27')];

  @override
  Future<List<MediaItem>> seriesPremieres(DateTime today) async =>
      <MediaItem>[];

  @override
  Future<List<MediaItem>> trending(MediaKind kind) async => <MediaItem>[];

  @override
  Future<List<Genres>> genres(MediaKind kind) async => <Genres>[];
}

Widget _wellnessApp(Widget child, {bool scroll = true}) {
  return EasyLocalization(
    supportedLocales: const [
      Locale('en'),
      Locale('ar'),
      Locale('es'),
      Locale('hi')
    ],
    path: 'assets/translations',
    assetLoader: const CodegenLoader(),
    startLocale: const Locale('en'),
    saveLocale: false,
    child: Builder(builder: (context) {
      return MaterialApp(
        locale: context.locale,
        supportedLocales: context.supportedLocales,
        localizationsDelegates: context.localizationDelegates,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.deepOrange, brightness: Brightness.light),
          scaffoldBackgroundColor: const Color(0xFFFCFCFD),
        ),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1)),
            child: scroll
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: child,
                  )
                : child,
          ),
        ),
      );
    }),
  );
}

WellnessInsights _wellnessSample() {
  final start = DateTime.utc(2026, 9, 21, 20);
  final end = start.add(const Duration(hours: 1));
  return WellnessInsights.fromSessions([
    WellnessViewingSession(
      id: 'one',
      ownerId: 'guest',
      deviceId: 'first',
      mediaType: WellnessMediaType.movie,
      source: WellnessPlaybackSource.streaming,
      contentId: 'one',
      title: 'The Grand Budapest Hotel',
      startedAtUtc: start,
      endedAtUtc: end,
      timezoneOffsetMinutes: 0,
      watchedMs: 3600000,
      durationMs: 3600000,
      progressEndMs: 3600000,
      completed: true,
      segments: [WellnessPlaybackSegment(startedAtUtc: start, endedAtUtc: end)],
      genres: const ['Comedy', 'Drama'],
      languages: const ['English'],
      countries: const ['Germany', 'United States'],
      releaseYear: 2014,
      networkBytes: 1073741824,
      updatedAtUtc: end,
    ),
  ],
      period:
          WellnessPeriod.forRange(WellnessRange.month, DateTime(2026, 9, 30)));
}

class _ReportProvider extends ChangeNotifier implements WellnessProvider {
  _ReportProvider(this.sessions);

  @override
  final List<WellnessViewingSession> sessions;
  @override
  WellnessRange range = WellnessRange.month;
  @override
  bool get loading => false;
  @override
  bool get canSync => false;
  @override
  bool get shouldOfferGuestMerge => false;
  @override
  final WellnessSyncService syncService = _ReportSync();
  @override
  WellnessInsights get insights => WellnessInsights.fromSessions(sessions,
      period: WellnessPeriod.forRange(range, DateTime(2026, 9, 30)));
  @override
  WellnessInsights get previousInsights => WellnessInsights.empty();
  @override
  ViewingStreak get streak => ViewingStreak.fromSessions(sessions);
  @override
  Future<void> reload() async {}
  @override
  Future<bool> syncNow() async => false;
  @override
  void setRange(WellnessRange value) {
    range = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReportSync implements WellnessSyncService {
  @override
  final status = ValueNotifier(WellnessSyncStatus.idle);
  @override
  final lastSynced = ValueNotifier<DateTime?>(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
