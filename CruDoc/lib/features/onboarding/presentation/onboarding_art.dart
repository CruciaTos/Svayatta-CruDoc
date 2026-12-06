import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Line drawings for onboarding, all drawn in code (no image assets).

/// Ambient motion is off on low-end phones and with reduced motion.
bool onboardingMotionOn(BuildContext context) =>
    !LowEndMode.enabled.value && !MediaQuery.of(context).disableAnimations;

// ---------------------------------------------------------------------------
// Doodles (the celebration burst uses these)

enum _Doodle { plus, tooth, pulse, leaf, capsule, sparkle, ring, drop, wave }

/// A doodle centred on the origin, about [s] across.
Path _doodlePath(_Doodle kind, double s) {
  final h = s / 2;
  final p = Path();
  switch (kind) {
    case _Doodle.plus:
      p
        ..moveTo(-h, 0)
        ..lineTo(h, 0)
        ..moveTo(0, -h)
        ..lineTo(0, h);
    case _Doodle.sparkle:
      p
        ..moveTo(0, -h)
        ..quadraticBezierTo(0, 0, h, 0)
        ..quadraticBezierTo(0, 0, 0, h)
        ..quadraticBezierTo(0, 0, -h, 0)
        ..quadraticBezierTo(0, 0, 0, -h);
    case _Doodle.ring:
      p.addOval(Rect.fromCircle(center: Offset.zero, radius: h));
    case _Doodle.capsule:
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: s, height: s * 0.42),
        Radius.circular(s * 0.21),
      );
      p
        ..addRRect(r)
        ..moveTo(0, -s * 0.21)
        ..lineTo(0, s * 0.21);
    case _Doodle.tooth:
      p.addPath(
        toothPath(Rect.fromCenter(center: Offset.zero, width: s, height: s)),
        Offset.zero,
      );
    case _Doodle.pulse:
      p
        ..moveTo(-h, 0)
        ..lineTo(-h * 0.35, 0)
        ..lineTo(-h * 0.15, -h * 0.6)
        ..lineTo(h * 0.1, h * 0.55)
        ..lineTo(h * 0.3, -h * 0.2)
        ..lineTo(h * 0.42, 0)
        ..lineTo(h, 0);
    case _Doodle.leaf:
      p
        ..moveTo(-h, h)
        ..quadraticBezierTo(-h, -h, h, -h)
        ..quadraticBezierTo(h, h, -h, h)
        ..moveTo(-h, h)
        ..lineTo(h * 0.3, -h * 0.3);
    case _Doodle.drop:
      p
        ..moveTo(0, -h)
        ..quadraticBezierTo(h, h * 0.1, h * 0.6, h * 0.5)
        ..arcToPoint(
          Offset(-h * 0.6, h * 0.5),
          radius: Radius.circular(h * 0.7),
        )
        ..quadraticBezierTo(-h, h * 0.1, 0, -h);
    case _Doodle.wave:
      p.moveTo(-h, 0);
      for (var i = 0; i < 4; i++) {
        final x0 = -h + i * s / 4;
        p.quadraticBezierTo(
          x0 + s / 8,
          i.isEven ? -h * 0.35 : h * 0.35,
          x0 + s / 4,
          0,
        );
      }
  }
  return p;
}

