/// The face of one date on the phone's Schedule calendar: its circle, number
/// and booking dots, and the small motions each action gives them.
///
/// A booked day wears one dot per booking, spaced evenly clockwise from
/// twelve, appointments first and then home visits. Up to [_ringMax] the
/// circle shrinks and the dots ring it; beyond that it grows and holds them.
library;

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule_backdrop.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Something that happened to the calendar as a whole, which the dates answer.
enum ScheduleCue {
  /// The Schedule tab came on screen: from the middle column outwards.
  enter,

  /// The next week: a lean that runs left to right.
  weekNext,

  /// The week before: the same, right to left.
  weekBack,

  /// The month finished opening: the rows swell, top to bottom.
  monthOpen,

  /// The month folded: the columns dip, outsides first.
  monthFold,

  /// The next month: dots flare in a diagonal from the top left.
  monthNext,

  /// The month before: dots wind back in a diagonal from the bottom right.
  monthBack,

  /// Today was asked for: a halo leaves today's circle.
  today,

  /// A second tap, to book: that day's dots turn all the way round.
  book,
}

/// One firing of a [ScheduleCue]. [day] is set for cues aimed at one date.
class ScheduleCueEvent {
  ScheduleCueEvent(this.cue, {this.day}) : id = ++_count, at = DateTime.now();

  static int _count = 0;

  final ScheduleCue cue;
  final DateTime? day;
  final int id;
  final DateTime at;
}

/// Hands the latest cue to the dates below it.
class ScheduleCueScope
    extends InheritedNotifier<ValueNotifier<ScheduleCueEvent?>> {
  const ScheduleCueScope({
    super.key,
    required ValueNotifier<ScheduleCueEvent?> super.notifier,
    required super.child,
  });

  static ScheduleCueEvent? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ScheduleCueScope>()
      ?.notifier
      ?.value;
}

/// What a date itself just went through.
enum _Change {
  none,
  selectFree,
  selectBooked,
  selectPast,
  deselect,
  loaded,
  firstBooking,
  apptAdded,
  homeAdded,
  removed,
  lastRemoved,
  toFull,
  toRing,
  typeChanged,
}

const _circle = 36.0;
const _shrunk = 24.0;
const _grown = 42.0;
const _dot = 4.0;
const _insideDot = 3.0;
const _ringMax = 10;
const _insideMax = 20;

double _sizeFor(int total) =>
    total == 0 ? _circle : (total > _ringMax ? _grown : _shrunk);

class ScheduleDayFace extends StatefulWidget {
  const ScheduleDayFace({
    super.key,
    required this.day,
    required this.appts,
    required this.home,
    required this.loaded,
    required this.selected,
    required this.isToday,
    required this.isPast,
  });

  /// The side of the square a face takes.
  static const extent = _grown;

  final DateTime day;
  final int appts;
  final int home;

  /// Whether the counts are real yet, or the bookings are still loading.
  final bool loaded;
  final bool selected;
  final bool isToday;
  final bool isPast;

  @override
  State<ScheduleDayFace> createState() => _ScheduleDayFaceState();
}

