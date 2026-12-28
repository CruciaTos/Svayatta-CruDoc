import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_builder.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/domain/morning_huddle.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

final _now = DateTime(2026, 12, 28, 9);

Patient _patient(String id) => Patient(
  id: id,
  firstName: id,
  lastName: 'Rao',
  phone: '9820012345',
  gender: 'Female',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2025),
  updatedAt: DateTime(2025),
);

ScheduleItem _row(
  String id,
  int hour, {
  ScheduleStatus status = ScheduleStatus.booked,
  bool linked = true,
  List<ScheduleItem> members = const [],
}) => ScheduleItem(
  id: 'v_$id$hour',
  time: DateTime(2026, 12, 28, hour),
  name: '$id Rao',
  firstName: id,
  status: status,
  patient: linked ? _patient(id) : null,
  members: members,
);

UntreatedPatient _untreated(String id) => UntreatedPatient(
  patientId: id,
  items: [
    UntreatedItem(
      key: 'plan:1',
      group: UntreatedGroup.agreed,
      label: 'Crown',
      teeth: const ['16'],
      since: DateTime(2026, 8, 20),
      rank: 3,
      older: false,
    ),
  ],
);

HuddleRecall _recall(String id, DateTime due) =>
    HuddleRecall(patientId: id, reason: 'Check-up and cleaning', due: due);

MorningHuddle _build(
  List<ScheduleItem> schedule, {
  List<UntreatedPatient> untreated = const [],
  Map<String, double> dues = const {},
  List<HuddleRecall> recalls = const [],
}) => buildMorningHuddle(
  now: _now,
  schedule: schedule,
  untreated: {for (final u in untreated) u.patientId: u},
  dues: dues,
  recalls: recalls,
);

List<String> _names(Iterable<HuddlePatient> p) => [
  for (final x in p) x.visit.firstName,
];

void main() {
  test('puts each pending thing next to the right patient, in visit order', () {
    final h = _build(
      [_row('Asha', 9), _row('Bela', 10), _row('Chitra', 11), _row('Dia', 12)],
      untreated: [_untreated('Bela'), _untreated('NotToday')],
      dues: {'Asha': 4500},
      recalls: [_recall('Chitra', DateTime(2026, 11, 2))],
    );
    expect(_names(h.patients), ['Asha', 'Bela', 'Chitra', 'Dia']);
    expect(_names(h.pending), ['Asha', 'Bela', 'Chitra']);
    expect(h.patients[0].due, 4500);
    expect(h.patients[0].untreated, isNull);
    expect(h.patients[1].untreated!.items.single.label, 'Crown');
    expect(h.patients[2].recalls.single.reason, 'Check-up and cleaning');
    expect(h.patients[3].hasPending, isFalse);
  });

  test('leaves out patients already seen or missed', () {
    final h = _build([
      _row('Asha', 9, status: ScheduleStatus.done),
      _row('Bela', 10, status: ScheduleStatus.missed),
      _row('Chitra', 11, status: ScheduleStatus.waiting),
      _row('Dia', 12, status: ScheduleStatus.skipped),
    ]);
    expect(_names(h.patients), ['Chitra', 'Dia']);
  });

  test('a recall counts from its day, not before', () {
    final h = _build(
      [_row('Asha', 9), _row('Bela', 10)],
      recalls: [
        _recall('Asha', DateTime(2026, 12, 28, 18)),
        _recall('Bela', DateTime(2026, 12, 29)),
      ],
    );
    expect(_names(h.pending), ['Asha']);
  });

  test('the longest overdue recall comes first', () {
    final h = _build(
      [_row('Asha', 9)],
      recalls: [
        _recall('Asha', DateTime(2026, 12, 1)),
        _recall('Asha', DateTime(2026, 6, 1)),
      ],
    );
    expect(h.patients.single.recalls.first.due, DateTime(2026, 6, 1));
  });

  test('two bookings on one day list the patient once, at the first', () {
    final h = _build([_row('Asha', 9), _row('Asha', 16)]);
    expect(h.patients.single.visit.time.hour, 9);
  });

  test('a walk-in without a record is listed with nothing pending', () {
    final h = _build([
      _row('Asha', 9, linked: false),
      _row('Bela', 10, linked: false),
    ]);
    expect(_names(h.patients), ['Asha', 'Bela']);
    expect(h.pending, isEmpty);
  });

  test('patients booked together are each looked up', () {
    Visit visit(String id) => Visit(
      id: 'v$id',
      patientId: id,
      scheduledStart: DateTime(2026, 12, 28, 10),
      durationMinutes: 30,
      address: '',
      status: VisitStatus.scheduled,
      groupId: 'family',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
    final schedule = buildDashboard(
      now: _now,
      queue: const [],
      visits: [visit('Asha'), visit('Bela')],
      patients: [_patient('Asha'), _patient('Bela')],
      revenue: const [],
      medicines: const [],
    ).schedule!;
    expect(schedule, hasLength(1));
    final h = _build(schedule, untreated: [_untreated('Bela')]);
    expect(_names(h.patients), ['Asha', 'Bela']);
    expect(_names(h.pending), ['Bela']);
  });
}
