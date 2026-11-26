import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/app_constants.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../provider/settings_provider.dart';
import '../../services/adsterra_playback_ads_service.dart';
import '../../services/app_session_state_store.dart';
import '../../services/firebase_analytics_service.dart';
import '../screens/discover_screen.dart';
import '../screens/home_screen.dart';
import '../screens/my_flixquest_screen.dart';
import '../screens/new_and_hot_screen.dart';
import '../screens/search_screen.dart';
import '../widgets/telegram_channel_prompt.dart';
import 'mobile_nav_bar.dart';
import 'mobile_tabs.dart';

/// The phone app's frame: five tabs under a flush bottom bar, or beside a
/// side rail from tablet width.
///
/// Each tab is built the first time it is shown and kept alive after, so
/// switching back finds it as it was left. Back from any tab but Home goes to
/// Home; Back on Home leaves the app. Details pages are pushed on the root
/// navigator over whichever tab is showing, as deep links expect.
///
/// Beta109 problem 2: switching tabs SLIDES — a [PageView] with a fast
/// (~250ms) programmatic animation in the direction of travel, passing
/// through the intermediate tabs briefly, like MidoriSU. Swiping is off
/// ([NeverScrollableScrollPhysics]): the tabs' own horizontal lists own
/// horizontal gestures, and the bar is the switcher. The old 180ms fade
/// is gone — a fade is not a slide.
class MobileShell extends StatefulWidget {
  const MobileShell({this.tabBuilders, this.preferences, super.key});

  /// Tab bodies in place of the app's own, for tests.
  final Map<MobileTab, WidgetBuilder>? tabBuilders;

