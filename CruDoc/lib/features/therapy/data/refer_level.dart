// How urgently a patient with red flags should be sent on.
//
// Fixed rules, no AI. They are printed for review in
// docs/physio_refer_rules.md, and a physiotherapist and a doctor must sign
// that page: see [kReferRulesApproval]. Until then every red flag keeps the
// one message it always had, "refer before treating", because a level can
// also make a flag milder.
//
// It never says there are no red flags. At best nothing is noted, and what
// was not asked is said.

import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';

/// Who signed the rules, or null while nobody has. [code] is the one printed
/// on the page they signed: change a rule and it no longer matches (the test
/// checks this). A level shows only once this is set.
const ({String physio, String doctor, String date, String code})?
kReferRulesApproval = null;

enum ReferLevel {
  note('Take note'),
  soon('Refer before treating'),
  emergency('Send to hospital now');

  const ReferLevel(this.label);
  final String label;
}

/// Where a rule comes from.
enum ReferSource {
  spine(
    'S1',
    'IFOMPT, International Framework for Red Flags for Potential Serious '
        'Spinal Pathologies, 2020',
    'https://doi.org/10.2519/jospt.2020.9971',
  ),
  cauda(
    'S2',
    'GIRFT (England), National Suspected Cauda Equina Syndrome Pathway, '
        'February 2023, and its review for physiotherapists, 2024',
    'https://www.csp.org.uk/journal/article/physiotherapy-journal-march-2024/national-suspected-cauda-equina-syndrome-pathway',
  ),
  clot(
    'S3',
    'NICE (England) NG158, Venous thromboembolic diseases',
    'https://www.nice.org.uk/guidance/ng158',
  ),
  chest(
    'S4',
    'NICE (England) CG95, Recent-onset chest pain, updated 2016',
    'https://www.nice.org.uk/guidance/cg95',
  ),
  taught('None', 'Commonly taught. No guideline was looked up for it.', '');

  const ReferSource(this.code, this.label, this.link);

  /// How the review page names it in a table.
  final String code;
  final String label;
  final String link;
}

/// Reads "with every flag of [flags] present, [level]".
class ReferRule {
  const ReferRule(
    this.id,
    this.flags,
    this.level,
    this.says,
    this.source, {
    this.within,
    this.spineOnly = false,
    this.planned = true,
  });

  final String id;

  /// [PhysioFlag] ids. All of them.
  final Set<String> flags;
  final ReferLevel level;
  final String says;
  final ReferSource source;

  /// How soon, in the doctor's words ("today"). The approving doctor sets
  /// one for every [ReferLevel.soon] rule; null while they have not.
  final String? within;

  /// Only with neck or back pain, or when it is not known where the pain is.
  final bool spineOnly;

  /// In the plan of 26 December 2026; the rest were added while building.
  final bool planned;
}

const _now = ReferLevel.emergency, _soon = ReferLevel.soon;

/// The rules, the most urgent first.
const List<ReferRule> kReferRules = [
  ReferRule(
    'bladder-bowel',
    {'bladder-bowel'},
    _now,
    'The nerves at the base of the spine may be pressed. A new change needs '
        'a scan today.',
    ReferSource.cauda,
  ),
  ReferRule(
    'saddle',
    {'saddle-anaesthesia'},
    _now,
    'The nerves at the base of the spine may be pressed. It needs a scan '
        'today.',
    ReferSource.cauda,
  ),
  ReferRule(
    'both-legs-weaker',
    {'bilateral-leg', 'progressive-weakness'},
    _now,
    'Both legs, and getting weaker: the spinal cord or the nerves below it '
        'may be pressed.',
    ReferSource.cauda,
    planned: false,
  ),
  ReferRule(
    'chest-breathless',
    {'chest-pain', 'breathless'},
    _now,
    'Think of the heart, or a clot in the lung. Do not let them travel alone.',
    ReferSource.chest,
  ),
  ReferRule(
    'calf-breathless',
    {'calf-swelling', 'breathless'},
    _now,
    'A clot in the leg may have reached the lung.',
    ReferSource.clot,
    planned: false,
  ),
  ReferRule(
    'breathless',
    {'breathless'},
    _now,
    'Sudden breathlessness with no known cause can be a clot in the lung.',
    ReferSource.clot,
    planned: false,
  ),
  ReferRule(
    'chest-pain',
    {'chest-pain'},
    _soon,
    'If they have the pain now, or had it in the last 12 hours, send them to '
        'hospital now.',
    ReferSource.chest,
    planned: false,
  ),
  ReferRule(
    'weakness',
    {'progressive-weakness'},
    _soon,
    'Weakness that is getting worse needs a doctor to look at the nerves.',
    ReferSource.taught,
  ),
  ReferRule(
    'both-legs',
    {'bilateral-leg'},
    _soon,
    'Ask again about bladder, bowel and saddle numbness. If the leg symptoms '
        'are new, send them to hospital now.',
    ReferSource.cauda,
    planned: false,
  ),
  ReferRule(
    'calf',
    {'calf-swelling'},
    _soon,
    'It may be a clot. Do not massage or exercise the leg.',
    ReferSource.clot,
  ),
  ReferRule(
    'fever-spine',
    {'fever-infection'},
    _soon,
    'Fever with neck or back pain can be an infection of the spine.',
    ReferSource.spine,
    spineOnly: true,
  ),
  ReferRule(
    'fracture',
    {'trauma'},
    _soon,
    'Rule out a fracture before any movement or loading.',
    ReferSource.spine,
  ),
];

