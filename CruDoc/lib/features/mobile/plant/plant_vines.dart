import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_vases.dart';

/// A slow, slight movement of a vine's free end.
class VineSway {
  const VineSway(this.seconds, this.phase, this.reach);

  /// How long one swing there and back takes.
  final double seconds;
  final double phase;

  /// How far the tip moves, in pixels.
  final double reach;
}

/// One vine's character: when it starts, how long it takes, where it goes.
class VinePlan {
  const VinePlan(
    this.from,
    this.over,
    this.way, {
    this.far = false,
    this.sway,
    this.leaf = 17,
    this.bare = 48,
    this.gap = 14,
    this.offshootOf,
  });

  /// The stage at which it sets off, and how many stages it takes to reach
  /// its full length.
  final int from;
  final int over;

  /// The points it passes through. A vine near the bowl is measured from
  /// the bowl's foot; a [far] one is placed on a [plantReferenceCard], its
  /// first point still measured from the foot.
  final List<(double, double)> way;

  /// Spreads across the whole card, behind the bowl and the numbers.
  final bool far;
  final VineSway? sway;

  /// The size of the leaves nearest the root.
  final double leaf;

  /// How much stem there is before the first leaf. Every vine leaves from
  /// the same mouth, so these differ to keep it from crowding.
  final double bare;

  /// The least stem between one leaf and the next, on a vine that is not
  /// [far].
  final double gap;

  /// The earlier vine it branches off, rather than coming out of the
  /// mouth itself.
  final int? offshootOf;

  /// For a [far] vine, how many stages of its own growth it takes before
  /// the card counts as overgrown. More than a trim leaves it with.
  int? get overgrownAfter => far ? math.max(64 - from, (over + 1) ~/ 2) : null;
}

/// The size of card the far vines are laid out on, and its bottom strip.
const Size plantReferenceCard = Size(358, 262);
const double plantReferenceGround = 46;

/// Leaves without the bowl, for the phone's home screen. Each widget gets its
/// own arrangement of them (CruWidgetScene.kt).
enum PlantSprig {
  /// Fanning out from the bottom right corner.
  corner(Size(150, 170), Offset(150, 170), _cornerPlans),

  /// One long vine from the right, along an edge.
  trail(Size(360, 44), Offset(360, 90), _trailPlans),

  /// One vine hanging down.
  hanging(Size(44, 200), Offset(22, 300), _hangingPlans),

  /// One vine climbing up from the bottom.
  climbing(Size(44, 200), Offset(22, 200), _climbingPlans);

  const PlantSprig(this.card, this.foot, this.plans);

  final Size card;

  /// What the plans are measured from.
  final Offset foot;
  final List<VinePlan> plans;
}

const List<VinePlan> _cornerPlans = [
  VinePlan(
    0,
    1,
    [
      (6, 4),
      (-14, -24),
      (-20, -54),
      (-12, -84),
      (-21, -112),
      (-13, -138),
      (-17, -156),
    ],
    leaf: 18,
    bare: 26,
    gap: 23,
  ),
  VinePlan(
    0,
    1,
    [(6, 0), (-28, -16), (-52, -40), (-62, -66), (-84, -82)],
    leaf: 18,
    bare: 34,
    gap: 23,
  ),
  VinePlan(
    0,
    1,
    [(6, -2), (-36, -8), (-70, -28), (-100, -30), (-132, -52)],
    leaf: 18,
    bare: 50,
    gap: 24,
  ),
];

const List<VinePlan> _trailPlans = [
  VinePlan(
    0,
    1,
    [
      (8, -64),
      (-28, -72),
      (-62, -61),
      (-98, -71),
      (-134, -62),
      (-170, -72),
      (-206, -63),
      (-242, -71),
      (-278, -62),
      (-314, -70),
      (-342, -64),
    ],
    leaf: 18,
    bare: 16,
    gap: 22,
  ),
];

const List<VinePlan> _hangingPlans = [
  VinePlan(
    0,
    1,
    [
      (4, -306),
      (4, -280),
      (-4, -254),
      (4, -228),
      (-4, -202),
      (4, -176),
      (-3, -150),
      (0, -118),
    ],
    leaf: 17,
    bare: 16,
    gap: 21,
  ),
];

const List<VinePlan> _climbingPlans = [
  VinePlan(
    0,
    1,
    [
      (2, 4),
      (-4, -24),
      (4, -52),
      (-4, -80),
      (4, -108),
      (-4, -136),
      (3, -162),
      (0, -184),
    ],
    leaf: 17,
    bare: 18,
    gap: 21,
  ),
];

