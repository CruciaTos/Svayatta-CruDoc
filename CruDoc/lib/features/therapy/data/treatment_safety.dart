// Whether a treatment suits one patient, from their health check and red
// flags.
//
// Fixed rules, written from the standard contraindications taught for each
// treatment. They are listed for review in docs/physio_safety_rules.md, and a
// qualified physiotherapist must go through them before a clinic relies on
// them. The app never says a treatment is safe: at best that nothing known
// stands against it. The physio always decides, and can go ahead with a
// reason.

import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

enum SafetyLevel {
  clear('No known problem'),
  unknown('Not checked yet'),
  care('Take care'),
  avoid('Do not use');

  const SafetyLevel(this.label);
  final String label;
}

/// One reason not to use some treatments, or to use them with care.
class SafetyRule {
  const SafetyRule(
    this.cause,
    this.on,
    this.level, {
    this.areas,
    this.elsewhere,
    required this.why,
  });

  /// A [HealthItem] id, `flag:<red flag id>`, or `child` (under 18).
  final String cause;

  /// The 3D page's treatment ids.
  final Set<String> on;

  /// For a cause that has a place: at that place. Close to it is
  /// [SafetyLevel.care].
  final SafetyLevel level;

  /// It only counts over these parts, whatever the cause's own place.
  final Set<BodyZone>? areas;

  /// Away from the place or [areas]; null when it does not matter there.
  final SafetyLevel? elsewhere;

  final String why;
}

const _current = {'tens', 'ift', 'nmes', 'eneedle'};
const _needles = {'dry', 'eneedle'};
const _warm = {'hot', 'ir', 'wax', 'contrast'};
const _heat = {..._warm, 'swd'};
const _cold = {'cold', 'contrast'};
const _traction = {'traclum', 'traccer'};
const _rub = {'massage', 'trigger', 'friction', 'release', 'iastm'};
const _hands = {..._rub, 'cupping'};
const _move = {'mob', 'holdrelax', 'cpm'};
const _pads = {'tens', 'ift', 'nmes', 'biofeedback'};
const _spine = {BodyZone.neck, BodyZone.upback, BodyZone.lowback};
const _overHeart = {BodyZone.chest, BodyZone.upback, BodyZone.shoulder};
const _overWomb = {BodyZone.belly, BodyZone.lowback, BodyZone.hip};

/// The 3D page's treatments, and what each is called.
const Map<String, String> kSafetyTreatments = {
  'massage': 'Massage',
  'trigger': 'Trigger-point pressure',
  'friction': 'Deep friction',
  'release': 'Myofascial release',
  'iastm': 'Tool-assisted massage',
  'mob': 'Joint mobilisation',
  'holdrelax': 'Hold-relax stretch',
  'dry': 'Dry needling',
  'eneedle': 'Needling with current',
  'tens': 'TENS',
  'ift': 'Interferential therapy',
  'nmes': 'Muscle stimulation (NMES)',
  'biofeedback': 'EMG biofeedback',
  'us': 'Ultrasound',
  'shock': 'Shockwave',
  'laser': 'Low-level laser',
  'magnet': 'Pulsed magnetic field',
  'hot': 'Hot pack',
  'swd': 'Short wave diathermy',
  'ir': 'Infrared lamp',
  'wax': 'Paraffin wax',
  'cold': 'Cold pack',
  'contrast': 'Contrast bath',
  'cupping': 'Cupping',
  'tape': 'Kinesiology tape',
  'compress': 'Compression',
  'traclum': 'Lumbar traction',
  'traccer': 'Neck traction',
  'cpm': 'Continuous passive motion',
};

const _avoid = SafetyLevel.avoid, _care = SafetyLevel.care;

