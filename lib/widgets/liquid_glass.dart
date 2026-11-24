import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../design/app_palette.dart';
import '../design/app_tokens.dart';
import '../provider/app_dependency_provider.dart';
import '../provider/settings_provider.dart';

/// Liquid glass: the redesign's chrome, everywhere on the phone.
///
/// A dark translucent panel that blurs what scrolls behind it, with a
/// soft glow hugging its border and a thin accent hairline — the
/// look of the approved mockups (charcoal + gold). Beta85 put it only on
/// the floating pill chrome (search bar, bottom nav) and bottom sheets;
/// beta86 extends the same panel to chips, cards, buttons, dialogs and
/// the profile avatar, so the whole mobile UI reads as one glass surface.
/// Posters and artwork stay untouched: glass is the chrome around them,
/// never a filter over the art itself.
///
/// Phones that ask for less motion get a solid panel instead of a blur,
/// the same rule the old bottom bar used. Dense scrolling lists use the
/// translucent fill WITHOUT the blur ([LiquidGlass.blur] / [GlassCard.blur])
/// — the same look, no per-frame blur cost on every visible card.
///
/// Beta91 item 6: the blur is LIGHT by standard (see [lightBlurSigma] —
/// anything stronger is clamped to it), and the user can turn the blur
/// off entirely from Settings ("Glassmorphism", on by default). With the
/// toggle off every glass surface keeps its exact shape, tint, border,
/// gloss and shadow and renders as a solid panel instead — no
/// [BackdropFilter] anywhere, so no glass is left behind.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    required this.child,
    this.borderRadius,
    this.blurSigma = 8,
    this.blur = true,
    this.gloss = true,
    this.snowCap = false,
    this.tint,
    this.borderColor,
    this.borderWidth = 1,
    this.padding,
    this.margin,
    super.key,
  });

  /// The light-blur standard (beta91 item 6): the frosted look at a
  /// fraction of a heavy blur's GPU cost, and still clearly frosted
  /// with the tint + border + shadow. Any [blurSigma] above this is
  /// clamped to it in [build], so the 21 call sites that still pass an
  /// explicit 12 render light too without touching their files.
  static const double lightBlurSigma = 8;

  /// The pill shape; pass [BorderRadius.circular] for sheets and cards.
  final BorderRadiusGeometry? borderRadius;

  /// Blur strength; 8 is the light standard (was 20 — heavy, muddy on
  /// busy art and the most GPU-expensive piece of glass). Values above
  /// [lightBlurSigma] are clamped in [build].
  final double blurSigma;

  /// False renders the translucent fill without a [BackdropFilter]:
  /// for dense lists, where blurring every visible card would cost
  /// frames on scroll. The panel still reads as glass.
  final bool blur;

  /// False drops the border glow: the glare is a SOFT reflection that
  /// hugs the whole border (beta95) — a blurred sheen centred on the
  /// border line, fading out with no hard edge, so it never resolves
  /// into a line. It is the same on all four sides, so the top edge
  /// looks exactly like the others: one uniform hairline border, the
  /// glow on it, nothing brighter or different at the top. Beta94's
  /// [TopBorderLightPainter] stroked a crisp 1 dp line along the top
  /// edge — that IS the line Aadil circled in red, so it is deleted,
  /// not moved. Before that, beta93's 2 dp strip sat inside the card
  /// and beta90/92's 18 dp wash read as a band inside the card; all
  /// three are gone. The glare is what makes the surface read as
  /// glass; the line is what ruins it. No card opts out.
  final bool gloss;

  /// True lets Christmas snow settle on this surface's top edge (beta93
  /// item 4): a static wavy drift, drawn instead of the gloss highlight
  /// while snow is active. Opt-in per surface — the nav pill, hero and
  /// details buttons, and large hero cards — never on chips, circles,
  /// dense list cards, sheets or dialogs. Gated on the seasonal snow
  /// state, not on the glass toggle, so caps still show on the solid
  /// panel with glass off; hidden under reduced motion like the overlay.
  final bool snowCap;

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

  /// The accent for glass UI: the theme's primary. With the brand theme
  /// (or a user colour) that IS the gold; with Material 3 dynamic colour
  /// on, it is the dynamic primary — so the glass chrome, selected
  /// states, progress and toggles follow M3 app-wide instead of staying
  /// gold. Callers in UI-accent roles use this, never [gold] directly.
  /// [gold] stays only as the brand constant itself: the dark brand
  /// primary in [AppColor.flixtendedDefault] is this exact value, so in
  /// the brand theme [accentOf] returns it and the brand look is
  /// unchanged by the border fix below.
  static Color accentOf(BuildContext context) =>
      Theme.of(context).colorScheme.primary;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    // Beta91 item 6: the user's glassmorphism toggle. A missing
    // provider (a bare widget test) leaves glass on rather than
    // breaking the screen — the same try/catch default-on pattern the
    // list-detail screen uses for the effects toggle.
    var glassEnabled = true;
    try {
      glassEnabled = context.watch<SettingsProvider>().glassmorphismEnabled;
    } catch (_) {
      glassEnabled = true;
    }
    // Beta93 item 4: snow caps. Same try/catch pattern — a missing
    // provider (a bare widget test) means no caps, never a crash.
    var snowActive = false;
    try {
      snowActive = context.watch<AppDependencyProvider>().showSnowCaps;
    } catch (_) {
      snowActive = false;
    }
    final showCap = snowCap && snowActive && !reduceMotion;
    // Solid whenever there is no blur: reduced motion, or the toggle
    // off. The solid fill is the opaque panel (never translucent), so
    // an off-toggle surface reads as a solid card, not a see-through
    // one — shapes, tint, border, gloss and shadow are untouched.
    final solid = reduceMotion || !glassEnabled;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Beta95: the glare is a soft glow hugging the whole border. It is
    // painted by [BorderGlowPainter]: a blurred stroke around the full
    // rounded rect, centred on the border's centreline, so the top edge
    // is identical to the other three — one uniform hairline border,
    // the glow on it, nothing brighter at the top. The blur is the
    // whole point: a crisp stroke, however placed, reads as a line
    // (beta94's top light was exactly that, and Aadil circled it), so
    // the glow's edge fades out smoothly and it never resolves into a
    // line. When the gloss is off, under reduced motion, or replaced by
    // a snow cap, there is no glow at all.
    final hairlineColor = borderColor ??
        (dark
            ? accentOf(context).withValues(alpha: solid ? 0.35 : 0.28)
            : Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.14));
    final showBorderGlow = gloss && !reduceMotion && !showCap;
    final borderGlowColor =
        Colors.white.withValues(alpha: dark ? 0.35 : 0.42);
    final radius = borderRadius ?? BorderRadius.circular(999);
    final tint = this.tint;
    // The light-blur standard: anything above it is clamped, so the
    // explicit 12s still passed around the app render light too.
    final sigma = blurSigma.clamp(0.0, lightBlurSigma);
    final panel = Container(
      padding: padding,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        // Dark translucent fill: the page shows through faintly, blurred.
        // Light mode: a white frosted fill instead — the dark fill over a
        // light page collapsed to flat grey and killed text contrast
        // (beta89 item 20). Text on glass comes from the palette, which
        // is already brightness-aware, so the fill is what had to change.
        // Glass off: the opaque solid panel, same in both modes.
        color: solid
            ? (dark ? const Color(0xFF17181A) : const Color(0xFFF1F1F3))
            : dark
                ? const Color(0xFF1B1C1E).withValues(alpha: 0.62)
                : Colors.white.withValues(alpha: 0.55),
        border: Border.all(
          // Beta90 item 5: the default dark hairline used to be the
          // hardcoded brand gold, so with M3 monochrome on the
          // non-selected category pills (All / Movies / Series / Live
          // TV / Categories) still carried a gold glow/border while
          // every dynamic-colour surface had moved on. The hairline
          // now comes from [accentOf]: gold in the brand theme (the
          // dark brand primary IS 0xFFC5A577, so the brand look is
          // pixel-identical), the dynamic colour when monochrome is
          // on. Only the colour changes — frost, blur and border stay.
          color: hairlineColor,
          width: borderWidth,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
            blurRadius: dark ? 24 : 16,
            offset: Offset(0, dark ? 8 : 4),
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
          // Beta93 item 4: on a capped surface the snow drift sits on
          // the same top edge while snow is active — it replaces the
          // border glow, so the two never double up.
          if (showCap)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 6,
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: radius,
                  child: const CustomPaint(painter: _SnowCapPainter()),
                ),
              ),
            ),
          child,
          // Beta95: the border glow, painted on top of the content's
          // edge — a blurred stroke around the full rounded rect,
          // centred on the border's centreline. It hugs the border and
          // fades out with no hard edge, so the top reads exactly like
          // the other sides and there is no line anywhere.
          if (showBorderGlow)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: BorderGlowPainter(
                    radius: radius.resolve(Directionality.of(context)),
                    color: borderGlowColor,
                    borderWidth: borderWidth,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    // No blur when reduced motion asks for it, when the caller opted
    // out (dense lists), or when the user turned glassmorphism off —
    // the solid panel above is the whole surface then.
    if (reduceMotion || !blur || !glassEnabled) {
      return ClipRRect(borderRadius: radius, child: panel);
    }
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: panel,
      ),
    );
  }
}

