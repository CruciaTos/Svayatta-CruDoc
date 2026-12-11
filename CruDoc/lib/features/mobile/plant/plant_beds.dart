import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// What lies at the bottom of the bowl. Which one a plant gets comes from its
/// seed, so it never changes.
enum PlantBed {
  whitePebbles('White pebbles'),
  sand('Sand'),
  blackGravel('Black gravel'),
  riverStones('River stones'),
  blueGravel('Blue gravel'),
  seaGlass('Sea glass');

  const PlantBed(this.label);

  final String label;

  static PlantBed of(int seed) =>
      values[math.Random(seed ^ 0x5eed).nextInt(values.length)];
}

/// Draws [bed] in the bowl's own measure: the bowl's foot at the origin, up
/// negative. The caller clips it to the glass.
void paintBed(Canvas canvas, PlantBed bed) {
  switch (bed) {
    case PlantBed.sand:
      _sand(canvas);
    case PlantBed.whitePebbles:
      _stones(canvas, const [
        Color(0xFFFDFBF5),
        Color(0xFFF3ECDD),
        Color(0xFFE6DDCB),
      ], width: 5.6);
    case PlantBed.blackGravel:
      _stones(
        canvas,
        const [
          Color(0xFF2F3033),
          Color(0xFF4A4C50),
          Color(0xFF1E1F22),
          Color(0xFF66686D),
        ],
        width: 4.4,
        sharp: true,
      );
    case PlantBed.riverStones:
      _stones(canvas, const [
        Color(0xFFB08A66),
        Color(0xFF8C7A68),
        Color(0xFFD2B48E),
        Color(0xFF9A9A94),
        Color(0xFF6F5B4B),
      ], width: 6.2);
    case PlantBed.blueGravel:
      // Mostly blue, with the odd red one.
      _stones(
        canvas,
        const [
          Color(0xFF1F5FC4),
          Color(0xFF2F7DE0),
          Color(0xFF17479A),
          Color(0xFF4A9BEF),
          Color(0xFF2468CF),
          Color(0xFF1B52AE),
          Color(0xFFD2463C),
        ],
        width: 4.2,
        sharp: true,
      );
    case PlantBed.seaGlass:
      _stones(canvas, const [
        Color(0xD966C7B4),
        Color(0xD98FD6A8),
        Color(0xD94FA9C2),
        Color(0xD9BFE8D8),
      ], width: 5.8);
  }
}

/// A shallow heap of small stones: rounded, or [sharp] cornered gravel.
void _stones(
  Canvas canvas,
  List<Color> colors, {
  required double width,
  bool sharp = false,
}) {
  final random = math.Random(11);
  final fill = Paint();
  // Back row first, each row lower and a little narrower, as the bowl is.
  for (final (y, half) in const [(-8.4, 26.0), (-5.0, 23.0), (-1.4, 18.0)]) {
    for (var x = -half; x <= half; x += width * 0.82) {
      final w = width * (0.75 + random.nextDouble() * 0.5);
      final at = Offset(
        x + (random.nextDouble() - 0.5) * 2,
        y + (random.nextDouble() - 0.5) * 2.2,
      );
      final color = colors[random.nextInt(colors.length)];
      final Path stone;
      if (sharp) {
        final turn = random.nextDouble() * math.pi;
        stone = Path()
          ..addPolygon([
            for (var i = 0; i < 5; i++)
              at +
                  Offset.fromDirection(
                    turn + i * 2 * math.pi / 5,
                    w * (0.42 + random.nextDouble() * 0.22),
                  ),
          ], true);
      } else {
        stone = Path()
          ..addOval(Rect.fromCenter(center: at, width: w, height: w * 0.72));
      }
      canvas.drawPath(
        stone.shift(const Offset(0, 0.7)),
        fill..color = const Color(0x4D3F3428),
      );
      canvas.drawPath(stone, fill..color = color);
      canvas.drawOval(
        Rect.fromCenter(
          center: at + Offset(-w * 0.14, -w * 0.13),
          width: w * 0.32,
          height: w * 0.16,
        ),
        fill..color = const Color(0x99FFFFFF),
      );
    }
  }
}

/// Fine sand with a gently uneven top, flecked, and two little stones on it.
void _sand(Canvas canvas) {
  final top = Path()
    ..moveTo(-36, -8)
    ..cubicTo(-24, -12.5, -14, -8, -4, -9.5)
    ..cubicTo(8, -11.5, 18, -13, 36, -8.5)
    ..lineTo(36, 4)
    ..lineTo(-36, 4)
    ..close();
  const area = Rect.fromLTRB(-36, -13, 36, 0);
  canvas.drawPath(
    top,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFF0D9A8), Color(0xFFCFA970)],
      ).createShader(area),
  );
  canvas.save();
  canvas.clipPath(top);
  final random = math.Random(5);
  final fleck = Paint();
  for (var i = 0; i < 110; i++) {
    canvas.drawCircle(
      Offset(random.nextDouble() * 64 - 32, -12 + random.nextDouble() * 12),
      0.35 + random.nextDouble() * 0.35,
      fleck
        ..color = i.isEven ? const Color(0xB38F6C3D) : const Color(0xCCFFF3D8),
    );
  }
  canvas.restore();
  for (final (x, y, w, color) in const [
    (-14.0, -9.8, 6.0, Color(0xFFB9A58C)),
    (13.0, -11.2, 4.4, Color(0xFFF7EFE0)),
  ]) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: w, height: w * 0.62),
      Paint()..color = color,
    );
  }
}
