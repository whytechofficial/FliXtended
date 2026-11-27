import 'dart:ui';

import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/models/default_home.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/services/app_session_state_store.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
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
  bool disableAnimations = false,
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
  final shell = MobileShell(
    preferences: prefs,
    tabBuilders: <MobileTab, WidgetBuilder>{
      for (final tab in MobileTab.values) tab: (_) => _FakeTab(tab, inits),
    },
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        home: disableAnimations
            ? Builder(
                builder: (context) => MediaQuery(
                  data:
                      MediaQuery.of(context).copyWith(disableAnimations: true),
                  child: shell,
                ),
              )
            : shell,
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

/// Pumps a tab switch the way a real 60 Hz screen renders it: the tap
/// lands on a bare pump, then 16 ms frames through the ~250 ms slide,
/// then settle. pumpAndSettle alone jumps 100 ms at a time and can step
/// clean over an intermediate tab — PageView builds a page only while
/// the viewport overlaps it (cacheExtent 0), so a skipped frame means a
/// skipped build, even though the slide passed through the tab.
Future<void> _pumpTabSwitch(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens on Home and builds other tabs only when visited',
      (tester) async {
    final shell = await _pumpShell(tester);
    expect(_current(tester), MobileTab.home);
    expect(shell.inits.keys, <MobileTab>[MobileTab.home]);

    await tester.tap(_navItem(MobileTab.search));
    await _pumpTabSwitch(tester);
    expect(_current(tester), MobileTab.search);
    expect(find.text('search 0 resets 0'), findsOneWidget);
    expect(find.text('home 0 resets 0'), findsNothing);

    // Back to Home: the same tab, not a new one.
    await tester.tap(_navItem(MobileTab.home));
    await _pumpTabSwitch(tester);
    // Beta109: the slide passes through New & Hot and Discover on the
    // way to Search, so they are built (shown briefly) and kept alive —
    // a tab still builds only when first shown, and exactly once.
    expect(shell.inits, <MobileTab, int>{
      MobileTab.home: 1,
      MobileTab.newAndHot: 1,
      MobileTab.discover: 1,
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

  // Beta106 (gold, MidoriSU model): the selected tab is a frosted
  // accent capsule holding icon + label, in black on the accent;
  // unselected tabs are bare icons with no label. The accent is the
  // shared solid accent at 0.70 with the toggle on (beta119 — the
  // bar's blur shows through the capsule), opaque solid with it
  // off; never the theme's primary-container — that read as pale
  // beige in light mode, and the hero button's bronze read as brown.
  // This shell pumps a fresh SettingsProvider, so the toggle is on.
  testWidgets('the selected tab is a frosted accent capsule',
      (tester) async {
    await _pumpShell(tester);
    final context = tester.element(find.byType(MobileNavBar));
    final gold = LiquidGlass.solidGoldOf(context)
        .withValues(alpha: LiquidGlass.selectedFillAlpha);
    // One frosted capsule in the bar, exactly the shared solid
    // accent at 0.70.
    expect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == gold,
        ),
      ),
      findsOneWidget,
    );
    // The selected tab reads on the capsule: icon + label in black on
    // the gold, never the accent and never on-primary-container. The
    // label is the bar's only Text — unselected tabs carry none.
    final label = tester.widget<Text>(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byType(Text),
      ),
    );
    expect(label.style?.color, LiquidGlass.onSolidGold);
    final icons = tester.widgetList<Icon>(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byType(Icon),
      ),
    );
    expect(icons, hasLength(5));
    expect(icons.first.color, LiquidGlass.onSolidGold);
    for (final icon in icons.skip(1)) {
      expect(icon.color, isNot(LiquidGlass.onSolidGold));
      expect(icon.color, isNot(Theme.of(context).colorScheme.primary));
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

  /// The frosted accent capsule, wherever it is in the bar. Matches
  /// on the accent's RGB, not its alpha: with the toggle on the
  /// capsule is the frosted accent at 0.70 (beta119), with the toggle
  /// off — or reduced motion — it is the opaque solid.
  Rect capsuleRect(WidgetTester tester) {
    final context = tester.element(find.byType(MobileNavBar));
    final gold = LiquidGlass.solidGoldOf(context);
    return tester.getRect(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color != null &&
              (widget.decoration as BoxDecoration)
                      .color!
                      .withValues(alpha: 1.0) ==
                  gold,
        ),
      ),
    );
  }

  // Beta106 item 2, beta107 item 2: the capsule is inset from the
  // bar's ends by 10dp. Centred on its slot it used to start before
  // the bar's left edge (Home) and end past its right edge (My Flix),
  // and the pill clipped it — exactly what the circled screenshots
  // showed. Beta106's clamp kept it inside but flush against the
  // edge, which still read as cut off / half a pill. Now it always
  // keeps bar surface around it, at Home, My Flix, and New & Hot
  // (the longest label) alike.
  testWidgets('the capsule keeps a margin inside the bar on the end tabs',
      (tester) async {
    // A narrow phone: the end-slot capsules are wider than their slots.
    await _pumpShell(tester, size: const Size(320, 700));
    final bar = tester.getRect(find.byType(LiquidGlassPill));
    // Home (left end).
    var capsule = capsuleRect(tester);
    expect(capsule.left, greaterThanOrEqualTo(bar.left + 10 - 0.5));
    expect(capsule.right, lessThanOrEqualTo(bar.right - 10 + 0.5));
    // My Flix (right end) and New & Hot (the longest label).
    for (final tab in <MobileTab>[MobileTab.mine, MobileTab.newAndHot]) {
      await tester.tap(_navItem(tab));
      await tester.pumpAndSettle();
      capsule = capsuleRect(tester);
      expect(capsule.left, greaterThanOrEqualTo(bar.left + 10 - 0.5),
          reason: '$tab left');
      expect(capsule.right, lessThanOrEqualTo(bar.right - 10 + 0.5),
          reason: '$tab right');
    }
  });

  // Beta108 item 1: the bar is wide again — 16dp in from each screen
  // edge, as before beta107. Beta107's 40dp compact margins left
  // 62.6dp slots on a 393dp screen, narrower than the capsules, so
  // the capsule sat on top of the neighbouring icon. The compact bar
  // is reverted on purpose: the bar reads a touch wider, and the
  // capsule clears its neighbours instead of covering them.
  testWidgets('the bar is a wide pill with 16dp side margins', (tester) async {
    await _pumpShell(tester, size: const Size(390, 844));
    final bar = tester.getRect(find.byType(LiquidGlassPill));
    expect(bar.left, closeTo(16, 1.0));
    expect(bar.right, closeTo(390 - 16, 1.0));
  });

  // Beta108 item 1: the settled capsule never touches or covers a
  // neighbouring unselected icon — a visible little gap on both sides,
  // at every tab (Home covered the next icon, My Flix covered Search,
  // New & Hot covered Discover, Discover almost touched Search).
  // The capsule's width is capped to the free span between the
  // neighbour icons' near edges, so the gap holds even for the
  // longest label (New & Hot) and on a narrow phone, where the
  // capsule's content scales down instead of overlapping.
  testWidgets('the capsule clears the neighbouring icons at every tab',
      (tester) async {
    await _pumpShell(tester, size: const Size(393, 852));
    for (final tab in MobileTab.values) {
      if (tab != MobileTab.home) {
        await tester.tap(_navItem(tab));
        await tester.pumpAndSettle();
      }
      final capsule = capsuleRect(tester);
      for (final other in MobileTab.values) {
        if (other == tab) continue;
        final icon = tester.getRect(_navItem(other));
        final gap = icon.right <= capsule.left
            ? capsule.left - icon.right
            : icon.left - capsule.right;
        expect(gap, greaterThanOrEqualTo(6),
            reason: '$tab capsule vs $other icon');
      }
    }
  });

  // Beta108 item 1, narrow phone: the same clearance holds at 320dp,
  // where the capsule narrows and its content scales down instead of
  // spilling over the icon beside it.
  testWidgets('the capsule clears its neighbours on a narrow phone',
      (tester) async {
    await _pumpShell(tester, size: const Size(320, 700));
    for (final tab in MobileTab.values) {
      if (tab != MobileTab.home) {
        await tester.tap(_navItem(tab));
        await tester.pumpAndSettle();
      }
      final capsule = capsuleRect(tester);
      for (final other in MobileTab.values) {
        if (other == tab) continue;
        final icon = tester.getRect(_navItem(other));
        final gap = icon.right <= capsule.left
            ? capsule.left - icon.right
            : icon.left - capsule.right;
        expect(gap, greaterThanOrEqualTo(6),
            reason: '$tab capsule vs $other icon');
      }
    }
  });

  // Beta107 item 3: the icon slides left inside the capsule as the
  // label reveals beside it. MidoriSU's icon starts centred in the
  // pill (label hidden) and moves left to make room for the text;
  // ours used to sit at its final spot from the first frame (the
  // label only faded in), so the slide never read.
  testWidgets('the icon slides left as the label appears', (tester) async {
    await _pumpShell(tester);
    final startCapsule = capsuleRect(tester);
    final startIcon = tester.getCenter(
      find.byIcon(PhosphorIcons.house(PhosphorIconsStyle.fill)),
    );
    // Settled on Home: the icon sits left of the capsule's centre,
    // the label beside it.
    expect(startCapsule.center.dx - startIcon.dx, greaterThan(4));

    await tester.tap(_navItem(MobileTab.search));
    // Step through the spring and watch the selected icon (Search's
    // bold magnifier) against the capsule's centre: it starts
    // centred (label hidden) and moves left as the label reveals.
    var firstOffset = double.nan;
    var maxOffset = 0.0;
    var labelGrew = false;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final capsule = capsuleRect(tester);
      final icon = tester.getCenter(
        find.byIcon(
          PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.bold),
        ),
      );
      final offset = capsule.center.dx - icon.dx;
      if (firstOffset.isNaN) firstOffset = offset;
      if (offset > maxOffset) maxOffset = offset;
      final labelWidth = tester.getSize(find.text('search')).width;
      if (labelWidth > 1 && labelWidth < 60) labelGrew = true;
    }
    await tester.pumpAndSettle();
    // The icon starts (nearly) centred, then slides left.
    expect(firstOffset, lessThan(3));
    expect(maxOffset, greaterThan(5));
    // And the label really did grow in mid-flight, not just fade.
    expect(labelGrew, isTrue);
    // Settled on Search: the icon sits left of centre again.
    final endCapsule = capsuleRect(tester);
    final endIcon = tester.getCenter(
      find.byIcon(
        PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.bold),
      ),
    );
    expect(endCapsule.center.dx - endIcon.dx, greaterThan(4));
  });

  // Beta106 item 3: the nav panel is solid — no BackdropFilter
  // anywhere in it, and every fill in it is opaque, so the page can
  // never show through the bar.
  testWidgets('the nav bar is frosted: blur at the pill standard',
      (tester) async {
    // Beta115 reverses beta106's solid nav: the nav pill is frosted
    // again — the Android 17 dock look, blur at the pill standard
    // when the toggle is on (a fresh provider starts on). One
    // BackdropFilter in the bar (the pill's); the selected capsule
    // is the frosted accent (beta119), not the opaque solid.
    await _pumpShell(tester);
    final filters = find.descendant(
      of: find.byType(MobileNavBar),
      matching: find.byType(BackdropFilter),
    );
    expect(filters, findsOneWidget);
    expect(
      tester.widget<BackdropFilter>(filters).filter,
      ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0),
    );
    final fills = tester.widgetList<Container>(
      find.descendant(
        of: find.byType(MobileNavBar),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration is BoxDecoration,
        ),
      ),
    );
    expect(fills, isNotEmpty);
    // The frosted pill panel is translucent; the capsule is the
    // frosted accent too (beta119) — the solid accent at 0.70, so
    // the bar's blur shows through it. No opaque fill is left in
    // the bar with the toggle on.
    final context = tester.element(find.byType(MobileNavBar));
    final frosted = LiquidGlass.solidGoldOf(context)
        .withValues(alpha: LiquidGlass.selectedFillAlpha);
    expect(
      fills.any(
        (container) =>
            (container.decoration as BoxDecoration).color == frosted,
      ),
      isTrue,
      reason: 'the selected capsule is the frosted accent',
    );
    expect(
      fills.any(
        (container) =>
            (container.decoration as BoxDecoration).color?.a != null &&
            (container.decoration as BoxDecoration).color!.a < 1.0,
      ),
      isTrue,
      reason: 'the frosted pill panel is translucent',
    );
  });

  // Beta106 item 4: Material 3 Expressive motion. The pill stretches
  // mid-travel (wider than at either end) and its centre overshoots
  // the destination before settling on it — a plain slide does neither.
  testWidgets('the indicator stretches and settles with a bounce',
      (tester) async {
    await _pumpShell(tester);
    final bar = tester.getRect(find.byType(LiquidGlassPill));
    final start = capsuleRect(tester);
    await tester.tap(_navItem(MobileTab.search));
    // Step through the spring in small increments and watch the
    // capsule: the spring starts on the frame after the tap.
    var maxWidth = start.width;
    var maxCentre = start.center.dx;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final rect = capsuleRect(tester);
      if (rect.width > maxWidth) maxWidth = rect.width;
      if (rect.center.dx > maxCentre) maxCentre = rect.center.dx;
    }
    await tester.pumpAndSettle();
    final end = capsuleRect(tester);
    // Stretched: wider mid-flight than at either end.
    expect(
      maxWidth,
      greaterThan([start.width, end.width].reduce((a, b) => a > b ? a : b) + 1),
    );
    // Bounced: the centre passed the destination before settling.
    expect(maxCentre, greaterThan(end.center.dx + 0.5));
    // Settled: centred on the Search slot (the fourth of five).
    final expectedCentre = bar.left + bar.width * 0.7;
    expect(end.center.dx, closeTo(expectedCentre, 1.0));
  });

  // Beta106 item 4: reduced motion falls back to a plain slide — no
  // stretch, no overshoot, no pop.
  testWidgets('reduced motion: a plain slide, no stretch or bounce',
      (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var current = MobileTab.home;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Scaffold(
              bottomNavigationBar: StatefulBuilder(
                builder: (context, setState) => MobileNavBar(
                  current: current,
                  onSelect: (tab) => setState(() => current = tab),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final start = capsuleRect(tester);
    await tester.tap(_navItem(MobileTab.search));
    var maxWidth = start.width;
    var maxCentre = start.center.dx;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final rect = capsuleRect(tester);
      if (rect.width > maxWidth) maxWidth = rect.width;
      if (rect.center.dx > maxCentre) maxCentre = rect.center.dx;
    }
    await tester.pumpAndSettle();
    final end = capsuleRect(tester);
    // No stretch and no overshoot: the plain slide never exceeds
    // either end.
    expect(
      maxWidth,
      lessThanOrEqualTo(
          [start.width, end.width].reduce((a, b) => a > b ? a : b) + 0.5),
    );
    expect(maxCentre, lessThanOrEqualTo(end.center.dx + 0.5));
    expect(current, MobileTab.search);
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

  // Beta109 problem 2: tab switches slide through the intermediate tabs,
  // fast, in the direction of travel — like MidoriSU, not a snap or a fade.
  testWidgets('switching tabs slides through the intermediate tabs',
      (tester) async {
    final shell = await _pumpShell(tester);
    expect(find.byType(PageView), findsOneWidget);
    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<NeverScrollableScrollPhysics>(),
    );

    await tester.tap(_navItem(MobileTab.mine));
    // The tap's onTap lands on the next pump, and the slide starts then.
    await tester.pump();
    // Step through the slide the way a 60 Hz screen renders it: 16 ms
    // frames, so every intermediate tab gets a frame (and is built).
    // pumpAndSettle jumps 100 ms at a time and can step clean over a
    // tab — PageView builds a page only while the viewport overlaps it
    // (cacheExtent 0), so a skipped frame means a skipped build.
    double midPage = 0;
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (i == 3) {
        // ~64 ms in: mid-slide, between Home and My Flix, not snapped.
        midPage = tester
            .widget<PageView>(find.byType(PageView))
            .controller!
            .page!;
      }
    }
    expect(midPage, greaterThan(0.5));
    expect(midPage, lessThan(4.0));

    await tester.pumpAndSettle();
    expect(_current(tester), MobileTab.mine);
    expect(find.text('mine 0 resets 0'), findsOneWidget);
    // Every intermediate tab was built while the slide passed through it.
    expect(shell.inits.keys, <MobileTab>{
      MobileTab.home,
      MobileTab.newAndHot,
      MobileTab.discover,
      MobileTab.search,
      MobileTab.mine,
    });
    // And each was built once — sliding away keeps it alive.
    expect(shell.inits.values, everyElement(1));
  });

  testWidgets('reduced motion: tab switches jump with no slide',
      (tester) async {
    final shell = await _pumpShell(tester, disableAnimations: true);
    await tester.tap(_navItem(MobileTab.mine));
    await tester.pump();
    final page =
        tester.widget<PageView>(find.byType(PageView)).controller!.page!;
    expect(page, 4.0);
    await tester.pumpAndSettle();
    expect(_current(tester), MobileTab.mine);
    // No slide means no intermediate was visited or built.
    expect(shell.inits.keys, <MobileTab>{MobileTab.home, MobileTab.mine});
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

    testWidgets('the rail switches tabs', (tester) async {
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
      await _pumpTabSwitch(tester);
      expect(find.byType(MobileNavBar), findsOneWidget);

      tester.view.physicalSize = tablet;
      await tester.pumpAndSettle();
      expect(find.byType(MobileNavRail), findsOneWidget);
      expect(
        tester.widget<MobileNavRail>(find.byType(MobileNavRail)).current,
        MobileTab.search,
      );
      expect(shell.inits, <MobileTab, int>{
        // Beta109: the slide to Search built New & Hot and Discover as
        // it passed through them; each still built exactly once.
        MobileTab.home: 1,
        MobileTab.newAndHot: 1,
        MobileTab.discover: 1,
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
