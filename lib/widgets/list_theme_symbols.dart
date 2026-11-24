import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/list_theme.dart';

/// The floating symbols for per-list themes (beta91 item 5).
///
/// A theme is the subject's OWN icons/symbols drifting around inside
/// the list detail screen, plus its colours — Batman's bat, Superman's
/// S shield, the Flash bolt, Iron Man's arc reactor, Captain America's
/// shield, the Hulk fist, the X-Men X, lightsabers in different
/// colours, John Wick's coat, gun, bullets and pencil. Every symbol is
/// a simple ORIGINAL shape/silhouette drawn here with CustomPainter:
/// no logo image files, no trademarked assets. Letter marks ("M",
/// "DC", "X") are plain bold lettering, the same approach the
/// franchise covers use ("MCU" lettering).
///
/// [ListThemeSymbolsOverlay] is the animated layer: it sits above the
/// posters in the list detail screen only, is non-interactive, and
/// honours the user's effects toggle (via [enabled]) and reduced
/// motion, exactly like [OccasionalEffectOverlay]. [ListSymbolIcon]
/// draws one symbol statically, for the franchise covers.

/// One floating symbol: its shape, and the letter it carries when the
/// shape is a letter tile.
@immutable
class ListSymbol {
  const ListSymbol(this.kind, [this.letter = '']);

  final ListSymbolKind kind;

  /// Only used by [ListSymbolKind.letterTile].
  final String letter;
}

enum ListSymbolKind {
  bat,
  sShield,
  bolt,
  star,
  ringStar,
  shield,
  arcReactor,
  fist,
  xMark,
  letterTile,
  lightsaber,
  coat,
  gun,
  bullet,
  pencil,
  crown,
  castle,
  top,
  clock,
  ghost,
  pumpkin,
  rose,
  rocket,
  planet,
  wand,
  fedora,
  statuette,
  laurel,
  heart,
  balloon,
  reel,
  magnifier,
  moon,
  crystal,
  mask,
  flame,
  sparkle,
}

/// The symbols that float in a themed list, by theme id.
List<ListSymbol> symbolsForTheme(String themeId) => switch (themeId) {
      'marvel' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.arcReactor),
          ListSymbol(ListSymbolKind.shield),
          ListSymbol(ListSymbolKind.fist),
          ListSymbol(ListSymbolKind.xMark),
          ListSymbol(ListSymbolKind.letterTile, 'M'),
          ListSymbol(ListSymbolKind.star),
        ],
      'dc' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.bat),
          ListSymbol(ListSymbolKind.sShield),
          ListSymbol(ListSymbolKind.bolt),
          ListSymbol(ListSymbolKind.ringStar),
          ListSymbol(ListSymbolKind.letterTile, 'DC'),
        ],
      'star-wars' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.lightsaber),
          ListSymbol(ListSymbolKind.star),
          ListSymbol(ListSymbolKind.planet),
        ],
      'john-wick' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.coat),
          ListSymbol(ListSymbolKind.gun),
          ListSymbol(ListSymbolKind.bullet),
          ListSymbol(ListSymbolKind.pencil),
        ],
      'nolan' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.top),
          ListSymbol(ListSymbolKind.clock),
          ListSymbol(ListSymbolKind.reel),
          ListSymbol(ListSymbolKind.star),
        ],
      'disney-princess' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.crown),
          ListSymbol(ListSymbolKind.castle),
          ListSymbol(ListSymbolKind.wand),
          ListSymbol(ListSymbolKind.star),
        ],
      'horror' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.ghost),
          ListSymbol(ListSymbolKind.pumpkin),
          ListSymbol(ListSymbolKind.bat),
          ListSymbol(ListSymbolKind.moon),
        ],
      'oscar' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.statuette),
          ListSymbol(ListSymbolKind.laurel),
          ListSymbol(ListSymbolKind.star),
        ],
      'comedy' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.mask),
          ListSymbol(ListSymbolKind.balloon),
          ListSymbol(ListSymbolKind.star),
        ],
      'action' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.flame),
          ListSymbol(ListSymbolKind.sparkle),
          ListSymbol(ListSymbolKind.bolt),
        ],
      'romance' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.heart),
          ListSymbol(ListSymbolKind.rose),
          ListSymbol(ListSymbolKind.sparkle),
        ],
      'sci-fi' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.rocket),
          ListSymbol(ListSymbolKind.planet),
          ListSymbol(ListSymbolKind.star),
        ],
      'thriller' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.magnifier),
          ListSymbol(ListSymbolKind.crystal),
          ListSymbol(ListSymbolKind.moon),
        ],
      'animation' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.balloon),
          ListSymbol(ListSymbolKind.star),
          ListSymbol(ListSymbolKind.reel),
        ],
      'crime' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.fedora),
          ListSymbol(ListSymbolKind.bullet),
          ListSymbol(ListSymbolKind.gun),
        ],
      'fantasy' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.wand),
          ListSymbol(ListSymbolKind.crystal),
          ListSymbol(ListSymbolKind.moon),
          ListSymbol(ListSymbolKind.star),
        ],
      'superhero' => const <ListSymbol>[
          ListSymbol(ListSymbolKind.shield),
          ListSymbol(ListSymbolKind.bolt),
          ListSymbol(ListSymbolKind.star),
          ListSymbol(ListSymbolKind.ringStar),
        ],
      _ => const <ListSymbol>[ListSymbol(ListSymbolKind.star)],
    };

