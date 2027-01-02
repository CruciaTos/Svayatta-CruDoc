import 'dart:math' as math;

/// The things the fish does, each baked as its own run of pictures.
///
/// Every run starts and ends on the same pose, the home pose A: the tail
/// straight at the start of a beat, eyes open, calm, facing straight along
/// its way. So one run can follow another with a plain cut and no one can
/// see the join; nothing is ever faded into anything else.
enum FishReel {
  /// One beat of the tail: the way it swims.
  cruise,

  /// The same beat, with a blink in the middle of it.
  blink,

  /// One turn from facing right to facing left (mirror it for the other way).
  turn,

  /// A hard dash: two fast beats of the tail.
  dart,

  /// A quick excited shimmy of the tail, now and then.
  wiggle,

  /// Looks up, then down, and blinks, now and then.
  look,

  /// Glad: squinting eyes and a flurry of the tail; what the body does
  /// meanwhile is a [FishMove].
  cheer,

  /// Glad, and spinning on the spot: two pirouettes.
  twirl,

  /// A leap: crouches, shoots up out of the water, flies, dives back in. The
  /// tail beats hard when it launches and when it plunges, and rides still
  /// in the air; where the body goes is [FishLeap].
  leap,

  /// Swims over to a finger on the glass, looks out at whoever it is with
  /// both eyes, and swims back. The second of each pair is for a finger that
  /// is behind the fish, which has to turn round first.
  greet,
  greetBack,

  /// Goes for food and eats it, bite by bite.
  eat,
  eatBack,

  /// Turns to see something fall past.
  watch,
  watchBack,

  /// Races round the bowl on the spot: three fast circles, turning to face
  /// each way in turn as the tail beats hard; where it goes is a [FishMove].
  circle,
}

/// What the whole fish does on the canvas during a run, apart from how it is
/// posed: where it goes and how it turns. Every one is back at nothing at
/// both ends.
enum FishMove {
  none,

  /// Hops and loops the loop.
  loop,

  /// Leaps out of the water and dives back in (see [FishLeap]).
  leap,

  /// Sways and hops to a beat.
  dance,

  /// A small hop.
  hop,

  /// Rocks to the beat of a shimmy.
  rock,

  /// Tips its nose with its eyes.
  nod,

  /// A leap with a backward somersault, a forward one, or two backward ones.
  flip,
  frontflip,
  tumble,

  /// Skims out of the water in a low arc twice; skips across it like a
  /// stone; walks on its tail in little hops (see [FishHops]).
  dolphin,
  skip,
  tailwalk,

  /// Fast circles of the bowl; a figure of eight; a climbing spiral; a
  /// spiral down to the pebbles.
  laps,
  eight,
  corkscrew,
  spiral,

  /// Swims in waves; shivers to a quick beat.
  ripple,
  shimmy,

  /// Hops that spin: one high, three that settle, a dive.
  spinjump,
  bounce,
  drill,

  /// Stands on its tail to look about; comes up close to the glass; bows.
  peek,
  hello,
  bow,

  /// Shoots up and sinks back; slides backwards.
  rocket,
  backpedal,

  /// Goes over to a place and comes back: see [FishVisit].
  greet,
  greetBack,
  eat,
  eatBack,
  watch,
  watchBack;

  /// It leaves the water and is seen in the air.
  bool get airborne => switch (this) {
    leap || flip || frontflip || tumble || dolphin || skip || tailwalk => true,
    _ => false,
  };
}

/// A thing the fish goes over to.
enum FishVisit {
  greet(FishMove.greet, FishMove.greetBack),
  eat(FishMove.eat, FishMove.eatBack),
  watch(FishMove.watch, FishMove.watchBack);

  const FishVisit(this.ahead, this.behind);

  /// What it does for one it is facing, and for one behind it.
  final FishMove ahead, behind;
}

/// The timing of a visit, in seconds: it sets out at [go], is there at
/// [there], leaves at [leave] and is back where it was at [total]; through
/// each of [turns] (from, to) it comes round to an angle: 0 the way it was
/// facing, half a turn the other way, near a quarter looking out at us.
class FishTrip {
  const FishTrip(
    this.total, {
    required this.go,
    required this.there,
    required this.leave,
    required this.turns,
  });

  final double total, go, there, leave;
  final List<(double, double, double)> turns;

  /// Looking out it stays a little to one side: dead on, its fins would be
  /// no more than lines.
  static const _round = math.pi, _out = 1.14;

  /// When it takes each bite, in seconds.
  static const bites = [1.55, 2.0, 2.45, 2.9, 3.3];

  static const _trips = {
    FishMove.greet: FishTrip(
      3.7,
      go: 0,
      there: 1,
      leave: 2.35,
      turns: [(0.55, 1.05, _out), (2.1, 2.5, _round), (2.9, 3.4, 0)],
    ),
    FishMove.greetBack: FishTrip(
      3.7,
      go: 0.25,
      there: 1.2,
      leave: 2.4,
      turns: [(0.18, 0.65, _round), (0.8, 1.2, _round - _out), (2.15, 2.6, 0)],
    ),
    FishMove.eat: FishTrip(
      5.2,
      go: 0,
      there: 1.2,
      leave: 3.85,
      turns: [(3.65, 4.1, _round), (4.4, 4.9, 0)],
    ),
    FishMove.eatBack: FishTrip(
      5.1,
      go: 0.25,
      there: 1.35,
      leave: 3.85,
      turns: [(0.18, 0.65, _round), (3.6, 4.1, 0)],
    ),
    FishMove.watch: FishTrip(2.6, go: 0, there: 0.7, leave: 1.6, turns: []),
    FishMove.watchBack: FishTrip(
      2.8,
      go: 0.2,
      there: 0.8,
      leave: 1.8,
      turns: [(0.18, 0.62, _round), (1.75, 2.25, 0)],
    ),
  };

