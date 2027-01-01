import 'dart:math' as math;

import 'package:doctor_management_app/features/therapy/domain/posture_models.dart'
    show PosturePoint;

/// A joint's angle from one photo of a held position, or from two photos of
/// it taken a quarter turn apart.
///
/// One photo is flat: a limb that comes towards the camera looks shorter, and
/// its angle is wrong. The second photo sees just that part. See
/// docs/joint_angles_from_photos.md for how far off each was on test pictures.

/// Where the camera stands.
enum JointView {
  side,
  front;

  JointView get other => this == side ? front : side;
}

/// A place on the body. Left and right are not in the name: [near] parts are
/// on the side being measured, the others are across from it.
enum JointPart {
  ear('Ear', 'ear'),
  shoulder('Shoulder', 'shoulder'),
  elbow('Elbow', 'elbow'),
  wrist('Wrist', 'wrist'),
  hip('Hip', 'hip'),
  knee('Knee', 'knee'),
  ankle('Ankle', 'ankle'),
  otherShoulder('Shoulder', 'other shoulder', near: false),
  otherHip('Hip', 'other hip', near: false);

  const JointPart(this.mark, this.label, {this.near = true});

  /// The detector's name for it, after "left" or "right".
  final String mark;
  final String label;
  final bool near;
}

/// The movements a photo can measure. [region] and [move] are the names in
/// kRomRegions. Turning movements, the neck and the back are not here: three
/// points on the body do not show them.
enum JointMove {
  shoulderFlexion('shoulder', 'Flexion', JointView.side, [
    JointPart.shoulder,
    JointPart.elbow,
  ], trunk: true),
  shoulderAbduction('shoulder', 'Abduction', JointView.front, [
    JointPart.shoulder,
    JointPart.elbow,
  ], trunk: true),
  elbowFlexion('elbow', 'Flexion', JointView.side, [
    JointPart.shoulder,
    JointPart.elbow,
    JointPart.wrist,
  ]),
  hipFlexion('hip', 'Flexion', JointView.side, [
    JointPart.hip,
    JointPart.knee,
  ], trunk: true),
  hipAbduction('hip', 'Abduction', JointView.front, [
    JointPart.hip,
    JointPart.knee,
  ], trunk: true),
  kneeFlexion('knee', 'Flexion', JointView.side, [
    JointPart.hip,
    JointPart.knee,
    JointPart.ankle,
  ]);

  const JointMove(
    this.region,
    this.move,
    this.view,
    this.limb, {
    this.trunk = false,
  });

  final String region;
  final String move;

  /// The view that shows it best. One photo has to be this one.
  final JointView view;

  /// The moving part: two points, or three when the joint is in the middle.
  final List<JointPart> limb;

  /// Measured against the trunk, not against the limb above the joint.
  final bool trunk;

  static JointMove? of(String region, String move) =>
      values.where((m) => m.region == region && m.move == move).firstOrNull;

  /// What the angle needs in a photo from [from].
  List<JointPart> parts(JointView from) => [
    ...limb,
    if (trunk) ...[
      if (!limb.contains(JointPart.shoulder)) JointPart.shoulder,
      if (!limb.contains(JointPart.hip)) JointPart.hip,
      // From the side the far ones are behind the body.
      if (from == JointView.front) ...[
        JointPart.otherShoulder,
        JointPart.otherHip,
      ],
    ],
  ];

  /// What ties two photos together: the height of the same points in both.
  static const anchors = [JointPart.ear, JointPart.shoulder, JointPart.hip];

  /// The points shown on a photo from [from], with what a second photo needs.
  List<JointPart> shown(JointView from, {required bool both}) => [
    ...parts(from),
    if (both)
      for (final a in anchors)
        if (!parts(from).contains(a)) a,
    if (both && !trunk && from == JointView.front) ...[JointPart.otherHip],
  ];
}

/// The points on one photo.
class JointShot {
  const JointShot({
    required this.view,
    required this.left,
    required this.width,
    required this.height,
    required this.points,
  });

  final JointView view;

  /// Whether the patient's left side is the one measured. In a photo from the
  /// side it is the side nearest the camera.
  final bool left;
  final double width;
  final double height;
  final Map<JointPart, PosturePoint> points;