/// The one big symbol a franchise cover leads with.
ListSymbol heroSymbolForTheme(String themeId) => switch (themeId) {
      'marvel' => const ListSymbol(ListSymbolKind.arcReactor),
      'dc' => const ListSymbol(ListSymbolKind.bat),
      'star-wars' => const ListSymbol(ListSymbolKind.lightsaber),
      'john-wick' => const ListSymbol(ListSymbolKind.gun),
      'nolan' => const ListSymbol(ListSymbolKind.top),
      'disney-princess' => const ListSymbol(ListSymbolKind.crown),
      _ => const ListSymbol(ListSymbolKind.star),
    };

/// Lightsaber blade colours, cycled so several colours float at once.
const List<Color> lightsaberColors = <Color>[
  Color(0xFF4FC3F7),
  Color(0xFF69F0AE),
  Color(0xFFFF5252),
  Color(0xFFB388FF),
];

/// Draws one [symbol] centred at the canvas origin, inside a box of
/// side [size]. [color] is the symbol's colour; [saberColor] overrides
/// it for a lightsaber blade. All shapes are original silhouettes.
void paintListSymbol(
  Canvas canvas,
  ListSymbol symbol,
  double size,
  Color color, {
  Color? saberColor,
}) {
  final paint = Paint()..color = color;
  final s = size;
  switch (symbol.kind) {
    case ListSymbolKind.bat:
      canvas.drawPath(_batPath(s), paint);
    case ListSymbolKind.sShield:
      canvas.drawPath(_shieldPath(s), paint);
      _drawLetter(canvas, 'S', s * .58, Colors.white);
    case ListSymbolKind.bolt:
      canvas.drawPath(_boltPath(s), paint);
    case ListSymbolKind.star:
      canvas.drawPath(_starPath(s * .5, s * .21), paint);
    case ListSymbolKind.ringStar:
      canvas.drawPath(_starPath(s * .34, s * .14), paint);
      canvas.drawCircle(
        Offset.zero,
        s * .46,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, s * .05),
      );
    case ListSymbolKind.shield:
      // Captain America's shield: concentric rings and a centre star.
      canvas.drawCircle(Offset.zero, s * .48, paint);
      canvas.drawCircle(
        Offset.zero,
        s * .36,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(Offset.zero, s * .24, paint);
      canvas.drawPath(
        _starPath(s * .15, s * .06),
        Paint()..color = Colors.white,
      );
    case ListSymbolKind.arcReactor:
      // Iron Man's arc reactor: a ring, spokes and a bright core.
      canvas.drawCircle(
        Offset.zero,
        s * .46,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .07),
      );
      for (var spoke = 0; spoke < 10; spoke++) {
        final angle = spoke * math.pi / 5;
        final direction = Offset(math.cos(angle), math.sin(angle));
        canvas.drawLine(
          direction * s * .12,
          direction * s * .4,
          Paint()
            ..color = color
            ..strokeWidth = math.max(1.5, s * .045)
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawCircle(Offset.zero, s * .13, Paint()..color = Colors.white);
    case ListSymbolKind.fist:
      // The Hulk fist: four knuckle bumps over a blocky fist.
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, s * .1),
          width: s * .68,
          height: s * .56,
        ),
        Radius.circular(s * .12),
      );
      canvas.drawRRect(body, paint);
      for (var knuckle = 0; knuckle < 4; knuckle++) {
        canvas.drawCircle(
          Offset((knuckle - 1.5) * s * .17, -s * .22),
          s * .11,
          paint,
        );
      }
    case ListSymbolKind.xMark:
      _drawLetter(canvas, 'X', s, color);
    case ListSymbolKind.letterTile:
      final tile = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: s * .92, height: s * .92),
        Radius.circular(s * .16),
      );
      canvas.drawRRect(tile, paint);
      _drawLetter(
        canvas,
        symbol.letter,
        symbol.letter.length > 1 ? s * .42 : s * .6,
        Colors.white,
      );
    case ListSymbolKind.lightsaber:
      // A blade in its colour with a white-hot core, over a dark hilt.
      final blade = saberColor ?? color;
      canvas.save();
      canvas.rotate(-math.pi / 4);
      final glow = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, -s * .12), width: s * .16, height: s * .8),
        Radius.circular(s * .08),
      );
      canvas.drawRRect(glow, Paint()..color = blade.withValues(alpha: .45));
      final core = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, -s * .12), width: s * .07, height: s * .76),
        Radius.circular(s * .035),
      );
      canvas.drawRRect(core, Paint()..color = Colors.white);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(0, s * .36), width: s * .14, height: s * .26),
          Radius.circular(s * .04),
        ),
        Paint()..color = const Color(0xFF424242),
      );
      canvas.restore();
    case ListSymbolKind.coat:
      // John Wick's coat: a flared silhouette, collar V and belt line.
      canvas.drawPath(_coatPath(s), paint);
      canvas.drawLine(
        Offset(-s * .3, s * .08),
        Offset(s * .3, s * .08),
        Paint()
          ..color = Colors.white.withValues(alpha: .35)
          ..strokeWidth = math.max(1.5, s * .04),
      );
      canvas.drawLine(
        Offset(0, -s * .34),
        Offset(0, s * .08),
        Paint()
          ..color = Colors.white.withValues(alpha: .35)
          ..strokeWidth = math.max(1.5, s * .04),
      );
    case ListSymbolKind.gun:
      canvas.save();
      canvas.rotate(-math.pi / 12);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(0, -s * .18), width: s * .9, height: s * .2),
          Radius.circular(s * .04),
        ),
        paint,
      );
      canvas.save();
      canvas.translate(s * .18, s * .08);
      canvas.rotate(math.pi / 9);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: s * .2, height: s * .5),
          Radius.circular(s * .05),
        ),
        paint,
      );
      canvas.restore();
      canvas.restore();
    case ListSymbolKind.bullet:
      final tip = Path()
        ..moveTo(0, -s * .5)
        ..quadraticBezierTo(s * .14, -s * .28, s * .11, -s * .12)
        ..lineTo(-s * .11, -s * .12)
        ..quadraticBezierTo(-s * .14, -s * .28, 0, -s * .5)
        ..close();
      canvas.drawPath(tip, paint);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-s * .11, -s * .12, s * .11, s * .42),
          Radius.circular(s * .03),
        ),
        paint,
      );
      canvas.drawLine(
        Offset(-s * .11, s * .5),
        Offset(s * .11, s * .5),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .07)
          ..strokeCap = StrokeCap.round,
      );
    case ListSymbolKind.pencil:
      // John Wick's pencil, diagonal: body, wood tip and eraser.
      canvas.save();
      canvas.rotate(-math.pi / 4);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-s * .08, -s * .28, s * .08, s * .3),
          Radius.circular(s * .02),
        ),
        paint,
      );
      final tip = Path()
        ..moveTo(-s * .08, s * .3)
        ..lineTo(s * .08, s * .3)
        ..lineTo(0, s * .5)
        ..close();
      canvas.drawPath(tip, Paint()..color = color.withValues(alpha: .75));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-s * .08, -s * .42, s * .08, -s * .28),
          Radius.circular(s * .02),
        ),
        Paint()..color = Colors.white.withValues(alpha: .8),
      );
      canvas.restore();
    case ListSymbolKind.crown:
      canvas.drawPath(_crownPath(s), paint);
      for (final tip in <double>[-s * .42, 0, s * .42]) {
        canvas.drawCircle(
          Offset(tip, tip == 0 ? -s * .34 : -s * .18),
          s * .05,
          paint,
        );
      }
    case ListSymbolKind.castle:
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-s * .14, -s * .3, s * .14, s * .4),
          Radius.circular(s * .03),
        ),
        paint,
      );
      for (final side in <double>[-1, 1]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              side * s * .46 - s * .11,
              -s * .08,
              side * s * .46 + s * .11,
              s * .4,
            ),
            Radius.circular(s * .03),
          ),
          paint,
        );
        final roof = Path()
          ..moveTo(side * s * .46 - s * .14, -s * .08)
          ..lineTo(side * s * .46, -s * .3)
          ..lineTo(side * s * .46 + s * .14, -s * .08)
          ..close();
        canvas.drawPath(roof, paint);
      }
      final roof = Path()
        ..moveTo(-s * .18, -s * .3)
        ..lineTo(0, -s * .5)
        ..lineTo(s * .18, -s * .3)
        ..close();
      canvas.drawPath(roof, paint);
    case ListSymbolKind.top:
      // A spinning top: a wide body tapering to a point, with a stem.
      final body = Path()
        ..moveTo(-s * .42, -s * .12)
        ..quadraticBezierTo(0, -s * .28, s * .42, -s * .12)
        ..quadraticBezierTo(s * .2, s * .3, 0, s * .48)
        ..quadraticBezierTo(-s * .2, s * .3, -s * .42, -s * .12)
        ..close();
      canvas.drawPath(body, paint);
      canvas.drawLine(
        Offset(0, -s * .2),
        Offset(0, -s * .48),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .06)
          ..strokeCap = StrokeCap.round,
      );
    case ListSymbolKind.clock:
      canvas.drawCircle(
        Offset.zero,
        s * .42,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .07),
      );
      canvas.drawLine(
        Offset.zero,
        Offset(0, -s * .26),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .06)
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        Offset.zero,
        Offset(s * .2, s * .08),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .06)
          ..strokeCap = StrokeCap.round,
      );
    case ListSymbolKind.ghost:
      canvas.drawPath(_ghostPath(s), paint);
      for (final eye in <double>[-s * .14, s * .14]) {
        canvas.drawCircle(
          Offset(eye, -s * .08),
          s * .06,
          Paint()..color = Colors.black.withValues(alpha: .55),
        );
      }
    case ListSymbolKind.pumpkin:
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: s * .9, height: s * .72),
        paint,
      );
      canvas.drawLine(
        Offset(0, -s * .36),
        Offset(0, s * .36),
        Paint()
          ..color = Colors.black.withValues(alpha: .25)
          ..strokeWidth = math.max(1.5, s * .04),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(s * .05, -s * .44), width: s * .1, height: s * .18),
          Radius.circular(s * .03),
        ),
        Paint()..color = color,
      );
    case ListSymbolKind.rose:
      for (var petal = 0; petal < 5; petal++) {
        final angle = petal * math.pi * 2 / 5;
        canvas.drawCircle(
          Offset(math.cos(angle) * s * .22, math.sin(angle) * s * .22),
          s * .2,
          paint,
        );
      }
      canvas.drawCircle(Offset.zero, s * .16, Paint()..color = Colors.white.withValues(alpha: .85));
    case ListSymbolKind.rocket:
      final body = Path()
        ..moveTo(0, -s * .5)
        ..quadraticBezierTo(s * .26, -s * .18, s * .2, s * .18)
        ..lineTo(-s * .2, s * .18)
        ..quadraticBezierTo(-s * .26, -s * .18, 0, -s * .5)
        ..close();
      canvas.drawPath(body, paint);
      canvas.drawCircle(
        Offset(0, -s * .1),
        s * .11,
        Paint()..color = Colors.white.withValues(alpha: .9),
      );
      final flame = Path()
        ..moveTo(-s * .12, s * .2)
        ..lineTo(0, s * .5)
        ..lineTo(s * .12, s * .2)
        ..close();
      canvas.drawPath(flame, Paint()..color = color.withValues(alpha: .7));
    case ListSymbolKind.planet:
      canvas.drawCircle(Offset.zero, s * .34, paint);
      canvas.save();
      canvas.rotate(-math.pi / 9);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: s * .96, height: s * .24),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .06),
      );
      canvas.restore();
    case ListSymbolKind.wand:
      canvas.drawLine(
        Offset(-s * .32, s * .36),
        Offset(s * .24, -s * .3),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .06)
          ..strokeCap = StrokeCap.round,
      );
      canvas.save();
      canvas.translate(s * .3, -s * .38);
      canvas.drawPath(
        _starPath(s * .16, s * .07),
        Paint()..color = color,
      );
      canvas.restore();
    case ListSymbolKind.fedora:
      canvas.drawOval(
        Rect.fromCenter(center: Offset(0, s * .12), width: s * .92, height: s * .2),
        paint,
      );
      final dome = Path()
        ..moveTo(-s * .3, s * .12)
        ..quadraticBezierTo(-s * .3, -s * .36, 0, -s * .36)
        ..quadraticBezierTo(s * .3, -s * .36, s * .3, s * .12)
        ..close();
      canvas.drawPath(dome, paint);
    case ListSymbolKind.statuette:
      // An Oscar-style figure: head, tapering body, base.
      canvas.drawCircle(Offset(0, -s * .34), s * .13, paint);
      final body = Path()
        ..moveTo(-s * .08, -s * .2)
        ..lineTo(s * .08, -s * .2)
        ..lineTo(s * .16, s * .3)
        ..lineTo(-s * .16, s * .3)
        ..close();
      canvas.drawPath(body, paint);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-s * .22, s * .3, s * .22, s * .46),
          Radius.circular(s * .03),
        ),
        paint,
      );
    case ListSymbolKind.laurel:
      for (final side in <double>[-1, 1]) {
        for (var leaf = 0; leaf < 5; leaf++) {
          final angle = math.pi * (.15 + leaf * .16);
          canvas.save();
          canvas.translate(side * math.cos(angle) * s * .4, -math.sin(angle) * s * .4 + s * .1);
          canvas.rotate(side * (angle - math.pi / 2));
          canvas.drawOval(
            Rect.fromCenter(center: Offset.zero, width: s * .16, height: s * .07),
            paint,
          );
          canvas.restore();
        }
      }
    case ListSymbolKind.heart:
      canvas.drawPath(_heartPath(s), paint);
    case ListSymbolKind.balloon:
      canvas.drawOval(
        Rect.fromCenter(center: Offset(0, -s * .08), width: s * .62, height: s * .76),
        paint,
      );
      final knot = Path()
        ..moveTo(-s * .07, s * .28)
        ..lineTo(s * .07, s * .28)
        ..lineTo(0, s * .38)
        ..close();
      canvas.drawPath(knot, paint);
      final string = Path()
        ..moveTo(0, s * .38)
        ..quadraticBezierTo(s * .12, s * .46, 0, s * .52);
      canvas.drawPath(
        string,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, s * .04),
      );
    case ListSymbolKind.reel:
      canvas.drawCircle(
        Offset.zero,
        s * .44,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .07),
      );
      for (var hole = 0; hole < 4; hole++) {
        final angle = hole * math.pi / 2 + math.pi / 4;
        canvas.drawCircle(
          Offset(math.cos(angle) * s * .24, math.sin(angle) * s * .24),
          s * .08,
          paint,
        );
      }
      canvas.drawCircle(Offset.zero, s * .06, paint);
    case ListSymbolKind.magnifier:
      canvas.drawCircle(
        Offset.zero,
        s * .3,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .07),
      );
      canvas.drawLine(
        Offset(s * .22, s * .22),
        Offset(s * .48, s * .48),
        Paint()
          ..color = color
          ..strokeWidth = math.max(2, s * .07)
          ..strokeCap = StrokeCap.round,
      );
    case ListSymbolKind.moon:
      final crescent = Path()
        ..addOval(Rect.fromCircle(center: Offset.zero, radius: s * .42))
        ..addOval(Rect.fromCircle(center: Offset(s * .18, -s * .1), radius: s * .36))
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(crescent, paint);
    case ListSymbolKind.crystal:
      final gem = Path()
        ..moveTo(0, -s * .48)
        ..lineTo(s * .3, -s * .12)
        ..lineTo(0, s * .48)
        ..lineTo(-s * .3, -s * .12)
        ..close();
      canvas.drawPath(gem, paint);
      canvas.drawLine(
        Offset(-s * .3, -s * .12),
        Offset(s * .3, -s * .12),
        Paint()
          ..color = Colors.white.withValues(alpha: .5)
          ..strokeWidth = math.max(1.5, s * .04),
      );
    case ListSymbolKind.mask:
      canvas.drawCircle(Offset.zero, s * .44, paint);
      for (final eye in <double>[-s * .16, s * .16]) {
        canvas.drawArc(
          Rect.fromCircle(center: Offset(eye, -s * .08), radius: s * .09),
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = Colors.black.withValues(alpha: .55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(2, s * .05)
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawArc(
        Rect.fromCircle(center: Offset(0, s * .02), radius: s * .22),
        0,
        math.pi,
        false,
        Paint()
          ..color = Colors.black.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, s * .05)
          ..strokeCap = StrokeCap.round,
      );
    case ListSymbolKind.flame:
      final flame = Path()
        ..moveTo(0, -s * .48)
        ..quadraticBezierTo(s * .3, -s * .1, s * .26, s * .14)
        ..quadraticBezierTo(s * .22, s * .42, 0, s * .46)
        ..quadraticBezierTo(-s * .22, s * .42, -s * .26, s * .14)
        ..quadraticBezierTo(-s * .3, -s * .1, 0, -s * .48)
        ..close();
      canvas.drawPath(flame, paint);
    case ListSymbolKind.sparkle:
      canvas.drawPath(_sparklePath(s), paint);
  }
}

