import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';
import 'mobile_tabs.dart';

/// The phone's bottom bar: a floating liquid-glass pill, the page showing
/// faintly through it, the current tab in a gold pill that slides between
/// tabs, with a filled icon.
class MobileNavBar extends StatelessWidget {
  const MobileNavBar({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const height = 60.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tabs = MobileTab.values;
    final selectedIndex = tabs.indexOf(current);
    // The gold pill slides between tabs (250ms, the redesign's motion);
    // its x runs -1..1 across the bar.
    final indicatorX = tabs.length > 1
        ? -1 + 2 * selectedIndex / (tabs.length - 1)
        : 0.0;
    return Padding(
      // The pill floats: clear of the screen's edges, clear of the
      // gesture bar, the page showing through around it.
      padding: EdgeInsets.fromLTRB(16, 0, 16, 8 + media.padding.bottom),
      child: LiquidGlassPill(
        // Beta104 (corrected, then lowered again): the home screen
        // KEEPS its light blur — Aadil, Nov 26: first "eight or
        // seven", then "bring it a little further down". The nav pill
        // is a home-screen surface, so it opts out of the light
        // standard's clamp and blurs at the home standard (6)
        // instead. Its effective sigma is the default 6, as before.
        maxSigma: LiquidGlass.homeBlurSigma,
        // Beta93 item 4: Christmas snow settles on the nav pill.
        snowCap: true,
        child: SizedBox(
          height: height,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = constraints.maxWidth / tabs.length;
                return Stack(
                  children: <Widget>[
                    AnimatedAlign(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment(indicatorX, 0),
                      child: SizedBox(
                        width: itemWidth,
                        height: height,
                        child: Center(
                          child: Container(
                            width: itemWidth - 10,
                            height: 46,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: LiquidGlass.accentOf(context).withValues(alpha: 0.22),
                              border: Border.all(
                                color: LiquidGlass.accentOf(context)
                                    .withValues(alpha: 0.35),
                                width: 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: <Widget>[
                        for (final tab in tabs)
                          Expanded(
                            child: _NavItem(
                              tab: tab,
                              selected: tab == current,
                              onTap: () => onSelect(tab),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The tablet's side bar: the same destinations as [MobileNavBar], stacked
/// at the start edge, the current one in ink with a filled icon and no
/// indicator.
class MobileNavRail extends StatelessWidget {
  const MobileNavRail({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const width = 88.0;
  static const _itemHeight = 68.0;

  /// The space the rail takes at [context]'s start edge, the display cutout
  /// on that side included.
  static double extentOf(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return width + (rtl ? padding.right : padding.left);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final padding = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final tablet = AppBreakpoints.isTablet(context);
    return SizedBox(
      width: extentOf(context),
      child: ColoredBox(
        color: palette.page,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: rtl ? padding.right : padding.left,
            top: padding.top,
            bottom: padding.bottom,
          ),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    // Beta93 item 6: the rail buttons sit centred on
                    // tablets too, level with the page — not top-aligned.
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (tablet) const SizedBox(height: AppSpace.sm),
                      for (final tab in MobileTab.values)
                        SizedBox(
                          width: width,
                          height: _itemHeight,
                          child: _NavItem(
                            tab: tab,
                            selected: tab == current,
                            onTap: () => onSelect(tab),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final MobileTab tab;
  final bool selected;
  final VoidCallback onTap;

  (IconData, IconData, String) get _look => switch (tab) {
        MobileTab.home => (
            PhosphorIcons.house(),
            PhosphorIcons.house(PhosphorIconsStyle.fill),
            'home',
          ),
        MobileTab.newAndHot => (
            PhosphorIcons.fire(),
            PhosphorIcons.fire(PhosphorIconsStyle.fill),
            'new_and_hot',
          ),
        MobileTab.discover => (
            PhosphorIcons.compass(),
            PhosphorIcons.compass(PhosphorIconsStyle.fill),
            'discover',
          ),
        MobileTab.search => (
            PhosphorIcons.magnifyingGlass(),
            PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.bold),
            'search',
          ),
        MobileTab.mine => (
            PhosphorIcons.userCircle(),
            PhosphorIcons.userCircle(PhosphorIconsStyle.fill),
            'my_flixquest',
          ),
      };

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (icon, selectedIcon, labelKey) = _look;
    // The selected tab reads in ink, not the accent — the accent lives
    // on the indicator pill behind it (beta86 test locks this; the
    // design guide draws controls in ink). M3 must not recolour the tab.
    final color = selected ? palette.foreground : palette.mutedText;
    return Semantics(
      button: true,
      selected: selected,
      label: tr(labelKey),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(selected ? selectedIcon : icon, size: 24, color: color),
            const SizedBox(height: 3),
            Text(
              tr(labelKey),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppType.semiBold,
                fontSize: 11,
                height: 14 / 11,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
