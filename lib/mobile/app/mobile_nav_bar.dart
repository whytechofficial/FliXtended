import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';
import 'mobile_tabs.dart';

/// Linear interpolation between two doubles (dart:ui's [lerpDouble]
/// is not exported to this file; the one-liner keeps the indicator
/// math free of an extra import).
double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Smoothstep: eases 0 to 1 with no jump at either end. Used for the
/// label reveal, so the icon's slide left starts and ends gently.
double _smoothstep(double t) => t * t * (3 - 2 * t);

/// The selected tab's label inside the capsule, and the icon beside it.
/// Shared by the bar (which measures the label for the capsule's width)
/// and the item itself, so the two can never drift apart.
const _selectedLabelStyle = TextStyle(
  fontFamily: AppType.semiBold,
  fontSize: 11,
  height: 16 / 11,
);

const _selectedIconSize = 22.0;

/// The gap between the icon and the label inside the capsule.
const _iconLabelGap = 4.0;

/// Half the width of an unselected tab's icon (24dp): the capsule's
/// clearance is measured against the neighbouring icons' near edges.
const _unselectedIconHalfWidth = 12.0;

/// The phone's bottom bar: a floating SOLID pill — no blur, the page
/// never shows through it (beta106: Aadil, "we don't need blur on the
/// pill... that's the whole point we have to lose the blur"). The
/// current tab sits in a frosted accent capsule with the toggle on
/// (beta119: the solid accent at 0.70, [LiquidGlass.selectedFillOf],
/// so the bar's blur shows through it) and a solid gold capsule with
/// it off — the MidoriSU model: icon + label inside the capsule,
/// bare icons elsewhere. The capsule is the shared solid gold (see
/// [LiquidGlass.solidGoldOf]), so it reads as the same gold as the
/// selected "All" pill in both themes.
///
/// The bar is WIDE again, like it was before beta107 (beta108 item 1):
/// it spans nearly the full width with 16dp side margins, not the
/// compact ~80% of beta107. Beta107's 40dp margins made the bar 313dp
/// on a 393dp screen — 62.6dp slots — while the "New & Hot" capsule is
/// ~97dp wide, so the capsule sat ON TOP of the neighbouring icon
/// (Home covered the next icon, My Flix covered Search, and so on).
/// The compact bar is geometrically incompatible with five icon+label
/// capsules plus a gap between them: fitting an 8dp clearance needs
/// slots of ~72dp, i.e. a ~361dp bar. The 40dp margins are reverted
/// on purpose, not by accident — the bar reads a touch wider, and
/// the capsule clears its neighbours instead of covering them.
/// The capsule never sits flush against the bar's ends either: its
/// travel range is inset by [_capsuleEndMargin], so on Home and My
/// Flix it reads as a complete pill floating inside the bar, never
/// half or cut off. And it never covers a neighbouring icon: its
/// width is capped to the free span between the neighbour icons'
/// near edges (see [_targetEdges]), with a clearance gap on each
/// side — on a narrow phone the capsule's content scales down (a
/// [FittedBox]) rather than overlapping.
///
/// The indicator moves on Material 3 Expressive's motion: a spring
/// drives it between tabs, the pill STRETCHES toward its destination
/// (its leading edge travels first, the trailing edge follows) and
/// settles with a small overshoot bounce, while the newly selected
/// icon pops — and SLIDES LEFT inside the capsule as the label
/// reveals beside it (beta107 item 3: the icon starts centred in
/// the pill and moves over to make room for the text, the way
/// MidoriSU's does). Reduced motion falls back to a plain 250ms
/// slide with no stretch, pop or slide.
class MobileNavBar extends StatefulWidget {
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
  static const _indicatorPadding = 8.0;

  /// The bar's side margins (beta108 item 1): 16dp in from each
  /// screen edge, as before beta107. Beta107's 40dp compact margins
  /// are reverted — they left 62.6dp slots, narrower than the
  /// capsules, so the capsule covered the neighbouring icon.
  static const _barSideMargin = 16.0;

  /// The capsule's travel range is inset by this from the bar's ends
  /// (beta107 item 2): the capsule NEVER sits flush against the bar's
  /// edge — on Home and My Flix it keeps this much bar surface
  /// around it, so it always reads as a complete pill inside the bar.
  /// MidoriSU's gap measures ~11dp; 10dp matches it.
  static const _capsuleEndMargin = 10.0;

