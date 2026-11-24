import 'package:flixquest/screens/common/player/player_sheet_ui.dart';
import 'package:flixquest/screens/common/player/player_watch_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

void main() {
  group('useTabletLandscapeWatchLayout', () {
    Future<bool> probe(
      WidgetTester tester,
      Size size, {
      bool useTvControls = false,
      bool isFullScreen = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var decision = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              decision = useTabletLandscapeWatchLayout(
                context,
                useTvControls: useTvControls,
                isFullScreen: isFullScreen,
              );
              return const SizedBox();
            },
          ),
        ),
      );
      return decision;
    }

    testWidgets('tablet landscape uses the two-pane layout', (tester) async {
      expect(await probe(tester, const Size(1280, 800)), isTrue);
      expect(await probe(tester, const Size(1024, 768)), isTrue);
    });

    testWidgets('phone landscape still goes full screen', (tester) async {
      expect(await probe(tester, const Size(844, 390)), isFalse);
    });

    testWidgets('tablet portrait stays inline', (tester) async {
      expect(await probe(tester, const Size(768, 1024)), isFalse);
    });

    testWidgets('phone portrait stays inline', (tester) async {
      expect(await probe(tester, const Size(390, 844)), isFalse);
    });

    testWidgets('TV and manual full screen stay out of the layout',
        (tester) async {
      expect(
        await probe(tester, const Size(1280, 800), useTvControls: true),
        isFalse,
      );
      expect(
        await probe(tester, const Size(1280, 800), isFullScreen: true),
        isFalse,
      );
    });
  });

  group('PlayerWatchLandscapeLayout', () {
    Future<void> pump(
      WidgetTester tester,
      Size size, {
      ScrollController? controller,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerTheme(
            child: PlayerWatchLandscapeLayout(
              controller: controller,
              video: const ColoredBox(
                key: Key('stub-video'),
                color: Colors.black,
              ),
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: WatchHeader(
                    title: 'Test Movie',
                    meta: '2024 · Action',
                    actions: <WatchAction>[
                      WatchAction(
                        icon: PhosphorIcons.play(),
                        label: 'Play',
                        onTap: null,
                      ),
                    ],
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 16, left: 16),
                    child: Text('Episodes', style: TextStyle(fontSize: 18)),
                  ),
                ),
                WatchPosterGrid(
                  itemCount: 12,
                  itemBuilder: (context, index) => Container(
                    color: Colors.grey,
                    alignment: Alignment.center,
                    child: Text('Poster $index'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final size in <Size>[
      const Size(1280, 800),
      const Size(1024, 768),
    ]) {
      testWidgets(
          '$size: 16:9 video beside the page, content visible, 3 columns',
          (tester) async {
        await pump(tester, size);
        expect(tester.takeException(), isNull);

        // The video is 16:9 and takes a little over half the width.
        final videoSize = tester.getSize(find.byKey(const Key('stub-video')));
        expect(videoSize.width / videoSize.height, closeTo(16 / 9, 0.01));
        expect(videoSize.width, closeTo(size.width * .58, 1.0));
        // The video sits on the left; the page starts beside it.
        expect(tester.getTopLeft(find.byKey(const Key('stub-video'))).dx, 0.0);

        // Episodes / More like this are visible without scrolling.
        expect(find.text('Test Movie'), findsOneWidget);
        expect(find.text('Episodes'), findsOneWidget);
        expect(find.text('Poster 0'), findsOneWidget);

        // The narrowed pane picks 3 poster columns, not 5.
        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, 3);
      });
    }

    testWidgets('the pane scrolls on its own; the video stays put',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pump(tester, const Size(1280, 800), controller: controller);
      expect(tester.takeException(), isNull);
      final before = tester.getTopLeft(find.byKey(const Key('stub-video')));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(200));
      expect(tester.getTopLeft(find.byKey(const Key('stub-video'))), before);
      // The page moved under the stationary video.
      expect(tester.getTopLeft(find.text('Poster 0')).dy, lessThan(0));
    });
  });
}
