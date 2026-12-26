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
/// Beta107 (Aadil, Nov 26, "make the app look like the modern Material
/// D3 model... let the Material D3 completely take over the app"): the
/// app is Material 3 now — flat tonal surfaces, NO glass blur and NO
/// glass fill anywhere — EXCEPT the surfaces that opt in with [glass]:
/// the hero Play button (liquid-glass blur over the artwork), the
/// details action chips, and the player controls (fork). Everything
/// else renders as a flat opaque M3 tonal surface
/// ([ColorScheme.surfaceContainer]) with no blur, no translucent fill,
/// no hairline and no shadow. A [tint] wash still applies over the
/// flat fill (a selected chip's accent tint), and a caller-passed
/// [borderColor] still draws its edge (a primary button's gold edge);
/// the snow cap still settles on capped surfaces. The [solid] panel
/// (the bottom nav pill, beta106) keeps its exact opaque colours,
/// hairline and shadow.
///
/// Beta108 item 2 (Aadil, Nov 26, "Material D3 first, then we will
/// add blur into it"): the order is M3 first, blur as a layer on top.
/// Glass appears ONLY when the glassmorphism toggle is on — a glass
/// surface with the toggle off falls back to the flat panel (see
/// [glass]) — and the toggle ships OFF by default, so a fresh install
/// is plain M3 and blur is the individual user's choice. The player
/// is exempt from the toggle the other way: its blur is gone
/// entirely, toggle on or off (beta108 item 4, fork). Selected pills
/// are the frosted accent with the toggle on (beta119: the solid
/// accent at 0.70, [selectedFillOf], with the pill blur — so the blur
/// shows through the tint) and solid gold with it off (see
/// [GlassChip]); unselected pills are the background's own colour
/// family, a step lighter (see [AppColor.flixtendedDefault]).
///
/// Before beta107 this widget was glass by default (the Instagram/
/// Telegram model: translucent fill + backdrop blur + faint neutral
/// hairline + soft shadow, beta96; light blur sigma 3, home sigma 6,
/// beta104). That model is gone app-wide by his call — the glass look
/// survives only where he circled it, and only with the toggle on.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    required this.child,
    this.borderRadius,
    this.blurSigma = 8,
    this.maxSigma = lightBlurSigma,
    this.blur = true,
    this.solid = false,
    this.glass = false,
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

  /// The pill blur (beta115, reduced in beta121): the Android 17
  /// frosted-glass strength — "not too heavy, but a bit heavy" (Aadil,
  /// Nov 27). Every pill in the app blurs at this sigma when the glass
  /// toggle is on: the background behind the pill is clearly blurred but
  /// still readable, the way the frosted Search pill, dock and recents
  /// pills look on his Android 17 home screen. Beta121 cut it 12 → 8:
  /// sigma 12 was too laggy on his phone ("too laggy" with blur on,
  /// "smooth like butter" with it off, Nov 27) — weaker, not gone.
  /// Stronger than the old 3–6 split — the old split is superseded for
  /// pills. Pill widgets pass this as [maxSigma]; the player keeps zero
  /// blur (beta115 item 3 — nothing in the player opts into this).
  static const double pillBlurSigma = 8;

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

  /// Beta107: opt IN to liquid glass — the translucent fill +
  /// [BackdropFilter] + faint neutral hairline + soft shadow. False
  /// (the default) renders the flat opaque M3 tonal surface instead:
  /// no blur, no translucent fill, no hairline, no shadow. Only the
  /// surfaces Aadil circled pass true: the hero Play button, the
  /// details action chips, and (in the fork) the player controls.
  /// Glass still honours the glassmorphism toggle and reduced motion:
  /// with either off, even a glass surface falls back to the flat
  /// panel. [blur] false keeps the translucent fill without the
  /// filter, for dense lists; it only matters when [glass] is true.
  final bool glass;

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

  static const Color gold = Color(0xFFD89838);

  /// The accent for glass UI: the theme's primary. With the brand theme
  /// (or a user colour) that IS the gold; with Material 3 dynamic colour
  /// on, it is the dynamic primary — so the glass chrome, selected
  /// states, progress and toggles follow M3 app-wide instead of staying
  /// gold. Callers in UI-accent roles use this, never [gold] directly.
  /// [gold] stays only as the brand constant itself: the brand primary
  /// in [AppColor.flixtendedDefault] is this exact value in both
  /// themes, so in the brand theme [accentOf] returns it and the brand
  /// look is unchanged by the border fix below.
  static Color accentOf(BuildContext context) =>
      Theme.of(context).colorScheme.primary;

  /// The shared SOLID gold for the hero's primary button and the nav
  /// bar's selected capsule (beta106): one gold for both, in both
  /// themes, derived from the theme accent — the accent's own hue, at
  /// the vivid mid-tone the title gold lives at. Beta107: the mid-tone
  /// is the Rings of Power title gold's own saturation/lightness, so
  /// the brand theme lands on the title gold itself (#D89838) — the
  /// old target (0.68 / 0.55) came out a touch lighter and yellower
  /// (#DAA43E), and Aadil could tell it from the poster title. A
  /// near-grey accent (Material 3 monochrome) stays grey: forcing
  /// saturation onto it would invent a colour the theme doesn't have,
  /// and under monochrome nothing gold survives by design
  /// (beta91 item 4a).
  static Color solidGoldOf(BuildContext context) {
    final hsl = HSLColor.fromColor(accentOf(context));
    if (hsl.saturation < 0.12) return accentOf(context);
    final target = HSLColor.fromColor(gold);
    return HSLColor.fromAHSL(1, hsl.hue, target.saturation, target.lightness)
        .toColor();
  }

  /// What sits on [solidGoldOf]: black in both themes — the gold's
  /// luminance (~0.42) reads dark text at about 9:1.
  static const Color onSolidGold = Color(0xFF000000);

  /// The selected pill's tint (beta119): the shared solid accent at
  /// this alpha when the glass toggle is on — the PillButton hero
  /// precedent (beta107 item 4b: the title gold at 0.70 over blurred
  /// artwork, "strong enough to read as gold, translucent enough for
  /// the blur to show through"). Beta106 bounds it from below: 0.55
  /// over dark artwork came out brown (#887249), so 0.70 is the
  /// floor for an accent that must read as the accent every day. The
  /// black ink ([onSolidGold]) stays readable on it in both themes —
  /// even blended over a black backdrop it holds ~6.8:1 (see
  /// beta119_test). A missing provider (a bare widget test) leaves
  /// glass on, the same try/catch default-on pattern [build] uses.
  static const double selectedFillAlpha = 0.70;

  /// The fill for a selected pill (beta119): the translucent accent
  /// above when the glass toggle is on (and motion is allowed), so
  /// the pill blur shows through the tint and the selected pill reads
  /// as frosted accent — the way the hero Play button already does.
  /// When the toggle is off (or motion is reduced) it is the opaque
  /// [solidGoldOf] — exactly the beta108 solid selected fill — so
  /// glass-off is untouched. Callers that are not glass surfaces of
  /// their own (a chip with [GlassChip.glass] false) keep the opaque
  /// solid; only a glass surface passes its tint through here.
  static Color selectedFillOf(BuildContext context) {
    var glassEnabled = true;
    try {
      glassEnabled = context.watch<SettingsProvider>().glassmorphismEnabled;
    } catch (_) {
      glassEnabled = true;
    }
    final solid = solidGoldOf(context);
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!glassEnabled || reduceMotion) return solid;
    return solid.withValues(alpha: selectedFillAlpha);
  }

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
    // Beta107: glass is opt-in now ([glass]). A glass surface blurs
    // only when the toggle is on, motion is allowed, and the caller
    // did not ask for a solid panel. Everything else is the flat M3
    // tonal surface: opaque, no filter, no hairline, no shadow.
    final glassActive = glass && glassEnabled && !reduceMotion && !solid;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    // Beta96: the hairline is faint and NEUTRAL — white at 0.14 in
    // dark mode, onSurface at 0.14 in light mode — so the edge is
    // defined only by the fill difference and the barely-visible line,
    // exactly like Instagram's floating nav pill. It used to be the
    // accent at 0.28 in dark mode (beta90 item 5, M3 monochrome); the
    // accent now lives only in selected-state fills and text, never in
    // the border. The solid panel gets a touch more (0.18) so the edge
    // still reads on the opaque fill. Flat M3 surfaces carry no
    // hairline at all — the tonal fill is the edge.
    final hairlineColor = borderColor ??
        (dark
            ? Colors.white.withValues(alpha: solid ? 0.18 : 0.14)
            : colors.onSurface.withValues(alpha: 0.14));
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
        // Beta107: the fill. Glass keeps the light, near-clear frost
        // (beta104: no dark tint any more — white 0.16 dark / 0.55
        // light, the page showing through almost untouched). The solid
        // panel keeps its exact opaque colours (beta106 nav pill).
        // Everything else is the flat M3 tonal surface — opaque, the
        // same in both modes' role, never translucent.
        color: solid
            ? (dark ? const Color(0xFF17181A) : const Color(0xFFF1F1F3))
            : glassActive
                ? dark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.55)
                : colors.surfaceContainer,
        border: borderColor != null || glassActive || solid
            ? Border.all(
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
              )
            : null,
        boxShadow: glassActive || solid
            ? <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
                  blurRadius: dark ? 24 : 16,
                  offset: Offset(0, dark ? 8 : 4),
                ),
              ]
            : null,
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
    // Beta107: the filter runs only on a glass surface that opted in
    // ([glass]) with the toggle on and motion allowed — and only when
    // the caller did not opt out (dense lists, [blur] false). The flat
    // M3 surface never filters: no BackdropFilter anywhere outside
    // the circled areas.
    // Beta96: no stacked blurs — if an ancestor glass surface is
    // already filtering the backdrop, this one renders its translucent
    // fill only: the outer blur already covers what is behind it, so
    // a second filter would only cost GPU for nothing (a dialog's
    // glass card + its glass pill buttons used to stack three
    // BackdropFilters). The scope is provided only by a surface that
    // actually filters, so a blur:false container never suppresses an
    // inner surface's own blur.
    if (!glassActive || !blur || _GlassBlurScope.of(context)) {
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
///
/// Beta115: pills are glass by default — the Android 17 frosted blur at
/// [LiquidGlass.pillBlurSigma] when the glass toggle is on. The toggle
/// off (or [glass] false) renders the flat opaque M3 tonal surface.
/// The nav pill is frosted again (beta115 reverses beta106's solid nav,
/// Aadil: "we will enable it on pills" — the nav bar included).
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    required this.child,
    this.padding,
    this.margin,
    this.blur = true,
    this.solid = false,
    this.glass = true,
    this.maxSigma = LiquidGlass.pillBlurSigma,
    this.snowCap = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// False renders the translucent fill without a [BackdropFilter]:
  /// for pills floating over scrolling content, where a blur would
  /// re-sample the backdrop on every scroll frame. Only matters
  /// when [glass] is true; flat by default (beta107).
  final bool blur;

  /// True renders the opaque solid panel, never a [BackdropFilter]:
  /// the bottom nav pill passed it (beta106 — the nav panel loses
  /// its blur entirely, Aadil: "we don't need blur on the pill").
  /// Beta115 reverses that — the nav pill is frosted again, so no
  /// call site passes [solid] true any more.
  final bool solid;

  /// Beta107: opt in to liquid glass. False is the flat opaque M3
  /// tonal surface. Beta115: true is the default — every pill is
  /// glass when the toggle is on.
  final bool glass;

  /// The ceiling [blurSigma] is clamped to — see [LiquidGlass.maxSigma].
  /// Beta115: pills blur at [LiquidGlass.pillBlurSigma].
  final double maxSigma;

  /// Beta93 item 4: Christmas snow settles on the pill's top edge.
  final bool snowCap;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        padding: padding,
        margin: margin,
        blur: blur,
        solid: solid,
        glass: glass,
        blurSigma: LiquidGlass.pillBlurSigma,
        maxSigma: maxSigma,
        snowCap: snowCap,
        child: child,
      );
}

