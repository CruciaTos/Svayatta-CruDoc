import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// A drawn line kept as points, so that it can be bent along a fish's spine.
class FishPen {
  final List<Offset> points = [];

  void moveTo(double x, double y) => points.add(Offset(x, y));

  void cubicTo(
    double ax,
    double ay,
    double bx,
    double by,
    double x,
    double y, {
    int steps = 12,
  }) {
    final from = points.last;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps, u = 1 - t;
      final k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t;
      final k3 = t * t * t;
      points.add(
        Offset(
          k0 * from.dx + k1 * ax + k2 * bx + k3 * x,
          k0 * from.dy + k1 * ay + k2 * by + k3 * y,
        ),
      );
    }
  }

  void quadTo(double ax, double ay, double x, double y, {int steps = 8}) {
    final from = points.last;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps, u = 1 - t;
      points.add(
        Offset(
          u * u * from.dx + 2 * u * t * ax + t * t * x,
          u * u * from.dy + 2 * u * t * ay + t * t * y,
        ),
      );
    }
  }

  /// An oval about ([x], [y]), leaning by [turn].
  static List<Offset> oval(
    double x,
    double y,
    double rx,
    double ry, [
    double turn = 0,
  ]) {
    final c = math.cos(turn), s = math.sin(turn);
    return [
      for (var i = 0; i < 20; i++)
        () {
          final a = 2 * math.pi * i / 20;
          final u = rx * math.cos(a), v = ry * math.sin(a);
          return Offset(x + u * c - v * s, y + u * s + v * c);
        }(),
    ];
  }
}

/// The solid shape of a fish's body: how far it reaches above and below the
/// spine all the way along, and how fat it is from side to side.
class FishForm {
  /// [top] and [bottom] run from the nose back to where the tail joins.
  /// [fat] is how wide the body is for its height (1 is round).
  FishForm({required this.top, required this.bottom, required this.fat});

  final List<Offset> top, bottom;
  final double fat;

  double get nose => top.first.dx;
  double get back => top.last.dx;

  static double _at(List<Offset> line, double s) {
    if (s >= line.first.dx) return line.first.dy;
    if (s <= line.last.dx) return line.last.dy;
    var lo = 0, hi = line.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (line[mid].dx >= s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final a = line[lo], b = line[hi];
    final t = (a.dx - s) / math.max(1e-6, a.dx - b.dx);
    return a.dy + (b.dy - a.dy) * t;
  }

  double topAt(double s) => _at(top, s);
  double bottomAt(double s) => _at(bottom, s);

  /// How far the side stands out from the middle at ([s], [y]).
  double sideAt(double s, double y) {
    final a = topAt(s), b = bottomAt(s);
    final half = (b - a) / 2;
    if (half < 0.01) return 0;
    final rel = (y - (a + b) / 2) / half;
    return fat * half * math.sqrt(math.max(0, 1 - rel * rel));
  }
}

/// A fish's spine, seen from the side: one smooth curve that swings as it
/// swims and comes round through the viewer as it turns.
///
/// Places on the fish are given as (along, height, out): along the spine
/// toward the nose, down from it, and out to the side that is seen when it
/// faces right. Seen a little from above, as the bowl is, what comes nearer
/// also sits lower.
class FishSpine {
  /// [faces] are the head, front body, rear body and tail, each from 1
  /// (facing right) to -1 (left). [beat] is where the tail is in its stroke
  /// and [swing] how hard it beats.
  FishSpine({
    required List<double> faces,
    required double beat,
    required double swing,
  }) {
    final turn = [for (final f in faces) math.acos(f.clamp(-1.0, 1.0))];
    for (var i = 0; i < _count; i++) {
      final s = _lo + i * _step;
      final round = _turnAt(turn, s);
      // The wave grows from almost nothing at the head to the tail, and
      // runs backward. It dies away mid-turn and comes back mirrored, so a
      // fish facing left is the exact mirror of one facing right.
      final u = ((7 - s) / 18).clamp(0.0, 1.25);
      final sway =
          swing *
          (0.07 + 0.62 * u * u) *
          math.sin(beat - 0.19 * (7 - s) + 0.9) *
          math.cos(round);
      _cos[i] = math.cos(round + sway);
      _sin[i] = math.sin(round + sway);
    }
    for (var i = _middle + 1; i < _count; i++) {
      _x[i] = _x[i - 1] + _step * (_cos[i] + _cos[i - 1]) / 2;
      _z[i] = _z[i - 1] + _step * (_sin[i] + _sin[i - 1]) / 2;
    }
    for (var i = _middle - 1; i >= 0; i--) {
      _x[i] = _x[i + 1] - _step * (_cos[i] + _cos[i + 1]) / 2;
      _z[i] = _z[i + 1] - _step * (_sin[i] + _sin[i + 1]) / 2;
    }
  }

