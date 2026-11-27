import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/liquid_glass.dart';

/// A touch button in the TV's language: the main action in gold (Play),
/// others a soft fill (My List).
///
/// With [glass] the button is liquid glass instead: a gold-tinted glass
/// for the main action on artwork — the liquid-glass blur over the
/// artwork with the title gold as its tint (beta107 item 4b) — a
/// gold-tinted glass for the main action on the page, plain glass for
/// the rest. The hero buttons on artwork and on the details page, where
/// the glass reads against the picture or the page behind. The white
/// fill the hero's Resume button used to carry is gone.
///
/// Beta106 made the primary button on artwork SOLID gold: the accent at
/// 0.55 over dark artwork came out brown (#887249), and any translucency
/// over dark art darkened it the same way. Beta107 item 4(b) revises
/// that (Aadil: "Bring liquid glass blur here"): the button gets the
/// blur back, with the title gold as a strong tint (0.70) over the
/// blurred artwork — strong enough to read as gold, translucent enough
/// for the blur to show through — and a black label, as on the solid
/// gold button.
class PillButton extends StatelessWidget {
  const PillButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.busy = false,
    this.height = 48,
    this.onArtwork = false,
    this.destructive = false,
    this.glass = false,
    this.snowCap = false,
    super.key,
  }) : assert(height >= 48, 'A button is at least 48 dp tall');

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;

  /// Shows a small spinner in place of the icon while the action starts.
  final bool busy;
  final double height;

  /// Over artwork, which is dark in every theme: a white main button and a
  /// translucent white one, as on the player.
  final bool onArtwork;

  /// Something that can't be undone (Delete account): the theme's error
  /// colour.
  final bool destructive;

  /// Liquid glass instead of a solid fill. Not combined with [destructive].
  final bool glass;

  /// Beta93 item 4: Christmas snow settles on this button's top edge.
  /// Opt-in — the hero and details buttons only.
  final bool snowCap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // Beta92 item 2: the glass toggle. A missing provider (a bare widget
    // test) leaves glass on — the same try/catch default-on pattern
    // LiquidGlass uses.
    var glassEnabled = true;
    try {
      glassEnabled = context.watch<SettingsProvider>().glassmorphismEnabled;
    } catch (_) {
      glassEnabled = true;
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final Color background;
    final Color foreground;
    if (destructive) {
      background = colors.error;
      foreground = colors.onError;
    } else if (glass) {
      // On glass the label stays in the text colour (white on artwork,
      // the theme's foreground on the page); the gold tint is what marks
      // the main action, as on a selected chip.
      //
      // Beta92 item 2: with glass off in light mode the solid fill is a
      // near-white panel, so a white label on artwork — the hero's
      // Watchlist button — vanishes on it. Dark ink on the light solid
      // surface instead, like the primary button's black label. Glass on,
      // or dark mode, keeps the white label: the fill is translucent over
      // dark artwork there, or dark itself.
      //
      // Beta108 item 2: with glass off a PRIMARY button is solid gold
      // (see the tint below), so its label goes dark on it — white on
      // solid gold does not read.
      foreground = onArtwork
          ? (primary
              ? const Color(0xFF000000)
              : (!glassEnabled && !dark
                  ? palette.foreground
                  : const Color(0xFFFFFFFF)))
          : (primary && !glassEnabled
              ? LiquidGlass.onSolidGold
              : palette.foreground);
      background = Colors.transparent;
    } else if (onArtwork) {
      background = primary ? const Color(0xF2FFFFFF) : const Color(0x38FFFFFF);
      foreground = primary ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    } else {
      background = primary ? palette.focusFill : palette.idleFill;
      foreground = primary ? palette.onFocus : palette.foreground;
    }
    final icon = this.icon;
    final button = Semantics(
      button: true,
      enabled: onPressed != null && !busy,
      // Unavailable reads as such, without changing the button's shape.
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: onPressed == null ? .45 : 1,
        child: Material(
          color: background,
          // A stadium pill, not a rounded rectangle: the button's radius
          // is half its height at any height, so it stays a pill.
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed == null || busy
                ? null
                : () {
                    HapticFeedback.lightImpact();
                    onPressed!();
                  },
            splashColor: foreground.withValues(alpha: .12),
            highlightColor: foreground.withValues(alpha: .06),
            // The label sits in the middle of the button: a plain
            // Padding leaves the slack below the row when the button is
            // taller than its content, so the container centres the row
            // in the button's full height instead.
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
                    PlaybackIcon.keeps(icon)
                        ? PlaybackIcon(icon, size: 20, color: foreground)
                        : Icon(icon, size: 20, color: foreground),
                  if (busy || icon != null) const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
    if (!glass) return button;
    // Beta107 item 4(b): the primary button on artwork is liquid glass
    // with the blur — the title gold as a strong tint (0.70) over the
    // blurred artwork, so it reads as gold and the blur still shows
    // through. The blur runs at the home light standard (sigma 6) so
    // it reads over the poster; the label stays black on the gold, as
    // on the beta106 solid gold button. On the page the primary button
    // keeps its light gold wash, like the selected "All" pill.
    //
    // Beta108 item 2: with glass OFF (the shipped default) a primary
    // button is SOLID gold instead — the opaque tint over the flat
    // tonal surface, the same solid gold as the selected pills and
    // the nav capsule, black label. A translucent gold over a dark
    // surface reads brown, and the toggle-off state must read gold
    // exactly like the toggle-on state does. Glass on keeps the
    // beta107 tints above, which he approved.
    // Beta110 item 8: a non-primary glass button NOT over artwork sits
    // on a page or a sheet — and the flat M3 tonal fill LiquidGlass
    // gives it (surfaceContainer) is exactly the sheet skin's fill, so
    // the Watchlist/Details buttons in the title sheet (and every other
    // glass PillButton in a popup) rendered invisible, with no border
    // either. The unselected fill one step up the container ladder
    // (surfaceContainerHigh) reads on both the page and the sheet, with
    // the faint neutral hairline (beta96) marking the edge. Glass stays
    // off for it — an opaque tint has no blur to show — and the primary
    // and on-artwork buttons keep their existing treatment.
    final unselectedOnSurface = glass && !primary && !onArtwork;
    final heroPrimary = primary && onArtwork;
    return LiquidGlass(
      borderRadius: BorderRadius.circular(999),
      blurSigma: 12,
      // Beta115: a button ON artwork blurs at the pill standard
      // ([LiquidGlass.pillBlurSigma] — the Android 17 frosted
      // strength), so the hero Play and My List buttons are frosted
      // pills over the artwork. Every other PillButton keeps the
      // light standard — including the player preview sheet's Play
      // (primary, not on artwork), which stays exactly as it is:
      // the player stays zero-blur (beta115 item 3). Buttons on
      // pages and sheets blur over a solid backdrop anyway, so the
      // light sigma reads the same there.
      maxSigma:
          onArtwork ? LiquidGlass.pillBlurSigma : LiquidGlass.lightBlurSigma,
      glass: !unselectedOnSurface,
      snowCap: snowCap,
      tint: primary
          ? (!glassEnabled
              ? LiquidGlass.solidGoldOf(context)
              : heroPrimary
                  ? LiquidGlass.solidGoldOf(context).withValues(alpha: 0.70)
                  : LiquidGlass.accentOf(context).withValues(alpha: 0.22))
          : unselectedOnSurface
              ? colors.surfaceContainerHigh
              : null,
      borderColor: unselectedOnSurface
          ? (dark
              ? Colors.white.withValues(alpha: 0.14)
              : colors.onSurface.withValues(alpha: 0.14))
          : primary && !heroPrimary && glassEnabled
              ? LiquidGlass.accentOf(context).withValues(alpha: 0.5)
              : null,
      child: button,
    );
  }
}

/// Play, which points the same way in every language. Phosphor mirrors all
/// of its icons in right-to-left layouts, and a mirrored Play reads as
/// rewind.
class PlaybackIcon extends StatelessWidget {
  const PlaybackIcon(this.icon, {this.size, this.color, super.key});

  final IconData icon;
  final double? size;
  final Color? color;

  static final Set<IconData> _playback = <IconData>{
    PhosphorIcons.play(),
    PhosphorIcons.play(PhosphorIconsStyle.fill),
    PhosphorIcons.playCircle(),
    PhosphorIcons.playCircle(PhosphorIconsStyle.fill),
  };

  /// Whether [icon] is a playback icon that mustn't mirror.
  static bool keeps(IconData icon) => _playback.contains(icon);

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Icon(icon, size: size, color: color),
      );
}