const List<SafetyRule> kSafetyRules = [
  // ------------------------------------------------------------ pacemaker
  SafetyRule(
    'pacemaker',
    {..._current, 'swd', 'magnet'},
    _avoid,
    why: 'can disturb the device',
  ),
  SafetyRule(
    'pacemaker',
    {'us', 'shock'},
    _avoid,
    areas: _overHeart,
    elsewhere: _care,
    why: 'keep well away from the device',
  ),
  // ---------------------------------------------------- heart, circulation
  SafetyRule(
    'heart',
    _current,
    _avoid,
    areas: {..._overHeart, BodyZone.neck},
    elsewhere: _care,
    why: 'current near the heart or neck can affect its rhythm',
  ),
  SafetyRule(
    'heart',
    {'us', 'shock'},
    _care,
    areas: _overHeart,
    why: 'not over the heart',
  ),
  SafetyRule('heart', {'contrast', 'swd'}, _care, why: 'extra load on it'),
  SafetyRule(
    'heart-failure',
    {'compress'},
    _avoid,
    why: 'pushes fluid back to the heart',
  ),
  SafetyRule(
    'heart-failure',
    {..._current, 'contrast', 'swd', ..._traction},
    _care,
    why: 'check with their doctor first',
  ),
  SafetyRule(
    'bp',
    {'contrast', 'traccer', 'nmes', 'eneedle'},
    _care,
    why: 'measure it before and after',
  ),
  SafetyRule(
    'clot',
    {
      ..._hands,
      ..._current,
      ..._heat,
      ..._move,
      'dry',
      'us',
      'shock',
      'magnet',
      'compress',
    },
    _avoid,
    why: 'can move the clot',
  ),
  SafetyRule(
    'circulation',
    {..._heat, 'cold', 'compress'},
    _avoid,
    why: 'the skin and muscle can be harmed',
  ),
  SafetyRule(
    'circulation',
    {'us', 'shock', 'iastm', 'cupping', 'dry', 'eneedle'},
    _care,
    why: 'heals slowly',
  ),
  SafetyRule(
    'varicose',
    {'friction', 'iastm', 'cupping', 'shock'},
    _avoid,
    why: 'the veins can bleed',
  ),
  SafetyRule(
    'varicose',
    {'massage', 'release', 'trigger', 'dry', 'eneedle'},
    _care,
    why: 'not over the veins',
  ),
  SafetyRule('cold-reaction', _cold, _avoid, why: 'cold can set it off'),
  // ---------------------------------------------------------------- lungs
  SafetyRule(
    'lungs',
    _needles,
    _care,
    areas: {BodyZone.neck, BodyZone.upback, BodyZone.shoulder, BodyZone.chest},
    why: 'the lung is close, and a leak would be more serious',
  ),
  SafetyRule('lungs', {'traclum'}, _care, why: 'the belt can restrict breath'),
  SafetyRule('tb', {'swd'}, _avoid, why: 'heat can make it active'),
  SafetyRule(
    'tb',
    _traction,
    _avoid,
    why: 'rule out tuberculosis of the spine first',
  ),
  SafetyRule(
    'tb',
    {'mob'},
    _avoid,
    areas: _spine,
    why: 'rule out tuberculosis of the spine first',
  ),
  // --------------------------------------------------------------- nerves
  SafetyRule(
    'epilepsy',
    _current,
    _avoid,
    areas: {BodyZone.head, BodyZone.neck},
    elsewhere: _care,
    why: 'not near the head or neck',
  ),
  SafetyRule(
    'numb',
    {..._heat, 'cold', ..._current, 'us'},
    _avoid,
    why: 'they would not feel a burn',
  ),
  SafetyRule(
    'numb',
    {'iastm', 'cupping', 'friction', 'shock', 'compress', 'tape'},
    _care,
    why: 'they may not feel harm to the skin',
  ),
  SafetyRule(
    'neuro',
    {..._heat, 'cold', ..._current, 'us'},
    _care,
    why: 'check feeling in the skin first',
  ),
  SafetyRule(
    'neuro',
    {'traccer'},
    _care,
    why: 'check for spinal cord signs first',
  ),
  SafetyRule(
    'neck-dizzy',
    {'traccer'},
    _avoid,
    why: 'the arteries of the neck may be affected',
  ),
  SafetyRule(
    'neck-dizzy',
    {'mob', 'holdrelax'},
    _avoid,
    areas: {BodyZone.neck},
    why: 'the arteries of the neck may be affected',
  ),
  SafetyRule(
    'neck-dizzy',
    {'massage', 'trigger', 'release', 'dry', 'eneedle'},
    _care,
    areas: {BodyZone.neck},
    why: 'the arteries of the neck may be affected',
  ),
  // ---------------------------------------------------------------- bones
  SafetyRule(
    'metal',
    {'swd'},
    _avoid,
    elsewhere: _care,
    why: 'metal heats up in the field',
  ),
  SafetyRule(
    'metal',
    {'magnet', 'shock', 'mob'},
    _care,
    why: 'know where it is',
  ),
  SafetyRule(
    'joint-replacement',
    {'swd'},
    _avoid,
    elsewhere: _care,
    why: 'metal heats up in the field',
  ),
  SafetyRule(
    'joint-replacement',
    {'us', 'shock'},
    _avoid,
    why: 'cement and plastic can be damaged',
  ),
  SafetyRule(
    'joint-replacement',
    {'mob', 'holdrelax', 'magnet', 'dry', 'eneedle'},
    _care,
    why: 'stay inside the surgeon’s limits, and keep it clean',
  ),
  SafetyRule(
    'fracture',
    {..._hands, ..._move, ..._traction, 'nmes', 'shock'},
    _avoid,
    why: 'can move it',
  ),
  SafetyRule(
    'fracture',
    {'us', 'hot', 'swd', 'contrast', 'dry', 'eneedle'},
    _care,
    why: 'check it is healing first',
  ),
  SafetyRule(
    'spine-surgery',
    {'us', ..._traction},
    _avoid,
    why: 'the spinal cord may be less protected',
  ),
  SafetyRule(
    'spine-surgery',
    {'mob', 'dry', 'eneedle', 'shock', 'swd'},
    _care,
    why: 'know what was done and when',
  ),
  SafetyRule('osteoporosis', _traction, _avoid, why: 'the bones can break'),
  SafetyRule(
    'osteoporosis',
    {'mob', 'shock', 'holdrelax'},
    _care,
    why: 'the bones can break',
  ),
  SafetyRule(
    'arthritis',
    {'traccer'},
    _avoid,
    why: 'the top of the neck can be unstable',
  ),
  SafetyRule(
    'arthritis',
    {'mob', 'traclum', ..._heat},
    _care,
    why: 'not while the joint is hot and swollen',
  ),
  // ----------------------------------------------------------------- skin
  SafetyRule(
    'wound',
    {
      ..._hands,
      ..._needles,
      ..._pads,
      'us',
      'shock',
      'hot',
      'wax',
      'contrast',
      'tape',
    },
    _avoid,
    why: 'not over broken skin',
  ),
  SafetyRule(
    'wound',
    {'cold', 'swd', 'ir', 'compress'},
    _care,
    why: 'keep it off the broken skin',
  ),
  SafetyRule(
    'skin-infection',
    {
      ..._hands,
      ..._needles,
      ..._pads,
      'us',
      'shock',
      'hot',
      'wax',
      'contrast',
      'tape',
      'compress',
    },
    _avoid,
    why: 'can spread it',
  ),
  SafetyRule('skin-infection', {'swd', 'ir'}, _care, why: 'can worsen it'),
  SafetyRule(
    'lymph',
    {..._needles, 'cupping'},
    _avoid,
    why: 'high risk of infection',
  ),
  SafetyRule(
    'lymph',
    {..._heat, 'iastm', 'friction', 'massage'},
    _care,
    why: 'can increase the swelling',
  ),
  SafetyRule(
    'skin-reaction',
    {..._pads, 'us', 'tape', 'wax'},
    _care,
    why: 'use a kind they do not react to',
  ),
  // -------------------------------------------------------------- general
  SafetyRule(
    'diabetes',
    {..._heat, 'cold', ..._current, 'us'},
    _care,
    why: 'check feeling and skin first',
  ),
  SafetyRule(
    'diabetes',
    {..._needles, 'cupping', 'iastm'},
    _care,
    why: 'heals slowly',
  ),
  SafetyRule('cancer', {'swd', 'magnet'}, _avoid, why: 'not with a cancer'),
  SafetyRule(
    'cancer',
    {..._current, 'us', 'laser', 'shock', ..._warm},
    _avoid,
    elsewhere: _care,
    why: 'not over the cancer; ask their doctor first',
  ),
  SafetyRule(
    'cancer',
    {..._hands, ..._needles, 'mob', ..._traction},
    _avoid,
    elsewhere: _care,
    why: 'the cancer may be in the bone or tissue; ask their doctor first',
  ),
  SafetyRule(
    'fever',
    {..._needles, ..._heat, ..._hands, ..._traction},
    _avoid,
    why: 'wait until it has gone and its cause is known',
  ),
  SafetyRule(
    'fever',
    {'mob', 'cpm', 'holdrelax', 'us', 'shock'},
    _care,
    why: 'rule out an infected joint first',
  ),
  SafetyRule('pregnant', {'swd', 'magnet', 'shock'}, _avoid, why: 'not safe'),
  SafetyRule(
    'pregnant',
    {..._current, 'us', 'laser'},
    _avoid,
    areas: _overWomb,
    elsewhere: _care,
    why: 'not over the belly, low back or pelvis',
  ),
  SafetyRule('pregnant', {'traclum'}, _avoid, why: 'the belt presses on it'),
  SafetyRule(
    'pregnant',
    {'dry'},
    _care,
    why: 'agree it with them and their doctor',
  ),
  SafetyRule(
    'pregnant',
    {'hot', 'ir', 'cupping', 'mob', 'massage', 'trigger'},
    _care,
    areas: _overWomb,
    why: 'gently over the low back and pelvis',
  ),
  SafetyRule(
    'iud',
    {'swd'},
    _avoid,
    areas: _overWomb,
    why: 'metal heats up in the field',
  ),
  SafetyRule(
    'cannot-tell',
    {..._heat, 'cold', ..._current},
    _avoid,
    why: 'they could be burned without anyone knowing',
  ),
  SafetyRule(
    'cannot-tell',
    {'us', 'shock', ..._needles, ..._traction, 'cupping'},
    _care,
    why: 'watch them the whole time',
  ),
  SafetyRule(
    'needle-fear',
    _needles,
    _care,
    why: 'agree it first, and treat them lying down',
  ),
  // ------------------------------------------------------------ medicines
  SafetyRule(
    'thinners',
    {'iastm', 'cupping', 'shock', 'friction'},
    _avoid,
    why: 'can bleed or bruise badly',
  ),
  SafetyRule(
    'thinners',
    {..._needles, 'massage', 'trigger', 'release', 'mob'},
    _care,
    why: 'can bleed or bruise',
  ),
  SafetyRule(
    'bleeding',
    {'iastm', 'cupping', 'shock', 'friction', ..._needles},
    _avoid,
    why: 'can bleed or bruise badly',
  ),
  SafetyRule(
    'bleeding',
    {'massage', 'trigger', 'release', 'mob'},
    _care,
    why: 'can bleed or bruise',
  ),
  SafetyRule(
    'steroids',
    {..._traction, 'mob', 'shock', 'iastm', 'cupping', 'friction'},
    _care,
    why: 'bone and skin can be weak',
  ),
  SafetyRule(
    'light-sensitive',
    {'laser', 'ir'},
    _avoid,
    why: 'the skin can burn',
  ),
  // ------------------------------------------------------------ red flags
  SafetyRule(
    'flag:trauma',
    {..._move, ..._traction, 'shock', 'friction', 'cupping', 'nmes'},
    _avoid,
    why: 'rule out a fracture first',
  ),
  SafetyRule(
    'flag:bladder-bowel',
    {..._traction, 'mob'},
    _avoid,
    why: 'needs a doctor today',
  ),
  SafetyRule(
    'flag:saddle-anaesthesia',
    {..._traction, 'mob'},
    _avoid,
    why: 'needs a doctor today',
  ),
  SafetyRule(
    'flag:progressive-weakness',
    {..._traction, 'mob'},
    _avoid,
    why: 'needs a doctor first',
  ),
  SafetyRule(
    'flag:bilateral-leg',
    {..._traction, 'mob'},
    _avoid,
    why: 'rule out pressure on the spinal cord first',
  ),
  // ------------------------------------------------------------------ age
  SafetyRule(
    'child',
    {'us', 'shock', 'swd'},
    _care,
    why: 'not over growing bone ends',
  ),
];

