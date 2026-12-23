import 'package:flutter/foundation.dart';

/// One recorded problem on one part of the body (one side).
@immutable
class BodyFinding {
  const BodyFinding({
    required this.id,
    this.status = 'affected',
    this.condition = '',
    this.pain = 0,
    this.treatment = '',
    this.at,
  });

  factory BodyFinding.fromJson(Map<String, dynamic> j) => BodyFinding(
    id: j['id'] as String,
    status: (j['status'] as String?) ?? 'affected',
    condition: (j['condition'] as String?) ?? '',
    pain: (j['pain'] as num?)?.toInt() ?? 0,
    treatment: (j['treatment'] as String?) ?? '',
    at: (j['at'] as List?)?.map((v) => (v as num).toDouble()).toList(),
  );

  /// Model id, e.g. `m_supraspinatus_muscle_r` (side is part of the id).
  final String id;

  /// affected | improving | resolved
  final String status;
  final String condition;

  /// 0–10.
  final int pain;

  /// What is being done for this part, e.g. "Dry needling"; may be empty.
  final String treatment;

  /// The exact spot that was tapped, in the model's metres. Null on findings
  /// recorded before the body had one; the viewer then uses the part's middle.
  final List<double>? at;

  BodyFinding copyWith({String? status, String? condition, int? pain}) =>
      BodyFinding(
        id: id,
        status: status ?? this.status,
        condition: condition ?? this.condition,
        pain: pain ?? this.pain,
        treatment: treatment,
        at: at,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'status': status,
    'condition': condition,
    'pain': pain,
    if (treatment.isNotEmpty) 'treatment': treatment,
    'at': ?at,
  };
}

/// A part the physio tapped.
@immutable
class BodyPart {
  const BodyPart({required this.id, required this.name, this.at});

  factory BodyPart.fromJson(Map<String, dynamic> j) => BodyPart(
    id: j['id'] as String,
    name: j['name'] as String,
    at: (j['at'] as List?)?.map((v) => (v as num).toDouble()).toList(),
  );

  final String id;
  final String name;
  final List<double>? at;
}

/// The problems offered for a part, by what kind of tissue it is.
List<String> bodyIssues(String id) => switch (id.split('_').first) {
  'm' => const [
    'Strain',
    'Tightness',
    'Weakness',
    'Trigger point',
    'Tendinopathy',
    'Spasm',
  ],
  'l' => const ['Sprain', 'Laxity', 'Tear', 'Tenderness', 'Swelling'],
  'n' => const [
    'Irritated',
    'Trapped',
    'Not sliding freely',
    'Tender',
    'Numbness',
  ],
  _ when id.contains('disc') => const [
    'Bulge',
    'Degeneration',
    'Movement restricted',
    'Tenderness',
  ],
  _ => const [
    'Movement restricted',
    'Fracture',
    'Stress reaction',
    'Tenderness',
    'Swelling',
  ],
};

/// A readable name from an id, so a saved finding can be listed without the
/// 3D body loaded, and even if the current body no longer draws that part.
String bodyPartName(String id) {
  var s = id.replaceFirst(RegExp(r'^[a-z]_'), '');
  var side = '';
  if (s.endsWith('_l')) side = 'Left ';
  if (s.endsWith('_r')) side = 'Right ';
  if (side.isNotEmpty) s = s.substring(0, s.length - 2);
  s = s.replaceAll('_', ' ').replaceFirst(RegExp(r' muscles?$'), '');
  // The source model has these two the wrong way round.
  s = s
      .replaceFirst('descending part of trapezius', 'lower part of trapezius')
      .replaceFirst('ascending part of trapezius', 'upper part of trapezius');
  s = s.replaceFirstMapped(
    RegExp(r'^vertebra ([ctl]\d+)'),
    (m) => '${m[1]!.toUpperCase()} vertebra',
  );
  s = '$side$s'.trim();
  return s.isEmpty ? id : s[0].toUpperCase() + s.substring(1);
}

