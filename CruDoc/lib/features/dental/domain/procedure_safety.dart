// What to settle before a dental procedure, or before handing over a
// prescription, from the patient's medicines, conditions and allergies.
//
// Fixed rules, no AI. They are printed for review in
// docs/dental_safety_rules.md, and a dentist must sign that page before any of
// this is shown to a clinic: see [kDentalRulesApproval]. The app never says a
// procedure is safe. At best nothing is noted, and what was never asked is
// said. The dentist always decides.

import 'package:doctor_management_app/features/dental/domain/drug_groups.dart';

/// The dentist who signed the rules, or null while nobody has. [code] is the
/// one printed on the page they signed: change a rule and it no longer
/// matches, so the rules need signing again (the test checks this).
///
/// Nothing may show these rules to a clinic while this is null.
const ({String name, String registration, String date, String code})?
kDentalRulesApproval = null;

enum CheckLevel {
  before('Before starting'),
  care('Take care');

  const CheckLevel(this.label);
  final String label;
}

/// What a procedure involves, as far as the rules care.
enum Touch {
  bleeds('It bleeds'),
  surgery('Surgery or a larger wound'),
  bone('It opens the jaw bone'),
  gum('It moves the gum or reaches the root tip'),
  injection('Local anaesthetic'),
  xray('X-ray');

  const Touch(this.label);
  final String label;
}

/// A condition the rules look for.
enum Condition {
  diabetes('Diabetes'),
  valve('Artificial heart valve or past heart infection'),
  pregnancy('Pregnancy'),
  radiotherapy('Radiotherapy to the head or neck'),
  cancer('Cancer'),
  bleeding('Bleeding disorder'),
  kidney('Kidney disease'),
  liver('Liver disease or hepatitis'),
  heart('Heart disease'),
  stroke('Stroke'),
  bones('Osteoporosis');

  const Condition(this.label);
  final String label;
}

/// Which condition each choice on the medical history form means.
const Map<String, Condition> kConditionChoices = {
  'Diabetes': Condition.diabetes,
  'Pregnancy': Condition.pregnancy,
  'Bleeding disorder': Condition.bleeding,
  'Hepatitis': Condition.liver,
  'Liver disease': Condition.liver,
  'Kidney disease': Condition.kidney,
  'Heart disease': Condition.heart,
  'Artificial heart valve or past heart infection': Condition.valve,
  'Stroke': Condition.stroke,
  'Osteoporosis': Condition.bones,
  'Cancer / radiotherapy': Condition.cancer,
  'Radiotherapy to head or neck': Condition.radiotherapy,
};

/// The same conditions in ordinary notes.
final Map<Condition, RegExp> kConditionWords = {
  Condition.diabetes: _words(r'diabet\w*|dm|t[12]dm|type [12] dm|iddm|niddm'),
  Condition.valve: _words(
    r'(artificial|prosthetic|mechanical|metal|tissue) (heart )?valves?|'
    r'valve replace\w*|valve repair\w*|replaced (heart )?valves?|'
    r'(mitral|aortic) valve|avr|mvr|tavi|endocarditis',
  ),
  Condition.pregnancy: _words(
    r'pregnan\w*|expecting a baby|trimester|antenatal',
  ),
  Condition.radiotherapy: _words(
    r'radiotherapy|radiation (therapy|treatment)|irradiat\w+',
  ),
  Condition.cancer: _words(
    r'cancer|carcinoma|chemo\w*|leuk\w*mia|lymphoma|myeloma|malignan\w+',
  ),
  Condition.bleeding: _words(
    r'bleeding disorder|ha?emophili\w+|von willebrand\w*|low platelets?|'
    r'thrombocytop\w+|itp',
  ),
  Condition.kidney: _words(r'ckd|kidney|renal|dialysis'),
  Condition.liver: _words(r'liver|cirrhosis|hepatitis|jaundice|hbsag|hcv'),
  Condition.heart: _words(
    r'heart (disease|attack|failure|problem|patient|surgery)|cardiac|angina|'
    r'(?<!surgical )(?<!radiographic )stents?|angioplasty|bypass|cabg|ihd|'
    r'cad(?!\W?cam)|atrial fibrillation|afib|'
    r'pacemaker|ptca|h/?o mi|myocardial infarction',
  ),
  Condition.stroke: _words(r'strokes?|cva|tia|paralysis attack'),
  Condition.bones: _words(r'osteopor\w+|osteopenia|weak bones|paget\W?s'),
};

RegExp _words(String s) =>
    RegExp('(?<![a-z])(?:$s)(?![a-z])', caseSensitive: false);

