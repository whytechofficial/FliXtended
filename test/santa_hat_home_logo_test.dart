import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/models/occasional_theme.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/singleton/sharedpreferences_singleton.dart';
import 'package:flixquest/widgets/santa_hat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// A provider with the given season forced active: a wide window, so
  /// the test does not depend on the real date (Christmas is Dec 1–27).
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

  /// The test bundle has no real santa_hat.png; serve the 1x1
  /// transparent image for it so Image.asset loads instead of failing.
  Future<void> pumpOverlay(
    WidgetTester tester,
    AppDependencyProvider? provider,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDependencyProvider>.value(
        value: provider ?? AppDependencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: DefaultAssetBundle(
              bundle: _TestAssetBundle(),
              child: const Center(
                child: SantaHatOverlay(
                  child: SizedBox.square(
                    dimension: 40,
                    child: ColoredBox(color: Colors.amber),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder hatFinder() => find.byType(Image);

  testWidgets('hat shows on the logo while Christmas is active',
      (tester) async {
    final provider = providerForSeason('christmas');
    expect(provider.showSnowCaps, isTrue);
    await pumpOverlay(tester, provider);
    expect(hatFinder(), findsOneWidget);
    final image = tester.widget<Image>(hatFinder());
    expect(image.image, isA<AssetImage>());
    expect((image.image as AssetImage).assetName, SantaHatOverlay.asset);
    // The pose: the trim sits on the logo's top bar, the dome rises
    // above the circle, the pompom flops down-left inside its rim.
    final positioned = tester.widget<Positioned>(
      find.ancestor(
        of: hatFinder(),
        matching: find.byType(Positioned),
      ),
    );
    expect(positioned.left, SantaHatOverlay.hatLeft);
    expect(positioned.top, SantaHatOverlay.hatTop);
    expect(positioned.width, SantaHatOverlay.hatWidth);
    provider.dispose();
  });

  testWidgets('no hat when the season is not snow', (tester) async {
    final provider = providerForSeason('halloween');
    expect(provider.showSnowCaps, isFalse);
    await pumpOverlay(tester, provider);
    expect(hatFinder(), findsNothing);
    provider.dispose();
  });

  testWidgets('no hat when the provider is missing', (tester) async {
    // A bare widget test: the overlay must not crash and must not hat.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DefaultAssetBundle(
            bundle: _TestAssetBundle(),
            child: const Center(
              child: SantaHatOverlay(
                child: SizedBox.square(
                  dimension: 40,
                  child: ColoredBox(color: Colors.amber),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(hatFinder(), findsNothing);
  });
}

class _TestAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key == SantaHatOverlay.asset) {
      return ByteData.view(Uint8List.fromList(_transparentPng).buffer);
    }
    // Everything else (notably the asset manifest the image resolver
    // consults first) goes to the real bundle — answering ByteData(0)
    // for it corrupts the manifest parse.
    return rootBundle.load(key);
  }
}

/// A 1x1 transparent PNG (the same bytes as flutter_test's
/// kTransparentImage, inlined so the test does not depend on it).
const _transparentPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];