  static FishTrip? of(FishMove move) => _trips[move];

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0).toDouble();
    return c * c * (3 - 2 * c);
  }

  /// 0 where it set out from, 1 there, [t] seconds into it.
  double way(double t) =>
      _smooth((t - go) / (there - go)) *
      (1 - _smooth((t - leave) / (total - leave)));

  /// 1 while it is on its way there, -1 on its way back, 0 standing still.
  double heading(double t) {
    double leg(double from, double to) {
      final x = (t - from) / (to - from);
      return x <= 0 || x >= 1 ? 0 : math.sin(math.pi * x);
    }

    return leg(go, there) - leg(leave, total);
  }

  /// Which way a part of it faces: 1 as it was, -1 the other way.
  double face(double t) {
    var angle = 0.0;
    for (final (from, to, next) in turns) {
      angle += (next - angle) * _smooth((t - from) / (to - from));
    }
    return math.cos(angle);
  }
}

/// How one picture of the fish is posed.
class FishPose {
  const FishPose({
    this.cycle = 0,
    this.effort = 0.5,
    this.joy = 0,
    this.blink = 0,
    this.gaze = 0,
    this.wide = 0,
    this.munch = 0,
    this.faces = const [1.0, 1.0, 1.0, 1.0],
  });

  /// Where the tail is in its stroke, in radians; whole turns of it come
  /// back to the home pose.
  final double cycle;

  /// 0.5 cruising, up to 1.5 in a dart.
  final double effort;

  /// 0 to 1: how glad the eyes are.
  final double joy;

  /// 0 open, 1 shut.
  final double blink;

  /// Where the eyes look: -1 up to 1 down.
  final double gaze;

  /// 0 to 1: how wide the eyes are, in surprise.
  final double wide;

  /// 0 to 1: how open the mouth is.
  final double munch;

  /// Head, front body, rear body, tail: -1 facing left to 1 facing right.
  final List<double> faces;
}

/// What the phone should feel at a moment of a run, lightest first.
enum FishFeel { tick, soft, firm, thud }

/// A moment [at] (seconds into a run) the phone buzzes in a way [feel].
typedef FishCue = ({double at, FishFeel feel});

/// Where the fish is when it leaps, and how high it is to go, in the bowl's
/// own units (up is negative): [x] across the bowl, [depth] below the
/// surface, [room] it can dip below where it is before the pebbles, [top]
/// how far above where it is the top of the jump is, and [way] it faces
/// (1 right, -1 left). On a visit, where it is going is [ahead] of it and
/// [below] it. [mouth] is half the width of the opening it jumps through.
typedef FishSpot = ({
  double x,
  double depth,
  double room,
  double top,
  double way,
  double ahead,
  double below,
  double mouth,
});

/// How the whole fish is moved on the canvas at a moment of a [FishMove]:
/// [dx] forward of where it swims and [lift] (negative is up) in the bowl,
/// [spin] (radians, nose up over backwards) and [scale].
typedef FishShift = ({double dx, double lift, double spin, double scale});

/// The path of a leap, worked out as a real one is: it crouches, shoots up
/// through the surface faster than it has ever moved, slows as it climbs,
/// hangs at the top, falls faster and faster, hits the water at the speed it
/// left and is slowed by it, then drifts back up to where it started.
///
/// Every phase has a fixed length so the baked pictures of the tail line up
/// with it; only how high it goes changes, with the speed it needs for that.
abstract final class FishLeap {
  static const crouch = 0.45, burst = 0.18, flight = 1.05, plunge = 0.34;
  static const total = 3.1;

  /// When the middle of the fish crosses the surface going up, is at the top,
  /// crosses it coming down, and stops sinking.
  static const up = crouch + burst;
  static const apex = up + flight / 2;
  static const down = up + flight;
  static const under = down + plunge;

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0).toDouble();
    return c * c * (3 - 2 * c);
  }

  /// How the fish is moved [t] seconds into the leap. Unlike other moves,
  /// [FishShift.dx] is across the bowl, not forward: the caller turns it to
  /// the way the fish faces.
  static FishShift at(FishSpot s, double t, {double turns = 0}) {
    if (t <= 0 || t >= total) return (dx: 0, lift: 0, spin: 0, scale: 1);
    final dip = math.min(7.0, s.room);
    // How high above the surface it must go, and the speed to go that high in
    // the time it flies: up and down are the same length of time.
    final height = math.max(s.top - s.depth, 36.0);
    final speed = 4 * height / flight;
    final gravity = 2 * speed / flight;
    // It goes up through the middle of the bowl's mouth and comes down on the
    // way it faces, nowhere near the glass.
    // A narrow one it takes straight up and straight down.
    final narrow = s.mouth < 23;
    final xe = narrow ? -s.x - 2 * s.way : -0.6 * s.x;
    var drift = narrow ? 0.0 : 8.0 * s.way;
    final land = s.x + xe + drift;
    if (land.abs() > 17) drift = land.clamp(-17.0, 17.0) - (s.x + xe);
    // Water slows the dive: it sinks a little below where it started.
    final extra = math.min(12.0, math.max(s.room, 3.0));
    final drag = speed * 0.975 / (s.depth + extra);
    double sunk(double tau) =>
        -s.depth + speed / drag * (1 - math.exp(-drag * tau));
    final deepest = sunk(plunge);
    final across = xe + drift + 3 * s.way;

    if (t < crouch) {
      final u = _smooth(t / crouch);
      return (dx: 0, lift: dip * u, spin: -0.2 * u, scale: 1 - 0.07 * u);
    }
    if (t < up) {
      final v = (t - crouch) / burst;
      // Faster and faster, and at the surface as fast as the flight begins.
      final k = (speed * burst / (dip + s.depth)).clamp(1.2, 6.0);
      return (
        dx: xe * math.pow(v, 1.5),
        lift: dip - (dip + s.depth) * math.pow(v, k),
        spin: -0.2 + 1.55 * _smooth(v),
        scale: 0.93 + 0.15 * v,
      );
    }
    if (t < down) {
      final tau = t - up;
      final q = tau / flight;
      return (
        dx: xe + drift * q,
        lift: -s.depth - (speed * tau - 0.5 * gravity * tau * tau),
        // Nose up on the way up, level at the top, nose down on the way in.
        spin: 1.35 * math.cos(math.pi * q) + 2 * math.pi * turns * _smooth(q),
        scale: 1.02 + 0.06 * math.cos(math.pi * q).abs(),
      );
    }
    if (t < under) {
      final tau = t - down;
      final u = _smooth(tau / plunge);
      return (
        dx: xe + drift + 3 * s.way * u,
        lift: sunk(tau),
        spin: -1.35 + 0.25 * u,
        scale: 1.08 - 0.08 * u,
      );
    }
    // Rights itself, then drifts up and back to where it was.
    final u = (t - under) / (total - under);
    final spin = u < 0.45
        ? -1.1 + 1.22 * _smooth(u / 0.45)
        : 0.12 * (1 - _smooth((u - 0.45) / 0.55));
    return (
      dx: across * (1 - _smooth(u)),
      lift: deepest * (1 - _smooth((u - 0.3) / 0.7)),
      spin: spin,
      scale: 1,
    );
  }
}

