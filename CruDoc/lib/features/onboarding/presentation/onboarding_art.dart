import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
// The Svayatta mark: fills a little with every finished step

/// The Svayatta logo's outline (public/images/Svayatta.svg on the website),
/// in its own 88 × 163 box.
const String _kSvayattaPathData =
    'M0 0 C3.44416862 -0.28867309 5.42931249 -0.34793529 8.421875 1.4765625 C22.63020524 14.58827665 35.49856668 33.39843724 37.2734375 53.0234375 C37.74752202 67.20950503 32.53438018 79.12050528 23.25 89.6875 C17.38218349 95.82520124 11.42801975 101.20963498 3.91796875 105.24609375 C3.20012207 105.63200684 2.48227539 106.01791992 1.74267578 106.41552734 C0.32146763 107.16321334 -1.11099074 107.89000564 -2.55517578 108.59228516 C-6.33439467 110.5477523 -7.80027344 111.64909701 -9.9765625 115.47265625 C-12.34318092 123.62936021 -9.9075823 130.73801723 -6 138 C-3.18381363 143.0376926 -0.26119834 148.00265156 2.8203125 152.8828125 C3.37460937 153.76710937 3.92890625 154.65140625 4.5 155.5625 C5.25796875 156.74005859 5.25796875 156.74005859 6.03125 157.94140625 C7 160 7 160 6 163 C-2.43846614 163.56007519 -8.86517945 158.76269009 -15.09375 153.4375 C-17.65936073 151.15224564 -20.13428817 148.78109397 -22.5859375 146.37451172 C-23.90767652 145.08974123 -25.26522142 143.84209647 -26.625 142.59765625 C-36.84972748 132.9959981 -44.46685838 121.2826988 -49 108 C-49.36544922 106.99646484 -49.36544922 106.99646484 -49.73828125 105.97265625 C-53.45042325 94.02814492 -51.14045045 80.98055734 -45.4921875 70.09375 C-36.79590589 55.69432557 -24.93200303 45.74279218 -10.19921875 38.0546875 C-5.72888311 35.18362945 -3.10840219 32.21016724 -0.6953125 27.3984375 C0.37869996 22.14905077 0.20678226 16.96601055 0.125 11.625 C0.11597656 10.50738281 0.10695312 9.38976562 0.09765625 8.23828125 C0.07418346 5.49196538 0.04134728 2.74609528 0 0 Z';
const Size _kSvayattaBox = Size(88, 163);

/// The logo's own gradient (website logo.png): Svayatta blue on the left
/// quarter, fading to near-white at the right edge. Brand colours, so
/// fixed rather than themed.
const _kSvayattaGradient = LinearGradient(
  colors: [Color(0xFF2384C6), Color(0xFF2384C6), Color(0xFFF4F8FC)],
  stops: [0, 0.26, 1],
);

Path? _svayattaPath;

/// Parses the logo's path data (absolute M, C and Z only), shifted as the
/// SVG's translate(51, 0) does.
Path _svayatta() {
  if (_svayattaPath != null) return _svayattaPath!;
  final tokens = RegExp(
    r'[MCZ]|-?\d*\.?\d+(?:e-?\d+)?',
  ).allMatches(_kSvayattaPathData).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  double n() => double.parse(tokens[i++]);
  String cmd = 'M';
  while (i < tokens.length) {
    final t = tokens[i];
    if (t == 'M' || t == 'C' || t == 'Z') {
      cmd = t;
      i++;
      if (cmd == 'Z') path.close();
      continue;
    }
    if (cmd == 'M') {
      path.moveTo(n() + 51, n());
      cmd = 'C';
    } else {
      path.cubicTo(n() + 51, n(), n() + 51, n(), n() + 51, n());
    }
  }
  return _svayattaPath = path;
}

/// The Svayatta mark as onboarding's companion. It fills with ink from the
/// bottom as steps are finished ([progress], 0–1), rippling each time the
/// level rises; the surface waves gently while it waits. A tap spins it a
/// full turn, sloshes the ink and throws a few sparks.
class SvayattaMark extends StatefulWidget {
  const SvayattaMark({super.key, required this.progress, this.height = 64});

  final double progress;
  final double height;

  @override
  State<SvayattaMark> createState() => _SvayattaMarkState();
}