/// Flags that alone are only a note. Two or more together mean
/// [ReferLevel.soon].
const Map<String, String> kReferNotes = {
  'cancer-history': 'New bone pain after a cancer needs a scan.',
  'weight-loss': 'Ask how much, over how long, and whether they eat less.',
  'night-pain': 'Ask again at the next visit whether it still wakes them.',
  'fever-infection': 'Ask what the infection was and whether it has gone.',
  'steroid-use': 'Bones can break with little force. Go gently.',
  'unexplained-falls': 'Check balance and the nerves before standing work.',
};

/// Which notes were in the plan; the rest were added while building.
const Set<String> kPlannedNotes = {
  'cancer-history',
  'steroid-use',
  'night-pain',
};

/// What to say when several notes come together.
const kNotesTogether = (
  id: 'notes-together',
  says: 'Together these need a doctor to look for a cause.',
  within: null as String?,
);

/// One reason, with the flags it stands on.
class ReferReason {
  const ReferReason(this.rule, this.level, this.flags, this.says, this.within);

  final String rule;
  final ReferLevel level;
  final List<PhysioFlag> flags;
  final String says;
  final String? within;

  /// "One calf swollen, warm or painful".
  String get found => [for (final f in flags) f.label].join(', ');
}

/// What a screening adds up to.
class ReferAdvice {
  const ReferAdvice(this.reasons, this.notAsked);

  /// The most urgent first; empty when no red flag is present.
  final List<ReferReason> reasons;

  /// Red flags nobody has asked about.
  final List<PhysioFlag> notAsked;

  ReferLevel? get level => reasons.firstOrNull?.level;

  /// "Refer before treating, today". Never "no red flags".
  String get title {
    final r = reasons.firstOrNull;
    if (r != null) {
      return r.within == null ? r.level.label : '${r.level.label}, ${r.within}';
    }
    return notAsked.isEmpty
        ? 'Nothing noted'
        : '${notAsked.length} safety question'
              '${notAsked.length == 1 ? '' : 's'} not asked yet';
  }
}

/// What the flags in [present] add up to. [spinePain] is whether the neck or
/// back hurts, null when nobody has said: that counts as yes.
ReferAdvice referAdvice({
  required Set<String> present,
  required Set<String> asked,
  bool? spinePain,
}) {
  List<PhysioFlag> flags(Iterable<String> ids) => [
    for (final f in kPhysioFlags)
      if (ids.contains(f.id)) f,
  ];
  final reasons = <ReferReason>[];
  final told = <String>{};
  for (final r in kReferRules) {
    if (!present.containsAll(r.flags)) continue;
    if (r.spineOnly && spinePain == false) continue;
    // "Chest pain" adds nothing after "chest pain with breathlessness".
    if (told.containsAll(r.flags)) continue;
    told.addAll(r.flags);
    reasons.add(ReferReason(r.id, r.level, flags(r.flags), r.says, r.within));
  }
  final notes = flags(
    kReferNotes.keys.where((id) => present.contains(id) && !told.contains(id)),
  );
  if (notes.length > 1) {
    reasons.add(
      ReferReason(
        kNotesTogether.id,
        ReferLevel.soon,
        notes,
        kNotesTogether.says,
        kNotesTogether.within,
      ),
    );
  } else {
    for (final n in notes) {
      reasons.add(
        ReferReason(n.id, ReferLevel.note, [n], kReferNotes[n.id]!, null),
      );
    }
  }
  return ReferAdvice(reasons, [
    for (final f in physioFlagsOf(FlagKind.red))
      if (!asked.contains(f.id)) f,
  ]);
}
