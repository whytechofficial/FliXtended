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
  /// ~54% down the artwork. Beta136: measured from the actual assets,
  /// aligned by the MOUTH (the fur trim), never the pompom tail.
  /// The F is flixtended_mark.svg (viewBox 108, three slanted bars),
  /// rendered 26 dp high and centred in the 40 dp circle: its top bar
  /// is a parallelogram (16.12,20.42)->(35.80,10.58) top edge,
  /// (16.12,23.43)->(35.80,13.59) bottom edge — centreline midpoint
  /// (25.96,17.00), length 22.0 dp, slope -0.50. The hat's trim band
  /// (PIL: per-column white y-range, pompom excluded) runs
  /// (482,147)->(110,323) px, slope -0.47 — parallel to the bar —
  /// length 411 px = 0.804 x image width, ~43 px thick, about the
  /// bar's own thickness. Mouth length = bar length gives width
  /// 27.4 dp, so hatWidth 28; hatLeft +10 / hatTop +4 then put the
  /// trim centreline on the bar centreline (ends match within 0.6 dp:
  /// (36.35,12.04) vs (35.80,12.08) and (16.02,21.67) vs
  /// (16.12,21.92)). The dome top lands at y 5.5, inside the circle,
  /// and the pompom (x 11-17, y 22-27) inside it too.
  /// Why beta135 (34/-5/+5) still missed: its trim centreline sat at
  /// y 10.6, 6.4 dp above the bar centre (17.0) — the beta135 estimate
  /// had put the bar at y~8, the top of the mark, not the bar centre —
  /// and its mouth was 27.3 dp long against a 22 dp bar, so it
  /// overhung the bar and floated on the circle rim, dome poking
  /// 3.2 dp above the circle (user's Dec 1 photo). Same pose as the
  /// v4 icon, only sized and seated by the mouth on the top bar.
  static const double hatWidth = 28;
  static const double hatTop = 4;
  static const double hatLeft = 10;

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
