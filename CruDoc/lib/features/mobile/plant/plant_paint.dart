import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';

/// The bowl and what grows in it. Everything about the bowl is drawn with
/// its foot at the origin; up is negative.

Paint _fill(Color c) => Paint()..color = c;

Paint _line(Color c, double width) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// Everything on the desk dims with the room. [area] is as much of it as
/// [draw] touches; the smaller, the cheaper.
void paintDimmed(
  Canvas canvas,
  Size size,
  double night,
  VoidCallback draw, {
  Rect? area,
}) {
  if (night <= 0) return draw();
  canvas.saveLayer(
    area ?? Offset.zero & size,
    Paint()
      ..colorFilter = ColorFilter.mode(
        Color.lerp(Colors.white, const Color(0xFFA7A5C0), night)!,
        BlendMode.modulate,
      ),
  );
  draw();
  canvas.restore();
}

const Offset _centre = Offset(0, -36);

/// The water stands three quarters of the way up the bowl; this is its
/// surface, seen at a slant.
const double _level = -50;
const Rect _surface = Rect.fromLTRB(-36.4, _level - 3.5, 36.4, _level + 3.5);

final Path _glass = Path.combine(
  PathOperation.intersect,
  Path()..addOval(Rect.fromCircle(center: _centre, radius: 39)),
  Path()..addRect(const Rect.fromLTRB(-45, -66, 45, 0)),
);

final Path _water = Path.combine(
  PathOperation.intersect,
  _glass,
  Path()..addRect(const Rect.fromLTRB(-45, _level, 45, 4)),
);

/// The roots, white and hair fine, trailing down from the foot of the stems: where
/// each starts, bends and ends.
const _roots = [
  (-1.0, -33.0, -16.0, -30.0, -27.0, -15.0),
  (-2.0, -24.0, -12.0, -19.0, -15.0, -8.0),
  (1.0, -22.0, 0.0, -13.0, 3.0, -6.0),
  (1.0, -27.0, 12.0, -20.0, 17.0, -9.0),
  (1.0, -36.0, 17.0, -33.0, 28.0, -21.0),
];

/// A thin wavy line from [from] to [end], bowed through [bend].
List<Offset> _wavy(Offset from, Offset bend, Offset end, double phase) {
  const steps = 18;
  final across = end - from;
  final length = math.max(0.001, across.distance);
  final side = Offset(-across.dy, across.dx) / length;
  return [
    for (var i = 0; i <= steps; i++)
      () {
        final t = i / steps;
        final along =
            from * ((1 - t) * (1 - t)) +
            bend * (2 * t * (1 - t)) +
            end * (t * t);
        // Two waves of different lengths, so no two bends look alike.
        final wave =
            math.sin(t * length * 0.55 + phase) * 1.3 +
            math.sin(t * length * 1.15 + phase * 2.7) * 0.55;
        return along + side * (wave * math.min(1, t * 3));
      }(),
  ];
}

void _strand(Canvas canvas, List<Offset> points, Paint paint) {
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (final p in points.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  canvas.drawPath(path, paint);
}

/// The roots grow out as the plant settles in, and sprout finer ones off
/// their sides.
void _paintRoots(Canvas canvas, int stage) {
  final reach = 0.45 + 0.55 * math.min(1, stage / 30);
  final main = _line(Colors.white, 0.7);
  final fine = _line(Colors.white, 0.4);
  for (var i = 0; i < _roots.length; i++) {
    if (stage < 6 && i.isOdd) continue;
    final (_, y0, x1, y1, x2, y2) = _roots[i];
    final from = Offset(x2 < 0 ? -1.8 : 2.2, y0);
    final root = _wavy(
      from,
      Offset.lerp(from, Offset(x1, y1), reach)!,
      Offset.lerp(from, Offset(x2, y2), reach)!,
      i * 1.7,
    );
    _strand(canvas, root, main);
    // Side roots, turn and turn about, shorter toward the tip.
    final count = stage < 14 ? 1 : 2;
    for (var k = 0; k < count; k++) {
      final at = 5 + k * 6 + (i + k) % 2;
      final start = root[at];
      final heading = (root[at + 1] - root[at - 1]).direction;
      final turn = (i + k).isEven ? 1.0 : -1.0;
      final out = heading + turn * (0.75 + 0.12 * ((i * 3 + k) % 4));
      final length = (8 - k * 2) * reach;
      final end =
          start + Offset.fromDirection(out, length) + Offset(0, length * 0.3);
      _strand(
        canvas,
        _wavy(
          start,
          start + Offset.fromDirection(out, length * 0.6),
          end,
          i + k * 2.1,
        ),
        fine,
      );
    }
  }
}

/// The shadow, then the water, roots and [bed] seen through the glass.
void paintBowlBack(Canvas canvas, int stage, PlantBed bed) {
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(0, 1), width: 70, height: 8),
    _fill(const Color(0x216B3F20)),
  );
  canvas.save();
  canvas.clipPath(_glass);
  canvas.drawPath(_glass, _fill(const Color(0x249CCFE0)));
  // Clearest just under the surface, deeper toward the bottom.
  const water = Rect.fromLTRB(-45, _level, 45, 4);
  canvas.drawRect(
    water,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x8592D2E0), Color(0xB366B4CA)],
      ).createShader(water),
  );
  canvas.drawOval(_surface, _fill(const Color(0xA6D6F2F6)));

  _paintRoots(canvas, stage);

  paintBed(canvas, bed);

  // The waterline: the far edge faint, the near one catching the light.
  canvas.drawArc(
    _surface,
    math.pi,
    math.pi,
    false,
    _line(const Color(0x8C7FB4C4), 0.8),
  );
  canvas.drawArc(
    _surface,
    0,
    math.pi,
    false,
    _line(const Color(0xF2FFFFFF), 1.3),
  );
  canvas.restore();
}