/// Where a rule comes from.
enum RuleSource {
  sdcepBlood(
    'S1',
    'SDCEP (Scotland), Management of Dental Patients Taking Anticoagulants or '
        'Antiplatelet Drugs, 2nd edition, March 2022',
    'https://sdcep.org.uk/published-guidance/anticoagulants-and-antiplatelets/',
  ),
  sdcepJaw(
    'S2',
    'SDCEP (Scotland), Oral Health Management of Patients at Risk of '
        'Medication-related Osteonecrosis of the Jaw, March 2017, confirmed '
        'March 2024',
    'https://www.sdcep.org.uk/published-guidance/medication-related-osteonecrosis-of-the-jaw/',
  ),
  ada(
    'S3',
    'American Dental Association, Antibiotic Prophylaxis Prior to Dental '
        'Procedures, with the American Heart Association statement of 2021',
    'https://www.ada.org/resources/research/science-and-research-institute/oral-health-topics/antibiotic-prophylaxis',
  ),
  taught('None', 'Commonly taught. No guideline was looked up for it.', '');

  const RuleSource(this.code, this.label, this.link);

  /// How the review page names it in a table.
  final String code;
  final String label;
  final String link;
}

/// Reads "when [when] is found, before a procedure with any of [on], say
/// [says]".
class ProcedureRule {
  const ProcedureRule(
    this.id,
    this.when,
    this.on,
    this.level,
    this.says,
    this.source, {
    this.unless = const {},
    this.planned = true,
  });

  final String id;

  /// A set of [DrugGroup]s, a [Condition], or an [Allergy].
  final Object when;

  /// Empty: every procedure.
  final Set<Touch> on;

  /// Not when the procedure also has one of these: a stricter rule speaks.
  final Set<Touch> unless;
  final CheckLevel level;
  final String says;
  final RuleSource source;

  /// In the plan of 26 December 2026; the rest were added while building and
  /// need the dentist's yes all the more.
  final bool planned;
}

/// An allergy to a [DrugGroup].
class Allergy {
  const Allergy(this.group);
  final DrugGroup group;
}

const _before = CheckLevel.before, _care = CheckLevel.care;

