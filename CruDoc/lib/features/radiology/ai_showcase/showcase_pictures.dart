// Simple drawn teeth for the showcase. Our own shapes, on purpose nothing like
// an X-ray, and every picture is stamped SAMPLE.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/radiology/ai_showcase/ai_results.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The word SAMPLE across [child], drawn over it.
class AiSampleStamp extends StatelessWidget {
  const AiSampleStamp({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _Stamp(context.cru.label.withValues(alpha: 0.18)),
    child: child,
  );
}

class _Stamp extends CustomPainter {
  const _Stamp(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final text = TextPainter(
      text: TextSpan(
        text: 'SAMPLE',
        style: CruType.title.w700.copyWith(
          fontFamily: CruType.family,
          fontSize: math.min(size.width / 5, size.height / 2.5),
          letterSpacing: 4,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(-math.atan(size.height / size.width / 2));
    text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
    canvas.restore();
    text.dispose();
  }

  @override
  bool shouldRepaint(_Stamp old) => old.color != color;
}

Rect aiScaled(Rect r, Size s) => Rect.fromLTRB(
  r.left * s.width,
  r.top * s.height,
  r.right * s.width,
  r.bottom * s.height,
);

/// Through the middle of each side, curving at each point, so it looks drawn.
Path _path(List<Offset> points, Size s) {
  final at = [for (final p in points) Offset(p.dx * s.width, p.dy * s.height)];
  Offset middle(int i) => Offset.lerp(at[i], at[(i + 1) % at.length], .5)!;
  final path = Path()
    ..moveTo(middle(at.length - 1).dx, middle(at.length - 1).dy);
  for (var i = 0; i < at.length; i++) {
    path.quadraticBezierTo(at[i].dx, at[i].dy, middle(i).dx, middle(i).dy);
  }
  return path..close();
}

Path _shape(List<Offset> outline, Rect? box, Size s) => outline.isNotEmpty
    ? _path(outline, s)
    : (Path()..addRRect(
        RRect.fromRectAndRadius(
          aiScaled(box!, s),
          const Radius.circular(CruRadius.keycap),
        ),
      ));

Paint _fill(Color color) => Paint()..color = color;

Paint _line(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeJoin = StrokeJoin.round
  ..strokeWidth = width;

/// The tooth outlines with their FDI numbers between the two rows.
class AiToothChartPainter extends CustomPainter {
  const AiToothChartPainter(this.teeth, this.selected, this.colors);

  final List<AiToothShape> teeth;
  final String? selected;
  final CruColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    for (final t in teeth) {
      final on = t.tooth == selected;
      final path = _shape(t.outline, t.box, size);
      canvas
        ..drawPath(path, _fill(on ? c.aiTint : c.inset))
        ..drawPath(path, _line(on ? c.ai : c.label3, on ? 2 : 1));
      final number = TextPainter(
        text: TextSpan(
          text: t.tooth,
          style: (on ? CruType.micro.w700 : CruType.micro.w500).tabular
              .copyWith(
                fontFamily: CruType.family,
                color: on ? c.ai : c.label2,
              ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = aiScaled(t.box, size);
      // Upper teeth (quadrants 1, 2, 5, 6) carry their number below.
      final upper = const {'1', '2', '5', '6'}.contains(t.tooth[0]);
      number.paint(
        canvas,
        Offset(
          box.center.dx - number.width / 2,
          upper ? box.bottom + 2 : box.top - number.height - 2,
        ),
      );
      number.dispose();
    }
  }

  @override
  bool shouldRepaint(AiToothChartPainter old) =>
      old.selected != selected || old.teeth != teeth || old.colors != colors;
}

/// One small film: three plain teeth and what was found, in violet.
class AiFilmPainter extends CustomPainter {
  const AiFilmPainter(this.film, this.selected, this.colors);

  final AiFilm film;

  /// Index into the film's findings.
  final int? selected;
  final CruColors colors;

  /// A two-root tooth, crown at the bottom, in a 0..1 box.
  static const _tooth = [
    Offset(.18, 0),
    Offset(.34, .06),
    Offset(.5, .4),
    Offset(.66, .06),
    Offset(.82, 0),
    Offset(.88, .5),
    Offset(1, .68),
    Offset(.94, .95),
    Offset(.7, 1),
    Offset(.5, .94),
    Offset(.3, 1),
    Offset(.06, .95),
    Offset(0, .68),
    Offset(.12, .5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final first = film.findings.firstOrNull?.tooth;
    final upper =
        first == null || const {'1', '2', '5', '6'}.contains(first[0]);
    for (var i = 0; i < 3; i++) {
      final path = _path([
        for (final p in _tooth)
          Offset(
            .06 + i * .31 + p.dx * .26,
            .08 + (upper ? p.dy : 1 - p.dy) * .84,
          ),
      ], size);
      canvas
        ..drawPath(path, _fill(c.inset))
        ..drawPath(path, _line(c.label3, 1));
    }
    for (var i = 0; i < film.findings.length; i++) {
      final f = film.findings[i];
      final on = i == selected;
      final path = _shape(f.outline, f.box, size);
      if (on) canvas.drawPath(path, _fill(c.ai.withValues(alpha: 0.3)));
      canvas.drawPath(path, _line(c.ai, on ? 3 : 1.5));
    }
  }

  @override
  bool shouldRepaint(AiFilmPainter old) =>
      old.selected != selected || old.film != film || old.colors != colors;
}
