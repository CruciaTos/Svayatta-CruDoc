import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_body.dart';

/// The fish that can come with a plant. [weight] is how often each one is
/// dealt, out of 100.
enum FishKind {
  goldfish('Goldfish', 42),
  clownfish('Clownfish', 25),
  blueTang('Blue Tang', 20),
  betta('Betta', 12),
  golden('Golden Fish', 1);

  const FishKind(this.label, this.weight);

  final String label;
  final int weight;

  /// Fixed by the plant's [seed], like its bed and cup.
  static FishKind of(int seed) {
    var roll = math.Random(seed ^ 0xf15).nextInt(100);
    for (final kind in values) {
      roll -= kind.weight;
      if (roll < 0) return kind;
    }
    return goldfish;
  }
}

/// A plant's fish: its kind and which colouring of it.
class FishLook {
  const FishLook(this.kind, this.variant);

  final FishKind kind;
  final int variant;

  /// Fixed by the plant's [seed], like its bed and cup.
  static FishLook of(int seed) {
    final kind = FishKind.of(seed);
    final count = switch (kind) {
      FishKind.goldfish => _Gold.all.length,
      FishKind.clownfish => _Clown.all.length,
      FishKind.blueTang => _Tang.all.length,
      FishKind.betta => _Betta.all.length,
      FishKind.golden => 1,
    };
    final variant = count == 1 ? 0 : math.Random(seed ^ 0xc010).nextInt(count);
    return FishLook(kind, variant);
  }

  /// What Settings calls it, e.g. "Calico Goldfish".
  String get label => switch (kind) {
    FishKind.goldfish => _Gold.all[variant].label,
    FishKind.clownfish => _Clown.all[variant].label,
    FishKind.blueTang => _Tang.all[variant].label,
    FishKind.betta => _Betta.all[variant].label,
    FishKind.golden => _Gold.metal.label,
  };

  /// Every look there is: goldfish, then golden, clownfish, tang, betta.
  static final List<FishLook> all = [
    for (var i = 0; i < _Gold.all.length; i++) FishLook(FishKind.goldfish, i),
    const FishLook(FishKind.golden, 0),
    for (var i = 0; i < _Clown.all.length; i++) FishLook(FishKind.clownfish, i),
    for (var i = 0; i < _Tang.all.length; i++) FishLook(FishKind.blueTang, i),
    for (var i = 0; i < _Betta.all.length; i++) FishLook(FishKind.betta, i),
  ];

  /// How many looks [kind] has.
  static int countOf(FishKind kind) => all.where((l) => l.kind == kind).length;

  @override
  bool operator ==(Object other) =>
      other is FishLook && other.kind == kind && other.variant == variant;

  @override
  int get hashCode => Object.hash(kind, variant);
}

typedef _Skin = Color Function(Color);

/// One fish at the origin, facing right, about 28 wide. An [unwell] one is
/// pale and droops.
///
/// Flat, like a sticker: a chubby body, big shiny eyes, a small smile, solid
/// colours with a lighter belly, bold markings and clean flowing fins, with
/// no outlines.
///
/// [effort] is how hard it is swimming (0 gliding, 1 cruising, up to 1.5 in
/// a dart): the tail beats wider and the little fins tuck in. [beat] is where
/// the tail is in its stroke, when the swimmer keeps its own count; [gaze]
/// is where the eyes look, -1 up to 1 down.
///
/// [faces] (head, front body, rear body, tail: -1 facing left to 1 facing
/// right) turn it: the fish is a solid thing on one bending spine (see
/// [FishSpine]), so the head comes round first, looks straight out with both
/// eyes, and the rest follows it.
///
/// The eyes carry the mood: [joy] (0 to 1) squeezes them into happy arcs
/// with a blush, [droop] (0 to 1) lowers the lids as if sleepy or unwell,
/// and [wide] (0 to 1) opens them in surprise. [munch] (0 to 1) opens the
/// mouth.
void paintFishShape(
  Canvas canvas,
  FishLook look, {
  required double seconds,
  required bool unwell,
  double effort = 0.5,
  double? beat,
  double gaze = 0,
  List<double>? faces,
  double joy = 0,
  double droop = 0,
  double wide = 0,
  double munch = 0,
  double? cycle,
  double? blink,
}) {
  Color skin(Color c) => unwell
      ? Color.lerp(c, const Color(0xFFD9CDC2), 0.58)!.withValues(alpha: c.a)
      : c;
  final fish = _Fish(
    canvas,
    skin,
    seconds: seconds,
    unwell: unwell,
    effort: effort,
    beat: beat,
    faces: faces,
    gaze: gaze,
    joy: joy,
    droop: droop,
    wide: wide,
    munch: munch,
    cycle: cycle,
    blink: blink,
  );
  switch (look.kind) {
    case FishKind.goldfish:
      fish.goldfish(_Gold.all[look.variant]);
    case FishKind.golden:
      fish.goldfish(_Gold.metal, glint: !unwell);
    case FishKind.clownfish:
      fish.clownfish(_Clown.all[look.variant]);
    case FishKind.blueTang:
      fish.blueTang(_Tang.all[look.variant]);
    case FishKind.betta:
      fish.betta(_Betta.all[look.variant]);
  }
}

/// The colours of a goldfish, plain or true gold.
class _Gold {
  const _Gold(
    this.label,
    this.body,
    this.belly,
    this.fin,
    this.inner,
    this.cheek, [
    this.spots = const [],
  ]);

  final String label;
  final Color body, belly, fin, inner, cheek;
  final List<Color> spots;

  static const metal = _Gold(
    'Golden Fish',
    Color(0xFFE4A112),
    Color(0xFFFFD457),
    Color(0xFFF2BC34),
    Color(0xFFFFDF86),
    Color(0xFFC9850A),
  );

  static const all = [
    _Gold(
      'Goldfish',
      Color(0xFFF4731F),
      Color(0xFFFFA64A),
      Color(0xFFFF9636),
      Color(0xFFFFBE6B),
      Color(0xFFE05F15),
    ),
    _Gold(
      'Red & White Goldfish',
      Color(0xFFFFF6EE),
      Color(0xFFFFFFFF),
      Color(0xFFFFD9C9),
      Color(0xFFFFF3EC),
      Color(0xFFF0E2D6),
      [Color(0xFFE8432A)],
    ),
    _Gold(
      'Calico Goldfish',
      Color(0xFFDCE6F2),
      Color(0xFFF4F8FC),
      Color(0xFFE5EDF6),
      Color(0xFFF7FAFD),
      Color(0xFFC9D5E3),
      [
        Color(0xFFF2782E),
        Color(0xFF2B2B3A),
        Color(0xFFF2A02E),
        Color(0xFF7A8CB8),
        Color(0xFF2B2B3A),
        Color(0xFFF2782E),
      ],
    ),
    _Gold(
      'Black Moor',
      Color(0xFF2E2A33),
      Color(0xFF46404D),
      Color(0xFF3A3540),
      Color(0xFF55505C),
      Color(0xFF221F26),
    ),
    _Gold(
      'Lemon Goldfish',
      Color(0xFFFFC93A),
      Color(0xFFFFE27A),
      Color(0xFFFFD75C),
      Color(0xFFFFEBA0),
      Color(0xFFF0B21E),
    ),
    _Gold(
      'Panda Goldfish',
      Color(0xFFF6F4F1),
      Color(0xFFFFFFFF),
      Color(0xFF2E2A33),
      Color(0xFF4A4550),
      Color(0xFFE6E1DA),
      [Color(0xFF2E2A33)],
    ),
    _Gold(
      'Chocolate Goldfish',
      Color(0xFF8A4E2A),
      Color(0xFFB0703E),
      Color(0xFF9E5D33),
      Color(0xFFC28552),
      Color(0xFF70391B),
    ),
    _Gold(
      'Sakura Goldfish',
      Color(0xFFFFD3DE),
      Color(0xFFFFE8EE),
      Color(0xFFFFB8CB),
      Color(0xFFFFDCE6),
      Color(0xFFF5B9C9),
      [Color(0xFFFF8FAE)],
    ),
    _Gold(
      'Blue Goldfish',
      Color(0xFF6F8BB0),
      Color(0xFF9BB2CF),
      Color(0xFF85A0C2),
      Color(0xFFB0C4DC),
      Color(0xFF5A7398),
    ),
  ];
}

