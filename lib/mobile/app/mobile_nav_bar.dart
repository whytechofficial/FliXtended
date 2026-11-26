import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';
import 'mobile_tabs.dart';

/// The selected tab's label inside the capsule, and the icon beside it.
/// Shared by the bar (which measures the label for the capsule's width)
/// and the item itself, so the two can never drift apart.
const _selectedLabelStyle = TextStyle(
  fontFamily: AppType.semiBold,
  fontSize: 12,
  height: 16 / 12,
);

const _selectedIconSize = 24.0;

/// The phone's bottom bar: a floating liquid-glass pill, the page showing
/// faintly through it. The current tab sits in a solid primary-container
/// capsule that slides (and resizes) between tabs — the MidoriSU model:
/// icon + label inside the capsule, bare icons elsewhere. The capsule
/// reads the theme's primary-container, so it is gold-toned in the brand
/// charcoal+gold theme and the wallpaper blue when Material You dynamic
/// colour is on — never a hardcoded accent.
class MobileNavBar extends StatelessWidget {
  const MobileNavBar({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const height = 60.0;

  /// The capsule's height; the bar is 60 tall, so it floats 7dp top/bottom.
  static const _indicatorHeight = 46.0;

  /// The capsule's horizontal padding around icon + label.
  static const _indicatorPadding = 12.0;

  /// The capsule never takes more than this share of the bar, so a long
  /// translated label cannot crowd the neighbouring icons off the bar.
  static const _indicatorMaxWidthFraction = 0.44;

  double _labelWidth(String text, BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _selectedLabelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.width;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scheme = Theme.of(context).colorScheme;
    final tabs = MobileTab.values;
    final selectedIndex = tabs.indexOf(current);
    final rtl = Directionality.of(context) == TextDirection.rtl;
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
                final barWidth = constraints.maxWidth;
                final itemWidth = barWidth / tabs.length;
                // The selected slot's centre, in physical pixels, so
                // the capsule tracks it in both directions.
                final slotCentre = rtl
                    ? barWidth - itemWidth * (selectedIndex + 0.5)
                    : itemWidth * (selectedIndex + 0.5);
                // The capsule fits the selected tab's content — icon +
                // gap + label + padding — so it reads as one capsule
                // holding the tab, MidoriSU-style, instead of a fixed
                // pill the label spills out of.
                final (_, _, labelKey) = _navLook(current);
                final labelWidth = _labelWidth(tr(labelKey), context);
                final capsuleWidth =
                    (_selectedIconSize + 6 + labelWidth + 2 * _indicatorPadding)
                        .clamp(0.0, barWidth * _indicatorMaxWidthFraction);
                return Stack(
                  children: <Widget>[
                    // The solid capsule slides (and resizes) between
                    // tabs on the redesign's 250ms motion.
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      left: slotCentre - capsuleWidth / 2,
                      top: (height - _indicatorHeight) / 2,
                      width: capsuleWidth,
                      height: _indicatorHeight,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: scheme.primaryContainer,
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
                              compact: true,
                              selectedCapsuleWidth: capsuleWidth,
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
    this.compact = false,
    this.selectedCapsuleWidth,
  });

  final MobileTab tab;
  final bool selected;
  final VoidCallback onTap;

  /// MidoriSU-style item for the bottom bar: the selected tab is icon +
  /// label inside the sliding capsule, unselected tabs are bare icons.
  /// False keeps the old icon-over-label column (the tablet rail).
  final bool compact;

  /// The sliding capsule's width, so the selected item's row can paint
  /// past its own slot to sit inside it.
  final double? selectedCapsuleWidth;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (icon, selectedIcon, labelKey) = _navLook(tab);
    final label = tr(labelKey);
    final Widget content;
    if (compact) {
      if (selected) {
        // Icon + label, side by side in the capsule's on-container
        // colour — never the accent, which lives on the capsule fill.
        final color = Theme.of(context).colorScheme.onPrimaryContainer;
        content = OverflowBox(
          // minWidth 0: the slot's tight width can exceed the capsule
          // (a short label on a wide screen), and an OverflowBox with
          // minWidth > maxWidth throws non-normalized constraints.
          minWidth: 0,
          maxWidth: selectedCapsuleWidth ?? double.infinity,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(selectedIcon, size: _selectedIconSize, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _selectedLabelStyle.copyWith(color: color),
                ),
              ),
            ],
          ),
        );
      } else {
        // A bare icon, no label underneath — MidoriSU-style.
        content = Center(
          child: Icon(icon, size: 24, color: palette.mutedText),
        );
      }
    } else {
      // The tablet rail: icon over label, as before. The selected tab
      // reads in ink, not the accent — the accent lives on the indicator
      // pill behind it (beta86 test locks this; the design guide draws
      // controls in ink). M3 must not recolour the tab.
      final color = selected ? palette.foreground : palette.mutedText;
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(selected ? selectedIcon : icon, size: 24, color: color),
          const SizedBox(height: 3),
          Text(
            label,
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
      );
    }
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: content,
      ),
    );
  }
}

/// (icon, selected icon, label key) per tab, shared by the bar (which
/// measures the selected label for its capsule) and the item itself.
(IconData, IconData, String) _navLook(MobileTab tab) => switch (tab) {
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