const List<ProcedureRule> kProcedureRules = [
  ProcedureRule(
    'warfarin',
    {DrugGroup.vitaminK},
    {Touch.bleeds},
    _before,
    'Check a recent INR: from the last 24 hours, or 72 hours if it has been '
        'steady. At 4 or above, delay or refer. Do not stop the medicine without '
        'the prescribing doctor.',
    RuleSource.sdcepBlood,
  ),
  ProcedureRule(
    'doac-surgery',
    {DrugGroup.doac},
    {Touch.surgery},
    _before,
    'Bleeding risk. Agree the timing of the dose with the prescribing doctor, '
        'treat early in the day, and plan local measures. INR is not a suitable '
        'test.',
    RuleSource.sdcepBlood,
  ),
  ProcedureRule(
    'doac',
    {DrugGroup.doac},
    {Touch.bleeds},
    _care,
    'Bleeding risk. Treat early in the day and plan local measures. INR is '
        'not a suitable test. Do not stop the medicine without the prescribing '
        'doctor.',
    RuleSource.sdcepBlood,
    unless: {Touch.surgery},
  ),
  ProcedureRule(
    'heparin',
    {DrugGroup.heparin},
    {Touch.bleeds},
    _before,
    'Ask the dose and what it is for. On a treatment dose, or if unsure, '
        'speak to the prescribing doctor first.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'antiplatelet',
    {DrugGroup.antiplatelet},
    {Touch.bleeds},
    _care,
    'Expect longer bleeding and plan local measures. Do not stop the medicine '
        'without the prescribing doctor.',
    RuleSource.sdcepBlood,
  ),
  ProcedureRule(
    'thinner-unnamed',
    {DrugGroup.thinner},
    {Touch.bleeds},
    _before,
    'Ask which blood thinner it is, or see the strip. The advice differs for '
        'each kind.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'thinners-together',
    {...DrugGroup.anticoagulants, DrugGroup.antiplatelet},
    {Touch.bleeds},
    _before,
    'More than one kind of blood thinner. Speak to the prescribing doctor '
        'about the bleeding risk first.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'jaw',
    {DrugGroup.jaw},
    {Touch.bone},
    _before,
    'Risk of the jaw bone not healing. Ask which medicine, for how long, '
        'whether it was for cancer, and about steroids. Past use counts: at any '
        'time for tablets and yearly drips, in the last 9 months for denosumab.',
    RuleSource.sdcepJaw,
  ),
  ProcedureRule(
    'radiotherapy',
    Condition.radiotherapy,
    {Touch.bone},
    _before,
    'If it was to the head or neck, the bone may not heal. Get specialist '
        'advice first.',
    RuleSource.taught,
  ),
  ProcedureRule(
    'cancer',
    Condition.cancer,
    {Touch.bone},
    _before,
    'Ask about radiotherapy to the head or neck, bone-strengthening '
        'injections, and recent chemotherapy.',
    RuleSource.sdcepJaw,
    planned: false,
  ),
  ProcedureRule(
    'bones',
    Condition.bones,
    {Touch.bone},
    _care,
    'No bone medicine is listed. Ask about tablets for bones, and about '
        'six-monthly or yearly injections.',
    RuleSource.sdcepJaw,
    planned: false,
  ),
  ProcedureRule(
    'diabetes',
    Condition.diabetes,
    {Touch.surgery, Touch.bone},
    _care,
    'Ask about recent sugar control.',
    RuleSource.taught,
  ),
  ProcedureRule(
    'valve',
    Condition.valve,
    {Touch.gum},
    _before,
    'Check whether antibiotic cover is needed.',
    RuleSource.ada,
  ),
  ProcedureRule(
    'pregnancy',
    Condition.pregnancy,
    {Touch.bleeds, Touch.injection, Touch.xray},
    _before,
    'Ask how many weeks. Check X-rays and medicines against it.',
    RuleSource.taught,
  ),
  ProcedureRule(
    'bleeding-disorder',
    Condition.bleeding,
    {Touch.bleeds},
    _before,
    'Speak to the doctor who treats it before starting.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'kidney',
    Condition.kidney,
    {Touch.bleeds},
    _care,
    'Can bleed longer. Ask about dialysis, and check doses.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'liver',
    Condition.liver,
    {Touch.bleeds},
    _care,
    'Can bleed longer if the liver is affected. Ask about recent blood tests.',
    RuleSource.sdcepBlood,
    planned: false,
  ),
  ProcedureRule(
    'heart',
    Condition.heart,
    {Touch.bleeds},
    _care,
    'No blood thinner is listed. Ask whether they take one.',
    RuleSource.taught,
    planned: false,
  ),
  ProcedureRule(
    'stroke',
    Condition.stroke,
    {Touch.bleeds},
    _care,
    'No blood thinner is listed. Ask whether they take one.',
    RuleSource.taught,
    planned: false,
  ),
  ProcedureRule(
    'anaesthetic-allergy',
    Allergy(DrugGroup.anaesthetic),
    {Touch.injection},
    _before,
    'This procedure needs local anaesthetic. Find out what the reaction was '
        'before giving any.',
    RuleSource.taught,
  ),
  ProcedureRule(
    'latex-allergy',
    Allergy(DrugGroup.latex),
    {},
    _before,
    'Use latex-free gloves and dam.',
    RuleSource.taught,
  ),
];

/// Reads "when the patient takes [takes] and is prescribed [given], say
/// [says]".
class PrescriptionRule {
  const PrescriptionRule(
    this.id,
    this.takes,
    this.given,
    this.level,
    this.says, {
    this.source = RuleSource.sdcepBlood,
    this.planned = false,
    this.onlyTakes,
    this.onlyGiven,
  });

  final String id;
  final Set<DrugGroup> takes;
  final Set<DrugGroup> given;
  final CheckLevel level;
  final String says;
  final RuleSource source;
  final bool planned;

  /// Only these medicines of the group; null for all of it.
  final Set<String>? onlyTakes;
  final Set<String>? onlyGiven;
}

