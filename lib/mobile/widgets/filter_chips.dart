import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';

/// One of Home's chips: a filter that stays selected, or an action such as
/// Live TV or Categories that opens something.
class FilterChipSpec {
  const FilterChipSpec({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.dropdown = false,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// Opens a list (Categories ▾).
  final bool dropdown;
  final IconData? icon;
}

/// Home's grouped icon-first filter bar (Beta 159, Fix 2 — Google Photos model):
/// - ONE grouped pill container holding All / Movies / Series / Live TV /
///   Categories, hugging its content with no wasted empty space inside.
/// - Selected section expands smoothly to icon + name inside the container;
///   unselected sections are icon-only with icons centered in their circles.
/// - Surprise sits beside the container as a SEPARATE gold (#D89838) circle
///   action button (dice icon, never becomes selected).
/// - All items stay visible at once with NO horizontal scroll at 360dp/412dp
///   and 48dp tap target height + Semantics labels preserved.
class ExpandingFilterBar extends StatelessWidget {
  const ExpandingFilterBar({
    required this.chips,
    this.surprise,
    this.gap = 10.0,
    this.collapsedWidth = 40.0,
    this.minTapTargetWidth = 48.0,
    this.containerKey,
    super.key,
  });

  final List<FilterChipSpec> chips;

  /// Optional explicit Surprise action spec. If omitted and the last item of
  /// [chips] is labelled `'Surprise'`, it is rendered as the separate gold
  /// circle button automatically.
  final FilterChipSpec? surprise;

  /// Gap between the grouped pill container and the separate Surprise button.
  final double gap;

  /// Visual width of each unselected icon circle inside the grouped container.
  final double collapsedWidth;

  /// Tap target dimension for the separate Surprise circle button (48dp a11y).
  final double minTapTargetWidth;

  /// Optional test key attached to the grouped category pill surface.
  final Key? containerKey;

  static const double containerPadding = 3.0;
  static const double containerHeight = FilterChips.pillHeight + containerPadding * 2;
  static const double surpriseCircleSize = 40.0;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    FilterChipSpec? surpriseSpec = surprise;
    List<FilterChipSpec> groupChips = chips;
    if (surpriseSpec == null &&
        chips.isNotEmpty &&
        chips.last.label.trim().toLowerCase() == 'surprise') {
      surpriseSpec = chips.last;
      groupChips = chips.sublist(0, chips.length - 1);
    }

    final segmentRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: containerPadding),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          for (var i = 0; i < groupChips.length; i++)
            groupChips[i].selected
                ? Flexible(
                    child: _GroupedPillSegment(
                      spec: groupChips[i],
                      collapsedWidth: collapsedWidth,
                      minTapWidth: minTapTargetWidth,
                    ),
                  )
                : _GroupedPillSegment(
                    spec: groupChips[i],
                    collapsedWidth: collapsedWidth,
                    minTapWidth: minTapTargetWidth,
                  ),
        ],
      ),
    );

    final groupedContainer = Stack(
      alignment: Alignment.center,
      children: <Widget>[
        Positioned(
          left: 0,
          right: 0,
          top: (FilterChips.height - containerHeight) / 2,
          bottom: (FilterChips.height - containerHeight) / 2,
          child: LiquidGlass(
            key: containerKey,
            glass: true,
            maxSigma: LiquidGlass.pillBlurSigma,
            borderRadius: BorderRadius.circular(999),
            child: const SizedBox.expand(),
          ),
        ),
        segmentRow,
      ],
    );

    return SizedBox(
      height: FilterChips.height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Flexible(
              child: groupedContainer,
            ),
            if (surpriseSpec != null) ...<Widget>[
              SizedBox(width: gap),
              _SurpriseCircleButton(
                spec: surpriseSpec,
                circleSize: surpriseCircleSize,
                tapSize: minTapTargetWidth,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GroupedPillSegment extends StatelessWidget {
  const _GroupedPillSegment({
    required this.spec,
    required this.collapsedWidth,
    required this.minTapWidth,
  });

  final FilterChipSpec spec;
  final double collapsedWidth;
  final double minTapWidth;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final selected = spec.selected;
    final foreground = selected ? LiquidGlass.onSolidGold : palette.foreground;
    final fillColor = selected
        ? LiquidGlass.solidGoldOf(context)
        : Colors.transparent;
    final icon = spec.icon;

    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      onTap: _tap,
      excludeSemantics: true,
      child: Tooltip(
        message: spec.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: minTapWidth,
              minHeight: FilterChips.height,
              maxHeight: FilterChips.height,
            ),
            child: Center(
              widthFactor: 1,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.center,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  height: FilterChips.pillHeight,
                  width: selected ? null : collapsedWidth,
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: BorderRadius.circular(AppRadii.chip),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadii.chip),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _tap,
                      borderRadius: BorderRadius.circular(AppRadii.chip),
                      child: SizedBox(
                        height: FilterChips.pillHeight,
                        child: Center(
                          widthFactor: 1,
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: selected ? 10 : 0,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                if (icon != null)
                                  Icon(icon, size: 17, color: foreground),
                                if (selected) ...<Widget>[
                                  if (icon != null) const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      spec.label,
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: AppType.semiBold,
                                        fontSize: 13,
                                        height: 1.1,
                                        color: foreground,
                                      ),
                                    ),
                                  ),
                                  if (spec.dropdown) ...<Widget>[
                                    const SizedBox(width: 3),
                                    Icon(
                                      PhosphorIcons.caretDown(),
                                      size: 13,
                                      color: foreground,
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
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

/// Separate gold (#D89838) circle button for Surprise (dice icon, action only —
/// never becomes selected).
class _SurpriseCircleButton extends StatelessWidget {
  const _SurpriseCircleButton({
    required this.spec,
    required this.circleSize,
    required this.tapSize,
  });

  final FilterChipSpec spec;
  final double circleSize;
  final double tapSize;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final gold = LiquidGlass.solidGoldOf(context);
    final icon = spec.icon ?? PhosphorIcons.diceFive();
    return Semantics(
      button: true,
      selected: false,
      label: spec.label,
      onTap: _tap,
      excludeSemantics: true,
      child: Tooltip(
        message: spec.label,
        child: SizedBox(
          width: tapSize,
          height: FilterChips.height,
          child: Center(
            child: Material(
              color: gold,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _tap,
                customBorder: const CircleBorder(),
                child: SizedBox.square(
                  dimension: circleSize,
                  child: Center(
                    child: Icon(
                      icon,
                      size: 20,
                      color: LiquidGlass.onSolidGold,
                    ),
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

/// Home's filter row: pills that fill with ink when selected, the way the
/// TV lights its focused chip.
class FilterChips extends StatelessWidget {
  const FilterChips({required this.chips, super.key});

  final List<FilterChipSpec> chips;

  /// The row's height: the pill's own 34 dp inside a 48 dp target.
  static const height = 48.0;
  static const pillHeight = 34.0;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) => ChoicePill(spec: chips[index]),
      ),
    );
  }
}

/// One pill: a filter that stays selected, or an action. Laid out by
/// [FilterChips] in a row, or on its own in a wrap of choices.
///
/// The label is centred by the pill itself, not by the glass: [LiquidGlass]
/// lays its child in a [Stack], so a shrink-wrapped child sits at the top
/// of the pill instead of in its middle — that top-alignment was the
/// off-centre text on every screen using this pill. The content below
/// therefore carries its own [FilterChips.pillHeight] and centres the row
/// inside it, so the text sits in the middle of the pill at any text size.
class ChoicePill extends StatelessWidget {
  const ChoicePill({required this.spec, super.key});

  final FilterChipSpec spec;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final selected = spec.selected;
    // Beta108 item 2: a selected pill is solid gold, so its label,
    // icon and caret go dark on it (LiquidGlass.onSolidGold); an
    // unselected pill keeps the foreground on the tonal surface. The
    // old foreground-in-both-states only read while the selected
    // fill was a translucent tint — white on solid gold does not.
    final foreground = selected ? LiquidGlass.onSolidGold : palette.foreground;
    final icon = spec.icon;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      onTap: _tap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: SizedBox(
          height: FilterChips.height,
          child: Center(
            widthFactor: 1,
            child: SizedBox(
              height: FilterChips.pillHeight,
              child: GlassChip(
                selected: selected,
                child: SizedBox(
                  height: FilterChips.pillHeight,
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadii.chip),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _tap,
                      child: SizedBox(
                        height: FilterChips.pillHeight,
                        child: Center(
                          child: Padding(
                            padding: EdgeInsetsDirectional.fromSTEB(
                              icon == null ? 14 : 11,
                              0,
                              spec.dropdown ? 10 : 14,
                              0,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                if (icon != null) ...<Widget>[
                                  Icon(icon, size: 16, color: foreground),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  spec.label,
                                  style: TextStyle(
                                    fontFamily: AppType.semiBold,
                                    fontSize: 14,
                                    height: 1.1,
                                    color: foreground,
                                  ),
                                ),
                                if (spec.dropdown) ...<Widget>[
                                  const SizedBox(width: 4),
                                  Icon(PhosphorIcons.caretDown(),
                                      size: 14, color: foreground),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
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
