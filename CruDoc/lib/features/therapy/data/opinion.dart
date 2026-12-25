// What a patient's story and examination could fit, for the physio to weigh.
//
// Fixed rules on the device: nothing about the patient leaves it, and the
// same findings always give the same answer. Each pattern says what speaks
// for it and against it, and what is still to be tested. It is never saved
// as a diagnosis by itself: the physio writes their own opinion, starting
// from one of these or not. Listed for review in docs/physio_safety_rules.md.

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/neuro_screen.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/special_tests.dart';
import 'package:doctor_management_app/features/therapy/domain/neuro_screen_models.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

/// Everything recorded about the problem the patient has now.
class CaseFacts {
  CaseFacts({
    this.story,
    required this.health,
    Iterable<DentalRecord> tests = const [],
    Iterable<DentalRecord> rom = const [],
    Iterable<DentalRecord> neuro = const [],
    Iterable<DentalRecord> photos = const [],
    required DateTime now,
  }) {
    // Findings of an earlier problem say nothing about this one.
    final from = (story?.at ?? now.subtract(const Duration(days: 60))).subtract(
      const Duration(days: 30),
    );
    bool current(DentalRecord r) => r.recordedAt.isAfter(from);
    for (final t in testResults(tests.where(current))) {
      if (t.result == 'notDone') continue;
      for (final s in t.side == 'both' ? const ['left', 'right'] : [t.side]) {
        _tests.putIfAbsent((t.testId, s), () => t.result == 'positive');
      }
    }
    for (final a in romAssessments(rom.where(current))) {
      _rom.putIfAbsent(a.regionId, () => a);
    }
    for (final n in neuroScreens(neuro.where(current))) {
      if (n.started) _neuro.putIfAbsent(n.region, () => n);
    }
    _posture = latestPosture(photos.where(current)).values.toList();
  }

  final FirstAssessment? story;
  final HealthCheck health;
  final _tests = <(String, String), bool>{};
  final _rom = <String, RomAssessment>{};
  final _neuro = <NeuroRegion, NeuroScreen>{};
  late final List<PostureReading> _posture;

  late final Set<BodyZone> zones = {
    for (final p in story?.places ?? const []) p.zone,
  };

  /// The side of an arm or leg problem; empty when it is on the trunk or was
  /// not said, and then both sides count.
  late final Set<String> _sides = () {
    final places = story?.places ?? const <BodyPlace>[];
    if (places.any((p) => p.side == null)) return const <String>{};
    return {for (final p in places) p.side == 'L' ? 'left' : 'right'};
  }();

  bool _counts(String side) => _sides.isEmpty || _sides.contains(side);

  /// Positive, negative, or null when it was not done on the painful side.
  bool? test(String id) {
    final r = [
      for (final e in _tests.entries)
        if (e.key.$1 == id && _counts(e.key.$2)) e.value,
    ];
    return r.isEmpty ? null : r.contains(true);
  }

  /// Under two thirds of the usual range; null when not measured.
  bool? stiff(String region, String move) {
    final normal = romRegionById(
      region,
    ).moves.where((m) => m.name == move).firstOrNull?.normal;
    final row = _rom[region]?.row(move);
    if (row == null || normal == null || normal == 0) return null;
    final deg = [
      if (_counts('left')) ?row.lDeg,
      if (_counts('right')) ?row.rDeg,
    ];
    return deg.isEmpty ? null : deg.any((d) => d < normal * 2 / 3);
  }

  /// Signs at a nerve root; null when that limb was not screened.
  bool? root(NeuroRegion r) {
    final n = _neuro[r];
    return n == null || n.testedCount == 0 ? null : n.involvedLevels.isNotEmpty;
  }

  /// Pointed out on a posture photo, on the painful side where it has one.
  bool posture(String finding) => _posture.any(
    (r) => postureMeasures(r).any(
      (m) => m.finding == finding && (m.side == null || _counts(m.side!)),
    ),
  );

  /// Everything the posture photos point out, for the physio to read.
  List<String> get postureLines => postureNotes(_posture);

  bool get cordSigns => _neuro.values.any((n) => n.hasUpperMotorConcern);

  bool said(IntakeQuestion q, String id) => story?.said(q, id) ?? false;
}