/// The border glow (beta95): a soft reflection hugging a glass
/// surface's whole border — a blurred stroke around the full rounded
/// rect, centred on the border's centreline, fading out with no hard
/// edge. Public so widget tests can read back its [color], [width]
/// and [blurSigma]. It is the glare Aadil asked back (the glass look),
/// and it is deliberately NOT a crisp stroke: beta94's
/// [TopBorderLightPainter] stroked a 1 dp line along the top edge and
/// that line is exactly what he circled in red, so the hard stroke is
/// deleted and the glow takes its place. Because the glow runs around
/// the full perimeter, the top edge looks exactly like the other three
/// sides — one uniform hairline border, the glow on it, nothing
/// brighter or different at the top. Flutter cannot paint a
/// non-uniform [Border] with a [BorderRadius] (it throws at paint
/// time), which is why the glow is a painter rather than a brighter
/// border side.
class BorderGlowPainter extends CustomPainter {
  const BorderGlowPainter({
    required this.radius,
    required this.color,
    required this.borderWidth,
  });

  /// The surface's corner radius, already resolved to a [BorderRadius]
  /// in the build (the painter has no context to resolve a directional
  /// radius with).
  final BorderRadius radius;
  final Color color;

  /// The decoration border's width: the glow stroke is centred on its
  /// centreline, so half the stroke lies over the border and half over
  /// the fill/outside edge — the sheen hugs the border, it is never a
  /// wash inside the card.
  final double borderWidth;