/// One hop out of the water: [gap] seconds of getting ready (the first one
/// crouches), [flight] seconds in the air, [height] above the surface; [tilt]
/// holds the nose at an angle all through, else it follows the arc.
typedef FishHop = ({double gap, double flight, double height, double? tilt});

/// A string of hops with the way the fish drifts [travel] along them.
typedef FishHopRun = ({List<FishHop> hops, double travel});

/// Moves that are several low jumps, not one great leap. Built as a leap is:
/// real arcs, and a splash at every crossing of the surface.
abstract final class FishHops {
  static const _burst = 0.14;

  static const _dolphin = (
    hops: <FishHop>[
      (gap: 0.95, flight: 0.7, height: 26, tilt: null),
      (gap: 0.6, flight: 0.8, height: 34, tilt: null),
    ],
    travel: 12.0,
  );
  static const _skip = (
    hops: <FishHop>[
      (gap: 0.8, flight: 0.55, height: 20, tilt: null),
      (gap: 0.2, flight: 0.45, height: 14, tilt: null),
      (gap: 0.2, flight: 0.36, height: 9, tilt: null),
      (gap: 0.2, flight: 0.3, height: 5, tilt: null),
    ],
    travel: 14.0,
  );
  static const _tail = (
    hops: <FishHop>[
      (gap: 0.8, flight: 0.38, height: 10, tilt: 1.25),
      (gap: 0.26, flight: 0.38, height: 10, tilt: 1.25),
      (gap: 0.26, flight: 0.38, height: 10, tilt: 1.25),
      (gap: 0.26, flight: 0.38, height: 10, tilt: 1.25),
    ],
    travel: 7.0,
  );

  /// The hops of a move (none if it is not one).
  static FishHopRun? of(FishMove move) => switch (move) {
    FishMove.dolphin => _dolphin,
    FishMove.skip => _skip,
    FishMove.tailwalk => _tail,
    _ => null,
  };

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0).toDouble();
    return c * c * (3 - 2 * c);
  }

  /// When each hop leaves the surface and when it comes back, in seconds.
  static List<({double up, double down})> times(List<FishHop> hops) {
    final out = <({double up, double down})>[];
    var at = 0.0;
    for (final h in hops) {
      out.add((up: at + h.gap, down: at + h.gap + h.flight));
      at += h.gap + h.flight;
    }
    return out;
  }

  static double _spinOf(FishHop h) {
    if (h.tilt != null) return h.tilt!;
    final speed = 4 * h.height / h.flight;
    return math.atan2(speed, 90).clamp(0.5, 1.25).toDouble();
  }

  /// How the fish is moved [t] seconds into a run of [total] seconds (world
  /// across, like [FishLeap.at]).
  static FishShift at(FishSpot s, double t, FishHopRun run, double total) {
    if (t <= 0 || t >= total) return (dx: 0, lift: 0, spin: 0, scale: 1);
    final hops = run.hops;
    final dip = math.min(7.0, s.room);
    final extra = math.min(12.0, math.max(s.room, 3.0));
    final span = times(hops);
    final lastDown = span.last.down;
    final room = s.way > 0 ? 16 - s.x : 16 + s.x;
    final drift = s.way * math.min(run.travel, math.max(room, 3.0));
    final first = hops.first.gap - _burst;
    double across(double u) => drift * u;

    var begin = 0.0;
    var from = 0.0;
    for (var i = 0; i < hops.length; i++) {
      final h = hops[i];
      final up = span[i].up, down = span[i].down;
      final speed = 4 * h.height / h.flight;
      final gravity = 2 * speed / h.flight;
      final a = _spinOf(h);
      final end = h.tilt != null ? a : -a;
      final moving = across(_smooth((t - first) / (lastDown - first)));
      if (t < up) {
        final tau = t - begin;
        if (i == 0) {
          if (tau < first) {
            final u = _smooth(tau / first);
            return (dx: 0, lift: dip * u, spin: -0.2 * u, scale: 1 - 0.07 * u);
          }
          final v = (tau - first) / _burst;
          final k = (speed * _burst / (dip + s.depth)).clamp(1.2, 6.0);
          return (
            dx: moving,
            lift: dip - (dip + s.depth) * math.pow(v, k),
            spin: -0.2 + (a + 0.2) * _smooth(v),
            scale: 0.93 + 0.1 * v,
          );
        }
        final x = tau / h.gap;
        final dd = math.min(s.room + 3, 2 + 9 * math.min(h.gap, 0.6));
        return (
          dx: moving,
          lift: -s.depth + dd * math.sin(math.pi * x),
          spin: from + (a - from) * _smooth(x),
          scale: 1,
        );
      }
      if (t < down) {
        final tau = t - up;
        final q = tau / h.flight;
        return (
          dx: moving,
          lift: -s.depth - (speed * tau - 0.5 * gravity * tau * tau),
          spin: h.tilt ?? a * math.cos(math.pi * q),
          scale: 1 + 0.05 * math.sin(math.pi * q),
        );
      }
      begin = down;
      from = end;
    }

    // Down for good: sinks a little, rights itself, drifts back to the start.
    final h = hops.last;
    final speed = 4 * h.height / h.flight;
    final rest = total - lastDown;
    final tau = t - lastDown;
    final drag = speed * 0.975 / (s.depth + extra);
    double sunk(double x) =>
        -s.depth + speed / drag * (1 - math.exp(-drag * x));
    final plunge = math.min(0.3, rest * 0.5);
    final deepest = sunk(plunge);
    final u = _smooth(tau / rest);
    return (
      dx: drift * (1 - u),
      lift: tau < plunge
          ? sunk(tau)
          : deepest * (1 - _smooth((tau - plunge) / (rest - plunge))),
      spin: (h.tilt != null ? h.tilt! : -_spinOf(h)) * (1 - u),
      scale: 1,
    );
  }
}