void _drawLetter(Canvas canvas, String letter, double size, Color color) {
  final painter = TextPainter(
    text: TextSpan(
      text: letter,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w900,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(
    canvas,
    Offset(-painter.width / 2, -painter.height / 2),
  );
}

Path _starPath(double outer, double inner) {
  final path = Path();
  for (var point = 0; point < 10; point++) {
    final angle = -math.pi / 2 + point * math.pi / 5;
    final radius = point.isEven ? outer : inner;
    final offset = Offset(math.cos(angle) * radius, math.sin(angle) * radius);
    if (point == 0) {
      path.moveTo(offset.dx, offset.dy);
    } else {
      path.lineTo(offset.dx, offset.dy);
    }
  }
  return path..close();
}

Path _batPath(double s) => Path()
  ..moveTo(0, s * .06)
  ..quadraticBezierTo(-s * .2, -s * .2, -s * .44, -s * .08)
  ..quadraticBezierTo(-s * .34, s * .06, -s * .25, s * .14)
  ..quadraticBezierTo(-s * .14, s * .03, 0, s * .17)
  ..quadraticBezierTo(s * .14, s * .03, s * .25, s * .14)
  ..quadraticBezierTo(s * .34, s * .06, s * .44, -s * .08)
  ..quadraticBezierTo(s * .2, -s * .2, 0, s * .06)
  ..close();

Path _shieldPath(double s) => Path()
  ..moveTo(-s * .4, -s * .34)
  ..quadraticBezierTo(0, -s * .44, s * .4, -s * .34)
  ..lineTo(s * .34, s * .08)
  ..quadraticBezierTo(s * .3, s * .3, 0, s * .48)
  ..quadraticBezierTo(-s * .3, s * .3, -s * .34, s * .08)
  ..close();

Path _boltPath(double s) => Path()
  ..moveTo(s * .1, -s * .5)
  ..lineTo(-s * .3, s * .08)
  ..lineTo(-s * .02, s * .08)
  ..lineTo(-s * .1, s * .5)
  ..lineTo(s * .3, -s * .08)
  ..lineTo(s * .02, -s * .08)
  ..close();

Path _coatPath(double s) => Path()
  ..moveTo(-s * .3, -s * .42)
  ..lineTo(s * .3, -s * .42)
  ..lineTo(s * .42, s * .46)
  ..lineTo(-s * .42, s * .46)
  ..close();

Path _crownPath(double s) => Path()
  ..moveTo(-s * .44, s * .32)
  ..lineTo(-s * .44, -s * .16)
  ..lineTo(-s * .22, s * .04)
  ..lineTo(0, -s * .3)
  ..lineTo(s * .22, s * .04)
  ..lineTo(s * .44, -s * .16)
  ..lineTo(s * .44, s * .32)
  ..close();

Path _ghostPath(double s) => Path()
  ..moveTo(-s * .34, s * .4)
  ..lineTo(-s * .34, -s * .05)
  ..quadraticBezierTo(-s * .34, -s * .42, 0, -s * .42)
  ..quadraticBezierTo(s * .34, -s * .42, s * .34, -s * .05)
  ..lineTo(s * .34, s * .4)
  ..quadraticBezierTo(s * .17, s * .28, 0, s * .4)
  ..quadraticBezierTo(-s * .17, s * .28, -s * .34, s * .4)
  ..close();

Path _heartPath(double s) => Path()
  ..moveTo(0, s * .42)
  ..cubicTo(-s * .62, 0, -s * .45, -s * .45, -s * .17, -s * .35)
  ..cubicTo(-s * .07, -s * .31, 0, -s * .21, 0, -s * .14)
  ..cubicTo(0, -s * .21, s * .07, -s * .31, s * .17, -s * .35)
  ..cubicTo(s * .45, -s * .45, s * .62, 0, 0, s * .42)
  ..close();

Path _sparklePath(double s) => Path()
  ..moveTo(0, -s * .5)
  ..quadraticBezierTo(s * .1, -s * .1, s * .5, 0)
  ..quadraticBezierTo(s * .1, s * .1, 0, s * .5)
  ..quadraticBezierTo(-s * .1, s * .1, -s * .5, 0)
  ..quadraticBezierTo(-s * .1, -s * .1, 0, -s * .5)
  ..close();

/// One symbol, drawn once, for franchise covers and previews.
class ListSymbolIcon extends StatelessWidget {
  const ListSymbolIcon({
    required this.symbol,
    required this.color,
    required this.size,
    this.saberColor,
    super.key,
  });

  final ListSymbol symbol;
  final Color color;
  final double size;
  final Color? saberColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _SingleSymbolPainter(
        symbol: symbol,
        color: color,
        saberColor: saberColor,
      ),
    );
  }
}

