// What is asked about a patient's health, and what is known.
//
// One history for the whole clinic. The physio's answers, the dentist's and
// what the patient filled in on their own page are read together, and each
// sees only the questions for their own work. A question is asked when a
// treatment or procedure needs it (`treatmentSafety`, `questionsFor`), and
// answered once. One nobody asked is never read as "no", also not after "No
// health problems": people forget.
//
// Cancer, steroids and fever are also red flags. The physio's answer lives
// with the red flags (`HealthItem.flag`), so each question has one answer
// wherever it is asked.

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart'
    show omAllergyText;
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

enum HealthGroup {
  heart('Heart and circulation'),
  lungs('Lungs'),
  nerves('Nerves and brain'),
  bones('Bones, joints and implants'),
  skin('Skin'),
  general('General health'),
  medicines('Medicines');

  const HealthGroup(this.label);
  final String label;
}

enum AskedBy { physio, dentist, both }

/// One thing to ask.
class HealthItem {
  const HealthItem(
    this.id,
    this.group,
    this.label, {
    this.short = '',
    this.placed = false,
    this.wholeLimb = false,
    this.notForMen = false,
    this.flag,
    this.on = AskedBy.physio,
  });

  /// Stable, never reused: a saved check stores this id.
  final String id;
  final HealthGroup group;
  final String label;

  /// How a reason names it: "metal implant". Falls back to [label].
  final String short;

  /// Where it is matters, so it is asked.
  final bool placed;

  /// It counts for the whole arm or leg, not only the spot.
  final bool wholeLimb;

  final bool notForMen;

  /// The red flag that holds this answer.
  final String? flag;

  /// Whose work it matters to.
  final AskedBy on;

  bool isFor({required bool dentist}) =>
      on == AskedBy.both || on == (dentist ? AskedBy.dentist : AskedBy.physio);

  String get name => short.isEmpty ? lowerFirst(label) : short;
}

