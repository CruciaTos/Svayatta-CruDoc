import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// How a cat's coat is marked.
enum CatMark {
  plain,

  /// Stripes on the forehead and flanks.
  tabby,

  /// Big blotches of the second and third colours.
  patches,

  /// A pale muzzle and bib in the second colour.
  tuxedo,

  /// Ears and the middle of the face in the second colour.
  points,

  /// Small spots of the second colour.
  spots,

  /// The right half in the second colour.
  split,

  /// A night sky: flecks of the second colour.
  stars,
}

const _dark = Color(0xFF4A2B1E);
const _light = Color(0xFFF6F1EA);

/// One cat the cup can be.
class CatCup {
  const CatCup(
    this.name,
    this.coat, {
    this.mark = CatMark.plain,
    this.second = _light,
    this.third,
    this.ink = _dark,
    this.eyes,
    this.otherEye,
  });

  final String name;
  final Color coat;
  final CatMark mark;
  final Color second;
  final Color? third;

  /// The whiskers and mouth: dark on a pale cat, pale on a dark one.
  final Color ink;

  /// The colour of the eyes; plain dark beads when null.
  final Color? eyes;

  /// For a cat with one eye of each colour.
  final Color? otherEye;

  /// Which cat a plant's owner gets. It comes from the seed, so it never
  /// changes.
  static CatCup of(int seed) =>
      all[math.Random(seed ^ 0xca7).nextInt(all.length)];

  static const peach = CatCup('Peach', Color(0xFFF4A97F));

  static const all = [
    peach,
    CatCup('Black', Color(0xFF35333A), ink: _light, eyes: Color(0xFFF2C53D)),
    CatCup('White', Color(0xFFF7F4EE), eyes: Color(0xFF5AA9DC)),
    CatCup('Grey', Color(0xFFA9ABB2), eyes: Color(0xFFD9B23C)),
    CatCup('Cream', Color(0xFFF5DDB4)),
    CatCup(
      'Russian blue',
      Color(0xFF7D8A9C),
      ink: _light,
      eyes: Color(0xFF7FCB6B),
    ),
    CatCup(
      'Ginger tabby',
      Color(0xFFF09A45),
      mark: CatMark.tabby,
      second: Color(0xFFC4651F),
    ),
    CatCup(
      'Silver tabby',
      Color(0xFFC3C6CB),
      mark: CatMark.tabby,
      second: Color(0xFF65686F),
      eyes: Color(0xFF6DBB62),
    ),
    CatCup(
      'Brown tabby',
      Color(0xFFB98D63),
      mark: CatMark.tabby,
      second: Color(0xFF6B4527),
      eyes: Color(0xFFCFC13F),
    ),
    CatCup(
      'Tuxedo',
      Color(0xFF2F2D33),
      mark: CatMark.tuxedo,
      eyes: Color(0xFF9AD45A),
    ),
    CatCup(
      'Calico',
      Color(0xFFF8F3EA),
      mark: CatMark.patches,
      second: Color(0xFFEE9A45),
      third: Color(0xFF3E3A40),
    ),
    CatCup(
      'Cow',
      Color(0xFFF8F5EF),
      mark: CatMark.patches,
      second: Color(0xFF34323A),
    ),
    CatCup(
      'Tortoiseshell',
      Color(0xFF4A342A),
      mark: CatMark.patches,
      second: Color(0xFFD27E36),
      third: Color(0xFF1F1714),
      ink: _light,
      eyes: Color(0xFFE8B43A),
    ),
    CatCup(
      'Siamese',
      Color(0xFFF1E1C6),
      mark: CatMark.points,
      second: Color(0xFF6A4636),
      ink: _light,
      eyes: Color(0xFF4FA8E0),
    ),
    CatCup(
      'Bengal',
      Color(0xFFE9B666),
      mark: CatMark.spots,
      second: Color(0xFF7A4A22),
      eyes: Color(0xFF7DBA4E),
    ),
    CatCup(
      'Odd-eyed',
      Color(0xFFFAF8F4),
      eyes: Color(0xFF4FA8E0),
      otherEye: Color(0xFFE5B533),
    ),
    CatCup(
      'Two-face',
      Color(0xFFEE9A45),
      mark: CatMark.split,
      second: Color(0xFF35333A),
      ink: _light,
      eyes: Color(0xFFF2D45A),
    ),
    CatCup(
      'Galaxy',
      Color(0xFF2E2A5C),
      mark: CatMark.stars,
      second: Color(0xFFFFF2B8),
      ink: _light,
      eyes: Color(0xFF7FE0E8),
    ),
  ];
}

Paint _fill(Color c) => Paint()..color = c;

Paint _line(Color c, double width) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round;

final Path _body = Path()
  ..moveTo(-16, -23)
  ..cubicTo(-16, -6, -10, 0, -5, 0)
  ..lineTo(5, 0)
  ..cubicTo(10, 0, 16, -6, 16, -23)
  ..close();