  /// The glow stroke's width before the blur, in dp. Wide enough to
  /// read as a sheen once blurred, narrow enough to stay on the border.
  static const double width = 5;

  /// The blur that makes the glow soft: a Gaussian falloff with no
  /// hard edge anywhere, so the stroke can never resolve into a line.
  static const double blurSigma = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    // [radius] is already resolved in the build (the painter has no
    // context to resolve a directional radius with).
    final outer = radius.toRRect(Offset.zero & size);
    // Centre the stroke on the border line: the decoration border
    // occupies the outer [borderWidth] of the box, so deflating by half
    // the width puts the stroke exactly over it.
    final mid = outer.deflate(borderWidth / 2);
    canvas.drawRRect(
      mid,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, blurSigma),
    );
  }

  @override
  bool shouldRepaint(covariant BorderGlowPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.color != color ||
      oldDelegate.borderWidth != borderWidth;
}

/// A static snow drift on a glass surface's top edge (beta93 item 4):
/// a white cap with a wavy underside, 6 dp tall, clipped to the surface's
/// radius by the caller. Static by design — no ticker, no per-widget
/// animation; it repaints only when the surface rebuilds. The faint
/// blue-grey underside keeps it readable in light mode, where plain white
/// on the light solid panel would vanish.
class _SnowCapPainter extends CustomPainter {
  const _SnowCapPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0);
    // Walk back along the underside with deterministic bumps.
    const steps = 8;
    for (var s = steps; s >= 0; s--) {
      final x = size.width * s / steps;
      final bump = 2.5 + 2.0 * math.sin(s * 2.7 + 1.3);
      path.lineTo(x, bump);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()..color = Colors.white.withValues(alpha: 0.92),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFB9C8D8).withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A floating pill: [LiquidGlass] in the stadium shape, for the search bar
