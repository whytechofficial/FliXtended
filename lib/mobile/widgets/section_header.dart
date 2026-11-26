import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';

/// A row's title, with "See all ›" at the end when there is more to see.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    required this.title,
    this.onSeeAll,
    this.kicker,
    super.key,
  });

  final String title;

  /// A small label over the title, such as which kind a genre row is.
  final String? kicker;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final onSeeAll = this.onSeeAll;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        gutter,
        0,
        onSeeAll == null ? gutter : gutter - 8,
        AppSpace.headerGap,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (kicker case final kicker?)
                    Text(
                      kicker.toUpperCase(),
                      style: AppType.kicker.copyWith(
                        color: palette.mutedText,
                        fontSize: 10,
                      ),
                    ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Beta90 items 15/18: "See all" is a glass pill, not bare text.
          // Beta104 (corrected, then lowered again): the home screen
          // KEEPS its light blur — Aadil, Nov 26: first "eight or
          // seven", then "bring it a little further down". The section
          // headers are home-screen surfaces, so they opt out of the
          // light standard's clamp and blur at the home standard (6 —
          // the explicit 12 clamps to 6).
          if (onSeeAll != null)
            LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 12,
              maxSigma: LiquidGlass.homeBlurSigma,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onSeeAll,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          tr('see_all'),
                          style: AppType.metadata.copyWith(
                            color: palette.foreground,
                            fontFamily: AppType.semiBold,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Directionality.of(context) == TextDirection.rtl
                              ? PhosphorIcons.caretLeft()
                              : PhosphorIcons.caretRight(),
                          size: 14,
                          color: palette.foreground,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