const List<HealthItem> kHealthItems = [
  // ------------------------------------------------ heart and circulation
  HealthItem(
    'pacemaker',
    HealthGroup.heart,
    'Pacemaker or other electrical implant',
    short: 'pacemaker or electrical implant',
    on: AskedBy.both,
  ),
  HealthItem('heart', HealthGroup.heart, 'Heart disease', on: AskedBy.both),
  HealthItem('heart-failure', HealthGroup.heart, 'Heart failure'),
  HealthItem('bp', HealthGroup.heart, 'Uncontrolled high blood pressure'),
  HealthItem(
    'clot',
    HealthGroup.heart,
    'Blood clot in a vein (DVT)',
    short: 'blood clot',
    placed: true,
    wholeLimb: true,
  ),
  HealthItem(
    'circulation',
    HealthGroup.heart,
    'Poor blood supply to an arm or leg',
    short: 'poor blood supply',
    placed: true,
    wholeLimb: true,
  ),
  HealthItem('varicose', HealthGroup.heart, 'Varicose veins', placed: true),
  HealthItem(
    'cold-reaction',
    HealthGroup.heart,
    'Raynaud’s, or a bad reaction to cold',
    short: 'Raynaud’s or a reaction to cold',
  ),
  // ---------------------------------------------------------------- lungs
  HealthItem(
    'lungs',
    HealthGroup.lungs,
    'Asthma, COPD or other lung disease',
    short: 'lung disease',
  ),
  HealthItem(
    'tb',
    HealthGroup.lungs,
    'Tuberculosis, now being treated',
    short: 'active tuberculosis',
  ),
  // --------------------------------------------------------------- nerves
  HealthItem(
    'epilepsy',
    HealthGroup.nerves,
    'Epilepsy or fits',
    on: AskedBy.both,
  ),
  HealthItem(
    'numb',
    HealthGroup.nerves,
    'Numb or reduced feeling',
    short: 'numb skin',
    placed: true,
  ),
  HealthItem(
    'neuro',
    HealthGroup.nerves,
    'Stroke, or a brain or spinal cord condition',
    short: 'brain or spinal cord condition',
  ),
  HealthItem(
    'neck-dizzy',
    HealthGroup.nerves,
    'Dizzy, faint or double vision on moving the neck',
    short: 'dizziness on moving the neck',
  ),
  // ---------------------------------------------------------------- bones
  HealthItem(
    'metal',
    HealthGroup.bones,
    'Metal plate, screws or rod',
    short: 'metal implant',
    placed: true,
  ),
  HealthItem(
    'joint-replacement',
    HealthGroup.bones,
    'Joint replacement',
    placed: true,
  ),
  HealthItem(
    'fracture',
    HealthGroup.bones,
    'Fracture not healed yet, or an unstable joint',
    short: 'unhealed fracture or unstable joint',
    placed: true,
  ),
  HealthItem(
    'spine-surgery',
    HealthGroup.bones,
    'Back or neck operation',
    placed: true,
  ),
  HealthItem('osteoporosis', HealthGroup.bones, 'Osteoporosis'),
  HealthItem(
    'arthritis',
    HealthGroup.bones,
    'Rheumatoid or other inflammatory arthritis',
    short: 'inflammatory arthritis',
  ),
  // ----------------------------------------------------------------- skin
  HealthItem(
    'wound',
    HealthGroup.skin,
    'Open wound, broken or fragile skin',
    short: 'open wound or fragile skin',
    placed: true,
  ),
  HealthItem(
    'skin-infection',
    HealthGroup.skin,
    'Skin infection',
    placed: true,
  ),
  HealthItem(
    'lymph',
    HealthGroup.skin,
    'Lymph swelling of an arm or leg',
    short: 'lymph swelling',
    placed: true,
    wholeLimb: true,
  ),
  HealthItem(
    'skin-reaction',
    HealthGroup.skin,
    'Reacts to tape, pads, gel or wax',
    short: 'skin reaction to tape, pads, gel or wax',
  ),
  // -------------------------------------------------------------- general
  HealthItem('diabetes', HealthGroup.general, 'Diabetes', on: AskedBy.both),
  HealthItem(
    'cancer',
    HealthGroup.general,
    'Cancer, now or in the past',
    short: 'cancer',
    placed: true,
    flag: 'cancer-history',
  ),
  HealthItem(
    'fever',
    HealthGroup.general,
    'Fever or infection now',
    flag: 'fever-infection',
  ),
  HealthItem(
    'pregnant',
    HealthGroup.general,
    'Pregnant, or may be',
    short: 'pregnancy',
    notForMen: true,
    on: AskedBy.both,
  ),
  HealthItem(
    'iud',
    HealthGroup.general,
    'Copper or metal coil (IUD)',
    short: 'metal coil (IUD)',
    notForMen: true,
  ),
  HealthItem(
    'cannot-tell',
    HealthGroup.general,
    'Cannot say if something is too hot or hurts',
    short: 'cannot say if it is too hot or hurts',
  ),
  HealthItem(
    'needle-fear',
    HealthGroup.general,
    'Afraid of needles, or has fainted with one',
    short: 'fear of needles',
  ),
  // ------------------------------------------------------------ medicines
  HealthItem(
    'thinners',
    HealthGroup.medicines,
    'Blood thinners',
    on: AskedBy.both,
  ),
  HealthItem(
    'bleeding',
    HealthGroup.medicines,
    'Bleeding disorder',
    on: AskedBy.both,
  ),
  HealthItem(
    'steroids',
    HealthGroup.medicines,
    'Long-term steroids',
    flag: 'steroid-use',
    on: AskedBy.both,
  ),
  HealthItem(
    'light-sensitive',
    HealthGroup.medicines,
    'Medicine that makes skin sensitive to light',
    short: 'light-sensitising medicine',
  ),
  // -------------------------------------------------------------- dentist
  HealthItem(
    'heart-valve',
    HealthGroup.heart,
    'Artificial heart valve, or a past infection of the heart',
    short: 'heart valve or past heart infection',
    on: AskedBy.dentist,
  ),
  HealthItem(
    'liver',
    HealthGroup.general,
    'Liver disease or hepatitis',
    on: AskedBy.dentist,
  ),
  HealthItem(
    'jaw-radiation',
    HealthGroup.general,
    'Radiotherapy to the head or neck',
    on: AskedBy.dentist,
  ),
  HealthItem(
    'bone-medicine',
    HealthGroup.medicines,
    'Tablets or injections for weak bones',
    short: 'medicine for weak bones',
    on: AskedBy.dentist,
  ),
  HealthItem(
    'numbing-reaction',
    HealthGroup.medicines,
    'Bad reaction to a numbing injection',
    on: AskedBy.dentist,
  ),
];

/// What a tick on the dentist's medical history form means here. High blood
/// pressure is left out: here it is asked whether it is controlled.
const Map<String, String> kDentalConditions = {
  'Diabetes': 'diabetes',
  'Asthma': 'lungs',
  'Epilepsy': 'epilepsy',
  'Bleeding disorder': 'bleeding',
  'Hepatitis': 'liver',
  'Pregnancy': 'pregnant',
  'Cancer / radiotherapy': 'cancer',
};

HealthItem? healthItemById(String id) =>
    kHealthItems.where((h) => h.id == id).firstOrNull;