const List<PrescriptionRule> kPrescriptionRules = [
  PrescriptionRule(
    'warfarin-metronidazole',
    {DrugGroup.vitaminK, DrugGroup.thinner},
    {DrugGroup.metronidazole},
    _before,
    'Makes warfarin much stronger. Choose another medicine, or arrange an INR '
        'check with the prescribing doctor.',
    planned: true,
  ),
  PrescriptionRule(
    'warfarin-azole',
    {DrugGroup.vitaminK, DrugGroup.thinner},
    {DrugGroup.azole},
    _before,
    'Makes warfarin much stronger, even as a mouth gel. Choose another '
        'medicine.',
  ),
  PrescriptionRule(
    'warfarin-antibiotic',
    {DrugGroup.vitaminK, DrugGroup.thinner},
    {
      DrugGroup.penicillin,
      DrugGroup.macrolide,
      DrugGroup.clindamycin,
      DrugGroup.tetracycline,
    },
    _care,
    'INR can rise. Tell the patient, and tell whoever checks their INR.',
  ),
  PrescriptionRule(
    'thinner-painkiller',
    DrugGroup.bloodThinners,
    {DrugGroup.painkiller},
    _before,
    'Raises the bleeding risk. Paracetamol is the usual first choice.',
    planned: true,
  ),
  PrescriptionRule(
    'doac-macrolide',
    {DrugGroup.doac},
    {DrugGroup.macrolide},
    _care,
    'Can raise the bleeding risk. Choose another antibiotic if one suits.',
  ),
  PrescriptionRule(
    'thinner-carbamazepine',
    {DrugGroup.vitaminK, DrugGroup.doac, DrugGroup.antiplatelet},
    {DrugGroup.carbamazepine},
    _before,
    'Can make the blood thinner too weak. Speak to the prescribing doctor '
        'first.',
    onlyTakes: {
      'warfarin',
      'acenocoumarol',
      'phenindione',
      'apixaban',
      'rivaroxaban',
      'dabigatran',
      'edoxaban',
      'ticagrelor',
    },
  ),
  PrescriptionRule(
    'clopidogrel-weaker',
    {DrugGroup.antiplatelet},
    {DrugGroup.omeprazole, DrugGroup.azole, DrugGroup.macrolide},
    _before,
    'Can make clopidogrel too weak. Choose another medicine.',
    onlyTakes: {'clopidogrel'},
    onlyGiven: {'omeprazole', 'fluconazole', 'erythromycin'},
  ),
  PrescriptionRule(
    'ticagrelor-macrolide',
    {DrugGroup.antiplatelet},
    {DrugGroup.macrolide},
    _before,
    'Can make ticagrelor stronger. Choose another antibiotic.',
    onlyTakes: {'ticagrelor'},
    onlyGiven: {'clarithromycin', 'azithromycin'},
  ),
];

/// What allergies and pregnancy say beside any prescription. Not in the list
/// above because the medicine is whatever they react to.
const kSameAllergy = (
  id: 'allergy',
  level: _before,
  says: 'Do not give it. Choose a medicine from another family.',
);
const kPenicillinCephalosporin = (
  id: 'penicillin-cephalosporin',
  level: _before,
  says:
      'Not after a severe or quick reaction to penicillin, such as swelling, '
      'hives or trouble breathing. Ask what happened.',
);
const kPregnantPrescription = (
  id: 'pregnant-prescription',
  level: _before,
  says: 'Check that each medicine suits the weeks of pregnancy.',
);

/// What is known of one patient, from the dental medical history record.
class SafetyHistory {
  const SafetyHistory({
    this.medicines = const [],
    this.conditions = const {},
    this.allergies = const [],
    this.unreadMedicines = const [],
    this.unreadAllergies = const [],
    this.medicinesAsked = false,
    this.conditionsAsked = false,
    this.allergiesAsked = false,
  });

  final List<MedicineFound> medicines;

  /// With the words each came from.
  final Map<Condition, String> conditions;
  final List<MedicineFound> allergies;
  final List<String> unreadMedicines;
  final List<String> unreadAllergies;

  /// False: nobody has asked, which is not the same as none.
  final bool medicinesAsked;
  final bool conditionsAsked;
  final bool allergiesAsked;

  /// Reads the data of a `RecKind.omHistory` record; null when there is none.
  factory SafetyHistory.of(Map<String, dynamic>? data) {
    if (data == null) return const SafetyHistory();
    final reader = _HistoryReader();
    List<String> names(String list, String key) => [
      if (data[list] case final List rows)
        for (final r in rows)
          if (r is Map && '${r[key] ?? ''}'.trim().isNotEmpty)
            '${r[key]}'.trim(),
    ];
    for (final m in names('medications', 'name')) {
      reader.medicine(m);
    }
    for (final a in names('allergies', 'to')) {
      reader.allergy(a);
    }
    final choices = [
      if (data['systemic'] case final List l)
        for (final c in l) '$c',
    ];
    for (final c in choices) {
      final known = kConditionChoices[c];
      if (known != null) reader.conditions[known] = c;
    }
    reader
      ..medicinesAsked |= data['noMedicines'] == true
      ..allergiesAsked |= data['nka'] == true
      ..conditionsAsked |= choices.isNotEmpty || data['noConditions'] == true
      ..notes('${data['systemicNotes'] ?? ''}')
      ..notes('${data['notesText'] ?? ''}');
    return SafetyHistory(
      medicines: reader.medicines,
      conditions: reader.conditions,
      allergies: reader.allergies,
      unreadMedicines: reader.unreadMedicines,
      unreadAllergies: reader.unreadAllergies,
      medicinesAsked: reader.medicinesAsked,
      conditionsAsked: reader.conditionsAsked,
      allergiesAsked: reader.allergiesAsked,
    );
  }

