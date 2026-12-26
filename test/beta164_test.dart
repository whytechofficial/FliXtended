import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=\n');
    SharedPreferences.setMockInitialValues({});
    Kanchipuram.clearSession();
    Kanchipuram.resetLegacyPrefsWipeForTesting();
  });

  group('Fix 3 — Home header equal 10dp visual gaps at 360dp and 412dp', () {
    List<FilterChipSpec> sampleChips() => <FilterChipSpec>[
          FilterChipSpec(
            label: 'All',
            icon: Icons.grid_view_rounded,
            selected: true,
            onTap: () {},
          ),
          FilterChipSpec(
            label: 'Movies',
            icon: Icons.movie_outlined,
            selected: false,
            onTap: () {},
          ),
          FilterChipSpec(
            label: 'Series',
            icon: Icons.tv_outlined,
            selected: false,
            onTap: () {},
          ),
          FilterChipSpec(
            label: 'Anime',
            icon: Icons.auto_awesome_outlined,
            selected: false,
            onTap: () {},
          ),
          FilterChipSpec(
            label: 'Live',
            icon: Icons.live_tv_outlined,
            selected: false,
            onTap: () {},
          ),
          FilterChipSpec(
            label: 'Surprise',
            icon: Icons.casino_outlined,
            selected: false,
            onTap: () {},
          ),
        ];

    for (final width in [360.0, 412.0]) {
      testWidgets('equal 10dp left/right/vertical gaps at ${width.toInt()}dp',
          (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ChangeNotifierProvider<AppDependencyProvider>(
            create: (_) => AppDependencyProvider(),
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topCenter,
                  child: buildHomeHeaderForTesting(
                    topInset: 0,
                    chips: sampleChips(),
                    onDownloads: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final logo = tester.getRect(find.byKey(const Key('homeHeaderLogo')));
        final pill = tester.getRect(find.byKey(const Key('homeHeaderPill')));
        final downloads =
            tester.getRect(find.byKey(const Key('homeHeaderDownloads')));
        final category =
            tester.getRect(find.byKey(const Key('homeCategoryPill')));
        final wordmarkFinder = find.text('FLIXTENDED');
        final wordmarkWidget = tester.widget<Text>(wordmarkFinder);
        final wordmarkRect = tester.getRect(wordmarkFinder);

        final leftGap = pill.left - logo.right;
        final rightGap = downloads.left - pill.right;
        final verticalGap = category.top - pill.bottom;
        final leftOuter = logo.left;
        final rightOuter = width - downloads.right;

        // ignore: avoid_print
        print(
          'B164_HOME_HEADER_${width.toInt()}dp: '
          'logo=$logo pill=$pill downloads=$downloads category=$category '
          'leftGap=$leftGap rightGap=$rightGap verticalGap=$verticalGap '
          'outerLeft=$leftOuter outerRight=$rightOuter wordmarkH=${wordmarkRect.height}',
        );

        expect(leftGap, closeTo(10.0, 0.5));
        expect(rightGap, closeTo(10.0, 0.5));
        expect(verticalGap, closeTo(10.0, 0.5));
        expect(leftOuter, closeTo(16.0, 0.5));
        expect(rightOuter, closeTo(16.0, 0.5));
        expect(pill.height, closeTo(54.0, 0.5));
        expect(logo.width, closeTo(52.0, 0.5));
        expect(logo.height, closeTo(52.0, 0.5));
        expect(downloads.width, closeTo(52.0, 0.5));
        expect(downloads.height, closeTo(52.0, 0.5));
        expect(wordmarkWidget.maxLines, 1);
        expect(wordmarkRect.height, lessThanOrEqualTo(30.0));
      });
    }
  });
}
