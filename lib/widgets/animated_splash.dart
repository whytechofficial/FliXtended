import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Animated launch splash built on the new vector F icon (charcoal + gold).
///
/// Short (~1.8s) and skippable: the three bars slide in staggered from the
/// left, a glass sheen sweeps across the F, the FLIXTENDED wordmark fades
/// in, then the whole overlay fades away to reveal the home screen.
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
/// with staggered slide-in bars and a glass sweep.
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
  static const _sheens = <List<Offset>>[
    [Offset(22, 46.5), Offset(84, 15.5), Offset(84, 18), Offset(22, 49)],
    [Offset(22, 66.6), Offset(66, 44.6), Offset(66, 47.1), Offset(22, 69.1)],
    [Offset(22, 82.7), Offset(42, 72.7), Offset(42, 75.2), Offset(22, 85.2)],
  ];
  static const _golds = <Color>[
    Color(0xFFE8C15A),
    Color(0xFFD4AF37),
    Color(0xFFB08A2E),
  ];
  static const _sheenAlphas = <double>[0.28, 0.18, 0.12];

  @override
  void paint(Canvas canvas, Size size) {
    // F bounding box in 108 space: x 20-86, y 12-99.2.
    final s = math.min(size.width / 66.0, size.height / 87.2);
    final ox = (size.width - 66.0 * s) / 2 - 20.0 * s;
    final oy = (size.height - 87.2 * s) / 2 - 12.0 * s;

    final union = Path();
    for (var i = 0; i < 3; i++) {
      final p = _window(t, 0.04 + i * 0.10, 0.38 + i * 0.10);
      if (p <= 0) continue;
      final dx = (1 - p) * -70.0;
      canvas.save();
      canvas.translate(dx, 0);
      canvas.translate(ox, oy);
      canvas.scale(s, s);
      canvas.drawPath(
          _poly(_bars[i]), Paint()..color = _golds[i].withValues(alpha: p));
      canvas.drawPath(
          _poly(_sheens[i]),
          Paint()
            ..color =
                Colors.white.withValues(alpha: _sheenAlphas[i] * p));
      canvas.restore();

      final moved = _poly(_bars[i]);
      final m = Matrix4.identity()
        ..translate(ox + dx, oy)
        ..scale(s, s);
      moved.transform(m.storage);
      union.addPath(moved, Offset.zero);
    }

    // Glass sweep across the F once the bars have landed.
    final sweep = _window(t, 0.45, 0.78);
    if (sweep > 0 && sweep < 1) {
      final bw = size.width * 0.38;
      final bx = -bw + (size.width + bw) * sweep;
      final alpha = 0.30 * math.sin(math.pi * sweep);
      final band = Path()
        ..moveTo(bx, -40)
        ..lineTo(bx + bw, -40 - 0.5 * bw)
        ..lineTo(bx + bw, size.height + 40 - 0.5 * bw)
        ..lineTo(bx, size.height + 40)
        ..close();
      canvas.save();
      canvas.clipPath(union);
      canvas.drawPath(
          band, Paint()..color = Colors.white.withValues(alpha: alpha));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _FLogoPainter old) => old.t != t;
}