/// A molar with two roots, fitted to [r].
Path toothPath(Rect r) {
  final w = r.width, h = r.height, l = r.left, t = r.top;
  Offset o(double x, double y) => Offset(l + x * w, t + y * h);
  return Path()
    ..moveTo(o(0.5, 0.16).dx, o(0.5, 0.16).dy)
    ..cubicTo(
      o(0.36, 0.04).dx,
      o(0.36, 0.04).dy,
      o(0.12, 0.06).dx,
      o(0.12, 0.06).dy,
      o(0.12, 0.34).dx,
      o(0.12, 0.34).dy,
    )
    ..cubicTo(
      o(0.12, 0.52).dx,
      o(0.12, 0.52).dy,
      o(0.22, 0.6).dx,
      o(0.22, 0.6).dy,
      o(0.26, 0.92).dx,
      o(0.26, 0.92).dy,
    )
    ..cubicTo(
      o(0.3, 0.98).dx,
      o(0.3, 0.98).dy,
      o(0.38, 0.96).dx,
      o(0.38, 0.96).dy,
      o(0.4, 0.86).dx,
      o(0.4, 0.86).dy,
    )
    ..lineTo(o(0.44, 0.66).dx, o(0.44, 0.66).dy)
    ..quadraticBezierTo(
      o(0.5, 0.6).dx,
      o(0.5, 0.6).dy,
      o(0.56, 0.66).dx,
      o(0.56, 0.66).dy,
    )
    ..lineTo(o(0.6, 0.86).dx, o(0.6, 0.86).dy)
    ..cubicTo(
      o(0.62, 0.96).dx,
      o(0.62, 0.96).dy,
      o(0.7, 0.98).dx,
      o(0.7, 0.98).dy,
      o(0.74, 0.92).dx,
      o(0.74, 0.92).dy,
    )
    ..cubicTo(
      o(0.78, 0.6).dx,
      o(0.78, 0.6).dy,
      o(0.88, 0.52).dx,
      o(0.88, 0.52).dy,
      o(0.88, 0.34).dx,
      o(0.88, 0.34).dy,
    )
    ..cubicTo(
      o(0.88, 0.06).dx,
      o(0.88, 0.06).dy,
      o(0.64, 0.04).dx,
      o(0.64, 0.04).dy,
      o(0.5, 0.16).dx,
      o(0.5, 0.16).dy,
    );
}

// ---------------------------------------------------------------------------
// Tile art

/// What a choice tile shows.
enum LineArt {
  stethoscope,
  tooth,
  physio,
  homeo,
  solo,
  clinic,
  manager,
  invite,
  whatsapp,
}

/// A line illustration that draws itself in once, then sits still.
class LineArtView extends StatelessWidget {
  const LineArtView({
    super.key,
    required this.art,
    required this.size,
    required this.color,
    this.accent,
  });

  final LineArt art;
  final double size;
  final Color color;

  /// The small highlight stroke (a plus, a spark); defaults to [color].
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final motion = onboardingMotionOn(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: motion ? 0 : 1, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => CustomPaint(
        size: Size.square(size),
        painter: _LineArtPainter(art, v, color, accent ?? color),
      ),
    );
  }
}

class _LineArtPainter extends CustomPainter {
  _LineArtPainter(this.art, this.progress, this.color, this.accent);

  final LineArt art;
  final double progress;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, s / 22)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final (main, highlight) = _artPaths(art, s);
    paint.color = color;
    canvas.drawPath(_partial(main, progress), paint);
    if (highlight != null) {
      paint.color = accent;
      canvas.drawPath(_partial(highlight, progress), paint);
    }
  }

  @override
  bool shouldRepaint(_LineArtPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.accent != accent ||
      old.art != art;
}

/// The first [t] of every contour of [path], for a draw-in.
Path _partial(Path path, double t) {
  if (t >= 1) return path;
  final out = Path();
  for (final m in path.computeMetrics()) {
    out.addPath(m.extractPath(0, m.length * t), Offset.zero);
  }
  return out;
}

