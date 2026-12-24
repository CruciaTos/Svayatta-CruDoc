// What a physiotherapist asks about the patient's health before treating.
//
// Asked once per patient and confirmed at later visits. An item nobody asked
// about is never read as "no": the treatment check says so instead.
//
// Cancer, steroids and fever are also red flags. Their answer lives with the
// red flags (`HealthItem.flag`), so each question has one answer wherever it
// is asked.

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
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

  String get name => short.isEmpty ? lowerFirst(label) : short;
}

const List<HealthItem> kHealthItems = [
  // ------------------------------------------------ heart and circulation
  HealthItem(
    'pacemaker',
    HealthGroup.heart,
    'Pacemaker or other electrical implant',
    short: 'pacemaker or electrical implant',
  ),
  HealthItem('heart', HealthGroup.heart, 'Heart disease'),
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
  HealthItem('epilepsy', HealthGroup.nerves, 'Epilepsy or fits'),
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
  HealthItem('diabetes', HealthGroup.general, 'Diabetes'),
  HealthItem('kidney', HealthGroup.general, 'Kidney disease'),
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
  HealthItem('thinners', HealthGroup.medicines, 'Blood thinners'),
  HealthItem('bleeding', HealthGroup.medicines, 'Bleeding disorder'),
  HealthItem(
    'steroids',
    HealthGroup.medicines,
    'Long-term steroids',
    flag: 'steroid-use',
  ),
  HealthItem(
    'light-sensitive',
    HealthGroup.medicines,
    'Medicine that makes skin sensitive to light',
    short: 'light-sensitising medicine',
  ),
];

HealthItem? healthItemById(String id) =>
    kHealthItems.where((h) => h.id == id).firstOrNull;

/// What is known about one patient's health.
class HealthCheck {
  HealthCheck({
    this.record,
    this.screening = const PhysioScreening(answers: {}, note: '', record: null),
    this.age,
    this.man = false,
  });

  factory HealthCheck.of(
    Patient patient, {
    Iterable<DentalRecord> health = const [],
    Iterable<DentalRecord> screening = const [],
  }) {
    // Two devices can each start one: the newest wins.
    final all = [...health]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return HealthCheck(
      record: all.firstOrNull,
      screening: screeningOf(screening),
      age: patient.age,
      man: patient.gender.trim().toLowerCase() == 'male',
    );
  }

  final DentalRecord? record;
  final PhysioScreening screening;
  final int? age;
  final bool man;

  Map<dynamic, dynamic> _map(String k) =>
      record?.data[k] is Map ? record!.data[k] as Map : const {};

  /// The questions for this patient.
  late final List<HealthItem> items = [
    for (final h in kHealthItems)
      if (!(h.notForMen && man)) h,
  ];

  FlagAnswer answer(String id) {
    final flag = healthItemById(id)?.flag;
    return flag != null
        ? screening.answerFor(flag)
        : FlagAnswer.fromName('${_map('answers')[id]}');
  }

  bool has(String id) => answer(id) == FlagAnswer.present;

  /// Where it is, when that was said.
  List<BodyPlace> placesOf(String id) => [
    if (_map('places')[id] case final List<dynamic> l)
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

  bool get started => record != null;

  /// The day it was last gone through or confirmed.
  DateTime? get confirmedAt =>
      DateTime.tryParse(record?.str('confirmedAt') ?? '') ?? record?.updatedAt;

  String get medicines => record?.str('medicines') ?? '';
  String get surgeries => record?.str('surgeries') ?? '';

  /// "None" when asked and there are none; null when nobody asked.
  String? get allergyText {
    final t = (record?.str('allergies') ?? '').trim();
    if (t.isNotEmpty) return t;
    return record?.data['noAllergies'] == true ? 'None' : null;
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
  }) => {
    'answers': {
      for (final e in answers.entries)
        if (e.value != FlagAnswer.notAsked &&
            healthItemById(e.key)?.flag == null)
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