  /// Where the last tab is remembered; the app's preferences by default.
  final SharedPreferences? preferences;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> with RestorationMixin {
  late final AppSessionStateStore _session;
  late final MobileTabController _tabs;
  late final RestorableString _restoredTab;
  late final PageController _page;
  final Map<MobileTab, Widget> _bodies = <MobileTab, Widget>{};

  /// A page jump owed while the PageView has not built yet (a tab restored
  /// before the first frame): applied once it exists, instead of animating
  /// from the wrong page.
  int? _pendingPage;

  // Turning the device swaps the bar for the rail; the key carries the tabs,
  // and what they have loaded, across the swap.
  final GlobalKey _tabsKey = GlobalKey(debugLabel: 'MobileShell tabs');

  @override
  String get restorationId => 'handheld_home';

  @override
  void initState() {
    super.initState();
    _session = AppSessionStateStore(widget.preferences ?? sharedPrefsSingleton);
    final defaultHome = context.read<SettingsProvider>().defaultHome;
    final initial = MobileTab.fromId(_session.handheldDestination) ??
        MobileTab.forDefault(defaultHome);
    _restoredTab = RestorableString(initial.id);
    _tabs = MobileTabController(
      initial: initial,
      initialHomeFilter: homeFilterForDefault(defaultHome),
    )..addListener(_onTabChanged);
    _page = PageController(initialPage: initial.index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<SettingsProvider>().analytics.trackNavigation(
            destination: _tabs.current.id,
            surface: 'standard',
            source: 'restored',
          );
      // Beta100 item 1: Firebase screen view for the restored tab
      // (static tab id, never a title).
      unawaited(
          FirebaseAnalyticsService.instance.logScreenView(_tabs.current.id));
      // A player-exit popup owed by a session closed from the player.
      unawaited(AdsterraPlaybackAdsService.instance
          .showOwedPlayerExitOnLaunch(context));
    });
  }

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_restoredTab, 'selected_destination');
    final restored = MobileTab.fromId(
      AppSessionStateStore.legacyHandheldDestinations[_restoredTab.value] ??
          _restoredTab.value,
    );
    if (restored != null && restored != _tabs.current) {
      _tabs.restore(restored);
    }
  }

  void _onTabChanged() {
    final tab = _tabs.current;
    if (_restoredTab.value == tab.id) return;
    setState(() => _restoredTab.value = tab.id);
    _goToPage(tab.index);
    context
        .read<SettingsProvider>()
        .analytics
        .trackNavigation(destination: tab.id, surface: 'standard');
    // Beta100 item 1: Firebase screen view for the selected tab.
    unawaited(FirebaseAnalyticsService.instance.logScreenView(tab.id));
    unawaited(_session.rememberHandheldDestination(tab.id));
  }

  /// Slides the tab area to [index] in the direction of travel — the whole
  /// trip in ~250ms however many tabs it crosses, so the intermediate tabs
  /// flash past instead of being lingered on (beta109 problem 2: smooth,
  /// NOT slow). Reduced motion jumps with no animation.
  void _goToPage(int index) {
    if (!_page.hasClients) {
      _pendingPage = index;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final pending = _pendingPage;
        if (!mounted || pending == null || !_page.hasClients) return;
        _pendingPage = null;
        _page.jumpToPage(pending);
      });
      return;
    }
    if (_page.page?.round() == index) return;
    if (MediaQuery.of(context).disableAnimations) {
      _page.jumpToPage(index);
      return;
    }
    _page.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_onTabChanged)
      ..dispose();
    _restoredTab.dispose();
    _page.dispose();
    super.dispose();
  }

  Widget _body(MobileTab tab) => _bodies.putIfAbsent(
        tab,
        () => KeyedSubtree(
          key: ValueKey<MobileTab>(tab),
          child: Builder(
            builder: widget.tabBuilders?[tab] ?? (_) => _AppTab(tab: tab),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final current = _tabs.current;
    return MobileTabScope(
      controller: _tabs,
      child: PopScope(
        canPop: current == MobileTab.home,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _tabs.select(MobileTab.home);
        },
        child: Builder(
          builder: (context) {
            final media = MediaQuery.of(context);
            // Tablets get the rail from Material's medium width; phones
            // only once they are as wide as before.
            final rail = media.size.width >= AppBreakpoints.tablet ||
                (AppBreakpoints.isTablet(context) && media.size.width >= 600);
            final bodies = _tabStack(current);
            return Scaffold(
              backgroundColor: AppPalette.of(context).page,
              // The page runs under the translucent bar; tabs pad their ends
              // by MediaQuery's bottom padding, which includes the bar.
              extendBody: !rail,
              bottomNavigationBar: rail
                  ? null
                  : MobileNavBar(current: current, onSelect: _tabs.select),
              body: rail
                  ? Row(
                      children: <Widget>[
                        MobileNavRail(current: current, onSelect: _tabs.select),
                        Expanded(
                          child: MediaQuery(
                            data: _besideRail(context, media),
                            child: bodies,
                          ),
                        ),
                      ],
                    )
                  : bodies,
            );
          },
        ),
      ),
    );
  }

  /// [media] as the tabs beside the rail should see it: as wide as the space
  /// left, and without the inset on the rail's side, which the rail covers.
  MediaQueryData _besideRail(BuildContext context, MediaQueryData media) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    EdgeInsets clear(EdgeInsets insets) =>
        rtl ? insets.copyWith(right: 0) : insets.copyWith(left: 0);
    return media.copyWith(
      size: Size(
        media.size.width - MobileNavRail.extentOf(context),
        media.size.height,
      ),
      padding: clear(media.padding),
      viewPadding: clear(media.viewPadding),
      viewInsets: clear(media.viewInsets),
    );
  }

  /// Beta109 problem 2: the tabs live in a [PageView], so a switch slides
  /// the content in the direction of travel and the intermediate tabs pass
  /// by. Swiping is off — the bar switches tabs, and the tabs' own
  /// horizontal lists own horizontal gestures. The viewport cache is 0
  /// (PageView's default with implicit scrolling off), so a tab is still
  /// built only on its first visit; [_KeepAlive] keeps a visited tab's
  /// state after it slides out of view, and [TickerMode] still mutes a
  /// hidden tab's animations, as the old Stack did.
  Widget _tabStack(MobileTab current) => PageView(
        key: _tabsKey,
        controller: _page,
        physics: const NeverScrollableScrollPhysics(),
        children: <Widget>[
          for (final tab in MobileTab.values)
            TickerMode(
              enabled: tab == current,
              child: _KeepAlive(child: _body(tab)),
            ),
        ],
      );
}

/// Keeps a tab's state alive while its page is off-screen in the PageView:
/// without this, sliding away would dispose the tab and rebuild it (and
/// re-fetch its content) on return. The shell's `_bodies` map keeps the
/// widget; this keeps the State.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// The app's own page for [tab].
class _AppTab extends StatelessWidget {
  const _AppTab({required this.tab});

  final MobileTab tab;

  @override
  Widget build(BuildContext context) {
    return switch (tab) {
      MobileTab.home => const TelegramChannelPrompt(child: HomeScreen()),
      MobileTab.newAndHot => const NewAndHotScreen(),
      MobileTab.discover => const DiscoverScreen(),
      MobileTab.search => const SearchScreen(),
      MobileTab.mine => const MyFlixQuestScreen(),
    };
  }
}