/// Where the bowl stands on a card of [card] whose bottom strip is
/// [ground] tall.
Offset plantBowlFoot(Size card, double ground) =>
    Offset(card.width * 0.22, card.height - ground - 13);

/// Every vine, in the order they are saved. Add new ones at the end.
///
/// The near ones are all full by stage 40, and nothing else starts before
/// 52: in between, the plant is at its best. Most of them stay down on the
/// table; only a couple climb.
const List<VinePlan> vinePlans = [
  // A first little shoot, growing straight up.
  VinePlan(
    1,
    18,
    [(1, -68), (-2, -76), (-1, -84), (4, -91), (11, -95)],
    sway: VineSway(6.4, 0.0, 2.6),
    leaf: 11.5,
    bare: 20,
  ),
  // Hanging across the front of the glass.
  VinePlan(
    3,
    24,
    [(-9, -67), (-18, -72), (-25, -60), (-23, -46), (-17, -33), (-22, -18)],
    sway: VineSway(7.6, 2.1, 3.2),
    leaf: 14.5,
    bare: 44,
  ),
  // Over the left side, down to the table, stopping short of the bowl so
  // what lies in it stays in view.
  VinePlan(
    5,
    33,
    [
      (-7, -66),
      (-25, -85),
      (-46, -78),
      (-53, -58),
      (-52, -40),
      (-62, -22),
      (-65, -7),
      (-57, 4),
      (-45, 6),
    ],
    leaf: 16.5,
    bare: 40,
  ),
  // Over the right side and away along the table.
  VinePlan(
    9,
    31,
    [
      (16, -65),
      (32, -81),
      (48, -70),
      (50, -50),
      (50, -32),
      (63, -19),
      (82, -13),
      (102, -16),
      (123, -12),
      (145, -17),
      (166, -11),
      (188, -14),
    ],
    leaf: 16,
    bare: 46,
  ),
  // The one that climbs, up between the numbers.
  VinePlan(
    15,
    25,
    [
      (6, -68),
      (20, -81),
      (40, -85),
      (60, -82),
      (78, -94),
      (88, -113),
      (81, -131),
      (91, -148),
      (86, -164),
    ],
    sway: VineSway(8.7, 4.0, 3.6),
    leaf: 14.5,
    bare: 58,
  ),
  // Branching off that one, behind the cup, out along the front.
  VinePlan(
    20,
    20,
    [
      (50, -32),
      (41, -17),
      (44, -2),
      (57, 8),
      (75, 11),
      (94, 8),
      (112, 12),
      (131, 9),
    ],
    leaf: 13.5,
    bare: 38,
    offshootOf: 3,
  ),

  // From here on, the overgrowth.
  // Left, down into the bottom strip and along it.
  VinePlan(52, 24, far: true, [
    (-8, -67),
    (46, 122),
    (20, 138),
    (14, 165),
    (24, 190),
    (15, 214),
    (30, 233),
    (60, 247),
    (96, 236),
    (130, 248),
    (166, 236),
    (204, 247),
    (236, 237),
  ], leaf: 18),
  // Climbing: up the left edge and across the top.
  VinePlan(53, 40, far: true, [
    (-6, -68),
    (50, 116),
    (26, 108),
    (14, 88),
    (22, 64),
    (13, 40),
    (30, 19),
    (58, 15),
    (90, 24),
    (122, 13),
    (156, 21),
    (188, 12),
    (220, 21),
    (252, 13),
  ], leaf: 19),
  // Climbing: across the middle to the top right corner.
  VinePlan(58, 37, far: true, [
    (12, -67),
    (118, 124),
    (146, 129),
    (174, 113),
    (190, 87),
    (214, 73),
    (214, 48),
    (238, 33),
    (270, 39),
    (299, 20),
    (328, 25),
    (343, 48),
    (330, 70),
  ], leaf: 18),
  // Right across the table to the far edge.
  VinePlan(55, 35, far: true, [
    (12, -66),
    (116, 156),
    (140, 176),
    (170, 183),
    (202, 170),
    (234, 184),
    (266, 171),
    (298, 183),
    (326, 168),
    (344, 184),
    (336, 202),
    (310, 200),
    (284, 210),
  ], leaf: 18),
  // Down off the table behind the progress blocks.
  VinePlan(60, 35, far: true, [
    (14, -66),
    (124, 162),
    (150, 196),
    (180, 220),
    (214, 228),
    (246, 218),
    (276, 236),
    (308, 226),
    (336, 240),
    (344, 216),
    (330, 196),
    (343, 170),
    (338, 148),
  ], leaf: 18),
];

