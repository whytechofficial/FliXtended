import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/new_and_hot.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/screens/new_and_hot_screen.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';

/// Beta112 item 1: the New & Hot title pill is BIGGER — it stretches
/// across the row instead of hugging its text, with only 12 dp spacers
/// on both sides, so it covers the side spaces and the heading gets its
/// hierarchy. Not full-width: the gutter + spacers keep it a pill.
void main() {
  setUp(() async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=<redacted>\n'
        'FLIXQUEST_API_URL=https://example.com\n'
        'TMDB_ACCESS_TOKEN=token\n');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  group('beta112 item 1: New & Hot header pill is bigger', () {
    testWidgets('the title pill stretches across the row, not hugs',
        (tester) async {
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
            home: Scaffold(
              body: NewAndHotScreen(
                source: _EmptySource(),
                now: () => DateTime(2026, 11, 27),
                showTitleLogos: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Beta111's hug is gone: the pill stretches across the middle
      // slot now.
      final header =
          tester.widget<GlassHeaderRow>(find.byType(GlassHeaderRow));
      expect(header.hugTitle, isFalse);
      // The pill covers most of the row: gutter 16 + spacer 12 + gap
      // 10 on each side leaves ~314 dp of a 390 dp screen, centred.
      final pill = find.ancestor(
        of: find.text('new_and_hot'),
        matching: find.byType(LiquidGlass),
      );
      expect(pill, findsOneWidget);
      expect(tester.getSize(pill).width, greaterThan(250));
      expect(tester.getCenter(pill).dx, closeTo(195, 1));
    });
  });
}

/// A source with nothing in it: the header is built either way, and the
/// empty feed shows the empty message below it.
class _EmptySource implements NewAndHotSource {
  @override
  Future<List<MediaItem>> upcomingMovies() async => <MediaItem>[];

  @override
  Future<List<MediaItem>> seriesPremieres(DateTime today) async =>
      <MediaItem>[];

  @override
  Future<List<MediaItem>> trending(MediaKind kind) async => <MediaItem>[];

  @override
  Future<List<Genres>> genres(MediaKind kind) async => <Genres>[];
}