class _SingleSymbolPainter extends CustomPainter {
  const _SingleSymbolPainter({
    required this.symbol,
    required this.color,
    required this.saberColor,
  });

  final ListSymbol symbol;
  final Color color;
  final Color? saberColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    paintListSymbol(
      canvas,
      symbol,
      math.min(size.width, size.height),
      color,
      saberColor: saberColor,
    );
  }

  @override
  bool shouldRepaint(_SingleSymbolPainter oldDelegate) =>
      oldDelegate.symbol != symbol ||
      oldDelegate.color != color ||
      oldDelegate.saberColor != saberColor;
}

/// The floating symbols layer for a themed list detail screen.
///
/// [theme] supplies the symbols and their colours; [enabled] is the
/// user's effects toggle. Like the seasonal overlay, it stops animating
/// when the app is backgrounded or reduced motion is on, and it never
/// takes touches. Ten symbols drift slowly down the screen, swaying
/// and turning gently — a lightsaber theme cycles its blade colours,
/// everything else cycles the theme's three colours.
class ListThemeSymbolsOverlay extends StatefulWidget {
  const ListThemeSymbolsOverlay({
    required this.theme,
    required this.enabled,
    super.key,
  });

  final ListTheme theme;
  final bool enabled;

  @visibleForTesting
  static const int symbolCount = 10;