/// What stands against one treatment for one patient.
class TreatmentSafety {
  const TreatmentSafety(this.level, this.reasons, this.unasked);

  final SafetyLevel level;

  /// The worst first: "Metal implant (knee, right): metal heats up…".
  final List<({SafetyLevel level, String text})> reasons;

  /// What would matter here and was never asked.
  final List<HealthItem> unasked;

  /// "Do not use here. Metal implant (knee, right): metal heats up…"
  String get text => switch (level) {
    SafetyLevel.clear => level.label,
    SafetyLevel.unknown =>
      '${level.label}: ${_few([for (final h in unasked) h.name])}',
    _ => '${level.label}. ${[for (final r in reasons) r.text].join('. ')}.',
  };

  static String _few(List<String> l) => l.length <= 3
      ? l.join(', ')
      : '${l.take(3).join(', ')} and ${l.length - 3} more';
}

/// Whether treatment [id] suits this patient at [at] (null when the place is
/// not known: then every place counts).
TreatmentSafety treatmentSafety(HealthCheck h, String id, BodyPlace? at) {
  final reasons = <({SafetyLevel level, String text})>[];
  final unasked = <String>{};
  for (final r in kSafetyRules) {
    if (!r.on.contains(id)) continue;
    final flag = r.cause.startsWith('flag:') ? r.cause.substring(5) : null;
    final item = healthItemById(r.cause);
    final String name;
    if (flag != null) {
      if (h.screening.answerFor(flag) != FlagAnswer.present) continue;
      name = kFlagNames[flag]!;
    } else if (r.cause == 'child') {
      if (h.age == null || h.age! < 1 || h.age! >= 18) continue;
      name = 'Under 18';
    } else {
      if (!h.items.contains(item)) continue;
      switch (h.answer(r.cause)) {
        case FlagAnswer.absent:
          continue;
        case FlagAnswer.notAsked:
          if (r.areas == null ||
              r.elsewhere != null ||
              at == null ||
              r.areas!.contains(at.zone)) {
            unasked.add(r.cause);
          }
          continue;
        case FlagAnswer.present:
          name = h.line(item!);
      }
    }

    var level = r.level;
    var why = r.why;
    if (r.areas case final areas?) {
      if (at != null && !areas.contains(at.zone)) {
        if (r.elsewhere == null) continue;
        level = r.elsewhere!;
      }
    } else if (item != null && item.placed) {
      final places = h.placesOf(r.cause);
      if (places.isEmpty) {
        why = '$why. Say where it is';
      } else if (at != null) {
        final n = [
          for (final p in places) p.to(at, wholeLimb: item.wholeLimb),
        ].reduce((a, b) => a.index < b.index ? a : b);
        if (n == Nearness.away) {
          if (r.elsewhere == null) continue;
          level = r.elsewhere!;
        } else if (n == Nearness.near) {
          level = SafetyLevel.care;
          why = 'close by; $why';
        }
      }
    }
    reasons.add((level: level, text: '$name: $why'));
  }
  // One line per cause and advice, the worst first.
  final seen = <String>{};
  reasons
    ..sort((a, b) => b.level.index.compareTo(a.level.index))
    ..retainWhere((r) => seen.add(r.text));
  final missing = [
    for (final i in h.items)
      if (unasked.contains(i.id)) i,
  ];
  return TreatmentSafety(
    reasons.isNotEmpty
        ? reasons.first.level
        : missing.isNotEmpty
        ? SafetyLevel.unknown
        : SafetyLevel.clear,
    reasons,
    missing,
  );
}

