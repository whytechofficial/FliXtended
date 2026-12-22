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

/// Home's expanding icon-first filter bar (Beta 158, Aadil's Option 1):
/// all pills stay visible at once with NO horizontal scroll. The selected
/// pill expands smoothly to show icon + name; unselected pills and action
/// pills render icon-only so every choice fits cleanly on 360dp and 412dp.
class ExpandingFilterBar extends StatelessWidget {
  const ExpandingFilterBar({
    required this.chips,
    this.gap = 0.0,
    this.collapsedWidth = 38.0,
    this.minTapTargetWidth = 48.0,
    super.key,
  });

  final List<FilterChipSpec> chips;
  final double gap;
  final double collapsedWidth;
  final double minTapTargetWidth;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: FilterChips.height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            for (var i = 0; i < chips.length; i++) ...<Widget>[
              if (i > 0 && gap > 0) SizedBox(width: gap),
              chips[i].selected
                  ? Flexible(
                      child: _ExpandingPill(
                        spec: chips[i],
                        collapsedWidth: collapsedWidth,
                        minTapTargetWidth: minTapTargetWidth,
                      ),
                    )
                  : _ExpandingPill(
                      spec: chips[i],
                      collapsedWidth: collapsedWidth,
                      minTapTargetWidth: minTapTargetWidth,
                    ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExpandingPill extends StatelessWidget {
  const _ExpandingPill({
    required this.spec,
    required this.collapsedWidth,
    required this.minTapTargetWidth,
  });

  final FilterChipSpec spec;
  final double collapsedWidth;
  final double minTapTargetWidth;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final selected = spec.selected;
    final foreground = selected ? LiquidGlass.onSolidGold : palette.foreground;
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
              minWidth: minTapTargetWidth,
              minHeight: FilterChips.height,
              maxHeight: FilterChips.height,
            ),
            child: Center(
              widthFactor: 1,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: SizedBox(
                  height: FilterChips.pillHeight,
                  width: selected ? null : collapsedWidth,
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
                          child: Center(
                            widthFactor: 1,
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: selected ? 10 : 0,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (icon != null)
                                    Icon(icon, size: 16, color: foreground),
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