  @override
  State<ListThemeSymbolsOverlay> createState() =>
      _ListThemeSymbolsOverlayState();
}

class _ListThemeSymbolsOverlayState extends State<ListThemeSymbolsOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  late final _SymbolClock _clock;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
    _clock = _SymbolClock(_controller);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(ListThemeSymbolsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  void _syncAnimation() {
    if (!mounted) return;
    final media = MediaQuery.maybeOf(context);
    final reduceMotion =
        media?.disableAnimations == true || media?.accessibleNavigation == true;
    final shouldRun = widget.enabled && _appActive && !reduceMotion;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (!widget.enabled ||
        media.disableAnimations ||
        media.accessibleNavigation) {
      return const SizedBox.shrink();
    }
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            key: const Key('list-theme-symbols-canvas'),
            painter: _ListThemeSymbolsPainter(
              clock: _clock,
              theme: widget.theme,
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    _controller.dispose();
    super.dispose();
  }
}

/// Turns the repeating controller phase into a monotonically
/// increasing value, so individual symbols can wrap naturally without
/// the whole field jumping back every controller cycle. (The seasonal
/// overlay keeps its own copy of this idea; this one lives here so
/// this file does not reach into that file's test-only member.)
class _SymbolClock extends ChangeNotifier {
  _SymbolClock(this._controller) {
    _previousPhase = _controller.value;
    _value = _previousPhase;
    _controller.addListener(_tick);
  }

  final AnimationController _controller;
  double _previousPhase = 0;
  double _cycles = 0;
  double _value = 0;

  double get value => _value;

  void _tick() {
    final phase = _controller.value;
    if (phase < _previousPhase) _cycles += 1;
    _previousPhase = phase;
    _value = _cycles + phase;
    notifyListeners();
  }

  @override
  void dispose() {
    _controller.removeListener(_tick);
    super.dispose();
  }
}

class _ListThemeSymbolsPainter extends CustomPainter {
  _ListThemeSymbolsPainter({
    required _SymbolClock clock,
    required this.theme,
  }) : _clock = clock,
       super(repaint: clock);

  final _SymbolClock _clock;
  final ListTheme theme;

  double get _time => _clock.value;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final symbols = symbolsForTheme(theme.id);
    final colors = <Color>[theme.primary, theme.secondary, theme.tertiary];
    for (var i = 0; i < ListThemeSymbolsOverlay.symbolCount; i++) {
      final symbol = symbols[i % symbols.length];
      final depth = .45 + _unit(i * 11 + 2) * .8;
      final y = _wrap(_unit(i * 31 + 5) + _time * .012 * depth);
      final x = _unit(i * 19 + 9) * size.width +
          math.sin((_time * .6 + i) * math.pi) * 16 * depth;
      final scale = (.65 + _unit(i * 5) * .65) * depth;
      final symbolSize = 52 * scale;
      final color = symbol.kind == ListSymbolKind.lightsaber
          ? lightsaberColors[i % lightsaberColors.length]
          : colors[i % colors.length];
      canvas.save();
      canvas.translate(x, y * size.height);
      canvas.rotate(math.sin((_time * .8 + i) * math.pi) * .3);
      paintListSymbol(
        canvas,
        symbol,
        symbolSize,
        color.withValues(alpha: .55),
        saberColor: symbol.kind == ListSymbolKind.lightsaber
            ? color.withValues(alpha: .55)
            : null,
      );
      canvas.restore();
    }
  }

  static double _wrap(double value) => value - value.floorToDouble();

  static double _unit(int seed) {
    final value = math.sin(seed * 12.9898 + 78.233) * 43758.5453;
    return (value - value.floorToDouble()).abs();
  }

  @override
  bool shouldRepaint(_ListThemeSymbolsPainter oldDelegate) =>
      oldDelegate.theme != theme;
}
