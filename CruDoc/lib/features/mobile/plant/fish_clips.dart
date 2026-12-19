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

  /// Eyes wide, tail flicked: something made it jump.
  startle,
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

  /// Shrinks back from a fright.
  flinch,

  /// Rocks to the beat of a shimmy.
  rock,

  /// Tips its nose with its eyes.
  nod,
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
/// (1 right, -1 left).
typedef FishSpot = ({
  double x,
  double depth,
  double room,
  double top,
  double way,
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
  static FishShift at(FishSpot s, double t) {
    if (t <= 0 || t >= total) return (dx: 0, lift: 0, spin: 0, scale: 1);
    final dip = math.min(7.0, s.room);
    // How high above the surface it must go, and the speed to go that high in
    // the time it flies: up and down are the same length of time.
    final height = math.max(s.top - s.depth, 36.0);
    final speed = 4 * height / flight;
    final gravity = 2 * speed / flight;
    // It goes up through the middle of the bowl's mouth and comes down on the
    // way it faces, nowhere near the glass.
    final xe = -0.6 * s.x;
    var drift = 8.0 * s.way;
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
        spin: 1.35 * math.cos(math.pi * q),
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

/// The runs themselves: how long each lasts and how the fish is posed at any
/// point of it.
class FishClips {
  FishClips._();

  /// One beat of the tail is this much of the swim's steady count (see the
  /// route in plant_paint.dart).
  static const beatSpan = 2 * math.pi / 4.2;

  /// A turn runs from this many seconds before the route reverses to this
  /// many after: the head starts first and the tail finishes last.
  static const turnFrom = -0.7, turnTo = 0.74;

  /// How long the runs that are not tied to the tail last.
  static const turnFor = turnTo - turnFrom;
  static const dartFor = 1.1, cheerFor = 3.8;

  static const _tau = 2 * math.pi;

  /// Pictures in a run.
  static int frames(FishReel reel) => switch (reel) {
    FishReel.cruise || FishReel.blink => 36,
    FishReel.turn || FishReel.dart => 44,
    FishReel.wiggle => 48,
    FishReel.look => 72,
    FishReel.cheer => 120,
    FishReel.twirl => 60,
    FishReel.leap => 96,
    FishReel.startle => 30,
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
    FishReel.startle => true,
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
    FishReel.startle => 0.9,
    _ => 0,
  };

  /// How far ahead of the middle each part turns; see the swim.
  static const _leads = [0.2, 0.07, -0.08, -0.24];

  /// A part's facing [x] seconds after the route reverses, turning from
  /// right to left.
  static double _turnFace(double x) =>
      x <= -0.5 ? 1 : (x >= 0.5 ? -1 : -math.sin(math.pi * x));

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
          cycle: _tau * p,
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
      case FishReel.startle:
        return FishPose(
          cycle: _stroke(p, 2, 0.6),
          effort: 0.5 + _bell(p),
          wide: _smooth(math.min(p / 0.12, (0.75 - p) / 0.25)),
        );
    }
  }

  static const _still = (dx: 0.0, lift: 0.0, spin: 0.0, scale: 1.0);

  static const _anywhere = (
    x: 0.0,
    depth: 20.0,
    room: 10.0,
    top: 110.0,
    way: 1.0,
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
      case FishMove.flinch:
        final b = math.sin(math.pi * (p / 0.6).clamp(0.0, 1.0));
        return (dx: -3.5 * b, lift: -b, spin: 0.14 * b, scale: 1 - 0.14 * b);
      case FishMove.rock:
        return (
          dx: 0,
          lift: 0,
          spin: 0.12 * math.sin(_tau * 6 * p) * math.sin(math.pi * p),
          scale: 1,
        );
      case FishMove.nod:
        return (dx: 0, lift: 0, spin: 0.24 * math.sin(_tau * p), scale: 1);
    }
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
      case FishMove.flinch:
        return const [
          (at: 0.02, feel: FishFeel.soft),
          (at: 0.45, feel: FishFeel.tick),
        ];
      case FishMove.none || FishMove.rock || FishMove.nod:
        return const [];
    }
  }
}
