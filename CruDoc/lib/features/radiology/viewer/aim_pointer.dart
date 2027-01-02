import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/radiology/viewer/annotation_painter.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// How the cursor offset's sight and finger pad move between their states.
/// Still whenever nothing changes.
class RadAimMotion extends ChangeNotifier {
  RadAimMotion(TickerProvider vsync) {
    AnimationController make([int ms = 180]) => AnimationController(
      vsync: vsync,
      duration: Duration(milliseconds: ms),
    )..addListener(notifyListeners);
    _shown = make(240);
    _lock = make();
    _touch = make();
    _hold = make(110);
    _ripple = make(420)..value = 1;
  }

  late final AnimationController _shown, _lock, _touch, _hold, _ripple;

  double get shown => CruMotion.curve.transform(_shown.value);

  /// On a point Register would pick up, or with one in hand.
  double get lock => CruMotion.curve.transform(_lock.value);

  /// A finger is on the pad.
  double get touch => CruMotion.curve.transform(_touch.value);

  /// Register is held.
  double get hold => CruMotion.curve.transform(_hold.value);

  /// The ring Register sends out, 0 to 1; 1 is gone.
  double get ripple => Curves.easeOut.transform(_ripple.value);

  void update({
    required bool shown,
    required bool lock,
    required bool touch,
    required bool hold,
    required bool still,
  }) {
    final pressed = hold && !_on(_hold);
    _to(_shown, shown, still || !shown);
    _to(_lock, lock, still);
    _to(_touch, touch, still);
    _to(_hold, hold, still);
    if (pressed && !still) _ripple.forward(from: 0);
  }

  bool _on(AnimationController c) =>
      c.status == AnimationStatus.forward ||
      c.status == AnimationStatus.completed;

  void _to(AnimationController c, bool on, bool still) {
    if (still) {
      if (c.value != (on ? 1 : 0)) c.value = on ? 1 : 0;
    } else if (on != _on(c)) {
      on ? c.forward() : c.reverse();
    }
  }

  @override
  void dispose() {
    for (final c in [_shown, _lock, _touch, _hold, _ripple]) {
      c.dispose();
    }
    super.dispose();
  }
}

/// The cursor offset on the image: a soft pad for the finger, a fading trail
/// up to the sight, and the sight itself where the tool works. The sight is
/// open in the middle, so what it points at is never covered. On a point it
/// turns white, twists and closes in.
class RadAimPainter extends CustomPainter {
  RadAimPainter({
    required Listenable moved,
    required this.motion,
    required this.pad,
    required this.sight,
  }) : super(repaint: Listenable.merge([moved, motion]));

  final RadAimMotion motion;

  /// Read as it paints: they move without the pane being built again.
  final Offset? Function() pad;
  final Offset? Function() sight;

  static const _ink = RadInk.annotation;
  static const _padRadius = 16.0;
  static const _sightRadius = 14.0;

  /// A light line on a dark one, to read on bone and on air.
  void _lines(Canvas canvas, Path path, Color color, double width) {
    Paint p(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w;
    canvas
      ..drawPath(path, p(RadInk.labelFill, width + 2))
      ..drawPath(path, p(color, width));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final pad = this.pad(), sight = this.sight();
    if (pad == null || sight == null) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _paintTrail(canvas, pad, sight);
    _paintPad(canvas, pad);
    _paintSight(canvas, sight);
    canvas.restore();
  }

  void _paintTrail(Canvas canvas, Offset pad, Offset sight) {
    final way = sight - pad;
    const gap = 9.0, from = _padRadius + 9, clear = _sightRadius + 10;
    final room = way.distance - from - clear;
    if (room <= 0) return;
    final step = way / way.distance;
    final n = (room / gap).floor();
    for (var i = 0; i <= n; i++) {
      final t = n == 0 ? 0.0 : i / n;
      final at = pad + step * (from + i * gap);
      final r = 2.2 - 1.2 * t;
      // They come out of the pad one after the other.
      final a = (motion.shown * 2 - t).clamp(0.0, 1.0) * (0.85 - 0.45 * t);
      canvas
        ..drawCircle(
          at,
          r + 1,
          Paint()..color = RadInk.viewport.withValues(alpha: a * 0.5),
        )
        ..drawCircle(at, r, Paint()..color = _ink.withValues(alpha: a));
    }
  }

  void _paintPad(Canvas canvas, Offset at) {
    final touch = motion.touch;
    final r = (_padRadius + 4 * touch) * (0.6 + 0.4 * motion.shown);
    final rim = Path()..addOval(Rect.fromCircle(center: at, radius: r));
    if (touch > 0) {
      canvas.drawCircle(
        at,
        r + 8 * touch,
        Paint()..color = _ink.withValues(alpha: 0.16 * touch),
      );
    }
    canvas.drawCircle(
      at,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _ink.withValues(alpha: 0.12),
            _ink.withValues(alpha: 0.42 + 0.14 * touch),
          ],
        ).createShader(Rect.fromCircle(center: at, radius: r)),
    );
    _lines(canvas, rim, _ink, 1.5);
    canvas
      ..drawCircle(at, 6.5, Paint()..color = RadInk.labelFill)
      ..drawCircle(at, 5.5, Paint()..color = _ink);
  }

  void _paintSight(Canvas canvas, Offset at) {
    final lock = motion.lock, hold = motion.hold;
    final color = Color.lerp(_ink, RadInk.selected, lock)!;
    final r =
        (_sightRadius - 2.5 * lock - 1.5 * hold) * (1.5 - 0.5 * motion.shown);
    final ripple = motion.ripple;
    if (ripple < 1) {
      canvas.drawCircle(
        at,
        r + 18 * ripple,
        Paint()
          ..color = color.withValues(alpha: 0.8 * (1 - ripple))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    // Four arcs with a short tick in each gap; locking turns the arcs over
    // the ticks, so the ring closes.
    const arc = math.pi * 0.34;
    final ring = Path(), ticks = Path();
    for (var i = 0; i < 4; i++) {
      final side = i * math.pi / 2;
      ring.addArc(
        Rect.fromCircle(center: at, radius: r),
        side + (1 + lock) * math.pi / 4 - arc / 2,
        arc,
      );
      final out = Offset.fromDirection(side);
      final from = at + out * (r - 3.5 * (1 - lock));
      final to = at + out * (r + 2.5 * (1 - lock));
      ticks
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
    }
    if (lock < 1) _lines(canvas, ticks, color, 1.5);
    _lines(canvas, ring, color, 2 + 0.6 * lock + 0.6 * hold);
    canvas
      ..drawCircle(at, 2.6, Paint()..color = RadInk.labelFill)
      ..drawCircle(at, 1.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(RadAimPainter old) => old.motion != motion;
}
