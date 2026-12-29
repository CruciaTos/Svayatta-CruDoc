// Front (PA / frontal) cephalometric landmarks, midline symmetry distances,
// and Penn CBCT transverse jaw width calculations.
//
// Sources:
// - Frontal midline & paired transverse symmetry (Ricketts / Grummons PA
//   cephalometry): perpendicular distance of paired bilateral landmarks to
//   the midsagittal reference line (ML1–ML2). Grummons DC, Kappeyne van de
//   Coppello MA, "A frontal asymmetry analysis", J Clin Orthod. 1987.
// - Penn CBCT Transverse Analysis: maxillary and mandibular widths measured
//   between the right and left buccal cortical plates at the furcation level
//   of the first molars, and their difference (upper minus lower).
//   Tamburrino RK, Boucher NS, Vanarsdall RL, Secchi AG, "The Transverse
//   Dimension: Diagnosis and Relevance to Functional Occlusion", RWISO J. 2010.
//   Numbers only are shown (no fixed norm threshold displayed).

import 'dart:ui' show Offset;

import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_analysis.dart';

enum CephFrontGroup {
  midline('Midline'),
  symmetry('Symmetry pairs'),
  penn('Penn jaw width (1st molar furcation)');

  const CephFrontGroup(this.label);
  final String label;
}

class CephFrontLandmark {
  const CephFrontLandmark(this.id, this.name, this.hint, this.group);

  final String id;
  final String name;
  final String hint;
  final CephFrontGroup group;
}

const cephFrontLandmarks = <CephFrontLandmark>[
  CephFrontLandmark(
    'ML1',
    'Midline top',
    'Upper facial midline point (e.g. crista galli or nasion)',
    CephFrontGroup.midline,
  ),
  CephFrontLandmark(
    'ML2',
    'Midline bottom',
    'Lower facial midline point (e.g. anterior nasal spine or menton)',
    CephFrontGroup.midline,
  ),
  CephFrontLandmark(
    'ZyR',
    'Right zygoma',
    'Right lateral zygomatic arch or orbital rim',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'ZyL',
    'Left zygoma',
    'Left lateral zygomatic arch or orbital rim',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'JR',
    'Right jugal point',
    'Right maxillary tuberosity / zygomatic buttress',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'JL',
    'Left jugal point',
    'Left maxillary tuberosity / zygomatic buttress',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'AgR',
    'Right antegonion',
    'Right antegonial notch / mandibular angle',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'AgL',
    'Left antegonion',
    'Left antegonial notch / mandibular angle',
    CephFrontGroup.symmetry,
  ),
  CephFrontLandmark(
    'MxR',
    'Upper jaw right',
    'Buccal cortex at furcation level of right upper 1st molar',
    CephFrontGroup.penn,
  ),
  CephFrontLandmark(
    'MxL',
    'Upper jaw left',
    'Buccal cortex at furcation level of left upper 1st molar',
    CephFrontGroup.penn,
  ),
  CephFrontLandmark(
    'MdR',
    'Lower jaw right',
    'Buccal cortex at furcation level of right lower 1st molar',
    CephFrontGroup.penn,
  ),
  CephFrontLandmark(
    'MdL',
    'Lower jaw left',
    'Buccal cortex at furcation level of left lower 1st molar',
    CephFrontGroup.penn,
  ),
];

CephFrontLandmark? cephFrontLandmark(String id) {
  for (final l in cephFrontLandmarks) {
    if (l.id == id) return l;
  }
  return null;
}

/// Symmetry pair definitions (right id, left id, display label).
const cephFrontPairs = <(String rightId, String leftId, String label)>[
  ('ZyR', 'ZyL', 'Zygoma'),
  ('JR', 'JL', 'Jugal'),
  ('AgR', 'AgL', 'Antegonion'),
  ('MxR', 'MxL', 'Upper 1st molar'),
  ('MdR', 'MdL', 'Lower 1st molar'),
];