  JointShot moved(JointPart part, double x, double y) => JointShot(
    view: view,
    left: left,
    width: width,
    height: height,
    points: {
      ...points,
      part: (points[part] ?? const PosturePoint(0.5, 0.5)).moved(x, y),
    },
  );

  /// In pixels, or null while it is only a guess.
  ({double x, double y})? at(JointPart part) {
    final p = points[part];
    return p == null || !p.sure ? null : (x: p.x * width, y: p.y * height);
  }

  List<JointPart> missing(Iterable<JointPart> parts) => [
    for (final p in parts)
      if (at(p) == null) p,
  ];
}

typedef _V = ({double x, double y, double z});

double _between(_V a, _V b) {
  double length(_V v) => math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
  final l = length(a) * length(b);
  if (l == 0) return double.nan;
  final cos = (a.x * b.x + a.y * b.y + a.z * b.z) / l;
  return math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
}

double? _angle(JointMove move, _V? Function(JointPart) at) {
  _V? from(JointPart a, JointPart b) => switch ((at(a), at(b))) {
    (final p?, final q?) => (x: q.x - p.x, y: q.y - p.y, z: q.z - p.z),
    _ => null,
  };
  final limb = move.limb;
  final _V? still, moving;
  if (move.trunk) {
    final near = from(JointPart.shoulder, JointPart.hip);
    final far = from(JointPart.otherShoulder, JointPart.otherHip);
    // The middle of the trunk: shoulders are wider than hips.
    still = near == null || far == null
        ? near
        : (x: near.x + far.x, y: near.y + far.y, z: near.z + far.z);
    moving = from(limb[0], limb[1]);
  } else {
    still = from(limb[0], limb[1]);
    moving = from(limb[1], limb[2]);
  }
  if (still == null || moving == null) return null;
  final angle = _between(still, moving);
  return angle.isFinite ? angle : null;
}

/// The angle on [shot] alone, or null when a point it needs is not in place.
double? angleFromOne(JointMove move, JointShot shot) {
  if (shot.missing(move.parts(shot.view)).isNotEmpty) return null;
  return _angle(move, (p) {
    final v = shot.at(p);
    return v == null ? null : (x: v.x, y: v.y, z: 0);
  });
}

/// What two photos say together.
sealed class JointPair {
  const JointPair();
}

class JointPairAngle extends JointPair {
  const JointPairAngle(this.angle, {required this.aside});

  final double angle;

  /// How far the limb was out of the flat picture of the main photo, in
  /// degrees: why one photo alone would be off.
  final double aside;
}

/// These points are still to be placed, on the photo from [view].
class JointPairMissing extends JointPair {
  const JointPairMissing(this.view, this.parts);
  final JointView view;
  final List<JointPart> parts;
}

/// The same point is at different heights in the two photos: the patient
/// moved, or the detector took one leg for the other.
class JointPairDiffers extends JointPair {
  const JointPairDiffers(this.part);
  final JointPart part;
}

/// The patient is lying down, or the camera was turned on its side: heights
/// then tell nothing.
class JointPairLying extends JointPair {
  const JointPairLying();
}

/// How far away the camera stands, as the instructions ask, and how long a
/// grown person's trunk is from shoulder to hip, both in metres. They only
/// soften the effect of a limb that points at the camera, which looks larger.
const _away = 3.0, _trunk = 0.47;