/// The stems standing in the water, then the glass over them. [stem] is
/// null while the bowl is still empty.
void paintBowlFront(Canvas canvas, Color? stem, int stage) {
  if (stem != null) {
    final paint = _line(stem, 1.9);
    canvas.drawPath(
      Path()
        ..moveTo(-1, -17)
        ..quadraticBezierTo(-1, -44, -7, -66),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(1, -20)
        ..quadraticBezierTo(4, -45, 4, -68),
      paint,
    );
    if (stage >= 10) {
      canvas.drawPath(
        Path()
          ..moveTo(0, -24)
          ..quadraticBezierTo(5, -48, 17, -65),
        paint,
      );
    }
  }
  // The edge of the glass, with a bright line just inside it.
  canvas.save();
  canvas.clipPath(_glass);
  canvas.drawCircle(_centre, 37, _line(const Color(0x8CFFFFFF), 1.6));
  canvas.restore();
  canvas.drawPath(_glass, _line(const Color(0xCC86ACBD), 1.5));
  // Two crisp reflections and a glint.
  canvas.drawArc(
    Rect.fromCircle(center: _centre, radius: 32),
    math.pi * 0.84,
    math.pi * 0.38,
    false,
    _line(const Color(0xF2FFFFFF), 3.4),
  );
  canvas.drawArc(
    Rect.fromCircle(center: _centre, radius: 32.5),
    math.pi * 0.07,
    math.pi * 0.17,
    false,
    _line(const Color(0xCCFFFFFF), 2),
  );
  canvas.drawCircle(
    const Offset(-24, -52),
    1.7,
    _fill(const Color(0xF2FFFFFF)),
  );
  // The rim.
  const rim = Rect.fromLTRB(-24, -69.8, 24, -62.4);
  canvas.drawOval(rim, _line(const Color(0xE686ACBD), 1.7));
  canvas.drawOval(rim.deflate(1.7), _line(const Color(0xCCFFFFFF), 0.9));
}

/// The leaves fanning out of the mouth, each on its own long stalk: stem
/// top, where the leaf begins, which way it points, size, colour, pattern,
/// and the stage it comes out. Only a few, with air between them.
const _crown = [
  (Offset(-7, -65), Offset(-15, -81), 2.25, 14.0, 2, 0, 0),
  (Offset(4, -67), Offset(14, -83), -2.5, 13.0, 1, 1, 0),
  (Offset(-7, -65), Offset(-5, -70), 0.2, 14.5, 2, 2, 0),
  (Offset(-7, -65), Offset(-30, -75), 1.35, 16.0, 1, 0, 12),
];

void paintCrown(Canvas canvas, PlantVariety variety, int stage) {
  for (final (stalk, at, turn, size, shade, mark, from) in _crown) {
    if (stage < from) continue;
    // The first three are there from the start, small.
    final grown = from == 0
        ? 0.64 + 0.36 * math.min(1, stage / 22)
        : math.min(1.0, (stage - from + 4) / 16);
    final base = Offset.lerp(stalk, at, grown)!;
    _stalk(canvas, stalk, base, variety.stem, 1.5);
    paintPlantLeaf(canvas, variety, base, turn, size * grown, shade, mark);
  }
}