/// The glass skin for a bottom sheet: rounded top corners, the same dark
/// translucent fill and border glow. Used by [showAppSheet] and
/// [showPlayerSheet] — the sheet itself is shown with a transparent
/// background so the page blurs through the glass.
///
/// Beta107: flat by default (M3 sheet); pass [glass] to keep the glass.
class LiquidGlassSheet extends StatelessWidget {
  const LiquidGlassSheet({required this.child, this.glass = false, this.borderColor, super.key});

  final Widget child;

  /// Beta107: opt in to liquid glass. False (the default) is the
  /// flat opaque M3 tonal surface.
  final bool glass;

  /// A visible edge for the sheet itself, when a sheet must read as a
  /// complete floating card (beta110 item 7: the Continue Watching
  /// sheet). Null (the default) keeps the borderless skin every other
  /// sheet has.
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        glass: glass,
        borderColor: borderColor,
        child: child,
      );
}

/// A glass card: [LiquidGlass] with a card's corner radius and a lighter
/// blur, for the chrome around/below posters and for tiles, dialogs and
/// settings groups. The artwork itself is never glassed.
///
/// Beta107: flat by default (M3 tonal card); pass [glass] to keep the
/// glass. Cards in a scrolling list pass [blur] false: every visible
/// card would otherwise blur on every frame of the scroll, so dense
/// rows keep the translucent fill, the gold edge and the sheen without
/// the blur cost — only when [glass] is true.
class GlassCard extends StatelessWidget {
  const GlassCard({
    required this.child,
    this.borderRadius,
    this.blurSigma = 6,
    this.blur = true,
    this.glass = false,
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

  /// Beta107: opt in to liquid glass. False (the default) is the
  /// flat opaque M3 tonal surface.
  final bool glass;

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
        glass: glass,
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
/// chips, toggle pills and other small pills.
///
/// Beta108 item 2: ONE selected colour, everywhere — a selected chip
/// is SOLID opaque gold (the shared [LiquidGlass.solidGoldOf], the
/// same gold as the nav capsule and the hero button), with dark ink
/// on it (see the callers: a selected chip's label and icon take
/// [LiquidGlass.onSolidGold]). The old 22% accent tint over the
/// tonal surface is what read brown: a translucent gold over dark
/// charcoal is brown, not gold, and the tint's warmth was the brown
/// in the selected pills. An unselected chip is the flat tonal
/// surface — the background's own colour family, a step lighter
/// (see [AppColor.flixtendedDefault]) — with the foreground label.
/// Selected states are soft solid-fill capsules, never strokes, so
/// the border stays the faint neutral hairline (beta96) — and a flat
/// M3 chip carries no border at all (the tonal fill is the edge).
///
/// Beta107: flat by default (M3 tonal chip); pass [glass] to keep the
/// glass. A selected chip is solid gold with the glass on or off —
/// the glass only blurs what is behind the chip, never its fill.
/// Beta115: glass by default — every chip is a frosted pill at
/// [LiquidGlass.pillBlurSigma] when the toggle is on. A selected chip
/// is opaque solid gold, so its blur is skipped (the filter would
/// sample a backdrop nobody can see through the opaque fill).
/// Beta119: Aadil, Nov 27 — the selected pills must blur too. A
/// selected chip is now the frosted accent: the shared solid accent
/// at [LiquidGlass.selectedFillAlpha] (0.70) with the pill blur at
/// [LiquidGlass.pillBlurSigma], so the blurred content behind shows
/// through the tint while the pill still reads as the accent. With
/// the toggle off (or [glass] false) it stays exactly as before —
/// opaque solid gold, flat M3, no blur.
class GlassChip extends StatelessWidget {
  const GlassChip({
    required this.child,
    this.selected = false,
    this.blurSigma = LiquidGlass.pillBlurSigma,
    this.blur = true,
    this.glass = true,
    super.key,
  });

  final Widget child;

  /// A selected chip: an accent-tinted glass capsule, fill only.
  final bool selected;
  final double blurSigma;
  final bool blur;

  /// Beta107: opt in to liquid glass. False is the flat opaque M3
  /// tonal surface. Beta115: true is the default — every chip is a
  /// frosted pill when the toggle is on.
  final bool glass;

  @override
  Widget build(BuildContext context) => LiquidGlass(
        blurSigma: blurSigma,
        maxSigma: LiquidGlass.pillBlurSigma,
        // Beta119: a selected chip blurs like every other pill — the
        // filter is no longer skipped for selected chips. The blur
        // only runs when the surface is actually glass (toggle on,
        // [glass] true); with the toggle off there is no filter
        // anyway, so the glass-off chip is unchanged.
        blur: blur,
        glass: glass,
        // Beta108 item 2: the selected fill is the solid gold itself,
        // opaque — a translucent gold over dark charcoal reads brown.
        // Beta119: with the toggle on it is the frosted accent
        // ([LiquidGlass.selectedFillOf] — the solid accent at 0.70,
        // the PillButton hero precedent, strong enough to read as
        // gold while the blur shows through). A chip that is not a
        // glass surface ([glass] false) keeps the opaque solid, and
        // the toggle-off state is the opaque solid too. The caller's
        // label and icon go dark on it (LiquidGlass.onSolidGold).
        tint: selected
            ? (glass
                ? LiquidGlass.selectedFillOf(context)
                : LiquidGlass.solidGoldOf(context))
            : null,
        child: child,
      );
}

/// A round glass button, 48 dp across by default: the back and refresh
/// buttons from Live TV, reused wherever a screen needs a floating
/// circular action. The icon is centred in the circle; a null [onPressed]
/// dims it instead of changing its shape.
///
/// Beta115: pass [glass] true for a frosted circle at
/// [LiquidGlass.pillBlurSigma] (header back/refresh circles and the
/// other floating action circles). False (the default) is the flat
/// M3 tonal circle. The ad overlay's close button keeps false —
/// it sits over video, and the player stays zero-blur (beta115
/// item 3), so it must never opt into glass.
class GlassRoundButton extends StatelessWidget {
  const GlassRoundButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 48,
    this.iconSize = 20,
    this.iconColor,
    this.glass = false,
    super.key,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final Color? iconColor;

  /// Beta115: opt in to the frosted pill blur. False (the default)
  /// is the flat M3 tonal circle. The ad overlay over video keeps
  /// false — the player stays zero-blur.
  final bool glass;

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
            blurSigma: LiquidGlass.pillBlurSigma,
            glass: glass,
            maxSigma: LiquidGlass.pillBlurSigma,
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
          // Beta115: the header back circle is a frosted pill.
          glass: true,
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
    this.titleFontSize = 17,
    this.titleHorizontalPadding = 16,
    this.hugTitle = false,
    this.titleStyle,
    this.glass = false,
    this.titlePillKey,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final double buttonSize;
  final double titleHeight;

  /// The title's font size; 17 by default. Discover's Browse with
  /// filters title is a touch bigger (beta109 problem 5: the screen
  /// title must read as the most important element, ahead of the
  /// Movies/Series rail below it).
  final double titleFontSize;

  /// Horizontal padding inside the title pill (16 by default; Home passes 22).
  final double titleHorizontalPadding;

  /// Beta111: the title pill sizes to its text and sits centred in the
  /// middle slot instead of stretching across it — for rows where the
  /// pill must read as one even element beside its neighbours (Live
  /// TV's 40 dp pill beside the 40 dp circles) or as a centred heading
  /// on its own (New & Hot). False (the default) keeps the stretched
  /// pill every other screen uses.
  final bool hugTitle;

  /// Beta111: the title's text style, for wordmarks that keep their own
  /// type (Home's FigtreeBlack wordmark in the theme accent). Null
  /// keeps the standard semibold foreground title. Only the plain
  /// title uses it; the subtitle branch keeps its own styles.
  final TextStyle? titleStyle;

  /// Beta115: the title pill is a frosted pill at
  /// [LiquidGlass.pillBlurSigma] when true. False (the default) is
  /// the flat M3 tonal pill. The player settings header keeps false
  /// — the player stays zero-blur (beta115 item 3) — every other
  /// header passes true.
  final bool glass;

  /// Optional test key attached to the title pill container.
  final Key? titlePillKey;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final subtitle = this.subtitle;
    // The title pill: stretched across the middle slot by default, or
    // hugging its text and centred in the slot when [hugTitle]. The
    // horizontal padding keeps a hugged title off the pill's edges; in
    // the stretched pill the centred text never notices it.
    final titlePill = SizedBox(
      key: titlePillKey,
      height: titleHeight,
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(999),
        blurSigma: LiquidGlass.pillBlurSigma,
        glass: glass,
        maxSigma: LiquidGlass.pillBlurSigma,
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: titleHorizontalPadding),
            child: subtitle == null
                ? Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: titleStyle ??
                        TextStyle(
                          fontFamily: AppType.semiBold,
                          fontSize: titleFontSize,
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
    );
    return Row(
      children: <Widget>[
        leading ?? GlassBackButton(size: buttonSize),
        const SizedBox(width: 10),
        Expanded(
          child: hugTitle
              ? Center(
                  child: FittedBox(
                    // A long title at a large text scale shrinks to fit
                    // its slot instead of overflowing the row — the old
                    // wordmark's scale-down behaviour, kept.
                    fit: BoxFit.scaleDown,
                    child: IntrinsicWidth(child: titlePill),
                  ),
                )
              : titlePill,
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
    this.glass = false,
    this.solid = false,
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

  /// Beta107: opt in to liquid glass. False (the default) is the
  /// flat opaque M3 tonal surface.
  final bool glass;

  /// Beta113 item 3: solid bright-red destructive button — the
  /// sign-out button with the glassmorphism toggle off. Only
  /// honoured with [destructive]; other combinations render as
  /// before. The red is fixed, not the theme error: the theme's dark
  /// error is a pale pink, and the button must read bright red in
  /// both themes, with white icon and label on it.
  final bool solid;

  /// The solid destructive fill (beta113 item 3).
  static const Color _solidDestructiveRed = Color(0xFFD32F2F);

  /// Beta93 item 4: Christmas snow settles on this button's top edge.
  final bool snowCap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = Theme.of(context).colorScheme.error;
    final solidDestructive = solid && destructive;
    final foreground = solidDestructive
        ? Colors.white
        : destructive
            ? error
            : palette.foreground;
    final enabled = onPressed != null && !busy;
    final content = Row(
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
    );
    final button = Material(
      color: solidDestructive ? _solidDestructiveRed : Colors.transparent,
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
          child: content,
        ),
      ),
    );
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .45,
      child: solidDestructive
          ? button
          : LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 6,
              glass: glass,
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
              child: button,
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
///
/// Beta107: the fill is the flat opaque M3 surface now (no glass fill
/// anywhere in the app) — the gold hairline stays, as the brand accent.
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
    fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    border: border(hairline),
    enabledBorder: border(hairline),
    focusedBorder:
        border(LiquidGlass.accentOf(context).withValues(alpha: 0.65), 1.5),
    errorBorder: border(error),
    focusedErrorBorder: border(error, 1.5),
    disabledBorder:
        border(LiquidGlass.accentOf(context).withValues(alpha: 0.18)),
  );
}