/// The cup of chai as [cat], with its foot at the origin; up is negative.
///
/// [blink] (0 to 1) shuts its eyes, contentedly; [ears] turns its left and
/// right ear, in radians, outward when positive.
void paintCatCup(
  Canvas canvas,
  CatCup cat, {
  double blink = 0,
  (double, double) ears = (0, 0),
}) {
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(2, 0), width: 40, height: 8),
    _fill(const Color(0x216B3F20)),
  );
  final pale = cat.coat.computeLuminance() > 0.2;
  final edge = pale
      ? Color.lerp(cat.coat, const Color(0xFF3B2418), 0.14)!
      : Color.lerp(cat.coat, const Color(0xFFFFFFFF), 0.14)!;
  final right = cat.mark == CatMark.split ? cat.second : cat.coat;

  // The handle.
  canvas.drawCircle(
    const Offset(16, -13),
    6.5,
    _line(
      cat.mark == CatMark.split ? Color.lerp(right, edge, 0.2)! : edge,
      3.5,
    ),
  );
  canvas.drawPath(_body, _fill(cat.coat));
  canvas.save();
  canvas.clipPath(_body);
  _markings(canvas, cat);
  canvas.restore();

  _ears(canvas, cat, ears);

  // The rim, and the chai inside it.
  const rim = Rect.fromLTRB(-16, -27, 16, -19);
  canvas.drawOval(
    rim,
    _fill(Color.lerp(cat.coat, const Color(0xFFFFFFFF), 0.3)!),
  );
  if (cat.mark == CatMark.split) {
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(0, -28, 17, -18));
    canvas.drawOval(
      rim,
      _fill(Color.lerp(right, const Color(0xFFFFFFFF), 0.3)!),
    );
    canvas.restore();
  }
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(0, -23), width: 26, height: 5),
    _fill(const Color(0xFFB9743F)),
  );
  _face(canvas, cat, blink);
}

void _markings(Canvas canvas, CatCup cat) {
  final second = _fill(cat.second);
  switch (cat.mark) {
    case CatMark.plain:
      break;
    case CatMark.tabby:
      for (final (x, length) in const [(-4.0, 4.0), (0.0, 5.5), (4.0, 4.0)]) {
        canvas.drawLine(
          Offset(x, -20),
          Offset(x * 0.85, -20 + length),
          _line(cat.second, 1.7),
        );
      }
      for (final side in const [-1.0, 1.0]) {
        for (final y in const [-17.0, -12.0, -7.0]) {
          canvas.drawLine(
            Offset(side * 17, y - 1),
            Offset(side * 11, y + 0.8),
            _line(cat.second, 1.7),
          );
        }
      }
    case CatMark.patches:
      canvas.drawPath(
        Path()
          ..moveTo(-18, -24)
          ..lineTo(-3, -24)
          ..cubicTo(-2, -17, -9, -13, -18, -14)
          ..close(),
        second,
      );
      canvas.drawPath(
        Path()
          ..moveTo(18, -12)
          ..cubicTo(10, -14, 5, -6, 9, 2)
          ..lineTo(18, 2)
          ..close(),
        second,
      );
      final third = _fill(cat.third ?? cat.second);
      canvas.drawPath(
        Path()
          ..moveTo(5, -24)
          ..lineTo(18, -24)
          ..lineTo(18, -17)
          ..cubicTo(11, -15, 5, -18, 5, -24)
          ..close(),
        third,
      );
      canvas.drawOval(const Rect.fromLTRB(-16, -6, -6, 3), third);
    case CatMark.tuxedo:
      canvas.drawPath(
        Path()
          ..moveTo(0, -17)
          ..cubicTo(2, -12, 10, -11, 9, -6)
          ..cubicTo(8, -2, 6, 0, 8, 2)
          ..lineTo(-8, 2)
          ..cubicTo(-6, 0, -8, -2, -9, -6)
          ..cubicTo(-10, -11, -2, -12, 0, -17)
          ..close(),
        second,
      );
    case CatMark.points:
      const mask = Rect.fromLTRB(-10.5, -18, 10.5, -1.5);
      canvas.drawOval(
        mask,
        Paint()
          ..shader = RadialGradient(
            colors: [cat.second, cat.second, cat.second.withValues(alpha: 0)],
            stops: const [0, 0.65, 1],
          ).createShader(mask),
      );
    case CatMark.spots:
      for (final (x, y, w) in const [
        (-11.0, -18.0, 3.6),
        (-13.0, -10.0, 2.8),
        (-7.0, -3.0, 3.2),
        (0.0, -18.5, 2.6),
        (11.0, -17.0, 3.2),
        (13.0, -9.0, 3.0),
        (8.0, -2.5, 3.4),
      ]) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: w, height: w * 0.75),
          second,
        );
      }
    case CatMark.split:
      canvas.drawRect(const Rect.fromLTRB(0, -28, 18, 4), second);
    case CatMark.stars:
      final random = math.Random(3);
      // Kept off the face, so the eyes and mouth read.
      const face = Rect.fromLTRB(-11, -17, 11, -4);
      for (var i = 0; i < 44; i++) {
        final at = Offset(
          random.nextDouble() * 30 - 15,
          -random.nextDouble() * 21,
        );
        final radius = 0.3 + random.nextDouble() * 0.5;
        if (!face.contains(at)) canvas.drawCircle(at, radius, second);
      }
  }
}

