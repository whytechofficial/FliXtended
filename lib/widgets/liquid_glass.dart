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
/// faint neutral hairline and a soft drop shadow — the look of the
/// approved mockups (charcoal + gold), retuned in beta96 to the
/// Instagram/Telegram model: the glass look comes 100% from the
/// translucent fill + the backdrop blur of the content behind, never
/// from a painted highlight. Beta95's soft border glow read on-device
/// as a bright RING around every surface — Aadil: "it made everything
/// worse" — so the glow is deleted entirely in beta96,
/// and so is every earlier painted highlight: beta94's crisp top light
/// (the line he circled in red), beta93's 2 dp strip inside the card,
/// beta90/92's 18 dp wash. There is no glare, no reflection, no ring,
/// no top light, no strip and no wash anywhere: the border is one plain
/// uniform hairline on all four sides, and the edge is defined only by
/// the fill difference, the faint hairline and the shadow. Selected
/// states are soft translucent-fill capsules, never strokes.
///
/// Phones that ask for less motion get a solid panel instead of a blur,
/// the same rule the old bottom bar used. Dense scrolling lists use the
/// translucent fill WITHOUT the blur ([LiquidGlass.blur] / [GlassCard.blur])
/// — the same look, no per-frame blur cost on every visible card.
///
/// Beta91 item 6: the blur is LIGHT by standard (see [lightBlurSigma] —
/// anything stronger is clamped to it), and the user can turn the blur
/// off entirely from Settings ("Glassmorphism", on by default). With the
/// toggle off every glass surface keeps its exact shape, tint, border
/// and shadow and renders as a solid panel instead — no
/// [BackdropFilter] anywhere, so no glass is left behind.
///
/// Beta104 (Aadil, Nov 26, refined the same morning): the beta100
/// shared blur read as one huge pill across the player controls, and
/// the blur cost frames on the home screen too, on his phone and a
/// friend's. The split he settled on: the PLAYER gets zero blur — no
/// frosted glass, no gaussian blur, just the glass look (translucent
/// fill + hairline, sheen as-is) so nothing blurs over the video. The
/// HOME SCREEN keeps a light blur, sigma 6 — a touch down from the
/// 7–8 it was (Aadil, Nov 26: "bring it a little further down"). Everywhere
/// else the blur drops much more, to the light standard ([lightBlurSigma], 3). Lowering sigma
/// alone does not fix frame drops — the filter still samples the
/// backdrop — so the costly filters go where they cost the most, and
/// what is left is a whisper of frost. The dark tint is gone too:
/// pills are a light, near-clear fill now, not dark smoke.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    required this.child,
    this.borderRadius,
    this.blurSigma = 8,
    this.maxSigma = lightBlurSigma,
    this.blur = true,
    this.solid = false,
    this.snowCap = false,
    this.tint,
    this.borderColor,
    this.borderWidth = 1,
    this.padding,
    this.margin,
    super.key,
  });

  /// The light-blur standard (beta91 item 6, retuned beta104: 8 → 3):
  /// a whisper of frost, a fraction of a heavy blur's GPU cost, and
  /// still frosted with the tint + border + shadow. Any [blurSigma]
  /// above this is clamped to it in [build], so the 21 call sites that
  /// still pass an explicit 12 render light too without touching their
  /// files. The home screen is the exception — it keeps its light blur
  /// at [homeBlurSigma] (Aadil, Nov 26: "eight or seven, something
  /// like that"), so home surfaces pass [maxSigma] to opt out of this
  /// clamp instead of passing [blur] false.
  static const double lightBlurSigma = 3;

  /// The home-screen blur (beta104): the home screen keeps a light
  /// blur at sigma 6 — a touch down from the 7–8 it was (Aadil, Nov 26:
  /// "bring it a little further down") — while the rest of the app
  /// drops to [lightBlurSigma]. Home surfaces (hero header, section
  /// "See all" pills) pass this as [maxSigma]. The bottom nav pill
  /// used to; since beta106 it is solid, no blur at all.
  static const double homeBlurSigma = 6;

  /// The pill shape; pass [BorderRadius.circular] for sheets and cards.
  final BorderRadiusGeometry? borderRadius;

  /// Blur strength; 3 is the light standard (beta104 — was 8, was 20
  /// before that). Values above [maxSigma] are clamped in [build].
  final double blurSigma;

  /// The ceiling [blurSigma] is clamped to in [build]. Defaults to
  /// [lightBlurSigma]; home surfaces pass [homeBlurSigma] so the home
  /// screen keeps its light blur while the rest of the app drops to 3.
  final double maxSigma;

  /// False renders the translucent fill without a [BackdropFilter]:
  /// for dense lists, where blurring every visible card would cost
  /// frames on scroll. The panel still reads as glass.
  final bool blur;

  /// True renders the opaque solid panel and never a [BackdropFilter],
  /// whatever the glass toggle says: for surfaces that must be solid,
  /// like the bottom nav pill (beta106 — Aadil: "we don't need blur
  /// on the pill... that's the whole point we have to lose the blur").
  /// The shape, hairline, shadow and snow cap are untouched; only the
  /// see-through fill and the filter go.
  final bool solid;

  /// True lets Christmas snow settle on this surface's top edge (beta93
  /// item 4): a static wavy drift, drawn on the top edge while snow is
  /// active. Opt-in per surface — the nav pill, hero and
  /// details buttons, and large hero cards — never on chips, circles,
  /// dense list cards, sheets or dialogs. Gated on the seasonal snow
  /// state, not on the glass toggle, so caps still show on the solid
  /// panel with glass off; hidden under reduced motion like the overlay.
  final bool snowCap;

  /// A wash over the fill, under the content: a gold tint marks a selected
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

  /// The shared SOLID gold for the hero's primary button and the nav
  /// bar's selected capsule (beta106): one gold for both, in both
  /// themes, derived from the theme accent — the accent's own hue,
  /// lifted to the vivid mid-tone the icon golds (#E8C15A / #D4AF37 /
  /// #B08A2E) live at. The accent's own tones don't read as gold: the
  /// light primary is a dark bronze (#7E570E) and primaryContainer a
  /// pale beige (#FFDDAF), so the Resume button came out brown and the
  /// nav capsule beige against the selected "All" pill's gold — the
  /// same gold, at a glance, is what this restores. A near-grey accent
  /// (Material 3 monochrome) stays grey: forcing saturation onto it
  /// would invent a colour the theme doesn't have, and under
  /// monochrome nothing gold survives by design (beta91 item 4a).
  static Color solidGoldOf(BuildContext context) {
    final hsl = HSLColor.fromColor(accentOf(context));
    if (hsl.saturation < 0.12) return accentOf(context);
    return HSLColor.fromAHSL(1, hsl.hue, 0.68, 0.55).toColor();
  }

  /// What sits on [solidGoldOf]: black in both themes — the gold's
  /// luminance (~0.42) reads dark text at about 9:1.
  static const Color onSolidGold = Color(0xFF000000);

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
    // one — shapes, tint, border and shadow are untouched. A caller
    // that passes [solid] gets the same opaque panel whatever the
    // toggle says (beta106: the nav pill).
    final solid = reduceMotion || !glassEnabled || this.solid;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Beta96: the hairline is faint and NEUTRAL — white at 0.14 in
    // dark mode, onSurface at 0.14 in light mode — so the edge is
    // defined only by the fill difference and the barely-visible line,
    // exactly like Instagram's floating nav pill. It used to be the
    // accent at 0.28 in dark mode (beta90 item 5, M3 monochrome); the
    // accent now lives only in selected-state fills and text, never in
    // the border. The solid panel gets a touch more (0.18) so the edge
    // still reads on the opaque fill.
    final hairlineColor = borderColor ??
        (dark
            ? Colors.white.withValues(alpha: solid ? 0.18 : 0.14)
            : Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.14));
    final radius = borderRadius ?? BorderRadius.circular(999);
    final tint = this.tint;
    // The blur ceiling: anything above [maxSigma] is clamped, so the
    // explicit 12s still passed around the app render at the standard
    // for their surface (3 elsewhere, 8 on the home screen).
    final sigma = blurSigma.clamp(0.0, maxSigma);
    final panel = Container(
      padding: padding,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        // Beta104: no dark tint any more. The fill is a light, near-clear
        // frost in both modes — the page shows through almost untouched,
        // the edge carried by the hairline and the shadow. It used to be
        // a dark translucent smoke in dark mode (0xFF1B1C1E at 0.62) and
        // white at 0.55 in light mode; the dark smoke is gone (Aadil,
        // Nov 26), the light fill kept. Glass off: the opaque solid
        // panel, same in both modes.
        color: solid
            ? (dark ? const Color(0xFF17181A) : const Color(0xFFF1F1F3))
            : dark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.55),
        border: Border.all(
          // Beta96: the default hairline is faint and neutral (see
          // [hairlineColor] above) — the Instagram model: the edge is
          // defined by the fill difference and a barely-visible line,
          // never by a bright or accent stroke. It used to be the
          // accent at 0.28 in dark mode (beta90 item 5, M3
          // monochrome); the accent now lives only in selected-state
          // fills and text. Callers that pass [borderColor] keep
          // their own edge — primary actions and semantic markers
          // (today, active) only.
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
          // over the fill, under the content.
          if (tint != null)
            Positioned.fill(
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(color: tint),
              ),
            ),
          // Beta93 item 4: on a capped surface the snow drift sits on
          // the top edge while snow is active. With beta95's border
          // glow deleted (beta96), the cap is the only painted
          // top-edge decoration, and only while snow is active.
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
        ],
      ),
    );
    // No blur when reduced motion asks for it, when the caller opted
    // out (dense lists), when the user turned glassmorphism off, or
    // when the caller asked for a solid panel — the solid panel above
    // is the whole surface then.
    // Beta96: no stacked blurs — if an ancestor glass surface is
    // already filtering the backdrop, this one renders its translucent
    // fill only: the outer blur already covers what is behind it, so
    // a second filter would only cost GPU for nothing (a dialog's
    // glass card + its glass pill buttons used to stack three
    // BackdropFilters). The scope is provided only by a surface that
    // actually filters, so a blur:false container never suppresses an
    // inner surface's own blur.
    if (reduceMotion || !blur || !glassEnabled || solid ||
        _GlassBlurScope.of(context)) {
      return ClipRRect(borderRadius: radius, child: panel);
    }
    return ClipRRect(
      borderRadius: radius,
      child: _GlassBlurScope(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: panel,
        ),
      ),
    );
  }
}