(Path, Path?) _artPaths(LineArt art, double s) {
  Offset o(double x, double y) => Offset(x * s, y * s);
  switch (art) {
    case LineArt.stethoscope:
      final main = Path()
        ..moveTo(o(0.26, 0.12).dx, o(0.26, 0.12).dy)
        ..lineTo(o(0.26, 0.38).dx, o(0.26, 0.38).dy)
        ..quadraticBezierTo(
          o(0.26, 0.58).dx,
          o(0.26, 0.58).dy,
          o(0.42, 0.58).dx,
          o(0.42, 0.58).dy,
        )
        ..quadraticBezierTo(
          o(0.58, 0.58).dx,
          o(0.58, 0.58).dy,
          o(0.58, 0.38).dx,
          o(0.58, 0.38).dy,
        )
        ..lineTo(o(0.58, 0.12).dx, o(0.58, 0.12).dy)
        ..moveTo(o(0.42, 0.58).dx, o(0.42, 0.58).dy)
        ..lineTo(o(0.42, 0.7).dx, o(0.42, 0.7).dy)
        ..quadraticBezierTo(
          o(0.42, 0.88).dx,
          o(0.42, 0.88).dy,
          o(0.6, 0.88).dx,
          o(0.6, 0.88).dy,
        )
        ..quadraticBezierTo(
          o(0.76, 0.88).dx,
          o(0.76, 0.88).dy,
          o(0.76, 0.7).dx,
          o(0.76, 0.7).dy,
        )
        ..addOval(Rect.fromCircle(center: o(0.76, 0.62), radius: s * 0.08));
      final hi = Path()
        ..moveTo(o(0.2, 0.12).dx, o(0.2, 0.12).dy)
        ..lineTo(o(0.32, 0.12).dx, o(0.32, 0.12).dy)
        ..moveTo(o(0.52, 0.12).dx, o(0.52, 0.12).dy)
        ..lineTo(o(0.64, 0.12).dx, o(0.64, 0.12).dy);
      return (main, hi);
    case LineArt.tooth:
      final main = toothPath(
        Rect.fromLTWH(s * 0.16, s * 0.1, s * 0.68, s * 0.8),
      );
      final hi = Path()
        ..moveTo(o(0.34, 0.3).dx, o(0.34, 0.3).dy)
        ..quadraticBezierTo(
          o(0.36, 0.22).dx,
          o(0.36, 0.22).dy,
          o(0.44, 0.22).dx,
          o(0.44, 0.22).dy,
        );
      return (main, hi);
    case LineArt.physio:
      // A spine: five vertebrae along a gentle S, with a movement arc.
      final main = Path();
      for (var i = 0; i < 5; i++) {
        final y = 0.16 + i * 0.165;
        final x = 0.46 + 0.07 * math.sin((y - 0.16) * math.pi * 1.6);
        final r = Rect.fromCenter(
          center: o(x, y),
          width: s * (0.26 + i * 0.02),
          height: s * 0.085,
        );
        main.addPath(
          Path()
            ..addRRect(RRect.fromRectAndRadius(r, Radius.circular(s * 0.05))),
          Offset.zero,
        );
      }
      final hi = Path()
        ..moveTo(o(0.82, 0.3).dx, o(0.82, 0.3).dy)
        ..quadraticBezierTo(
          o(0.94, 0.5).dx,
          o(0.94, 0.5).dy,
          o(0.82, 0.7).dx,
          o(0.82, 0.7).dy,
        )
        ..moveTo(o(0.82, 0.7).dx, o(0.82, 0.7).dy)
        ..lineTo(o(0.88, 0.66).dx, o(0.88, 0.66).dy)
        ..moveTo(o(0.82, 0.7).dx, o(0.82, 0.7).dy)
        ..lineTo(o(0.81, 0.63).dx, o(0.81, 0.63).dy);
      return (main, hi);
    case LineArt.homeo:
      // A remedy dropper bottle, with sugar pills beside it.
      final main = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.36, s * 0.08, s * 0.54, s * 0.26),
            Radius.circular(s * 0.08),
          ),
        )
        ..addRect(Rect.fromLTRB(s * 0.32, s * 0.26, s * 0.58, s * 0.36))
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.22, s * 0.36, s * 0.68, s * 0.9),
            Radius.circular(s * 0.1),
          ),
        )
        ..moveTo(o(0.32, 0.56).dx, o(0.32, 0.56).dy)
        ..lineTo(o(0.58, 0.56).dx, o(0.58, 0.56).dy)
        ..moveTo(o(0.32, 0.7).dx, o(0.32, 0.7).dy)
        ..lineTo(o(0.5, 0.7).dx, o(0.5, 0.7).dy);
      final hi = Path()
        ..addOval(Rect.fromCircle(center: o(0.8, 0.84), radius: s * 0.05))
        ..addOval(Rect.fromCircle(center: o(0.86, 0.7), radius: s * 0.05))
        ..addOval(Rect.fromCircle(center: o(0.74, 0.72), radius: s * 0.05));
      return (main, hi);
    case LineArt.solo:
      final main = Path()
        ..addOval(Rect.fromCircle(center: o(0.5, 0.32), radius: s * 0.15))
        ..moveTo(o(0.2, 0.86).dx, o(0.2, 0.86).dy)
        ..quadraticBezierTo(
          o(0.5, 0.42).dx,
          o(0.5, 0.42).dy,
          o(0.8, 0.86).dx,
          o(0.8, 0.86).dy,
        );
      return (main, null);
    case LineArt.clinic:
      final main = Path()
        ..moveTo(o(0.14, 0.86).dx, o(0.14, 0.86).dy)
        ..lineTo(o(0.86, 0.86).dx, o(0.86, 0.86).dy)
        ..moveTo(o(0.22, 0.86).dx, o(0.22, 0.86).dy)
        ..lineTo(o(0.22, 0.36).dx, o(0.22, 0.36).dy)
        ..lineTo(o(0.5, 0.16).dx, o(0.5, 0.16).dy)
        ..lineTo(o(0.78, 0.36).dx, o(0.78, 0.36).dy)
        ..lineTo(o(0.78, 0.86).dx, o(0.78, 0.86).dy)
        ..moveTo(o(0.42, 0.86).dx, o(0.42, 0.86).dy)
        ..lineTo(o(0.42, 0.68).dx, o(0.42, 0.68).dy)
        ..lineTo(o(0.58, 0.68).dx, o(0.58, 0.68).dy)
        ..lineTo(o(0.58, 0.86).dx, o(0.58, 0.86).dy);
      final hi = Path()
        ..moveTo(o(0.5, 0.36).dx, o(0.5, 0.36).dy)
        ..lineTo(o(0.5, 0.54).dx, o(0.5, 0.54).dy)
        ..moveTo(o(0.41, 0.45).dx, o(0.41, 0.45).dy)
        ..lineTo(o(0.59, 0.45).dx, o(0.59, 0.45).dy);
      return (main, hi);
    case LineArt.manager:
      final main = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.24, s * 0.18, s * 0.76, s * 0.88),
            Radius.circular(s * 0.06),
          ),
        )
        ..moveTo(o(0.36, 0.42).dx, o(0.36, 0.42).dy)
        ..lineTo(o(0.64, 0.42).dx, o(0.64, 0.42).dy)
        ..moveTo(o(0.36, 0.56).dx, o(0.36, 0.56).dy)
        ..lineTo(o(0.64, 0.56).dx, o(0.64, 0.56).dy)
        ..moveTo(o(0.36, 0.7).dx, o(0.36, 0.7).dy)
        ..lineTo(o(0.52, 0.7).dx, o(0.52, 0.7).dy);
      final hi = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.38, s * 0.12, s * 0.62, s * 0.24),
            Radius.circular(s * 0.04),
          ),
        );
      return (main, hi);
    case LineArt.invite:
      final main = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.14, s * 0.3, s * 0.86, s * 0.8),
            Radius.circular(s * 0.06),
          ),
        )
        ..moveTo(o(0.14, 0.34).dx, o(0.14, 0.34).dy)
        ..lineTo(o(0.5, 0.58).dx, o(0.5, 0.58).dy)
        ..lineTo(o(0.86, 0.34).dx, o(0.86, 0.34).dy);
      final hi = Path()
        ..moveTo(o(0.72, 0.08).dx, o(0.72, 0.08).dy)
        ..lineTo(o(0.72, 0.2).dx, o(0.72, 0.2).dy)
        ..moveTo(o(0.66, 0.14).dx, o(0.66, 0.14).dy)
        ..lineTo(o(0.78, 0.14).dx, o(0.78, 0.14).dy);
      return (main, hi);
    case LineArt.whatsapp:
      final main = Path()
        ..addArc(
          Rect.fromCircle(center: o(0.52, 0.46), radius: s * 0.32),
          math.pi * 0.72,
          math.pi * 1.86,
        )
        ..lineTo(o(0.14, 0.86).dx, o(0.14, 0.86).dy)
        ..lineTo(o(0.27, 0.68).dx, o(0.27, 0.68).dy);
      final hi = Path()
        ..moveTo(o(0.4, 0.36).dx, o(0.4, 0.36).dy)
        ..quadraticBezierTo(
          o(0.42, 0.56).dx,
          o(0.42, 0.56).dy,
          o(0.64, 0.6).dx,
          o(0.64, 0.6).dy,
        );
      return (main, hi);
  }
}