/// One thing that speaks for a pattern.
sealed class Clue {
  const Clue(this.weight);
  final int weight;

  /// Speaks for it, against it, or null: not known.
  bool? on(CaseFacts f);
  String get text;
}

class TestClue extends Clue {
  const TestClue(this.id, [super.weight = 2]);
  final String id;
  @override
  bool? on(CaseFacts f) => f.test(id);
  @override
  String get text => specialTestById(id)!.name;
}

/// One of these answers was given. Not saying so is not evidence against.
class StoryClue extends Clue {
  const StoryClue(this.question, this.any, this.text, [super.weight = 1]);
  final IntakeQuestion question;
  final Set<String> any;
  @override
  final String text;
  @override
  bool? on(CaseFacts f) => any.any((a) => f.said(question, a)) ? true : null;
}

class StiffClue extends Clue {
  const StiffClue(this.region, this.move, this.text, [super.weight = 2]);
  final String region;
  final String move;
  @override
  final String text;
  @override
  bool? on(CaseFacts f) => f.stiff(region, move);
}

class RootClue extends Clue {
  const RootClue(this.region) : super(3);
  final NeuroRegion region;
  @override
  bool? on(CaseFacts f) => f.root(region);
  @override
  String get text => 'nerve root signs';
}

class AgeClue extends Clue {
  const AgeClue({this.from = 0, this.to = 200}) : super(1);
  final int from;
  final int to;
  @override
  bool? on(CaseFacts f) {
    final a = f.health.age;
    return a != null && a > 0 && a >= from && a <= to ? true : null;
  }

  @override
  String get text => from == 0
      ? 'age under ${to + 1}'
      : to == 200
      ? 'age $from or over'
      : 'age $from to $to';
}

/// Seen on a posture photo. It only adds a little to what the story or a test
/// already says: many people without pain stand the same way. Not seeing it
/// is not evidence against.
class PostureClue extends Clue {
  const PostureClue(this.finding, this.text) : super(1);
  final String finding;
  @override
  final String text;
  @override
  bool? on(CaseFacts f) => f.posture(finding) ? true : null;
}

class HealthClue extends Clue {
  const HealthClue(this.id, this.text) : super(1);
  final String id;
  @override
  final String text;
  @override
  bool? on(CaseFacts f) => f.health.has(id) ? true : null;
}

class OpinionPattern {
  const OpinionPattern(
    this.id,
    this.name,
    this.zones,
    this.clues, {
    this.refer,
  });

  /// Stable: a dismissed or taken suggestion stores it.
  final String id;
  final String name;
  final Set<BodyZone> zones;
  final List<Clue> clues;

  /// Said when it fits: what to send the patient for.
  final String? refer;
}

const _q = IntakeQuestion.worse;