class PlantLeaf {
  const PlantLeaf(
    this.at,
    this.stalk,
    this.base,
    this.turn,
    this.size,
    this.shade,
    this.mark,
  );

  /// How far along its strand it grows from.
  final double at;

  /// The point on the stem, and where the leaf itself begins.
  final Offset stalk;
  final Offset base;
  final double turn;
  final double size;
  final int shade;
  final int mark;
}

/// A length of stem with its leaves: a vine, or a side shoot off one.
class PlantStrand {
  PlantStrand(this.points, this.length, this.birth, this.rate, this.leaves);

  /// The distance between [points].
  static const double step = 3;

  final List<Offset> points;
  final double length;

  /// How far the vine has grown when this strand starts, and how fast it
  /// then grows beside it. The vine itself is 0 and 1.
  final double birth;
  final double rate;
  final List<PlantLeaf> leaves;

  /// How much of it shows when the vine is [grown] pixels long.
  double shown(double grown) => ((grown - birth) * rate).clamp(0.0, length);

  Offset pointAt(double d) {
    final i = (d / step).floor();
    if (i >= points.length - 1) return points.last;
    if (i < 0) return points.first;
    final from = i * step;
    final to = i == points.length - 2 ? length : from + step;
    return Offset.lerp(
      points[i],
      points[i + 1],
      ((d - from) / math.max(0.001, to - from)).clamp(0.0, 1.0),
    )!;
  }

  /// Which way the stem is heading at [d].
  Offset headingAt(double d) {
    final way = pointAt(math.min(length, d + 4)) - pointAt(math.max(0, d - 4));
    final l = way.distance;
    return l < 0.001 ? const Offset(0, 1) : way / l;
  }
}

class PlantVine {
  const PlantVine(this.plan, this.strands);

  final VinePlan plan;

  /// The vine first, then its side shoots.
  final List<PlantStrand> strands;

  double get length => strands.first.length;
}

/// One person's plant laid out on a card. The same [seed] always gives the
/// same shape.
class PlantGeometry {
  PlantGeometry(
    this.seed,
    this.card,
    this.ground, {
    this.vase = PlantVase.round,
  }) : foot = plantBowlFoot(card, ground),
       _plans = vinePlans {
    _grow();
  }

  PlantGeometry.sprig(this.seed, PlantSprig sprig)
    : vase = PlantVase.round,
      card = sprig.card,
      ground = 0,
      foot = sprig.foot,
      _plans = sprig.plans {
    _grow();
  }

  void _grow() {
    for (var i = 0; i < _plans.length; i++) {
      vines.add(_vine(i));
    }
  }

  final int seed;
  final Size card;
  final double ground;
  final PlantVase vase;
  final Offset foot;
  final List<VinePlan> _plans;
  final List<PlantVine> vines = [];

  static final _references = <(int, PlantVase), PlantGeometry>{};

  /// The plant on the usual card, for judging how long its vines are.
  static PlantGeometry reference(int seed, PlantVase vase) =>
      _references[(seed, vase)] ??= PlantGeometry(
        seed,
        plantReferenceCard,
        plantReferenceGround,
        vase: vase,
      );

  /// Where on the vine it grows from, 0 to 1, vine [index] branches off.
  double branchOf(int index) {
    final parent = vines[_plans[index].offshootOf!].strands.first;
    final at = parent.points.indexOf(vines[index].strands.first.points.first);
    return math.min(1, at * PlantStrand.step / parent.length);
  }

  /// What a finger at [p] is on, when each vine is [grown] pixels long: the
  /// nearest vine and how far along it to cut, so that a leaf that is
  /// touched comes away. Null when nothing is near. [at] is null on the bare
  /// stalks by the mouth, which are not for cutting.
  ({int vine, double? at})? touchAt(Offset p, List<double> grown) {
    var nearest = _reach;
    ({int vine, double? at})? found;
    for (var i = 0; i < vines.length; i++) {
      final plan = vines[i].plan;
      // What is in front wins over what is behind.
      final behind = plan.far ? 3.0 : 0.0;
      for (final strand in vines[i].strands) {
        final shown = strand.shown(grown[i]);
        if (shown <= 0) continue;
        void near(double distance, double at) {
          if (distance + behind >= nearest) return;
          nearest = distance + behind;
          final along = strand.birth == 0 ? at : strand.birth;
          found = (vine: i, at: along < plan.bare - 2 ? null : along);
        }

        for (var d = 0.0; d <= shown; d += 2 * PlantStrand.step) {
          near((strand.pointAt(d) - p).distance, d);
        }
        for (final leaf in strand.leaves) {
          if (leaf.at >= shown) break;
          final middle =
              leaf.base +
              Offset.fromDirection(leaf.turn + math.pi / 2, leaf.size * 0.5);
          near((middle - p).distance - leaf.size * 0.5, leaf.at - 1);
        }
      }
    }
    return found;
  }

