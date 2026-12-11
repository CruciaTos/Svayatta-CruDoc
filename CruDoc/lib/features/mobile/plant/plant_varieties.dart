import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How seldom a variety turns up.
enum PlantRarity {
  common('Common'),
  uncommon('Uncommon'),
  rare('Rare'),
  unique('Unique');

  const PlantRarity(this.label);
  final String label;
}

/// The kinds of money plant (pothos) a person can be given; all real
/// cultivars but Ruby. [weight] is how often each one is dealt.
enum PlantVariety {
  goldenPothos('Golden Pothos', PlantRarity.common, 30, [
    Color(0xFF2E6B3B),
    Color(0xFF4A8C3E),
    Color(0xFF76AE3F),
    Color(0xFFA4C746),
  ]),
  jade(
    'Jade',
    PlantRarity.common,
    18,
    [
      Color(0xFF17492E),
      Color(0xFF205C37),
      Color(0xFF2C6F40),
      Color(0xFF45874A),
    ],
    vein: Color(0x66B9DDAE),
    stem: Color(0xFF4C7A40),
  ),
  neon(
    'Neon',
    PlantRarity.common,
    14,
    [
      Color(0xFF9DBE12),
      Color(0xFFB4D31B),
      Color(0xFFC9E32C),
      Color(0xFFDDEE55),
    ],
    vein: Color(0x99F8FFC4),
    stem: Color(0xFF93AC2C),
  ),
  marbleQueen('Marble Queen', PlantRarity.uncommon, 11, [
    Color(0xFF2F6B3C),
    Color(0xFF45813F),
    Color(0xFF599347),
    Color(0xFF86AF5C),
  ], outline: Color(0x8C5E8250)),
  nJoy('N\'Joy', PlantRarity.uncommon, 8, [
    Color(0xFF2D6E36),
    Color(0xFF3C8239),
    Color(0xFF519441),
    Color(0xFF6DA84A),
  ], outline: Color(0x995E8250)),
  globalGreen('Global Green', PlantRarity.uncommon, 7, [
    Color(0xFF1C4A2A),
    Color(0xFF245832),
    Color(0xFF2D6638),
    Color(0xFF3F7A40),
  ], vein: Color(0x8CE4F2BC)),
  cebuBlue(
    'Cebu Blue',
    PlantRarity.rare,
    4,
    [
      Color(0xFF4F7F7C),
      Color(0xFF669690),
      Color(0xFF7FAAA2),
      Color(0xFF9DC0B6),
    ],
    vein: Color(0xB3E3F2EE),
    stem: Color(0xFF66877A),
    width: 0.7,
    length: 1.32,
  ),
  manjula(
    'Manjula',
    PlantRarity.rare,
    3.5,
    [
      Color(0xFF5F8A64),
      Color(0xFF759C77),
      Color(0xFF8BAE89),
      Color(0xFFA3BF9C),
    ],
    vein: Color(0x80F4F2DC),
    outline: Color(0x806C8E68),
    width: 1.08,
  ),
  satin(
    'Satin',
    PlantRarity.rare,
    2.5,
    [
      Color(0xFF1F362C),
      Color(0xFF294337),
      Color(0xFF345142),
      Color(0xFF45634F),
    ],
    vein: Color(0x59C5D6CE),
    stem: Color(0xFF51704F),
  ),
  snowQueen(
    'Snow Queen',
    PlantRarity.unique,
    1.2,
    [
      Color(0xFFE3EAD3),
      Color(0xFFEDF1E0),
      Color(0xFFF5F6EB),
      Color(0xFFDDE9C8),
    ],
    vein: Color(0x807FA66A),
    outline: Color(0xCC7C9C6C),
    stem: Color(0xFF8DAA6C),
  ),
  ruby(
    'Ruby',
    PlantRarity.unique,
    0.8,
    [
      Color(0xFF6E0F26),
      Color(0xFF8C172F),
      Color(0xFFAA223C),
      Color(0xFFC63A52),
    ],
    vein: Color(0x8CFFC2CE),
    stem: Color(0xFF8E3B42),
  );

