import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Liquid glass: the redesign's chrome, everywhere on the phone.
///
/// A dark translucent panel that blurs what scrolls behind it, with a
/// glossy highlight along its top edge and a thin gold hairline — the look
/// of the approved mockups (charcoal + gold). Beta85 put it only on the
/// floating pill chrome (search bar, bottom nav) and bottom sheets; beta86
/// extends the same panel to chips, cards, buttons, dialogs and the
/// profile avatar, so the whole mobile UI reads as one glass surface.
/// Posters and artwork stay untouched: glass is the chrome around them,
/// never a filter over the art itself.
///
/// Phones that ask for less motion get a solid panel instead of a blur,
/// the same rule the old bottom bar used. Dense scrolling lists use the
/// translucent fill WITHOUT the blur ([LiquidGlass.blur] / [GlassCard.blur])
/// — the same look, no per-frame blur cost on every visible card.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    required this.child,
    this.borderRadius,
    this.blurSigma = 20,
    this.blur = true,
    this.tint,
    this.borderColor,
    this.borderWidth = 1,
    this.padding,
    this.margin,
    super.key,
  });

  /// The pill shape; pass [BorderRadius.circular] for sheets and cards.
  final BorderRadiusGeometry? borderRadius;

  /// Blur strength; 20 matches the old bar and keeps text readable.
  final double blurSigma;

  /// False renders the translucent fill without a [BackdropFilter]:
  /// for dense lists, where blurring every visible card would cost
  /// frames on scroll. The panel still reads as glass.
  final bool blur;

  /// A wash over the fill, under the gloss: a gold tint marks a selected
  /// chip or a primary button, a white wash a primary button on artwork.
  final Color? tint;

  /// The hairline's colour; a selected chip or a highlighted card passes
  /// a stronger gold (or the text colour for a linked channel).
  final Color? borderColor;

  /// The hairline's width; a highlighted card passes 1.5.
  final double borderWidth;

  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Widget child;

  static const Color gold = Color(0xFFC5A577);

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final radius = borderRadius ?? BorderRadius.circular(999);
    final tint = this.tint;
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
          color:
              borderColor ?? gold.withValues(alpha: reduceMotion ? 0.35 : 0.28),
          width: borderWidth,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: <Widget>[
          // A selected chip's gold wash, or a primary button's tint:
          // over the fill, under the gloss and the content.
          if (tint != null)
            Positioned.fill(
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(color: tint),
              ),
            ),
          // Glossy highlight along the top edge: a soft white wash that
          // fades out a few pixels down, the liquid-glass sheen.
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
    if (reduceMotion || !blur) {
      return ClipRRect(borderRadius: radius, child: panel);
    }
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
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        child: child,
      );
}

/// A glass card: [LiquidGlass] with a card's corner radius and a lighter
/// blur, for the chrome around/below posters and for tiles, dialogs and
/// settings groups. The artwork itself is never glassed.
///
/// Cards in a scrolling list pass [blur] false: every visible card would
/// otherwise blur on every frame of the scroll, so dense rows keep the
/// translucent fill, the gold edge and the sheen without the blur cost.
class GlassCard extends StatelessWidget {
  const GlassCard({
    required this.child,
    this.borderRadius,
    this.blurSigma = 12,
    this.blur = true,
    this.tint,
    this.borderColor,
    this.borderWidth = 1,
    this.padding,
    this.margin,
    super.key,
  });

  final Widget child;

  /// A card's corners; 12 by default, pass the surface's own radius
  /// (6 for a poster card, 10 for a hero-sized card) to match it.
  final BorderRadiusGeometry? borderRadius;
  final double blurSigma;
  final bool blur;
  final Color? tint;
  final Color? borderColor;
  final double borderWidth;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        borderRadius: borderRadius ?? BorderRadius.circular(12),
        blurSigma: blurSigma,
        blur: blur,
        tint: tint,
        borderColor: borderColor,
        borderWidth: borderWidth,
        padding: padding,
        margin: margin,
        child: child,
      );
}

/// A glass chip: [LiquidGlass] in the pill shape at chip blur, for filter
/// chips, toggle pills and other small pills. Selected stays clearly
/// readable: a gold-tinted glass with a stronger gold edge, and the
/// caller's text in gold to match.
class GlassChip extends StatelessWidget {
  const GlassChip({
    required this.child,
    this.selected = false,
    this.blurSigma = 12,
    this.blur = true,
    super.key,
  });

  final Widget child;

  /// A selected chip: gold-tinted glass, stronger gold edge.
  final bool selected;
  final double blurSigma;
  final bool blur;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        blurSigma: blurSigma,
        blur: blur,
        tint: selected ? LiquidGlass.gold.withValues(alpha: 0.22) : null,
        borderColor: selected ? LiquidGlass.gold.withValues(alpha: 0.6) : null,
        child: child,
      );
}