  static const _lo = -20.0, _step = 0.5, _count = 70;

  /// The place it turns about, which stays put.
  static const pivot = 2.0;
  static const _middle = 44; // (pivot - _lo) / _step

  /// How much lower something nearer sits.
  static const _tilt = 0.4;

  final _x = Float64List(_count)..[_middle] = pivot;
  final _z = Float64List(_count);
  final _cos = Float64List(_count);
  final _sin = Float64List(_count);

  static const _knots = [7.5, 2.0, -3.5, -10.0];

  static double _turnAt(List<double> turn, double s) {
    if (s >= _knots.first) return turn.first;
    for (var i = 1; i < 4; i++) {
      if (s >= _knots[i]) {
        final t = (s - _knots[i]) / (_knots[i - 1] - _knots[i]);
        return turn[i] + (turn[i - 1] - turn[i]) * t;
      }
    }
    return turn.last;
  }

  double _read(Float64List of, double s) {
    final f = ((s - _lo) / _step).clamp(0.0, _count - 1.001);
    final i = f.floor();
    return of[i] + (of[i + 1] - of[i]) * (f - i);
  }

  /// How far the fish is side on at [s]: 1 facing right, 0 facing us.
  double sideOn(double s) => _read(_cos, s);

  /// How far it faces us at [s].
  double headOn(double s) => _read(_sin, s);

  Offset at(double s, double y, [double out = 0]) =>
      Offset(_read(_x, s) - out * _read(_sin, s), y + _tilt * _read(_z, s));

  /// The outline [points], flat along the middle of the fish, bent with it.
  Path bend(List<Offset> points) =>
      Path()..addPolygon([for (final p in points) at(p.dx, p.dy)], true);

  /// The body between [from] and [to] (toward the nose) as one solid shape,
  /// its near and far sides both counted. With [above] or [below], only the
  /// part of it under or over that height.
  Path solid(
    FishForm form, {
    double? from,
    double? to,
    double Function(double s)? below,
    double Function(double s)? above,
  }) {
    final a = math.max(from ?? form.back, form.back);
    final b = math.min(to ?? form.nose, form.nose);
    const n = 36;
    final path = Path();
    Offset? t0, b0;
    var r0 = 0.0;
    for (var i = 0; i <= n; i++) {
      // Closer together toward the nose, where the outline is round.
      final s = b - (b - a) * math.pow(i / n, 1.8);
      var top = form.topAt(s), bottom = form.bottomAt(s);
      final wide = form.fat * (bottom - top) / 2 * headOn(s).abs();
      if (below != null) top = math.min(bottom, math.max(top, below(s)));
      if (above != null) bottom = math.max(top, math.min(bottom, above(s)));
      final t1 = at(s, top), b1 = at(s, bottom);
      if (below == null && above == null) {
        if (wide > 0.2) {
          path.addOval(
            Rect.fromCenter(
              center: Offset.lerp(t1, b1, 0.5)!,
              width: 2 * wide,
              height: bottom - top,
            ),
          );
        }
      } else if (wide > 1 && bottom > top) {
        path.addRect(Rect.fromLTRB(t1.dx - wide, t1.dy, t1.dx + wide, b1.dy));
      }
      if (t0 != null) {
        _quad(path, t0, t1, b1, b0!);
        if (wide > 0.05 && (below != null || above != null)) {
          // The same piece again where each flank stands out.
          for (final k in const [-1.0, 1.0]) {
            final u = Offset(k * r0, 0), v = Offset(k * wide, 0);
            _quad(path, t0 + u, t1 + v, b1 + v, b0 + u);
          }
        }
      }
      t0 = t1;
      b0 = b1;
      r0 = wide;
    }
    return path;
  }

  /// Adds a four cornered piece, always wound the same way round, so that
  /// pieces that overlap mid-turn add up and never cancel out.
  static void _quad(Path path, Offset a, Offset b, Offset c, Offset d) {
    final area = (c.dx - a.dx) * (d.dy - b.dy) - (d.dx - b.dx) * (c.dy - a.dy);
    path.addPolygon(area >= 0 ? [a, b, c, d] : [d, c, b, a], true);
  }

  /// [points] painted on the side of the body: the one seen facing right, or
  /// with [side] -1 the other.
  Path onSide(FishForm form, List<Offset> points, double side) => Path()
    ..addPolygon([
      for (final p in points) at(p.dx, p.dy, side * form.sideAt(p.dx, p.dy)),
    ], true);
}