// ---------------------------------------------------------------------------
// The sprout: reacts to every finished step

/// A small line-drawn plant that grows a leaf for each finished step and
/// blooms when onboarding is done. [growth] is the number of finished
/// steps; it animates between values on its own.
class OnboardingSprout extends StatelessWidget {
  const OnboardingSprout({
    super.key,
    required this.growth,
    required this.of,
    this.size = 64,
  });

  final int growth;
  final int of;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final motion = onboardingMotionOn(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: growth.toDouble()),
      duration: motion ? const Duration(milliseconds: 600) : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (_, g, _) => CustomPaint(
        size: Size.square(size),
        painter: _SproutPainter(
          g / of,
          stem: c.label2,
          leaf: c.green,
          bloom: c.accent,
        ),
      ),
    );
  }
}

class _SproutPainter extends CustomPainter {
  _SproutPainter(
    this.g, {
    required this.stem,
    required this.leaf,
    required this.bloom,
  });

  /// 0 (seed) to 1 (in bloom).
  final double g;
  final Color stem;
  final Color leaf;
  final Color bloom;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, s / 30)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = stem;
    // Pot.
    final pot = Path()
      ..moveTo(s * 0.3, s * 0.78)
      ..lineTo(s * 0.7, s * 0.78)
      ..lineTo(s * 0.64, s * 0.96)
      ..lineTo(s * 0.36, s * 0.96)
      ..close();
    canvas.drawPath(pot, p);
    // Stem grows from 0.06 s to 0.56 s tall.
    final top = s * 0.78 - (s * 0.08 + s * 0.48 * g);
    final stemPath = Path()
      ..moveTo(s * 0.5, s * 0.78)
      ..quadraticBezierTo(s * 0.46, (s * 0.78 + top) / 2, s * 0.5, top);
    canvas.drawPath(stemPath, p);
    // Leaves: one pair per quarter of growth, each scales in.
    p.color = leaf;
    for (var i = 0; i < 3; i++) {
      final at = (i + 0.6) / 4;
      final k = ((g - at) * 4).clamp(0.0, 1.0);
      if (k == 0) continue;
      final y = s * 0.74 - s * 0.14 * i;
      final left = i.isEven;
      canvas.save();
      canvas.translate(s * 0.5, y);
      canvas.scale(left ? -k : k, k);
      final l = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(s * 0.06, -s * 0.16, s * 0.22, -s * 0.12)
        ..quadraticBezierTo(s * 0.14, s * 0.02, 0, 0)
        ..moveTo(0, 0)
        ..lineTo(s * 0.14, -s * 0.08);
      canvas.drawPath(l, p);
      canvas.restore();
    }
    // Bloom over the last stretch.
    final b = ((g - 0.85) / 0.15).clamp(0.0, 1.0);
    if (b > 0) {
      p.color = bloom;
      final centre = Offset(s * 0.5, top);
      for (var i = 0; i < 6; i++) {
        final a = i * math.pi / 3 - math.pi / 2;
        canvas.drawCircle(
          centre + Offset(math.cos(a), math.sin(a)) * s * 0.09 * b,
          s * 0.06 * b,
          p,
        );
      }
      canvas.drawCircle(centre, s * 0.035 * b, p..style = PaintingStyle.fill);
    } else {
      // A bud at the tip.
      p
        ..color = leaf
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(s * 0.5, top), s * 0.03, p);
    }
  }

  @override
  bool shouldRepaint(_SproutPainter old) =>
      old.g != g || old.stem != stem || old.leaf != leaf || old.bloom != bloom;
}

