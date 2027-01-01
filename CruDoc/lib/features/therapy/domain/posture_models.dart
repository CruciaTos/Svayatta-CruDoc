import 'dart:math' as math;

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_photos_models.dart';

/// Body points on a posture photo, and what is measured from them.
///
/// Everything here is plain geometry on the photo: the same points always
/// give the same angles. A photo shows how someone stood at that moment, so
/// a finding is something to look at, never a diagnosis.

/// Which way the patient was photographed.
enum PostureView {
  front(PhysioPhotoSlot.anterior, 'Front'),
  back(PhysioPhotoSlot.posterior, 'Back'),
  leftSide(PhysioPhotoSlot.lateralLeft, 'Left side'),
  rightSide(PhysioPhotoSlot.lateralRight, 'Right side');

  const PostureView(this.slot, this.label);

  /// Where the photo is kept in the patient's photo set.
  final PhysioPhotoSlot slot;
  final String label;

  bool get side => this == leftSide || this == rightSide;

  List<PosturePart> get parts => side ? _sideParts : _frontParts;

  /// Points joined by a line.
  List<(PosturePart, PosturePart)> get bones => side ? _sideBones : _frontBones;

  static PostureView? ofSlot(String name) =>
      values.where((v) => v.slot.name == name).firstOrNull;
}

/// One body point. Left and right are the patient's own.
enum PosturePart {
  earL('Left ear'),
  earR('Right ear'),
  shoulderL('Left shoulder'),
  shoulderR('Right shoulder'),
  hipL('Left hip'),
  hipR('Right hip'),
  kneeL('Left knee'),
  kneeR('Right knee'),
  ankleL('Left ankle'),
  ankleR('Right ankle'),

  // From the side there is one of each.
  ear('Ear'),

  /// The bony bump at the base of the neck. No detector finds it.
  c7('Base of the neck (C7)'),
  shoulder('Shoulder'),
  hip('Hip'),
  knee('Knee'),
  ankle('Ankle');

  const PosturePart(this.label);
  final String label;

  static PosturePart? fromName(String n) =>
      values.where((p) => p.name == n).firstOrNull;
}

const _frontParts = [
  PosturePart.earL,
  PosturePart.earR,
  PosturePart.shoulderL,
  PosturePart.shoulderR,
  PosturePart.hipL,
  PosturePart.hipR,
  PosturePart.kneeL,
  PosturePart.kneeR,
  PosturePart.ankleL,
  PosturePart.ankleR,
];

const _sideParts = [
  PosturePart.ear,
  PosturePart.c7,
  PosturePart.shoulder,
  PosturePart.hip,
  PosturePart.knee,
  PosturePart.ankle,
];

const _frontBones = [
  (PosturePart.earL, PosturePart.earR),
  (PosturePart.shoulderL, PosturePart.shoulderR),
  (PosturePart.shoulderL, PosturePart.hipL),
  (PosturePart.shoulderR, PosturePart.hipR),
  (PosturePart.hipL, PosturePart.hipR),
  (PosturePart.hipL, PosturePart.kneeL),
  (PosturePart.hipR, PosturePart.kneeR),
  (PosturePart.kneeL, PosturePart.ankleL),
  (PosturePart.kneeR, PosturePart.ankleR),
];

const _sideBones = [
  (PosturePart.ear, PosturePart.c7),
  (PosturePart.c7, PosturePart.shoulder),
  (PosturePart.shoulder, PosturePart.hip),
  (PosturePart.hip, PosturePart.knee),
  (PosturePart.knee, PosturePart.ankle),
];

/// A place on the photo, 0 to 1 across and down.
class PosturePoint {
  const PosturePoint(this.x, this.y, {this.sure = true});

  final double x;
  final double y;

  /// Found clearly, or put there by the physio. Nothing is measured from a
  /// point that is only a guess.
  final bool sure;

  PosturePoint moved(double x, double y) => PosturePoint(
    x.clamp(0.0, 1.0).toDouble(),
    y.clamp(0.0, 1.0).toDouble(),
  );
}

/// The points on one photo.
class PostureReading {
  const PostureReading({
    required this.view,
    required this.points,
    required this.width,
    required this.height,
    this.tilt = 0,
    this.facing = 1,
    this.at,
  });

  final PostureView view;
  final Map<PosturePart, PosturePoint> points;

  /// The photo's size, so angles are true whatever its shape.
  final double width;
  final double height;