class _SvayattaMarkState extends State<SvayattaMark>
    with TickerProviderStateMixin {
  /// The liquid surface, always moving (when motion is on).
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );

  /// The level, eased between steps.
  late final AnimationController _level = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 0,
  );
  double _from = 0, _to = 0;

  /// The ring that pulses out when the level rises.
  late final AnimationController _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  /// A tap: spin, slosh and sparks.
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool _motion = true;

  @override
  void initState() {
    super.initState();
    _to = widget.progress;
    _from = (widget.progress - 0.2).clamp(0.0, 1.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = onboardingMotionOn(context);
    if (_motion) {
      if (!_wave.isAnimating) _wave.repeat();
      if (_level.value == 0) _level.forward();
    } else {
      _wave.stop();
      _level.value = 1;
    }
  }

  @override
  void didUpdateWidget(SvayattaMark old) {
    super.didUpdateWidget(old);
    if (widget.progress != old.progress) {
      _from = _currentLevel;
      _to = widget.progress;
      if (_motion) {
        _level.forward(from: 0);
        if (_to > _from) _ripple.forward(from: 0);
      } else {
        _level.value = 1;
      }
    }
  }

  double get _currentLevel =>
      ui.lerpDouble(_from, _to, Curves.easeOutCubic.transform(_level.value))!;

  void _tap() {
    HapticFeedback.lightImpact();
    if (_motion) _spin.forward(from: 0);
  }

  @override
  void dispose() {
    _wave.dispose();
    _level.dispose();
    _ripple.dispose();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final h = widget.height;
    final w = h * _kSvayattaBox.width / _kSvayattaBox.height;
    return Semantics(
      label: 'Svayatta, ${(widget.progress * 100).round()} percent set up',
      button: true,
      child: GestureDetector(
        onTap: _tap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedBuilder(
          animation: Listenable.merge([_wave, _level, _ripple, _spin]),
          builder: (context, _) {
            final spin = Curves.easeOutCubic.transform(_spin.value);
            // Slosh: a big wave right after a tap that settles back.
            final slosh = math.sin(_spin.value * math.pi) * (1 - _spin.value);
            return SizedBox(
              width: h,
              height: h,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  CustomPaint(
                    size: Size.square(h),
                    painter: _RipplePainter(_ripple.value, c.accent),
                  ),
                  if (_spin.isAnimating)
                    CustomPaint(
                      size: Size.square(h * 1.8),
                      painter: _SparkPainter(_spin.value, c.accent, c.green),
                    ),
                  Transform.rotate(
                    angle: spin * 2 * math.pi,
                    child: Transform.scale(
                      scale: 1 + 0.12 * math.sin(_spin.value * math.pi),
                      child: CustomPaint(
                        size: Size(w, h),
                        painter: _MarkPainter(
                          level: _currentLevel,
                          wave: _wave.value,
                          slosh: slosh,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.level, required this.wave, required this.slosh});

  final double level;
  final double wave;
  final double slosh;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / _kSvayattaBox.width;
    final sy = size.height / _kSvayattaBox.height;
    final shape = _svayatta().transform(
      Matrix4.diagonal3Values(sx, sy, 1).storage,
    );
    final shader = _kSvayattaGradient.createShader(Offset.zero & size);
    // A soft shadow under the shape, tinted with the logo's blue.
    canvas.drawShadow(
      shape,
      const Color(0x662384C6),
      math.max(1.5, size.height / 28),
      true,
    );
    // Not yet filled: a faint ghost of the logo.
    canvas.drawPath(
      shape,
      Paint()
        ..shader = shader
        ..color = const Color(0x2E000000),
    );
    canvas.save();
    canvas.clipPath(shape);
    // The ink: full at level 1; a wave on its surface.
    final top = size.height * (1 - level);
    final amp = size.height * (0.025 + 0.06 * slosh.abs());
    final phase = wave * 2 * math.pi;
    final liquid = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += 2) {
      final y =
          top +
          math.sin(phase + x / size.width * 2 * math.pi) * amp +
          slosh * (x / size.width - 0.5) * size.height * 0.2;
      liquid.lineTo(x, level >= 1 ? -amp * 4 : y);
    }
    liquid
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(liquid, Paint()..shader = shader);
    // A paler second wave behind, for depth.
    final back = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += 2) {
      final y =
          top -
          amp * 0.6 +
          math.sin(phase * 1.3 + 1.7 + x / size.width * 2 * math.pi) * amp;
      back.lineTo(x, level >= 1 ? -amp * 4 : y);
    }
    back
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      back,
      Paint()
        ..shader = shader
        ..color = const Color(0x73000000),
    );
    canvas.restore();
    // A fine border in a faint logo blue, so the pale side keeps its edge.
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, size.height / 110)
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0x592384C6),
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.level != level || old.wave != wave || old.slosh != slosh;
}

class _RipplePainter extends CustomPainter {
  _RipplePainter(this.t, this.color);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (t == 0 || t == 1) return;
    final v = Curves.easeOutCubic.transform(t);
    canvas.drawCircle(
      size.center(Offset.zero),
      size.width * (0.3 + 0.45 * v),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * (1 - v) + 0.5
        ..color = color.withValues(alpha: color.a * 0.5 * (1 - v)),
    );
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.t != t;
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.t, this.a, this.b);

  final double t;
  final Color a;
  final Color b;

  @override
  void paint(Canvas canvas, Size size) {
    final v = Curves.easeOutCubic.transform(t);
    final fade = 1 - t;
    final centre = size.center(Offset.zero);
    final r = size.width / 2;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final ang = i * math.pi / 4 + t * 1.5;
      final dir = Offset(math.cos(ang), math.sin(ang));
      final colour = i.isEven ? a : b;
      p.color = colour.withValues(alpha: colour.a * fade);
      final from = centre + dir * r * (0.35 + 0.5 * v);
      canvas.drawLine(from, from + dir * r * 0.12 * fade, p);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.t != t;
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