/// What the patient answered on their own page (kind `healthForm`)
/// `{askedAt, at, answers: {itemId: bool}, medicines, allergies}`.
class HealthForm {
  const HealthForm(this.record);

  final DentalRecord record;

  /// When they sent it; null while it is still to come.
  DateTime? get at => DateTime.tryParse(record.str('at'));
  DateTime? get askedAt => DateTime.tryParse(record.str('askedAt'));

  bool get waiting => askedAt != null && (at == null || at!.isBefore(askedAt!));

  Map<String, FlagAnswer> get answers => {
    if (record.data['answers'] case final Map<dynamic, dynamic> m)
      for (final e in m.entries)
        '${e.key}': e.value == true ? FlagAnswer.present : FlagAnswer.absent,
  };

  String get medicines => record.str('medicines').trim();
  String get allergies => record.str('allergies').trim();
}

/// What is known about one patient's health.
class HealthCheck {
  HealthCheck({
    this.record,
    this.screening = const PhysioScreening(answers: {}, note: '', record: null),
    this.age,
    this.man = false,
    this.dentist = false,
    this.other,
    this.dental,
    this.form,
    DateTime? now,
  }) : now = now ?? DateTime.now();

  /// Out of everything on record: [of] answers with the records of one kind.
  /// For a [dentist] it asks a dentist's questions and saves apart from the
  /// physio's own check.
  factory HealthCheck.of(
    Patient patient,
    Iterable<DentalRecord> Function(String kind) of, {
    bool dentist = false,
  }) {
    // Two devices can each start one: the newest wins.
    DentalRecord? newest(String kind) => ([
      ...of(kind),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt))).firstOrNull;
    final physio = newest(RecKind.physioHealth);
    final dentists = newest(RecKind.dentalHealth);
    final form = newest(RecKind.healthForm);
    return HealthCheck(
      record: dentist ? dentists : physio,
      other: dentist ? physio : dentists,
      dental: of(RecKind.omHistory).firstOrNull,
      form: form == null ? null : HealthForm(form),
      screening: screeningOf(of(RecKind.physioScreening)),
      age: patient.age,
      man: patient.gender.trim().toLowerCase() == 'male',
      dentist: dentist,
    );
  }

  /// The kinds [HealthCheck.of] reads.
  static const kinds = [
    RecKind.physioHealth,
    RecKind.dentalHealth,
    RecKind.healthForm,
    RecKind.physioScreening,
    RecKind.omHistory,
  ];

  /// This specialty's own answers, and the other one's.
  final DentalRecord? record;
  final DentalRecord? other;

  /// The dentist's medical history form.
  final DentalRecord? dental;
  final HealthForm? form;
  final PhysioScreening screening;
  final int? age;
  final bool man;
  final bool dentist;
  final DateTime now;

  static Map<dynamic, dynamic> _in(DentalRecord? r, String k) =>
      r?.data[k] is Map ? r!.data[k] as Map : const {};

  Map<dynamic, dynamic> _map(String k) => _in(record, k);

  /// The questions for this patient.
  late final List<HealthItem> items = [
    for (final h in kHealthItems)
      if (h.isFor(dentist: dentist) && !(h.notForMen && man)) h,
  ];

  /// Every answer to [h], and when it was given.
  Iterable<(FlagAnswer, DateTime)> _said(HealthItem h) sync* {
    for (final r in [record, other]) {
      if (r == null) continue;
      final a = FlagAnswer.fromName('${_in(r, 'answers')[h.id]}');
      if (a != FlagAnswer.notAsked) yield (a, r.updatedAt);
    }
    if (h.flag != null && screening.record != null) {
      final a = screening.answerFor(h.flag!);
      if (a != FlagAnswer.notAsked) yield (a, screening.record!.updatedAt);
    }
    if (dental?.data['systemic'] case final List<dynamic> ticked) {
      // Not ticked is not a "no" there.
      if (ticked.any((c) => kDentalConditions[c] == h.id)) {
        yield (FlagAnswer.present, dental!.updatedAt);
      }
    }
    // Until someone here has gone through it, what the patient ticked counts
    // and what they left blank does not.
    if (form?.at case final at?
        when form!.answers[h.id] == FlagAnswer.present) {
      yield (FlagAnswer.present, at);
    }
  }

  /// A pregnancy someone else wrote down long ago is asked about again.
  bool _old(HealthItem h, DateTime at) =>
      h.id == 'pregnant' && now.difference(at).inDays > 280;

  late final Map<String, FlagAnswer> _answers = {
    for (final h in kHealthItems)
      h.id:
          ([
                for (final s in _said(h))
                  if (!_old(h, s.$2)) s,
              ]..sort((a, b) {
                // The newest answer counts; of two as new, the "yes".
                final n = b.$2.compareTo(a.$2);
                return n != 0 ? n : b.$1.index.compareTo(a.$1.index);
              }))
              .firstOrNull
              ?.$1 ??
          FlagAnswer.notAsked,
  };

  FlagAnswer answer(String id) => _answers[id] ?? FlagAnswer.notAsked;

  bool has(String id) => answer(id) == FlagAnswer.present;

  /// "Any health problems?": 'yes', 'no', [part] when only a treatment's
  /// questions were asked, or empty in a check from before it was asked.
  String get problems => record?.str('problems') ?? '';

  /// The patient sent answers nobody of this specialty has gone through yet.
  bool get toReview =>
      form?.at != null && record?.str('reviewed') != form!.record.str('at');

  /// Where it is, when that was said.
  List<BodyPlace> placesOf(String id) => [
    if ((_map('places')[id] ?? _in(other, 'places')[id])
        case final List<dynamic> l)
      for (final e in l) ?BodyPlace.parse('$e'),
  ];

  List<HealthItem> get present => [
    for (final h in items)
      if (has(h.id)) h,
  ];

  int get unasked => [
    for (final h in items)
      if (answer(h.id) == FlagAnswer.notAsked) h,
  ].length;

  /// The check was gone through, not only a treatment's few questions.
  bool get started => record != null && problems != part;
  static const part = 'part';

  /// The day it was last gone through or confirmed.
  DateTime? get confirmedAt =>
      DateTime.tryParse(record?.str('confirmedAt') ?? '') ?? record?.updatedAt;

  String get medicines => [
    record?.str('medicines') ?? '',
    other?.str('medicines') ?? '',
    form?.medicines ?? '',
  ].firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
  String get surgeries => record?.str('surgeries') ?? '';

  /// Every allergy anyone wrote down. "None" when asked and there are none;
  /// null when nobody asked.
  String? get allergyText {
    // Once the physio has gone through the patient's words, theirs count.
    final checked =
        (dentist ? other : record)?.str('reviewed') == form?.record.str('at');
    final sent = form?.at == null || checked ? '' : form!.allergies;
    final said = [
      ownAllergyText,
      omAllergyText(dental),
      if (sent.isNotEmpty)
        RegExp(
              r'^(none|nil|no|na|n/a)\W*$',
              caseSensitive: false,
            ).hasMatch(sent)
            ? 'None'
            : sent,
    ].nonNulls;
    final seen = <String>{};
    final named = [
      for (final t in said)
        if (t != 'None' && seen.add(t.toLowerCase())) t,
    ];
    return named.isNotEmpty
        ? named.join(', ')
        : said.isEmpty
        ? null
        : 'None';
  }

  /// What the physio wrote.
  String? get ownAllergyText {
    final r = dentist ? other : record;
    final t = (r?.str('allergies') ?? '').trim();
    if (t.isNotEmpty) return t;
    return r?.data['noAllergies'] == true ? 'None' : null;
  }

  /// "Metal implant (knee, right)".
  String line(HealthItem h) {
    final places = placesOf(h.id);
    final n = h.name[0].toUpperCase() + h.name.substring(1);
    return places.isEmpty
        ? n
        : '$n (${[for (final p in places) lowerFirst(p.label)].join('; ')})';
  }

  static Map<String, dynamic> toData({
    required Map<String, FlagAnswer> answers,
    required Map<String, List<BodyPlace>> places,
    required String medicines,
    required String surgeries,
    required String allergies,
    required bool noAllergies,
    required DateTime confirmedAt,
    String problems = '',

    /// Which of the patient's own forms was gone through.
    String reviewed = '',

    /// Also the answers that belong to the red flags.
    bool all = false,
  }) => {
    if (problems.isNotEmpty) 'problems': problems,
    if (reviewed.isNotEmpty) 'reviewed': reviewed,
    'answers': {
      for (final e in answers.entries)
        if (e.value != FlagAnswer.notAsked &&
            (all || healthItemById(e.key)?.flag == null))
          e.key: e.value.name,
    },
    'places': {
      for (final e in places.entries)
        if (e.value.isNotEmpty && answers[e.key] == FlagAnswer.present)
          e.key: [for (final p in e.value) p.code],
    },
    'medicines': medicines,
    'surgeries': surgeries,
    'allergies': allergies,
    'noAllergies': noAllergies && allergies.isEmpty,
    'confirmedAt': confirmedAt.toIso8601String(),
  };
}
