import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/models/occasional_theme.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/singleton/sharedpreferences_singleton.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dotenv.testLoad(
      fileInput: '''
TMDB_API_KEY=<redacted>
MIXPANEL_API_KEY=<redacted>
        FLIXQUEST_API_URL=https://example.com
      ''',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferencesSingleton.getInstance();
  });

  /// A provider with the given season forced active: a wide window, so the
  /// test does not depend on the real date (Christmas is Dec 1–27).
  AppDependencyProvider providerForSeason(String id) {
    final provider = AppDependencyProvider();
    provider.occasionalThemeCatalog = OccasionalThemeCatalog.fromJsonString('''
      {
        "schema_version": 2,
        "enabled": true,
        "effects_enabled": true,
        "themes": [
          {
            "id": "$id",
            "enabled": true,
            "starts_at": "2026-01-01T00:00:00Z",
            "ends_at": "2027-12-31T23:59:59Z",
            "effect": {"enabled": true}
          }
        ]
      }
    ''');
    return provider;
  }

  Future<void> pumpCard(
    WidgetTester tester,
    AppDependencyProvider provider, {
    bool snowCap = true,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDependencyProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            body: GlassCard(
              snowCap: snowCap,
              child: const Text('x'),
            ),
          ),
        ),
      ),
    );
  }

  /// The cap is the only CustomPaint in a bare GlassCard's subtree that
  /// is not the border light: beta94 paints the top-edge light with a
  /// CustomPaint too ([TopBorderLightPainter]), so the finder excludes
  /// it and only matches the snow drift.
  Finder capFinder() => find.descendant(
        of: find.byType(GlassCard),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter is! TopBorderLightPainter,
        ),
      );

  test('showSnowCaps is true only while snow is active', () {
    final snow = providerForSeason('christmas');
    expect(snow.activeOccasionalTheme?.id, 'christmas');
    expect(snow.shouldShowOccasionalEffects, isTrue);
    expect(snow.showSnowCaps, isTrue);

    final bats = providerForSeason('halloween');
    expect(bats.activeOccasionalTheme?.id, 'halloween');
    expect(bats.shouldShowOccasionalEffects, isTrue);
    expect(bats.showSnowCaps, isFalse);

    final suppressed = providerForSeason('christmas');
    final scope = suppressed.suppressOccasionalEffects();
    expect(suppressed.showSnowCaps, isFalse);
    suppressed.releaseOccasionalEffectsSuppression(scope);
    expect(suppressed.showSnowCaps, isTrue);

    snow.dispose();
    bats.dispose();
    suppressed.dispose();
  });

  testWidgets('a capped card draws the snow drift while snow is active',
      (tester) async {
    final provider = providerForSeason('christmas');
    await pumpCard(tester, provider);
    expect(capFinder(), findsOneWidget);
    // And the cap replaces the gloss highlight — no 2 dp sheen beside it.
    final positioned = tester.widgetList<Positioned>(
      find.descendant(
        of: find.byType(GlassCard),
        matching: find.byType(Positioned),
      ),
    );
    expect(positioned.map((p) => p.height).toList(), <double?>[6]);
    // Dispose in-body: the provider schedules a boundary Timer that the
    // test binding flags if it is still pending at the end of the test.
    provider.dispose();
  });

  testWidgets('no cap when the season is not snow', (tester) async {
    final provider = providerForSeason('halloween');
    await pumpCard(tester, provider);
    expect(capFinder(), findsNothing);
    provider.dispose();
  });

  testWidgets('no cap when the provider is missing', (tester) async {
    // A bare widget test: LiquidGlass must not crash and must not cap.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlassCard(
            snowCap: true,
            child: Text('x'),
          ),
        ),
      ),
    );
    expect(capFinder(), findsNothing);
  });
}
