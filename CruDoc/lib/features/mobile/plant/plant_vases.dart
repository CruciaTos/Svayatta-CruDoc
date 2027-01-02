import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// What the plant stands in. Everyone starts with the round bowl and can
/// change it for another (see PlantCollectionPage).
enum PlantVase {
  round('Round bowl'),
  smallRound('Small round bowl'),
  bigRound('Big round bowl'),
  low('Low dish'),
  tank('Square tank'),
  tall('Tall glass'),
  tulip('Tulip vase'),
  bottle('Bottle');

  const PlantVase(this.label);

  final String label;

  static final _shapes = <PlantVase, VaseShape>{};

  VaseShape get shape => _shapes[this] ??= VaseShape._of(this);
}

/// The measure of a vase, in card pixels with its foot at the origin; up is
/// negative.
///
/// The plant, the fish and what lies at the bottom are all laid out for the
/// round bowl. [place] moves a point of the plant to where it belongs on this
/// vase. The fish keeps the round bowl's measure throughout, as if it swam in
/// that, and is drawn [size] times as large: see [toFish].
class VaseShape {
  VaseShape._({
    required this.side,
    required this.height,
    required this.level,
    required this.size,
    this.roam = 1,
    this.scale,
    this.square = false,
  });

  factory VaseShape._of(PlantVase vase) => switch (vase) {
    PlantVase.round => VaseShape._round(1),
    PlantVase.smallRound => VaseShape._round(0.76),
    PlantVase.bigRound => VaseShape._round(1.15),
    PlantVase.low => VaseShape._(
      side: _trace(
        (p) => p
          ..moveTo(23, 0)
          ..cubicTo(37, -2, 46, -12, 46, -24)
          ..cubicTo(46, -33, 42, -40, 37, -46),
      ),
      height: 46,
      level: -34,
      size: 0.74,
      roam: 1.5,
    ),
    PlantVase.tank => VaseShape._(
      side: _trace(
        (p) => p
          ..moveTo(36, 0)
          ..quadraticBezierTo(41, 0, 41, -5)
          ..lineTo(41, -60),
      ),
      height: 60,
      level: -46,
      size: 0.92,
      roam: 1.2,
      square: true,
    ),
    PlantVase.tall => VaseShape._(
      side: _trace(
        (p) => p
          ..moveTo(18, 0)
          ..quadraticBezierTo(24, 0, 24.3, -6)
          ..lineTo(26, -82),
      ),
      height: 82,
      level: -66,
      size: 0.74,
    ),
    PlantVase.tulip => VaseShape._(
      side: _trace(
        (p) => p
          ..moveTo(18, 0)
          ..cubicTo(30, -4, 34, -18, 33, -30)
          ..cubicTo(32, -44, 19, -50, 18.5, -62)
          ..cubicTo(18.3, -70, 22, -75, 27, -80),
      ),
      height: 80,
      level: -47,
      size: 0.82,
    ),
    PlantVase.bottle => VaseShape._(
      side: _trace(
        (p) => p
          ..moveTo(27, 0)
          ..cubicTo(36, -2, 39, -12, 38, -24)
          ..cubicTo(37, -42, 14, -46, 12, -62)
          ..cubicTo(11.5, -70, 12, -76, 14.5, -81),
      ),
      height: 81,
      level: -40,
      size: 0.84,
    ),
  };

  factory VaseShape._round(double s) => VaseShape._(
    side: [
      for (var y = 0.0; y <= 66; y += 1.5)
        Offset(math.sqrt(39 * 39 - (y - 36) * (y - 36)), -y) * s,
    ],
    height: 66 * s,
    level: -50 * s,
    size: s,
    scale: s,
  );

  /// The outline of its right side, from the foot up to the mouth.
  final List<Offset> side;
  final double height;

  /// Where the water stands.
  final double level;

  /// How large its fish is.
  final double size;

  /// How much further across the fish swims than in the round bowl.
  final double roam;

  /// Set when it is the round bowl, only smaller or bigger.
  final double? scale;

  /// Seen square on: its mouth and the water are straight, not round.
  final bool square;