  bool takes(Set<DrugGroup> any) =>
      medicines.any((m) => m.medicine.groups.any(any.contains));
}

/// "None", "nil", "no known allergies": an answer, not a name.
final _none = RegExp(
  r'^(no|none|nil|na|n a|nka|nkda|nothing|not any|no known( drug)? allerg\w*|'
  r'no allerg\w*|no( regular)? (medicines?|medications?|drugs?)|none known)$',
);

/// Allergies no dental item is about.
final _otherAllergy = RegExp(
  r'^(dust|pollens?|peanuts?|nuts?|eggs?|milk|dairy|fish|prawns?|shellfish|'
  r'sea ?food|soy|soya|wheat|gluten|brinjal|cats?|dogs?|mites?|smoke|perfumes?|'
  r'mushrooms?|cold|sun)$',
);

final _not = RegExp(
  r"(?<![a-z])(no|not|nil|never|denies|denied|without|none|negative)(?![a-z])",
  caseSensitive: false,
);
final _relative = RegExp(
  r'(?<![a-z])(family|mother|father|brother|sister|parents?|son|daughter|'
  r'husband|wife|grand\w+|uncle|aunt)(?![a-z])',
  caseSensitive: false,
);
final _allergyWord = RegExp(r'(?<![a-z])allerg\w*', caseSensitive: false);
final _takesWord = RegExp(
  r'(?<![a-z])(takes?|taking|on|uses?|using|started)(?![a-z])',
  caseSensitive: false,
);
final _listLine = RegExp(
  r'^\s*(medicines?|medications?|drugs?|current (?:medicines?|medications?)|'
  r'allerg(?:y|ies)|conditions?)\s*[:=]\s*(.*)$',
  caseSensitive: false,
);

class _HistoryReader {
  final medicines = <MedicineFound>[];
  final conditions = <Condition, String>{};
  final allergies = <MedicineFound>[];
  final unreadMedicines = <String>[];
  final unreadAllergies = <String>[];
  bool medicinesAsked = false, conditionsAsked = false, allergiesAsked = false;

  void medicine(String typed) {
    medicinesAsked = true;
    if (_none.hasMatch(medicineWords(typed).join(' '))) return;
    final r = readMedicine(typed);
    r.found.forEach(_addMedicine);
    unreadMedicines.addAll(r.unread);
  }

  void allergy(String typed) {
    allergiesAsked = true;
    final words = medicineWords(typed).join(' ');
    if (_none.hasMatch(words) || _otherAllergy.hasMatch(words)) return;
    final r = readMedicine(typed);
    for (final f in r.found) {
      if (f.medicine.groups.isNotEmpty) _addAllergy(f);
    }
    if (r.found.isEmpty) unreadAllergies.addAll(r.unread);
  }

  void _addMedicine(MedicineFound f) {
    if (!medicines.any((m) => m.medicine.name == f.medicine.name)) {
      medicines.add(f);
    }
  }

  void _addAllergy(MedicineFound f) {
    if (!allergies.any((m) => m.medicine.name == f.medicine.name)) {
      allergies.add(f);
    }
  }

  /// Ordinary notes. A line that says "Medicines:" or "Allergies:" is a list;
  /// the rest only counts for what it names, so it never means "asked".
  void notes(String text) {
    for (final line in text.split(RegExp(r'\n+|[.;](?=\s|$)'))) {
      final list = _listLine.firstMatch(line);
      final ofConditions = list?[1]!.toLowerCase().startsWith('cond') ?? false;
      if (ofConditions && list![2]!.trim().isNotEmpty) conditionsAsked = true;
      if (list != null && !ofConditions) {
        final what = list[2]!.trim();
        final ofAllergies = list[1]!.toLowerCase().startsWith('allerg');
        for (final item in what.split(RegExp(r'\s*,\s*|\s+and\s+|\s*\+\s*'))) {
          if (item.trim().isEmpty) continue;
          ofAllergies
              // "Penicillin (rash)": the reaction is not a name.
              ? allergy(item.replaceAll(RegExp(r'\(.*?\)'), '').trim())
              : medicine(item.trim());
        }
        continue;
      }
      var allergic = false;
      for (final part in line.split(RegExp(r',|\bbut\b'))) {
        if (_allergyWord.hasMatch(part)) {
          allergic = true;
        } else if (_takesWord.hasMatch(part)) {
          allergic = false;
        }
        if (_relative.hasMatch(part)) continue;
        for (final m in medicinesNamedIn(part)) {
          if (_denied(part, _placeOf(m, part))) continue;
          final f = MedicineFound(m, '${m.name} in the notes');
          allergic ? _addAllergy(f) : _addMedicine(f);
        }
        for (final e in kConditionWords.entries) {
          final hit = e.value.firstMatch(part);
          if (hit == null || _denied(part, hit.start)) continue;
          conditions.putIfAbsent(e.key, () => '${hit[0]} in the notes');
        }
      }
    }
  }