/// Where a movement or treatment has got to.
@immutable
class BodyPlay {
  const BodyPlay({
    this.at = 0,
    this.playing = false,
    this.step = 0,
    this.rep = 1,
    this.reps = 0,
  });

  final double at;
  final bool playing;
  final int step;
  final int rep;
  final int reps;
}

@immutable
class BodyOption {
  const BodyOption(this.id, this.name);
  final String id;
  final String name;
}

@immutable
class BodyLayer {
  const BodyLayer(this.name, this.depth, this.on, this.can);
  final String name;
  final String depth;
  final bool on;
  final bool can;
}

/// What the viewer says about the treatment on screen, worked out for the
/// exact point it is on.
@immutable
class BodyTreatment {
  const BodyTreatment({
    required this.id,
    required this.area,
    required this.side,
    required this.close,
    required this.steps,
    required this.layers,
    required this.settings,
    required this.care,
    required this.evidence,
    required this.tell,
    required this.warning,
  });

  factory BodyTreatment.fromJson(Map<String, dynamic> j) => BodyTreatment(
    id: j['id'] as String,
    area: j['area'] as String?,
    side: j['side'] as String,
    close: j['close'] == true,
    steps: [
      for (final s in j['steps'] as List)
        (
          name: s['name'] as String,
          patient: s['patient'] as String,
          doctor: s['doctor'] as String,
        ),
    ],
    layers: [
      for (final l in j['layers'] as List)
        BodyLayer(
          l['name'] as String,
          l['to'] == null
              ? 'from ${l['from']} mm'
              : '${l['from']}–${l['to']} mm',
          l['on'] == true,
          l['can'] == true,
        ),
    ],
    settings: j['settings'] as String? ?? '',
    care: j['care'] as String? ?? '',
    evidence: j['evidence'] as String? ?? '',
    tell: j['tell'] as String? ?? '',
    warning: j['warn'] as String? ?? '',
  );

  final String id;

  /// Null when the physio tapped a point of their own.
  final String? area;
  final String side;
  final bool close;
  final List<({String name, String patient, String doctor})> steps;
  final List<BodyLayer> layers;
  final String settings, care, evidence, tell, warning;
}

/// The demo that shows a logged modality (`modality_catalog.dart` id).
String bodyTreatmentFor(String modalityId, String site) => switch (modalityId) {
  'ultrasound' => 'us',
  'hotpack' => 'hot',
  'cryo' => 'cold',
  'traction' =>
    RegExp('neck|cerv', caseSensitive: false).hasMatch(site)
        ? 'traccer'
        : 'traclum',
  _ => modalityId,
};

/// The area and side a free-text site means ("R knee, lower back" is the
/// right knee). Null when nothing matches; the demo then uses its usual area.
({String? area, String? side}) bodySite(String site) {
  final s = site.toLowerCase();
  const areas = {
    'lowback': r'low(er)?[ -]?back|lumb|\blbp\b|sacr',
    'upback': r'upper[ -]?back|thorac|rhomb|scapul|mid[ -]?back',
    'neck': r'neck|cerv|trap',
    'shoulder': r'should|deltoid|supraspin|rotator',
    'elbow': r'elbow|epicond',
    'forearm': r'forearm',
    'hand': r'hand|wrist|thumb|finger|palm',
    'hip': r'hip|glute|buttock|pirif',
    'ham': r'hamstring|back of (the )?thigh',
    'thigh': r'thigh|quad',
    'knee': r'knee|patell',
    'heel': r'heel|achill',
    'calf': r'calf|gastroc|soleus',
    'ankle': r'ankle',
    'foot': r'foot|plantar|sole',
  };
  String? area;
  var first = s.length + 1;
  areas.forEach((id, re) {
    final m = RegExp(re).firstMatch(s);
    if (m != null && m.start < first) {
      first = m.start;
      area = id;
    }
  });
  final m = RegExp(r'\b(right|left|rt|lt|r|l)\b').firstMatch(s);
  final side = m == null ? null : (m[1]!.startsWith('r') ? 'R' : 'L');
  return (area: area, side: side);
}
