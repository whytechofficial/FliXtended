import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../provider/app_dependency_provider.dart';

/// Beta125: the Santa hat on the Home header F logo, visible only while
/// the Christmas season is live — the same gate as the snow caps
/// ([AppDependencyProvider.showSnowCaps]: Dec 1–27, effects on, no
/// player suppression). The launcher icon is untouched; this is the
/// in-app header logo only, and the hat comes off by itself when the
/// season ends. Artwork is the v4 Christmas icon hat
/// (assets/images/santa_hat.png) cropped from the approved render —
/// red dome, smooth white fur trim, pompom flopping down-left, no
/// snow dots anywhere.
class SantaHatOverlay extends StatelessWidget {
  const SantaHatOverlay({super.key, required this.child});

  final Widget child;

  /// The hat artwork is 512x436 (aspect 1.174) and its fur trim sits
  /// ~54% down the artwork. Beta137: the hat is a cap WORN by the F —
  /// it perches ON TOP of the top bar and the F stays fully visible
  /// underneath, top bar included. The trim's LOWER edge rests on the
  /// bar's TOP edge (gap +0.18..+1.13 dp in a PIL render check, zero
  /// hat pixels over any part of the F), never on the bar's centreline
  /// the way beta136 did — beta136 put the trim centreline on the bar
  /// centreline and covered 73% of the F, which is what the user
  /// objected to ("completely blocked the view of the letter F").
  /// Root cause of beta136: it measured the F as 26 dp tall, but
  /// AppLogo renders the 108x108 viewBox into a 26x26 box
  /// (BoxFit.contain), so the mark itself is only 21 dp tall — the
  /// real top bar is (11.81,17.83)->(27.70,9.89), centreline midpoint
  /// (19.76,15.08), length 17.76 dp, slope -0.50, ~6 dp up-left of
  /// the phantom bar beta136 aimed at (verified against the user's
  /// Dec 1 beta136 screenshot: the visible gold starts at the real
  /// bar's left edge). The hat's trim (PIL: centreline
  /// (106,319.9)->(482,146.4) px, slope -0.46, ~42.7 px thick
  /// perpendicular, length 414 px = 0.809 x image width) is parallel
  /// to the bar; mouth length = bar length gives width 22 dp, and
  /// aligning the trim's lower-edge midpoint to the bar's top-edge
  /// midpoint, then lifting 0.8 dp along the bar normal so no hat
  /// pixel touches the bar, gives hatLeft 6.4 / hatTop 2.3. Dome top
  /// lands at y 3.2, inside the circle; the pompom (x 7.2-11.1,
  /// y 17.1-20.5) clears the F's left edge (x 11.81) by ~0.7 dp.
  /// Same pose as the v4 icon, only smaller and perched, not draped.
  static const double hatWidth = 22;
  static const double hatTop = 2.3;
  static const double hatLeft = 6.4;

  static const String asset = 'assets/images/santa_hat.png';

  @override
  Widget build(BuildContext context) {
    // Same try/catch default-off pattern as the snow caps in
    // LiquidGlass: a missing provider (a bare widget test) means no
    // hat, never a crash.
    var showHat = false;
    try {
      showHat = context.watch<AppDependencyProvider>().showSnowCaps;
    } catch (_) {
      showHat = false;
    }
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!showHat || reduceMotion) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        child,
        Positioned(
          left: hatLeft,
          top: hatTop,
          width: hatWidth,
          child: IgnorePointer(
            child: Image.asset(
              asset,
              width: hatWidth,
              fit: BoxFit.fitWidth,
            ),
          ),
        ),
      ],
    );
  }
}