  /// Whether "no", "not on" or the like stands before [at].
  static bool _denied(String part, int at) =>
      _not.hasMatch(part.substring(0, at));

  static int _placeOf(Medicine m, String part) {
    final low = part.toLowerCase();
    for (final n in m.allNames) {
      final i = low.indexOf(n.toLowerCase());
      if (i >= 0) return i;
    }
    return part.length;
  }
}

/// One procedure as the visit reason, plan or log names it.
class PlannedProcedure {
  const PlannedProcedure(this.name, {this.teeth = 1});

  final String name;
  final int teeth;
}

const _visit =
    r'(?:consult\w*|follow[ -]?ups?|review|check-?up|exam\w*|discussion|opinion|'
    r'(?:suture|stitch(?:es)?) removal|post[ -]?op\w*(?: \w+)?)';

/// A visit about the work, not the work: "Implant review", "Review of
/// extraction". Not "Extraction after consultation".
final _visitOnly = RegExp('^$_visit(?![a-z])|(?<!after )(?<![a-z])$_visit\$');
final _visitAside = RegExp('\\([^)]*$_visit[^)]*\\)');
final _xray = RegExp(
  r'x-?ray|\brvg\b|\bopg\b|\biopa\b|cbct|radiograph|bitewing|ceph',
);
final _onImplant = RegExp(
  r'(crown|bridge|denture|prosthe\w+|abutment|impression|cap)\b.*\bimplant|'
  r'implant\b.*\b(crown|bridge|denture|prosthe\w+|abutment|impression|cap|'
  r'loading|maintenance|check)',
);
final _placing = RegExp(r'surg|plac|stage|immediate|insert|extract');
final _softSurgery = RegExp(
  r'biops|fren[eu]\w*ctomy|gingiv\w*ctomy|gingivoplast|operculectomy|'
  r'gum graft|gingival graft|tissue graft|depigment|mucocele|'
  r'recontour|gum contour',
);
final _boneSurgery = RegExp(
  r'surg|impact|\bflap|graft|implant|mini[ -]?screw|\btads?\b|apic(?:o|ec)|'
  r'cyst|enucleat|crown lengthening|sinus|alveol|ridge|osteo|\btori?\b|'
  r'\btorus\b|hemisection|root amputation|transplant|jaw|fracture reduc|'
  r'expos(ure|e) of|canine exposure|coronectomy|socket (pres|graft)|\bprf\b|'
  r'all[ -]on[ -]\w+|pocket reduc|root coverage',
);
final _extraction = RegExp(
  r'extract|exodontia|\bexo\b|\bext\b|tooth removal|remov(al|e) (of )?(\w+ )?'
  r'(tooth|teeth|root stump)|root stump',
);
final _drain = RegExp(r'incision|drain|\bi ?& ?d\b|abscess');
final _deepClean = RegExp(
  r'root plan|\bsrp\b|deep clean|curettage|debridement|subgingival',
);
final _root = RegExp(
  r'root canal|\bre-?rct\b|\brct\b|endodon|pulp|apexif|apexogen',
);
final _clean = RegExp(r'scaling|prophylaxis|cleaning|ultrasonic');
final _numbOnly = RegExp(
  r'filling|restor|composite|amalgam|\bgic\b|glass ionomer|inlay|onlay|'
  r'\bcrowns?\b|bridge|veneer|\bcaps?\b|post core|core build|an(a)?esthe|'
  r'nerve block|loading|abutment|healing cap',
);
final _nothing = RegExp(
  r'brace|aligner|orthodon|retainer|bracket|\bwire|denture|\brpd\b|'
  r'impression|trial|whiten|bleach|polish|fluoride|sealant|photo|scan|'
  r'night ?guard|splint|mouth ?guard|space maintainer|re-?cement|instruct|'
  r'certificate|shade|study model|remov(al|e) of (crown|bridge|brace)|'
  r'(crown|bridge|cap) remov|'
  r'desensiti|jewel',
);

/// Words that say where or how, and no work of their own.
final _where = RegExp(
  r'^(?:[\s\d().#-]|upper|lower|left|right|both|front|back|full mouth|'
  r'quadrant|arch|jaws?|teeth|tooth|molars?|premolars?|canines?|incisors?|'
  r'wisdom|milk|simple|minor|major|single|multiple|visit|sitting|first|new)*$',
);

