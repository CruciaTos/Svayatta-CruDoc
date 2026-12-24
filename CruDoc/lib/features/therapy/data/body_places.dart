import 'package:doctor_management_app/features/therapy/body/body_models.dart';

/// A part of the body a health problem or a complaint can be in. Coarser than
/// the 3D page's areas: nobody needs to say which half of the thigh.
enum BodyZone {
  head('Head', sided: false),
  neck('Neck', sided: false),
  chest('Chest', sided: false),
  belly('Belly', sided: false),
  upback('Upper back', sided: false),
  lowback('Low back', sided: false),
  shoulder('Shoulder', limb: 'arm'),
  elbow('Elbow', limb: 'arm'),
  forearm('Forearm', limb: 'arm'),
  hand('Wrist or hand', limb: 'arm'),
  hip('Hip or buttock', limb: 'leg'),
  thigh('Thigh', limb: 'leg'),
  knee('Knee', limb: 'leg'),
  calf('Lower leg', limb: 'leg'),
  ankle('Ankle', limb: 'leg'),
  foot('Heel or foot', limb: 'leg');

  const BodyZone(this.label, {this.sided = true, this.limb = ''});
  final String label;
  final bool sided;

  /// 'arm', 'leg', or empty on the trunk.
  final String limb;

  static BodyZone? fromName(String n) =>
      values.where((z) => z.name == n).firstOrNull;

  /// The zone of one of the 3D page's areas.
  static BodyZone? ofArea(String? area) => switch (area) {
    'neckc' => neck,
    'ham' => thigh,
    'heel' => foot,
    null => null,
    final a => fromName(a),
  };
}

const _touching = {
  (BodyZone.head, BodyZone.neck),
  (BodyZone.neck, BodyZone.upback),
  (BodyZone.neck, BodyZone.shoulder),
  (BodyZone.neck, BodyZone.chest),
  (BodyZone.chest, BodyZone.upback),
  (BodyZone.chest, BodyZone.shoulder),
  (BodyZone.chest, BodyZone.belly),
  (BodyZone.upback, BodyZone.shoulder),
  (BodyZone.upback, BodyZone.lowback),
  (BodyZone.belly, BodyZone.lowback),
  (BodyZone.belly, BodyZone.hip),
  (BodyZone.lowback, BodyZone.hip),
  (BodyZone.shoulder, BodyZone.elbow),
  (BodyZone.elbow, BodyZone.forearm),
  (BodyZone.forearm, BodyZone.hand),
  (BodyZone.hip, BodyZone.thigh),
  (BodyZone.thigh, BodyZone.knee),
  (BodyZone.knee, BodyZone.calf),
  (BodyZone.calf, BodyZone.ankle),
  (BodyZone.calf, BodyZone.foot),
  (BodyZone.ankle, BodyZone.foot),
};

/// How far one place is from another.
enum Nearness { here, near, away }

/// A zone and, on a limb, which side. No side means it was not said, and
/// counts as either.
class BodyPlace {
  const BodyPlace(this.zone, [this.side]);

  final BodyZone zone;

  /// 'L', 'R' or null.
  final String? side;

  /// "knee|R".
  String get code => side == null ? zone.name : '${zone.name}|$side';

  static BodyPlace? parse(String code) {
    final p = code.split('|');
    final z = BodyZone.fromName(p.first);
    if (z == null) return null;
    final s = p.length > 1 ? p[1] : '';
    return BodyPlace(z, z.sided && (s == 'L' || s == 'R') ? s : null);
  }

  /// "Knee, right".
  String get label => switch (side) {
    'L' => '${zone.label}, left',
    'R' => '${zone.label}, right',
    _ => zone.label,
  };

  /// The place a treatment on the 3D page is given. Null when it cannot be
  /// told.
  static BodyPlace? ofTreatment(Map<String, dynamic> t) {
    // A tapped point has no area of its own; the page says which is nearest.
    final area = (t['area'] as String? ?? '').isNotEmpty
        ? t['area'] as String
        : t['near'] as String?;
    final zone =
        BodyZone.ofArea(area) ??
        BodyZone.ofArea(bodySite(t['place'] as String? ?? '').area);
    return zone == null ? null : _sided(zone, t['side'] as String?);
  }

  /// The place a typed site means ("R knee").
  static BodyPlace? ofSite(String site) {
    final s = bodySite(site);
    final zone = BodyZone.ofArea(s.area);
    return zone == null ? null : _sided(zone, s.side);
  }

  static BodyPlace _sided(BodyZone z, String? side) =>
      BodyPlace(z, z.sided ? side : null);

  /// How near this is to [o]. With [wholeLimb], anywhere on the same arm or
  /// leg is here.
  Nearness to(BodyPlace o, {bool wholeLimb = false}) {
    final sameSide = side == null || o.side == null || side == o.side;
    if (!sameSide) return Nearness.away;
    if (zone == o.zone) return Nearness.here;
    if (wholeLimb && zone.limb.isNotEmpty && zone.limb == o.zone.limb) {
      return Nearness.here;
    }
    return _touching.contains((zone, o.zone)) ||
            _touching.contains((o.zone, zone))
        ? Nearness.near
        : Nearness.away;
  }

  @override
  bool operator ==(Object other) =>
      other is BodyPlace && other.zone == zone && other.side == side;

  @override
  int get hashCode => Object.hash(zone, side);
}

/// "knee, right" in the middle of a sentence.
String lowerFirst(String s) =>
    s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);
