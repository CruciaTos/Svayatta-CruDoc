import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/revenue/domain/doctor_work.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';

final _now = DateTime(2026, 11, 3, 8);

Visit _visit(
  String id,
  String patient,
  DateTime at, {
  String doctor = '',
  VisitStatus status = VisitStatus.scheduled,
}) => Visit.fromMap({
  'patientId': patient,
  'attendingDoctorUid': doctor,
  'status': status.name,
}, id: id).copyWith(scheduledStart: at, status: status);

UntreatedPatient _open(String patient) => UntreatedPatient(
  patientId: patient,
  items: [
    UntreatedItem(
      key: 'k$patient',
      group: UntreatedGroup.noPlan,
      label: 'Decay',
      teeth: const ['36'],
      since: DateTime(2026, 9, 1),
      rank: 2,
      older: false,
    ),
  ],
);

List<Advice> _advise({required bool dentist}) => advise(
  AdvisorSnapshot(
    dentist: dentist,
    now: _now,
    hours: WorkingHours(clinic: const {}, confirmed: true),
    visits: [
      _visit('v2', 'b', DateTime(2026, 11, 3, 15)),
      _visit('v1', 'a', DateTime(2026, 11, 3, 10, 30)),
      _visit('v3', 'c', DateTime(2026, 11, 4, 10)),
    ],
    queue: const [],
    patients: const {
      'a': AdvisorPatient(name: 'Asha'),
      'b': AdvisorPatient(name: 'Bela'),
      'c': AdvisorPatient(name: 'Chetan'),
    },
    untreated: [_open('a'), _open('b'), _open('c')],
  ),
);

void main() {
  test('morning list: today only, by time, dentists only', () {
    final today = _advise(
      dentist: true,
    ).singleWhere((a) => a.kind == AdviceKind.openWorkToday);
    expect(today.rows.map((r) => r.patientId), ['a', 'b']);
    expect(today.rows.first.title, contains('10:30 AM'));
    expect(today.rows.first.subtitle, 'Decay, tooth 36');
    // Not named a second time on the findings card.
    final findings = _advise(
      dentist: true,
    ).singleWhere((a) => a.kind == AdviceKind.findingNoPlan);
    expect(findings.rows.map((r) => r.patientId), ['c']);
    expect(
      _advise(dentist: false).map((a) => a.kind),
      isNot(contains(AdviceKind.openWorkToday)),
    );
  });

  test('doctor numbers count only what names a doctor', () {
    final day = DateTime(2026, 11, 2, 11);
    RadReport report(String id, String by) => RadReport.fromJson({
      'id': id,
      'status': 'finalised',
      'signedBy': by,
      'signedAt': day.millisecondsSinceEpoch,
    });
    final work = clinicWork(
      doctors: [(uid: 'x', name: 'Asha Rao'), (uid: 'y', name: 'Dr. Vik')],
      visits: [
        _visit('1', 'p1', day, doctor: 'x', status: VisitStatus.completed),
        _visit('2', 'p1', day, doctor: 'x', status: VisitStatus.completed),
        _visit('3', 'p2', day, status: VisitStatus.completed),
        _visit('4', 'p3', day, doctor: 'y'),
      ],
      studies: const [],
      reports: [report('a', 'Dr Asha Rao'), report('b', '')],
      span: DateSpan(DateTime(2026, 11, 1), DateTime(2026, 11, 4)),
    );
    expect(work.doctors.map((d) => d.patients), [1, 0]);
    expect(work.patientsNotRecorded, 1);
    expect(work.doctors.first.reportsSigned, 1);
    expect(work.reportsNotRecorded, 1);
  });
}
