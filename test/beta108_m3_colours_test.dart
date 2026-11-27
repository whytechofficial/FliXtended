import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_palette.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/preferences/setting_preferences.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/provider_choose.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    // EasyLocalization reads the saved locale, so the mock store comes
    // first.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=https://example.com');
  });
  // Beta108 item 2 (Aadil, Nov 26): one selected colour, one
  // unselected colour, everywhere — and the unselected pill is the
  // background's own colour family, a little lighter, never a
  // competing brown. The brand scheme's tonal surfaces are neutral
  // charcoal (dark) / neutral near-white (light); selected pills are
  // solid gold with dark ink on them.

  group('brand scheme surfaces are neutral', () {
    test('dark: surfaceContainer is charcoal, not brown', () {
      final scheme = AppColor.flixtendedDefault(true);
      // The page colour, and the pill surface a step lighter than it.
      expect(scheme.surface, const Color(0xFF111315));
      expect(scheme.surfaceContainer, const Color(0xFF1D2023));
      expect(scheme.surfaceContainerLow, const Color(0xFF141619));
      expect(scheme.surfaceContainerHigh, const Color(0xFF24272C));
      expect(scheme.surfaceContainerHighest, const Color(0xFF2B2F34));
      // Not warm: the blue channel is at least the red one — the old
      // seeded surfaces were warm browns (red well above blue).
      for (final color in <Color>[
        scheme.surfaceContainer,
        scheme.surfaceContainerLow,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ]) {
        expect(color.b, greaterThanOrEqualTo(color.r));
      }
      // The accent itself is untouched: the Rings of Power title gold.
      expect(scheme.primary, const Color(0xFFD89838));
      expect(scheme.onPrimary, const Color(0xFF000000));
    });

    test('light: surfaceContainer is neutral, not warm cream', () {
      final scheme = AppColor.flixtendedDefault(false);
      expect(scheme.surface, const Color(0xFFFCFCFD));
      expect(scheme.surfaceContainer, const Color(0xFFECECEF));
      expect(scheme.surfaceContainerLow, const Color(0xFFF4F4F6));
      expect(scheme.surfaceContainerHigh, const Color(0xFFE3E3E7));
      for (final color in <Color>[
        scheme.surfaceContainer,
        scheme.surfaceContainerLow,
        scheme.surfaceContainerHigh,
      ]) {
        expect(color.b, greaterThanOrEqualTo(color.r));
      }
      expect(scheme.primary, const Color(0xFFD89838));
    });
  });

  group('selected pills are solid gold with dark ink', () {
    Future<void> pumpBrand(
      WidgetTester tester,
      Widget child, {
      bool dark = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: AppColor.flixtendedDefault(dark)),
          home: Scaffold(body: Center(child: child)),
        ),
      );
      await tester.pump();
    }

    testWidgets('ChoicePill: selected is the frosted accent, label dark on it',
        (tester) async {
      await pumpBrand(
        tester,
        ChoicePill(
          spec: FilterChipSpec(label: 'All', selected: true, onTap: () {}),
        ),
      );
      final context = tester.element(find.byType(ChoicePill));
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(fills, hasLength(1));
      // Beta119: with the toggle on the selected pill is the frosted
      // accent (the solid accent at 0.70), not the opaque solid —
      // these pumps have no SettingsProvider, so the no-provider
      // fallback (glass on) applies. The label stays dark on it.
      expect(
        fills.single.color,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
      expect(fills.single.color.a, 0.70);
      expect(
        tester.widget<Text>(find.text('All')).style?.color,
        LiquidGlass.onSolidGold,
      );
    });

    testWidgets('ChoicePill: unselected is the frosted glass pill',
        (tester) async {
      // Beta115: an unselected chip is a frosted pill by default —
      // the translucent glass fill (white 0.16 in dark) over the
      // blurred backdrop, not the flat tonal surface. The flat
      // tonal surface (0xFF1D2023) is what the toggle-off state
      // renders — the scheme test above still pins that colour.
      await pumpBrand(
        tester,
        ChoicePill(
          spec: FilterChipSpec(label: 'Movies', selected: false, onTap: () {}),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );
      final context = tester.element(find.byType(ChoicePill));
      expect(
        tester.widget<Text>(find.text('Movies')).style?.color,
        AppPalette.of(context).foreground,
      );
      final panel = tester.widget<Container>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container && widget.decoration is BoxDecoration,
          ),
        ),
      );
      expect(
        (panel.decoration as BoxDecoration).color,
        Colors.white.withValues(alpha: 0.16),
      );
    });

    testWidgets('TogglePill: selected label and check go dark on the frosted fill',
        (tester) async {
      await pumpBrand(
        tester,
        TogglePill(label: 'Movies', selected: true, onTap: () {}),
      );
      final context = tester.element(find.byType(TogglePill));
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byType(GlassChip),
          matching: find.byType(ColoredBox),
        ),
      );
      // Beta119: the frosted accent with the toggle on (see the
      // ChoicePill test above); the label and check stay dark on it.
      expect(
        fills.single.color,
        LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70),
      );
      expect(
        tester.widget<Text>(find.text('Movies')).style?.color,
        LiquidGlass.onSolidGold,
      );
      expect(
        tester.widget<Icon>(find.byIcon(PhosphorIcons.check())).color,
        LiquidGlass.onSolidGold,
      );
    });
  });

  group('blur ships on by default', () {
    test('a fresh SettingsProvider starts with glass on', () {
      expect(SettingsProvider().glassmorphismEnabled, isTrue);
    });

    test('no stored value reads as on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      expect(await SettingsPreferences().getGlassmorphismEnabled(), isTrue);
    });

    test('a stored on stays on', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'glassmorphism_enabled': true,
      });
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      expect(await SettingsPreferences().getGlassmorphismEnabled(), isTrue);
    });

    test('a stored off stays off', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'glassmorphism_enabled': false,
      });
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      expect(await SettingsPreferences().getGlassmorphismEnabled(), isFalse);
    });
  });

  group('sheets have a header distinct from their options', () {
    testWidgets('SheetTitle puts a divider under the header',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SheetTitle('Theme mode')),
        ),
      );
      await tester.pump();
      final title = tester.getRect(find.text('Theme mode'));
      final divider = tester.widget<Divider>(find.byType(Divider));
      final dividerRect = tester.getRect(find.byType(Divider));
      expect(dividerRect.top, greaterThan(title.bottom));
      expect(divider.color, isNotNull);
    });
  });

  group('providers screen follows the header model', () {
    testWidgets('title pill, refresh circle, list in a card',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      final settings = SettingsProvider();
      final dependencies = AppDependencyProvider()
        ..flixquestAPIURL = 'http://127.0.0.1:1/';
      // Warm the translations first: the screen calls plural() on its
      // first build, and the global Localization singleton is only
      // loaded once the EasyLocalization delegate finishes (async),
      // so pumping the screen cold throws. A settled warm-up tree
      // loads it once; the singleton stays loaded for the real pump.
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const <Locale>[Locale('en')],
          path: 'assets/translations',
          assetLoader: const CodegenLoader(),
          startLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const <Locale>[Locale('en')],
          path: 'assets/translations',
          assetLoader: const CodegenLoader(),
          startLocale: const Locale('en'),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsProvider>.value(value: settings),
              ChangeNotifierProvider<AppDependencyProvider>.value(
                value: dependencies,
              ),
            ],
            child: Builder(
              builder: (context) => MaterialApp(
                locale: context.locale,
                supportedLocales: context.supportedLocales,
                localizationsDelegates: context.localizationDelegates,
                theme: ThemeData(colorScheme: AppColor.flixtendedDefault(true)),
                home: const ProviderChooseScreen(),
              ),
            ),
          ),
        ),
      );
      // MaterialApp's Localizations holds its child until the delegates
      // load, so one settle lets the screen mount; the providers fetch
      // itself is still in flight (SkeletonSwitcher) at that point, and
      // the header renders before it finishes.
      await tester.pumpAndSettle();
      expect(find.byType(GlassHeaderRow), findsOneWidget);
      // Two circles in the header: the back circle and the refresh
      // circle — the standing header model.
      expect(
        find.descendant(
          of: find.byType(GlassHeaderRow),
          matching: find.byType(GlassRoundButton),
        ),
        findsNWidgets(2),
      );
      expect(
        find.byIcon(PhosphorIcons.arrowsClockwise()),
        findsOneWidget,
      );
      // The fetch fails fast against the dead host; the direct
      // providers still load, and the list sits in its own card.
      expect(find.byType(PlainGroupCard), findsOneWidget);
      expect(find.byType(ListRow), findsWidgets);
    });
  });
}
