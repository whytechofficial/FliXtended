import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Animated launch splash built on the new vector F icon (charcoal + gold).
///
/// Short (~1.8s) and skippable: the three bars fade in staggered at their
/// final position (no slide — the static native splash F sits underneath,
/// so there is no positional jump on handoff), the FLIXTENDED wordmark
/// fades in, then the whole overlay fades away to reveal the home screen.
/// Shows once per process launch. Tap anywhere to skip.
/// Honors the OS "remove animations" accessibility setting by jumping
/// straight to the fade-out.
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
    return Stack(
      children: [
        widget.child,
        if (!_done)
          AnimatedSplash(onDone: () {
            if (mounted) setState(() => _done = true);
          }),
      ],
    );
  }
}

double _window(double t, double start, double end) {
  if (t <= start) return 0.0;
  if (t >= end) return 1.0;
  final x = (t - start) / (end - start);
  return x * x * (3 - 2 * x); // smoothstep
}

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
              final wordA = _window(t, 0.55, 0.75);
              return Opacity(
                opacity: overlayA,
                child: Container(
                  color: const Color(0xFF111315),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 240,
                          height: 320,
                          child: CustomPaint(
                            painter: _FLogoPainter(t: t),
                          ),
                        ),
                        const SizedBox(height: 26),
                        Opacity(
                          opacity: wordA,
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
/// with staggered opacity fade-in bars at their final position. No slide,
/// no white sheen: the static native splash F sits underneath, so the bars
/// must appear exactly where it already is.
class _FLogoPainter extends CustomPainter {
  _FLogoPainter({required this.t});

  final double t;

  // Three bars of the F, 108-viewport coordinates (see
  // android/app/src/main/res/drawable/ic_launcher_foreground.xml).
  static const _bars = <List<Offset>>[
    [Offset(20, 45), Offset(86, 12), Offset(86, 22.1), Offset(20, 55.1)],
    [Offset(20, 65.1), Offset(68, 41.1), Offset(68, 51.2), Offset(20, 75.2)],
    [Offset(20, 81.2), Offset(44, 69.2), Offset(44, 87.2), Offset(20, 99.2)],
  ];
  static const _golds = <Color>[
    Color(0xFFE8C15A),
    Color(0xFFD4AF37),
    Color(0xFFB08A2E),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // F bounding box in 108 space: x 20-86, y 12-99.2.
    final s = math.min(size.width / 66.0, size.height / 87.2);
    final ox = (size.width - 66.0 * s) / 2 - 20.0 * s;
    final oy = (size.height - 87.2 * s) / 2 - 12.0 * s;

    // Opacity fade-in only: bars stay at their final position so the
    // handoff from the static native splash F has no positional jump.
    for (var i = 0; i < 3; i++) {
      final p = _window(t, 0.04 + i * 0.10, 0.38 + i * 0.10);
      if (p <= 0) continue;
      canvas.save();
      canvas.translate(ox, oy);
      canvas.scale(s, s);
      canvas.drawPath(
          _poly(_bars[i]), Paint()..color = _golds[i].withValues(alpha: p));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _FLogoPainter old) => old.t != t;
}