/// A leaf's own stalk, arching up off the stem.
void _stalk(Canvas canvas, Offset from, Offset to, Color color, double width) {
  final over =
      Offset.lerp(from, to, 0.45)! + Offset(0, -(to - from).distance / 4);
  canvas.drawPath(
    Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(over.dx, over.dy, to.dx, to.dy),
    _line(color, width),
  );
}

/// How far back from a tip a leaf is still unfolding.
const double _unfolding = 22;

/// A vine as long as [grown] pixels. [shift] moves each point by how far
/// along the vine it is; [fade] sinks it into the wall, [into].
void paintVine(
  Canvas canvas,
  PlantVine vine,
  double grown,
  PlantVariety variety, {
  double fade = 0,
  Color into = Colors.white,
  Offset Function(double along)? shift,
}) {
  if (grown <= 0) return;
  final stem = fade <= 0 ? variety.stem : Color.lerp(variety.stem, into, fade)!;
  for (final strand in vine.strands) {
    final shown = strand.shown(grown);
    if (shown <= 0) continue;
    paintStem(
      canvas,
      strand,
      0,
      shown,
      _line(stem, strand.birth == 0 ? 1.8 : 1.3),
      shift: shift,
    );
  }
  for (final strand in vine.strands) {
    final shown = strand.shown(grown);
    if (shown <= 0) continue;
    Offset moved(double d) =>
        shift?.call(strand.birth == 0 ? d : strand.birth) ?? Offset.zero;
    for (final leaf in strand.leaves) {
      if (leaf.at >= shown) break;
      paintVineLeaf(
        canvas,
        leaf,
        shown,
        variety,
        stem,
        offset: moved(leaf.at),
        fade: fade,
        into: into,
      );
    }
    // The newest leaf, still small, at the very tip.
    if (shown > 3) {
      final way = strand.headingAt(shown) + const Offset(0, 0.35);
      paintPlantLeaf(
        canvas,
        variety,
        strand.pointAt(shown) + moved(shown),
        way.direction - math.pi / 2,
        math.min(8, 3.5 + shown * 0.3),
        3,
        2,
        fade: fade,
        into: into,
      );
    }
  }
}

/// A leaf on its short stalk, on a strand showing [shown] pixels.
void paintVineLeaf(
  Canvas canvas,
  PlantLeaf leaf,
  double shown,
  PlantVariety variety,
  Color stem, {
  Offset offset = Offset.zero,
  double fade = 0,
  Color into = Colors.white,
}) {
  final open = ((shown - leaf.at) / _unfolding).clamp(0.0, 1.0);
  final grow = 0.3 + 0.7 * open;
  final base = Offset.lerp(leaf.stalk, leaf.base, grow)! + offset;
  _stalk(canvas, leaf.stalk + offset, base, stem, 1.1);
  paintPlantLeaf(
    canvas,
    variety,
    base,
    leaf.turn,
    leaf.size * grow,
    leaf.shade,
    leaf.mark,
    fade: fade,
    into: into,
  );
}

/// The stem of [strand] between two distances along it.
void paintStem(
  Canvas canvas,
  PlantStrand strand,
  double from,
  double to,
  Paint paint, {
  Offset Function(double along)? shift,
}) {
  Offset moved(Offset p, double d) =>
      shift == null ? p : p + shift(strand.birth == 0 ? d : strand.birth);
  final start = moved(strand.pointAt(from), from);
  final path = Path()..moveTo(start.dx, start.dy);
  for (
    var i = (from / PlantStrand.step).floor() + 1;
    i * PlantStrand.step < to;
    i++
  ) {
    final p = moved(strand.points[i], i * PlantStrand.step);
    path.lineTo(p.dx, p.dy);
  }
  final end = moved(strand.pointAt(to), to);
  path.lineTo(end.dx, end.dy);
  canvas.drawPath(path, paint);
}