/// The colours of a clownfish.
class _Clown {
  const _Clown(
    this.label,
    this.body,
    this.belly,
    this.band,
    this.rim,
    this.fin,
    this.face,
    this.bands,
  );

  final String label;
  final Color body, belly, band, rim, fin;
  final Color? face;
  final int bands;

  static const all = [
    _Clown(
      'Clownfish',
      Color(0xFFFF7A1A),
      Color(0xFFFF9338),
      Color(0xFFFFFFFF),
      Color(0xFF211A24),
      Color(0xFFFF7A1A),
      null,
      3,
    ),
    _Clown(
      'Black Clownfish',
      Color(0xFF2B2430),
      Color(0xFF3B3242),
      Color(0xFFFFFFFF),
      Color(0xFF120E16),
      Color(0xFF2B2430),
      Color(0xFFFF7A1A),
      3,
    ),
    _Clown(
      'Maroon Clownfish',
      Color(0xFF9E1B30),
      Color(0xFFB52A3E),
      Color(0xFFFFD27A),
      Color(0xFF4A0A17),
      Color(0xFF9E1B30),
      null,
      3,
    ),
    _Clown(
      'Tomato Clownfish',
      Color(0xFFE8432A),
      Color(0xFFF2643F),
      Color(0xFFFFFFFF),
      Color(0xFF5A1410),
      Color(0xFFE8432A),
      null,
      1,
    ),
    _Clown(
      'Platinum Clownfish',
      Color(0xFFF7F3EC),
      Color(0xFFFFFFFF),
      Color(0xFFFFFFFF),
      Color(0xFF211A24),
      Color(0xFFFF8A2A),
      Color(0xFFFF8A2A),
      3,
    ),
    _Clown(
      'Pink Skunk Clownfish',
      Color(0xFFFFAE9E),
      Color(0xFFFFC6B8),
      Color(0xFFFFFFFF),
      Color(0xFFFF9C8A),
      Color(0xFFFFAE9E),
      null,
      1,
    ),
    _Clown(
      "Clark's Clownfish",
      Color(0xFF3D2B22),
      Color(0xFF4F382B),
      Color(0xFFFFFFFF),
      Color(0xFF1E1410),
      Color(0xFFFFB52E),
      Color(0xFFFFB52E),
      3,
    ),
  ];
}

/// The colours of a tang.
class _Tang {
  const _Tang(
    this.label,
    this.body,
    this.belly,
    this.mark,
    this.fin,
    this.rim,
    this.tail,
    this.tailEdge,
    this.spine,
    this.side,
  );

  final String label;
  final Color body, belly, mark, fin, rim, tail, tailEdge, spine, side;

  static const all = [
    _Tang(
      'Blue Tang',
      Color(0xFF2E6FE3),
      Color(0xFF4A8BF5),
      Color(0xFF141A3A),
      Color(0xFF2E6FE3),
      Color(0xFF141A3A),
      Color(0xFFFFC72A),
      Color(0xFF141A3A),
      Color(0xFFFFC72A),
      Color(0xFFFFC72A),
    ),
    _Tang(
      'Yellow Tang',
      Color(0xFFFFCF2A),
      Color(0xFFFFE066),
      Color(0xFFFFC21A),
      Color(0xFFFFCF2A),
      Color(0xFFF2B000),
      Color(0xFFFFCF2A),
      Color(0xFFF2B000),
      Color(0xFFFFFFFF),
      Color(0xFFFFE066),
    ),
    _Tang(
      'Purple Tang',
      Color(0xFF5B3FC4),
      Color(0xFF7458DB),
      Color(0xFF34208A),
      Color(0xFF5B3FC4),
      Color(0xFF2A1870),
      Color(0xFFFFC72A),
      Color(0xFF34208A),
      Color(0xFFFFC72A),
      Color(0xFFFFC72A),
    ),
    _Tang(
      'Powder Blue Tang',
      Color(0xFF7EC4F0),
      Color(0xFFB4E0F8),
      Color(0xFF22325E),
      Color(0xFFFFD42A),
      Color(0xFFF2B705),
      Color(0xFFFFFFFF),
      Color(0xFF22325E),
      Color(0xFFFFD42A),
      Color(0xFFFFFFFF),
    ),
    _Tang(
      'Achilles Tang',
      Color(0xFF2A2433),
      Color(0xFF3A3346),
      Color(0xFF16121D),
      Color(0xFF2A2433),
      Color(0xFFFF7A2A),
      Color(0xFF2A2433),
      Color(0xFFFF7A2A),
      Color(0xFFFF7A2A),
      Color(0xFF3A3346),
    ),
    _Tang(
      'Coral Tang',
      Color(0xFFFF7F6A),
      Color(0xFFFFA08E),
      Color(0xFF8A2A3A),
      Color(0xFFFF7F6A),
      Color(0xFF8A2A3A),
      Color(0xFFFFD84D),
      Color(0xFF8A2A3A),
      Color(0xFFFFD84D),
      Color(0xFFFFD84D),
    ),
    _Tang(
      'Emerald Tang',
      Color(0xFF1FB58F),
      Color(0xFF4FD3AC),
      Color(0xFF0E4A44),
      Color(0xFF1FB58F),
      Color(0xFF0E4A44),
      Color(0xFFFFD84D),
      Color(0xFF0E4A44),
      Color(0xFFFFD84D),
      Color(0xFFFFD84D),
    ),
  ];
}

/// The colours of a betta.
class _Betta {
  const _Betta(
    this.label,
    this.body,
    this.belly,
    this.scale,
    this.outer,
    this.ray,
    this.flame,
  );

  final String label;
  final Color body, belly, scale, outer, ray, flame;