/// The angle from a photo from the front and one from the measured side.
JointPair angleFromTwo(JointMove move, JointShot front, JointShot side) {
  for (final s in move.view == JointView.side ? [side, front] : [front, side]) {
    final gone = s.missing(move.shown(s.view, both: true));
    if (gone.isNotEmpty) return JointPairMissing(s.view, gone);
  }
  ({double x, double y}) f(JointPart p) => front.at(p)!;
  ({double x, double y}) s(JointPart p) => side.at(p)!;

  // How large the side photo is next to the front one, by the heights of the
  // head, shoulder and hip, which stay put while the limb moves.
  const anchors = JointMove.anchors;
  double mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
  final frontMiddle = mean(anchors.map((p) => f(p).y));
  final sideMiddle = mean(anchors.map((p) => s(p).y));
  var both = 0.0, own = 0.0, across = 0.0;
  for (final p in anchors) {
    both += (s(p).y - sideMiddle) * (f(p).y - frontMiddle);
    own += math.pow(s(p).y - sideMiddle, 2);
    across += math.pow(f(p).y - frontMiddle, 2);
  }
  final trunkFront = f(JointPart.hip).y - f(JointPart.shoulder).y;
  final trunkSide = s(JointPart.hip).y - s(JointPart.shoulder).y;
  final lean = (s(JointPart.hip).x - s(JointPart.shoulder).x).abs();
  if (own == 0 || across == 0 || trunkFront <= 0 || trunkSide <= lean) {
    return const JointPairLying();
  }
  final scale = both / own;
  if (scale <= 0) return const JointPairLying();

  // Pixels to a metre where the body stands. The head, shoulder and hip that
  // set the scale are a little nearer the side camera than its middle.
  final out = front.left ? 1.0 : -1.0, ahead = side.left ? -1.0 : 1.0;
  final metre = trunkFront / _trunk;
  double frontX(JointPart p) => (f(p).x - front.width / 2) / metre;
  final middle = switch (front.at(JointPart.otherHip)) {
    final far? =>
      (frontX(JointPart.hip) + (far.x - front.width / 2) / metre) / 2,
    null => frontX(JointPart.hip),
  };
  final nearer = mean(anchors.map((p) => (frontX(p) - middle) * out));
  final sideMetre = metre / scale * _away / (_away - nearer);
  double sideX(JointPart p) => (s(p).x - side.width / 2) / sideMetre;
  final hip = sideX(JointPart.hip);

  // In metres: x across the front photo, y down, z across the side photo.
  // What is nearer a camera looks larger and further from the middle of the
  // photo, so each photo puts the other one right.
  ({double x, double yFront, double ySide, double z}) place(JointPart p) {
    // The far shoulder and hip are hidden from the side: as deep as the near.
    final own = switch (p) {
      JointPart.otherShoulder => JointPart.shoulder,
      JointPart.otherHip => JointPart.hip,
      _ => p,
    };
    var x = frontX(p), z = sideX(own);
    var fromFront = 1.0, fromSide = 1.0;
    for (var i = 0; i < 4; i++) {
      fromFront = (_away - (z - hip) * ahead) / _away;
      fromSide = (_away - (x - middle) * out) / _away;
      x = frontX(p) * fromFront;
      z = sideX(own) * (own == p ? fromSide : 1);
    }
    return (
      x: x,
      yFront: (f(p).y - front.height / 2) / metre * fromFront,
      ySide: (s(own).y - side.height / 2) / sideMetre * fromSide,
      z: z,
    );
  }

  final spots = {
    for (final p in {...anchors, ...move.limb}) p: place(p),
  };
  final gap = mean(anchors.map((p) => spots[p]!.yFront - spots[p]!.ySide));
  for (final p in move.limb) {
    if (!anchors.contains(p) &&
        (spots[p]!.yFront - spots[p]!.ySide - gap).abs() > 0.25 * _trunk) {
      return JointPairDiffers(p);
    }
  }

  final main = move.view;
  _V? at(JointPart p) {
    if (!p.near) {
      if (front.at(p) == null) return null;
      final v = place(p);
      return (x: v.x, y: v.yFront, z: v.z);
    }
    final v = spots[p]!;
    return (
      x: v.x,
      // Heights from the main photo, where the movement is seen flat on.
      y: main == JointView.front ? v.yFront : v.ySide,
      z: v.z,
    );
  }

  final angle = _angle(move, at);
  if (angle == null) return const JointPairLying();
  final a = at(move.limb[move.limb.length - 2])!, b = at(move.limb.last)!;
  final (dx, dy, dz) = (b.x - a.x, b.y - a.y, b.z - a.z);
  final off = main == JointView.front ? dz : dx;
  final flat = main == JointView.front ? dx : dz;
  return JointPairAngle(
    angle,
    aside:
        math.atan2(off.abs(), math.sqrt(flat * flat + dy * dy)) * 180 / math.pi,
  );
}