const List<OpinionPattern> kOpinionPatterns = [
  // ----------------------------------------------------------------- neck
  OpinionPattern(
    'neck-root',
    'Neck pain with nerve root irritation',
    {
      BodyZone.neck,
      BodyZone.shoulder,
      BodyZone.elbow,
      BodyZone.forearm,
      BodyZone.hand,
    },
    [
      TestClue('spurling'),
      TestClue('cervical_distraction'),
      RootClue(NeuroRegion.upperLimb),
      StoryClue(IntakeQuestion.feels, {
        'shooting',
        'tingling',
      }, 'shooting or tingling'),
      StoryClue(_q, {'turning-neck'}, 'worse turning the neck'),
    ],
  ),
  OpinionPattern(
    'neck-mechanical',
    'Mechanical neck pain',
    {BodyZone.neck},
    [
      StoryClue(_q, {'turning-neck'}, 'worse turning the neck'),
      StoryClue(_q, {'sitting'}, 'worse sitting'),
      StoryClue(IntakeQuestion.feels, {'ache', 'stiff'}, 'aching or stiff'),
      StoryClue(IntakeQuestion.work, {
        'desk',
        'driving',
        'study',
      }, 'long hours sitting'),
      StiffClue('neck', 'Rotation', 'stiff neck rotation', 1),
      PostureClue('forward-head', 'head carried forward on the photo'),
    ],
  ),
  // ------------------------------------------------------------- shoulder
  OpinionPattern(
    'cuff-pain',
    'Rotator cuff related shoulder pain',
    {BodyZone.shoulder},
    [
      TestClue('neer'),
      TestClue('hawkins_kennedy'),
      TestClue('empty_can'),
      StoryClue(_q, {'overhead'}, 'worse reaching up'),
      StoryClue(_q, {'side-lying'}, 'worse lying on it'),
    ],
  ),
  OpinionPattern(
    'cuff-tear',
    'Rotator cuff tear',
    {BodyZone.shoulder},
    [
      TestClue('drop_arm', 3),
      TestClue('er_lag_sign', 3),
      TestClue('lift_off'),
      TestClue('belly_press'),
      TestClue('empty_can', 1),
      AgeClue(from: 60),
      StoryClue(IntakeQuestion.onset, {
        'injury',
        'sudden',
      }, 'started suddenly or after an injury'),
    ],
    refer: 'Consider an ultrasound or MRI, and a shoulder opinion.',
  ),
  OpinionPattern(
    'frozen-shoulder',
    'Frozen shoulder',
    {BodyZone.shoulder},
    [
      StiffClue('shoulder', 'External rotation', 'little external rotation', 3),
      StiffClue('shoulder', 'Abduction', 'little abduction'),
      StoryClue(IntakeQuestion.onset, {'gradual'}, 'came on slowly'),
      StoryClue(IntakeQuestion.timing, {'night'}, 'worse at night'),
      AgeClue(from: 40, to: 65),
      HealthClue('diabetes', 'diabetes'),
    ],
  ),
  OpinionPattern(
    'shoulder-instability',
    'Shoulder instability',
    {BodyZone.shoulder},
    [
      TestClue('shoulder_apprehension', 3),
      TestClue('sulcus_sign'),
      StoryClue(IntakeQuestion.feels, {'giving-way'}, 'giving way'),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury'),
      AgeClue(to: 35),
    ],
  ),
  OpinionPattern(
    'ac-joint',
    'Acromioclavicular joint pain',
    {BodyZone.shoulder},
    [
      TestClue('cross_body_adduction', 3),
      TestClue('obrien', 1),
      StoryClue(_q, {'side-lying'}, 'worse lying on it'),
      StoryClue(_q, {'overhead'}, 'worse reaching up'),
    ],
  ),
  // ---------------------------------------------------------- elbow, hand
  OpinionPattern(
    'tennis-elbow',
    'Lateral elbow tendon pain (tennis elbow)',
    {BodyZone.elbow, BodyZone.forearm},
    [
      TestClue('cozens'),
      TestClue('mills'),
      StoryClue(_q, {'gripping', 'lifting'}, 'worse gripping or lifting'),
    ],
  ),
  OpinionPattern(
    'golfers-elbow',
    'Medial elbow tendon pain (golfer’s elbow)',
    {BodyZone.elbow, BodyZone.forearm},
    [
      TestClue('medial_epicondyle', 3),
      StoryClue(_q, {'gripping', 'lifting'}, 'worse gripping or lifting'),
    ],
  ),
  OpinionPattern(
    'elbow-fracture',
    'Bony injury of the elbow',
    {BodyZone.elbow},
    [
      TestClue('elbow_extension_test', 3),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury', 2),
    ],
    refer: 'Get an X-ray before treating.',
  ),
  OpinionPattern(
    'carpal-tunnel',
    'Carpal tunnel syndrome',
    {BodyZone.hand, BodyZone.forearm},
    [
      TestClue('phalen'),
      TestClue('tinel'),
      TestClue('carpal_compression'),
      StoryClue(IntakeQuestion.feels, {'tingling'}, 'tingling or numb'),
      StoryClue(IntakeQuestion.timing, {'night'}, 'worse at night'),
    ],
  ),
  OpinionPattern(
    'de-quervain',
    'De Quervain’s tendon pain',
    {BodyZone.hand, BodyZone.forearm},
    [
      TestClue('finkelstein', 3),
      StoryClue(_q, {'gripping', 'lifting'}, 'worse gripping or lifting'),
    ],
  ),
  // ------------------------------------------------------------- low back
  OpinionPattern(
    'back-root',
    'Low back pain with nerve root irritation',
    {
      BodyZone.lowback,
      BodyZone.hip,
      BodyZone.thigh,
      BodyZone.calf,
      BodyZone.foot,
    },
    [
      TestClue('slr'),
      TestClue('crossed_slr', 3),
      TestClue('slump'),
      RootClue(NeuroRegion.lowerLimb),
      StoryClue(IntakeQuestion.feels, {
        'shooting',
        'tingling',
      }, 'shooting or tingling'),
      StoryClue(_q, {'cough'}, 'worse coughing or sneezing'),
      StoryClue(_q, {'sitting', 'bending'}, 'worse sitting or bending'),
      PostureClue('trunk-side', 'leaning to one side on the photo'),
    ],
  ),
  OpinionPattern(
    'back-stenosis',
    'Narrowing of the lower spine (stenosis)',
    {BodyZone.lowback, BodyZone.hip, BodyZone.thigh, BodyZone.calf},
    [
      AgeClue(from: 60),
      StoryClue(_q, {'walking', 'standing'}, 'worse walking or standing'),
      StoryClue(
        IntakeQuestion.better,
        {'bending', 'sitting'},
        'eased by sitting or bending',
        2,
      ),
      StoryClue(IntakeQuestion.feels, {
        'tingling',
        'shooting',
      }, 'tingling or shooting'),
    ],
    refer: 'If walking keeps getting shorter, ask for a spine opinion.',
  ),
  OpinionPattern(
    'back-mechanical',
    'Mechanical low back pain',
    {BodyZone.lowback},
    [
      StoryClue(_q, {'bending', 'lifting'}, 'worse bending or lifting'),
      StoryClue(_q, {'sitting', 'standing'}, 'worse staying in one position'),
      StoryClue(IntakeQuestion.better, {
        'moving',
        'lying',
        'rest',
      }, 'eased by moving or lying down'),
      StoryClue(IntakeQuestion.feels, {'ache', 'stiff'}, 'aching or stiff'),
      TestClue('prone_instability', 1),
      PostureClue('pelvis', 'hips not level on the photo'),
    ],
  ),
  OpinionPattern(
    'back-inflammatory',
    'Inflammatory back pain',
    {BodyZone.lowback, BodyZone.hip, BodyZone.upback},
    [
      StoryClue(
        IntakeQuestion.timing,
        {'morning-long'},
        'stiff over 30 minutes in the morning',
        2,
      ),
      StoryClue(IntakeQuestion.better, {'moving'}, 'eased by moving'),
      StoryClue(_q, {'rest'}, 'worse resting'),
      StoryClue(IntakeQuestion.onset, {'gradual'}, 'came on slowly'),
      StoryClue(IntakeQuestion.since, {'chronic'}, 'over 3 months'),
      AgeClue(to: 44),
    ],
    refer: 'Ask for a rheumatology opinion.',
  ),
  OpinionPattern(
    'si-joint',
    'Sacroiliac joint pain',
    {BodyZone.lowback, BodyZone.hip},
    [
      TestClue('sij_compression'),
      TestClue('gaenslen'),
      TestClue('faber', 1),
      StoryClue(_q, {'stairs', 'standing'}, 'worse on stairs or standing'),
      PostureClue('pelvis', 'hips not level on the photo'),
    ],
  ),
  // ------------------------------------------------------------------ hip
  OpinionPattern(
    'hip-arthritis',
    'Hip osteoarthritis',
    {BodyZone.hip, BodyZone.thigh},
    [
      StiffClue('hip', 'Internal rotation', 'little internal rotation'),
      TestClue('hip_scour'),
      TestClue('log_roll', 1),
      AgeClue(from: 50),
      StoryClue(IntakeQuestion.timing, {
        'morning-short',
        'first-steps',
      }, 'short stiffness after rest'),
      StoryClue(_q, {'walking', 'stairs'}, 'worse walking or on stairs'),
    ],
  ),
  OpinionPattern(
    'hip-impingement',
    'Hip impingement or labral pain',
    {BodyZone.hip},
    [
      TestClue('fadir'),
      TestClue('faber', 1),
      StoryClue(IntakeQuestion.feels, {
        'locking',
        'sharp',
      }, 'sharp or catching'),
      StoryClue(_q, {'sitting', 'squatting'}, 'worse sitting or squatting'),
      AgeClue(to: 49),
    ],
  ),
  OpinionPattern(
    'hip-side',
    'Pain at the side of the hip (gluteal tendons)',
    {BodyZone.hip, BodyZone.thigh},
    [
      TestClue('trendelenburg'),
      StoryClue(_q, {'side-lying'}, 'worse lying on it', 2),
      StoryClue(_q, {'stairs', 'standing'}, 'worse on stairs or standing'),
    ],
  ),
  // ----------------------------------------------------------------- knee
  OpinionPattern(
    'knee-acl',
    'Anterior cruciate ligament injury',
    {BodyZone.knee},
    [
      TestClue('lachman', 3),
      TestClue('ant_drawer_knee'),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury'),
      StoryClue(IntakeQuestion.feels, {'giving-way'}, 'giving way'),
    ],
    refer: 'Consider an MRI and a knee opinion.',
  ),
  OpinionPattern(
    'knee-pcl',
    'Posterior cruciate ligament injury',
    {BodyZone.knee},
    [
      TestClue('post_drawer_knee', 3),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury'),
    ],
    refer: 'Consider an MRI and a knee opinion.',
  ),
  OpinionPattern(
    'knee-inner-ligament',
    'Inner side ligament injury of the knee',
    {BodyZone.knee},
    [
      TestClue('valgus_stress_knee', 3),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury'),
      StoryClue(IntakeQuestion.feels, {'giving-way'}, 'giving way'),
    ],
  ),
  OpinionPattern(
    'knee-outer-ligament',
    'Outer side ligament injury of the knee',
    {BodyZone.knee},
    [
      TestClue('varus_stress_knee', 3),
      StoryClue(IntakeQuestion.onset, {'injury'}, 'after an injury'),
      StoryClue(IntakeQuestion.feels, {'giving-way'}, 'giving way'),
    ],
  ),
  OpinionPattern(
    'knee-meniscus',
    'Meniscal problem',
    {BodyZone.knee},
    [
      TestClue('mcmurray'),
      TestClue('thessaly'),
      TestClue('apley'),
      StoryClue(IntakeQuestion.feels, {'locking'}, 'catching or locking'),
      StoryClue(_q, {'squatting'}, 'worse squatting'),
    ],
    refer: 'If the knee is locked and will not straighten, refer now.',
  ),
  OpinionPattern(
    'knee-front',
    'Pain behind the kneecap (patellofemoral)',
    {BodyZone.knee},
    [
      TestClue('patellar_grind'),
      StoryClue(_q, {'stairs', 'squatting'}, 'worse on stairs or squatting', 2),
      StoryClue(_q, {'sitting', 'running'}, 'worse sitting long or running'),
      AgeClue(to: 45),
      PostureClue('knee-in', 'knee inwards on the photo'),
    ],
  ),
  OpinionPattern(
    'knee-arthritis',
    'Knee osteoarthritis',
    {BodyZone.knee},
    [
      AgeClue(from: 50),
      StoryClue(IntakeQuestion.timing, {
        'morning-short',
        'first-steps',
      }, 'short stiffness after rest'),
      StoryClue(_q, {'walking', 'stairs'}, 'worse walking or on stairs'),
      StoryClue(IntakeQuestion.onset, {'gradual'}, 'came on slowly'),
      StiffClue('knee', 'Flexion', 'little knee bend', 1),
      PostureClue('knee-out', 'knee outwards on the photo'),
    ],
  ),
  OpinionPattern(
    'knee-itb',
    'Iliotibial band pain',
    {BodyZone.knee, BodyZone.thigh},
    [
      TestClue('noble_compression'),
      TestClue('ober', 1),
      StoryClue(_q, {'running'}, 'worse running'),
    ],
  ),
  // ---------------------------------------------------------- ankle, foot
  OpinionPattern(
    'ankle-sprain',
    'Outer ankle sprain',
    {BodyZone.ankle, BodyZone.foot},
    [
      TestClue('ant_drawer_ankle'),
      TestClue('talar_tilt'),
      StoryClue(IntakeQuestion.onset, {
        'injury',
        'sudden',
      }, 'started suddenly or after an injury'),
      StoryClue(IntakeQuestion.feels, {'giving-way'}, 'giving way'),
    ],
    refer: 'If they cannot take four steps, get an X-ray first.',
  ),
  OpinionPattern(
    'ankle-high-sprain',
    'High ankle sprain',
    {BodyZone.ankle, BodyZone.calf},
    [
      TestClue('fibular_squeeze'),
      TestClue('kleiger'),
      StoryClue(IntakeQuestion.onset, {
        'injury',
        'sudden',
      }, 'started suddenly or after an injury'),
    ],
    refer: 'Get an X-ray, and an opinion before loading it.',
  ),
  OpinionPattern(
    'achilles-rupture',
    'Achilles tendon rupture',
    {BodyZone.calf, BodyZone.ankle, BodyZone.foot},
    [
      TestClue('thompson', 4),
      StoryClue(IntakeQuestion.onset, {
        'injury',
        'sudden',
      }, 'started suddenly or after an injury'),
    ],
    refer: 'Refer today: it may need an operation or a boot.',
  ),
  OpinionPattern(
    'plantar-heel',
    'Plantar heel pain',
    {BodyZone.foot},
    [
      TestClue('windlass'),
      StoryClue(
        IntakeQuestion.timing,
        {'first-steps', 'morning-short'},
        'worst with the first steps',
        2,
      ),
      StoryClue(_q, {'standing', 'walking'}, 'worse standing or walking'),
    ],
  ),
  OpinionPattern(
    'heel-stress-fracture',
    'Stress fracture of the heel',
    {BodyZone.foot},
    [
      TestClue('calcaneal_squeeze', 3),
      StoryClue(_q, {'running', 'walking'}, 'worse running or walking'),
      HealthClue('osteoporosis', 'osteoporosis'),
    ],
    refer: 'Get it imaged before loading it.',
  ),
];