  static const all = [
    _Betta(
      'Royal Betta',
      Color(0xFF2E62DA),
      Color(0xFF4C86F0),
      Color(0xFF2A59CA),
      Color(0xFFE2283C),
      Color(0xFFB0152C),
      Color(0xFF45D8EC),
    ),
    _Betta(
      'Koi Betta',
      Color(0xFFF4EFE8),
      Color(0xFFFFFFFF),
      Color(0xFFE3D6C8),
      Color(0xFFF2552C),
      Color(0xFFC43A18),
      Color(0xFFFFFFFF),
    ),
    _Betta(
      'Black Orchid Betta',
      Color(0xFF2B2140),
      Color(0xFF3D2F5A),
      Color(0xFF3A2C56),
      Color(0xFF7A3BC9),
      Color(0xFF4E1F86),
      Color(0xFFC9A3FF),
    ),
    _Betta(
      'Mustard Gas Betta',
      Color(0xFF2C4FB8),
      Color(0xFF4A6FD6),
      Color(0xFF2647A8),
      Color(0xFFFFC233),
      Color(0xFFDB9614),
      Color(0xFF5A8BFF),
    ),
    _Betta(
      'Turquoise Betta',
      Color(0xFF1C8F9E),
      Color(0xFF33B5C2),
      Color(0xFF187F8C),
      Color(0xFF2C3E9E),
      Color(0xFF1F2D7A),
      Color(0xFF7FF0E8),
    ),
    _Betta(
      'Candy Betta',
      Color(0xFFF06A9E),
      Color(0xFFF78DB6),
      Color(0xFFDC5A8C),
      Color(0xFFFFB3CF),
      Color(0xFFF07AA6),
      Color(0xFFFFFFFF),
    ),
    _Betta(
      'Red Dragon Betta',
      Color(0xFFC91F2E),
      Color(0xFFE0404C),
      Color(0xFFF2E4E4),
      Color(0xFFC91F2E),
      Color(0xFF8A0E1E),
      Color(0xFFFF7A7A),
    ),
    _Betta(
      'Copper Betta',
      Color(0xFFD98A2B),
      Color(0xFFF0A845),
      Color(0xFFC27822),
      Color(0xFFF2C14A),
      Color(0xFFC98A1A),
      Color(0xFFFFE7A0),
    ),
    _Betta(
      'Platinum Betta',
      Color(0xFFE9EEF4),
      Color(0xFFFFFFFF),
      Color(0xFFD0D9E4),
      Color(0xFFF7F9FC),
      Color(0xFFD3DCE6),
      Color(0xFFBFE8FF),
    ),
  ];
}

/// A fin's outline and the tips of its rays.
class _Frayed {
  const _Frayed(this.outline, this.tips);

  final List<Offset> outline;
  final List<Offset> tips;
}

FishForm _form(
  double fat,
  void Function(FishPen) top,
  void Function(FishPen) bottom,
) {
  final a = FishPen(), b = FishPen();
  top(a);
  bottom(b);
  return FishForm(top: a.points, bottom: b.points, fat: fat);
}

final FishForm _goldForm = _form(
  0.78,
  (p) => p
    ..moveTo(10, 0.6)
    ..cubicTo(10, -3.4, 7.4, -6.1, 2.8, -6.2, steps: 20)
    ..cubicTo(-2, -6.3, -4.4, -2.9, -7.4, -1.7, steps: 16),
  (p) => p
    ..moveTo(10, 0.6)
    ..cubicTo(10, 3.8, 6.8, 6.5, 2.2, 6.6, steps: 20)
    ..cubicTo(-2.6, 6.7, -4.4, 2.8, -7.4, 1.6, steps: 16),
);

final FishForm _clownForm = _form(
  0.7,
  (p) => p
    ..moveTo(10, 0.5)
    ..cubicTo(10, -3, 7.2, -5.7, 2.6, -5.8, steps: 20)
    ..cubicTo(-2.2, -5.9, -4.8, -3.4, -7.6, -2.1, steps: 16),
  (p) => p
    ..moveTo(10, 0.5)
    ..cubicTo(10, 3.4, 7, 5.9, 2.4, 6, steps: 20)
    ..cubicTo(-2.4, 6.1, -4.8, 3.3, -7.6, 2, steps: 16),
);

final FishForm _tangForm = _form(
  0.52,
  (p) => p
    ..moveTo(10.4, 1)
    ..cubicTo(10.3, -2.6, 7.4, -7, 2, -7, steps: 20)
    ..cubicTo(-3.2, -7, -5.2, -2.6, -8, -1.3, steps: 16),
  (p) => p
    ..moveTo(10.4, 1)
    ..cubicTo(10.2, 3.6, 6.6, 6.8, 1.6, 6.8, steps: 20)
    ..cubicTo(-3.4, 6.8, -5.2, 2.6, -8, 1.3, steps: 16),
);

final FishForm _bettaForm = _form(
  0.85,
  (p) => p
    ..moveTo(10.2, 0.5)
    ..cubicTo(10.1, -2.8, 7.8, -5, 4.2, -5, steps: 20)
    ..cubicTo(0.2, -5, -3.2, -2.9, -7, -1.3, steps: 16),
  (p) => p
    ..moveTo(10.2, 0.5)
    ..cubicTo(10.1, 3.2, 7.6, 5.1, 4, 5.1, steps: 20)
    ..cubicTo(0, 5.1, -3.2, 2.8, -7, 1.3, steps: 16),
);

class _Fish {
  _Fish(
    this.canvas,
    this.skin, {
    required this.seconds,
    required this.unwell,
    this.effort = 0.5,
    double? beat,
    List<double>? faces,
    this.gaze = 0,
    this.joy = 0,
    this.droop = 0,
    this.wide = 0,
    this.munch = 0,
    this.cycle,
    this.blink,
  }) : beat = beat ?? seconds * (unwell ? 2 : 4.5) {
    spine = FishSpine(
      faces: faces ?? const [1, 1, 1, 1],
      beat: this.beat,
      swing: _calm,
    );
  }

  final Canvas canvas;
  final _Skin skin;
  final double seconds;
  final bool unwell;
  final double effort;
  final double gaze;
  final double joy, droop, wide, munch;
  late final FishSpine spine;

  /// Set when the fish is baked into a loop: where it is in one beat of its
  /// tail, 0 to 2π. Everything that wobbles then goes a whole number of
  /// times round in a beat, so the loop has no seam.
  final double? cycle;

  /// Holds the lids at this closure (0 open, 1 shut) instead of blinking.
  final double? blink;

  /// Where a wobble at [rate] radians a second is: in step with [cycle] when
  /// baked, going round [times] times a beat.
  double _osc(double rate, int times) =>
      cycle == null ? seconds * rate : cycle! * times;

  /// Where the tail is in its stroke, in radians.
  final double beat;

  /// How much it moves: an unwell fish barely stirs, a sprinting one beats
  /// its tail wide.
  double get _calm => unwell ? 0.3 : 0.75 + 0.5 * effort;

  /// 0 to 1: a quick blink every few seconds.
  double get _blink {
    final held = blink;
    if (held != null) return held;
    if (unwell) return 0;
    final b = seconds % 4.6 / 0.17;
    return b < 1 ? math.sin(math.pi * b) : 0;
  }

  Paint _paint(Color c) => Paint()..color = skin(c);

  /// Draws inside [clip] only.
  void _within(Path clip, VoidCallback draw) {
    canvas.save();
    canvas.clipPath(clip);
    draw();
    canvas.restore();
  }

  static List<Offset> _line(void Function(FishPen) draw) {
    final pen = FishPen();
    draw(pen);
    return pen.points;
  }