/// Foot of the perpendicular from [p] onto the line through [a] and [b].
/// Null if [a] and [b] coincide.
Offset? midlineFoot(Offset p, Offset a, Offset b) {
  final d = b - a;
  final len2 = d.dx * d.dx + d.dy * d.dy;
  if (len2 == 0) return null;
  final t = ((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / len2;
  return a + d * t;
}

class FrontSymmetryRow {
  const FrontSymmetryRow({
    required this.label,
    required this.rightId,
    required this.leftId,
    required this.rightMm,
    required this.leftMm,
    required this.missing,
    this.needsScale = false,
    this.swapped = false,
  });

  final String label;
  final String rightId;
  final String leftId;
  final double? rightMm;
  final double? leftMm;
  final List<String> missing;
  final bool needsScale;

  /// The right and left points are not on their own sides of the midline.
  final bool swapped;

  double? get diffMm =>
      rightMm != null && leftMm != null ? (rightMm! - leftMm!).abs() : null;

  bool get ready => rightMm != null && leftMm != null;
}

/// Whether [right] lies on the image's left of the midline and [left] on its
/// right, as in every front picture (the patient's right is on the image's left).
bool frontSidesRight(Offset right, Offset left, Offset ml1, Offset ml2) {
  final top = ml1.dy <= ml2.dy ? ml1 : ml2;
  final d = (ml1.dy <= ml2.dy ? ml2 : ml1) - top;
  double side(Offset p) => d.dy * (p.dx - top.dx) - d.dx * (p.dy - top.dy);
  return side(right) < 0 && side(left) > 0;
}

List<FrontSymmetryRow> computeFrontSymmetry(
  Map<String, Offset> points,
  double? mmPerPx,
) {
  final ml1 = points['ML1'];
  final ml2 = points['ML2'];
  final validLine = ml1 != null && ml2 != null && (ml2 - ml1).distance > 0;

  return [
    for (final (rId, lId, label) in cephFrontPairs)
      _symmetryRow(points, ml1, ml2, validLine, mmPerPx, rId, lId, label),
  ];
}

FrontSymmetryRow _symmetryRow(
  Map<String, Offset> points,
  Offset? ml1,
  Offset? ml2,
  bool validLine,
  double? mmPerPx,
  String rId,
  String lId,
  String label,
) {
  final missing = <String>[
    if (ml1 == null) 'ML1',
    if (ml2 == null) 'ML2',
    if (!points.containsKey(rId)) rId,
    if (!points.containsKey(lId)) lId,
  ];
  if (missing.isNotEmpty || !validLine) {
    return FrontSymmetryRow(
      label: label,
      rightId: rId,
      leftId: lId,
      rightMm: null,
      leftMm: null,
      missing: missing,
    );
  }
  if (mmPerPx == null) {
    return FrontSymmetryRow(
      label: label,
      rightId: rId,
      leftId: lId,
      rightMm: null,
      leftMm: null,
      missing: const [],
      needsScale: true,
    );
  }
  final rPt = points[rId]!;
  final lPt = points[lId]!;
  if (!frontSidesRight(rPt, lPt, ml1!, ml2!)) {
    return FrontSymmetryRow(
      label: label,
      rightId: rId,
      leftId: lId,
      rightMm: null,
      leftMm: null,
      missing: const [],
      swapped: true,
    );
  }
  final rFoot = midlineFoot(rPt, ml1, ml2)!;
  final lFoot = midlineFoot(lPt, ml1, ml2)!;
  return FrontSymmetryRow(
    label: label,
    rightId: rId,
    leftId: lId,
    rightMm: (rPt - rFoot).distance * mmPerPx,
    leftMm: (lPt - lFoot).distance * mmPerPx,
    missing: const [],
  );
}

class PennJawWidthResult {
  const PennJawWidthResult({
    required this.upperMm,
    required this.lowerMm,
    required this.missingUpper,
    required this.missingLower,
    required this.needsScale,
  });

  final double? upperMm;
  final double? lowerMm;
  final List<String> missingUpper;
  final List<String> missingLower;
  final bool needsScale;

  /// Upper minus lower jaw width (mm), null until both widths are measured.
  double? get differenceMm =>
      upperMm != null && lowerMm != null ? upperMm! - lowerMm! : null;
}

PennJawWidthResult computePennWidth(
  Map<String, Offset> points,
  double? mmPerPx,
) {
  final mxR = points['MxR'];
  final mxL = points['MxL'];
  final mdR = points['MdR'];
  final mdL = points['MdL'];
  final missingUpper = <String>[
    if (mxR == null) 'MxR',
    if (mxL == null) 'MxL',
  ];
  final missingLower = <String>[
    if (mdR == null) 'MdR',
    if (mdL == null) 'MdL',
  ];
  final needsScale =
      mmPerPx == null && (missingUpper.isEmpty || missingLower.isEmpty);

  return PennJawWidthResult(
    upperMm: mxR != null && mxL != null && mmPerPx != null
        ? (mxL - mxR).distance * mmPerPx : null,
    lowerMm: mdR != null && mdL != null && mmPerPx != null
        ? (mdL - mdR).distance * mmPerPx : null,
    missingUpper: missingUpper,
    missingLower: missingLower,
    needsScale: needsScale,
  );
}

/// Converts front symmetry & Penn jaw width measurements into saved
/// [CephValue] records (numbers only, gated on [mmPerPx]).
List<Map<String, dynamic>> frontSavedValues(
  Map<String, Offset> points,
  double? mmPerPx,
) {
  if (mmPerPx == null) return const [];
  final out = <Map<String, dynamic>>[];
  final penn = computePennWidth(points, mmPerPx);
  if (penn.upperMm != null) {
    out.add({
      'key': 'Penn_Mx',
      'name': 'Upper jaw width (Penn)',
      'value': _round10(penn.upperMm!),
      'unit': 'mm',
      'norm': '',
      'mean': null,
      'sd': null,
    });
  }
  if (penn.lowerMm != null) {
    out.add({
      'key': 'Penn_Md',
      'name': 'Lower jaw width (Penn)',
      'value': _round10(penn.lowerMm!),
      'unit': 'mm',
      'norm': '',
      'mean': null,
      'sd': null,
    });
  }
  if (penn.differenceMm != null) {
    out.add({
      'key': 'Penn_Diff',
      'name': 'Jaw width difference (Upper − Lower)',
      'value': _round10(penn.differenceMm!),
      'unit': 'mm',
      'norm': '',
      'mean': null,
      'sd': null,
    });
  }
  for (final s in computeFrontSymmetry(points, mmPerPx)) {
    if (!s.ready) continue;
    out.add({
      'key': 'Sym_${s.rightId}_${s.leftId}',
      'name': '${s.label} midline distance (R / L)',
      'value':
          'R ${s.rightMm!.toStringAsFixed(1)} · L ${s.leftMm!.toStringAsFixed(1)} (diff ${s.diffMm!.toStringAsFixed(1)} mm)',
      'unit': '',
      'norm': '',
      'mean': null,
      'sd': null,
    });
  }
  return out;
}

double _round10(double v) => (v * 10).roundToDouble() / 10;

/// Helper to build [CephValue]-compatible objects if needed in lists.
List<CephValue> pennCephValues(Map<String, Offset> points, double? mmPerPx) {
  final penn = computePennWidth(points, mmPerPx);
  return [
    CephValue(
      const CephMeasure(
        key: 'Penn_Mx',
        name: 'Upper jaw width',
        detail: 'First molar furcation level (MxR–MxL)',
        unit: CephUnit.mm,
        needs: ['MxR', 'MxL'],
        compute: _noop,
      ),
      penn.upperMm,
      penn.missingUpper,
      needsScale: penn.missingUpper.isEmpty && mmPerPx == null,
    ),
    CephValue(
      const CephMeasure(
        key: 'Penn_Md',
        name: 'Lower jaw width',
        detail: 'First molar furcation level (MdR–MdL)',
        unit: CephUnit.mm,
        needs: ['MdR', 'MdL'],
        compute: _noop,
      ),
      penn.lowerMm,
      penn.missingLower,
      needsScale: penn.missingLower.isEmpty && mmPerPx == null,
    ),
    CephValue(
      const CephMeasure(
        key: 'Penn_Diff',
        name: 'Jaw width difference',
        detail: 'Upper minus lower width',
        unit: CephUnit.mm,
        needs: ['MxR', 'MxL', 'MdR', 'MdL'],
        compute: _noop,
      ),
      penn.differenceMm,
      [...penn.missingUpper, ...penn.missingLower],
      needsScale:
          penn.missingUpper.isEmpty &&
          penn.missingLower.isEmpty &&
          mmPerPx == null,
    ),
  ];
}

double? _noop(CephGeometry _) => null;
