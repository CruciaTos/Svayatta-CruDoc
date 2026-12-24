import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart';

/// The light that travels round a notice's edge while its action can still
/// be taken: it starts at one point and is back there when the time is up.
abstract final class CountdownEdge {
  static const _line = 2.0;
  static const _head = 34.0;

  /// Draws the first [progress] (0 to 1) of [outline]'s edge in [color].
  ///
  /// The line starts at the top centre and runs clockwise. With [openTop]
  /// (an island joined to the screen's top edge) it goes from one end of
  /// that edge to the other instead, as the top itself can't be seen.
  static void paint(
    Canvas canvas,
    Path outline,
    double progress,
    Color color, {
    double opacity = 1,
    bool openTop = false,
  }) {
    if (progress <= 0 || opacity <= 0) return;
    final m = outline.computeMetrics().first;
    final (start, dir, length) = _run(m, outline.getBounds(), openTop);
    final end = length * progress.clamp(0.0, 1.0);

    Path piece(double a, double b) {
      final p = Path();
      // Along the outline from its own start, wrapping past its end.
      void add(double x, double y) =>
          p.addPath(m.extractPath(x, y), Offset.zero);
      final from = dir > 0 ? start + a : start - b;
      final to = dir > 0 ? start + b : start - a;
      final f = from % m.length;
      final t = f + (to - from);
      if (t <= m.length) {
        add(f, t);
      } else {
        add(f, m.length);
        add(0, t - m.length);
      }
      return p;
    }

    Paint stroke(double width, double alpha, [double blur = 0]) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = color.withValues(alpha: alpha * opacity)
      ..maskFilter = blur == 0
          ? null
          : MaskFilter.blur(BlurStyle.normal, blur);

    final trail = piece(0, end);
    canvas
      ..drawPath(trail, stroke(7, 0.45, 5))
      ..drawPath(trail, stroke(_line, 0.9));
    // The moving end shines brighter.
    final head = piece(math.max(0, end - _head), end);
    canvas
      ..drawPath(head, stroke(9, 0.85, 7))
      ..drawPath(head, stroke(_line + 0.5, 1));
  }

  /// Where the line starts on [m], which way clockwise is, and how far it
  /// travels.
  static (double, double, double) _run(PathMetric m, Rect b, bool openTop) {
    const steps = 160;
    double near(Offset to) {
      var best = 0.0;
      var least = double.infinity;
      for (var i = 0; i < steps; i++) {
        final at = m.length * i / steps;
        final d =
            (m.getTangentForOffset(at)!.position - to).distanceSquared;
        if (d < least) {
          least = d;
          best = at;
        }
      }
      return best;
    }

    final top = near(b.topCenter);
    // Clockwise: along the top edge, x grows.
    final dir = m.getTangentForOffset(top)!.vector.dx >= 0 ? 1.0 : -1.0;
    if (!openTop) return (top, dir, m.length);
    // Down the left side, along the bottom and up the right.
    final left = near(b.topLeft);
    final right = near(b.topRight);
    final gap = ((right - left) * dir) % m.length;
    return (left, -dir, m.length - gap);
  }
}

/// Drives one [CountdownEdge]: [progress] runs once from 0 to 1 over the
/// notice's time, [opacity] fades it in and out.
class CountdownRun {
  CountdownRun(TickerProvider vsync)
    : progress = AnimationController(
        vsync: vsync,
        // It tells the time, so it runs in full even with animations off.
        animationBehavior: AnimationBehavior.preserve,
      ),
      opacity = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 200),
      );

  final AnimationController progress;
  final AnimationController opacity;
  Object? _of;

  /// Starts again for a new [notice]; the same one keeps its place.
  void follow(Object? notice, Duration time, {required bool visible}) {
    if (notice != null && !identical(notice, _of)) {
      progress
        ..duration = time
        ..forward(from: 0);
    }
    _of = notice;
    if (visible && notice != null) {
      opacity.forward();
    } else {
      opacity.reverse();
    }
  }

  /// [calm]: moves on once a second instead of all the time (animations
  /// off, or a slow phone).
  double value({required bool calm}) {
    final s = progress.duration?.inSeconds ?? 0;
    if (!calm || s == 0) return progress.value;
    return ((progress.value * s).floor() + 1).clamp(0, s) / s;
  }

  void dispose() {
    progress.dispose();
    opacity.dispose();
  }
}

/// Draws [CountdownEdge] round [child], a box with rounded corners.
class CountdownBorder extends StatefulWidget {
  const CountdownBorder({
    super.key,
    required this.notice,
    required this.time,
    required this.visible,
    required this.radius,
    required this.color,
    required this.child,
  });

  /// What is counted down; null when nothing is.
  final Object? notice;
  final Duration time;
  final bool visible;
  final double radius;
  final Color color;
  final Widget child;

  @override
  State<CountdownBorder> createState() => _CountdownBorderState();
}

class _CountdownBorderState extends State<CountdownBorder>
    with TickerProviderStateMixin {
  late final _run = CountdownRun(this);

  void _follow() =>
      _run.follow(widget.notice, widget.time, visible: widget.visible);

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(CountdownBorder old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _BorderPainter(
      _run,
      widget.radius,
      widget.color,
      MediaQuery.disableAnimationsOf(context),
    ),
    child: widget.child,
  );
}

class _BorderPainter extends CustomPainter {
  _BorderPainter(this.run, this.radius, this.color, this.calm)
    : super(repaint: Listenable.merge([run.progress, run.opacity]));

  final CountdownRun run;
  final double radius;
  final Color color;
  final bool calm;

  @override
  void paint(Canvas canvas, Size size) => CountdownEdge.paint(
    canvas,
    Path()..addRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(math.min(radius, size.shortestSide / 2)),
      ),
    ),
    run.value(calm: calm),
    color,
    opacity: run.opacity.value,
  );

  @override
  bool shouldRepaint(_BorderPainter old) =>
      old.radius != radius || old.color != color || old.calm != calm;
}
