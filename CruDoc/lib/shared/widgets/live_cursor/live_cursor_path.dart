import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/animation.dart' show Curves;

/// The route one cursor glide takes: a cubic Bezier whose two control points
/// are pushed sideways by random amounts (same side, or an S), plus a small
/// low-frequency wobble across the path that dies out on arrival, and a
/// slightly uneven pace. Never a straight line; always lands exactly on
/// [end].
///
/// Pure maths: [at] takes the share of the glide's time that has passed
/// (0 to 1) and returns where the pointer is.
class LiveCursorPath {
  LiveCursorPath(this.start, this.end, {math.Random? random}) {
    final rng = random ?? math.Random();
    final delta = end - start;
    final length = delta.distance;
    distance = length;
    duration = durationFor(length);
    if (length < 0.5) {
      _normal = Offset.zero;
      _c1 = start;
      _c2 = end;
      return;
    }
    _normal = Offset(-delta.dy / length, delta.dx / length);

    double between(double a, double b) => a + rng.nextDouble() * (b - a);
    // How far sideways a control point is pushed, capped so a long move
    // swings but doesn't loop.
    double sway(double share) => math.min(share * length, _maxSway);

    final side = rng.nextBool() ? 1.0 : -1.0;
    final sCurve = rng.nextDouble() < 0.4;
    final first = sway(between(0.15, 0.30));
    final second = sCurve
        ? -sway(between(0.10, 0.22))
        : sway(between(0.10, 0.30));
    _c1 = start + delta * 0.28 + _normal * (side * first);
    _c2 = start + delta * 0.70 + _normal * (side * second);

    _wobbleAmp =
        (rng.nextBool() ? 1.0 : -1.0) *
        math.min(_maxWobble, length * 0.03) *
        between(0.5, 1.0);
    _wobbleCycles = between(1.4, 2.6);
    _wobblePhase = between(0, 2 * math.pi);
    _pace = between(-0.28, 0.28);
  }

  final Offset start;
  final Offset end;

  /// Straight-line distance, in logical pixels.
  late final double distance;

  /// How long the glide takes: about 220 ms for a short hop to 320 ms
  /// across the screen, never above [maxDuration].
  late final Duration duration;

  static const Duration minDuration = Duration(milliseconds: 220);
  static const Duration maxDuration = Duration(milliseconds: 380);
  static const double _maxSway = 160;
  static const double _maxWobble = 7;

  late final Offset _normal;
  late final Offset _c1;
  late final Offset _c2;
  double _wobbleAmp = 0;
  double _wobbleCycles = 2;
  double _wobblePhase = 0;
  double _pace = 0;

  static Duration durationFor(double distance) {
    final share = (distance / 1200).clamp(0.0, 1.0);
    final ms = 220 + 100 * share;
    final capped = math.min(ms, maxDuration.inMilliseconds.toDouble());
    return Duration(milliseconds: capped.round());
  }

  /// The pointer's place when [t] (0 to 1) of the glide's time has passed.
  Offset at(double t) {
    if (t <= 0) return start;
    if (t >= 1) return end;
    // Uneven pace that still only moves forward, then a strong ease-off.
    final warped = (t + _pace * math.sin(2 * math.pi * t) / (2 * math.pi))
        .clamp(0.0, 1.0);
    final p = Curves.easeOutQuart.transform(warped);
    final u = 1 - p;
    final base =
        start * (u * u * u) +
        _c1 * (3 * u * u * p) +
        _c2 * (3 * u * p * p) +
        end * (p * p * p);
    // Fades to nothing at both ends, so it lands on the centre.
    final envelope = math.sin(math.pi * p) * (1 - p);
    final wobble =
        _wobbleAmp *
        envelope *
        math.sin(2 * math.pi * _wobbleCycles * p + _wobblePhase);
    return base + _normal * wobble;
  }
}
