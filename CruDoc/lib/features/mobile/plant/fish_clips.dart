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

  /// Leaps out of the water and dives back in.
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

/// How the whole fish is moved on the canvas at a moment of a [FishMove]:
/// [dx] forward of where it swims and [lift] (negative is up) in the bowl,
/// [spin] (radians, nose up over backwards) and [scale].
typedef FishShift = ({double dx, double lift, double spin, double scale});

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
      case FishReel.startle:
        return FishPose(
          cycle: _stroke(p, 2, 0.6),
          effort: 0.5 + _bell(p),
          wide: _smooth(math.min(p / 0.12, (0.75 - p) / 0.25)),
        );
    }
  }

  static const _still = (dx: 0.0, lift: 0.0, spin: 0.0, scale: 1.0);

  /// How the fish is moved at [p] (0 to 1) of a [move]. [reach] is how far
  /// below the surface the fish swims, for a leap to reach it.
  static FishShift move(FishMove move, double p, {double reach = 28}) {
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
        // Up through the surface nose first, over the top, nose down.
        final q = ((p - 0.12) / 0.62).clamp(0.0, 1.0).toDouble();
        return (
          dx: 4 * math.sin(math.pi * q),
          lift: -reach * math.sin(math.pi * q),
          spin: 0.95 * math.sin(_tau * q),
          scale: 1,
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
}