/// and the bottom nav.
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    required this.child,
    this.padding,
    this.margin,
    this.snowCap = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// Beta93 item 4: Christmas snow settles on the pill's top edge.
  final bool snowCap;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        padding: padding,
        margin: margin,
        snowCap: snowCap,
        child: child,
      );
}

/// The glass skin for a bottom sheet: rounded top corners, the same dark
/// translucent fill and border glow. Used by [showAppSheet] and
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
    this.blurSigma = 6,
    this.blur = true,
    this.gloss = true,
    this.snowCap = false,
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

  /// False drops the border glow (beta95): the soft reflection hugging
  /// the whole border — never a line, never inside the card — so no
  /// card needs to opt out.
  final bool gloss;

  /// Beta93 item 4: Christmas snow settles on this card's top edge.
  /// Opt-in — large hero cards only, never dense list cards.
  final bool snowCap;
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
        gloss: gloss,
        snowCap: snowCap,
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
/// readable: an accent-tinted glass with a stronger accent edge, and the
/// caller's text in the accent to match — the accent (beta90 item 5), so
/// a non-selected chip's hairline and a selected chip's tint both follow
/// M3 monochrome instead of staying gold.
class GlassChip extends StatelessWidget {
  const GlassChip({
    required this.child,
    this.selected = false,
    this.blurSigma = 6,
    this.blur = true,
    super.key,
  });

  final Widget child;

  /// A selected chip: accent-tinted glass, stronger accent edge.
  final bool selected;
  final double blurSigma;
  final bool blur;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        blurSigma: blurSigma,
        blur: blur,
        tint: selected
            ? LiquidGlass.accentOf(context).withValues(alpha: 0.22)
            : null,
        borderColor: selected
            ? LiquidGlass.accentOf(context).withValues(alpha: 0.6)
            : null,
        child: child,
      );
}