OpinionPattern? opinionPatternById(String id) =>
    kOpinionPatterns.where((p) => p.id == id).firstOrNull;

/// A pattern this patient's findings could fit.
class OpinionSuggestion {
  const OpinionSuggestion(
    this.pattern,
    this.score,
    this.fits,
    this.against,
    this.toTest,
  );

  final OpinionPattern pattern;
  final int score;
  final List<Clue> fits;
  final List<Clue> against;

  /// Tests that would help and were not done.
  final List<SpecialTest> toTest;

  /// Something was found on examining the patient, not only told by them.
  bool get examined =>
      fits.any((c) => c is TestClue || c is StiffClue || c is RootClue);

  String get strength => !examined
      ? fits.any((c) => c is PostureClue)
            ? 'From the story and photos'
            : 'From the story only'
      : score >= 6
      ? 'Many signs fit'
      : 'Some signs fit';

  static String _list(List<Clue> l) => [
    for (final (i, c) in l.indexed)
      i == 0 ? '${c.text[0].toUpperCase()}${c.text.substring(1)}' : c.text,
  ].join(', ');

  String get reasons => _list(fits);
  String get doubts => _list(against);
}

/// The best fits, at most three, without the [dismissed] ones.
List<OpinionSuggestion> suggestOpinions(
  CaseFacts f, {
  Set<String> dismissed = const {},
}) {
  final out = <OpinionSuggestion>[];
  for (final p in kOpinionPatterns) {
    if (dismissed.contains(p.id)) continue;
    if (f.zones.isNotEmpty && f.zones.intersection(p.zones).isEmpty) continue;
    final fits = <Clue>[], against = <Clue>[], toTest = <SpecialTest>[];
    for (final c in p.clues) {
      switch (c.on(f)) {
        case true:
          fits.add(c);
        case false:
          against.add(c);
        case null:
          if (c is TestClue) toTest.add(specialTestById(c.id)!);
      }
    }
    // A negative test lowers a pattern, but rarely rules it out.
    final score = fits.fold(0, (a, c) => a + c.weight) - against.length;
    final s = OpinionSuggestion(p, score, fits, against, toTest);
    if (score < 3 || (f.zones.isEmpty && !s.examined)) continue;
    out.add(s);
  }
  // Found on examination before told; then the better fit.
  out.sort((a, b) {
    if (a.examined != b.examined) return a.examined ? -1 : 1;
    return b.score.compareTo(a.score);
  });
  return out.take(3).toList();
}

/// Red flags to rule out, or refer for, before treating.
List<String> ruleOutFirst(CaseFacts f) => [
  for (final x in f.health.screening.presentOf(FlagKind.red)) x.label,
  if (f.cordSigns) 'Signs of a brain or spinal cord problem',
];