  const PlantVariety(
    this.label,
    this.rarity,
    this.weight,
    this.shades, {
    this.vein = const Color(0x73F1F7C8),
    this.stem = const Color(0xFF6E9447),
    this.outline,
    this.width = 1,
    this.length = 1,
  });

  final String label;
  final PlantRarity rarity;
  final double weight;

  /// Leaf colours: deep, middle, fresh, and the young one at a vine's tip.
  final List<Color> shades;
  final Color vein;
  final Color stem;

  /// Pale leaves need an edge to stand out from a light wall.
  final Color? outline;

  /// The leaf's shape, as a stretch of the usual heart.
  final double width;
  final double length;

  static PlantVariety deal(math.Random random) {
    var left =
        random.nextDouble() * values.fold<double>(0, (a, v) => a + v.weight);
    for (final v in values) {
      left -= v.weight;
      if (left <= 0) return v;
    }
    return goldenPothos;
  }
}

/// A heart-shaped leaf of size 1, stalk at the origin, tip pointing down.
final Path _heart = Path()
  ..moveTo(0, 0.08)
  ..cubicTo(-0.2, -0.28, -0.72, -0.02, -0.5, 0.4)
  ..cubicTo(-0.36, 0.7, -0.1, 0.78, 0, 1.05)
  ..cubicTo(0.1, 0.78, 0.36, 0.7, 0.5, 0.4)
  ..cubicTo(0.72, -0.02, 0.2, -0.28, 0, 0.08)
  ..close();

final Path _midrib = Path()
  ..moveTo(0, 0.08)
  ..quadraticBezierTo(0.07, 0.5, 0, 0.9);

/// Draws one leaf of [variety] with its stalk at [at]; [turn] is which way
/// the tip points (0 is down). [shade] picks the colour and [mark] the
/// pattern. [fade] sinks it toward [into], for leaves that are far back.
void paintPlantLeaf(
  Canvas canvas,
  PlantVariety variety,
  Offset at,
  double turn,
  double size,
  int shade,
  int mark, {
  double fade = 0,
  Color into = Colors.white,
}) {
  if (size <= 0.5) return;
  Color far(Color c) =>
      fade <= 0 ? c : Color.lerp(c, into, fade)!.withValues(alpha: c.a);
  Paint fill(Color c) => Paint()..color = far(c);

  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.rotate(turn);
  canvas.scale(size * variety.width, size * variety.length);
  canvas.drawPath(_heart, fill(variety.shades[shade]));

  if (_hasPattern(variety, mark)) {
    canvas.save();
    canvas.clipPath(_heart);
    // Half the leaves carry the pattern the other way round.
    if (mark.isOdd) canvas.scale(-1, 1);
    _pattern(canvas, variety, mark, fill);
    canvas.restore();
  }

  canvas.drawPath(
    _midrib,
    Paint()
      ..color = far(variety.vein)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 0.9 / size,
  );
  final edge = variety.outline;
  if (edge != null) {
    canvas.drawPath(
      _heart,
      Paint()
        ..color = far(edge)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8 / size,
    );
  }
  canvas.restore();
}

bool _hasPattern(PlantVariety v, int mark) => switch (v) {
  PlantVariety.jade || PlantVariety.neon => false,
  // Not every leaf of a golden pothos is streaked.
  PlantVariety.goldenPothos => mark < 3,
  _ => true,
};