  static List<Offset> _trace(void Function(Path p) draw) {
    final path = Path();
    draw(path);
    final line = path.computeMetrics().first;
    return [
      for (var d = 0.0; d < line.length; d += 1)
        line.getTangentForOffset(d)!.position,
      line.getTangentForOffset(line.length)!.position,
    ];
  }

  /// Half the width of its mouth, and of it all at its widest.
  double get mouth => side.last.dx;
  late final double widest = side.fold(0, (w, p) => math.max(w, p.dx));

  /// Half its width at [y].
  double halfAt(double y) {
    if (y >= side.first.dy) return side.first.dx;
    for (var i = 1; i < side.length; i++) {
      final a = side[i - 1], b = side[i];
      if (y >= b.dy) {
        final t = (a.dy - y) / math.max(0.001, a.dy - b.dy);
        return a.dx + (b.dx - a.dx) * t;
      }
    }
    return mouth;
  }

  late final Path glass = scale == null
      ? (Path()..addPolygon([
          ...side,
          for (final p in side.reversed) Offset(-p.dx, p.dy),
        ], true))
      : _roundGlass.transform(
          Matrix4.diagonal3Values(scale!, scale!, 1).storage,
        );

  static final _roundGlass = Path.combine(
    PathOperation.intersect,
    Path()..addOval(Rect.fromCircle(center: const Offset(0, -36), radius: 39)),
    Path()..addRect(const Rect.fromLTRB(-45, -66, 45, 0)),
  );

  /// The part of it with water in.
  late final Path water = Path.combine(
    PathOperation.intersect,
    glass,
    Path()..addRect(Rect.fromLTRB(-60, level, 60, 4)),
  );

  /// Whether [p] is on it, below its mouth.
  bool has(Offset p) =>
      p.dy > 3 - height && p.dy < 6 && p.dx.abs() < halfAt(p.dy) + 3;

  /// Where a point of the plant on the round bowl goes on this one: what is
  /// over the mouth rises with it, what hangs in front of the glass stays in
  /// front of it, and what hangs beside it stays as far off.
  Offset place(Offset p) {
    final round = PlantVase.round.shape;
    if (identical(this, round)) return p;
    final side = p.dx < 0 ? -1.0 : 1.0, out = p.dx.abs();
    if (p.dy <= -62 && out < 20) {
      return Offset(p.dx * stalks, p.dy + 66 - height);
    }
    if (p.dy < -66) {
      // Further up it is the same for all, clear of the numbers.
      final over = (1 - (-66 - p.dy) / 50).clamp(0.0, 1.0);
      return Offset(
        side * math.max(math.min(4, out), out + (mouth - round.mouth) * over),
        p.dy + 66 - height,
      );
    }
    final y = p.dy * height / 66;
    final was = round.halfAt(p.dy), now = halfAt(y);
    return Offset(side * (out < was ? out * now / was : now + out - was), y);
  }

  /// How far apart the stems stand in the mouth, next to the round bowl's.
  double get stalks => (mouth / 24).clamp(0.45, 1.25).toDouble();

  // The fish's measure. Its water is always 50 up, and as deep as it needs.

  /// How much deeper its water is, to the fish, than the round bowl's.
  double get deep => -level / size - 50;

  /// How wide the mouth is to the fish.
  double get gap => mouth / size;

  /// Too narrow above the water for anything but a jump straight up.
  late final bool tight = side
      .where((p) => p.dy <= level)
      .any((p) => p.dx / size < 24);

  Offset toFish(Offset p) => Offset(p.dx / size, (p.dy - level) / size - 50);

  late final Matrix4 fromFish = Matrix4.identity()
    ..translateByDouble(0, level + 50 * size, 0, 1)
    ..scaleByDouble(size, size, 1, 1);

  late final _toFish = Matrix4.inverted(fromFish).storage;
  late final Path fishGlass = glass.transform(_toFish);
  late final Path fishWater = water.transform(_toFish);

  /// The water and the air over it, for a fish that leaps.
  late final Path fishOpen = Path.combine(
    PathOperation.union,
    fishWater,
    Path()..addRect(const Rect.fromLTRB(-1000, -2000, 1000, -50)),
  );
}
