import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';

/// One question of the first assessment, answered by tapping. The ids are
/// stored, so they are never reused.
enum IntakeQuestion {
  onset('How did it start?', {
    'gradual': 'Slowly, no clear cause',
    'sudden': 'Suddenly',
    'injury': 'After an injury',
    'surgery': 'After an operation',
  }, one: true),
  since('How long ago?', {
    'acute': 'Under 6 weeks',
    'subacute': '6 to 12 weeks',
    'chronic': 'Over 3 months',
  }, one: true),
  feels('What does it feel like?', {
    'ache': 'Aching',
    'sharp': 'Sharp',
    'burning': 'Burning',
    'shooting': 'Shooting down the limb',
    'tingling': 'Tingling or numb',
    'stiff': 'Stiff',
    'giving-way': 'Giving way',
    'locking': 'Catching or locking',
  }),
  timing('When is it worst?', {
    'morning-short': 'Morning, under 30 min',
    'morning-long': 'Morning, over 30 min',
    'first-steps': 'First steps after rest',
    'evening': 'By evening',
    'night': 'At night',
    'constant': 'All the time',
  }),
  worse('What makes it worse?', {
    'sitting': 'Sitting',
    'standing': 'Standing',
    'walking': 'Walking',
    'bending': 'Bending',
    'lifting': 'Lifting',
    'stairs': 'Stairs',
    'squatting': 'Squatting',
    'running': 'Running',
    'overhead': 'Reaching up',
    'gripping': 'Gripping',
    'turning-neck': 'Turning the neck',
    'side-lying': 'Lying on it',
    'cough': 'Coughing or sneezing',
    'rest': 'Resting',
  }),
  better('What eases it?', {
    'rest': 'Rest',
    'moving': 'Moving about',
    'lying': 'Lying down',
    'sitting': 'Sitting',
    'bending': 'Bending forward',
    'heat': 'Heat',
    'cold': 'Cold',
    'medicine': 'Painkillers',
    'nothing': 'Nothing',
  }),
  past('Tried before?', {
    'none': 'Nothing yet',
    'physio': 'Physiotherapy',
    'medicine': 'Medicines',
    'injection': 'Injection',
    'surgery': 'Operation',
    'other': 'Other treatment',
  }),
  work('What do their days involve?', {
    'desk': 'Desk work',
    'standing': 'Standing',
    'lifting': 'Lifting',
    'driving': 'Driving',
    'home': 'Housework',
    'sport': 'Sport',
    'study': 'Study',
    'retired': 'Retired',
  });

  const IntakeQuestion(this.label, this.options, {this.one = false});
  final String label;
  final Map<String, String> options;

  /// Only one answer.
  final bool one;
}

/// The story of one problem, as the patient told it (kind `physioIntake`).
class FirstAssessment {
  const FirstAssessment(this.record);

  final DentalRecord record;

  String get problem => record.str('problem');
  String get limits => record.str('limits');
  DateTime get at => record.recordedAt;

  List<BodyPlace> get places => [
    if (record.data['places'] case final List<dynamic> l)
      for (final e in l) ?BodyPlace.parse('$e'),
  ];

  /// Whether the neck or back is part of it; null when no place was marked.
  bool? get spinal {
    const spine = {BodyZone.neck, BodyZone.upback, BodyZone.lowback};
    final p = places;
    return p.isEmpty ? null : p.any((x) => spine.contains(x.zone));
  }

  /// Only answers the app still offers.
  Set<String> answers(IntakeQuestion q) => {
    if (record.data[q.name] case final List<dynamic> l)
      for (final e in l)
        if (q.options.containsKey(e)) e as String,
  };

  bool said(IntakeQuestion q, String id) => answers(q).contains(id);

  /// "Aching, stiff", or empty.
  String line(IntakeQuestion q) {
    final a = answers(q);
    final t = [
      for (final e in q.options.entries)
        if (a.contains(e.key)) e.value,
    ];
    return [
      for (final (i, s) in t.indexed) i == 0 ? s : lowerFirst(s),
    ].join(', ');
  }

  static Map<String, dynamic> toData({
    required String problem,
    required List<BodyPlace> places,
    required Map<IntakeQuestion, Set<String>> answers,
    required String limits,
  }) => {
    'problem': problem,
    'places': [for (final p in places) p.code],
    for (final e in answers.entries)
      if (e.value.isNotEmpty) e.key.name: [...e.value],
    'limits': limits,
  };
}

/// Newest problem first.
List<FirstAssessment> firstAssessments(Iterable<DentalRecord> recs) =>
    [for (final r in recs) FirstAssessment(r)]
      ..sort((a, b) => b.at.compareTo(a.at));