/// Its ears stand up from the rim, one each side.
void _ears(Canvas canvas, CatCup cat, (double, double) turn) {
  for (final side in const [-1.0, 1.0]) {
    final fur = switch (cat.mark) {
      CatMark.points => cat.second,
      CatMark.split when side > 0 => cat.second,
      CatMark.patches => side < 0 ? cat.second : cat.third ?? cat.second,
      _ => cat.coat,
    };
    // About the middle of its root, which stays behind the rim.
    canvas.save();
    canvas.translate(side * 11, -23.5);
    canvas.rotate(side < 0 ? -turn.$1 : turn.$2);
    canvas.translate(side * -11, 23.5);
    canvas.drawPath(
      Path()
        ..moveTo(side * 15.8, -22)
        ..quadraticBezierTo(side * 16, -29, side * 13.5, -31.5)
        ..quadraticBezierTo(side * 9.5, -29.5, side * 6.5, -25)
        ..close(),
      _fill(fur),
    );
    canvas.drawPath(
      Path()
        ..moveTo(side * 14, -25)
        ..quadraticBezierTo(side * 14.2, -28, side * 13, -29)
        ..quadraticBezierTo(side * 11, -27.8, side * 9.8, -25.8)
        ..close(),
      _fill(const Color(0xFFFFC4BC)),
    );
    canvas.restore();
  }
}

void _face(Canvas canvas, CatCup cat, double blink) {
  // The mouth sits on the pale bib or the dark mask, whatever the rest is.
  final mouth = cat.mark == CatMark.tuxedo ? _dark : cat.ink;
  for (final side in const [-1.0, 1.0]) {
    final eye = Offset(side * 5.2, -12.6);
    final iris = side > 0 ? cat.otherEye ?? cat.eyes : cat.eyes;
    if (blink > 0.7) {
      // Shut, and curving up: a happy cat.
      canvas.drawPath(
        Path()
          ..moveTo(eye.dx - 2.1, eye.dy + 0.5)
          ..quadraticBezierTo(eye.dx, eye.dy - 2, eye.dx + 2.1, eye.dy + 0.5),
        _line(cat.mark == CatMark.tuxedo ? _light : cat.ink, 1.05),
      );
    }
    canvas.save();
    canvas.translate(eye.dx, eye.dy);
    canvas.scale(1, blink > 0.7 ? 0 : 1 - blink);
    canvas.translate(-eye.dx, -eye.dy);
    if (iris == null) {
      canvas.drawOval(
        Rect.fromCenter(center: eye, width: 2.8, height: 3.4),
        _fill(cat.ink),
      );
    } else {
      canvas.drawOval(
        Rect.fromCenter(center: eye, width: 4, height: 4.2),
        _fill(iris),
      );
      canvas.drawOval(
        Rect.fromCenter(center: eye, width: 1.7, height: 3.2),
        _fill(const Color(0xFF17100D)),
      );
    }
    canvas.drawCircle(
      eye + const Offset(0.6, -0.9),
      0.6,
      _fill(const Color(0xFFFFFFFF)),
    );
    canvas.restore();
    canvas.drawOval(
      Rect.fromCenter(center: Offset(side * 8.4, -8.6), width: 4, height: 2.4),
      _fill(const Color(0x80F2787A)),
    );
    for (final (from, to) in const [
      (-10.4, -11.6),
      (-9.0, -8.8),
      (-7.6, -6.0),
    ]) {
      canvas.drawLine(
        Offset(side * 9.8, from),
        Offset(side * 13.8, to),
        _line(cat.mark == CatMark.tuxedo ? _light : cat.ink, 0.55),
      );
    }
  }
  // The nose, and the mouth curling away from it.
  canvas.drawPath(
    Path()
      ..moveTo(-1.4, -10)
      ..lineTo(1.4, -10)
      ..lineTo(0, -8.4)
      ..close(),
    _fill(const Color(0xFFE5707A)),
  );
  canvas.drawPath(
    Path()
      ..moveTo(-3, -7.2)
      ..quadraticBezierTo(-1.4, -5.4, 0, -8.2)
      ..quadraticBezierTo(1.4, -5.4, 3, -7.2),
    _line(mouth, 0.8),
  );
}