/// The runs themselves: how long each lasts and how the fish is posed at any
/// point of it.
class FishClips {
  FishClips._();

  /// One beat of the tail is this much of the swim's steady count (see the
  /// route in plant_paint.dart).
  static const beatSpan = 2 * math.pi / 6;

  /// A turn runs from this many seconds before the route reverses to this
  /// many after: the head starts first and the tail finishes last.
  static const turnFrom = -0.8, turnTo = 0.84;

  /// How long the runs that are not tied to the tail last.
  static const turnFor = turnTo - turnFrom;
  static const dartFor = 1.1, cheerFor = 3.8, circleFor = 3.2;

  static const _tau = 2 * math.pi;

  /// Pictures in a run.
  static int frames(FishReel reel) => switch (reel) {
    FishReel.cruise || FishReel.blink => 52,
    FishReel.turn => 82,
    FishReel.dart => 56,
    FishReel.wiggle => 72,
    FishReel.look => 84,
    FishReel.cheer => 160,
    FishReel.twirl => 90,
    FishReel.leap => 130,
    FishReel.greet || FishReel.greetBack => 148,
    FishReel.eat || FishReel.eatBack => 200,
    FishReel.watch || FishReel.watchBack => 104,
    FishReel.circle => 144,
  };

  /// A looping run goes round and its last picture is followed by its first
  /// again; the others end on a picture of their own that is the home pose.
  static bool loops(FishReel reel) =>
      reel == FishReel.cruise || reel == FishReel.blink;

  /// Runs it does only now and then are baked when one is on its way, and
  /// forgotten again a while after.
  static bool onDemand(FishReel reel) => switch (reel) {
    FishReel.wiggle ||
    FishReel.look ||
    FishReel.cheer ||
    FishReel.twirl ||
    FishReel.leap ||
    FishReel.circle ||
    FishReel.greet ||
    FishReel.greetBack ||
    FishReel.eat ||
    FishReel.eatBack ||
    FishReel.watch ||
    FishReel.watchBack => true,
    _ => false,
  };

  /// Seconds a run takes, for the ones that are not tied to the tail.
  static double length(FishReel reel) => switch (reel) {
    FishReel.turn => turnFor,
    FishReel.dart => dartFor,
    FishReel.wiggle => 1.6,
    FishReel.look => 2.4,
    FishReel.cheer => cheerFor,
    FishReel.twirl => 1.8,
    FishReel.leap => FishLeap.total,
    FishReel.circle => circleFor,
    _ => FishTrip.of(_visitOf(reel))?.total ?? 0,
  };

  /// How far ahead of the middle each part turns; see the swim.
  static const _leads = [0.25, 0.08, -0.1, -0.29];

