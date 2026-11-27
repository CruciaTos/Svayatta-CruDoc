// The neurological screen: which spinal level the findings point at.
//
// A screen, not a diagnosis. Its job is to answer one question — is there
// loss, and if so at which level — so the physio knows whether to treat, to
// monitor or to refer. Everything here is written to that purpose and
// nothing here names a pathology.
//
// Three deliberate limits:
//
//  * Red flags are not repeated here. Bladder and bowel change, saddle
//    numbness, progressive weakness and bilateral leg symptoms already live
//    in `physio_flags.dart`, where they raise a banner above everything
//    else on the patient's page. Asking them twice in two places is how one
//    copy ends up being the one nobody filled in.
//  * A level is reported as *consistent with* a pattern, never as the
//    diagnosis. One myotome weak in isolation has many explanations, pain
//    inhibition among them.
//  * Brisk reflexes are surfaced on their own, because they point upward
//    rather than at a root, and that changes what happens next.
//
// The level-to-muscle, level-to-reflex and level-to-area mappings are the
// standard ones taught for a screening examination. They need a
// physiotherapist's review before a clinic relies on them.

/// Which limb a level is screened in.
enum NeuroRegion {
  upperLimb('Upper limb', 'Cervical levels'),
  lowerLimb('Lower limb', 'Lumbosacral levels');

  const NeuroRegion(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

/// One spinal level, and the three things checked at it.
class NeuroLevel {
  const NeuroLevel({
    required this.id,
    required this.label,
    required this.region,
    required this.muscleTest,
    required this.sensationArea,
    this.reflex = '',
  });

  final String id;

  /// `C5`, `L4` — what a physio writes.
  final String label;

  final NeuroRegion region;

  /// The movement tested, in the words used at the bedside.
  final String muscleTest;

  /// Where sensation is checked for this level.
  final String sensationArea;

  /// The reflex for this level, or empty where there is none to test.
  ///
  /// Empty is meaningful: C8, T1, L2 and L5 have no reliable screening
  /// reflex, and a form that asked for one anyway would invite an invented
  /// answer.
  final String reflex;

  bool get hasReflex => reflex.isNotEmpty;
}

/// The levels, in the order they are screened.
const List<NeuroLevel> kNeuroLevels = [
  // Upper limb.
  NeuroLevel(
    id: 'c5',
    label: 'C5',
    region: NeuroRegion.upperLimb,
    muscleTest: 'Shoulder abduction — hold the arm out against pressure',
    reflex: 'Biceps',
    sensationArea: 'Outer upper arm, over the deltoid',
  ),
  NeuroLevel(
    id: 'c6',
    label: 'C6',
    region: NeuroRegion.upperLimb,
    muscleTest: 'Elbow bend and wrist extension',
    reflex: 'Brachioradialis',
    sensationArea: 'Thumb and the outer forearm',
  ),
  NeuroLevel(
    id: 'c7',
    label: 'C7',
    region: NeuroRegion.upperLimb,
    muscleTest: 'Elbow straightening and wrist flexion',
    reflex: 'Triceps',
    sensationArea: 'Middle finger',
  ),
  NeuroLevel(
    id: 'c8',
    label: 'C8',
    region: NeuroRegion.upperLimb,
    muscleTest: 'Finger bend — grip against resistance',
    sensationArea: 'Little finger and the inner forearm',
  ),
  NeuroLevel(
    id: 't1',
    label: 'T1',
    region: NeuroRegion.upperLimb,
    muscleTest: 'Finger spread — hold the fingers apart',
    sensationArea: 'Inner upper arm',
  ),

  // Lower limb.
  NeuroLevel(
    id: 'l2',
    label: 'L2',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Hip bend — lift the knee against pressure',
    sensationArea: 'Upper front of the thigh',
  ),
  NeuroLevel(
    id: 'l3',
    label: 'L3',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Knee straightening against pressure',
    reflex: 'Knee',
    sensationArea: 'Lower front of the thigh and the inner knee',
  ),
  NeuroLevel(
    id: 'l4',
    label: 'L4',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Ankle pull-up — lift the foot against pressure',
    reflex: 'Knee',
    sensationArea: 'Inner shin and the inner side of the foot',
  ),
  NeuroLevel(
    id: 'l5',
    label: 'L5',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Big toe lift against pressure',
    sensationArea: 'Outer shin and the top of the foot',
  ),
  NeuroLevel(
    id: 's1',
    label: 'S1',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Ankle push-down, or repeated heel raises',
    reflex: 'Ankle',
    sensationArea: 'Outer side and sole of the foot',
  ),
  NeuroLevel(
    id: 's2',
    label: 'S2',
    region: NeuroRegion.lowerLimb,
    muscleTest: 'Knee bend against pressure',
    reflex: 'Ankle',
    sensationArea: 'Back of the thigh',
  ),
];

/// Signs that point above the nerve root rather than at it.
///
/// Kept separate from the levels because their meaning is different: a weak
/// myotome localises, whereas these ask whether the problem is in the cord
/// or brain at all. One of these present changes the plan regardless of
/// what the levels showed.
class UpperMotorSign {
  const UpperMotorSign(this.id, this.label, this.how);

  final String id;
  final String label;

  /// How it is tested, briefly.
  final String how;
}

const List<UpperMotorSign> kUpperMotorSigns = [
  UpperMotorSign(
    'babinski',
    'Plantar response',
    'Stroke the sole from heel to little toe and across. The big toe '
        'turning upward is abnormal in an adult.',
  ),
  UpperMotorSign(
    'clonus',
    'Ankle clonus',
    'Push the foot briskly upward and hold. More than a couple of beats of '
        'rhythmic movement is abnormal.',
  ),
  UpperMotorSign(
    'hoffmann',
    "Hoffmann's sign",
    'Flick the nail of the middle finger downward. The thumb and index '
        'finger twitching inward is abnormal.',
  ),
  UpperMotorSign(
    'gait',
    'Unsteady or wide-based walking',
    'Watch the patient walk, including heel to toe. New unsteadiness '
        'matters even without the other signs.',
  ),
];

/// The levels of one region, in screening order.
List<NeuroLevel> neuroLevelsOf(NeuroRegion region) => [
  for (final l in kNeuroLevels)
    if (l.region == region) l,
];

/// The level with this id, or null.
NeuroLevel? neuroLevelById(String id) {
  for (final l in kNeuroLevels) {
    if (l.id == id) return l;
  }
  return null;
}