void _pattern(
  Canvas canvas,
  PlantVariety variety,
  int mark,
  Paint Function(Color) fill,
) {
  void oval(Color c, double x, double y, double w, double h) => canvas.drawOval(
    Rect.fromCenter(center: Offset(x, y), width: w, height: h),
    fill(c),
  );
  Paint stroke(Color c, double width) => fill(c)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = width;

  switch (variety) {
    case PlantVariety.jade:
    case PlantVariety.neon:
      break;
    case PlantVariety.goldenPothos:
      // Ragged streaks of cream-yellow running out from the midrib.
      const gold = Color(0xE6E6E478);
      const cream = Color(0xE6F4F0B0);
      canvas.drawPath(
        Path()
          ..moveTo(0.03, 0.3)
          ..cubicTo(0.16, 0.22, 0.2, 0.08, 0.46, 0.08)
          ..cubicTo(0.34, 0.18, 0.44, 0.22, 0.58, 0.24)
          ..cubicTo(0.34, 0.28, 0.26, 0.42, 0.03, 0.52)
          ..close(),
        fill(gold),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0.05, 0.38)
          ..quadraticBezierTo(0.2, 0.28, 0.34, 0.2)
          ..quadraticBezierTo(0.2, 0.36, 0.05, 0.46)
          ..close(),
        fill(cream),
      );
      // Some leaves have just the one.
      if (mark == 2) break;
      canvas.drawPath(
        Path()
          ..moveTo(-0.02, 0.46)
          ..cubicTo(-0.16, 0.42, -0.26, 0.3, -0.56, 0.32)
          ..cubicTo(-0.36, 0.4, -0.42, 0.46, -0.46, 0.54)
          ..cubicTo(-0.24, 0.5, -0.16, 0.58, -0.02, 0.62)
          ..close(),
        fill(gold),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0.02, 0.6)
          ..quadraticBezierTo(0.18, 0.56, 0.38, 0.5)
          ..quadraticBezierTo(0.2, 0.68, 0.02, 0.76)
          ..close(),
        fill(gold),
      );
      oval(cream, -0.24, 0.18, 0.1, 0.07);
    case PlantVariety.marbleQueen:
      const cream = Color(0xFFF3EFD0);
      canvas.drawPath(
        Path()
          ..moveTo(0.04, 0.1)
          ..cubicTo(0.3, -0.08, 0.7, 0.1, 0.52, 0.32)
          ..cubicTo(0.34, 0.34, 0.36, 0.5, 0.16, 0.48)
          ..cubicTo(0.2, 0.34, 0.06, 0.3, 0.04, 0.1),
        fill(cream),
      );
      canvas.drawPath(
        Path()
          ..moveTo(-0.56, 0.3)
          ..cubicTo(-0.3, 0.28, -0.3, 0.46, -0.08, 0.52)
          ..cubicTo(-0.14, 0.62, -0.28, 0.54, -0.28, 0.72)
          ..lineTo(-0.56, 0.62)
          ..close(),
        fill(cream),
      );
      oval(cream, 0.24, 0.66, 0.16, 0.26);
      oval(cream, -0.26, 0.12, 0.2, 0.1);
      oval(cream, -0.06, 0.78, 0.09, 0.2);
      oval(cream, 0.38, 0.48, 0.14, 0.08);
      oval(const Color(0xB3C9DC9A), -0.14, 0.3, 0.12, 0.2);
      oval(const Color(0xB3C9DC9A), 0.08, 0.6, 0.08, 0.12);
    case PlantVariety.nJoy:
      const white = Color(0xFFFAF9EF);
      canvas.drawPath(
        Path()
          ..moveTo(-0.8, -0.2)
          ..lineTo(-0.24, -0.1)
          ..lineTo(-0.2, 0.22)
          ..lineTo(-0.32, 0.3)
          ..lineTo(-0.22, 0.56)
          ..lineTo(-0.8, 0.66)
          ..close(),
        fill(white),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0.8, 0.34)
          ..lineTo(0.26, 0.44)
          ..lineTo(0.26, 0.58)
          ..lineTo(0.08, 0.7)
          ..lineTo(0.02, 1.2)
          ..lineTo(0.8, 1.2)
          ..close(),
        fill(white),
      );
    case PlantVariety.globalGreen:
      canvas.drawPath(
        Path()
          ..moveTo(0, 0.1)
          ..cubicTo(-0.22, 0.04, -0.38, 0.22, -0.25, 0.36)
          ..cubicTo(-0.36, 0.5, -0.12, 0.5, -0.13, 0.66)
          ..cubicTo(-0.1, 0.8, -0.02, 0.72, 0.01, 0.9)
          ..cubicTo(0.08, 0.68, 0.3, 0.64, 0.2, 0.47)
          ..cubicTo(0.38, 0.36, 0.3, 0.12, 0.12, 0.2)
          ..close(),
        fill(const Color(0xFFB6D667)),
      );
      oval(const Color(0xFF86B351), -0.04, 0.38, 0.14, 0.34);
    case PlantVariety.cebuBlue:
      final silver = stroke(const Color(0x8CD8ECE8), 0.045);
      for (final y in const [0.2, 0.4, 0.6]) {
        for (final side in const [-1.0, 1.0]) {
          canvas.drawLine(
            Offset(0.02 * side, y),
            Offset(0.42 * side, y + 0.18),
            silver,
          );
        }
      }
    case PlantVariety.manjula:
      canvas.drawPath(
        Path()
          ..moveTo(-0.06, 0.02)
          ..cubicTo(-0.5, 0.16, -0.08, 0.34, -0.34, 0.5)
          ..cubicTo(-0.46, 0.62, -0.22, 0.66, -0.18, 0.8),
        stroke(const Color(0xFFF5F1D9), 0.19),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0.46, 0.14)
          ..cubicTo(0.1, 0.22, 0.46, 0.42, 0.16, 0.52)
          ..cubicTo(-0.02, 0.62, 0.22, 0.76, 0.04, 0.96),
        stroke(const Color(0xFFF5F1D9), 0.13),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0.12, 0.02)
          ..cubicTo(0.34, 0.14, 0.02, 0.26, 0.2, 0.34),
        stroke(const Color(0xFFD5E0CF), 0.09),
      );
      oval(const Color(0xFFF5F1D9), 0.34, 0.62, 0.18, 0.12);
    case PlantVariety.satin:
      const silver = Color(0xFFBFD1C8);
      for (final (x, y, r) in const [
        (-0.3, 0.14, 0.085),
        (-0.4, 0.38, 0.055),
        (-0.2, 0.34, 0.04),
        (-0.24, 0.58, 0.075),
        (0.26, 0.2, 0.065),
        (0.38, 0.4, 0.08),
        (0.18, 0.44, 0.035),
        (0.2, 0.66, 0.055),
        (-0.06, 0.76, 0.035),
      ]) {
        oval(silver, x, y, r * 2, r * 1.7);
      }
    case PlantVariety.snowQueen:
      for (final (x, y, w, h) in const [
        (-0.28, 0.22, 0.16, 0.09),
        (0.3, 0.36, 0.1, 0.2),
        (-0.12, 0.5, 0.07, 0.12),
        (0.14, 0.14, 0.06, 0.06),
        (-0.34, 0.46, 0.08, 0.06),
        (0.1, 0.7, 0.12, 0.07),
        (-0.14, 0.72, 0.05, 0.05),
        (0.36, 0.2, 0.05, 0.05),
      ]) {
        oval(
          mark < 2 ? const Color(0xFF5E9448) : const Color(0xFF8CB35E),
          x,
          y,
          w,
          h,
        );
      }
    case PlantVariety.ruby:
      for (final (x, y, w, h) in const [
        (-0.28, 0.2, 0.13, 0.09),
        (0.26, 0.3, 0.09, 0.19),
        (-0.18, 0.52, 0.06, 0.1),
        (0.12, 0.58, 0.07, 0.07),
        (0.36, 0.14, 0.05, 0.05),
        (-0.36, 0.4, 0.07, 0.05),
        (0.02, 0.78, 0.05, 0.09),
      ]) {
        oval(const Color(0xE6F6A0B6), x, y, w, h);
      }
  }
}
