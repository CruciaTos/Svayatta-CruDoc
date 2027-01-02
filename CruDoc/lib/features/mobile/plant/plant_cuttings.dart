import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';

/// The ends cut off the plant, on their way down: each is one limp length of
/// vine with its leaves on, that sways down through the air, settles on the
/// table, lies there a moment and is gone.
///
/// It listens to the screen only while something is falling.
class PlantCuttings extends ChangeNotifier {
  PlantCuttings(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  final _pieces = <PlantCutting>[];
  Duration _last = Duration.zero;

  bool get isEmpty => _pieces.isEmpty;

  void add(List<PlantCutting> pieces) {
    if (pieces.isEmpty) return;
    _pieces.addAll(pieces);
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
    notifyListeners();
  }

  void clear() {
    _ticker.stop();
    if (_pieces.isEmpty) return;
    _pieces.clear();
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    // A stalled frame slows the fall down; it does not make it jump.
    final passed = math.min(0.05, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    for (final piece in _pieces) {
      piece.advance(passed);
    }
    _pieces.removeWhere((p) => p.gone);
    if (_pieces.isEmpty) _ticker.stop();
    notifyListeners();
  }

  /// Draws the ones that grew behind the bowl, or else the ones that grew
  /// [near].
  void paint(
    Canvas canvas,
    PlantVariety variety,
    Color wall, {
    required bool near,
  }) {
    for (final piece in _pieces) {
      if ((piece.fade == 0) == near) piece.paint(canvas, variety, wall);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// One length of vine coming down: a chain of points held at their distance
/// from each other, pulled down and held up by the air.
class PlantCutting {
  /// The part of [strand] between [from] and [to], drawn so far with its
  /// tip at [to], and the whole of each of the [shoots] that grow off it.
  /// [shift] is how far each point was from its place as it was cut. It
  /// comes to rest about [table] down.
  PlantCutting(
    this.strand,
    this.from,
    this.to, {
    this.shoots = const [],
    required this.fade,
    required double table,
    required double width,
    required math.Random random,
    Offset Function(double along)? shift,
  }) : _left = 8,
       _right = width - 8 {
    final n = math.max(1, ((to - from) / _gap).round());
    _step = (to - from) / n;
    final lane = 1 + random.nextDouble() * 6;
    final wave = random.nextDouble() * 2 * math.pi;
    // Away from the stem it was on, and up a little, as it is let go.
    final away = strand.headingAt(from) * 22 + const Offset(0, -46);
    for (var i = 0; i <= n; i++) {
      final along = from + i * _step;
      final p = strand.pointAt(along) + (shift?.call(along) ?? Offset.zero);
      _at.add(p);
      _was.add(p - away * (1 - 0.6 * i / n) * _dt);
      // It does not lie in a dead straight line.
      _floor.add(
        math.max(p.dy, table + lane + 2.2 * math.sin(i * 0.55 + wave)),
      );
    }
    _phase = random.nextDouble() * 2 * math.pi;
    _side = random.nextBool() ? 1 : -1;
  }

  final PlantStrand strand;
  final double from, to;

  /// Each with how much of it there was.
  final List<(PlantStrand, double)> shoots;

  /// How far it was sunk into the wall.
  final double fade;

  final double _left, _right;
  late final double _step, _phase, _side;
  final _at = <Offset>[], _was = <Offset>[];
  final _floor = <double>[];

  static const double _gap = 6, _dt = 1 / 120;

  /// The pull, and how the air holds it: it falls at their quotient at most.
  static const double _pull = 560, _air = 3.4;

  double _time = 0, _spare = 0;

  /// When it came to rest.
  double? _rested;

  /// It lies this long, and takes this long to go.
  static const double _lies = 0.9, _going = 0.7;

  double get _alpha {
    final at = _rested;
    return at == null
        ? 1
        : (1 - (_time - at - _lies) / _going).clamp(0.0, 1.0).toDouble();
  }

  bool get gone => _alpha <= 0;

  void advance(double seconds) {
    _time += seconds;
    _spare += seconds;
    while (_spare >= _dt) {
      _spare -= _dt;
      _move();
    }
    if (_rested != null) return;
    if (_time < 0.5) return;
    var fastest = 0.0;
    for (var i = 0; i < _at.length; i++) {
      fastest = math.max(fastest, (_at[i] - _was[i]).distance / _dt);
    }
    if (fastest < 9 || _time > 2.2) _rested = _time;
  }

  void _move() {
    final n = _at.length;
    final t = _time;
    // It slips from side to side as it comes down, one end after the other.
    final grip = math.min(1.0, t * 2);
    for (var i = 0; i < n; i++) {
      final v = (_at[i] - _was[i]) / _dt;
      final resting = _at[i].dy >= _floor[i] - 0.01;
      final push = resting
          ? 0.0
          : _side * 150 * grip * math.sin(4.6 * t + _phase + i * 0.06);
      final next =
          _at[i] +
          Offset(
            (v.dx * (resting ? 0.8 : 1) + (push - _air * v.dx) * _dt) * _dt,
            (v.dy + (_pull - _air * v.dy) * _dt) * _dt,
          );
      _was[i] = _at[i];
      _at[i] = next;
    }
    for (var round = 0; round < 5; round++) {
      for (var i = 0; i + 1 < n; i++) {
        _hold(i, i + 1, _step, 1);
      }
      // The stem is springy: it keeps much of the curve it grew with.
      for (var i = 0; i + 3 < n; i++) {
        final grown =
            (strand.pointAt(from + (i + 3) * _step) -
                    strand.pointAt(from + i * _step))
                .distance;
        _hold(i, i + 3, grown, 0.2);
      }
      for (var i = 0; i < n; i++) {
        final p = _at[i];
        _at[i] = Offset(
          p.dx.clamp(_left, _right).toDouble(),
          math.min(p.dy, _floor[i]),
        );
      }
    }
  }

  void _hold(int a, int b, double length, double firm) {
    final gap = _at[b] - _at[a];
    final d = gap.distance;
    if (d < 0.001) return;
    final by = gap * (0.5 * firm * (d - length) / d);
    _at[a] += by;
    _at[b] -= by;
  }

  Offset _pointAt(double along) {
    final x = ((along - from) / _step).clamp(0.0, _at.length - 1.0);
    final i = math.min(x.floor(), _at.length - 2);
    return Offset.lerp(_at[i], _at[i + 1], x - i)!;
  }

  double _headingAt(double along) =>
      (_pointAt(along + _gap) - _pointAt(along - _gap)).direction;

  /// How much of the way to lying down the part at [along] is.
  double _lain(double along) {
    final i = ((along - from) / _step).round().clamp(0, _at.length - 1);
    return (1 - (_floor[i] - _at[i].dy) / 16).clamp(0.0, 1.0).toDouble();
  }

  void paint(Canvas canvas, PlantVariety variety, Color wall) {
    final alpha = _alpha;
    if (alpha <= 0) return;
    if (alpha < 1) {
      var area = Rect.fromPoints(_at.first, _at.last);
      for (final p in _at) {
        area = area.expandToInclude(Rect.fromCircle(center: p, radius: 60));
      }
      canvas.saveLayer(
        area,
        Paint()..color = Colors.black.withValues(alpha: alpha),
      );
    }
    final stem = fade <= 0
        ? variety.stem
        : Color.lerp(variety.stem, wall, fade)!;
    final line = Paint()
      ..color = stem
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()..moveTo(_at.first.dx, _at.first.dy);
    for (var i = 1; i < _at.length - 1; i++) {
      final middle = (_at[i] + _at[i + 1]) / 2;
      path.quadraticBezierTo(_at[i].dx, _at[i].dy, middle.dx, middle.dy);
    }
    path.lineTo(_at.last.dx, _at.last.dy);
    canvas.drawPath(path, line);

    // Each leaf, and each shoot with its own, rides on the stem where it
    // grew, turned as the stem has turned.
    void riding(double along, double lean, VoidCallback draw) {
      final now = _pointAt(along), was = strand.pointAt(along);
      canvas.save();
      canvas.translate(now.dx, now.dy);
      canvas.rotate(lean);
      canvas.translate(-was.dx, -was.dy);
      draw();
      canvas.restore();
    }

    double turned(double along) {
      final by = _headingAt(along) - strand.headingAt(along).direction;
      return math.atan2(math.sin(by), math.cos(by));
    }

    /// How much further something that points [way] leans to lie flat.
    double flatten(double way, double along) {
      final flat = math.cos(way) >= 0 ? 0.1 : math.pi - 0.1;
      final by = math.atan2(math.sin(flat - way), math.cos(flat - way));
      // Only as it lands: what was on the table already stays as it is.
      return 0.8 * _lain(along) * math.min(1, _time * 1.5) * by;
    }

    for (final (shoot, shown) in shoots) {
      if (shoot.birth >= to) continue;
      final lean = turned(shoot.birth);
      final way = (shoot.pointAt(shown) - shoot.pointAt(0)).direction + lean;
      riding(shoot.birth, lean + flatten(way, shoot.birth), () {
        paintStem(canvas, shoot, 0, shown, line);
        for (final leaf in shoot.leaves) {
          if (leaf.at >= shown) break;
          paintVineLeaf(
            canvas,
            leaf,
            shown,
            variety,
            stem,
            fade: fade,
            into: wall,
          );
        }
      });
    }
    for (final leaf in strand.leaves) {
      if (leaf.at < from || leaf.at >= to) continue;
      final lain = _lain(leaf.at);
      var lean = turned(leaf.at);
      // The air lifts the leaves as it falls; on the table they lie flat.
      final flutter =
          0.22 *
          math.min(1, _time * 3) *
          (1 - lain) *
          math.sin(8 * _time + leaf.at * 0.4);
      lean += flutter + flatten(leaf.turn + lean + math.pi / 2, leaf.at);
      riding(
        leaf.at,
        lean,
        () => paintVineLeaf(
          canvas,
          leaf,
          to,
          variety,
          stem,
          fade: fade,
          into: wall,
        ),
      );
    }
    if (alpha < 1) canvas.restore();
  }
}
