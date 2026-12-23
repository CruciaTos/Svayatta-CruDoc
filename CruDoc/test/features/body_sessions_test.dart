import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';

class _Repo extends DentalRecordsRepository {
  final rows = <String, DentalRecord>{};

  @override
  Future<List<DentalRecord>> forPatient(
    String d,
    String p,
    String kind,
  ) async => [
    for (final r in rows.values)
      if (r.patientId == p && r.kind == kind) r,
  ];

  @override
  Future<void> save(String doctorId, DentalRecord r) async => rows[r.id] = r;
}

Visit _visit(String id, DateTime at, [VisitStatus s = VisitStatus.scheduled]) =>
    Visit(
      id: id,
      doctorId: 'd',
      patientId: 'p',
      scheduledStart: at,
      durationMinutes: 30,
      address: '',
      status: s,
      createdAt: at,
      updatedAt: at,
    );

Map<String, dynamic> _finding(String id) => {
  'id': id,
  'status': 'affected',
  'condition': 'Strain',
  'pain': 3,
};
Map<String, dynamic> _exercise(String id) => {
  'exerciseId': id,
  'name': id,
  'sets': 3,
  'reps': 10,
  'hold': 0,
  'perDay': 1,
};

void main() {
  // Records are stamped with the real time, so the visits hang around it.
  final n = DateTime.now();
  final noon = DateTime(n.year, n.month, n.day, 12);
  final last = _visit('last', noon.subtract(const Duration(days: 7)));
  final next = _visit('next', noon.add(const Duration(days: 7)));

  Future<BodySessionBook> open(_Repo repo, List<Visit> visits) async {
    final b = BodySessionBook(
      repo: repo,
      doctorId: 'd',
      patientId: 'p',
      clock: () => noon,
      visits: visits,
    );
    await b.load();
    return b;
  }

  List<String> ids(BodySessionBook b, BodySession s) => [
    for (final f in b.findings(s)) f.id,
  ];

  test('each session keeps its own exercises and treatments', () async {
    final repo = _Repo();
    var b = await open(repo, [last, next]);
    expect([for (final s in b.sessions) s.key], hasLength(3));
    b.setExercises(b.byKey('last'), [_exercise('a')]);
    b.setExercises(b.byKey('next'), [_exercise('b'), _exercise('c')]);
    b.setTreatments(b.byKey('next'), [
      {'id': 'us', 'name': 'Ultrasound', 'place': 'Shoulder', 'side': 'R'},
    ]);
    await b.saved;
    b = await open(repo, [last, next]);
    expect(b.byKey('last').exercises.map((e) => e.exerciseId), ['a']);
    expect(b.byKey('next').exercises.map((e) => e.exerciseId), ['b', 'c']);
    expect(b.byKey('next').treatments.single.where, 'Shoulder, right');
    expect(b.byKey('next').summary, '2 exercises, 1 treatment');
    expect(b.today.exercises, isEmpty);
    expect(repo.rows, hasLength(2));
  });

  test('a past session is changed on its own, the chart stays', () async {
    final repo = _Repo();
    var b = await open(repo, [last]);
    b.setFindings(b.today, [_finding('m_now_l')]);
    b.setFindings(b.byKey('last'), [_finding('m_then_l')]);
    await b.saved;
    b = await open(repo, [last]);
    expect(ids(b, b.today), ['m_now_l']);
    expect(ids(b, b.byKey('last')), ['m_then_l']);
  });

  test('a chart from before sessions stays with its day', () async {
    final repo = _Repo();
    final old = noon.subtract(const Duration(days: 20));
    repo.rows['c'] = DentalRecord(
      id: 'c',
      patientId: 'p',
      kind: RecKind.muscleChart,
      data: {
        'findings': [_finding('m_old_l')],
      },
      recordedAt: old,
      createdAt: old,
      updatedAt: old,
    );
    var b = await open(repo, [last]);
    expect(ids(b, b.byKey('last')), ['m_old_l']);
    b.setFindings(b.today, [_finding('m_new_l')]);
    await b.saved;
    b = await open(repo, [last]);
    expect(ids(b, b.today), ['m_new_l']);
    expect(ids(b, b.byKey('last')), ['m_old_l']);
  });

  test('a visit booked later that day takes over the day record', () async {
    final repo = _Repo();
    var b = await open(repo, const []);
    b.setExercises(b.today, [_exercise('a')]);
    await b.saved;
    final late = _visit('v', noon.add(const Duration(hours: 2)));
    b = await open(repo, [late]);
    expect(b.today.key, 'v');
    expect(b.today.exercises.single.exerciseId, 'a');
    b.setExercises(b.today, [_exercise('a'), _exercise('b')]);
    await b.saved;
    expect(repo.rows.values.single.str('visitId'), 'v');
  });

  test('a cancelled visit shows only when something was recorded', () async {
    final repo = _Repo();
    var b = await open(repo, [last]);
    b.setExercises(b.byKey('last'), [_exercise('a')]);
    await b.saved;
    final off = _visit('last', last.scheduledStart, VisitStatus.cancelled);
    b = await open(repo, [off]);
    expect(b.byKey('last').exercises, hasLength(1));
    expect(b.sessions, hasLength(2));
    b = await open(_Repo(), [off]);
    expect(b.sessions.single.label, 'Today');
  });

  test('two visits in one day are told apart by the time', () async {
    final b = await open(_Repo(), [
      _visit('am', noon.subtract(const Duration(hours: 3))),
      _visit('pm', noon.add(const Duration(hours: 1))),
    ]);
    expect(b.sessions.map((s) => s.label), [
      'Today, 1:00 PM',
      'Today, 9:00 AM',
    ]);
    expect(b.today.key, 'pm');
  });
}
