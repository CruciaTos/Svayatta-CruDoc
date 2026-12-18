import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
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

/// The fish, [seconds] into its slow round of the bowl. An [unwell] one is
/// pale, hardly moves, and keeps low by the pebbles. At [night] (0 to 1) it
/// gets sleepy-eyed; after a [FishCheer] it is glad.
void paintFish(
  Canvas canvas,
  FishLook look,
  double seconds, {
  required bool unwell,
  double night = 0,
}) {
  canvas.save();
  canvas.clipPath(_water);
  if (unwell) {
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
  } else {
    final s = _swim(seconds);
    final droop = ((night - 0.5) / 0.4).clamp(0.0, 1.0);
    final sprites = FishSprites.of(look, sleepy: droop > 0.7);
    // A few pictures more each frame until the fish is all baked.
    sprites?.bake(const Duration(milliseconds: 4));
    final shot = sprites == null ? null : _shot(sprites, seconds, s);
    canvas.save();
    canvas.translate(s.at.dx, s.at.dy);
    // Nose up when climbing, down when diving.
    canvas.rotate(s.pitch);
    canvas.scale(s.size);
    if (shot != null) {
      // Moved, not drawn again.
      sprites!.drawMix(canvas, shot);
    } else {
      paintFishShape(
        canvas,
        look,
        seconds: seconds,
        unwell: false,
        effort: s.effort,
        beat: s.beat,
        gaze: s.gaze,
        faces: s.faces,
        joy: FishCheer.joyAt(seconds),
        droop: droop,
        wide: s.near,
      );
    }
    canvas.restore();
    _bubbles(canvas, seconds);
  }
  canvas.restore();
}

/// The baked pictures that make up the fish at [t], each with its weight;
/// null if a turn it needs is not baked yet.
///
/// Nothing switches: sprinting, gladness, blinking and turning each fade in
/// and out, so every look starts where the one before it ended.
List<SpriteLayer>? _shot(FishSprites sprites, double t, _Swim s) {
  final turn = _turnAt(t);
  final phase = s.beat % (2 * math.pi);
  final sprint = (s.effort - 0.5).clamp(0.0, 1.0).toDouble();
  final glad = _ease(FishCheer.joyAt(t));
  final b = t % 4.6 / 0.17;
  // A fish does not blink while it dashes or beams.
  final blink =
      (b < 1 ? math.sin(math.pi * b) : 0.0) * (1 - sprint) * (1 - glad);
  final fish = <(FishReel, double)>[
    (FishReel.cruise, (1 - blink) * (1 - sprint) * (1 - glad)),
    (FishReel.sprint, (1 - blink) * sprint * (1 - glad)),
    (FishReel.joy, (1 - blink) * (1 - sprint) * glad),
    (FishReel.glee, (1 - blink) * sprint * glad),
    (FishReel.blink, blink),
  ];
  var turning = 0.0;
  if (turn != null) {
    // It eases into a turn and out of it over a fifth of a second.
    turning =
        _ease((turn.tau - FishSprites.turnFrom) / 0.2) *
        _ease((FishSprites.turnTo - turn.tau) / 0.2);
  }
  final layers = <SpriteLayer>[];
  for (final (reel, w) in fish) {
    final weight = w * (1 - turning);
    if (weight < 0.003) continue;
    final image =
        sprites.beat(reel, phase) ?? sprites.beat(FishReel.cruise, phase);
    if (image == null) return null;
    layers.add((image: image, flip: s.faces.first < 0, weight: weight));
  }
  if (turn != null && turning > 0.003) {
    final progress =
        (turn.tau - FishSprites.turnFrom) /
        (FishSprites.turnTo - FishSprites.turnFrom);
    // The baked turn goes from right to left.
    for (final (reel, w) in [
      (FishReel.turn, 1 - glad),
      (FishReel.turnJoy, glad),
    ]) {
      final weight = w * turning;
      if (weight < 0.003) continue;
      final image = sprites.turn(reel, progress);
      if (image == null) return null;
      layers.add((image: image, flip: turn.toward > 0, weight: weight));
    }
  }
  if (layers.isEmpty) return null;
  final total = layers.fold<double>(0, (sum, l) => sum + l.weight);
  return [
    for (final l in layers)
      (image: l.image, flip: l.flip, weight: l.weight / total),
  ];
}

/// 0 to 1 over [x] going from 0 to 1, easing at both ends.
double _ease(double x) {
  final c = x.clamp(0.0, 1.0).toDouble();
  return c * c * (3 - 2 * c);
}

/// The turn the fish is in at [t]: how many seconds after the route reversed
/// it is, and which way it is turning to (1 right, -1 left); null if it is
/// not turning.
({double tau, double toward})? _turnAt(double t) {
  final from = ((t - 0.8) * 10).ceil(), to = ((t + 0.8) * 10).floor();
  var before = _headingAt(from);
  for (var i = from + 1; i <= to; i++) {
    final now = _headingAt(i);
    if (now != before) {
      final tau = t - (i - 0.5) / 10;
      if (tau > FishSprites.turnFrom && tau < FishSprites.turnTo) {
        return (tau: tau, toward: now);
      }
    }
    before = now;
  }
  return null;
}