  /// A part's facing [x] seconds after the route reverses, turning from
  /// right to left.
  ///
  /// It eases into the turn and out of it.
  static double _turnFace(double x) {
    final u = _smooth((x + 0.55) / 1.1);
    return u <= 0 ? 1 : (u >= 1 ? -1 : math.cos(math.pi * u));
  }

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0).toDouble();
    return c * c * (3 - 2 * c);
  }

  /// 0 to 1 and back to 0 over [p] from 0 to 1.
  static double _bell(double p) {
    final s = math.sin(math.pi * p);
    return s * s;
  }

  /// A bump of 0 to 1 and back, [width] wide, starting at [from].
  static double _bump(double p, double from, double width) {
    final x = (p - from) / width;
    return x > 0 && x < 1 ? math.sin(math.pi * x) : 0;
  }

  /// How far through its strokes the tail is at [p] of a run that beats
  /// [beats] times, hardest [push] (0 to 1) in the middle: it starts and ends
  /// at the pace of cruising and is a whole number of beats round.
  static double _stroke(double p, int beats, double push) =>
      _tau * beats * (p - push * math.sin(_tau * p) / _tau);

  /// 0 to 1 over a run of [seconds]: eyes that close up in [up] seconds at
  /// the start and open again over the last [down].
  static double _joy(double p, double seconds, double up, double down) {
    final e = p * seconds;
    return _smooth(math.min(e / up, (seconds - e) / down));
  }

  /// A bump of 0 to 1 and back, [half] either side of [at] (seconds).
  static double _win(double t, double at, double half) =>
      _bump(t, at - half, 2 * half);

  /// The tail's stroke through a run of [seconds] whose pace at each moment is
  /// [rate] (beats a second): scaled so it ends on a whole number of beats.
  static List<double> _track(double seconds, double Function(double) rate) {
    const n = 600;
    final sum = List<double>.filled(n + 1, 0);
    for (var i = 1; i <= n; i++) {
      sum[i] = sum[i - 1] + rate((i - 0.5) * seconds / n) * seconds / n;
    }
    final whole = math.max(1.0, sum[n].roundToDouble());
    return [for (final v in sum) _tau * (v / sum[n]) * whole];
  }

  static double _along(List<double> track, double p) {
    final x = p.clamp(0.0, 1.0) * (track.length - 1);
    final i = x.floor().clamp(0, track.length - 2);
    return track[i] + (track[i + 1] - track[i]) * (x - i);
  }

  /// The leap's tail: easy while it crouches, furious as it launches, easy in
  /// the air with a flick at the top, furious again as it plunges.
  static final _leapTail = _track(
    FishLeap.total,
    (t) =>
        0.8 +
        10 * _win(t, 0.54, 0.17) +
        4 * _win(t, FishLeap.apex, 0.25) +
        7 * _win(t, 1.86, 0.24) +
        2 * _win(t, 2.4, 0.4),
  );

  /// Snaps a value that is a whole number to within rounding to that number,
  /// so a run's last picture is the home pose exactly.
  static double _snap(double v) =>
      (v - v.roundToDouble()).abs() < 1e-9 ? v.roundToDouble() : v;

  /// How far round it is (radians) at [p] of the circling run: three laps,
  /// quickest in the middle.
  static double _orbit(double p) => _stroke(p, 3, 0.45);

  /// 0 to 1 and back, with a quick ease in and out of the ends.
  static double _env(double p) => _smooth(math.min(p / 0.12, (1 - p) / 0.12));

  /// Room to climb in the bowl, and to dive, for the spot [s].
  static double _climb(FishSpot s, double most) =>
      math.min(most, math.max(s.depth - 7, 2.0));
  static double _dive(FishSpot s, double most) => math.min(most, s.room);

  /// How far forward to be moved so a swing of [amp] either side of the
  /// middle stays inside the bowl.
  static double _centre(FishSpot s, double amp) =>
      (s.x.clamp(-(16.0 - amp), 16.0 - amp).toDouble() - s.x) * s.way;

  /// The move that a visit's reel goes with.
  static FishMove _visitOf(FishReel reel) => switch (reel) {
    FishReel.greet => FishMove.greet,
    FishReel.greetBack => FishMove.greetBack,
    FishReel.eat => FishMove.eat,
    FishReel.eatBack => FishMove.eatBack,
    FishReel.watch => FishMove.watch,
    FishReel.watchBack => FishMove.watchBack,
    _ => FishMove.none,
  };

  /// A visit's tail: quick on its way there and back, idling in between.
  static final _tripTails = <FishMove, List<double>>{};
  static List<double> _tripTail(FishMove move) => _tripTails[move] ??= () {
    final trip = FishTrip.of(move)!;
    return _track(
      trip.total,
      (t) => 1 + 2.6 * math.max(trip.heading(t), -0.7 * trip.heading(t)),
    );
  }();

  static FishPose _visiting(FishReel reel, double p) {
    final move = _visitOf(reel);
    final trip = FishTrip.of(move)!;
    final t = p * trip.total;
    final eating = move == FishMove.eat || move == FishMove.eatBack;
    final greeting = move == FishMove.greet || move == FishMove.greetBack;
    final stay =
        _smooth((t - trip.there + 0.3) / 0.3) *
        (1 - _smooth((t - trip.leave) / 0.35));
    return FishPose(
      cycle: _along(_tripTail(move), p),
      effort: 0.5 + 0.7 * trip.heading(t).abs(),
      faces: [for (final lead in _leads) _snap(trip.face(t + 0.6 * lead))],
      // Delighted with its company, and with its dinner.
      joy: greeting
          ? _smooth((t - trip.there - 0.25) / 0.2) *
                (1 - _smooth((t - trip.leave) / 0.3))
          : eating
          ? _smooth((t - FishTrip.bites.last - 0.12) / 0.2) *
                (1 - _smooth((t - trip.leave - 0.3) / 0.35))
          : 0,
      blink: greeting ? _bump(t, trip.there - 0.1, 0.18) : 0,
      gaze: eating
          ? -0.5 * stay
          : greeting
          ? 0
          // Follows it down.
          : stay * (-0.9 + 1.8 * _smooth((t - trip.there) / 0.9)),
      wide: eating || greeting ? 0 : 0.6 * stay,
      munch: eating
          ? FishTrip.bites.fold(0, (m, at) => math.max(m, _win(t, at, 0.15)))
          : 0,
    );
  }

  /// Which reel goes with a move.
  static FishReel reelFor(FishMove move) => switch (move) {
    FishMove.none => FishReel.cruise,
    FishMove.loop ||
    FishMove.dance ||
    FishMove.ripple ||
    FishMove.shimmy ||
    FishMove.dolphin ||
    FishMove.skip ||
    FishMove.tailwalk => FishReel.cheer,
    FishMove.leap ||
    FishMove.flip ||
    FishMove.frontflip ||
    FishMove.tumble => FishReel.leap,
    FishMove.hop ||
    FishMove.spinjump ||
    FishMove.bounce ||
    FishMove.drill => FishReel.twirl,
    FishMove.laps ||
    FishMove.eight ||
    FishMove.corkscrew ||
    FishMove.spiral => FishReel.circle,
    FishMove.peek ||
    FishMove.hello ||
    FishMove.bow ||
    FishMove.nod => FishReel.look,
    FishMove.rocket || FishMove.backpedal || FishMove.rock => FishReel.wiggle,
    FishMove.greet => FishReel.greet,
    FishMove.greetBack => FishReel.greetBack,
    FishMove.eat => FishReel.eat,
    FishMove.eatBack => FishReel.eatBack,
    FishMove.watch => FishReel.watch,
    FishMove.watchBack => FishReel.watchBack,
  };

  /// How the fish is posed at [p] (0 to 1) of [reel].
  static FishPose pose(FishReel reel, double p) {
    switch (reel) {
      case FishReel.cruise:
        return FishPose(cycle: _tau * p);
      case FishReel.blink:
        return FishPose(cycle: _tau * p, blink: _bump(p, 0.4, 0.16));
      case FishReel.turn:
        final tau = turnFrom + turnFor * p;
        return FishPose(
          // Two strokes push it round, the second one harder.
          cycle: _stroke(p, 2, 0.3),
          effort: 0.5 + 0.3 * _bell(p),
          faces: [for (final lead in _leads) _turnFace(tau + lead)],
        );
      case FishReel.dart:
        return FishPose(cycle: _stroke(p, 2, 0.6), effort: 0.5 + _bell(p));
      case FishReel.wiggle:
        return FishPose(
          cycle: _stroke(p, 3, 0.65),
          effort: 0.5 + 0.9 * _bell(p),
        );
      case FishReel.look:
        return FishPose(
          cycle: _stroke(p, 2, 0.2),
          // Up, then down, then back to looking ahead.
          gaze: -math.sin(_tau * p),
          blink: _bump(p, 0.74, 0.12),
        );
      case FishReel.cheer:
        return FishPose(
          cycle: _stroke(p, 4, 0.45),
          effort: 0.5 + 0.9 * _bell(p),
          // The eyes close up quickly and open again slowly.
          joy: _joy(p, cheerFor, 0.25, 0.6),
        );
      case FishReel.twirl:
        return FishPose(
          cycle: _stroke(p, 3, 0.5),
          effort: 0.5 + 0.6 * _bell(p),
          joy: _joy(p, 1.8, 0.2, 0.4),
          // Two pirouettes, each part a little ahead of the next.
          faces: [
            for (final lead in _leads)
              _snap(
                math.cos(_tau * 2 * (p + lead * math.sin(math.pi * p) / 1.8)),
              ),
          ],
        );
      case FishReel.leap:
        final t = p * FishLeap.total;
        return FishPose(
          cycle: _along(_leapTail, p),
          effort: math.min(
            1.5,
            0.5 +
                0.9 * _win(t, 0.54, 0.22) +
                0.35 * _win(t, FishLeap.apex, 0.3) +
                0.7 * _win(t, 1.86, 0.26),
          ),
          // Eyes shut in glee from the launch to the settling.
          joy: _smooth(math.min((t - 0.3) / 0.3, (2.9 - t) / 0.6)),
        );
      case FishReel.circle:
        return FishPose(
          cycle: _stroke(p, 7, 0.45),
          effort: 0.5 + 0.9 * _bell(p),
          joy: 0.5 * _joy(p, circleFor, 0.3, 0.6),
          // Round and round: it faces each way in turn, each part a little
          // ahead of the next.
          faces: [
            for (final lead in _leads)
              _snap(
                math.cos(_orbit(p + lead * math.sin(math.pi * p) / circleFor)),
              ),
          ],
        );
      case FishReel.greet ||
          FishReel.greetBack ||
          FishReel.eat ||
          FishReel.eatBack ||
          FishReel.watch ||
          FishReel.watchBack:
        return _visiting(reel, p);
    }
  }

  static const _still = (dx: 0.0, lift: 0.0, spin: 0.0, scale: 1.0);

  static const _anywhere = (
    x: 0.0,
    depth: 20.0,
    room: 10.0,
    top: 110.0,
    way: 1.0,
    ahead: 0.0,
    below: 0.0,
    mouth: 24.0,
  );

  /// How the fish is moved at [p] (0 to 1) of a [move]. A leap needs to know
  /// where the fish is ([spot]).
  static FishShift move(FishMove move, double p, {FishSpot spot = _anywhere}) {
    switch (move) {
      case FishMove.none:
        return _still;
      case FishMove.loop:
        final q = ((p - 0.16) / 0.5).clamp(0.0, 1.0).toDouble();
        return (
          dx: 0,
          lift: -5.5 * math.sin(math.pi * q),
          spin: _tau * _smooth(q),
          scale: 1,
        );
      case FishMove.leap:
        final shift = FishLeap.at(spot, p * FishLeap.total);
        return (
          dx: shift.dx * spot.way,
          lift: shift.lift,
          spin: shift.spin,
          scale: shift.scale,
        );
      case FishMove.dance:
        final q = ((p - 0.12) / 0.76).clamp(0.0, 1.0).toDouble();
        final env = math.sin(math.pi * q);
        return (
          dx: 3.5 * math.sin(_tau * 1.5 * q) * env,
          lift: -2.2 * math.sin(3 * math.pi * q).abs() * env,
          spin: 0.28 * math.sin(_tau * 1.5 * q) * env,
          scale: 1,
        );
      case FishMove.hop:
        return (dx: 0, lift: -3.5 * math.sin(math.pi * p), spin: 0, scale: 1);
      case FishMove.rock:
        return (
          dx: 0,
          lift: 0,
          spin: 0.12 * math.sin(_tau * 6 * p) * math.sin(math.pi * p),
          scale: 1,
        );
      case FishMove.nod:
        return (dx: 0, lift: 0, spin: 0.24 * math.sin(_tau * p), scale: 1);
      case FishMove.flip || FishMove.frontflip || FishMove.tumble:
        final turns = switch (move) {
          FishMove.frontflip => -1.0,
          FishMove.tumble => 2.0,
          _ => 1.0,
        };
        final shift = FishLeap.at(spot, p * FishLeap.total, turns: turns);
        return (
          dx: shift.dx * spot.way,
          lift: shift.lift,
          spin: shift.spin,
          scale: shift.scale,
        );
      case FishMove.dolphin || FishMove.skip || FishMove.tailwalk:
        final shift = FishHops.at(
          spot,
          p * cheerFor,
          FishHops.of(move)!,
          cheerFor,
        );
        return (
          dx: shift.dx * spot.way,
          lift: shift.lift,
          spin: shift.spin,
          scale: shift.scale,
        );
      case FishMove.laps:
        final th = _orbit(p);
        final near = 0.5 - 0.5 * math.cos(th);
        return (
          dx: _centre(spot, 9) * _env(p) + 9 * math.sin(th),
          lift: _dive(spot, 2) * near,
          spin: 0,
          scale: 1 + 0.1 * near,
        );
      case FishMove.eight:
        final th = _orbit(p);
        final a = _climb(spot, 5);
        return (
          dx: _centre(spot, 9) * _env(p) + 9 * math.sin(th),
          lift: -a * math.sin(2 * th),
          spin:
              0.5 *
              math.atan(
                2 * a * math.cos(2 * th) / (9 * (math.cos(th).abs() + 0.35)),
              ) *
              _env(p),
          scale: 1,
        );
      case FishMove.corkscrew:
        final th = _orbit(p);
        return (
          dx: _centre(spot, 8) * _env(p) + 8 * math.sin(th),
          lift: -_climb(spot, 13) * _bell(p),
          spin: 0.35 * math.sin(_tau * p),
          scale: 1 + 0.04 * (0.5 - 0.5 * math.cos(th)),
        );
      case FishMove.spiral:
        final th = _orbit(p);
        return (
          dx: _centre(spot, 8) * _env(p) + 8 * math.sin(th),
          lift: _dive(spot, 10) * _bell(p),
          spin: -0.35 * math.sin(_tau * p),
          scale: 1 + 0.04 * (0.5 - 0.5 * math.cos(th)),
        );
      case FishMove.ripple:
        final e = _env(p);
        return (
          dx: 0,
          lift: -_climb(spot, 6) * math.sin(_tau * 3 * p) * e,
          spin: 0.5 * math.cos(_tau * 3 * p) * e,
          scale: 1,
        );
      case FishMove.shimmy:
        final e = _env(p);
        return (
          dx: 2.5 * math.sin(_tau * 5 * p) * e,
          lift: 0,
          spin: 0.34 * math.cos(_tau * 5 * p) * e,
          scale: 1,
        );
      case FishMove.spinjump:
        return (
          dx: 0,
          lift: -_climb(spot, 16) * 4 * p * (1 - p),
          spin: 0,
          scale: 1 + 0.06 * math.sin(math.pi * p),
        );
      case FishMove.bounce:
        return (
          dx: 0,
          lift:
              -_climb(spot, 11) *
              math.sin(_tau * 1.5 * p).abs() *
              (1 - 0.5 * p),
          spin: 0,
          scale: 1,
        );
      case FishMove.drill:
        final b = math.sin(math.pi * p);
        return (dx: 0, lift: _dive(spot, 10) * b, spin: -0.85 * b, scale: 1);
      case FishMove.peek:
        final e = _smooth(math.min(p / 0.25, (1 - p) / 0.25));
        return (
          dx: 0,
          lift: -_climb(spot, 12) * e - 1.2 * math.sin(_tau * 2 * p) * e,
          spin: 1.25 * e,
          scale: 1,
        );
      case FishMove.hello:
        final e = _smooth(math.min(p / 0.3, (1 - p) / 0.3));
        return (
          dx: 0,
          lift: _dive(spot, 2) * e,
          spin: 0.1 * math.sin(_tau * 2 * p) * e,
          scale: 1 + 0.38 * e,
        );
      case FishMove.bow:
        final e = _smooth(math.min(p / 0.3, (1 - p) / 0.3));
        return (dx: 0, lift: _dive(spot, 2) * e, spin: -0.8 * e, scale: 1);
      case FishMove.rocket:
        final up = _climb(spot, 22);
        final rise = p < 0.3;
        final x = p / 0.3;
        return (
          dx: 0,
          lift: rise
              ? -up * (1 - (1 - x) * (1 - x))
              : -up * (1 - _smooth((p - 0.3) / 0.7)),
          spin: 1.3 * (rise ? _smooth(p / 0.1) : 1 - _smooth((p - 0.3) / 0.7)),
          scale: 1,
        );
      case FishMove.backpedal:
        final back = math.min(10.0, spot.way > 0 ? spot.x + 16 : 16 - spot.x);
        return (
          dx: -math.max(back, 2.0) * _bell(p),
          lift: 0,
          spin: 0.12 * math.sin(_tau * 6 * p) * math.sin(math.pi * p),
          scale: 1,
        );
      case FishMove.greet ||
          FishMove.greetBack ||
          FishMove.eat ||
          FishMove.eatBack ||
          FishMove.watch ||
          FishMove.watchBack:
        final trip = FishTrip.of(move)!;
        final t = p * trip.total;
        final e = trip.way(t);
        final greeting = move == FishMove.greet || move == FishMove.greetBack;
        final eating = move == FishMove.eat || move == FishMove.eatBack;
        // Its nose points along its way, and up at its food.
        final slope = math.atan2(-spot.below, spot.ahead.abs() + 10);
        var nose = 0.75 * slope * trip.heading(t);
        var nudge = 0.0;
        if (eating) {
          nose += 0.3 * e * (1 - trip.heading(t).abs());
          for (final at in FishTrip.bites) {
            nudge += _win(t, at - 0.02, 0.16);
          }
        }
        final facing = trip.face(t);
        return (
          dx: spot.ahead * e + 1.3 * nudge * facing,
          lift:
              spot.below * e -
              (greeting
                  ? 0.9 * e * math.sin(_tau * 0.8 * (t - trip.there))
                  : 0),
          spin: nose * facing,
          scale: 1 + (greeting ? 0.18 * e : 0),
        );
    }
  }

  /// When a move crosses the surface of the water, in seconds into it: going
  /// up ([down] false) and coming back in, with how hard it hits (0 to 1).
  static List<({double at, bool down, double power})> crossings(FishMove move) {
    if (move == FishMove.leap ||
        move == FishMove.flip ||
        move == FishMove.frontflip ||
        move == FishMove.tumble) {
      return [
        (at: FishLeap.up - 0.04, down: false, power: 1.0),
        (at: FishLeap.down - 0.045, down: true, power: 1.0),
      ];
    }
    final run = FishHops.of(move);
    if (run == null) return const [];
    final times = FishHops.times(run.hops);
    return [
      for (var i = 0; i < times.length; i++) ...[
        (
          at: times[i].up - 0.03,
          down: false,
          power: (run.hops[i].height / 34).clamp(0.3, 1.0).toDouble(),
        ),
        (
          at: times[i].down - 0.03,
          down: true,
          power: (run.hops[i].height / 34).clamp(0.3, 1.0).toDouble(),
        ),
      ],
    ];
  }

  /// What the phone does through a run that [move] goes with: a buzz at each
  /// moment the fish does something you could feel. In seconds, in order.
  static List<FishCue> cues(FishMove move, {bool gold = false}) {
    switch (move) {
      case FishMove.leap:
        return [
          (at: 0.3, feel: FishFeel.tick),
          (at: FishLeap.crouch, feel: FishFeel.firm),
          (at: FishLeap.up - 0.03, feel: FishFeel.soft),
          (at: FishLeap.apex, feel: FishFeel.tick),
          (at: FishLeap.down - 0.04, feel: FishFeel.thud),
          (at: 2.05, feel: FishFeel.soft),
          // Coins falling back into the water.
          if (gold)
            for (final at in [1.9, 2.0, 2.12, 2.26])
              (at: at, feel: FishFeel.tick),
        ]..sort((a, b) => a.at.compareTo(b.at));
      case FishMove.loop:
        return const [
          (at: 0.61, feel: FishFeel.firm),
          (at: 1.235, feel: FishFeel.tick),
          (at: 1.558, feel: FishFeel.tick),
          (at: 1.88, feel: FishFeel.tick),
          (at: 2.5, feel: FishFeel.soft),
        ];
      case FishMove.dance:
        return const [
          (at: 0.5, feel: FishFeel.tick),
          (at: 1.42, feel: FishFeel.soft),
          (at: 2.38, feel: FishFeel.soft),
          (at: 3.3, feel: FishFeel.tick),
        ];
      case FishMove.hop:
        return const [
          (at: 0.05, feel: FishFeel.soft),
          (at: 0.225, feel: FishFeel.tick),
          (at: 0.675, feel: FishFeel.tick),
          (at: 1.125, feel: FishFeel.tick),
          (at: 1.575, feel: FishFeel.tick),
          (at: 1.7, feel: FishFeel.soft),
        ];
      case FishMove.flip || FishMove.frontflip || FishMove.tumble:
        return [
          ...cues(FishMove.leap, gold: gold),
          (at: FishLeap.apex - 0.3, feel: FishFeel.tick),
          (at: FishLeap.apex + 0.3, feel: FishFeel.tick),
        ]..sort((a, b) => a.at.compareTo(b.at));
      case FishMove.dolphin || FishMove.skip || FishMove.tailwalk:
        final run = FishHops.of(move)!;
        final times = FishHops.times(run.hops);
        return [
          (at: 0.4, feel: FishFeel.tick),
          for (var i = 0; i < times.length; i++) ...[
            (at: times[i].up - 0.03, feel: FishFeel.tick),
            (
              at: times[i].down - 0.03,
              feel: run.hops[i].height >= 24
                  ? FishFeel.firm
                  : (run.hops[i].height >= 12 ? FishFeel.soft : FishFeel.tick),
            ),
            if (gold) (at: times[i].down + 0.1, feel: FishFeel.tick),
          ],
        ];
      case FishMove.laps || FishMove.eight:
        return const [
          (at: 0.05, feel: FishFeel.soft),
          (at: 1.05, feel: FishFeel.tick),
          (at: 1.6, feel: FishFeel.tick),
          (at: 2.15, feel: FishFeel.tick),
          (at: 3.05, feel: FishFeel.soft),
        ];
      case FishMove.corkscrew || FishMove.spiral:
        return const [
          (at: 0.1, feel: FishFeel.soft),
          (at: 1.6, feel: FishFeel.firm),
          (at: 3.05, feel: FishFeel.soft),
        ];
      case FishMove.ripple:
        return const [
          (at: 0.6, feel: FishFeel.tick),
          (at: 1.5, feel: FishFeel.tick),
          (at: 2.4, feel: FishFeel.tick),
          (at: 3.4, feel: FishFeel.soft),
        ];
      case FishMove.shimmy:
        return const [
          (at: 0.5, feel: FishFeel.tick),
          (at: 1.2, feel: FishFeel.tick),
          (at: 1.9, feel: FishFeel.tick),
          (at: 2.6, feel: FishFeel.tick),
          (at: 3.3, feel: FishFeel.soft),
        ];
      case FishMove.spinjump:
        return const [
          (at: 0.05, feel: FishFeel.soft),
          (at: 0.9, feel: FishFeel.tick),
          (at: 1.75, feel: FishFeel.soft),
        ];
      case FishMove.bounce:
        return const [
          (at: 0.6, feel: FishFeel.soft),
          (at: 1.2, feel: FishFeel.tick),
          (at: 1.75, feel: FishFeel.tick),
        ];
      case FishMove.drill:
        return const [
          (at: 0.1, feel: FishFeel.tick),
          (at: 0.9, feel: FishFeel.firm),
          (at: 1.7, feel: FishFeel.soft),
        ];
      case FishMove.peek:
        return const [
          (at: 0.5, feel: FishFeel.soft),
          (at: 1.2, feel: FishFeel.tick),
          (at: 2.2, feel: FishFeel.soft),
        ];
      case FishMove.hello:
        return const [
          (at: 0.6, feel: FishFeel.soft),
          (at: 1.5, feel: FishFeel.tick),
        ];
      case FishMove.bow:
        return const [(at: 0.9, feel: FishFeel.soft)];
      case FishMove.rocket:
        return const [
          (at: 0.05, feel: FishFeel.firm),
          (at: 0.5, feel: FishFeel.tick),
          (at: 1.4, feel: FishFeel.soft),
        ];
      case FishMove.backpedal:
        return const [
          (at: 0.4, feel: FishFeel.tick),
          (at: 0.8, feel: FishFeel.tick),
          (at: 1.5, feel: FishFeel.soft),
        ];
      case FishMove.greet || FishMove.greetBack:
        return [(at: FishTrip.of(move)!.there, feel: FishFeel.soft)];
      case FishMove.eat || FishMove.eatBack:
        return [for (final at in FishTrip.bites) (at: at, feel: FishFeel.tick)];
      case FishMove.watch || FishMove.watchBack:
        return const [];
      case FishMove.none || FishMove.rock || FishMove.nod:
        return const [];
    }
  }
}
