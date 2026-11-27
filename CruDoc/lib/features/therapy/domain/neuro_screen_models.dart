import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/neuro_screen.dart';

// What a neurological screen found, and what it is allowed to conclude.
//
// The conclusions are the careful part. A screen that announced "L5
// radiculopathy" would be doing the physio's job badly and a doctor's job
// without the training. So the rules here are narrow and deliberate:
//
//  * A level is called involved only when more than one of its three checks
//    is abnormal on the same side. One weak myotome has many explanations,
//    pain inhibition being the commonest, and calling that a level would
//    produce a false positive on half the patients in pain.
//  * Nothing is ever called normal unless it was actually tested. Untested
//    and normal are different answers and are never merged.
//  * Brisk reflexes are reported separately and always, however few, because
//    they point above the root rather than at it.
//
// Red flags are not here. They live in `physio_flags.dart` and raise their
// own banner; this screen does not restate them.

/// Which side was tested.
enum NeuroSide {
  left('Left', 'L'),
  right('Right', 'R');

  const NeuroSide(this.label, this.short);
  final String label;
  final String short;
}

/// What sensation testing found.
enum SensationResult {
  notTested('Not tested'),
  normal('Normal'),
  reduced('Reduced'),
  absent('Absent');

  const SensationResult(this.label);
  final String label;

  bool get isAbnormal =>
      this == SensationResult.reduced || this == SensationResult.absent;
  bool get wasTested => this != SensationResult.notTested;

  static SensationResult fromName(String n) =>
      values.firstWhere((v) => v.name == n, orElse: () => notTested);
}

/// What reflex testing found.
///
/// [brisk] is why this is not simply a [SensationResult]: an exaggerated
/// reflex is abnormal in the opposite direction from a reduced one, and
/// means something quite different.
enum ReflexResult {
  notTested('Not tested'),
  normal('Normal'),
  brisk('Brisk'),
  reduced('Reduced'),
  absent('Absent');

  const ReflexResult(this.label);
  final String label;

  /// Reduced or absent: consistent with a problem at the root.
  bool get isDepressed =>
      this == ReflexResult.reduced || this == ReflexResult.absent;

  bool get isBrisk => this == ReflexResult.brisk;
  bool get wasTested => this != ReflexResult.notTested;

  static ReflexResult fromName(String n) =>
      values.firstWhere((v) => v.name == n, orElse: () => notTested);
}

/// One level on one side.
class NeuroLevelFinding {
  const NeuroLevelFinding({
    required this.levelId,
    required this.side,
    this.power,
    this.sensation = SensationResult.notTested,
    this.reflex = ReflexResult.notTested,
  });

  final String levelId;
  final NeuroSide side;

  /// MRC grade 0 to 5, or null when power was not tested.
  ///
  /// Null rather than 0: a grade of 0 means no contraction at all, which is
  /// a serious finding, and must never arise from an empty field.
  final int? power;

  final SensationResult sensation;
  final ReflexResult reflex;

  NeuroLevel? get level => neuroLevelById(levelId);

  bool get powerTested => power != null;

  /// Grade 4 or less. Full strength is 5.
  bool get powerReduced => power != null && power! < 5;

  /// How many of the three checks were done.
  int get testedCount =>
      (powerTested ? 1 : 0) +
      (sensation.wasTested ? 1 : 0) +
      (reflex.wasTested ? 1 : 0);

  /// How many of the tested checks point at a problem at the root.
  ///
  /// A brisk reflex is not counted: it is abnormal, but it points upward
  /// rather than at this level, and counting it here would localise a cord
  /// sign to a root.
  int get rootSignCount =>
      (powerReduced ? 1 : 0) +
      (sensation.isAbnormal ? 1 : 0) +
      (reflex.isDepressed ? 1 : 0);

  bool get anythingTested => testedCount > 0;

  /// Two or more of the three checks abnormal, which is the threshold for
  /// calling a level involved rather than noting a single finding.
  bool get isInvolved => rootSignCount >= 2;

  /// One abnormal check out of those tested: worth recording, not enough to
  /// name a level.
  bool get hasIsolatedFinding => rootSignCount == 1;

  static Map<String, dynamic> toData(NeuroLevelFinding f) => {
    'level': f.levelId,
    'side': f.side.name,
    'power': ?f.power,
    'sensation': f.sensation.name,
    'reflex': f.reflex.name,
  };

  factory NeuroLevelFinding.fromData(Map<String, dynamic> d) {
    final rawPower = d['power'];
    return NeuroLevelFinding(
      levelId: d['level'] is String ? d['level'] as String : '',
      side: d['side'] == 'right' ? NeuroSide.right : NeuroSide.left,
      power: rawPower is int && rawPower >= 0 && rawPower <= 5
          ? rawPower
          : null,
      sensation: SensationResult.fromName(
        d['sensation'] is String ? d['sensation'] as String : '',
      ),
      reflex: ReflexResult.fromName(
        d['reflex'] is String ? d['reflex'] as String : '',
      ),
    );
  }
}