  /// How far the camera was turned, in degrees: what is level in the room
  /// runs down to the right by this much on the photo.
  final double tilt;

  /// From the side: 1 when the patient faces the right of the photo, -1 left.
  final int facing;

  /// When the physio saved it.
  final DateTime? at;

  PostureReading copyWith({
    Map<PosturePart, PosturePoint>? points,
    double? tilt,
    DateTime? at,
  }) => PostureReading(
    view: view,
    points: points ?? this.points,
    width: width,
    height: height,
    tilt: tilt ?? this.tilt,
    facing: facing,
    at: at ?? this.at,
  );

  /// Points still only guessed.
  List<PosturePart> get unsure => [
    for (final p in view.parts)
      if (!(points[p]?.sure ?? false)) p,
  ];

  /// Points standing where a person usually is, all still to be placed: for
  /// a device with no detector, or a photo it could not read.
  factory PostureReading.blank(PostureView view, double width, double height) {
    PosturePoint at(double x, double y) => PosturePoint(x, y, sure: false);
    // On a front photo the patient's right is on the left.
    final l = view == PostureView.back ? -1.0 : 1.0;
    final f = view == PostureView.leftSide ? -1.0 : 1.0;
    return PostureReading(
      view: view,
      width: width,
      height: height,
      facing: f.toInt(),
      points: view.side
          ? {
              PosturePart.ear: at(0.5 + f * 0.03, 0.13),
              PosturePart.c7: at(0.5 - f * 0.05, 0.2),
              PosturePart.shoulder: at(0.5, 0.25),
              PosturePart.hip: at(0.5, 0.52),
              PosturePart.knee: at(0.5, 0.72),
              PosturePart.ankle: at(0.5, 0.92),
            }
          : {
              PosturePart.earL: at(0.5 + l * 0.05, 0.12),
              PosturePart.earR: at(0.5 - l * 0.05, 0.12),
              PosturePart.shoulderL: at(0.5 + l * 0.13, 0.24),
              PosturePart.shoulderR: at(0.5 - l * 0.13, 0.24),
              PosturePart.hipL: at(0.5 + l * 0.08, 0.52),
              PosturePart.hipR: at(0.5 - l * 0.08, 0.52),
              PosturePart.kneeL: at(0.5 + l * 0.08, 0.72),
              PosturePart.kneeR: at(0.5 - l * 0.08, 0.72),
              PosturePart.ankleL: at(0.5 + l * 0.08, 0.92),
              PosturePart.ankleR: at(0.5 - l * 0.08, 0.92),
            },
    );
  }

  Map<String, dynamic> toMap() => {
    'w': width,
    'h': height,
    'tilt': tilt,
    'facing': facing,
    'at': (at ?? DateTime.now()).millisecondsSinceEpoch,
    'points': {
      for (final e in points.entries)
        e.key.name: {'x': e.value.x, 'y': e.value.y, 'sure': e.value.sure},
    },
  };

  static PostureReading? fromMap(PostureView view, Object? raw) {
    if (raw is! Map) return null;
    final w = raw['w'], h = raw['h'], pts = raw['points'];
    if (w is! num || h is! num || w <= 0 || h <= 0 || pts is! Map) return null;
    final points = <PosturePart, PosturePoint>{};
    for (final e in pts.entries) {
      final part = PosturePart.fromName('${e.key}');
      final v = e.value;
      if (part == null || !view.parts.contains(part) || v is! Map) continue;
      final x = v['x'], y = v['y'];
      if (x is! num || y is! num) continue;
      points[part] = PosturePoint(
        x.toDouble(),
        y.toDouble(),
        sure: v['sure'] == true,
      );
    }
    final at = raw['at'];
    return PostureReading(
      view: view,
      points: points,
      width: w.toDouble(),
      height: h.toDouble(),
      tilt: raw['tilt'] is num ? (raw['tilt'] as num).toDouble() : 0,
      facing: raw['facing'] == -1 ? -1 : 1,
      at: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : null,
    );
  }
}