const Map<String, String> kFlagNames = {
  'trauma': 'Significant injury',
  'bladder-bowel': 'Bladder or bowel changes',
  'saddle-anaesthesia': 'Saddle numbness',
  'progressive-weakness': 'Weakness getting worse',
  'bilateral-leg': 'Symptoms down both legs',
};

/// The same for a machine in the electrotherapy log ([kMachineOf]'s ids) at a
/// typed site.
TreatmentSafety machineSafety(HealthCheck h, String modalityId, String site) {
  final place = BodyPlace.ofSite(site);
  final id = modalityId == 'traction'
      ? (place?.zone == BodyZone.neck ? 'traccer' : 'traclum')
      : kMachineOf.entries.firstWhere((e) => e.value == modalityId).key;
  return treatmentSafety(h, id, place);
}

/// The 3D page's areas.
const List<String> kBodyAreas = [
  'neck',
  'neckc',
  'shoulder',
  'upback',
  'elbow',
  'forearm',
  'hand',
  'lowback',
  'hip',
  'thigh',
  'ham',
  'knee',
  'calf',
  'ankle',
  'heel',
  'foot',
];

/// Every treatment on every area, for the 3D page. The same few sentences
/// repeat, so they are listed once: `{texts: [[level, text]], at:
/// {treatment: {"knee|R": index}}}`.
Map<String, dynamic> safetyTable(HealthCheck h) {
  final texts = <(String, String), int>{};
  final at = {
    for (final id in kSafetyTreatments.keys)
      id: {
        for (final a in kBodyAreas)
          for (final side in const ['L', 'R'])
            '$a|$side': () {
              final s = treatmentSafety(
                h,
                id,
                BodyPlace.ofTreatment({'area': a, 'side': side}),
              );
              return texts.putIfAbsent((
                s.level.name,
                s.text,
              ), () => texts.length);
            }(),
      },
  };
  return {
    'texts': [
      for (final t in texts.keys) [t.$1, t.$2],
    ],
    'at': at,
  };
}