  /// How far from a leaf a finger still counts as on it.
  static const double _reach = 10;

  /// Nothing grows lower than the foot of the cup.
  double get _floor => foot.dy + 5;

  /// The lowest vine [index]'s stem runs, leaving its leaves room above the
  /// floor. Each has its own line across the table, so they don't pile up.
  double _lowest(int index) =>
      _floor - 6 - const [0.0, 9.0, 3.0, 13.0, 6.0][index % 5];

  /// Presses anything drawn low up onto the table: the deeper it would have
  /// gone, the closer to its lowest line it runs, keeping some of its waves.
  Offset _onTable(Offset p, int index) {
    final from = foot.dy - 30;
    if (p.dy <= from) return p;
    final room = _lowest(index) - from;
    return Offset(p.dx, from + room * (1 - math.exp((from - p.dy) / room)));
  }

  /// A point on the reference card, moved to this one.
  Offset _place(double x, double y) {
    final top = plantReferenceCard.height - plantReferenceGround;
    final mine = card.height - ground;
    return Offset(
      x * card.width / plantReferenceCard.width,
      y <= top
          ? y * mine / top
          : mine + (y - top) * ground / plantReferenceGround,
    );
  }

  PlantVine _vine(int index) {
    final plan = _plans[index];
    final random = math.Random(seed * 31 + index * 1009 + 7);
    double wobble(double by) => (random.nextDouble() - 0.5) * 2 * by;

    final points = <Offset>[];
    for (var i = 0; i < plan.way.length; i++) {
      final (x, y) = plan.way[i];
      var p = plan.far && i > 0
          ? _place(x, y)
          : foot + vase.shape.place(Offset(x, y));
      if (i > 0) {
        final by = plan.far ? 4.5 : 2.5;
        p += Offset(wobble(by), wobble(by));
      }
      if (plan.far) {
        p = Offset(
          p.dx.clamp(11.0, card.width - 11),
          p.dy.clamp(11.0, card.height - 11),
        );
      } else if (vase != PlantVase.round && card.width > 200) {
        // Out round a wider vase, but not off the card.
        p = Offset(math.max(p.dx, 12), math.max(p.dy, 11));
      }
      points.add(_onTable(p, index));
    }
    final parent = plan.offshootOf;
    if (parent != null) {
      // Start exactly on the stem it comes off.
      points[0] = vines[parent].strands.first.points.reduce(
        (a, b) => (a - points[0]).distance < (b - points[0]).distance ? a : b,
      );
    }
    final (samples, length) = _sample(_smooth(points));
    final main = PlantStrand(samples, length, 0, 1, []);
    _leaves(main, plan, random);

    final strands = [main];
    if (plan.far) {
      // Side shoots, which are what fill the card out.
      var side = random.nextBool() ? 1.0 : -1.0;
      for (
        var d = 62 + random.nextDouble() * 24;
        d < length - 30;
        d += 68 + random.nextDouble() * 30
      ) {
        final shoot = _shoot(main, d, side, random);
        if (shoot != null) strands.add(shoot);
        side = -side;
      }
    }
    return PlantVine(plan, strands);
  }

  PlantStrand? _shoot(
    PlantStrand main,
    double d,
    double side,
    math.Random random,
  ) {
    final from = main.pointAt(d);
    final heading = main.headingAt(d).direction;
    final reach = 26 + random.nextDouble() * 24;
    for (final way in [side, -side]) {
      final out = heading + way * (0.9 + random.nextDouble() * 0.4);
      final middle = from + Offset.fromDirection(out, reach * 0.55);
      final end =
          middle +
          Offset.fromDirection(out - way * 0.5, reach * 0.45) +
          const Offset(0, 4);
      if (!(Offset.zero & card).deflate(18).contains(end)) continue;
      if (end.dy > _floor - 6 || middle.dy > _floor - 6) continue;
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(middle.dx, middle.dy, end.dx, end.dy);
      final (samples, length) = _sample(path);
      final strand = PlantStrand(samples, length, d, 0.7, []);
      var turn = random.nextBool() ? 1.0 : -1.0;
      for (var at = 11.0; at < length - 4; at += 13) {
        strand.leaves.add(
          _leaf(strand, at, turn, 10 + random.nextDouble() * 6, random),
        );
        turn = -turn;
      }
      return strand;
    }
    return null;
  }