/// What is measured, and from how many degrees it is pointed out.
///
/// These are starting limits, wide enough that a small slip in placing a
/// point says nothing. They are listed for review with the other rules in
/// docs/physio_safety_rules.md.
enum PostureMeasureKind {
  headTilt('Head tilt', 4, 'Front, back', 'the line between the ears'),
  shoulders(
    'Shoulder level',
    3,
    'Front, back',
    'the line between the shoulders',
  ),
  pelvis('Hip level', 3, 'Front, back', 'the line between the hips'),
  trunkSide(
    'Trunk lean',
    3,
    'Front, back',
    'the middle of the shoulders over the middle of the hips',
  ),
  kneeFront('Knee line', 6, 'Front, back', 'hip, knee and ankle'),
  headForward(
    'Head forward angle',
    46,
    'Side',
    'the base of the neck (C7) to the ear, against level',
  ),
  trunkFore('Trunk forward or back', 6, 'Side', 'the shoulder over the hip'),
  kneeSide(
    'Knee from the side',
    6,
    'Side',
    'hip, knee and ankle, bending backwards',
  );

  const PostureMeasureKind(this.label, this.limit, this.views, this.from);

  final String label;
  final double limit;

  /// For the review page.
  final String views;
  final String from;

  /// "3° or more". A small head forward angle is the one that counts.
  String get rule =>
      this == headForward ? 'below ${limit.round()}°' : '${limit.round()}° or more';
}

/// One angle on one photo.
class PostureMeasure {
  const PostureMeasure({
    required this.kind,
    required this.degrees,
    required this.text,
    this.finding,
    this.side,
  });

  final PostureMeasureKind kind;

  /// Without a sign; [text] says which way.
  final double degrees;

  /// "Right shoulder higher".
  final String text;

  /// Set when it is past the limit: what an opinion rule can ask for.
  final String? finding;

  /// 'left' or 'right' for a leg.
  final String? side;

  String get label => side == null ? kind.label : '${kind.label}, $side';

  String get value => '${degrees.round()}°';

  bool get noted => finding != null;

  /// The points it is measured from. The first and last of two or three are
  /// joined through the middle one.
  List<PosturePart> get parts => switch (kind) {
    PostureMeasureKind.headTilt => const [PosturePart.earL, PosturePart.earR],
    PostureMeasureKind.shoulders => const [
      PosturePart.shoulderL,
      PosturePart.shoulderR,
    ],
    PostureMeasureKind.pelvis => const [PosturePart.hipL, PosturePart.hipR],
    PostureMeasureKind.trunkSide => const [
      PosturePart.shoulderL,
      PosturePart.shoulderR,
      PosturePart.hipL,
      PosturePart.hipR,
    ],
    PostureMeasureKind.kneeFront =>
      side == 'left'
          ? const [PosturePart.hipL, PosturePart.kneeL, PosturePart.ankleL]
          : const [PosturePart.hipR, PosturePart.kneeR, PosturePart.ankleR],
    PostureMeasureKind.headForward => const [PosturePart.c7, PosturePart.ear],
    PostureMeasureKind.trunkFore => const [
      PosturePart.hip,
      PosturePart.shoulder,
    ],
    PostureMeasureKind.kneeSide => const [
      PosturePart.hip,
      PosturePart.knee,
      PosturePart.ankle,
    ],
  };

  /// "Right shoulder higher (4°)", "Knee line, left: inwards (8°)".
  String get line => side == null
      ? '$text ($value)'
      : '$label: ${text.toLowerCase()} ($value)';
}

/// Findings an opinion rule can name.
const Set<String> kPostureFindings = {
  'head-tilt',
  'shoulders',
  'pelvis',
  'trunk-side',
  'knee-in',
  'knee-out',
  'forward-head',
  'trunk-forward',
  'trunk-back',
  'knee-back',
};

double _deg(double rad) => rad * 180 / math.pi;

/// Every angle the sure points of [r] allow.
List<PostureMeasure> postureMeasures(PostureReading r) =>
    r.view.side ? _side(r) : _front(r);

math.Point<double>? _at(PostureReading r, PosturePart p) {
  final v = r.points[p];
  return v == null || !v.sure
      ? null
      : math.Point(v.x * r.width, v.y * r.height);
}

math.Point<double> _mid(math.Point<double> a, math.Point<double> b) =>
    math.Point((a.x + b.x) / 2, (a.y + b.y) / 2);

/// How far [a]-[b]-[c] is from straight.
double _bend(
  math.Point<double> a,
  math.Point<double> b,
  math.Point<double> c,
) {
  final u = a - b, v = c - b;
  final d = u.magnitude * v.magnitude;
  if (d == 0) return 0;
  final cos = ((u.x * v.x + u.y * v.y) / d).clamp(-1.0, 1.0).toDouble();
  return 180 - _deg(math.acos(cos));
}

