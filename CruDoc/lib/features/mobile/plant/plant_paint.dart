import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_clips.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_director.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_sprites.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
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
        // Kept gentle: a tight zig-zag reads as a crack in the glass.
        final wave =
            math.sin(t * length * 0.3 + phase) * 0.9 +
            math.sin(t * length * 0.7 + phase * 2.7) * 0.25;
        return along + side * (wave * math.min(1, t * 3));
      }(),
  ];
}

/// A root: smooth through [points], [from] wide at the start thinning to
/// [to] at the tip, like a real root and unlike a crack's even line.
void _strand(
  Canvas canvas,
  List<Offset> points,
  Paint paint, {
  required double from,
  required double to,
}) {
  final n = points.length - 1;
  for (var i = 0; i < n; i++) {
    // Each piece runs mid-point to mid-point, curved through the point
    // between, so there are no corners.
    final a = i == 0 ? points[0] : (points[i - 1] + points[i]) / 2;
    final b = (points[i] + points[i + 1]) / 2;
    final c = i == 0 ? (points[0] + points[1]) / 2 : points[i];
    final end = i == n - 1 ? points[n] : b;
    paint.strokeWidth = from + (to - from) * (i / n);
    canvas.drawPath(
      Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(c.dx, c.dy, end.dx, end.dy),
      paint,
    );
  }
}