  /// [count] + 1 places evenly along [line], and which way it runs at each.
  static (List<Offset>, List<Offset>, double) _even(
    List<Offset> line,
    int count,
  ) {
    final upTo = <double>[0];
    for (var i = 1; i < line.length; i++) {
      upTo.add(upTo.last + (line[i] - line[i - 1]).distance);
    }
    final length = upTo.last;
    final at = <Offset>[], way = <Offset>[];
    var i = 1;
    for (var j = 0; j <= count; j++) {
      final d = length * j / count;
      while (i < line.length - 1 && upTo[i] < d) {
        i++;
      }
      final a = line[i - 1], b = line[i];
      final l = math.max(1e-6, upTo[i] - upTo[i - 1]);
      at.add(Offset.lerp(a, b, ((d - upTo[i - 1]) / l).clamp(0.0, 1.0))!);
      way.add((b - a) / math.max(1e-6, (b - a).distance));
    }
    return (at, way, length);
  }

  /// A fin from its [edge] (open, from where it leaves the body round to
  /// where it rejoins it), drawn as one soft line through [teeth] ray tips.
  /// [dip] lets the skin between the tips sag in; [strand] lets some tips
  /// trail further than others. A ripple of [ripple] runs along the edge,
  /// and its far parts trail by [sway] behind each stroke of the tail, [lag]
  /// radians late.
  _Frayed _fray(
    List<Offset> edge,
    Offset root, {
    int teeth = 8,
    double dip = 0,
    double strand = 0,
    double ripple = 0,
    Offset sway = Offset.zero,
    double lag = 0,
    int seed = 0,
  }) {
    final count = teeth * 2;
    final (at, way, length) = _even(edge, count);
    final spacing = length / teeth;
    var reach = 0.01;
    for (final p in at) {
      reach = math.max(reach, (p - root).distance);
    }
    final amount = unwell ? 0.0 : ripple * (0.6 + 0.4 * _calm);
    final points = <Offset>[];
    final tips = <Offset>[];
    for (var j = 0; j <= count; j++) {
      var p = at[j];
      final dist = (p - root).distance;
      if (j > 0 && j < count) {
        var inward = Offset(-way[j].dy, way[j].dx);
        final toRoot = root - p;
        if (inward.dx * toRoot.dx + inward.dy * toRoot.dy < 0) {
          inward = -inward;
        }
        // Calm where the fin meets the body.
        final ends = (math.sin(math.pi * j / count) * 2.2).clamp(0.0, 1.0);
        final odd = _hash(j + seed * 31);
        if (j.isOdd) {
          p += inward * dip * spacing * (0.6 + 0.8 * odd) * ends;
        } else {
          p -= inward * spacing * strand * odd * ends;
        }
        final out = p - root;
        if (amount != 0 && out.distance > 0.01) {
          p +=
              out /
              out.distance *
              amount *
              ends *
              math.sin(_osc(6, 1) - j / count * 7 + seed);
        }
      }
      // The far parts of the fin trail behind each stroke.
      final f = dist / reach;
      p += sway * (_calm * f * f * math.sin(beat - lag - f * 1.1));
      if (j > 0 && j < count && j.isEven) tips.add(p);
      points.add(p);
    }
    // One smooth line through them all.
    final pen = FishPen()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < count; i++) {
      final before = points[math.max(0, i - 1)];
      final after = points[math.min(count, i + 2)];
      final a = points[i] + (points[i + 1] - before) / 6;
      final b = points[i + 1] - (after - points[i]) / 6;
      final to = points[i + 1];
      pen.cubicTo(a.dx, a.dy, b.dx, b.dy, to.dx, to.dy, steps: 5);
    }
    return _Frayed(pen.points, tips);
  }

  /// A steady number from 0 to 1 for [i].
  static double _hash(int i) {
    final x = math.sin(i * 12.9898 + 78.233) * 43758.5453;
    return x - x.floorToDouble();
  }

  void _fill(List<Offset> outline, Color color) =>
      canvas.drawPath(spine.bend(outline), _paint(color));

  /// A whole fin in [color]. Seen edge on, as the fish comes round, it keeps
  /// a little thickness instead of pinching away to nothing.
  void _skinOf(List<Offset> outline, Color color) {
    final shape = spine.bend(outline);
    canvas.drawPath(shape, _paint(color));
    final middle =
        outline.fold(0.0, (a, p) => a + p.dx) / math.max(1, outline.length);
    final edgeOn = (spine.headOn(middle).abs() - 0.6) / 0.4;
    if (edgeOn <= 0) return;
    canvas.drawPath(
      shape,
      _paint(color)
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.1 * edgeOn,
    );
  }

  /// [outline] again, shrunk toward [anchor], in [color].
  void _inset(List<Offset> outline, Offset anchor, double by, Color color) =>
      _fill([for (final p in outline) anchor + (p - anchor) * by], color);

  /// [fin] with slim rays of [ray] fanning out from [root].
  void _rayed(
    _Frayed fin,
    Offset root,
    Color fill,
    Color ray, {
    double width = 0.34,
    double reach = 0.84,
    int every = 1,
  }) {
    _skinOf(fin.outline, fill);
    _streaks(
      fin.outline,
      root,
      [
        for (var i = 0; i < fin.tips.length; i += every)
          Offset.lerp(root, fin.tips[i], reach)!,
      ],
      width,
      ray,
    );
  }

  /// [fin] in [rim], with itself a little smaller toward [anchor] in [fill]
  /// on top: a clean coloured edge.
  void _rimmed(
    List<Offset> outline,
    Offset anchor,
    double by,
    Color rim,
    Color fill,
  ) {
    _skinOf(outline, rim);
    _inset(outline, anchor, by, fill);
  }

  /// Slim stripes from [root] out to each of [tips], pointed at both ends
  /// and widest past the middle, cut off at the edge of [fin].
  void _streaks(
    List<Offset> fin,
    Offset root,
    List<Offset> tips,
    double width,
    Color color,
  ) => _within(spine.bend(fin), () {
    final paint = _paint(color);
    for (final tip in tips) {
      final way = tip - root;
      if (way.distance < 0.01) continue;
      final side = Offset(-way.dy, way.dx) / way.distance * width;
      final middle = Offset.lerp(root, tip, 0.55)!;
      final a = middle + side, b = middle - side;
      canvas.drawPath(
        spine.bend(
          _line(
            (p) => p
              ..moveTo(root.dx, root.dy)
              ..quadTo(a.dx, a.dy, tip.dx, tip.dy, steps: 5)
              ..quadTo(b.dx, b.dy, root.dx, root.dy, steps: 5),
          ),
        ),
        paint,
      );
    }
  });

  /// The body in [color], with what [marks] paints on it. Mid-turn the head
  /// comes toward us, over the rest.
  void _torso(FishForm form, Color color, void Function() marks) {
    void piece(Path shape) {
      canvas.drawPath(shape, _paint(color));
      _within(shape, marks);
    }

    piece(spine.solid(form));
    if (spine.headOn(7.5) > 0.45) piece(spine.solid(form, from: 3.2));
  }

  /// [points] painted on whichever sides of the body can be seen.
  void _mark(FishForm form, List<Offset> points, Color color) {
    final on = spine.sideOn(
      points.fold(0.0, (a, p) => a + p.dx) / points.length,
    );
    for (final side in const [1.0, -1.0]) {
      if (on * side < -0.12) continue;
      canvas.drawPath(spine.onSide(form, points, side), _paint(color));
    }
  }

  /// The belly in [light] under a soft line, and a [dark] back.
  void _shade(
    FishForm form,
    Color light,
    Color dark, {
    double line = 2.2,
    double? from,
  }) {
    canvas.drawPath(
      spine.solid(
        form,
        from: from,
        below: (s) => line + 0.045 * (s - 3) * (s - 3) - 0.1 * (s - 3),
      ),
      _paint(light),
    );
    canvas.drawPath(
      spine.solid(
        form,
        from: from,
        above: (s) => form.topAt(s) + 1.5 - 0.02 * (s - 1) * (s - 1),
      ),
      _paint(dark),
    );
  }

  /// A small gleam on the forehead, as on a sticker.
  void _gloss(FishForm form, double x, double y) =>
      _mark(form, FishPen.oval(x, y, 1.7, 0.62, 0.42), const Color(0x8CFFFFFF));

  /// The gill: a slim crescent behind the cheek.
  void _gill(FishForm form, double x, double reach, Color color) => _mark(
    form,
    _line(
      (p) => p
        ..moveTo(x + 0.7, 0.6 - reach)
        ..quadTo(x - 1.9, 0.6, x + 0.7, 0.6 + reach)
        ..quadTo(x - 0.9, 0.6, x + 0.7, 0.6 - reach),
    ),
    color,
  );

  /// A few scales in the middle of the side, each a small smile on its side.
  void _scales(
    FishForm form,
    Color color,
    List<(double, double)> places, {
    double size = 1.15,
  }) {
    for (final (x, y) in places) {
      _mark(
        form,
        _line(
          (p) => p
            ..moveTo(x + size * 0.5, y - size)
            ..quadTo(x - size * 1.3, y, x + size * 0.5, y + size, steps: 6)
            ..quadTo(x - size * 0.6, y, x + size * 0.5, y - size, steps: 6),
        ),
        color,
      );
    }
  }

  /// The paddling fins behind the gills, one to each side, held out from
  /// the body. The far one shows only as the fish comes round.
  void _paddles(
    FishForm form,
    Offset root,
    double length, {
    required bool behind,
    required Color fill,
    Color? rim,
    Color? ray,
  }) {
    // Fanning wide when gliding, tucked in when it is swimming hard.
    final fan = unwell ? 0.1 : 0.2 + 0.28 * (1 - math.min(1.0, effort));
    final stroke = math.sin(_osc(unwell ? 1.6 : 6, 1) + 0.8);
    final out = 0.62 + fan * stroke;
    final down = 0.62 + 0.9 * fan * math.sin(_osc(unwell ? 1.6 : 6, 1));
    final on = spine.sideOn(root.dx);
    for (final side in const [1.0, -1.0]) {
      if ((on * side < -0.3) != behind) continue;
      final edge = form.sideAt(root.dx, root.dy);
      Path flipper(double k) {
        final pen = FishPen()
          ..moveTo(0, 0)
          ..cubicTo(1.2, -1.5, length * 0.8, -length * 0.42, length, -0.5)
          ..cubicTo(
            length * 1.08,
            length * 0.28,
            length * 0.6,
            length * 0.44,
            0,
            0,
          );
        return Path()..addPolygon([
          for (final p in pen.points)
            () {
              final u = p.dx * k + (1 - k) * 0.5, v = p.dy * k;
              final s =
                  root.dx -
                  u * math.cos(out) * math.cos(down) +
                  v * math.sin(down);
              final y = root.dy + u * math.sin(down) + v * math.cos(down);
              return spine.at(
                s,
                y,
                side * (edge + u * math.sin(out) * math.cos(down)),
              );
            }(),
        ], true);
      }

      if (rim != null) {
        canvas.drawPath(flipper(1), _paint(rim));
        canvas.drawPath(flipper(0.78), _paint(fill));
      } else {
        canvas.drawPath(flipper(1), _paint(fill));
        if (ray != null) canvas.drawPath(flipper(0.6), _paint(ray));
      }
    }
  }

  /// The face: a blush, a small smile, and big shiny eyes set a little
  /// forward, so that both look out as the fish comes round.
  void _face(
    FishForm form,
    Offset eye, {
    required double size,
    required Color ring,
    Color smile = const Color(0xFF1B1726),
    double blush = 0.42,
  }) {
    final on = spine.sideOn(eye.dx), ahead = spine.headOn(eye.dx);
    _within(spine.solid(form, from: 2), () {
      final pink = blush + (0.85 - blush) * joy;
      _mark(
        form,
        FishPen.oval(eye.dx - size * 0.9, eye.dy + size * 1.5, 1.45, 0.85),
        const Color(0xFFFF6F91).withValues(alpha: unwell ? 0 : pink),
      );
      // The corner of the mouth lifts with joy, and drops when unwell.
      final lift = unwell ? -0.7 : 0.8 + 0.5 * joy;
      final n = form.nose;
      _mark(
        form,
        _line(
          (p) => p
            ..moveTo(n - 0.1, 2.5)
            ..quadTo(n - 1.5, 2.9 + 0.9 * lift, n - 2.8, 2.6 - 0.8 * lift)
            ..quadTo(n - 1.5, 2.45 + 0.75 * lift, n - 0.1, 2.05),
        ),
        smile.withValues(alpha: 0.66 * (1 - munch)),
      );
      if (munch > 0) {
        _mark(
          form,
          FishPen.oval(n - 1.1, 2.3, 0.7 + 0.9 * munch, 0.3 + 1.2 * munch),
          Color.lerp(smile, const Color(0xFF8E3A4A), 0.5)!,
        );
      }
    });
    const forward = 0.66;
    for (final side in const [1.0, -1.0]) {
      // How squarely this eye looks at us.
      final square =
          (side * on * math.cos(forward) + ahead * math.sin(forward)) /
          math.cos(forward);
      if (square <= 0.04) continue;
      final at = spine.at(
        eye.dx,
        eye.dy,
        side * form.sideAt(eye.dx, eye.dy) * 0.96,
      );
      _eye(
        at,
        size,
        across: math.min(1, square),
        // The pupil looks the way the fish is going.
        ahead: on,
        ring: ring,
      );
    }
  }

  /// A white eye with a large dark pupil and two catchlights.
  void _eye(
    Offset at,
    double size, {
    required double across,
    required double ahead,
    required Color ring,
  }) {
    const ink = Color(0xFF1B1726);
    const white = Color(0xFFFFFFFF);
    final r = size * (1 + 0.16 * wide);
    // Blinks by squashing shut, droops when sleepy, and looks where it is
    // heading.
    final open = (1 - 0.5 * droop) * (1 - 0.9 * _blink);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.scale(across, 1);
    if (joy < 1) {
      final fade = 1 - joy;
      canvas.save();
      canvas.scale(1, open);
      canvas.drawCircle(
        Offset.zero,
        r + 0.38,
        Paint()..color = skin(ring).withValues(alpha: fade),
      );
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()..color = white.withValues(alpha: fade),
      );
      final pupil = Offset(r * 0.16 * ahead, r * 0.2 * gaze);
      final p = r * (0.74 - 0.12 * wide);
      canvas.drawCircle(pupil, p, Paint()..color = ink.withValues(alpha: fade));
      canvas.drawCircle(
        pupil + Offset(p * 0.34 * (ahead < 0 ? -1 : 1), -p * 0.4),
        p * 0.36,
        Paint()..color = white.withValues(alpha: fade),
      );
      canvas.drawCircle(
        pupil + Offset(-p * 0.36 * (ahead < 0 ? -1 : 1), p * 0.42),
        p * 0.17,
        Paint()..color = white.withValues(alpha: 0.85 * fade),
      );
      canvas.restore();
    }
    if (joy > 0) {
      // Squeezed shut with delight: an upward arc, like ^.
      canvas.drawPath(
        Path()
          ..moveTo(-r * 0.95, r * 0.4)
          ..quadraticBezierTo(0, -r * 1.2, r * 0.95, r * 0.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = r * 0.42
          ..color = ink.withValues(alpha: joy),
      );
    }
    canvas.restore();
  }

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
  static const _dark = Color(0xFF1B1726);

  /// A round little fancy goldfish with a flowing double tail.
  void goldfish(_Gold gold, {bool glint = false}) {
    final form = _goldForm;
    final d = unwell ? 0.55 : 1.0;
    final ray = gold.inner;

    _paddles(form, const Offset(3.2, 3), 5.4, behind: true, fill: gold.fin);

    const tailRoot = Offset(-5, 0);
    final tail = _fray(
      _line(
        (p) => p
          ..moveTo(-5.2, -1.6)
          ..cubicTo(-8, -3, -9.6, -8.6 * d, -14, -9.4 * d)
          ..cubicTo(-17.4, -9.8 * d, -18, -6.4 * d, -16.2, -3.9 * d)
          ..cubicTo(-15, -2.2, -13, -1.2, -12.2, 0)
          ..cubicTo(-13, 1.2, -14.8, 2.6, -15.8, 4.4 * d)
          ..cubicTo(-17.2, 7, -16.6, 9.6, -13.6, 9.1)
          ..cubicTo(-9.6, 8.4, -8, 3, -5.2, 1.6),
      ),
      tailRoot,
      teeth: 14,
      ripple: 0.3,
      sway: const Offset(0.3, 1.5),
      lag: 1.5,
      seed: 1,
    );
    _rayed(tail, tailRoot, gold.fin, ray, width: 0.42);

    const backRoot = Offset(1.4, -4);
    _rayed(
      _fray(
        _line(
          (p) => p
            ..moveTo(4.6, -5.2)
            ..cubicTo(3.8, -8.6 * d, 1.2, -11 * d, -2, -10.8 * d)
            ..cubicTo(-5, -10.6 * d, -6.6, -8.8 * d, -6.2, -7.6 * d)
            ..cubicTo(-4.8, -7.2, -4, -5.4, -4.4, -3),
        ),
        backRoot,
        teeth: 9,
        dip: 0.05,
        ripple: 0.22,
        sway: const Offset(0.9, 0.3),
        lag: 1.2,
        seed: 2,
      ),
      backRoot,
      gold.fin,
      ray,
    );
    for (final (x, y, k, seed) in const [
      (-3.6, 4.0, 0.85, 3),
      (1.6, 5.4, 1.0, 4),
    ]) {
      final root = Offset(x, y);
      _rayed(
        _fray(
          _line(
            (p) => p
              ..moveTo(x + 1.5 * k, y + 0.4)
              ..cubicTo(
                x + 0.6 * k,
                y + 3.6 * k,
                x - 2 * k,
                y + 6.2 * k,
                x - 4 * k,
                y + 5.6 * k,
              )
              ..cubicTo(
                x - 5 * k,
                y + 5.2 * k,
                x - 3.4 * k,
                y + 2 * k,
                x - 1.9 * k,
                y - 0.6,
              ),
          ),
          root,
          teeth: 6,
          ripple: 0.16,
          sway: const Offset(0.7, -0.2),
          lag: 1.6,
          seed: seed,
        ),
        root,
        gold.fin,
        ray,
        width: 0.26,
      );
    }

    final back = _mix(gold.body, gold.cheek, 0.55);
    _torso(form, gold.body, () {
      _shade(form, gold.belly, back);
      const spots = [
        (0.6, -4.2, 3.4, 2.3, 0.2),
        (-3.8, 0.8, 2.2, 1.9, -0.4),
        (7.0, -4.4, 2.0, 1.5, 0.6),
        (-6.4, -1.4, 1.5, 1.2, 0.2),
        (2.2, 3.6, 1.7, 1.2, -0.2),
        (-2.2, -3.0, 1.2, 0.9, 0.0),
      ];
      if (gold.spots.isNotEmpty) {
        for (var i = 0; i < spots.length; i++) {
          final (x, y, rx, ry, turn) = spots[i];
          _mark(
            form,
            FishPen.oval(x, y, rx, ry, turn),
            gold.spots[i % gold.spots.length],
          );
        }
      } else {
        _scales(form, back, const [
          (-0.4, -1.9),
          (-2.9, -1.2),
          (-1.6, 0.5),
          (-4.2, 0.5),
          (0.6, 1.7),
        ]);
      }
      _gill(form, 3.3, 3.2, gold.cheek);
      _gloss(form, 3.4, -4.5);
    });
    if (glint) _glint(spine.solid(form), seconds);
    _paddles(
      form,
      const Offset(3.2, 3),
      5.4,
      behind: false,
      fill: _mix(gold.fin, gold.cheek, 0.25),
      ray: gold.inner,
    );
    _face(form, const Offset(6.5, -1.1), size: 2.15, ring: gold.cheek);
  }

  /// A soft band of light that slides along [body] every few seconds, and a
  /// sparkle after it.
  void _glint(Path body, double seconds) {
    final turn = seconds % 3.6 / 3.6;
    if (turn < 0.45) {
      final x = -10 + turn / 0.45 * 23;
      final band = Rect.fromLTRB(x - 3.5, -9, x + 3.5, 9);
      _within(body, () {
        canvas.translate(x, 0);
        canvas.skew(-0.45, 0);
        canvas.translate(-x, 0);
        canvas.drawRect(
          band,
          Paint()
            ..shader = const LinearGradient(
              colors: [Color(0x00FFFFFF), Color(0xCCFFFDF0), Color(0x00FFFFFF)],
            ).createShader(band),
        );
      });
    }
    final p = (turn - 0.42) / 0.3;
    if (p <= 0 || p >= 1) return;
    const at = Offset(1.5, -6.6);
    final r = 3.6 * math.sin(math.pi * p);
    canvas.drawCircle(
      at,
      r * 1.4,
      Paint()
        ..shader = RadialGradient(
          colors: [const Color(0x99FFF3B5), const Color(0x00FFF3B5)],
        ).createShader(Rect.fromCircle(center: at, radius: r * 1.4)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(at.dx, at.dy - r)
        ..quadraticBezierTo(at.dx, at.dy, at.dx + r * 0.75, at.dy)
        ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy + r)
        ..quadraticBezierTo(at.dx, at.dy, at.dx - r * 0.75, at.dy)
        ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy - r)
        ..close(),
      Paint()..color = const Color(0xFFFFFFFF),
    );
  }

  /// Bright orange with white bands edged in black, a long low back fin in
  /// two humps, and round fins tipped in black.
  void clownfish(_Clown c) {
    final form = _clownForm;
    final d = unwell ? 0.6 : 1.0;
    final ray = _mix(c.fin, c.rim, 0.3);

    void fin(
      List<Offset> edge,
      Offset root,
      Offset anchor,
      double by, {
      int teeth = 10,
      Offset sway = const Offset(0.5, 0.15),
      double lag = 1.2,
      int seed = 5,
    }) {
      final fin = _fray(
        edge,
        root,
        teeth: teeth,
        ripple: 0.16,
        sway: sway,
        lag: lag,
        seed: seed,
      );
      _rimmed(fin.outline, anchor, by, c.rim, c.fin);
      _streaks(
        fin.outline,
        root,
        [for (final t in fin.tips) Offset.lerp(root, t, 0.74)!],
        0.24,
        ray,
      );
    }

    _paddles(
      form,
      const Offset(2.6, 2.2),
      5.6,
      behind: true,
      fill: c.fin,
      rim: c.rim,
    );
    // A round fan of a tail.
    fin(
      _line(
        (p) => p
          ..moveTo(-5.6, -1.9)
          ..cubicTo(-9, -3, -10.6, -6.6 * d, -13.2, -6.5 * d)
          ..cubicTo(-16.4, -6.2 * d, -17, -2.6, -17, 0)
          ..cubicTo(-17, 2.6, -16.4, 6.2, -13.2, 6.5)
          ..cubicTo(-10.6, 6.6, -9, 3, -5.6, 1.9),
      ),
      const Offset(-5.4, 0),
      const Offset(-7, 0),
      0.84,
      sway: const Offset(0.2, 1.2),
      lag: 1.5,
    );
    // The back fin: low and spiny in front, then a soft round lobe.
    fin(
      _line(
        (p) => p
          ..moveTo(5.6, -4.6)
          ..cubicTo(4.6, -7.4 * d, 2.2, -8.8 * d, 0.2, -8.2 * d)
          ..cubicTo(-0.7, -7.9 * d, -0.9, -7.8 * d, -1.5, -8.1 * d)
          ..cubicTo(-3.4, -9.9 * d, -7, -9.2 * d, -7, -6.9 * d)
          ..cubicTo(-7, -5.2, -5.6, -4, -4.8, -3),
      ),
      const Offset(0, -3),
      const Offset(-0.4, -4.6),
      0.84,
      teeth: 12,
      seed: 6,
    );
    for (final (x, y, seed) in const [(-3.8, 3.6, 7), (1.8, 4.9, 8)]) {
      fin(
        _line(
          (p) => p
            ..moveTo(x + 1.7, y + 0.3)
            ..cubicTo(x + 1.3, y + 3.4, x - 0.8, y + 5.6, x - 2.8, y + 5)
            ..cubicTo(x - 4.2, y + 4.4, x - 3, y + 1.6, x - 1.7, y - 0.8),
        ),
        Offset(x, y),
        Offset(x - 0.3, y + 1),
        0.78,
        teeth: 6,
        sway: const Offset(0.5, 0),
        lag: 1.6,
        seed: seed,
      );
    }

    _torso(form, c.body, () {
      final back = _mix(c.body, c.rim, 0.14);
      // Side on, or so far round that the bands are rings about the body.
      final round = spine.headOn(0) > 0.6;
      void front(double? from) {
        _shade(form, c.belly, back, line: 2.4, from: from);
        final face = c.face;
        if (face != null) {
          canvas.drawPath(spine.solid(form, from: 4.6), _paint(face));
        }
      }

      front(null);
      const bands = [(-7.0, 1.5, 0.7), (-2.1, 2.7, 2.3), (3.5, 2.5, 1.5)];
      for (final (x, width, bulge) in bands.skip(3 - c.bands)) {
        if (round) {
          final to = x + bulge * 0.6;
          final from = to - width;
          Path ring(double grow) =>
              spine.solid(form, from: from - grow, to: to + grow);
          canvas.drawPath(ring(0.5), _paint(c.rim));
          canvas.drawPath(ring(0), _paint(c.band));
          // What is nearer covers it.
          canvas.drawPath(spine.solid(form, from: to + 0.5), _paint(c.body));
          front(to + 0.5);
          continue;
        }
        List<Offset> band(double grow) => _line(
          (p) => p
            ..moveTo(x + grow, -7.5)
            ..quadTo(x + grow + bulge * 2, 0, x + grow, 7.5, steps: 14)
            ..moveTo(x - width - grow, 7.5)
            ..quadTo(
              x - width - grow + bulge * 1.5,
              0,
              x - width - grow,
              -7.5,
              steps: 14,
            ),
        );
        _mark(form, band(0.5), c.rim);
        _mark(form, band(0), c.band);
      }
      _gloss(form, 2.2, -4.4);
    });
    _paddles(
      form,
      const Offset(2.6, 2.2),
      5.6,
      behind: false,
      fill: c.fin,
      rim: c.rim,
    );
    _face(
      form,
      const Offset(6.9, -1),
      size: 2.05,
      ring: _mix(c.face ?? c.body, c.rim, 0.45),
    );
  }

  /// A tall disc of a fish with a painter's palette of dark along its side,
  /// long edged fins hugging it, and a bright tail.
  void blueTang(_Tang t) {
    final form = _tangForm;
    final d = unwell ? 0.6 : 1.0;

    _paddles(form, const Offset(3.4, 2), 5.2, behind: true, fill: t.side);

    const tailRoot = Offset(-6, 0);
    final tail = _fray(
      _line(
        (p) => p
          ..moveTo(-6.4, -1.3)
          ..cubicTo(-9.4, -2.4, -11.6, -6.4 * d, -15.4, -7.6 * d)
          ..cubicTo(-16.6, -7.8 * d, -16.4, -6.6 * d, -15.6, -5.4 * d)
          ..cubicTo(-13.8, -2.6, -13.8, 2.6, -15.6, 5.4)
          ..cubicTo(-16.4, 6.6, -16.6, 7.8, -15.4, 7.6)
          ..cubicTo(-11.6, 6.4, -9.4, 2.4, -6.4, 1.3),
      ),
      tailRoot,
      teeth: 14,
      ripple: 0.16,
      sway: const Offset(0.2, 1.3),
      lag: 1.5,
      seed: 9,
    );
    _skinOf(tail.outline, t.tail);
    _within(spine.bend(tail.outline), () {
      // A band along its top and bottom edges.
      for (final s in const [-1.0, 1.0]) {
        final k = s < 0 ? d : 1.0;
        _fill(
          _line(
            (p) => p
              ..moveTo(-5.6, 0.7 * s)
              ..cubicTo(-9, 1.6 * s, -11.6, 5.0 * s * k, -17.6, 6.4 * s * k)
              ..cubicTo(-18, 11 * s, -10, 10 * s, -5.6, 3 * s),
          ),
          t.tailEdge,
        );
      }
    });
    for (final (up, seed) in const [(true, 10), (false, 11)]) {
      final k = up ? -1.0 * d : 1.0;
      final root = Offset(0, up ? -3 : 3);
      final fin = _fray(
        _line(
          (p) => p
            ..moveTo(up ? 7 : 5, 4.4 * k)
            ..cubicTo(5, 8.8 * k, 1.4, 9.4 * k, -2, 8.9 * k)
            ..cubicTo(-4.6, 8.5 * k, -7.2, 7.2 * k, -8.2, 5.2 * k)
            ..cubicTo(-7.6, 3.6 * k, -7, 2.4 * k, -6.4, 1.4 * k),
        ),
        root,
        teeth: 14,
        ripple: 0.18,
        sway: Offset(0.5, up ? 0.2 : -0.2),
        lag: up ? 1.2 : 1.6,
        seed: seed,
      );
      _rimmed(fin.outline, root, 0.88, t.rim, t.fin);
      _streaks(
        fin.outline,
        root,
        [for (final p in fin.tips) Offset.lerp(root, p, 0.84)!],
        0.22,
        _mix(t.fin, t.rim, 0.4),
      );
    }

    _torso(form, t.body, () {
      _shade(form, t.belly, _mix(t.body, t.mark, 0.22), line: 3);
      // The dark palette, with the body's colour showing through its middle.
      _mark(
        form,
        _line(
          (p) => p
            ..moveTo(6.6, -3.6)
            ..cubicTo(3.6, -7.2, -2.6, -6.6, -5.2, -3.2, steps: 16)
            ..cubicTo(-6.4, -1.8, -7.6, -1.2, -9, -0.9)
            ..cubicTo(-8.6, 0.4, -7, 1.2, -5, 1.4)
            ..cubicTo(-3.2, 3.9, 1.2, 4.2, 2.6, 1.6)
            ..cubicTo(3.4, -0.2, 4.4, -2.2, 6.6, -3.6),
        ),
        t.mark,
      );
      _mark(form, FishPen.oval(-1.5, -0.9, 2.9, 1.75, -0.28), t.body);
      _mark(form, FishPen.oval(-6.9, 0.3, 1.3, 0.55), t.spine);
      _gloss(form, 4.8, -4.9);
    });
    _paddles(
      form,
      const Offset(3.4, 2),
      5.2,
      behind: false,
      fill: t.side,
      ray: _mix(t.side, const Color(0xFFFFFFFF), 0.35),
    );
    _face(
      form,
      const Offset(7, -0.9),
      size: 2.05,
      ring: _mix(t.body, t.mark, 0.5),
    );
  }

  /// A halfmoon betta: a small round body, and fins that open into almost a
  /// full circle behind it like a ball gown, flames running out from the
  /// body into a deeper edge, the edges trailing in soft scallops.
  void betta(_Betta b) {
    final form = _bettaForm;
    final w = unwell ? 0.0 : math.sin(_osc(6, 1) + 0.6) * 0.7;
    final d = unwell ? 3.5 : 0.0;

    // Darker rays, flames reaching out from the body, and the body's colour
    // where the fin meets it.
    void flare(_Frayed fin, Offset root, double base, int seed) {
      _skinOf(fin.outline, b.outer);
      _streaks(
        fin.outline,
        root,
        [for (final t in fin.tips) Offset.lerp(root, t, 0.97)!],
        0.26,
        b.ray,
      );
      _inset(fin.outline, root, 0.5, b.flame);
      _streaks(
        fin.outline,
        root,
        [
          for (var i = 0; i < fin.tips.length; i++)
            Offset.lerp(root, fin.tips[i], 0.7 + 0.14 * _hash(i + seed * 17))!,
        ],
        1.25,
        b.flame,
      );
      _inset(fin.outline, root, base, _mix(b.body, b.flame, 0.4));
    }

    _paddles(form, const Offset(3.6, 1.8), 4.6, behind: true, fill: b.flame);

    // The great round tail, behind everything.
    const root = Offset(-3.6, 0);
    const r = 12.0;
    const k = r * 0.552;
    flare(
      _fray(
        _line(
          (p) => p
            ..moveTo(-2.6, -1.8)
            ..cubicTo(-3, -5, -3.4, -8.6 + d, -4.4, -r + w + d)
            ..cubicTo(-5 - k, -r - 0.6 + w + d, -5 - r, -k + w, -5 - r, w)
            ..cubicTo(-5 - r, k + w, -5 - k, r + 0.6 + w, -4.4, r + w)
            ..cubicTo(-3.4, 8.6, -3, 5, -2.6, 1.8),
        ),
        root,
        teeth: 18,
        dip: 0.13,
        strand: 0.08,
        ripple: 0.4,
        sway: const Offset(0.4, 1.3),
        lag: 1.3,
        seed: 13,
      ),
      root,
      0.26,
      13,
    );
    // The back fin sweeping up and back, and the long one beneath.
    const backRoot = Offset(0.6, -2.4);
    flare(
      _fray(
        _line(
          (p) => p
            ..moveTo(3.8, -3.8)
            ..cubicTo(2.6, -9 + d, -1, -13.4 + d, -6.4, -12.8 + w + d)
            ..cubicTo(-7.6, -12.4 + w + d, -7, -11 + d, -6.4, -9.6 + d)
            ..cubicTo(-5.4, -7, -4.4, -4.2, -3.4, -2),
        ),
        backRoot,
        teeth: 10,
        dip: 0.12,
        strand: 0.06,
        ripple: 0.3,
        sway: const Offset(1, 0.3),
        lag: 1.2,
        seed: 14,
      ),
      backRoot,
      0.24,
      14,
    );
    const underRoot = Offset(0.4, 2.4);
    flare(
      _fray(
        _line(
          (p) => p
            ..moveTo(3.4, 3.8)
            ..cubicTo(2.4, 9, -1, 13.6, -6.6, 13.2 - w)
            ..cubicTo(-7.8, 12.8 - w, -7, 11, -6.4, 9.6)
            ..cubicTo(-5.4, 7, -4.4, 4.2, -3.4, 2),
        ),
        underRoot,
        teeth: 10,
        dip: 0.12,
        strand: 0.06,
        ripple: 0.3,
        sway: const Offset(1, -0.3),
        lag: 1.6,
        seed: 15,
      ),
      underRoot,
      0.24,
      15,
    );
    // Two slim streamers hanging below the head.
    for (final (x, late) in const [(3.4, 0.5), (4.8, 1.0)]) {
      final s = math.sin(beat - late) * 1.1 * _calm;
      _fill(
        _line(
          (p) => p
            ..moveTo(x + 0.8, 3.4)
            ..cubicTo(
              x + 0.8 + s * 0.4,
              6.8,
              x - 0.8 + s * 0.6,
              9.4,
              x - 3 + s,
              11,
            )
            ..cubicTo(
              x - 1.4 + s * 0.6,
              8.6,
              x - 0.8 + s * 0.3,
              6,
              x - 0.7,
              3.4,
            ),
        ),
        late > 0.7 ? b.outer : b.ray,
      );
    }

    _torso(form, b.body, () {
      _shade(form, b.belly, _mix(b.body, b.scale, 0.8), line: 1.9);
      _scales(form, b.scale, const [
        (2.0, -2.4),
        (-0.4, -2.2),
        (-2.8, -1.4),
        (3.2, -0.6),
        (0.8, -0.5),
        (-1.6, -0.2),
        (-4.0, -0.1),
        (2.0, 1.3),
        (-0.4, 1.5),
        (-2.8, 1.3),
      ], size: 0.95);
      _gill(form, 4, 2.6, _mix(b.scale, _dark, 0.18));
      _gloss(form, 4.9, -3.3);
    });
    _paddles(
      form,
      const Offset(3.6, 1.8),
      4.6,
      behind: false,
      fill: b.flame,
      ray: _mix(b.flame, const Color(0xFFFFFFFF), 0.4),
    );
    _face(
      form,
      const Offset(7.1, -0.7),
      size: 1.85,
      ring: _mix(b.body, _dark, 0.25),
    );
  }
}