  /// The clear bar the settled capsule keeps between itself and the
  /// neighbouring unselected icons on each side (beta108 item 1):
  /// "a little bit of space" between the selected pill and the icons
  /// beside it, at every tab. Enforced in [_targetEdges]; on a narrow
  /// phone the capsule narrows (and its content scales down) rather
  /// than eating into this gap.
  static const _capsuleClearance = 8.0;

  /// The capsule never takes more than this share of the bar, so a long
  /// translated label cannot crowd the neighbouring icons off the bar.
  static const _indicatorMaxWidthFraction = 0.44;

  @override
  State<MobileNavBar> createState() => _MobileNavBarState();
}

class _MobileNavBarState extends State<MobileNavBar>
    with SingleTickerProviderStateMixin {
  /// Material 3 Expressive's nav-indicator spring: underdamped, so the
  /// pill overshoots its destination a touch and settles with a bounce.
  /// Stiffness 500 / damping 30 (ratio ~0.67) settles in ~300ms.
  static const _indicatorSpring =
      SpringDescription(mass: 1, stiffness: 500, damping: 30);

  /// How far the trailing edge lags the leading edge while the pill
  /// travels (as a share of the spring's progress): the lag is what
  /// stretches the pill toward its destination.
  static const _trailLag = 0.18;

  /// The animation's progress, 0 at the old tab, 1 at the new one; the
  /// spring overshoots past 1 a touch before settling. Unbounded so
  /// the overshoot is not clamped away.
  late final AnimationController _anim =
      AnimationController.unbounded(vsync: this)..value = 1;

  /// The indicator's animation endpoints, in bar coordinates.
  double _fromLeft = 0, _fromRight = 0, _toLeft = 0, _toRight = 0;

  /// Whether the indicator is travelling right on screen (the leading
  /// edge is the right one) or left.
  bool _movingRight = true;

  /// The tab the running (or last) animation targets.
  MobileTab? _targetTab;

  double _barWidth = 0;
  bool _geometryReady = false;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  double _labelWidth(String text, BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _selectedLabelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.width;
  }

  /// The capsule's edges for [tab], in bar coordinates. The capsule
  /// fits the tab's content — icon + gap + label + padding — and is
  /// inset from the bar's ends by [_capsuleEndMargin]: centred on its
  /// slot it used to start before the bar's left edge / end past its
  /// right edge on the end tabs (beta106 item 2), and the beta106
  /// clamp kept it inside but flush against the edge, which still
  /// read as cut off / half a pill — the capsule's rounded end merged
  /// with the bar's. Now it always keeps bar surface around it, at
  /// Home, My Flix, and New & Hot alike.
  ///
  /// Beta108 item 1: the capsule also never covers a neighbouring
  /// icon. Its width is capped to the free span between the neighbour
  /// icons' near edges — the left neighbour's right edge plus the
  /// clearance, to the right neighbour's left edge minus the
  /// clearance — or, on an end tab, the bar's end margin on that
  /// side. A capsule wider than its free span is narrowed to it
  /// (the content scales down in a [FittedBox] instead of spilling
  /// over the icon beside it), so the settled capsule always keeps
  /// [_capsuleClearance] of clear bar between itself and the icons
  /// on both sides, at every tab. Mid-flight the spring may still
  /// stretch over a neighbour — standard M3E behaviour — only the
  /// settled state is capped.
  (double left, double right) _targetEdges(
      BuildContext context, double barWidth, MobileTab tab) {
    final tabs = MobileTab.values;
    final itemWidth = barWidth / tabs.length;
    final index = tabs.indexOf(tab);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final slotCentre =
        rtl ? barWidth - itemWidth * (index + 0.5) : itemWidth * (index + 0.5);
    final (_, _, labelKey) = _navLook(tab);
    final labelWidth = _labelWidth(tr(labelKey), context);
    final contentWidth = _selectedIconSize +
        _iconLabelGap +
        labelWidth +
        2 * MobileNavBar._indicatorPadding;
    // The free span, in bar coordinates: from the left neighbour
    // icon's right edge (or the bar's end margin) to the right
    // neighbour icon's left edge (or the bar's end margin), less the
    // clearance on each side. Computed from the slot geometry, so it
    // holds in right-to-left layouts too.
    final hasLeftNeighbour = slotCentre - itemWidth >= 0;
    final hasRightNeighbour = slotCentre + itemWidth <= barWidth;
    final leftBound = hasLeftNeighbour
        ? slotCentre -
            itemWidth +
            _unselectedIconHalfWidth +
            MobileNavBar._capsuleClearance
        : MobileNavBar._capsuleEndMargin;
    final rightBound = hasRightNeighbour
        ? slotCentre +
            itemWidth -
            _unselectedIconHalfWidth -
            MobileNavBar._capsuleClearance
        : barWidth - MobileNavBar._capsuleEndMargin;
    final freeSpan = math.max(0.0, rightBound - leftBound);
    final capsuleWidth = contentWidth
        .clamp(
          0.0,
          math.min(
            freeSpan,
            barWidth * MobileNavBar._indicatorMaxWidthFraction,
          ),
        )
        .toDouble();
    final maxLeft = math.max(leftBound, rightBound - capsuleWidth);
    final left = (slotCentre - capsuleWidth / 2).clamp(
      leftBound,
      maxLeft,
    );
    return (left, left + capsuleWidth);
  }

  /// The indicator's edges at spring progress [p]: the leading edge
  /// rides the spring (and overshoots the destination a touch before
  /// settling), the trailing edge follows a beat later, so the pill
  /// stretches toward its destination mid-travel. Reduced motion is a
  /// plain slide: both edges ride the same eased progress, no stretch.
  (double left, double right) _edgesAt(double p, bool reduceMotion) {
    if (reduceMotion) {
      final q = p.clamp(0.0, 1.0);
      return (
        _lerp(_fromLeft, _toLeft, q),
        _lerp(_fromRight, _toRight, q),
      );
    }
    final lead = p;
    final trailQ = ((p - _trailLag) / (1 - _trailLag)).clamp(0.0, 1.0);
    final trail = trailQ * trailQ * (3 - 2 * trailQ);
    if (_movingRight) {
      return (
        _lerp(_fromLeft, _toLeft, trail),
        _lerp(_fromRight, _toRight, lead),
      );
    }
    return (
      _lerp(_fromLeft, _toLeft, lead),
      _lerp(_fromRight, _toRight, trail),
    );
  }

  /// Retargets the indicator at the newly selected tab, from wherever
  /// it currently is — a mid-flight retarget restarts the spring from
  /// the live edges, so a fast double-tap never jumps. Only ever
  /// called outside build (post-frame or from the animation itself):
  /// touching the controller during build would setState mid-build.
  void _retarget() {
    final (curLeft, curRight) = _edgesAt(_anim.value, _reduceMotion);
    final (toLeft, toRight) = _targetEdges(context, _barWidth, widget.current);
    _fromLeft = curLeft;
    _fromRight = curRight;
    _toLeft = toLeft;
    _toRight = toRight;
    _movingRight = (toLeft + toRight) / 2 > (curLeft + curRight) / 2;
    _targetTab = widget.current;
    _anim.value = 0;
    if (_reduceMotion) {
      _anim.animateTo(1,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic);
    } else {
      _anim.animateWith(SpringSimulation(_indicatorSpring, 0, 1, 0));
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tabs = MobileTab.values;
    return Padding(
      // The pill floats: clear of the screen's edges, clear of the
      // gesture bar, the page showing through around it. The side
      // margins are 16dp (beta108 item 1): beta107's 40dp compact
      // margins left slots narrower than the capsules, so the capsule
      // covered the neighbouring icon.
      padding: EdgeInsets.fromLTRB(
        MobileNavBar._barSideMargin,
        0,
        MobileNavBar._barSideMargin,
        8 + media.padding.bottom,
      ),
      child: LiquidGlassPill(
        // Beta115: the nav pill is frosted again — the Android 17
        // dock look, blur at the pill standard when the toggle is
        // on. This reverses beta106's solid nav (Aadil, Nov 27:
        // "we will enable it on pills" — the navigation bar
        // included). Toggle off renders the flat M3 tonal panel.
        // Beta93 item 4: Christmas snow settles on the nav pill.
        snowCap: true,
        child: SizedBox(
          height: MobileNavBar.height,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final barWidth = constraints.maxWidth;
                final (toLeft, toRight) =
                    _targetEdges(context, barWidth, widget.current);
                if (!_geometryReady || (barWidth - _barWidth).abs() > 0.5) {
                  // First layout, or a size change (rotation): snap
                  // the indicator onto the current tab. Field
                  // assignments only — the animation controller is
                  // never touched during build.
                  _barWidth = barWidth;
                  _fromLeft = _toLeft = toLeft;
                  _fromRight = _toRight = toRight;
                  _targetTab = widget.current;
                  _geometryReady = true;
                } else if (_targetTab != widget.current) {
                  // The tab changed: retarget after this frame, never
                  // during build. The guard re-checks then, so a
                  // second build before the frame runs can't
                  // double-start the spring.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _targetTab != widget.current) {
                      _retarget();
                    }
                  });
                }
                final p = _anim.value;
                final (left, right) = _edgesAt(p, _reduceMotion);
                // The spring's overshoot may carry the leading edge
                // past the bar on the end tabs; clamp the edges inside
                // with the end margin, so the capsule never sits flush
                // against the bar's edge (beta107 item 2).
                final clampedLeft = left.clamp(
                  MobileNavBar._capsuleEndMargin,
                  barWidth - MobileNavBar._capsuleEndMargin,
                );
                final clampedRight = right.clamp(
                  clampedLeft,
                  barWidth - MobileNavBar._capsuleEndMargin,
                );
                final progress = p.clamp(0.0, 1.0);
                // A retarget is pending on the frame the tab changes:
                // the spring still holds the old tab's settled value
                // (1), so the content would show the new tab's label
                // fully revealed in the old capsule for one frame —
                // a flash, and (for a longer label) a Row wider than
                // the capsule. While the retarget is pending, the
                // content renders at the animation's start instead.
                final displayProgress =
                    _targetTab == widget.current ? progress : 0.0;
                // The newly selected icon pops as the capsule arrives,
                // and its label fades in with it; settled, both are 1.
                // Reduced motion is a plain slide: no pop, no fade.
                final reduceMotion = _reduceMotion;
                final iconPop = reduceMotion
                    ? 1.0
                    : 1 + 0.18 * math.sin(math.pi * displayProgress);
                // Beta107 item 3: the label REVEALS as the capsule
                // arrives — its width grows from 0, so the icon slides
                // left inside the capsule to make room for it, the way
                // MidoriSU's does (verified frame by frame: the icon
                // starts centred in the pill and moves left as the
                // label appears beside it). A bare opacity fade left
                // the icon at its final spot from the first frame, so
                // the slide never read. The reveal starts just after
                // the capsule sets off and finishes before it settles.
                final labelReveal = reduceMotion
                    ? 1.0
                    : _smoothstep(
                        ((displayProgress - 0.08) / 0.75).clamp(0.0, 1.0));
                final labelOpacity = reduceMotion
                    ? 1.0
                    : (displayProgress * 1.4).clamp(0.0, 1.0);
                final (_, selectedIcon, labelKey) = _navLook(widget.current);
                final labelText = tr(labelKey);
                final labelWidth = _labelWidth(labelText, context);
                // The capsule is mid-morph while the label reveals,
                // so the label's shown width is clamped to what fits
                // inside the capsule right now — without it, a longer
                // new label in the old (narrower) capsule overflows
                // the Row. Settled, the capsule is exactly the
                // content's width and the clamp is a no-op.
                final capsuleWidth = clampedRight - clampedLeft;
                final labelShownWidth = (labelWidth * labelReveal)
                    .clamp(
                      0.0,
                      math.max(
                        0.0,
                        capsuleWidth -
                            _selectedIconSize -
                            _iconLabelGap * labelReveal,
                      ),
                    )
                    .toDouble();
                return Stack(
                  children: <Widget>[
                    // The capsule, riding the spring. It carries the
                    // selected tab's icon + label, so the content is
                    // always centred on the capsule itself — never on
                    // the slot, which the clamped capsule can sit
                    // off-centre from on the end tabs. Beta119: the
                    // frosted accent ([LiquidGlass.selectedFillOf]) —
                    // translucent at 0.70 with the toggle on, so the
                    // bar's blur shows through the capsule the way
                    // Instagram's selected capsule reads inside its
                    // frosted nav pill; opaque solid with the toggle
                    // off, exactly as before. The capsule needs no
                    // filter of its own: the bar's filter already
                    // blurs what is behind it (and the glass scope
                    // would suppress an inner one anyway).
                    Positioned(
                      left: clampedLeft,
                      top: (MobileNavBar.height -
                              MobileNavBar._indicatorHeight) /
                          2,
                      width: clampedRight - clampedLeft,
                      height: MobileNavBar._indicatorHeight,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: LiquidGlass.selectedFillOf(context),
                        ),
                        child: Center(
                          // Beta108 item 1: the capsule's width is
                          // capped to the free span between the
                          // neighbour icons, so on a narrow phone (or
                          // at a large text scale) the content is
                          // wider than the capsule. It scales down
                          // here rather than spilling over the icon
                          // beside it; at normal widths the fit is a
                          // no-op and the layout is untouched.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Transform.scale(
                                  scale: iconPop,
                                  child: Icon(
                                    selectedIcon,
                                    size: _selectedIconSize,
                                    color: LiquidGlass.onSolidGold,
                                  ),
                                ),
                                // The gap grows with the label, so the
                                // icon is centred while the label is
                                // hidden and slides left as it appears.
                                SizedBox(width: _iconLabelGap * labelReveal),
                                // The label grows into its space instead
                                // of fading in at full width: as it
                                // widens, the centred Row pushes the icon
                                // left — the slide. Clipped to the
                                // revealed width, fading in and sliding
                                // in from the right, so it emerges beside
                                // the icon rather than popping in.
                                ClipRect(
                                  child: SizedBox(
                                    width: labelShownWidth,
                                    child: Opacity(
                                      opacity: labelOpacity,
                                      child: Transform.translate(
                                        offset: Offset(
                                          8 * (1 - labelReveal),
                                          0,
                                        ),
                                        child: Text(
                                          labelText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: _selectedLabelStyle.copyWith(
                                            color: LiquidGlass.onSolidGold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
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
                              selected: tab == widget.current,
                              onTap: () => widget.onSelect(tab),
                              compact: true,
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
  });

  final MobileTab tab;
  final bool selected;
  final VoidCallback onTap;

  /// MidoriSU-style item for the bottom bar: the selected tab's icon +
  /// label ride inside the sliding capsule (see [MobileNavBar]), so a
  /// selected item draws nothing of its own — its slot stays an empty
  /// tap target. Unselected tabs are bare icons. False keeps the old
  /// icon-over-label column (the tablet rail).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (icon, selectedIcon, labelKey) = _navLook(tab);
    final label = tr(labelKey);
    final Widget content;
    if (compact) {
      if (selected) {
        // Empty: the capsule above carries this tab's icon + label.
        // SizedBox.expand keeps the whole slot tappable.
        content = const SizedBox.expand();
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
      child: _PressScale(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: content,
      ),
    );
  }
}

/// A press squash for a nav item (Material 3 Expressive): the item
/// scales down slightly while held and springs back just past 1.0 on
/// release. A paint-time scale only — the slot's size never changes,
/// so no test or layout depends on it.
class _PressScale extends StatefulWidget {
  const _PressScale({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale>
    with SingleTickerProviderStateMixin {
  // Eager in initState, never lazy: dispose() touches the controller,
  // and a lazily-created one would initialise during dispose — after
  // the element is deactivated — and throw looking up TickerMode.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion: still tappable, but no squash.
    if (MediaQuery.of(context).disableAnimations) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.child,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _controller.animateTo(
        1,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeIn,
      ),
      onTapUp: (_) {
        // easeOutBack overshoots 0 on the way back, so the scale
        // pushes just past 1.0 before settling.
        _controller.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
        );
        widget.onTap();
      },
      onTapCancel: () => _controller.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      ),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => Transform.scale(
          scale: 1 - 0.07 * _controller.value,
          child: child,
        ),
        child: widget.child,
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
