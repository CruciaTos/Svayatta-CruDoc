import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor.dart';
import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor_path.dart';

/// Mount once at the app root, above everything. Draws the live cursor over
/// [child] (dialogs and sheets included) and never takes a touch.
class LiveCursorOverlay extends StatefulWidget {
  const LiveCursorOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<LiveCursorOverlay> createState() => _LiveCursorOverlayState();
}

class _Pending {
  _Pending(this._action);
  final VoidCallback _action;
  bool _done = false;

  void run() {
    if (_done) return;
    _done = true;
    _action();
  }
}

class _LiveCursorOverlayState extends State<LiveCursorOverlay>
    with TickerProviderStateMixin
    implements LiveCursorHost {
  /// The tap itself: the pointer dips and a ripple spreads.
  static const _pressTime = Duration(milliseconds: 70);
  static const _rippleTime = Duration(milliseconds: 320);
  static const _fadeIn = Duration(milliseconds: 80);
  static const _fadeOut = Duration(milliseconds: 180);
  static const _stayAfterTap = Duration(milliseconds: 600);
  static const _trailKeep = 12;
  static const _trailLife = 150; // ms a trail point stays visible

  late final AnimationController _move = AnimationController(vsync: this)
    ..addListener(_onMove);
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: _rippleTime,
  );
  late final AnimationController _fade = AnimationController(vsync: this);
  final Stopwatch _clock = Stopwatch()..start();

  Offset? _pos;
  LiveCursorPath? _path;
  final List<({Offset at, int ms})> _trail = [];
  _Pending? _pending;
  int _token = 0;
  Timer? _fadeTimer;

  @override
  void initState() {
    super.initState();
    LiveCursor.attachHost(this);
  }

  @override
  void dispose() {
    LiveCursor.detachHost(this);
    _fadeTimer?.cancel();
    _flushPending();
    _move.dispose();
    _press.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _flushPending() {
    final p = _pending;
    _pending = null;
    p?.run();
  }

  @override
  Offset? centerOf(GlobalKey key) {
    final target = key.currentContext?.findRenderObject();
    final me = context.findRenderObject();
    if (target is! RenderBox || !target.attached || !target.hasSize) {
      return null;
    }
    if (me is! RenderBox || !me.hasSize || target.size.isEmpty) return null;
    final center = me.globalToLocal(
      target.localToGlobal(target.size.center(Offset.zero)),
    );
    final screen = (Offset.zero & me.size).deflate(CruSpace.s4);
    return screen.contains(center) ? center : null;
  }

  Offset _startPoint() {
    final size = (context.findRenderObject() as RenderBox).size;
    // First use: the voice pill's place at the top of a PC window, the mic
    // corner on a phone.
    return usesDesktopLayout(context)
        ? Offset(size.width / 2, CruSpace.s24)
        : Offset(size.width - CruSpace.s32, size.height - 140);
  }

  void _onMove() {
    final path = _path;
    if (path == null) return;
    final at = path.at(_move.value);
    _pos = at;
    _trail.add((at: at, ms: _clock.elapsedMilliseconds));
    if (_trail.length > _trailKeep) _trail.removeAt(0);
  }

  @override
  Future<void> pressAt(Offset target, VoidCallback action) async {
    // Gliding with the platform asking for reduced motion (or Low-end mode):
    // no cursor, the screen just changes.
    if (!mounted || CruMotion.of(context) == Duration.zero) {
      action();
      return;
    }
    // A press still on its way finishes first, so no navigation is lost.
    _flushPending();
    final pending = _Pending(action);
    _pending = pending;
    final token = ++_token;
    _fadeTimer?.cancel();

    try {
      final from = _pos ?? _startPoint();
      _pos = from;
      _trail.clear();
      _path = LiveCursorPath(from, target);
      _move.duration = _path!.duration;
      unawaited(_fade.animateTo(1, duration: _fadeIn));
      await _move.forward(from: 0).orCancel;
      if (!mounted || token != _token) return;
      unawaited(_press.forward(from: 0));
      await Future<void>.delayed(_pressTime);
      if (!mounted || token != _token) return;
    } on TickerCanceled {
      // Superseded or torn down; the action is run below.
    } catch (e, st) {
      debugPrint('Live cursor failed, running the action anyway: $e\n$st');
    } finally {
      if (identical(_pending, pending)) _pending = null;
      pending.run();
    }
    if (mounted && token == _token) {
      _fadeTimer = Timer(_stayAfterTap, () {
        if (mounted) unawaited(_fade.animateTo(0, duration: _fadeOut));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _CursorPainter(
                  state: this,
                  fill: c.isEvening ? c.label : c.ink,
                  outline: c.isEvening ? c.canvas : c.surface,
                  shade: c.ink,
                  repaint: Listenable.merge([_move, _press, _fade]),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CursorPainter extends CustomPainter {
  _CursorPainter({
    required this.state,
    required this.fill,
    required this.outline,
    required this.shade,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final _LiveCursorOverlayState state;
  final Color fill;
  final Color outline;
  final Color shade;

  /// The pointer's outline, tip at the origin (logical pixels).
  static final Path _arrow = Path()
    ..moveTo(0, 0)
    ..lineTo(0, 17)
    ..lineTo(4.2, 13.2)
    ..lineTo(7.1, 19.8)
    ..lineTo(9.8, 18.6)
    ..lineTo(6.9, 12.2)
    ..lineTo(12.2, 12.2)
    ..close();

  static const double _trailWidth = 3.5;
  static const double _rippleFrom = 6;
  static const double _rippleTo = 22;

  @override
  void paint(Canvas canvas, Size size) {
    final pos = state._pos;
    final opacity = state._fade.value;
    if (pos == null || opacity <= 0.01) return;

    final now = state._clock.elapsedMilliseconds;
    _paintTrail(canvas, now, opacity);

    final press = state._press.value;
    // Ripple at the tap.
    if (press > 0 && press < 1) {
      final t = Curves.easeOutCubic.transform(press);
      final radius = _rippleFrom + (_rippleTo - _rippleFrom) * t;
      final fade = (1 - press) * opacity;
      canvas.drawCircle(
        pos,
        radius,
        Paint()..color = shade.withValues(alpha: 0.10 * fade),
      );
      canvas.drawCircle(
        pos,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = shade.withValues(alpha: 0.38 * fade),
      );
    }

    // The pointer dips a little as it taps.
    final dip = press > 0 && press < 1
        ? 0.14 * math.sin(math.pi * math.min(1, press * 2.5))
        : 0.0;
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.scale(1.1 * (1 - dip));
    canvas.drawPath(
      _arrow.shift(const Offset(0, 1.5)),
      Paint()
        ..color = shade.withValues(alpha: 0.22 * opacity)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawPath(
      _arrow,
      Paint()..color = fill.withValues(alpha: opacity),
    );
    canvas.drawPath(
      _arrow,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = outline.withValues(alpha: 0.95 * opacity),
    );
    canvas.restore();
  }

  /// The last few positions as a stroke that tapers towards the tail and
  /// fades with age.
  void _paintTrail(Canvas canvas, int now, double opacity) {
    final trail = state._trail;
    for (var i = 1; i < trail.length; i++) {
      final age = now - trail[i].ms;
      if (age >= _LiveCursorOverlayState._trailLife) continue;
      final along = i / (trail.length - 1);
      final life = 1 - age / _LiveCursorOverlayState._trailLife;
      canvas.drawLine(
        trail[i - 1].at,
        trail[i].at,
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = _trailWidth * along
          ..color = shade.withValues(alpha: 0.30 * along * life * opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_CursorPainter old) =>
      fill != old.fill || outline != old.outline || shade != old.shade;
}