/// A round glass button, 48 dp across by default: the back and refresh
/// buttons from Live TV, reused wherever a screen needs a floating
/// circular action. The icon is centred in the circle; a null [onPressed]
/// dims it instead of changing its shape.
class GlassRoundButton extends StatelessWidget {
  const GlassRoundButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 48,
    this.iconSize = 20,
    this.iconColor,
    super.key,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final enabled = onPressed != null;
    // Beta92 item 2: with glass off in light mode the circle is an opaque
    // near-white panel, so a white (or near-white) icon — the sync
    // screen's delete button over a poster, the ad overlay's close button
    // over video — vanishes on it. A light icon falls back to the page ink
    // there; any darker caller colour is kept. A missing provider (a bare
    // widget test) leaves glass on — the same try/catch default-on pattern
    // LiquidGlass uses.
    var glassEnabled = true;
    try {
      glassEnabled = context.watch<SettingsProvider>().glassmorphismEnabled;
    } catch (_) {
      glassEnabled = true;
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final requestedIconColor = iconColor ?? palette.foreground;
    final resolvedIconColor =
        !glassEnabled && !dark && requestedIconColor.computeLuminance() > 0.6
            ? palette.foreground
            : requestedIconColor;
    // The tap target never drops below the 48 dp Android floor, even
    // when the visual circle is smaller — beta89 headers and episode
    // rows use 40 dp circles (36 dp in one toolbar). The glass circle
    // stays [size]; only the hit area grows, the same rule IconButton
    // enforces with its min constraints.
    final hitSize = size < 48 ? 48.0 : size;
    final button = SizedBox.square(
      dimension: hitSize,
      child: Center(
        child: SizedBox.square(
          dimension: size,
          child: LiquidGlass(
            borderRadius: BorderRadius.circular(999),
            blurSigma: 6,
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled ? onPressed : null,
                child: Center(
                  child: Icon(
                    icon,
                    size: iconSize,
                    color: resolvedIconColor,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final faded = AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .45,
      child: button,
    );
    final tooltip = this.tooltip;
    if (tooltip == null) return faded;
    return Tooltip(message: tooltip, child: faded);
  }
}

/// The back arrow as a round glass button, for a [PageAppBar]'s leading
/// slot: `leading: Navigator.of(context).canPop() ? const
/// GlassBackButton() : null`. It pops the current route by default.
/// [size] is the circle's diameter (48 by default; beta89 shrinks the
/// menu-screen header circles to 40).
class GlassBackButton extends StatelessWidget {
  const GlassBackButton({this.onPressed, this.size = 48, super.key});

  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => Center(
        child: GlassRoundButton(
          icon: PhosphorIcons.arrowLeft(),
          size: size,
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
        ),
      );
}

/// A grouped section card WITHOUT glass (beta89): Settings, About and
/// Downloads keep their grouping/sectioning, but the glass comes off the
/// big group cards — glass on a big grouped card loses the glassmorphic
/// look — and moves to the header instead ([GlassHeaderRow]). Plain
/// surface fill + hairline border, same corner radius as [GlassCard].
class PlainGroupCard extends StatelessWidget {
  const PlainGroupCard({
    required this.child,
    this.borderRadius,
    this.padding,
    this.margin,
    super.key,
  });

  final Widget child;
  final BorderRadiusGeometry? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: padding,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: borderRadius ?? BorderRadius.circular(12),
        color: palette.surface,
        border: Border.all(color: palette.hairline, width: 1),
      ),
      child: child,
    );
  }
}

/// The header model (beta89, the "Telegram model"): three SEPARATE pills,
/// never one combined pill — (1) the back button's own round glass
/// circle, (2) the title's own centered glass pill, (3) the right-side
/// action's own pill. NO-RIGHT-ACTION VARIANT (Aadil, Nov 24 16:26 IST,
/// Telegram screenshot): when there is no trailing action the title pill
/// STRETCHES to fill the remaining width to the right edge (like the
/// "Mute" pill at the bottom of that screenshot) — no balancing spacer.
/// The title pill may be a bit bigger than the circles; [subtitle]
/// renders a small-caps line above the title (Discover results).
class GlassHeaderRow extends StatelessWidget {
  const GlassHeaderRow({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.buttonSize = 40,
    this.titleHeight = 48,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final double buttonSize;
  final double titleHeight;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final subtitle = this.subtitle;
    return Row(
      children: <Widget>[
        leading ??
            GlassBackButton(size: buttonSize),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: titleHeight,
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 6,
              child: Center(
                child: subtitle == null
                    ? Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AppType.semiBold,
                          fontSize: 17,
                          height: 1.2,
                          color: palette.foreground,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AppType.semiBold,
                              fontSize: 10,
                              letterSpacing: 1.6,
                              height: 1.2,
                              color: palette.mutedText,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AppType.semiBold,
                              fontSize: 16,
                              height: 1.2,
                              color: palette.foreground,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        // No trailing action → no balancing spacer: the title pill
        // stretches to the right edge (Telegram "Mute" pill model).
        if (trailing != null) ...[
          const SizedBox(width: 10),
          trailing!,
        ],
      ],
    );
  }
}

/// A full-width-able glass pill button: the frosted stadium button that
/// replaces the old solid white primary buttons (Confirm, Login, Sign
/// Up). The label and icon stay centred; [primary] marks the main action
/// with a gold tint and a stronger gold edge, [destructive] with the
/// error colour instead. A [GlassPillButton] never combines the two.
class GlassPillButton extends StatelessWidget {
  const GlassPillButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.destructive = false,
    this.busy = false,
    this.height = 48,
    this.snowCap = false,
    super.key,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool destructive;
  final bool busy;
  final double height;

  /// Beta93 item 4: Christmas snow settles on this button's top edge.
  final bool snowCap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final foreground = destructive ? error : palette.foreground;
    final enabled = onPressed != null && !busy;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .45,
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(999),
        blurSigma: 6,
        snowCap: snowCap,
        tint: primary
            ? LiquidGlass.accentOf(context).withValues(alpha: 0.22)
            : destructive
                ? error.withValues(alpha: 0.14)
                : null,
        borderColor: primary
            ? LiquidGlass.accentOf(context).withValues(alpha: 0.5)
            : destructive
                ? error.withValues(alpha: 0.5)
                : null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            splashColor: foreground.withValues(alpha: .12),
            highlightColor: foreground.withValues(alpha: .06),
            child: Container(
              constraints: BoxConstraints(minHeight: height),
              alignment: Alignment.center,
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 16, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (busy)
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    )
                  else if (icon != null)
                    Icon(icon, size: 20, color: foreground),
                  if (busy || icon != null) const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: AppType.semiBold,
                        fontSize: 15,
                        height: 1.2,
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks before doing something, as a glass dialog: the same title, message
/// and two pills as [showConfirmDialog] (page_kit), but the card is glass
/// and both actions are glass pills — Cancel plain, Confirm gold-tinted
/// (or error-tinted when [destructive]). True when confirmed, false when
/// cancelled, null when dismissed. Used by the screens the beta88 glass
/// round owns; [showConfirmDialog] itself lives in page_kit, outside
/// that round's files.
Future<bool?> showGlassConfirmDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? message,
  String? cancelLabel,
  IconData? icon,
  bool destructive = false,
  bool barrierDismissible = true,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) {
      final palette = AppPalette.of(dialogContext);
      final colors = Theme.of(dialogContext).colorScheme;
      final iconData = icon;
      return Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.hero),
        ),
        child: GlassCard(
          borderRadius: BorderRadius.circular(AppRadii.hero),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                AppSpace.xxl,
                AppSpace.xl,
                AppSpace.xl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (iconData != null) ...<Widget>[
                    SizedBox.square(
                      dimension: 44,
                      child: LiquidGlass(
                        borderRadius: BorderRadius.circular(999),
                        blur: false,
                        tint: destructive
                            ? colors.error.withValues(alpha: .12)
                            : null,
                        child: Center(
                          child: Icon(
                            iconData,
                            size: 22,
                            color:
                                destructive ? colors.error : palette.foreground,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.lg),
                  ],
                  Text(
                    title,
                    style: AppType.sectionHeader.copyWith(
                      fontFamily: AppType.bold,
                      color: palette.foreground,
                    ),
                  ),
                  if (message != null) ...<Widget>[
                    const SizedBox(height: AppSpace.sm),
                    Text(
                      message,
                      style: AppType.body.copyWith(color: palette.mutedText),
                    ),
                  ],
                  const SizedBox(height: AppSpace.xxl),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: GlassPillButton(
                          label: cancelLabel ?? tr('cancel'),
                          onPressed: () => Navigator.pop(dialogContext, false),
                        ),
                      ),
                      const SizedBox(width: AppSpace.md),
                      Expanded(
                        child: GlassPillButton(
                          label: confirmLabel,
                          primary: !destructive,
                          destructive: destructive,
                          onPressed: () => Navigator.pop(dialogContext, true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The glass skin for an account text field (email, password, name…): a
/// translucent fill with a gold hairline, a stronger gold edge while
/// focused, and the error colour on a failed validation. It overrides the
/// theme's flat filled rectangle; the icon colours and text styles still
/// come from the theme.
InputDecoration glassFieldDecoration(
  BuildContext context, {
  String? labelText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  int? errorMaxLines,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  const radius = BorderRadius.all(Radius.circular(16));
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  final error = Theme.of(context).colorScheme.error;
  final hairline =
      LiquidGlass.accentOf(context).withValues(alpha: dark ? 0.28 : 0.35);
  return InputDecoration(
    labelText: labelText,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    errorMaxLines: errorMaxLines,
    filled: true,
    fillColor: dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.white.withValues(alpha: 0.6),
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    border: border(hairline),
    enabledBorder: border(hairline),
    focusedBorder: border(LiquidGlass.accentOf(context).withValues(alpha: 0.65), 1.5),
    errorBorder: border(error),
    focusedErrorBorder: border(error, 1.5),
    disabledBorder:
        border(LiquidGlass.accentOf(context).withValues(alpha: 0.18)),
  );
}
