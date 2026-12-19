import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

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

/// One fish at the origin, facing right, about 26 wide. An [unwell] one is
/// pale and droops.
///
/// Flat, like a sticker: solid colours, a lighter belly, bold markings and
/// clean fins, with no outlines.
///
/// [effort] is how hard it is swimming (0 gliding, 1 cruising, up to 1.5 in
/// a dart): the tail beats wider and the little fins tuck in. [beat] is where
/// the tail is in its stroke, when the swimmer keeps its own count; [gaze]
/// is where the eyes look, -1 up to 1 down.
///
/// With [faces] (head, front body, rear body, tail: -1 facing left to 1
/// facing right) the fish has a spine of four joints. A wave runs down it as
/// it swims, and a turn twists it joint by joint, the head coming round
/// first and the tail last, the body curling as it goes.
///
/// The eyes carry the mood: [joy] (0 to 1) squeezes them into happy arcs
/// with a blush, [droop] (0 to 1) lowers the lids as if sleepy or unwell,
/// and [wide] (0 to 1) opens them in surprise.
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
  double? cycle,
  double? blink,
}) {
  Color skin(Color c) => unwell
      ? Color.lerp(c, const Color(0xFFD9CDC2), 0.58)!.withValues(alpha: c.a)
      : c;
  _Fish fishOn(Canvas c) => _Fish(
    c,
    skin,
    seconds: seconds,
    unwell: unwell,
    effort: effort,
    beat: beat,
    gaze: gaze,
    joy: joy,
    droop: droop,
    wide: wide,
    cycle: cycle,
    blink: blink,
  );
  void draw(_Fish fish) {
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

  if (unwell || faces == null) {
    draw(fishOn(canvas));
    return;
  }

  // Draw the whole fish once, then lay it on the four parts of the spine,
  // each cut out and moved on its own.
  final recorder = ui.PictureRecorder();
  final fish = fishOn(Canvas(recorder));
  draw(fish);
  final picture = recorder.endRecording();

  final calm = fish._calm;
  final wave = fish.beat;
  final f = [
    for (final v in faces) v.abs() < 0.06 ? (v < 0 ? -0.06 : 0.06) : v,
  ];
  // Mid-turn, the head dips and the tail curls the other way: a C.
  double curl(int i, double by) => by * (1 - f[i].abs()) * f[i];
  // A part facing left sways the mirror way, so that all four facing left
  // are exactly the mirror image of all four facing right.
  final angle = [
    -0.03 * math.sin(wave) * calm * f[0] + curl(0, 0.45),
    0.05 * math.sin(wave - 0.7) * calm * f[1],
    0.09 * math.sin(wave - 1.4) * calm * f[2] + curl(2, -0.25),
    0.15 * math.sin(wave - 2.1) * calm * f[3] + curl(3, -0.5),
  ];

  // Where [local] lands when the part anchored at [from] (local) to [to]
  // (on the canvas) is turned by [a] and narrowed to [scale].
  Offset place(Offset from, Offset to, double scale, double a, Offset local) {
    final dx = (local.dx - from.dx) * scale, dy = local.dy - from.dy;
    return to +
        Offset(
          dx * math.cos(a) - dy * math.sin(a),
          dx * math.sin(a) + dy * math.cos(a),
        );
  }

  const head = 5.2, neck = -1.0, waist = -6.0;
  const middle = Offset(2, 0);
  final headAt = place(middle, middle, f[1], angle[1], const Offset(head, 0));
  final neckAt = place(middle, middle, f[1], angle[1], const Offset(neck, 0));
  final waistAt = place(
    const Offset(neck, 0),
    neckAt,
    f[2],
    angle[2],
    const Offset(waist, 0),
  );

  // Back to front, so the head ends up on top.
  void part(Offset from, Offset to, int i, double lo, double hi) {
    canvas.save();
    canvas.translate(to.dx, to.dy);
    canvas.rotate(angle[i]);
    canvas.scale(f[i], 1);
    canvas.translate(-from.dx, -from.dy);
    // A little over each edge, so the joints leave no gap.
    canvas.clipRect(Rect.fromLTRB(lo - 1.3, -40, hi + 1.3, 40));
    canvas.drawPicture(picture);
    canvas.restore();
  }

  part(const Offset(waist, 0), waistAt, 3, -60, waist);
  part(const Offset(neck, 0), neckAt, 2, waist, neck);
  part(middle, middle, 1, neck, head);
  part(const Offset(head, 0), headAt, 0, head, 60);
  picture.dispose();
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
  const _Frayed(this.path, this.tips);

  final Path path;
  final List<Offset> tips;
}

class _Fish {
  _Fish(
    this.canvas,
    this.skin, {
    required this.seconds,
    required this.unwell,
    this.effort = 0.5,
    double? beat,
    this.gaze = 0,
    this.joy = 0,
    this.droop = 0,
    this.wide = 0,
    this.cycle,
    this.blink,
  }) : beat = beat ?? seconds * (unwell ? 2 : 4.5);

  final Canvas canvas;
  final _Skin skin;
  final double seconds;
  final bool unwell;
  final double effort;
  final double gaze;
  final double joy, droop, wide;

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

  /// Draws the tail, swinging about [x]: a little up and down, and narrower
  /// as it turns side on at each end of its stroke.
  void _tail(double x, VoidCallback draw, {double swing = 1}) {
    final s = math.sin(beat);
    canvas.save();
    canvas.translate(x, 0);
    canvas.rotate(s * 0.07 * swing * _calm);
    canvas.scale(1 - 0.16 * _calm * s * s, 1);
    draw();
    canvas.restore();
  }

  /// Draws the little gill fin, paddling about [base].
  void _paddle(Offset base, VoidCallback draw) {
    canvas.save();
    canvas.translate(base.dx, base.dy);
    // Fanning wide when gliding, tucked in when it is swimming hard.
    final fan = 0.18 + 0.28 * (1 - math.min(1.0, effort));
    canvas.rotate(
      math.sin(_osc(unwell ? 1.6 : 5.2, 3) + 0.8) * (unwell ? 0.08 : fan),
    );
    canvas.translate(-base.dx, -base.dy);
    draw();
    canvas.restore();
  }

  /// Draws inside [clip] only.
  void _within(Path clip, VoidCallback draw) {
    canvas.save();
    canvas.clipPath(clip);
    draw();
    canvas.restore();
  }

  /// A smooth teardrop: round at the nose, narrowing to the tail.
  static Path _body({
    double nose = 10,
    double back = -7,
    double top = 5,
    double bottom = 5.2,
    double neck = 1.3,
  }) => Path()
    ..moveTo(nose, 0.3)
    ..cubicTo(nose, -top * 0.65, nose - 4, -top, nose - 8.5, -top)
    ..cubicTo(nose - 12.5, -top, back + 2, -neck - 1, back, -neck)
    ..quadraticBezierTo(back - 0.6, 0, back, neck)
    ..cubicTo(back + 2, neck + 1, nose - 12.5, bottom, nose - 8.5, bottom)
    ..cubicTo(nose - 4, bottom, nose, bottom * 0.7, nose, 0.3)
    ..close();

  /// A fin from its [edge] (open, from where it leaves the body round to
  /// where it rejoins it), drawn as one soft line through [teeth] ray tips.
  /// [dip] lets the skin between the tips sag in, unevenly; [strand] lets
  /// some tips trail further than others. The edge ripples by [ripple], and
  /// its far parts trail by [sway] behind each stroke of the tail, [lag]
  /// radians late.
  _Frayed _fray(
    Path edge,
    Offset root, {
    int teeth = 8,
    double dip = 0,
    double strand = 0,
    double ripple = 0,
    Offset sway = Offset.zero,
    double lag = 0,
    int seed = 0,
  }) {
    final line = edge.computeMetrics().first;
    final spacing = line.length / teeth;
    final count = teeth * 2;
    final tangents = [
      for (var j = 0; j <= count; j++)
        line.getTangentForOffset(line.length * j / count)!,
    ];
    var reach = 0.0;
    for (final t in tangents) {
      reach = math.max(reach, (t.position - root).distance);
    }
    if (reach < 0.01) reach = 1;
    final amount = unwell ? 0.0 : ripple;
    final points = <Offset>[];
    final tips = <Offset>[];
    for (var j = 0; j <= count; j++) {
      final at = tangents[j];
      var p = at.position;
      final dist = (at.position - root).distance;
      if (j > 0 && j < count) {
        var inward = Offset(-at.vector.dy, at.vector.dx);
        final toRoot = root - p;
        if (inward.dx * toRoot.dx + inward.dy * toRoot.dy < 0) {
          inward = -inward;
        }
        // Calm where the fin meets the body.
        final ends = (math.sin(math.pi * j / count) * 2.2).clamp(0.0, 1.0);
        final odd = _hash(j + seed * 31);
        if (j.isOdd) {
          // Mostly a slight sag; now and then a deeper split.
          p += inward * dip * spacing * (0.25 + 1.6 * odd * odd * odd) * ends;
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
              math.sin(_osc(3.4, 2) + j * 0.45 + seed);
        }
      }
      // The far parts of the fin trail behind each stroke.
      final f = dist / reach;
      p += sway * (_calm * f * f * math.sin(beat - lag - dist * 0.3));
      if (j > 0 && j < count && j.isEven) tips.add(p);
      points.add(p);
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < count; i++) {
      final before = points[math.max(0, i - 1)];
      final after = points[math.min(count, i + 2)];
      final a = points[i] + (points[i + 1] - before) / 6;
      final b = points[i + 1] - (after - points[i]) / 6;
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, points[i + 1].dx, points[i + 1].dy);
    }
    path.close();
    return _Frayed(path, tips);
  }

  /// A plain smooth fin; see [_fray].
  Path _fin(
    Path edge,
    Offset root, {
    double ripple = 0,
    Offset sway = Offset.zero,
    double lag = 0,
    int seed = 0,
  }) =>
      _fray(edge, root, ripple: ripple, sway: sway, lag: lag, seed: seed).path;

  /// A steady number from 0 to 1 for [i].
  static double _hash(int i) {
    final x = math.sin(i * 12.9898 + 78.233) * 43758.5453;
    return x - x.floorToDouble();
  }

  /// [path] again, shrunk toward [anchor], in [color].
  void _inset(Path path, Offset anchor, double by, Color color) {
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    canvas.scale(by);
    canvas.translate(-anchor.dx, -anchor.dy);
    canvas.drawPath(path, _paint(color));
    canvas.restore();
  }

  /// [path] in [rim], with itself a little smaller toward [anchor] in
  /// [fill] on top: a clean coloured edge.
  void _rimmed(Path path, Offset anchor, double by, Color rim, Color fill) {
    canvas.drawPath(path, _paint(rim));
    _inset(path, anchor, by, fill);
  }

  /// The lower part of [body] in a lighter [color].
  void _belly(Path body, Rect oval, Color color) =>
      _within(body, () => canvas.drawOval(oval, _paint(color)));

  /// Spots of [colors] over [body].
  void _spots(Path body, List<Color> colors) {
    if (colors.isEmpty) return;
    const spots = [
      (1.8, -3.4, 2.8, 2.0, 0.3),
      (-3.4, 1.2, 2.4, 1.7, -0.4),
      (6.2, -3.2, 1.8, 1.4, 0.5),
      (-6.0, -1.6, 1.6, 1.2, 0.2),
      (3.6, 2.8, 1.6, 1.2, -0.2),
      (-1.0, -4.6, 1.4, 1.0, 0.0),
    ];
    _within(body, () {
      for (var i = 0; i < spots.length; i++) {
        final (x, y, rx, ry, angle) = spots[i];
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(angle);
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: 2 * rx, height: 2 * ry),
          _paint(colors[i % colors.length]),
        );
        canvas.restore();
      }
    });
  }

  /// A band of [color] behind the head, bowing back toward the tail.
  void _cheek(Path body, double x, double reach, Color color) => _within(
    body,
    () => canvas.drawPath(
      Path()
        ..moveTo(x + 0.8, -reach)
        ..quadraticBezierTo(x - 2.2, 0, x + 0.8, reach)
        ..quadraticBezierTo(x - 0.8, 0, x + 0.8, -reach)
        ..close(),
      _paint(color),
    ),
  );

  /// Slim stripes from [root] out to each of [tips], pointed at both ends
  /// and widest past the middle, cut off at the edge of [fin].
  void _streaks(
    Path fin,
    Offset root,
    List<Offset> tips,
    double width,
    Color color,
  ) => _within(fin, () {
    final paint = _paint(color);
    for (final tip in tips) {
      final way = tip - root;
      if (way.distance < 0.01) continue;
      final side = Offset(-way.dy, way.dx) / way.distance * width;
      final middle = Offset.lerp(root, tip, 0.55)!;
      canvas.drawPath(
        Path()
          ..moveTo(root.dx, root.dy)
          ..quadraticBezierTo(
            middle.dx + side.dx,
            middle.dy + side.dy,
            tip.dx,
            tip.dy,
          )
          ..quadraticBezierTo(
            middle.dx - side.dx,
            middle.dy - side.dy,
            root.dx,
            root.dy,
          )
          ..close(),
        paint,
      );
    }
  });

  static final _scaleShapes = <double, Path>{};

  /// One scale: the crescent of its rim that shows past the one in front.
  static Path _scaleShape(double r) => _scaleShapes.putIfAbsent(
    r,
    () => Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r)),
      Path()..addOval(Rect.fromCircle(center: Offset(r * 0.5, 0), radius: r)),
    ),
  );

  /// Rows of overlapping scales over [body] between [from] and [to].
  void _scales(
    Path body, {
    required double from,
    required double to,
    required double top,
    required double bottom,
    required double size,
    required Color color,
  }) {
    final shape = _scaleShape(size);
    final step = size * 1.5, rise = size * 1.2;
    final paint = _paint(color);
    _within(body, () {
      var row = 0;
      for (var y = -top; y <= bottom; y += rise, row++) {
        for (var x = to - (row.isOdd ? step / 2 : 0); x >= from; x -= step) {
          canvas.save();
          canvas.translate(x, y);
          canvas.drawPath(shape, paint);
          canvas.restore();
        }
      }
    });
  }

  /// A white eye with a dark pupil looking forward, and a catchlight.
  void _eye(Offset at, {double size = 1.7}) {
    final ink = const Color(0xFF1B1726);
    final r = size * (1 + 0.22 * wide);
    // Blinks by squashing shut, droops when sleepy, and looks where it is
    // heading.
    final open = (1 - 0.5 * droop) * (1 - 0.88 * _blink);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    if (joy > 0) {
      // A blush under the happy eye.
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(-r * 0.5, r * 1.7),
          width: r * 2.1,
          height: r * 1.1,
        ),
        Paint()..color = const Color(0xFFFF6F91).withValues(alpha: 0.5 * joy),
      );
    }
    if (joy < 1) {
      canvas.save();
      canvas.scale(1, open);
      final fade = 1 - joy;
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: fade),
      );
      final pupil = Offset(r * 0.2, r * 0.26 * gaze);
      canvas.drawCircle(
        pupil,
        r * 0.62,
        Paint()..color = ink.withValues(alpha: fade),
      );
      canvas.drawCircle(
        pupil + Offset(r * 0.22, -r * 0.24),
        r * 0.2,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: fade),
      );
      canvas.restore();
    }
    if (joy > 0) {
      // Squeezed shut with delight: an upward arc, like ^.
      canvas.drawPath(
        Path()
          ..moveTo(-r * 1.0, r * 0.45)
          ..quadraticBezierTo(0, -r * 1.25, r * 1.0, r * 0.45),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = r * 0.5
          ..color = ink.withValues(alpha: joy),
      );
    }
    canvas.restore();
  }

  void goldfish(_Gold gold, {bool glint = false}) {
    const top = 5.0, bottom = 5.2;
    final spread = unwell ? 4.5 : 7.5;

    // A flowing tail of two lobes, lighter in the middle.
    _tail(-6.4, () {
      const root = Offset(1, 0);
      final tail = _fin(
        Path()
          ..moveTo(2, -1.5)
          ..cubicTo(-2, -3, -6, -spread - 0.5, -11.5, -spread)
          ..cubicTo(-9, -spread * 0.6, -8.4, -1.6, -9.4, 0)
          ..cubicTo(-8.4, 1.6, -9, spread * 0.6, -11.5, spread)
          ..cubicTo(-6, spread + 0.5, -2, 3, 2, 1.5),
        root,
        ripple: 0.3,
        sway: const Offset(0, 1.2),
        lag: 0.5,
        seed: 1,
      );
      canvas.drawPath(tail, _paint(gold.fin));
      _inset(tail, root, 0.6, gold.inner);
    });
    // Back fin, and the one underneath.
    canvas.drawPath(
      _fin(
        Path()
          ..moveTo(-4.4, -2.2)
          ..cubicTo(
            -4.6,
            -top - 3.5,
            1.5,
            -top - (unwell ? 2.5 : 4.6),
            4.5,
            -3.8,
          ),
        const Offset(0.4, -2),
        ripple: 0.2,
        sway: const Offset(0.7, 0.2),
        lag: 1.2,
        seed: 2,
      ),
      _paint(gold.fin),
    );
    canvas.drawPath(
      _fin(
        Path()
          ..moveTo(-0.5, 4.2)
          ..cubicTo(-1.5, bottom + 3.5, -4.5, bottom + 4, -5.8, bottom + 2.6)
          ..cubicTo(-4.6, bottom + 1.2, -3.8, 4.2, -3.4, 2.8),
        const Offset(-1.6, 3.2),
        ripple: 0.18,
        sway: const Offset(0.6, -0.1),
        lag: 1.6,
        seed: 3,
      ),
      _paint(gold.fin),
    );

    final body = _body(top: top, bottom: bottom);
    canvas.drawPath(body, _paint(gold.body));
    _belly(body, const Rect.fromLTRB(-8, 0.6, 12, 9), gold.belly);
    _spots(body, gold.spots);
    _cheek(body, 3.6, 4.8, gold.cheek);
    if (glint) _glint(body, seconds);
    // The little fin by the gill.
    _paddle(const Offset(3, 1.6), () {
      canvas.drawPath(
        Path()
          ..moveTo(3, 1.6)
          ..cubicTo(1.2, 2.6, -1.2, 4, -1.6, 5)
          ..cubicTo(0.6, 4.8, 2.6, 3.6, 3, 1.6)
          ..close(),
        _paint(gold.inner),
      );
    });
    _eye(const Offset(6.3, -1.4));
  }

  /// A soft band of light that slides along [body] every few seconds, and a
  /// sparkle after it.
  void _glint(Path body, double seconds) {
    final turn = seconds % 3.6 / 3.6;
    if (turn < 0.45) {
      final x = -10 + turn / 0.45 * 23;
      final band = Rect.fromLTRB(x - 3.5, -7, x + 3.5, 7);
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
    const at = Offset(1.5, -5.6);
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

  /// Bright orange with three white bands edged in black, and round fins
  /// tipped in black.
  void clownfish(_Clown c) {
    _tail(-6.4, () {
      final tail = _fin(
        Path()
          ..moveTo(2, -1.6)
          ..cubicTo(-3, -6.2, -8.6, -6, -8.6, 0)
          ..cubicTo(-8.6, 6, -3, 6.2, 2, 1.6),
        const Offset(1, 0),
        ripple: 0.2,
        sway: const Offset(0, 0.8),
        lag: 0.5,
        seed: 5,
      );
      _rimmed(tail, Offset.zero, 0.82, c.rim, c.fin);
    });
    _rimmed(
      _fin(
        Path()
          ..moveTo(-4.3, -2.4)
          ..cubicTo(-4.4, -8.2, -1, -8.2, 0.4, -6)
          ..cubicTo(1.6, -8.6, 4.6, -8.2, 5.6, -3.8),
        const Offset(0.6, -2.4),
        ripple: 0.14,
        sway: const Offset(0.5, 0.15),
        lag: 1.2,
        seed: 6,
      ),
      const Offset(0.3, -4.4),
      0.8,
      c.rim,
      c.fin,
    );
    _rimmed(
      _fin(
        Path()
          ..moveTo(-3.8, 2.8)
          ..cubicTo(-4.8, 8, -1.2, 8.6, 1.2, 4.8),
        const Offset(-1.4, 3.4),
        ripple: 0.12,
        sway: const Offset(0.45, 0),
        lag: 1.6,
        seed: 7,
      ),
      const Offset(-1.6, 4.8),
      0.78,
      c.rim,
      c.fin,
    );

    final body = _body(top: 5.5, bottom: 5.7);
    canvas.drawPath(body, _paint(c.body));
    _belly(body, const Rect.fromLTRB(-8, 1.6, 12, 10), c.belly);
    final face = c.face;
    if (face != null) {
      _within(
        body,
        () =>
            canvas.drawRect(const Rect.fromLTRB(4.4, -8, 12, 8), _paint(face)),
      );
    }
    _within(body, () {
      for (final (x, width, bulge) in const [
        (4.6, 2.4, 1.5),
        (-1.2, 2.7, 2.2),
        (-6.2, 1.7, 0.8),
      ].take(c.bands)) {
        Path band(double grow) => Path()
          ..moveTo(x + grow, -7)
          ..quadraticBezierTo(x + grow + bulge, 0, x + grow, 7)
          ..lineTo(x - width - grow, 7)
          ..quadraticBezierTo(x - width - grow + bulge, 0, x - width - grow, -7)
          ..close();
        canvas.drawPath(band(0.65), _paint(c.rim));
        canvas.drawPath(band(0), _paint(c.band));
      }
    });
    _paddle(const Offset(1.6, 1.8), () {
      _rimmed(
        Path()
          ..moveTo(1.6, 1.8)
          ..cubicTo(-0.4, 2.4, -2.4, 4, -2, 5.2)
          ..cubicTo(0, 5, 1.6, 3.8, 1.6, 1.8)
          ..close(),
        const Offset(1.4, 2),
        0.72,
        c.rim,
        c.fin,
      );
    });
    _eye(const Offset(7, -1.4), size: 1.6);
  }

  /// Royal blue with a black sweep along its side, fins edged in black and
  /// a yellow tail.
  void blueTang(_Tang t) {
    const top = 6.3, bottom = 6.1;
    _tail(-7.2, () {
      final tail = _fin(
        Path()
          ..moveTo(2, -1.2)
          ..cubicTo(-2, -2.6, -4.2, -5.2, -6.8, -6.2)
          ..quadraticBezierTo(-4.8, 0, -6.8, 6.2)
          ..cubicTo(-4.2, 5.2, -2, 2.6, 2, 1.2),
        const Offset(1, 0),
        ripple: 0.22,
        sway: const Offset(0, 0.8),
        lag: 0.5,
        seed: 9,
      );
      canvas.drawPath(tail, _paint(t.tail));
      // A band along its top and bottom edges.
      _within(tail, () {
        for (final s in const [-1.0, 1.0]) {
          canvas.drawPath(
            Path()
              ..moveTo(0.5, 1.5 * s)
              ..cubicTo(-2, 2.9 * s, -4.2, 5.6 * s, -7.6, 7 * s)
              ..lineTo(-7.6, 4.9 * s)
              ..cubicTo(-4.8, 4.3 * s, -2.6, 2.5 * s, 0.5, 1.1 * s)
              ..close(),
            _paint(t.tailEdge),
          );
        }
      });
    });
    _rimmed(
      _fin(
        Path()
          ..moveTo(-6, -1.6)
          ..cubicTo(-4.5, -top - 2.6, 3.5, -top - 2.8, 7.2, -3.2),
        const Offset(0.5, -2),
        ripple: 0.14,
        sway: const Offset(0.5, 0.15),
        lag: 1.2,
        seed: 10,
      ),
      const Offset(0.5, -3),
      0.86,
      t.rim,
      t.fin,
    );
    _rimmed(
      _fin(
        Path()
          ..moveTo(-6, 1.6)
          ..cubicTo(-4.5, bottom + 2.4, 3, bottom + 2.4, 6.2, 3.6),
        const Offset(0, 2),
        ripple: 0.14,
        sway: const Offset(0.5, -0.15),
        lag: 1.6,
        seed: 11,
      ),
      const Offset(0, 3),
      0.86,
      t.rim,
      t.fin,
    );

    final body = _body(nose: 10.5, back: -7.5, top: top, bottom: bottom);
    canvas.drawPath(body, _paint(t.body));
    _belly(body, const Rect.fromLTRB(-6, 1.4, 14, 10), t.belly);
    _within(body, () {
      // The dark sweep, and the spine before the tail.
      canvas.drawPath(
        Path()
          ..moveTo(6.4, -3)
          ..cubicTo(2.4, -6.6, -4, -5.6, -8.4, -1)
          ..cubicTo(-5.4, -2, -3.8, -1.2, -3.2, 0.4)
          ..cubicTo(-2.6, 2.6, 0.6, 2.9, 1.6, 1.1)
          ..cubicTo(2.6, -0.6, 3.8, -1.9, 6.4, -3)
          ..close(),
        _paint(t.mark),
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(-6.1, 0.2), width: 2.4, height: 1),
        _paint(t.spine),
      );
    });
    _paddle(const Offset(2.8, 1.6), () {
      canvas.drawPath(
        Path()
          ..moveTo(2.8, 1.6)
          ..cubicTo(0.8, 2.2, -1.6, 3.6, -1.6, 4.8)
          ..cubicTo(0.6, 4.6, 2.4, 3.6, 2.8, 1.6)
          ..close(),
        _paint(t.side),
      );
    });
    _eye(const Offset(7.4, -1.5), size: 1.6);
  }

  /// A halfmoon betta: a body, and fins that open into almost a full circle
  /// behind it, flames running out from the body into a deeper edge, the
  /// edges trailing in uneven strands.
  void betta(_Betta b) {
    final w = unwell ? 0.0 : math.sin(_osc(2.2, 1)) * 1.0;
    final d = unwell ? 3.5 : 0.0;

    // Darker rays, flames reaching out from the body, and the body's colour
    // where the fin meets it.
    void flare(_Frayed fin, Offset root, double base, int seed) {
      canvas.drawPath(fin.path, _paint(b.outer));
      _streaks(fin.path, root, fin.tips, 0.22, b.ray);
      _inset(fin.path, root, 0.5, b.flame);
      _streaks(
        fin.path,
        root,
        [
          for (var i = 0; i < fin.tips.length; i++)
            Offset.lerp(root, fin.tips[i], 0.62 + 0.26 * _hash(i + seed * 17))!,
        ],
        1.3,
        b.flame,
      );
      _inset(fin.path, root, base, b.body);
    }

    // The great round tail, behind everything.
    _tail(-4.4, swing: 0.7, () {
      const root = Offset(1, 0);
      const r = 11.5;
      const k = r * 0.552;
      flare(
        _fray(
          Path()
            ..moveTo(2, -1.6)
            ..cubicTo(1, -5, 0, -9 + d, -1, -r + w + d)
            ..cubicTo(-1 - k, -r + w + d, -1 - r, -k + w, -1 - r, w)
            ..cubicTo(-1 - r, k + w, -1 - k, r + w, -1, r + w)
            ..cubicTo(0, 9, 1, 5, 2, 1.6),
          root,
          teeth: 26,
          dip: 0.16,
          strand: 0.16,
          ripple: 0.35,
          sway: const Offset(0, 0.9),
          lag: 0.4,
          seed: 13,
        ),
        root,
        0.32,
        13,
      );
    });
    // The back fin sweeping up and back, and the long one beneath.
    const backRoot = Offset(0.4, -2);
    flare(
      _fray(
        Path()
          ..moveTo(3.4, -2.8)
          ..cubicTo(1, -9 + d, -4, -12.5 + d, -9, -11 + w + d)
          ..cubicTo(-8, -7, -6, -3.5, -3.6, -1.6),
        backRoot,
        teeth: 14,
        dip: 0.16,
        strand: 0.14,
        ripple: 0.28,
        sway: const Offset(0.8, 0.2),
        lag: 1.1,
        seed: 14,
      ),
      backRoot,
      0.3,
      14,
    );
    const underRoot = Offset(0, 2);
    flare(
      _fray(
        Path()
          ..moveTo(3, 2.8)
          ..cubicTo(1.5, 8.5, -3, 12.5, -9, 11.5 - w)
          ..cubicTo(-7.5, 7.5, -5.5, 4, -3.6, 1.6),
        underRoot,
        teeth: 14,
        dip: 0.16,
        strand: 0.14,
        ripple: 0.28,
        sway: const Offset(0.8, -0.2),
        lag: 1.5,
        seed: 15,
      ),
      underRoot,
      0.3,
      15,
    );
    // A slim streamer hanging below the head.
    final s = math.sin(beat - 1) * 0.8 * _calm;
    canvas.drawPath(
      Path()
        ..moveTo(4.4, 2.6)
        ..cubicTo(
          3.8 + s * 0.5,
          6 + w * 0.3,
          2.2 + s * 0.5,
          8.6,
          0.4 + s,
          9.8 + w * 0.5,
        )
        ..cubicTo(1.6 + s * 0.5, 7.6, 2.8, 5, 3, 2.8)
        ..close(),
      _paint(b.outer),
    );

    final body = _body(nose: 9.5, back: -5.6, top: 3.8, bottom: 3.8);
    canvas.drawPath(body, _paint(b.body));
    _belly(body, const Rect.fromLTRB(-6, 0.8, 12, 6.5), b.belly);
    _scales(
      body,
      from: -5.6,
      to: 3.2,
      top: 3.8,
      bottom: 3.8,
      size: 0.95,
      color: b.scale,
    );
    _cheek(body, 4.2, 3.6, b.scale);
    // The little fin by the gill.
    _paddle(const Offset(3, 1.4), () {
      canvas.drawPath(
        Path()
          ..moveTo(3, 1.4)
          ..cubicTo(1, 2.4, -1, 4, -1, 5.2)
          ..cubicTo(1.2, 4.8, 2.8, 3.4, 3, 1.4)
          ..close(),
        _paint(b.flame),
      );
    });
    _eye(const Offset(6.6, -0.8), size: 1.35);
  }
}
