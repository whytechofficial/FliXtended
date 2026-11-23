import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Liquid glass: the beta85 redesign's chrome.
///
/// A dark translucent panel that blurs what scrolls behind it, with a
/// glossy highlight along its top edge and a thin gold hairline — the look
/// of the approved mockups (charcoal + gold, floating pill search bar and
/// pill bottom nav).
///
/// Glass is ONLY for the floating pill chrome (search bar, bottom nav) and
/// bottom sheets. Cards, posters and rows stay solid: glass everywhere
/// would fight the artwork and cost frames on every scroll. Text on glass
/// stays readable because the fill is dark and the blur is strong.
///
/// Phones that ask for less motion get a solid panel instead of a blur,
/// the same rule the old bottom bar used.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    required this.child,
    this.borderRadius,
    this.blurSigma = 20,
    this.padding,
    this.margin,
    super.key,
  });

  /// The pill shape; pass [BorderRadius.circular] for sheets.
  final BorderRadiusGeometry? borderRadius;

  /// Blur strength; 20 matches the old bar and keeps text readable.
  final double blurSigma;

  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Widget child;

  static const Color gold = Color(0xFFC5A577);

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final radius = borderRadius ?? BorderRadius.circular(999);
    final panel = Container(
      padding: padding,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        // Dark translucent fill: the page shows through faintly, blurred.
        color: reduceMotion
            ? const Color(0xFF17181A)
            : const Color(0xFF1B1C1E).withValues(alpha: 0.62),
        border: Border.all(
          color: gold.withValues(alpha: reduceMotion ? 0.35 : 0.28),
          width: 1,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      // Glossy highlight along the top edge: a soft white wash that
      // fades out a few pixels down, the liquid-glass sheen.
      child: Stack(
        children: <Widget>[
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 18,
            child: ClipRRect(
              borderRadius: radius,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Colors.white.withValues(alpha: reduceMotion ? 0 : 0.10),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
    if (reduceMotion) return ClipRRect(borderRadius: radius, child: panel);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: panel,
      ),
    );
  }
}

/// A floating pill: [LiquidGlass] in the stadium shape, for the search bar
/// and the bottom nav.
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    required this.child,
    this.padding,
    this.margin,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        padding: padding,
        margin: margin,
        child: child,
      );
}

/// The glass skin for a bottom sheet: rounded top corners, the same dark
/// translucent fill and top highlight. Used by [showAppSheet] and
/// [showPlayerSheet] — the sheet itself is shown with a transparent
/// background so the page blurs through the glass.
class LiquidGlassSheet extends StatelessWidget {
  const LiquidGlassSheet({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(16)),
        child: child,
      );
}
