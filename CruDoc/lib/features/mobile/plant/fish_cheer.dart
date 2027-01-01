import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_clips.dart';

/// What happened, for the fish to react to.
enum FishReaction {
  /// Something good: it picks a happy trick of its own.
  glad,

  /// A patient was seen: it spins, hops or circles, pleased with itself.
  proud,

  /// Money came in: it leaps, flips or skips out of the water in a spray of gold.
  rich,

  /// A tap on the bowl: it jumps in fright.
  startle,
}

/// What the fish will do about a [FishReaction]: the run, how the body moves
/// through it, how fast it hurries to it (see [FishDirector]), and the colour
/// of what it throws up.
class FishPlan {
  const FishPlan(this.reel, this.move, {this.hurry = 2.2, this.gold = false});

  final FishReel reel;
  final FishMove move;
  final double hurry;
  final bool gold;
}

/// Something happened, so the fish reacts: it finishes the stroke it is on,
/// then does something that fits (squints with joy and loops the loop,
/// dances, leaps, spins, or jumps in fright), and goes back to its swim
/// exactly where it left off (see [FishDirector]).
///
/// Call [react] (or [cheer]) when a visit is finished, money is collected,
/// the bowl is tapped, or anything else worth a flourish happens.
class FishCheer {
  FishCheer._();

  /// A reaction nobody got to in this long is forgotten.
  static const _stale = Duration(seconds: 8);

  static final _random = math.Random();
  static FishPlan? _plan;
  static DateTime? _asked;

  /// Changes whenever the route changes shape (a hold or a dart), for
  /// anything that remembers the route.
  static int version = 0;

  /// Cheers the fish in a way of its own choosing.
  static void cheer() => react(FishReaction.glad);

  /// Makes the fish react. One that is already waiting is the same reaction,
  /// except that a fright gives way to anything better.
  static void react(FishReaction what) {
    final held = pending;
    if (held != null &&
        !(held.reel == FishReel.startle && what != FishReaction.startle)) {
      return;
    }
    _plan = _planFor(what);
    _asked = DateTime.now();
  }

  /// What it may do for each reaction; it never does one of the last few
  /// again straight away.
  static const _gladTricks = [
    FishMove.loop,
    FishMove.dance,
    FishMove.leap,
    FishMove.flip,
    FishMove.frontflip,
    FishMove.dolphin,
    FishMove.skip,
    FishMove.tailwalk,
    FishMove.laps,
    FishMove.eight,
    FishMove.corkscrew,
    FishMove.spiral,
    FishMove.ripple,
    FishMove.shimmy,
    FishMove.rocket,
    FishMove.backpedal,
    FishMove.peek,
    FishMove.hello,
  ];
  static const _proudTricks = [
    FishMove.hop,
    FishMove.spinjump,
    FishMove.bounce,
    FishMove.drill,
    FishMove.laps,
    FishMove.corkscrew,
    FishMove.bow,
    FishMove.hello,
    FishMove.peek,
  ];
  static const _richTricks = [
    FishMove.leap,
    FishMove.flip,
    FishMove.frontflip,
    FishMove.tumble,
    FishMove.dolphin,
    FishMove.skip,
  ];
  static const _frightTricks = [FishMove.flinch, FishMove.jolt, FishMove.dodge];

  static final _recent = <FishMove>[];

  static FishMove _pick(List<FishMove> pool) {
    final fresh = pool.where((m) => !_recent.contains(m)).toList();
    final from = fresh.isEmpty ? pool : fresh;
    final move = from[_random.nextInt(from.length)];
    _recent.add(move);
    if (_recent.length > 4) _recent.removeAt(0);
    return move;
  }

  static FishPlan _planFor(FishReaction what) {
    final (pool, gold) = switch (what) {
      FishReaction.startle => (_frightTricks, false),
      FishReaction.proud => (_proudTricks, false),
      FishReaction.rich => (_richTricks, true),
      FishReaction.glad => (_gladTricks, false),
    };
    final move = _pick(pool);
    return FishPlan(
      FishClips.reelFor(move),
      move,
      hurry: what == FishReaction.startle ? 3.2 : 2.2,
      gold: gold,
    );
  }

  /// The reaction waiting for the fish to get to it, if any.
  static FishPlan? get pending {
    final at = _asked;
    if (at == null) return null;
    if (DateTime.now().difference(at) > _stale) {
      _asked = null;
      _plan = null;
      return null;
    }
    return _plan;
  }