/// A whole screen (record kind `physioNeuroScreen`).
class NeuroScreen {
  const NeuroScreen({
    required this.region,
    required this.findings,
    required this.upperMotorSigns,
    required this.note,
    required this.record,
  });

  factory NeuroScreen.fromRecord(DentalRecord r) {
    final rawFindings = r.data['findings'];
    final rawSigns = r.data['upperMotorSigns'];
    return NeuroScreen(
      region: r.str('region') == 'upperLimb'
          ? NeuroRegion.upperLimb
          : NeuroRegion.lowerLimb,
      findings: [
        if (rawFindings is List)
          for (final f in rawFindings)
            if (f is Map)
              NeuroLevelFinding.fromData({
                for (final e in f.entries) '${e.key}': e.value,
              }),
      ],
      upperMotorSigns: {
        if (rawSigns is List)
          for (final s in rawSigns)
            if (s is String) s,
      },
      note: r.str('note'),
      record: r,
    );
  }

  final NeuroRegion region;
  final List<NeuroLevelFinding> findings;

  /// Ids of the upper motor neuron signs found present.
  final Set<String> upperMotorSigns;

  final String note;
  final DentalRecord record;

  DateTime get date => record.recordedAt;

  NeuroLevelFinding? findingFor(String levelId, NeuroSide side) {
    for (final f in findings) {
      if (f.levelId == levelId && f.side == side) return f;
    }
    return null;
  }

  /// Whether anything at all was recorded.
  bool get started =>
      upperMotorSigns.isNotEmpty ||
      findings.any((f) => f.anythingTested) ||
      note.trim().isNotEmpty;

  /// Levels with two or more abnormal checks on the same side.
  List<NeuroLevelFinding> get involvedLevels => [
    for (final f in findings)
      if (f.isInvolved) f,
  ];

  /// Single abnormal checks: recorded, but not called a level.
  List<NeuroLevelFinding> get isolatedFindings => [
    for (final f in findings)
      if (f.hasIsolatedFinding) f,
  ];

  /// Any brisk reflex found, whichever level.
  List<NeuroLevelFinding> get briskReflexes => [
    for (final f in findings)
      if (f.reflex.isBrisk) f,
  ];

  /// Whether the screen found something pointing above the nerve root.
  ///
  /// Either a brisk reflex or an upper motor sign. Surfaced on its own
  /// because it changes what happens next regardless of the levels.
  bool get hasUpperMotorConcern =>
      briskReflexes.isNotEmpty || upperMotorSigns.isNotEmpty;

  /// How many of the region's checks were done, for showing a half-finished
  /// screen as half finished.
  int get testedCount {
    var total = 0;
    for (final f in findings) {
      total += f.testedCount;
    }
    return total;
  }

  static Map<String, dynamic> toData({
    required NeuroRegion region,
    required List<NeuroLevelFinding> findings,
    required Set<String> upperMotorSigns,
    required String note,
  }) => {
    'region': region.name,
    'findings': [
      for (final f in findings)
        if (f.anythingTested) NeuroLevelFinding.toData(f),
    ],
    'upperMotorSigns': [...upperMotorSigns],
    'note': note,
  };
}

/// The latest screen of each region, newest first.
List<NeuroScreen> neuroScreens(Iterable<DentalRecord> recs) =>
    [for (final r in recs) NeuroScreen.fromRecord(r)]
      ..sort((a, b) => b.date.compareTo(a.date));

/// One line summarising a screen, worded to the limits of what a screen can
/// claim.
///
/// Says "consistent with" and never names a pathology. Leads with the upper
/// motor concern when there is one, because that is the finding that changes
/// the plan.
String neuroScreenSummary(NeuroScreen s) {
  if (!s.started) return 'Not screened';

  final parts = <String>[];

  if (s.hasUpperMotorConcern) {
    parts.add('Signs above the nerve root — needs medical review');
  }

  final involved = s.involvedLevels;
  if (involved.isNotEmpty) {
    final names = [
      for (final f in involved)
        '${f.side.short} ${f.level?.label ?? f.levelId}',
    ];
    parts.add('Consistent with ${names.join(', ')}');
  } else if (s.isolatedFindings.isNotEmpty) {
    // Deliberately not a level: one finding is one finding.
    final n = s.isolatedFindings.length;
    parts.add('$n single finding${n == 1 ? '' : 's'}, no clear level');
  } else if (s.testedCount > 0) {
    parts.add('No neurological loss found');
  }

  return parts.join(' · ');
}
