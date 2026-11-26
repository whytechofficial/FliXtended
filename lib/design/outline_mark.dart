import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The FliXtended mark in outline, in [color]: what stands in for artwork
/// that isn't there, on phones and TV alike.
///
/// Beta108 item 5: the old ribbon F is gone — this is the current vector F
/// (v5 geometry), tinted by the caller, so a missing-artwork mark follows
/// the theme instead of carrying the ribbon's fixed purple-to-gold gradient.
class OutlineMark extends StatelessWidget {
  const OutlineMark({required this.height, required this.color, super.key});

  final double height;
  final Color color;

  static const asset = 'assets/images/flixtended_mark.svg';

  /// A mark sized for a box whose shorter side is [side]: a third of it,
  /// kept between 16 and 64.
  static double heightFor(double side) =>
      (side.isFinite ? side * .34 : 40.0).clamp(16.0, 64.0);

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
        asset,
        height: height,
        excludeFromSemantics: true,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}
