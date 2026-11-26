import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Animated launch splash built on the new vector F icon (charcoal + gold).
///
/// Short (~1.8s) and skippable: the three bars slide in staggered along
/// their own diagonal slant and settle exactly on the static native splash
/// F's position, the FLIXTENDED wordmark rises up from below, then the
/// whole overlay fades away to reveal the home screen. Shows once per
/// process launch. Tap anywhere to skip. Honors the OS "remove animations"
/// accessibility setting by jumping straight to the fade-out.
///
/// No sheen/sweep of any kind: beta86's white glass sweep caused a
/// white-flash defect (a white logo blinking on top of the gold F), so it
/// was removed in beta87 and stays removed — the motion here is the bars
/// and the wordmark only.
///
/// Replaces the old 4.4s cinematic version (silk ribbon + swirling trails),
/// which was never wired up and referenced image assets that don't exist.
class AnimatedSplash extends StatefulWidget {
  const AnimatedSplash({super.key, this.onDone});

  final VoidCallback? onDone;

  @override
  State<AnimatedSplash> createState() => _AnimatedSplashState();
}

/// Shows [child] with [AnimatedSplash] on top until the splash finishes.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.child});

  final Widget child;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    // The gate sits above the MaterialApp (see main.dart), so it has no
    // Directionality ancestor of its own: the Stack's default
    // AlignmentDirectional.topStart would throw on its first layout
    // (beta98 log: `switch (direction!)` on a null direction). LTR is the
    // neutral choice here — the splash is position-based, not text.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          widget.child,
          if (!_done)
            AnimatedSplash(onDone: () {
              if (mounted) setState(() => _done = true);
            }),
        ],
      ),
    );
  }
}

double _window(double t, double start, double end) {
  if (t <= start) return 0.0;
  if (t >= end) return 1.0;
  final x = (t - start) / (end - start);
  return x * x * (3 - 2 * x); // smoothstep
}

/// Fast start, gentle landing — for slide-ins that must stop dead on
/// their final position (the static native splash F's spot).
double _easeOutCubic(double x) => 1.0 - math.pow(1.0 - x, 3).toDouble();

class _AnimatedSplashState extends State<AnimatedSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          widget.onDone?.call();
          if (mounted) setState(() => _gone = true);
        }
      });
    if (ui.PlatformDispatcher.instance.accessibilityFeatures
        .disableAnimations) {
      _c.value = 0.88; // jump straight to the fade-out
    }
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _skip() {
    if (_c.isCompleted) return;
    _c.animateTo(1.0, duration: const Duration(milliseconds: 150));
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _skip,
        child: SizedBox.expand(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = _c.value;
              final overlayA = 1.0 - _window(t, 0.86, 1.0);
              // Wordmark rises from below while fading in (t 0.50-0.72),
              // instead of the beta87 plain fade.
              final wordP = _window(t, 0.50, 0.72);
              final wordE = _easeOutCubic(wordP);
              final wordDy = (1.0 - wordE) * 14.0;
              return Opacity(
                opacity: overlayA,
                child: Container(
                  color: const Color(0xFF111315),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Beta88: F slightly smaller (240x320 -> 216x288,
                        // -10%, same step as the launcher icon 0.82 -> 0.74)
                        // — Aadil: the splash F was gigantic.
                        SizedBox(
                          width: 216,
                          height: 288,
                          child: CustomPaint(
                            // Beta109 problem 1: the splash F is FIXED gold,
                            // never the theme accent. The splash gate sits
                            // above the MaterialApp (main.dart), so there is
                            // no Theme ancestor here at all — Theme.of
                            // returns Flutter's fallback light theme, whose
                            // primary is #6200EE (blue-violet), whatever the
                            // Material 3 theming toggle or the wallpaper
                            // colour says. That is why the splash was blue
                            // with the toggle OFF: the toggle was never
                            // consulted. A launch brand moment must not read
                            // the theme at all.
                            painter: _FLogoPainter(t: t),
                          ),
                        ),
                        const SizedBox(height: 26),
                        Transform.translate(
                          offset: Offset(0, wordDy),
                          child: Opacity(
                            opacity: wordP,
                            child: const Text(
                              'FLIXTENDED',
                              style: TextStyle(
                                color: Color(0xFFF5EFE0),
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'FigtreeSB',
                                letterSpacing: 8,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

Path _poly(List<Offset> points) {
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (final p in points.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  path.close();
  return path;
}

/// Paints the new F icon (same 108-viewport geometry as the launcher icon)
/// with staggered slide-in bars. Each bar slides in along its own diagonal
/// slant (down-left to up-right, 2:1) and fades in at the same time, ending
/// exactly on the static native splash F's position.
///
/// Handoff: the slide is modest — 26 units in 108-space (~95px at the
/// 240px render width, vs beta86's 70-unit / ~255px slide) — and the bars
/// fade in as they travel, so the static F underneath reads as dissolving
/// into the animated one rather than the F replaying from scratch. No
/// sheen/sweep of any kind (beta86's white sweep caused the white-flash
/// defect; beta87 removed it and it stays removed).
class _FLogoPainter extends CustomPainter {
  _FLogoPainter({required this.t});

  final double t;

  // Beta109 problem 1: the launch mark is FIXED gold, in every theme and
  // with the Material 3 theming toggle on or off — the splash is a brand
  // moment, not a theme-following logo. The stepped metallic shades are
  // the original v5 golds (#E8C15A / #D4AF37 / #B08A2E, from #D89838);
  // beta108 derived them from the theme accent, which the splash cannot
  // even see (it sits above the MaterialApp, so Theme.of fell back to
  // Flutter's default light theme and the F rendered blue-violet
  // #6200EE with the toggle OFF).
  static const List<Color> _shades = <Color>[
    Color(0xFFE8C15A),
    Color(0xFFD4AF37),
    Color(0xFFB08A2E),
  ];

  // Three bars of the F, 108-viewport coordinates (see
  // android/app/src/main/res/drawable/ic_launcher_foreground.xml).
  static const _bars = <List<Offset>>[
    [Offset(20, 45), Offset(86, 12), Offset(86, 22.1), Offset(20, 55.1)],
    [Offset(20, 65.1), Offset(68, 41.1), Offset(68, 51.2), Offset(20, 75.2)],
    [Offset(20, 81.2), Offset(44, 69.2), Offset(44, 87.2), Offset(20, 99.2)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // F bounding box in 108 space: x 20-86, y 12-99.2.
    final s = math.min(size.width / 66.0, size.height / 87.2);
    final ox = (size.width - 66.0 * s) / 2 - 20.0 * s;
    final oy = (size.height - 87.2 * s) / 2 - 12.0 * s;

    // Staggered slide-in along the bars' slant + fade-in. Each bar's
    // window is ~0.30 of the 1.8s timeline (~540ms), staggered 0.09
    // (~160ms) apart; easeOutCubic lands each bar gently on its final
    // position. Slide starts down-left along the bar's 2:1 slope and
    // travels 26 units (~95px) — modest vs beta86's 70 units.
    for (var i = 0; i < 3; i++) {
      final p = _window(t, 0.03 + i * 0.09, 0.33 + i * 0.09);
      if (p <= 0) continue;
      final e = _easeOutCubic(p);
      final dx = (1 - e) * -26.0;
      final dy = (1 - e) * 13.0;
      canvas.save();
      canvas.translate(ox + dx * s, oy + dy * s);
      canvas.scale(s, s);
      canvas.drawPath(
          _poly(_bars[i]), Paint()..color = _shades[i].withValues(alpha: p));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _FLogoPainter old) => old.t != t;
}