/// Where the line [a]-[c] is, across, at the height of [b].
double _lineX(
  math.Point<double> a,
  math.Point<double> b,
  math.Point<double> c,
) => c.y == a.y ? a.x : a.x + (c.x - a.x) * (b.y - a.y) / (c.y - a.y);

List<PostureMeasure> _front(PostureReading r) {
  final out = <PostureMeasure>[];

  void level(
    PostureMeasureKind kind,
    PosturePart left,
    PosturePart right,
    String finding,
    String Function(String side) say,
  ) {
    final l = _at(r, left), rt = _at(r, right);
    if (l == null || rt == null || l.x == rt.x) return;
    // From the point on the left of the photo to the one on its right.
    final leftFirst = l.x < rt.x;
    final a = leftFirst ? l : rt, b = leftFirst ? rt : l;
    final d = _deg(math.atan2(b.y - a.y, b.x - a.x)) - r.tilt;
    // Down to the right: the one on the left of the photo is higher.
    final higher = (d > 0) == leftFirst ? 'left' : 'right';
    out.add(
      PostureMeasure(
        kind: kind,
        degrees: d.abs(),
        text: d.abs() < 0.5 ? 'Level' : say(higher),
        finding: d.abs() >= kind.limit ? finding : null,
      ),
    );
  }

  String other(String s) => s == 'left' ? 'right' : 'left';
  level(
    PostureMeasureKind.headTilt,
    PosturePart.earL,
    PosturePart.earR,
    'head-tilt',
    (s) => 'Tilted to the ${other(s)}',
  );
  level(
    PostureMeasureKind.shoulders,
    PosturePart.shoulderL,
    PosturePart.shoulderR,
    'shoulders',
    (s) => '${s == 'left' ? 'Left' : 'Right'} shoulder higher',
  );
  level(
    PostureMeasureKind.pelvis,
    PosturePart.hipL,
    PosturePart.hipR,
    'pelvis',
    (s) => '${s == 'left' ? 'Left' : 'Right'} hip higher',
  );

  final sl = _at(r, PosturePart.shoulderL), sr = _at(r, PosturePart.shoulderR);
  final hl = _at(r, PosturePart.hipL), hr = _at(r, PosturePart.hipR);
  if (sl != null && sr != null && hl != null && hr != null) {
    final top = _mid(sl, sr), base = _mid(hl, hr);
    final d = _deg(math.atan2(top.x - base.x, base.y - top.y)) - r.tilt;
    // Leaning towards the side of the photo that shoulder is on.
    final toLeft = (d > 0) == (sl.x > sr.x);
    out.add(
      PostureMeasure(
        kind: PostureMeasureKind.trunkSide,
        degrees: d.abs(),
        text: d.abs() < 0.5
            ? 'Upright'
            : 'Leaning to the ${toLeft ? 'left' : 'right'}',
        finding: d.abs() >= PostureMeasureKind.trunkSide.limit
            ? 'trunk-side'
            : null,
      ),
    );
  }

  // Inwards needs the middle of the body, so both hips.
  if (hl != null && hr != null) {
    final middle = _mid(hl, hr).x;
    for (final (side, h, k, a) in [
      ('left', hl, PosturePart.kneeL, PosturePart.ankleL),
      ('right', hr, PosturePart.kneeR, PosturePart.ankleR),
    ]) {
      final knee = _at(r, k), ankle = _at(r, a);
      if (knee == null || ankle == null) continue;
      final d = _bend(h, knee, ankle);
      final off = knee.x - _lineX(h, knee, ankle);
      final inwards = off * (middle - h.x) > 0;
      out.add(
        PostureMeasure(
          kind: PostureMeasureKind.kneeFront,
          side: side,
          degrees: d,
          text: d < 1 ? 'Straight' : (inwards ? 'Inwards' : 'Outwards'),
          finding: d >= PostureMeasureKind.kneeFront.limit
              ? (inwards ? 'knee-in' : 'knee-out')
              : null,
        ),
      );
    }
  }
  return out;
}