  /// Whether a reaction is waiting.
  static bool get waiting => pending != null;

  /// Takes the waiting reaction, if there is one.
  static FishPlan? take() {
    final was = pending;
    _asked = null;
    _plan = null;
    return was;
  }

  /// When the last reaction began, in the fish's seconds, and what it was:
  /// what it throws up (bubbles, hearts, a splash, sparkles) follows these.
  static double? start;
  static FishMove move = FishMove.none;
  static bool gold = false;

  /// How long that reaction lasts, in seconds, and which way the fish faced.
  static double span = 0;
  static double way = 1;

  // While it cheers the route holds still: the fish loops where it is, so no
  // turn can come in the middle of it. Each hold is (when it began, how long).
  static final _holds = <(double, double)>[];
  static double _held = 0;

  /// The route coasts to a stop and picks up again over this long.
  static const _coast = 0.5;

  /// How much of a hold of [length] seconds has been waited out [e] seconds
  /// into it. It eases in and out, so the fish never stops dead.
  static double _waited(double e, double length) {
    final r = math.min(_coast, length / 2);
    double ramp(double x) {
      final z = (x / r).clamp(0.0, 1.0);
      return r * (z * z * z - z * z * z * z / 2) + math.max(0, x - r);
    }

    if (e <= 0) return 0;
    if (e >= length) return length - r;
    return e < length - r ? ramp(e) : length - r - ramp(length - e);
  }

  /// The fish's seconds with the holds taken out: the route is a function of
  /// this, not of the clock.
  static double routeTime(double t) {
    var held = _held;
    for (final (from, length) in _holds) {
      held += _waited(t - from, length);
    }
    return t - held;
  }

  /// The clock time of [route] seconds on the route, for a moment after every
  /// hold so far.
  static double clockTime(double route) {
    var held = _held;
    for (final (_, length) in _holds) {
      held += _waited(length, length);
    }
    return route + held;
  }

  /// Holds the route still for [length] seconds from [from]. A reaction
  /// ([plan]) also notes when it began and what it was.
  static void hold(
    double from,
    double length, {
    FishPlan? plan,
    double facing = 1,
  }) {
    if (_holds.length >= 4) {
      final (_, old) = _holds.removeAt(0);
      _held += _waited(old, old);
    }
    _holds.add((from, length));
    if (plan != null) {
      start = from;
      move = plan.move;
      gold = plan.gold;
      span = length;
      way = facing;
    }
    version++;
  }

  // The dashes: when each began on the route (route seconds).
  static final _darts = <double>[];
  static int _dartsDone = 0;

  /// Dashes that began, and the ones forgotten because they are long over.
  static List<double> get darts => _darts;
  static int get dartsDone => _dartsDone;

  /// A dash begins at [route] seconds.
  static void dart(double route) {
    if (_darts.length >= 4) {
      _darts.removeAt(0);
      _dartsDone++;
    }
    _darts.add(route);
    version++;
  }

  /// Forgets everything that happened: the fish's clock has started over.
  static void reset() {
    _holds.clear();
    _held = 0;
    _darts.clear();
    _dartsDone = 0;
    start = null;
    move = FishMove.none;
    span = 0;
    version++;
  }
}

/// Makes the fish react whenever any of [counts] goes up: patients seen,
/// money collected. Shows [child] unchanged.
class CheerOnRise extends StatefulWidget {
  const CheerOnRise({
    super.key,
    required this.counts,
    this.reactions,
    required this.child,
  });

  final List<num> counts;

  /// How the fish reacts when each of [counts] goes up (glad if not given).
  final List<FishReaction>? reactions;
  final Widget child;

  @override
  State<CheerOnRise> createState() => _CheerOnRiseState();
}

class _CheerOnRiseState extends State<CheerOnRise> {
  @override
  void didUpdateWidget(CheerOnRise old) {
    super.didUpdateWidget(old);
    final was = old.counts, now = widget.counts;
    if (was.length != now.length) return;
    for (var i = 0; i < now.length; i++) {
      if (now[i] > was[i]) {
        final of = widget.reactions;
        FishCheer.react(
          of != null && i < of.length ? of[i] : FishReaction.glad,
        );
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