/// The roots grow out as the plant settles in, and sprout finer ones off
/// their sides.
void _paintRoots(Canvas canvas, int stage) {
  final reach = 0.45 + 0.55 * math.min(1, stage / 30);
  // Cream, a little see-through and soft, as roots look under water;
  // crisp white hairlines look like the glass has cracked.
  Paint root() =>
      _line(const Color(0xB8F3E7CC), 1)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.35);
  final main = root();
  final fine = root()..color = const Color(0x8CF3E7CC);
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
    _strand(canvas, root, main, from: 1.5, to: 0.5);
    // Side roots, turn and turn about, shorter toward the tip.
    final count = stage < 14 ? 1 : 2;
    for (var k = 0; k < count; k++) {
      final at = 5 + k * 6 + (i + k) % 2;
      final start = root[at];
      final heading = (root[at + 1] - root[at - 1]).direction;
      final turn = (i + k).isEven ? 1.0 : -1.0;
      // A narrow fork that droops with the water, not a sharp branch.
      final out = heading + turn * (0.4 + 0.08 * ((i * 3 + k) % 4));
      final length = (8 - k * 2) * reach;
      final end =
          start + Offset.fromDirection(out, length) + Offset(0, length * 0.5);
      _strand(
        canvas,
        _wavy(
          start,
          start + Offset.fromDirection(out, length * 0.6),
          end,
          i + k * 2.1,
        ),
        fine,
        from: 0.7,
        to: 0.3,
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

  // Two shafts of light slanting down through it.
  for (final (x, w) in const [(-17.0, 9.0), (1.0, 5.0)]) {
    canvas.drawPath(
      Path()
        ..moveTo(x, _level)
        ..lineTo(x + w, _level)
        ..lineTo(x + w * 1.7 + 15, 4)
        ..lineTo(x + 12, 4)
        ..close(),
      _fill(const Color(0x21FFFFFF)),
    );
  }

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
  const rim = Rect.fromLTRB(-24, -69.8, 24, -62.4);
  void lip(double from) {
    canvas.drawArc(
      rim,
      from,
      math.pi,
      false,
      _line(const Color(0xE686ACBD), 1.7),
    );
    canvas.drawArc(
      rim.deflate(1.7),
      from,
      math.pi,
      false,
      _line(const Color(0xCCFFFFFF), 0.9),
    );
  }

  // The far lip, behind the stems.
  lip(math.pi);
  if (stem != null) {
    for (final (foot, bend, top) in [
      (const Offset(-1, -14), const Offset(-1.5, -44), const Offset(-7, -66)),
      (const Offset(1, -15), const Offset(4, -45), const Offset(4, -68)),
      if (stage >= 10)
        (const Offset(0.5, -18), const Offset(5, -48), const Offset(17, -65)),
    ]) {
      _stem(canvas, stem, foot, bend, top);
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
    const Offset(-19.4, -60.2),
    1.4,
    _fill(const Color(0xF2FFFFFF)),
  );
  // The thick foot of the glass, and the near lip.
  canvas.drawArc(
    const Rect.fromLTRB(-15, -3.6, 15, 0.2),
    0.15,
    math.pi - 0.3,
    false,
    _line(const Color(0x99FFFFFF), 1),
  );
  lip(0);
}

/// A stem from the mouth down into the water. Below the surface it takes on
/// the water's colour, stands a little to one side as it does through glass,
/// and thins out into pale root.
void _stem(Canvas canvas, Color color, Offset foot, Offset bend, Offset top) {
  const steps = 16;
  final wet = Color.lerp(color, const Color(0xFF7CC0D0), 0.34)!;
  const pale = Color(0xFFE3E0BE);
  Offset at(double t) =>
      top * ((1 - t) * (1 - t)) + bend * (2 * t * (1 - t)) + foot * (t * t);
  var from = at(0);
  for (var i = 1; i <= steps; i++) {
    final to = at(i / steps);
    final under = (from.dy + to.dy) / 2 > _level;
    final shift = under ? const Offset(0.7, 0) : Offset.zero;
    final tip = ((i / steps - 0.72) / 0.28).clamp(0.0, 1.0);
    canvas.drawLine(
      from + shift,
      to + shift,
      _line(under ? Color.lerp(wet, pale, tip * 0.8)! : color, 1.9 - 0.9 * tip),
    );
    from = to;
  }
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
/// along the vine it is, and [rock] tips the leaves there; [fade] sinks it
/// into the wall, [into].
void paintVine(
  Canvas canvas,
  PlantVine vine,
  double grown,
  PlantVariety variety, {
  double fade = 0,
  Color into = Colors.white,
  Offset Function(double along)? shift,
  double Function(double along)? rock,
}) {
  if (grown <= 0) return;
  final stem = fade <= 0 ? variety.stem : Color.lerp(variety.stem, into, fade)!;
  for (final strand in vine.strands) {
    final shown = strand.shown(grown);
    if (shown <= 0) continue;
    // Thinner toward its growing end.
    final width = strand.birth == 0 ? 1.9 : 1.35;
    for (final (part, k) in const [(1.0, 0.66), (0.72, 0.82), (0.42, 1.0)]) {
      paintStem(
        canvas,
        strand,
        0,
        shown * part,
        _line(stem, width * k),
        shift: shift,
      );
    }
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
        rock: rock?.call(strand.birth == 0 ? leaf.at : strand.birth) ?? 0,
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
        way.direction -
            math.pi / 2 +
            (rock?.call(strand.birth == 0 ? shown : strand.birth) ?? 0),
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
  double rock = 0,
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
    leaf.turn + rock,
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

/// The fish, [seconds] into its slow round of the bowl. An [unwell] one is
/// pale, hardly moves, and keeps low by the pebbles. At [night] (0 to 1) it
/// gets sleepy-eyed; it reacts to whatever [FishCheer] is told.
///
/// A [still] fish is caught in the home pose and leaves the director alone.
/// A leap goes as high as [leapTop] (a height in the bowl's own units, up
/// negative): out of the bowl and up the card.
void paintFish(
  Canvas canvas,
  FishLook look,
  double seconds, {
  required bool unwell,
  double night = 0,
  bool still = false,
  double leapTop = -120,
}) {
  if (unwell) {
    canvas.save();
    canvas.clipPath(_water);
    final round = 2 * math.pi * seconds / 34;
    final x = -3 + math.sin(round) * 6;
    final y = -18.0 + math.sin(round * 2.3) * 0.5;
    var facing = (math.cos(round) * 3).clamp(-1.0, 1.0);
    if (facing.abs() < 0.2) facing = facing < 0 ? -0.2 : 0.2;
    canvas.translate(x, y);
    canvas.scale(facing * 1.1, 1.1);
    canvas.rotate(0.16);
    paintFishShape(
      canvas,
      look,
      seconds: seconds,
      unwell: true,
      droop: 0.8,
      gaze: 0.8,
    );
    canvas.restore();
    return;
  }
  // What the fish is doing now: a whole run that starts and ends on the home
  // pose, so one cuts to the next with no fading.
  if (!still) FishDirector.instance.advance(seconds, _fishRoute);
  final dir = FishDirector.instance;
  final reel = still ? FishReel.cruise : dir.reel;
  final at = still ? 0.0 : dir.p;
  final way = still ? _heading(seconds) : dir.facing;
  final move = still ? FishMove.none : dir.move;
  final s = _swim(seconds);
  final droop = ((night - 0.5) / 0.4).clamp(0.0, 1.0);
  final sprites = FishSprites.of(look, sleepy: droop > 0.7);
  // A few pictures more each frame until the fish is all baked, then any
  // rarer run that is on its way.
  sprites?.bake(
    const Duration(milliseconds: 4),
    wanted: still ? null : dir.ahead,
  );
  final pose = FishClips.pose(reel, at);
  final shift = FishClips.move(move, at, spot: _spot(s, way, leapTop));
  canvas.save();
  // Held to the water, unless it leaps up out of it.
  if (!move.airborne) canvas.clipPath(_water);
  canvas.save();
  canvas.translate(s.at.dx + shift.dx * way, s.at.dy + shift.lift);
  // Nose up when climbing, down when diving; a turn carries the tilt through
  // level. A loop or a leap tips it over backwards.
  canvas.rotate(s.pitch * way * pose.faces[1] - way * shift.spin);
  canvas.scale(s.size * shift.scale);
  final image = sprites?.frame(reel, at);
  if (image != null) {
    // Moved, not drawn again.
    sprites!.draw(canvas, image, flip: way < 0);
  } else {
    paintFishShape(
      canvas,
      look,
      seconds: seconds,
      unwell: false,
      effort: pose.effort,
      beat: pose.cycle,
      cycle: pose.cycle,
      gaze: pose.gaze,
      faces: [for (final f in pose.faces) f * way],
      joy: pose.joy,
      droop: droop,
      wide: pose.wide,
      blink: pose.blink,
    );
  }
  canvas.restore();
  canvas.restore();
  canvas.save();
  canvas.clipPath(_water);
  _bubbles(canvas, seconds, leapTop);
  canvas.restore();
  if (!still) {
    canvas.save();
    // Spray flies as high as the leap; hearts and sparkles stay in the glass.
    if (!FishCheer.move.airborne) canvas.clipPath(_glass);
    _effects(canvas, seconds, leapTop);
    canvas.restore();
  }
}

/// Where the fish is, for a leap to start from: see [FishSpot].
FishSpot _spot(_Swim s, double way, double top) => (
  x: s.at.dx,
  depth: s.at.dy - _level,
  // The pebbles are about here; it dips no further.
  room: (-8 - s.at.dy).clamp(0.0, 14.0).toDouble(),
  top: s.at.dy - top,
  way: way,
);

/// Where the fish is and how it carries itself.
typedef _Swim = ({
  Offset at,
  double pitch,
  double size,
  double gaze,
  double near,
});

/// The surges of its swimming: every 5.3 s it speeds up and slows down.
const double _surge = 2 * math.pi / 5.3;

/// How far along its route a dart carries it, in steps of [_route].
const double _dartPush = 4.5;

/// Its wander round the bowl, in steps of [u] along an easy route.
Offset _route(double u) => Offset(
  -2.5 +
      11.5 * math.sin(2 * math.pi * u / 15) +
      1.5 * math.sin(2 * math.pi * u / 7.7 + 1),
  -28 +
      4.5 * math.sin(2 * math.pi * u / 11.3 + 0.7) +
      2 * math.sin(2 * math.pi * u / 4.1),
);

/// The swim's steady count [rt] seconds in: it surges and glides, and the
/// tail beats faster in a surge ([FishClips.beatSpan] a beat).
double _steady(double rt) => rt - 0.55 / _surge * math.cos(_surge * rt);

/// How far along its route the fish is [rt] seconds in: the steady swim and
/// the darts ([FishCheer.darts]), each a push of [_dartPush] over
/// [FishClips.dartFor]. [rt] is the route's own time, with the holds taken
/// out ([FishCheer.routeTime]).
double _progress(double rt) {
  var ramp = FishCheer.dartsDone.toDouble();
  for (final start in FishCheer.darts) {
    final s = (rt - start) / FishClips.dartFor;
    if (s <= 0) continue;
    ramp += s >= 1 ? 1 : s - math.sin(2 * math.pi * s) / (2 * math.pi);
  }
  return _steady(rt) + _dartPush * ramp;
}

/// Which way the route runs sideways [t] seconds in: 1 right, -1 left.
double _heading(double t) {
  final u = _progress(FishCheer.routeTime(t));
  return _route(u + 0.05).dx >= _route(u - 0.05).dx ? 1.0 : -1.0;
}

final _grid = <int, double>{};
int _gridFor = -1;

/// [_heading] at every tenth of a second, remembered: the four parts of the
/// fish ask for the same moments over and over.
double _headingAt(int tenth) {
  if (_gridFor != FishCheer.version || _grid.length > 600) {
    _grid.clear();
    _gridFor = FishCheer.version;
  }
  return _grid[tenth] ??= _heading(tenth / 10);
}

/// Where the fish is [t] seconds in: it surges and glides, darts now and then,
/// tips its nose with its path, now and then swims up to the glass.
_Swim _swim(double t) {
  final rt = FishCheer.routeTime(t);
  final u = _progress(rt);
  final at = _route(u);
  final way = (_route(u + 0.05) - _route(u - 0.05)) * 10;
  final pitch = math
      .atan2(way.dy * 0.4, way.dx.abs() + 1)
      .clamp(-0.4, 0.4)
      .toDouble();

  // Every 31 s it comes up close to the glass for a moment, and goes back.
  final w = rt % 31 / 5;
  final near = w < 1 ? 0.5 - 0.5 * math.cos(2 * math.pi * w) : 0.0;

  return (
    at: at + Offset(0, 3 * near),
    pitch: pitch,
    size: 1.1 + 0.2 * near,
    gaze: (way.dy / 6).clamp(-1.0, 1.0),
    near: near,
  );
}

/// The route as the director sees it.
class _FishRoute implements FishRoute {
  const _FishRoute();

  @override
  double steady(double t) => _steady(FishCheer.routeTime(t));

  @override
  double heading(double t) => _headingAt((t * 10).round());

  @override
  double progress(double t) => _progress(FishCheer.routeTime(t));
}

const _fishRoute = _FishRoute();

/// Small bubbles it lets go from its mouth every ten seconds or so; each
/// rises, wobbles, and pops at the surface.
void _bubbles(Canvas canvas, double t, double leapTop) {
  const every = 9.7, first = 3.1, top = _level + 1.5;
  const delays = [0.0, 0.4, 0.85];
  final latest = ((t - first) / every).floor();
  final births = <(double, int)>[
    for (var k = math.max(0, latest - 1); k <= latest; k++)
      for (var j = 0; j < delays.length; j++)
        (first + every * k + delays[j], j),
  ];
  // A loop is a stream of them, a fright a quick puff, a spin a few.
  final glad = FishCheer.start;
  if (glad != null) {
    final (count, first, gap) = switch (FishCheer.move) {
      FishMove.loop => (9, 0.15, 0.3),
      FishMove.flinch => (4, 0.1, 0.12),
      FishMove.hop => (5, 0.3, 0.25),
      FishMove.laps || FishMove.eight => (13, 0.2, 0.22),
      FishMove.corkscrew || FishMove.spiral => (8, 0.3, 0.3),
      FishMove.ripple => (6, 0.3, 0.5),
      FishMove.rocket => (6, 0.05, 0.12),
      FishMove.backpedal || FishMove.jolt => (4, 0.05, 0.1),
      FishMove.dodge || FishMove.drill => (5, 0.05, 0.1),
      _ => (0, 0.0, 0.0),
    };
    for (var i = 0; i < count; i++) {
      births.add((glad + first + i * gap, i % 3));
    }
  }
  for (final (born, j) in births) {
    {
      final age = t - born;
      if (age < 0 || age > 3.5) continue;
      final from = _swim(born);
      // The nose, which is up and over while it loops.
      final way = _headingAt((born * 10).round());
      var tilt = from.pitch * way;
      var shift = (dx: 0.0, lift: 0.0, spin: 0.0, scale: 1.0);
      final cheered = FishCheer.start;
      if (cheered != null && FishCheer.span > 0) {
        final p = (born - cheered) / FishCheer.span;
        if (p >= 0 && p <= 1) {
          shift = FishClips.move(
            FishCheer.move,
            p,
            spot: _spot(from, FishCheer.way, leapTop),
          );
          tilt -= way * shift.spin;
        }
      }
      final nose =
          from.at +
          Offset(shift.dx * way, shift.lift) +
          Offset(
            math.cos(tilt) * (FishSprites.pivot + 9.5 * way) * from.size,
            math.sin(tilt) * (FishSprites.pivot + 9.5 * way) * from.size,
          );
      final rate = 9.0 + 2.5 * j;
      final reach = nose.dy - top;
      if (reach <= 0) continue;
      final rise = reach / rate;
      if (age > rise + 0.3) continue;
      final radius = (0.95 + 0.3 * j) * (0.7 + 0.3 * math.min(1.0, age / 0.4));
      final x = nose.dx + math.sin(age * 5 + j * 2) * 1.3 * math.min(1.0, age);
      if (age <= rise) {
        final at = Offset(x, nose.dy - age * rate);
        canvas.drawCircle(at, radius, Paint()..color = const Color(0x40FFFFFF));
        canvas.drawCircle(
          at,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.55
            ..color = const Color(0xB3FFFFFF),
        );
        canvas.drawCircle(
          at + Offset(-radius * 0.35, -radius * 0.35),
          radius * 0.22,
          Paint()..color = const Color(0xFFFFFFFF),
        );
      } else {
        final p = (age - rise) / 0.3;
        canvas.drawCircle(
          Offset(x, top),
          radius * (1 + 1.3 * p),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5
            ..color = Color.fromRGBO(255, 255, 255, 0.7 * (1 - p)),
        );
      }
    }
  }
}

/// What a reaction throws up besides bubbles: hearts for a dance, a splash
/// for a leap, sparkles for a spin. [t] is the fish's seconds.
void _effects(Canvas canvas, double t, double leapTop) {
  final start = FishCheer.start;
  if (start == null) return;
  final age = t - start;
  if (age < 0 || age > FishCheer.span + 0.6) return;
  final swim = _swim(start);
  final at = swim.at;
  switch (FishCheer.move) {
    case FishMove.dance || FishMove.shimmy || FishMove.hello || FishMove.bow:
      _hearts(canvas, at, age);
    case FishMove.leap ||
        FishMove.flip ||
        FishMove.frontflip ||
        FishMove.tumble:
      final spot = _spot(swim, FishCheer.way, leapTop);
      _drips(canvas, at, spot, age);
      _splash(canvas, at, spot, age);
    case FishMove.dolphin || FishMove.skip || FishMove.tailwalk:
      _splash(canvas, at, _spot(swim, FishCheer.way, leapTop), age);
    case FishMove.hop || FishMove.spinjump || FishMove.bounce || FishMove.peek:
      _sparkles(canvas, at, age);
    default:
      break;
  }
}

Path _heart(double r) => Path()
  ..moveTo(0, r * 0.9)
  ..cubicTo(-r * 1.6, -r * 0.2, -r * 0.7, -r * 1.3, 0, -r * 0.45)
  ..cubicTo(r * 0.7, -r * 1.3, r * 1.6, -r * 0.2, 0, r * 0.9)
  ..close();

Path _star(double r) => Path()
  ..moveTo(0, -r)
  ..quadraticBezierTo(0, 0, r, 0)
  ..quadraticBezierTo(0, 0, 0, r)
  ..quadraticBezierTo(0, 0, -r, 0)
  ..quadraticBezierTo(0, 0, 0, -r)
  ..close();

/// Little hearts float up from a dancing fish.
void _hearts(Canvas canvas, Offset at, double age) {
  const sides = [-4.0, 3.0, -1.0, 5.0, -5.0, 1.0];
  for (var i = 0; i < sides.length; i++) {
    final e = age - 0.35 - i * 0.4;
    if (e < 0 || e > 1.7) continue;
    final grow = math.min(1.0, e / 0.3);
    final fade = math.min(1.0, (1.7 - e) / 0.5);
    canvas.save();
    canvas.translate(
      at.dx + sides[i] + math.sin(e * 3 + i) * 2,
      at.dy - 7 - e * 11,
    );
    canvas.scale(0.6 + 0.4 * grow);
    canvas.drawPath(
      _heart(2.4),
      Paint()..color = Color.fromRGBO(255, 111, 145, 0.9 * fade),
    );
    canvas.restore();
  }
}

/// Water running off the fish in the air: drops that leave it as it climbs
/// and hangs, and fall back to the bowl.
void _drips(Canvas canvas, Offset at, FishSpot spot, double age) {
  const gravity = 480.0;
  for (var i = 0; i < 9; i++) {
    final born = FishLeap.up + 0.04 + i * 0.12;
    final e = age - born;
    if (e < 0) continue;
    final from = FishLeap.at(spot, born);
    final next = FishLeap.at(spot, born + 0.02);
    // They leave with a little of the fish's own speed, and some sideways.
    final side = ((i * 7) % 5 - 2) * 5.0;
    final x =
        at.dx + from.dx + side * 0.25 + (side + (next.dx - from.dx) * 10) * e;
    final y =
        at.dy +
        from.lift +
        4 +
        (next.lift - from.lift) * 10 * e +
        0.5 * gravity * e * e;
    if (y > _level + 1) continue;
    canvas.drawCircle(
      Offset(x, y),
      0.8,
      Paint()
        ..color = Color.fromRGBO(
          255,
          255,
          255,
          0.85 * (1 - (e / 1.3).clamp(0, 1)),
        ),
    );
  }
}

/// Where the leap breaks the surface and where it comes back in: a ring
/// spreading on the water and drops thrown up, more as it falls in; gold if
/// it was for money.
void _splash(Canvas canvas, Offset at, FishSpot spot, double age) {
  const gravity = 480.0;
  final gold = FishCheer.gold;
  // The nose goes through a moment before the middle does.
  final move = FishCheer.move;
  final length = FishCheer.span;
  for (final c in FishClips.crossings(move)) {
    final moment = c.at;
    final sign = c.down ? -1.0 : 1.0;
    final power = c.power;
    final e = age - moment;
    if (e < 0 || e > 1.1) continue;
    final x0 =
        at.dx + FishClips.move(move, moment / length, spot: spot).dx * spot.way;
    final fade = 1 - e / 1.1;
    final spread = 3 + (sign < 0 ? 19 : 13) * power * math.min(1.0, e / 0.9);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(x0, _level),
        width: spread * 2,
        height: spread * 0.56,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Color.fromRGBO(255, 255, 255, 0.75 * fade),
    );
    for (var k = 0; k < 9; k++) {
      final vx = (k - 4) * 7.0 + sign * 5;
      final vy = -(70.0 + (k * 37 % 5) * 20) * (sign < 0 ? 1.25 : 0.85) * power;
      final y = _level + vy * e + 0.5 * gravity * e * e;
      if (y > _level + 1) continue;
      final drop = Offset(x0 + vx * e, y);
      if (gold && sign < 0 && k.isEven) {
        // A coin.
        canvas.drawCircle(
          drop,
          1.5,
          Paint()..color = Color.fromRGBO(242, 188, 52, fade),
        );
        canvas.drawCircle(
          drop,
          1.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5
            ..color = Color.fromRGBO(201, 133, 10, fade),
        );
      } else {
        canvas.drawCircle(
          drop,
          sign < 0 ? 1.0 : 0.85,
          Paint()
            ..color = gold
                ? Color.fromRGBO(255, 224, 134, fade)
                : Color.fromRGBO(255, 255, 255, 0.9 * fade),
        );
      }
    }
  }
}

/// Stars twinkle round a fish that is spinning with pride.
void _sparkles(Canvas canvas, Offset at, double age) {
  for (var i = 0; i < 5; i++) {
    final e = (age - 0.2 - i * 0.25) / 0.9;
    if (e < 0 || e > 1) continue;
    final angle = i * 1.26 + age * 2.4;
    final radius = 11.0 + 3 * (i % 2);
    canvas.save();
    canvas.translate(
      at.dx + math.cos(angle) * radius,
      at.dy + math.sin(angle) * radius * 0.6 - 2,
    );
    canvas.scale(math.sin(math.pi * e));
    canvas.drawPath(_star(2.6), Paint()..color = const Color(0xFFFFE9A0));
    canvas.restore();
  }
}