List<PostureMeasure> _side(PostureReading r) {
  final out = <PostureMeasure>[];
  final f = r.facing;
  final ear = _at(r, PosturePart.ear), c7 = _at(r, PosturePart.c7);
  if (ear != null && c7 != null) {
    // The craniovertebral angle: smaller is further forward.
    final d =
        _deg(math.atan2(c7.y - ear.y, f * (ear.x - c7.x))) + f * r.tilt;
    if (d > 0 && d < 120) {
      final noted = d < PostureMeasureKind.headForward.limit;
      out.add(
        PostureMeasure(
          kind: PostureMeasureKind.headForward,
          degrees: d,
          text: noted ? 'Head carried forward' : 'Head over the shoulders',
          finding: noted ? 'forward-head' : null,
        ),
      );
    }
  }
  final sh = _at(r, PosturePart.shoulder), hip = _at(r, PosturePart.hip);
  if (sh != null && hip != null) {
    final d =
        f * (_deg(math.atan2(sh.x - hip.x, hip.y - sh.y)) - r.tilt);
    out.add(
      PostureMeasure(
        kind: PostureMeasureKind.trunkFore,
        degrees: d.abs(),
        text: d.abs() < 0.5
            ? 'Upright'
            : d > 0
            ? 'Leaning forward'
            : 'Leaning back',
        finding: d.abs() < PostureMeasureKind.trunkFore.limit
            ? null
            : d > 0
            ? 'trunk-forward'
            : 'trunk-back',
      ),
    );
  }
  final knee = _at(r, PosturePart.knee), ankle = _at(r, PosturePart.ankle);
  if (hip != null && knee != null && ankle != null) {
    final d = _bend(hip, knee, ankle);
    final back = f * (knee.x - _lineX(hip, knee, ankle)) < 0;
    out.add(
      PostureMeasure(
        kind: PostureMeasureKind.kneeSide,
        side: r.view == PostureView.leftSide ? 'left' : 'right',
        degrees: d,
        text: d < 1
            ? 'Straight'
            : back
            ? 'Bending backwards'
            : 'Bent',
        // A bent knee is often only how they stood.
        finding: back && d >= PostureMeasureKind.kneeSide.limit
            ? 'knee-back'
            : null,
      ),
    );
  }
  return out;
}

/// Key in a photo set's data: `{slot: reading}`. It lives with the photos,
/// so deleting the set deletes it too.
const kPostureKey = 'posture';

/// The saved readings of a photo set.
List<PostureReading> postureReadings(DentalRecord set) {
  final all = set.data[kPostureKey];
  return [
    if (all is Map)
      for (final v in PostureView.values)
        ?PostureReading.fromMap(v, all[v.slot.name]),
  ];
}

/// [data] with the reading of [slot] set, or taken out when null.
Map<String, dynamic> withPosture(
  Map<String, dynamic> data,
  String slot,
  PostureReading? reading,
) {
  final all = data[kPostureKey];
  if (reading == null && (all is! Map || !all.containsKey(slot))) return data;
  final next = {if (all is Map) ...Map<String, dynamic>.from(all)};
  if (reading == null) {
    next.remove(slot);
  } else {
    next[slot] = reading.toMap();
  }
  return {...data, kPostureKey: next};
}

/// The newest reading of each view in [sets].
Map<PostureView, PostureReading> latestPosture(Iterable<DentalRecord> sets) =>
    _firstOfEach(
      [...sets]..sort((a, b) => b.recordedAt.compareTo(a.recordedAt)),
    );

/// The oldest reading of each view in [sets].
Map<PostureView, PostureReading> firstPosture(Iterable<DentalRecord> sets) =>
    _firstOfEach(
      [...sets]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt)),
    );

Map<PostureView, PostureReading> _firstOfEach(Iterable<DentalRecord> sets) {
  final out = <PostureView, PostureReading>{};
  for (final s in sets) {
    for (final r in postureReadings(s)) {
      out.putIfAbsent(r.view, () => r);
    }
  }
  return out;
}

/// What stood out in [before] or stands out in [now], and moved by at least 2°
/// between them. It says what was measured, not whether it is better.
List<String> postureChanges(
  Map<PostureView, PostureReading> before,
  Map<PostureView, PostureReading> now,
) => [
  for (final v in PostureView.values)
    if ((before[v], now[v]) case (final b?, final n?))
      for (final m in postureMeasures(n))
        for (final old in postureMeasures(b))
          if (old.kind == m.kind &&
              old.side == m.side &&
              (old.noted || m.noted) &&
              ((old.degrees - m.degrees).abs() >= 2 || old.text != m.text))
            '${v.label}. ${m.label}: ${old.text.toLowerCase()} (${old.value}), '
                'now ${m.text.toLowerCase()} (${m.value})',
];

/// "Right shoulder higher (4°)": what [readings] point out, once each.
List<String> postureNotes(Iterable<PostureReading> readings) => {
  for (final r in readings)
    for (final m in postureMeasures(r))
      if (m.noted) m.line,
}.toList();