/// What [name] involves; null when any part of it is not known.
Set<Touch>? touchesOf(String name, {int teeth = 1}) {
  final parts = name
      .toLowerCase()
      .replaceAll(_visitAside, ' ')
      .replaceAll(RegExp(r'i\s*&\s*d\b'), 'incision')
      .replaceAll(RegExp(r'post\s*(?:and|&)\s*core'), 'post core')
      .split(RegExp(r'\s*(?:[+,;/&]|\band\b|\bwith\b)\s*'))
      .where((p) => !_where.hasMatch(p));
  if (parts.isEmpty) return null;
  final out = <Touch>{};
  for (final p in parts) {
    final t = _touchesOfPart(p.trim(), teeth);
    if (t == null) return null;
    out.addAll(t);
  }
  return out;
}

Set<Touch>? _touchesOfPart(String p, int teeth) {
  const wound = {Touch.bleeds, Touch.gum, Touch.injection};
  if (_visitOnly.hasMatch(p)) return const {};
  if (_xray.hasMatch(p)) {
    // "X-ray guided implant" is still an implant.
    final rest = p.replaceAll(_xray, ' ').trim();
    return {Touch.xray, ...?_touchesOfPart(rest, teeth)};
  }
  if (_onImplant.hasMatch(p) && !_placing.hasMatch(p)) {
    return const {Touch.injection};
  }
  if (_softSurgery.hasMatch(p)) return {...wound, Touch.surgery};
  if (_boneSurgery.hasMatch(p)) {
    return {...wound, Touch.surgery, Touch.bone};
  }
  if (_extraction.hasMatch(p)) {
    return {
      ...wound,
      Touch.bone,
      if (teeth > 3 || p.contains('full mouth')) Touch.surgery,
    };
  }
  if (_drain.hasMatch(p) || _deepClean.hasMatch(p)) return wound;
  if (_root.hasMatch(p)) {
    return const {Touch.gum, Touch.injection, Touch.xray};
  }
  if (_clean.hasMatch(p)) return const {Touch.gum};
  // "Crown removal" and "denture repair" before the work they undo.
  if (_nothing.hasMatch(p)) return const {};
  if (_numbOnly.hasMatch(p)) return const {Touch.injection};
  return null;
}

/// One thing to settle, with what it was found in.
class Concern {
  const Concern(this.rule, this.level, this.found, this.says);

  /// The rule's id, for the review record.
  final String rule;
  final CheckLevel level;

  /// "Warf 5 (warfarin)", "Allergic to Latex".
  final String found;
  final String says;

  String get text => '$found: $says';
}

class SafetyCheck {
  const SafetyCheck({
    required this.concerns,
    required this.notAsked,
    required this.unread,
  });

  /// The most pressing first.
  final List<Concern> concerns;

  /// "Medicines not asked yet".
  final List<String> notAsked;

  /// "Not recognised, please check: Xyz 10".
  final List<String> unread;

  bool get isEmpty => concerns.isEmpty && notAsked.isEmpty && unread.isEmpty;

  /// Every line there is to show. Never empty, and never an all-clear.
  List<String> get lines => isEmpty
      ? const ['Nothing noted']
      : [for (final c in concerns) c.text, ...notAsked, ...unread];
}

List<Concern> _sorted(List<Concern> l) => [
  ...l.where((c) => c.level == _before),
  ...l.where((c) => c.level == _care),
];

List<String> _notAsked(SafetyHistory h, {required bool conditions}) => [
  if (!h.medicinesAsked) 'Medicines not asked yet',
  if (conditions && !h.conditionsAsked) 'Medical conditions not asked yet',
  if (!h.allergiesAsked) 'Allergies not asked yet',
];

const _unreadLine = 'Not recognised, please check:';

