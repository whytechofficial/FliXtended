import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/models/default_home.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/services/app_session_state_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tab that scrolls on its tab's controller, counts its resets and
/// remembers how many times it was built from scratch.
class _FakeTab extends StatefulWidget {
  const _FakeTab(this.tab, this.inits);

  final MobileTab tab;
  final Map<MobileTab, int> inits;

  @override
  State<_FakeTab> createState() => _FakeTabState();
}

class _FakeTabState extends State<_FakeTab> {
  int resets = 0;
  MobileTabController? _tabs;

  void _reset() => setState(() => resets++);

  @override
  void initState() {
    super.initState();
    widget.inits.update(widget.tab, (n) => n + 1, ifAbsent: () => 1);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs ??= MobileTabScope.of(context)..addResetListener(widget.tab, _reset);
  }

  @override
  void dispose() {
    _tabs?.removeResetListener(widget.tab, _reset);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: MobileTabScope.of(context).scrollController(widget.tab),
      itemCount: 100,
      itemBuilder: (_, index) => SizedBox(
        height: 80,
        child: Text('${widget.tab.id} $index resets $resets'),
      ),
    );
  }
}

Future<({SharedPreferences prefs, Map<MobileTab, int> inits})> _pumpShell(
  WidgetTester tester, {
  Map<String, Object> stored = const <String, Object>{},
  DefaultHome defaultHome = DefaultHome.home,
  Size size = const Size(390, 844),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(stored);
  final prefs = await SharedPreferences.getInstance();
  sharedPrefsSingleton = prefs;
  final settings = SettingsProvider()..defaultHome = defaultHome;
  final inits = <MobileTab, int>{};
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        home: MobileShell(
          preferences: prefs,
          tabBuilders: <MobileTab, WidgetBuilder>{
            for (final tab in MobileTab.values)
              tab: (_) => _FakeTab(tab, inits),
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (prefs: prefs, inits: inits);
}

/// The bar's tabs carry no visible label when unselected (beta105,
/// MidoriSU-style), so the tests find them by their icon — either the
/// regular icon or the selected variant.
Finder _navItem(MobileTab tab, {Type bar = MobileNavBar}) {
  final (IconData icon, IconData selectedIcon) = switch (tab) {
    MobileTab.home => (
        PhosphorIcons.house(),
        PhosphorIcons.house(PhosphorIconsStyle.fill),
      ),
    MobileTab.newAndHot => (
        PhosphorIcons.fire(),
        PhosphorIcons.fire(PhosphorIconsStyle.fill),
      ),
    MobileTab.discover => (
        PhosphorIcons.compass(),
        PhosphorIcons.compass(PhosphorIconsStyle.fill),
      ),
    MobileTab.search => (
        PhosphorIcons.magnifyingGlass(),
        PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.bold),
      ),
    MobileTab.mine => (
        PhosphorIcons.userCircle(),
        PhosphorIcons.userCircle(PhosphorIconsStyle.fill),
      ),
  };
  return find.descendant(
    of: find.byType(bar),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Icon &&
          (widget.icon == icon || widget.icon == selectedIcon),
    ),
  );
}

MobileTab _current(WidgetTester tester) =>
    tester.widget<MobileNavBar>(find.byType(MobileNavBar)).current;

/// Presses the system Back button, as Android does.
Future<void> _back(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  expect(handled, isTrue);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens on Home and builds other tabs only when visited',
      (tester) async {
    final shell = await _pumpShell(tester);
    expect(_current(tester), MobileTab.home);
    expect(shell.inits.keys, <MobileTab>[MobileTab.home]);

    await tester.tap(_navItem(MobileTab.search));
    await tester.pumpAndSettle();
    expect(_current(tester), MobileTab.search);
    expect(find.text('search 0 resets 0'), findsOneWidget);
    expect(find.text('home 0 resets 0'), findsNothing);

    // Back to Home: the same tab, not a new one.
    await tester.tap(_navItem(MobileTab.home));
    await tester.pumpAndSettle();
    expect(shell.inits, <MobileTab, int>{
      MobileTab.home: 1,
      MobileTab.search: 1,
    });
  });

  testWidgets('remembers the tab for the next launch', (tester) async {
    final shell = await _pumpShell(tester);
    await tester.tap(_navItem(MobileTab.mine));
    await tester.pumpAndSettle();
    expect(
      shell.prefs.getString(AppSessionStateStore.handheldDestinationKey),
      'mine',
    );
  });

  testWidgets('restores each tab', (tester) async {
    for (final tab in MobileTab.values) {
      await _pumpShell(
        tester,
        stored: <String, Object>{
          AppSessionStateStore.handheldDestinationKey: tab.id,
        },
      );
      expect(_current(tester), tab);
      // A fresh shell each time.
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('an old stored tab opens where its content lives now',
      (tester) async {
    await _pumpShell(
      tester,
      stored: <String, Object>{
        AppSessionStateStore.handheldDestinationKey: 'downloads',
      },
    );
    expect(_current(tester), MobileTab.mine);
  });

  testWidgets('the default-home setting picks the first tab and filter',
      (tester) async {
    await _pumpShell(tester, defaultHome: DefaultHome.search);
    expect(_current(tester), MobileTab.search);
    await tester.pumpWidget(const SizedBox());

    await _pumpShell(tester, defaultHome: DefaultHome.homeSeries);
    expect(_current(tester), MobileTab.home);
    final context = tester.element(find.text('home 0 resets 0'));
    expect(
      MobileTabScope.of(context).initialHomeFilter,
      HomeFilter.series,
    );
  });

  testWidgets('Back from any other tab goes Home, and from Home leaves',
      (tester) async {
    for (final tab in <MobileTab>[
      MobileTab.newAndHot,
      MobileTab.discover,
      MobileTab.search,
      MobileTab.mine,
    ]) {
      await _pumpShell(tester);
      await tester.tap(_navItem(tab));
      await tester.pumpAndSettle();
      expect(_current(tester), tab);

      await _back(tester);
      expect(_current(tester), MobileTab.home, reason: 'Back from $tab');
      await tester.pumpWidget(const SizedBox());
    }

    await _pumpShell(tester);
    final popped = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        popped.add(call);
        return null;
      },
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      popped.map((call) => call.method),
      contains('SystemNavigator.pop'),
    );
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('pressing the current tab scrolls it up, then resets it',
      (tester) async {
    await _pumpShell(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('home 0 resets 0'), findsNothing);

    await tester.tap(_navItem(MobileTab.home));
    await tester.pumpAndSettle();
    expect(find.text('home 0 resets 0'), findsOneWidget);

    await tester.tap(_navItem(MobileTab.home));
    await tester.pumpAndSettle();
    expect(find.text('home 0 resets 1'), findsOneWidget);
  });

  // Beta105 (MidoriSU model): the selected tab is a solid
  // primary-container capsule holding icon + label, in on-primary-container;
  // unselected tabs are bare icons with no label. The old pale accent
  // capsule and the ink selected tab are gone.
  testWidgets('the selected tab is a solid primary-container capsule',
      (tester) async {
    await _pumpShell(tester);
    final theme = Theme.of(tester.element(find.byType(MobileNavBar)));
    final scheme = theme.colorScheme;
    // One solid capsule in the bar, exactly the theme's primary-container.
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  scheme.primaryContainer,
        ),
      ),
      findsOneWidget,
    );
    // The selected tab reads on the capsule: icon + label in
    // on-primary-container, never the accent. The label is the bar's
    // only Text — unselected tabs carry none.
    final label = tester.widget<Text>(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byType(Text),
      ),
    );
    expect(label.style?.color, scheme.onPrimaryContainer);
    expect(label.style?.color, isNot(scheme.primary));
    final icons = tester.widgetList<Icon>(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byType(Icon),
      ),
    );
    expect(icons, hasLength(5));
    expect(icons.first.color, scheme.onPrimaryContainer);
    for (final icon in icons.skip(1)) {
      expect(icon.color, isNot(scheme.onPrimaryContainer));
      expect(icon.color, isNot(scheme.primary));
    }
    // Only the selected tab has a label at all.
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byType(Text),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the capsule follows the selected tab', (tester) async {
    await _pumpShell(tester);
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.text('home'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.text('search'),
      ),
      findsNothing,
    );

    await tester.tap(_navItem(MobileTab.search));
    await tester.pumpAndSettle();
    expect(_current(tester), MobileTab.search);
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.text('search'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.text('home'),
      ),
      findsNothing,
    );
  });

  group('on a tablet', () {
    const tablet = Size(900, 700);

    testWidgets('a side rail replaces the bottom bar', (tester) async {
      await _pumpShell(tester, size: tablet);
      expect(find.byType(MobileNavRail), findsOneWidget);
      expect(find.byType(MobileNavBar), findsNothing);
      expect(
        tester.getSize(find.byType(MobileNavRail)).width,
        MobileNavRail.width,
      );
      // The tabs get the width the rail leaves.
      expect(
        tester.getSize(find.byType(ListView)).width,
        tablet.width - MobileNavRail.width,
      );
    });

    testWidgets('the rail switches tabs',
        (tester) async {
      final shell = await _pumpShell(tester, size: tablet);
      await tester.tap(_navItem(MobileTab.discover, bar: MobileNavRail));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MobileNavRail>(find.byType(MobileNavRail)).current,
        MobileTab.discover,
      );
      expect(shell.inits.keys, contains(MobileTab.discover));
    });

    testWidgets('turning the screen keeps every tab alive', (tester) async {
      final shell = await _pumpShell(tester);
      await tester.tap(_navItem(MobileTab.search));
      await tester.pumpAndSettle();
      expect(find.byType(MobileNavBar), findsOneWidget);

      tester.view.physicalSize = tablet;
      await tester.pumpAndSettle();
      expect(find.byType(MobileNavRail), findsOneWidget);
      expect(
        tester.widget<MobileNavRail>(find.byType(MobileNavRail)).current,
        MobileTab.search,
      );
      expect(shell.inits, <MobileTab, int>{
        MobileTab.home: 1,
        MobileTab.search: 1,
      });
    });

    // The rail moved down to 600dp for tablets in the upstream 4.3.0
    // merge, so the boundary lives at 600 now, not 700: below it the
    // bottom bar stays, at it the rail takes over.
    testWidgets('below 600 the bottom bar stays', (tester) async {
      await _pumpShell(tester, size: const Size(599, 900));
      expect(find.byType(MobileNavBar), findsOneWidget);
      expect(find.byType(MobileNavRail), findsNothing);
    });

    testWidgets('at 600 on a tablet the rail appears', (tester) async {
      await _pumpShell(tester, size: const Size(600, 900));
      expect(find.byType(MobileNavRail), findsOneWidget);
      expect(find.byType(MobileNavBar), findsNothing);
    });
  });
}