/// Whether an ancestor glass surface is already blurring the backdrop
/// (beta96, performance): nested glass never stacks [BackdropFilter]s.
/// The outer blur already covers the backdrop, so an inner surface
/// renders its translucent fill only — exactly like Instagram's
/// selected capsule inside the nav pill, which is a translucent fill
/// with no extra blur. The scope is provided only by a surface that
/// actually applies a filter (see [LiquidGlass.build]), never by a
/// solid or blur:false surface.
class _GlassBlurScope extends InheritedWidget {
  const _GlassBlurScope({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassBlurScope>() != null;

  @override
  bool updateShouldNotify(covariant _GlassBlurScope oldWidget) => false;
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
    this.blur = true,
    this.solid = false,
    this.maxSigma = LiquidGlass.lightBlurSigma,
    this.snowCap = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// False renders the translucent fill without a [BackdropFilter]:
  /// for pills floating over scrolling content, where a blur would
  /// re-sample the backdrop on every scroll frame.
  final bool blur;

  /// True renders the opaque solid panel, never a [BackdropFilter]:
  /// the bottom nav pill passes it (beta106 — the nav panel loses
  /// its blur entirely, Aadil: "we don't need blur on the pill").
  final bool solid;

  /// The ceiling [blurSigma] is clamped to — see [LiquidGlass.maxSigma].
  /// Home surfaces pass [LiquidGlass.homeBlurSigma].
  final double maxSigma;

  /// Beta93 item 4: Christmas snow settles on the pill's top edge.
  final bool snowCap;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        padding: padding,
        margin: margin,
        blur: blur,
        solid: solid,
        maxSigma: maxSigma,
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
/// readable: an accent-tinted glass capsule — the tint fill only, never
/// a stronger edge (beta96: selected states are soft translucent-fill
/// capsules, never strokes, so the border stays the faint neutral
/// hairline). The caller's text in the accent matches the tint — the
/// accent (beta90 item 5), so a selected chip's fill and text both
/// follow M3 monochrome instead of staying gold.
class GlassChip extends StatelessWidget {
  const GlassChip({
    required this.child,
    this.selected = false,
    this.blurSigma = 6,
    this.blur = true,
    super.key,
  });

  final Widget child;

  /// A selected chip: an accent-tinted glass capsule, fill only.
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