/// What to settle before [procedures] for a patient with history [h]. A
/// procedure the app does not know, or none at all, gets every check.
SafetyCheck procedureCheck(SafetyHistory h, List<PlannedProcedure> procedures) {
  final touches = <Touch>{};
  final unknown = <String>[];
  for (final p in procedures) {
    final t = touchesOf(p.name, teeth: p.teeth);
    if (t == null) {
      if (p.name.trim().isNotEmpty) unknown.add(p.name.trim());
      touches.addAll(Touch.values);
    } else {
      touches.addAll(t);
    }
  }
  if (procedures.isEmpty) touches.addAll(Touch.values);

  final concerns = <Concern>[];
  for (final r in kProcedureRules) {
    if (r.on.isNotEmpty && !r.on.any(touches.contains)) continue;
    if (r.unless.any(touches.contains)) continue;
    final found = _foundFor(r, h);
    if (found == null) continue;
    var says = r.says;
    if (r.id == 'valve' &&
        h.allergies.any(
          (a) => a.medicine.groups.contains(DrugGroup.penicillin),
        )) {
      says = '$says They are allergic to penicillin, so not amoxicillin.';
    }
    concerns.add(Concern(r.id, r.level, found, says));
  }
  return SafetyCheck(
    concerns: _sorted(concerns),
    // A visit that touches nothing needs no questions first.
    notAsked: touches.isEmpty ? const [] : _notAsked(h, conditions: true),
    unread: [
      for (final p in unknown)
        'Procedure not recognised, so every check is shown: $p',
      if (touches.isNotEmpty) ...[
        for (final m in h.unreadMedicines) '$_unreadLine $m',
        for (final a in h.unreadAllergies) '$_unreadLine allergy to $a',
      ],
    ],
  );
}

/// What makes [r] speak for this patient, in words; null when nothing does.
String? _foundFor(ProcedureRule r, SafetyHistory h) {
  String named(Iterable<MedicineFound> l) =>
      {for (final m in l) m.text}.join(', ');
  switch (r.when) {
    case final Set<DrugGroup> groups:
      final hits = h.medicines.where(
        (m) => m.medicine.groups.any(groups.contains),
      );
      if (hits.isEmpty) return null;
      if (r.id == 'thinners-together') {
        // Two antiplatelets are one kind; anything else mixed is not.
        final kinds = {
          for (final m in hits) ...m.medicine.groups.where(groups.contains),
        };
        if (kinds.length < 2) return null;
      }
      return named(hits);
    case final Condition c:
      final words = h.conditions[c];
      if (words == null) return null;
      if (c == Condition.bones && h.takes(const {DrugGroup.jaw})) return null;
      if ((c == Condition.heart || c == Condition.stroke) &&
          h.takes(DrugGroup.bloodThinners)) {
        return null;
      }
      return words;
    case final Allergy a:
      final hits = h.allergies.where(
        (m) => m.medicine.groups.contains(a.group),
      );
      return hits.isEmpty ? null : 'Allergic to ${named(hits)}';
  }
  return null;
}

/// What to settle before giving [prescribed] to a patient with history [h].
SafetyCheck prescriptionCheck(SafetyHistory h, List<String> prescribed) {
  final given = <MedicineFound>[];
  final unread = <String>[];
  for (final p in prescribed) {
    final r = readMedicine(p);
    given.addAll(r.found);
    unread.addAll(r.unread);
  }
  final concerns = <Concern>[];
  for (final g in given) {
    for (final a in h.allergies) {
      final same =
          a.medicine.name == g.medicine.name ||
          a.medicine.groups.any(
            (x) =>
                DrugGroup.families.contains(x) && g.medicine.groups.contains(x),
          );
      final cousin =
          a.medicine.groups.contains(DrugGroup.penicillin) &&
          g.medicine.groups.contains(DrugGroup.cephalosporin);
      if (same || cousin) {
        final (:id, :level, :says) = same
            ? kSameAllergy
            : kPenicillinCephalosporin;
        concerns.add(
          Concern(id, level, '${g.text}, allergic to ${a.text}', says),
        );
      }
    }
    for (final r in kPrescriptionRules) {
      if (!g.medicine.groups.any(r.given.contains)) continue;
      if (r.onlyGiven?.contains(g.medicine.name) == false) continue;
      final hits = h.medicines.where(
        (m) =>
            m.medicine.groups.any(r.takes.contains) &&
            r.onlyTakes?.contains(m.medicine.name) != false,
      );
      if (hits.isEmpty) continue;
      concerns.add(
        Concern(
          r.id,
          r.level,
          '${g.text}, takes ${{for (final m in hits) m.text}.join(', ')}',
          r.says,
        ),
      );
    }
  }
  final pregnant = h.conditions[Condition.pregnancy];
  if (pregnant != null && prescribed.any((p) => p.trim().isNotEmpty)) {
    final (:id, :level, :says) = kPregnantPrescription;
    concerns.add(Concern(id, level, pregnant, says));
  }
  final seen = <String>{};
  return SafetyCheck(
    concerns: _sorted([
      for (final c in concerns)
        if (seen.add(c.text)) c,
    ]),
    notAsked: _notAsked(h, conditions: false),
    unread: [
      for (final m in unread) '$_unreadLine $m',
      for (final m in h.unreadMedicines) '$_unreadLine $m',
      for (final a in h.unreadAllergies) '$_unreadLine allergy to $a',
    ],
  );
}
