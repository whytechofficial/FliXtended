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
  /// ~54% down the artwork. At 46 dp wide the trim crosses the F's
  /// top bar, the dome rises above the circle, and the pompom flops
  /// down-left over the circle's edge — the same pose as the v4 icon.
  static const double hatWidth = 46;
  static const double hatTop = -13;
  static const double hatLeft = -3;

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