/// Where the fish is and how it carries itself.
typedef _Swim = ({
  Offset at,
  List<double> faces,
  double pitch,
  double size,
  double effort,
  double beat,
  double gaze,
  double near,
});

/// The surges of its swimming: every 5.3 s it speeds up and slows down.
const double _surge = 2 * math.pi / 5.3;

/// A hard dart across the bowl every 23 s, lasting 1.1 s.
const double _dartEvery = 23, _dartFor = 1.1, _dartPush = 4.5;

/// Its wander round the bowl, in steps of [u] along an unhurried route.
Offset _route(double u) => Offset(
  -4 +
      13 * math.sin(2 * math.pi * u / 17) +
      1.5 * math.sin(2 * math.pi * u / 7.7 + 1),
  -29 +
      5 * math.sin(2 * math.pi * u / 11.3 + 0.7) +
      2 * math.sin(2 * math.pi * u / 4.1),
);

/// How far along its route the fish is [t] seconds in, and the beat of its
/// tail; the surges and the darts are in here.
({double u, double speed, double beat}) _course(double t) {
  final n = (t / _dartEvery).floor();
  final s = (t - n * _dartEvery) / _dartFor;
  final darting = s < 1;
  final ramp =
      n + (darting ? s - math.sin(2 * math.pi * s) / (2 * math.pi) : 1);
  final push = darting ? (1 - math.cos(2 * math.pi * s)) / _dartFor : 0.0;
  final steady = t - 0.55 / _surge * math.cos(_surge * t);
  return (
    u: steady + _dartPush * ramp + FishCheer.advanceAt(t),
    speed:
        1 +
        0.55 * math.sin(_surge * t) +
        _dartPush * push +
        FishCheer.speedAt(t),
    beat: 4.2 * steady + 10 * ramp + 1.2 * FishCheer.advanceAt(t),
  );
}

/// Which way the route runs sideways [t] seconds in: 1 right, -1 left.
double _heading(double t) {
  final u = _course(t).u;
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

/// Which way a part of the fish faces, -1 left to 1 right. It keeps its way
/// and, round each turn, goes through the side-on squash over a second, a
/// half second either side of the moment the route reverses.
double _face(double t) {
  final from = ((t - 0.6) * 10).ceil(), to = ((t + 0.6) * 10).floor();
  var before = _headingAt(from);
  for (var i = from + 1; i <= to; i++) {
    final now = _headingAt(i);
    if (now != before) {
      final x = t - (i - 0.5) / 10;
      if (x > -0.5 && x < 0.5) return now * math.sin(math.pi * x);
    }
    before = now;
  }
  return _headingAt((t * 10).round());
}

/// How far ahead (and behind) of the middle each part turns: the head
/// first, then the front body, the rear body and the tail last.
const _leads = [0.2, 0.07, -0.08, -0.24];

/// The fish [t] seconds in: it surges and glides, darts now and then,
/// turns joint by joint, tips its nose with its path, now and then swims
/// up to the glass.
_Swim _swim(double t) {
  final c = _course(t);
  final at = _route(c.u);
  final way = (_route(c.u + 0.05) - _route(c.u - 0.05)) * 10;
  final faces = [for (final lead in _leads) _face(t + lead)];
  final facing = faces[1];
  final pitch =
      math.atan2(way.dy * 0.4, way.dx.abs() + 1).clamp(-0.4, 0.4) * facing;

  // Every 31 s it comes up close to the glass for a moment, and goes back.
  final w = t % 31 / 5;
  final near = w < 1 ? 0.5 - 0.5 * math.cos(2 * math.pi * w) : 0.0;

  return (
    at: at + Offset(0, 3 * near),
    faces: faces,
    pitch: pitch,
    size: 1.1 + 0.2 * near,
    effort: ((c.speed - 0.45) / 1.1).clamp(0.0, 1.5),
    beat: c.beat,
    gaze: (way.dy / 6).clamp(-1.0, 1.0),
    near: near,
  );
}

/// Small bubbles it lets go from its mouth every ten seconds or so; each
/// rises, wobbles, and pops at the surface.
void _bubbles(Canvas canvas, double t) {
  const every = 9.7, first = 3.1, top = _level + 1.5;
  const delays = [0.0, 0.4, 0.85];
  final latest = ((t - first) / every).floor();
  final births = <(double, int)>[
    for (var k = math.max(0, latest - 1); k <= latest; k++)
      for (var j = 0; j < delays.length; j++)
        (first + every * k + delays[j], j),
  ];
  // While it is glad, a stream of them.
  final glad = FishCheer.start;
  if (glad != null) {
    for (var i = 0; i < 9; i++) {
      births.add((glad + 0.15 + i * 0.3, i % 3));
    }
  }
  for (final (born, j) in births) {
    {
      final age = t - born;
      if (age < 0 || age > 3.5) continue;
      final from = _swim(born);
      final nose =
          from.at +
          Offset(
            math.cos(from.pitch) * 11.5 * from.faces.first * from.size,
            math.sin(from.pitch) * 11.5 * from.faces.first * from.size,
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