class _ScheduleDayFaceState extends State<ScheduleDayFace>
    with TickerProviderStateMixin {
  /// The date's own change (selection, bookings) and the calendar's cue run
  /// apart, so one never cuts the other short.
  late final _change = AnimationController(vsync: this, value: 1);
  late final _event = AnimationController(vsync: this, value: 1);

  _Change _kind = _Change.none;
  int _fromAppts = 0;
  int _fromHome = 0;

  /// Booking changes wait this long, so the sheet that made them is gone.
  int _lead = 0;
  int _run = 1;

  ScheduleCue? _cue;
  int _cueSeen = 0;
  int _cueDelay = 0;
  int _cueRun = 1;

  bool _pressed = false;
  Offset _downAt = Offset.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final event = ScheduleCueScope.of(context);
    if (event == null || event.id == _cueSeen) return;
    _cueSeen = event.id;
    // A date built long after the cue (a later page) stays still.
    if (DateTime.now().difference(event.at).inMilliseconds > 500) return;
    final target = event.day;
    if (target != null && !DateUtils.isSameDay(target, widget.day)) return;
    _playCue(event.cue);
  }

  @override
  void didUpdateWidget(ScheduleDayFace old) {
    super.didUpdateWidget(old);
    if (!DateUtils.isSameDay(old.day, widget.day)) {
      _kind = _Change.none;
      _change.value = 1;
      return;
    }
    final kind = _changeFrom(old);
    if (kind == null) return;
    _fromAppts = old.appts;
    _fromHome = old.home;
    _kind = kind;
    final (lead, run) = switch (kind) {
      _Change.selectFree ||
      _Change.selectBooked ||
      _Change.selectPast ||
      _Change.deselect => (0, 260),
      _Change.loaded => (0, 450),
      _ => (250, 320),
    };
    _lead = lead;
    _run = run;
    _start(_change, lead + run);
  }

  _Change? _changeFrom(ScheduleDayFace old) {
    final was = old.appts + old.home;
    final now = widget.appts + widget.home;
    if (old.selected != widget.selected) {
      if (!widget.selected) return _Change.deselect;
      if (widget.isPast) return _Change.selectPast;
      return now > 0 ? _Change.selectBooked : _Change.selectFree;
    }
    if (old.appts == widget.appts && old.home == widget.home) return null;
    if (!old.loaded) return widget.loaded ? _Change.loaded : null;
    if (was == 0) return _Change.firstBooking;
    if (now == 0) return _Change.lastRemoved;
    if (was <= _ringMax && now > _ringMax) return _Change.toFull;
    if (was > _ringMax && now <= _ringMax) return _Change.toRing;
    if (was == now) return _Change.typeChanged;
    if (now < was) return _Change.removed;
    return widget.home > old.home ? _Change.homeAdded : _Change.apptAdded;
  }

  void _playCue(ScheduleCue cue) {
    final day = widget.day;
    final column = day.weekday - 1;
    final row = (day.day - 1 + DateTime(day.year, day.month).weekday - 1) ~/ 7;
    _cue = cue;
    _cueDelay = switch (cue) {
      ScheduleCue.enter => (column - 3).abs() * 40,
      ScheduleCue.weekNext => column * 30,
      ScheduleCue.weekBack => (6 - column) * 30,
      ScheduleCue.monthOpen => row * 50,
      ScheduleCue.monthFold => (3 - (column - 3).abs()) * 35,
      ScheduleCue.monthNext => (row + column) * 22,
      ScheduleCue.monthBack => (5 - row + 6 - column) * 22,
      ScheduleCue.today || ScheduleCue.book => 0,
    };
    _cueRun = switch (cue) {
      ScheduleCue.today => 520,
      ScheduleCue.book => 450,
      _ => 320,
    };
    _start(_event, _cueDelay + _cueRun);
  }

  /// Runs [controller] from the start, or jumps to the end under reduced
  /// motion and Low-end mode.
  void _start(AnimationController controller, int ms) {
    // Not CruMotion.of(context): this also runs from didUpdateWidget.
    final still =
        CruMotion.forceReduced ||
        (context
                .getInheritedWidgetOfExactType<MediaQuery>()
                ?.data
                .disableAnimations ??
            false);
    if (still) {
      controller.value = 1;
      return;
    }
    controller.duration = Duration(milliseconds: ms);
    controller.forward(from: 0);
  }

  @override
  void dispose() {
    _change.dispose();
    _event.dispose();
    super.dispose();
  }

  void _press(bool down) {
    if (_pressed != down) setState(() => _pressed = down);
  }

  @override
  Widget build(BuildContext context) {
    final green = context.cru.green;
    return Listener(
      onPointerDown: (e) {
        _downAt = e.position;
        _press(true);
      },
      // A finger that travels is swiping the calendar, not pressing a date.
      onPointerMove: (e) {
        if ((e.position - _downAt).distance > kTouchSlop) _press(false);
      },
      onPointerUp: (_) => _press(false),
      onPointerCancel: (_) => _press(false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _pressed ? 1 : 0),
        duration: CruMotion.of(context, const Duration(milliseconds: 120)),
        curve: CruMotion.curve,
        builder: (context, press, _) => AnimatedBuilder(
          animation: Listenable.merge([_change, _event]),
          builder: (context, _) => _face(press, green),
        ),
      ),
    );
  }

  Widget _face(double press, Color homeColor) {
    // Progress of the date's own change, after any lead.
    final p = ((_change.value * (_lead + _run) - _lead) / _run).clamp(0.0, 1.0);
    final kind = p < 1 ? _kind : _Change.none;
    final e = CruMotion.curve.transform(p);
    final bump = math.sin(math.pi * p);

    final total = widget.appts + widget.home;
    final fromTotal = kind == _Change.none ? total : _fromAppts + _fromHome;
    final selecting =
        kind == _Change.selectFree ||
        kind == _Change.selectBooked ||
        kind == _Change.selectPast;
    // How far the white of the selected day has come.
    final sel = selecting
        ? e
        : kind == _Change.deselect
        ? 1 - e
        : (widget.selected ? 1.0 : 0.0);

    var size = lerpDouble(_sizeFor(fromTotal), _sizeFor(total), e)!;
    var scale = 1.0 - 0.1 * press;
    var shift = Offset.zero;
    var turn = 0.0;
    var spread = 1.5 * press;
    var halo = 0.0;

    if (kind == _Change.selectBooked) turn += 0.5 * bump;
    if (kind == _Change.selectPast) {
      shift += Offset(2.2 * math.sin(3 * math.pi * p) * (1 - p), 0);
    }

    // The calendar's cue: each one leaves and comes back to rest.
    final q = ((_event.value * (_cueDelay + _cueRun) - _cueDelay) / _cueRun)
        .clamp(0.0, 1.0);
    if (_cue != null && q > 0 && q < 1) {
      final b = math.sin(math.pi * q);
      switch (_cue!) {
        case ScheduleCue.enter:
          scale += 0.08 * b;
          spread += 1.5 * b;
        case ScheduleCue.weekNext:
          shift += Offset(3.5 * b, 0);
          turn += 0.35 * b;
        case ScheduleCue.weekBack:
          shift += Offset(-3.5 * b, 0);
          turn -= 0.35 * b;
        case ScheduleCue.monthOpen:
          scale += 0.07 * b;
        case ScheduleCue.monthFold:
          scale -= 0.09 * b;
        case ScheduleCue.monthNext:
          shift += Offset(0, -2 * b);
          spread += 2 * b;
        case ScheduleCue.monthBack:
          shift += Offset(0, 2 * b);
          turn -= 0.6 * b;
        case ScheduleCue.today:
          halo = q;
        case ScheduleCue.book:
          turn += 2 * math.pi * CruMotion.curve.transform(q);
          scale += 0.06 * b;
      }
    }

    final ink = widget.isPast
        ? Colors.white.withValues(alpha: 0.42)
        : Colors.white;
    return SizedBox.square(
      dimension: _grown,
      child: Transform.translate(
        offset: shift,
        child: Transform.scale(
          scale: scale,
          child: CustomPaint(
            painter: _FacePainter(
              radius: size / 2,
              fill: widget.isToday
                  ? kScheduleNavyToday
                  : (widget.isPast ? kSchedulePast : kScheduleNavy),
              // Selecting blooms from the centre; letting go drains to it.
              white: size / 2 * sel,
              whiteAlpha: kind == _Change.deselect ? sel : 1,
              ripple: kind == _Change.selectFree ? p : 0,
              halo: halo,
              dots: _dots(kind, p, e, sel, total, turn, spread, homeColor),
            ),
            child: Center(
              child: Transform.scale(
                scale: 1 + (selecting ? 0.12 * bump : 0),
                child: Text(
                  '${widget.day.day}',
                  style: MobileType.date.tabular
                      .copyWith(
                        fontSize: size < _circle ? 13 + 3 * _fontT(size) : 16,
                        fontWeight: sel > 0.5
                            ? FontWeight.w700
                            : FontWeight.w400,
                      )
                      .tint(Color.lerp(ink, kScheduleBlue, sel)!),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 0 on the shrunk circle, 1 on the plain one.
  double _fontT(double size) =>
      ((size - _shrunk) / (_circle - _shrunk)).clamp(0.0, 1.0);

  List<_Dot> _dots(
    _Change kind,
    double p,
    double e,
    double sel,
    int total,
    double turn,
    double spread,
    Color homeColor,
  ) {
    final dim = widget.isPast ? 0.5 : 1.0;
    // A booking that swaps type keeps its place and changes colour.
    final byIndex = kind == _Change.typeChanged;

    Map<String, _Dot> layout(int appts, int home) {
      final all = appts + home;
      final inside = all > _ringMax;
      final a = math.min(appts, _insideMax);
      final n = a + math.min(home, _insideMax - a);
      // Inside the selected day's white circle cyan is too faint; an outer
      // ring is always on the blue card.
      final apptColor = Color.lerp(
        kScheduleCyan,
        kScheduleBlue,
        inside ? sel : 0,
      )!;
      return {
        for (var i = 0; i < n; i++)
          byIndex ? '$i' : (i < a ? 'a$i' : 'h${i - a}'): _Dot(
            angle: 2 * math.pi * i / n - math.pi / 2,
            radius: inside ? _grown / 2 - 4 : (_circle - _dot) / 2,
            size: inside ? _insideDot : _dot,
            color: i < a ? apptColor : homeColor,
            alpha: dim,
          ),
      };
    }

    final to = layout(widget.appts, widget.home);
    final from = kind == _Change.none ? to : layout(_fromAppts, _fromHome);
    // Before its lead is over, a change still shows what was there.
    final dots = <_Dot>[];
    var i = 0;
    for (final MapEntry(:key, value: dot) in to.entries) {
      final old = from[key];
      var d = dot;
      if (kind == _Change.loaded) {
        // One after another, clockwise.
        final t = (p * 1.6 - 0.6 * i / to.length).clamp(0.0, 1.0);
        d = d.copy(size: d.size * t, alpha: d.alpha * t);
      } else if (old != null) {
        d = _Dot(
          angle: lerpDouble(old.angle, d.angle, e)!,
          radius: lerpDouble(old.radius, d.radius, e)!,
          size: lerpDouble(old.size, d.size, e)!,
          color: Color.lerp(old.color, d.color, e)!,
          alpha: d.alpha,
        );
        if (byIndex) d = d.copy(radius: d.radius - 2 * math.sin(math.pi * p));
      } else if (kind == _Change.homeAdded) {
        // Drops in from outside, with a halo where it lands.
        d = d.copy(radius: d.radius + 5 * (1 - e), alpha: d.alpha * e, halo: p);
      } else if (kind == _Change.firstBooking) {
        // Bursts out of the circle as it shrinks.
        d = d.copy(radius: d.radius * e, size: d.size * e);
      } else {
        d = d.copy(size: d.size * e);
      }
      dots.add(d);
      i++;
    }
    if (kind != _Change.none && kind != _Change.loaded) {
      for (final MapEntry(:key, value: gone) in from.entries) {
        if (to.containsKey(key)) continue;
        // The last one falls into the centre; any other drifts away.
        dots.add(
          gone.copy(
            radius: kind == _Change.lastRemoved
                ? gone.radius * (1 - e)
                : gone.radius + 6 * e,
            alpha: gone.alpha * (1 - e),
          ),
        );
      }
    }
    return [
      for (final d in dots)
        d.copy(angle: d.angle + turn, radius: d.radius + spread),
    ];
  }
}

@immutable
class _Dot {
  const _Dot({
    required this.angle,
    required this.radius,
    required this.size,
    required this.color,
    required this.alpha,
    this.halo = 0,
  });

  final double angle;
  final double radius;
  final double size;
  final Color color;
  final double alpha;

  /// 0..1 while a ring spreads from the dot; 0 or 1 is none.
  final double halo;

  _Dot copy({
    double? angle,
    double? radius,
    double? size,
    double? alpha,
    double? halo,
  }) => _Dot(
    angle: angle ?? this.angle,
    radius: radius ?? this.radius,
    size: size ?? this.size,
    color: color,
    alpha: alpha ?? this.alpha,
    halo: halo ?? this.halo,
  );

  @override
  bool operator ==(Object other) =>
      other is _Dot &&
      other.angle == angle &&
      other.radius == radius &&
      other.size == size &&
      other.color == color &&
      other.alpha == alpha &&
      other.halo == halo;

  @override
  int get hashCode => Object.hash(angle, radius, size, color, alpha, halo);
}

class _FacePainter extends CustomPainter {
  const _FacePainter({
    required this.radius,
    required this.fill,
    required this.white,
    required this.whiteAlpha,
    required this.ripple,
    required this.halo,
    required this.dots,
  });

  final double radius;
  final Color fill;
  final double white;
  final double whiteAlpha;
  final double ripple;
  final double halo;
  final List<_Dot> dots;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final paint = Paint();
    canvas.drawCircle(centre, radius, paint..color = fill);
    if (white > 0) {
      canvas.drawCircle(
        centre,
        white,
        paint..color = Colors.white.withValues(alpha: whiteAlpha),
      );
    }

    void ring(Offset at, double r, double alpha) => canvas.drawCircle(
      at,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: alpha),
    );

    if (ripple > 0 && ripple < 1) {
      ring(centre, radius + (22 - radius) * ripple, 0.6 * (1 - ripple));
    }
    if (halo > 0 && halo < 1) {
      // Two rings, the second a beat behind.
      for (final lag in const [0.0, 0.3]) {
        final t = ((halo - lag) / 0.7).clamp(0.0, 1.0);
        if (t > 0 && t < 1) ring(centre, radius + 6 * t, 0.7 * (1 - t));
      }
    }
    for (final d in dots) {
      final at = centre + Offset.fromDirection(d.angle, d.radius);
      canvas.drawCircle(
        at,
        d.size / 2,
        paint..color = d.color.withValues(alpha: d.alpha),
      );
      if (d.halo > 0 && d.halo < 1) {
        ring(at, d.size / 2 + 3 * d.halo, 0.6 * (1 - d.halo));
      }
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.radius != radius ||
      old.fill != fill ||
      old.white != white ||
      old.whiteAlpha != whiteAlpha ||
      old.ripple != ripple ||
      old.halo != halo ||
      !_same(old.dots, dots);

  static bool _same(List<_Dot> a, List<_Dot> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