  void _leaves(PlantStrand strand, VinePlan plan, math.Random random) {
    var side = random.nextBool() ? 1.0 : -1.0;
    for (
      var at = plan.bare;
      at < strand.length - 5;
      at += plan.far
          ? 14.5 + random.nextDouble() * 6
          : plan.gap + random.nextDouble() * 4
    ) {
      final along = at / strand.length;
      var size = plan.leaf - (plan.leaf - 9.5) * along * along;
      size *= plan.far
          ? 0.76 + random.nextDouble() * 0.42
          : 0.9 + random.nextDouble() * 0.2;
      // The first leaves out of the mouth are smaller.
      size *= 0.75 + 0.25 * ((at - plan.bare) / 26).clamp(0.0, 1.0);
      strand.leaves.add(_leaf(strand, at, side, size, random));
      side = -side;
    }
  }

  PlantLeaf _leaf(
    PlantStrand strand,
    double at,
    double side,
    double size,
    math.Random random,
  ) {
    final stalk = strand.pointAt(at);
    final heading = strand.headingAt(at);
    final stalkLength = 4 + random.nextDouble() * 4;
    final lean = (random.nextDouble() - 0.5) * 0.6;

    (Offset, double) toward(double side) {
      final out = Offset(-heading.dy, heading.dx) * side;
      // Out from the stem, a little along it, and pulled down by its weight.
      final tip = out * 0.85 + heading * 0.35 + const Offset(0, 0.7);
      return (stalk + out * stalkLength, tip.direction + lean);
    }

    var (base, angle) = toward(side);
    if (!_fits(base, angle, size)) {
      final (otherBase, otherAngle) = toward(-side);
      (base, angle) = (otherBase, otherAngle);
      if (!_fits(base, angle, size)) {
        // Turn it toward the middle of the card.
        angle = (card.center(Offset.zero) - stalk).direction;
        base = stalk + Offset.fromDirection(angle, stalkLength);
      }
    }
    final roll = random.nextDouble();
    final shade = at > strand.length - 24 && roll > 0.4
        ? 3
        : (roll < 0.32
              ? 0
              : roll < 0.64
              ? 1
              : roll < 0.93
              ? 2
              : 3);
    return PlantLeaf(
      at,
      stalk,
      base,
      angle - math.pi / 2,
      size,
      shade,
      random.nextInt(4),
    );
  }

  /// Whether a leaf there stays inside the card and its round corners.
  bool _fits(Offset base, double angle, double size) {
    final middle = base + Offset.fromDirection(angle, size * 0.55);
    final r = size * 0.6;
    final inside = Rect.fromLTRB(r, r, card.width - r, card.height - r);
    if (!inside.contains(middle) || middle.dy + r > _floor) return false;
    const corner = 24.0;
    final x = middle.dx < corner
        ? corner - middle.dx
        : math.max(0.0, middle.dx - (card.width - corner));
    final y = middle.dy < corner
        ? corner - middle.dy
        : math.max(0.0, middle.dy - (card.height - corner));
    return x == 0 || y == 0 || Offset(x, y).distance <= corner - r * 0.7;
  }

  /// A smooth line through [p].
  static Path _smooth(List<Offset> p) {
    final path = Path()..moveTo(p.first.dx, p.first.dy);
    for (var i = 0; i < p.length - 1; i++) {
      final before = p[math.max(0, i - 1)];
      final after = p[math.min(p.length - 1, i + 2)];
      final a = p[i] + (p[i + 1] - before) / 6;
      final b = p[i + 1] - (after - p[i]) / 6;
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, p[i + 1].dx, p[i + 1].dy);
    }
    return path;
  }

  static (List<Offset>, double) _sample(Path path) {
    final line = path.computeMetrics().first;
    return (
      [
        for (var d = 0.0; d < line.length; d += PlantStrand.step)
          line.getTangentForOffset(d)!.position,
        line.getTangentForOffset(line.length)!.position,
      ],
      line.length,
    );
  }
}
