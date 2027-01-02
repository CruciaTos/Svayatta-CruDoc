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
}

/// What the fish will do about a [FishReaction]: the run, how the body moves
/// through it, how fast it hurries to it (see [FishDirector]), and the colour
/// of what it throws up.
class FishPlan {
  const FishPlan(this.move, {this.hurry = 2.2, this.gold = false})
    : visit = null,
      aim = null;

  /// Going over to [aim], a point in the bowl.
  const FishPlan.visit(FishVisit this.visit, Offset this.aim)
    : move = FishMove.none,
      hurry = 3.2,
      gold = false;

  final FishMove move;
  final FishVisit? visit;
  final Offset? aim;
  final double hurry;
  final bool gold;

  /// What it does if it sets out now, [x] across the bowl and facing
  /// [facing]: a visit depends on which side of it the place is.
  FishMove moveFrom(double x, double facing) {
    final going = visit;
    if (going == null) return move;
    return (aim!.dx - x) * facing < 0 ? going.behind : going.ahead;
  }
}

/// Something happened, so the fish reacts: it finishes the stroke it is on,
/// then does something that fits (squints with joy and loops the loop,
/// dances, leaps or spins), and goes back to its swim
/// exactly where it left off (see [FishDirector]).
///
/// Call [react] (or [cheer]) when a visit is finished, money is collected, or
/// anything else worth a flourish happens; [visit] and [feed] when the bowl
/// is touched.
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
  /// except that going over to a finger gives way to anything better.
  static void react(FishReaction what) {
    final held = pending;
    if (held != null && held.visit == null) return;
    _ask(_planFor(what));
  }

  /// Makes the fish go over to [at], in its own measure, and back. The
  /// newest place wins; a reaction that is waiting, or its dinner, comes first.
  static void visit(FishVisit what, Offset at) {
    final held = pending;
    if (held != null && (held.visit == null || held.visit == FishVisit.eat)) {
      return;
    }
    _ask(FishPlan.visit(what, at));
  }

  /// Drops a pinch of food in, [x] across from the middle of the bowl, and
  /// the fish goes for it. Not while there is still some there.
  static void feed(double x) {
    if (food != null) return;
    food = x;
    dropped = null;
    final held = pending;
    // See [take].
    if (held != null && held.visit == null) return;
    _ask(FishPlan.visit(FishVisit.eat, Offset(x, -40)));
  }

  /// Where across the bowl there is food, if any, and when it was dropped in
  /// the fish's seconds (null until it is first drawn).
  static double? food;
  static double? dropped;

  static void _ask(FishPlan plan) {
    _plan = plan;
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

  static final _recent = <FishMove>[];

  /// Set when its vase narrows above the water, so that low jumps across it
  /// would take it through the glass.
  static bool tight = false;

  static FishMove _pick(List<FishMove> all) {
    final pool = tight
        ? all.where((m) => FishHops.of(m) == null).toList()
        : all;
    final fresh = pool.where((m) => !_recent.contains(m)).toList();
    final from = fresh.isEmpty ? pool : fresh;
    final move = from[_random.nextInt(from.length)];
    _recent.add(move);
    if (_recent.length > 4) _recent.removeAt(0);
    return move;
  }

  static FishPlan _planFor(FishReaction what) {
    final (pool, gold) = switch (what) {
      FishReaction.proud => (_proudTricks, false),
      FishReaction.rich => (_richTricks, true),
      FishReaction.glad => (_gladTricks, false),
    };
    return FishPlan(_pick(pool), gold: gold);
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
    final over = food;
    if (over != null && was != null && was.visit != FishVisit.eat) {
      // Dinner is still there after this.
      _ask(FishPlan.visit(FishVisit.eat, Offset(over, -40)));
    }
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

  /// Where it is going, on a visit.
  static Offset? aim;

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

  /// Cuts the last hold short, to end at [end]. It must still have its easing
  /// out, [settle] seconds, ahead of it, so that the route does not jump.
  static void endHold(double end) {
    if (_holds.isEmpty) return;
    final (from, length) = _holds.last;
    if (end - from >= length) return;
    _holds.last = (from, end - from);
    version++;
  }

  static const settle = _coast;

  /// Holds the route still for [length] seconds from [from]. A reaction
  /// ([plan]) also notes when it began and what it was.
  static void hold(
    double from,
    double length, {
    FishPlan? plan,
    FishMove? move,
    double facing = 1,
  }) {
    if (_holds.length >= 4) {
      final (_, old) = _holds.removeAt(0);
      _held += _waited(old, old);
    }
    _holds.add((from, length));
    if (plan != null) {
      start = from;
      FishCheer.move = move ?? plan.move;
      aim = plan.aim;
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
    aim = null;
    food = null;
    dropped = null;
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