// ---------------------------------------------------------------------------
// Celebration

/// One soft burst of line rays and tiny doodles, played once around its
/// child. Nothing when motion is off.
class CelebrationBurst extends StatefulWidget {
  const CelebrationBurst({super.key, required this.child, this.radius = 90});

  final Widget child;
  final double radius;

  @override
  State<CelebrationBurst> createState() => _CelebrationBurstState();
}

class _CelebrationBurstState extends State<CelebrationBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (onboardingMotionOn(context) && !_c.isAnimating && _c.value == 0) {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: OverflowBox(
              maxWidth: widget.radius * 2,
              maxHeight: widget.radius * 2,
              child: CustomPaint(
                size: Size.square(widget.radius * 2),
                painter: _BurstPainter(_c, c.accent, c.green, c.label3),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.t, this.a, this.b, this.ink) : super(repaint: t);

  final Animation<double> t;
  final Color a;
  final Color b;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final v = Curves.easeOutCubic.transform(t.value);
    if (v == 0 || v == 1) return;
    final fade = 1 - v;
    final centre = size.center(Offset.zero);
    final r = size.width / 2;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 12; i++) {
      final ang = i * math.pi / 6 + 0.2;
      final dir = Offset(math.cos(ang), math.sin(ang));
      final colour = [a, b, ink][i % 3];
      p.color = colour.withValues(alpha: colour.a * fade);
      final from = centre + dir * r * (0.35 + 0.45 * v);
      if (i.isEven) {
        canvas.drawLine(from, from + dir * r * 0.14 * fade, p);
      } else {
        canvas.save();
        canvas.translate(from.dx, from.dy);
        canvas.rotate(v * 1.2);
        canvas.drawPath(
          _doodlePath(i % 4 == 1 ? _Doodle.plus : _Doodle.sparkle, 10),
          p,
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => false;
}

/// A green disc whose check draws itself in after [delay].
class DrawnCheck extends StatelessWidget {
  const DrawnCheck({super.key, required this.progress, this.size = 22});

  /// 0–1: the disc grows over the first half, the check draws in after.
  final double progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CustomPaint(
      size: Size.square(size),
      painter: _CheckPainter(progress, c.green, c.onAccent),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.disc, this.tick);

  final double t;
  final Color disc;
  final Color tick;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final d = (t * 2).clamp(0.0, 1.0);
    canvas.drawCircle(
      size.center(Offset.zero),
      s / 2 * ui.lerpDouble(0.4, 1, d)!,
      Paint()..color = disc.withValues(alpha: disc.a * d),
    );
    final k = ((t - 0.5) * 2).clamp(0.0, 1.0);
    if (k == 0) return;
    final path = Path()
      ..moveTo(s * 0.28, s * 0.52)
      ..lineTo(s * 0.44, s * 0.68)
      ..lineTo(s * 0.73, s * 0.36);
    canvas.drawPath(
      _partial(path, k),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.11
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = tick,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t;
}