/// The goldfish, [seconds] into its slow round of the bowl. An [unwell]
/// one is pale, hardly moves, and keeps low by the pebbles.
void paintGoldfish(Canvas canvas, double seconds, {required bool unwell}) {
  final round = 2 * math.pi * seconds / (unwell ? 34 : 17);
  // A little left of the middle, away from the cup.
  final x = -3 + math.sin(round) * (unwell ? 6 : 13);
  final y = unwell
      ? -18.0 + math.sin(round * 2.3) * 0.5
      : -31.0 + math.sin(round * 2.3) * 2.8;
  // Foreshortens as it turns round at each end.
  var facing = (math.cos(round) * 3).clamp(-1.0, 1.0);
  if (facing.abs() < 0.2) facing = facing < 0 ? -0.2 : 0.2;
  final flick = math.sin(seconds * (unwell ? 2 : 4.5)) * (unwell ? 0.08 : 0.2);
  Color skin(Color c) => unwell
      ? Color.lerp(c, const Color(0xFFD9CDC2), 0.58)!.withValues(alpha: c.a)
      : c;
  final fin = _fill(skin(const Color(0xE6FF9330)));

  canvas.save();
  canvas.clipPath(_water);
  canvas.translate(x, y);
  canvas.scale(facing * 1.1, 1.1);
  if (unwell) canvas.rotate(0.16);

  // A long split tail that trails and sways; it droops when unwell.
  canvas.save();
  canvas.translate(-5.5, 0);
  canvas.rotate(flick);
  final spread = unwell ? 4.0 : 7.0;
  canvas.drawPath(
    Path()
      ..moveTo(1, -1.4)
      ..cubicTo(-3, -2, -5, -spread, -10.5, -spread)
      ..cubicTo(-8, -spread * 0.5, -6.5, -1.5, -5.5, 0)
      ..cubicTo(-6.5, 1.5, -8, spread * 0.5, -10, spread + 0.8)
      ..cubicTo(-5, spread, -3, 2, 1, 1.4)
      ..close(),
    fin,
  );
  final ray = _line(skin(const Color(0x99FFD08A)), 0.6);
  canvas.drawLine(const Offset(-1, -0.8), Offset(-7.5, -spread * 0.7), ray);
  canvas.drawLine(const Offset(-1, 0.8), Offset(-7.5, spread * 0.7), ray);
  canvas.restore();

  // The fin on its back, and the one underneath.
  canvas.drawPath(
    Path()
      ..moveTo(-3.5, -4)
      ..quadraticBezierTo(-2.5, unwell ? -7 : -10, 4.5, -4.5)
      ..close(),
    fin,
  );
  canvas.drawPath(
    Path()
      ..moveTo(-1, 4)
      ..quadraticBezierTo(-3, 8.5, -5.5, 7.5)
      ..quadraticBezierTo(-3.5, 5, -4, 3)
      ..close(),
    fin,
  );

  // A plump body, paler underneath.
  final body = Path()
    ..moveTo(9.5, 0.3)
    ..cubicTo(8.5, -4.5, 3, -6.2, -1, -5)
    ..cubicTo(-4, -4, -5.5, -1.8, -7, -1.2)
    ..lineTo(-7, 1.2)
    ..cubicTo(-5.5, 1.8, -4, 4.4, -0.5, 5.4)
    ..cubicTo(4, 6.4, 8.5, 4, 9.5, 0.3)
    ..close();
  canvas.drawPath(body, _fill(skin(const Color(0xFFF2681A))));
  canvas.save();
  canvas.clipPath(body);
  canvas.drawOval(
    const Rect.fromLTRB(-4, 0.8, 10, 8),
    _fill(skin(const Color(0xFFFFBE5C))),
  );
  canvas.drawOval(
    const Rect.fromLTRB(-2, -4.4, 4, -2.6),
    _fill(skin(const Color(0x99FFC27A))),
  );
  canvas.restore();
  // The gill, and the little fin beside it.
  canvas.drawArc(
    const Rect.fromLTRB(0.5, -3.5, 4.5, 3.5),
    -math.pi * 0.4,
    math.pi * 0.8,
    false,
    _line(skin(const Color(0x80B8440A)), 0.7),
  );
  canvas.drawPath(
    Path()
      ..moveTo(2.5, 1.5)
      ..quadraticBezierTo(0, 2.5 + flick * 4, -1.5, 5)
      ..quadraticBezierTo(2, 4.5, 2.5, 1.5),
    fin,
  );
  canvas.drawCircle(const Offset(6, -1.4), 1.7, _fill(const Color(0xFFFFF3DC)));
  canvas.drawCircle(
    const Offset(6.3, -1.4),
    1.05,
    _fill(const Color(0xFF2A1B12)),
  );
  canvas.restore();
}
