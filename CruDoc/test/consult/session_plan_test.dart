import 'package:doctor_management_app/features/consult/data/consult_parts.dart';
import 'package:doctor_management_app/features/consult/data/session_plan.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:flutter_test/flutter_test.dart';

DentalRecord _plan(
  String id, {
  String session = '',
  String from = '',
  String treatment = 'IFT',
  required DateTime at,
}) => DentalRecord(
  id: id,
  patientId: 'p',
  kind: RecKind.sessionPlan,
  data: {
    'session': session,
    'from': from,
    'treatment': treatment,
    'exercises': '',
    'check': '',
  },
  recordedAt: at,
  createdAt: at,
  updatedAt: at,
);

Patient _patient({String phone = '98765 43210', String gender = 'Female'}) =>
    Patient(
      id: 'p',
      doctorId: 'd',
      firstName: 'Asha',
      lastName: 'Rao',
      phone: phone,
      email: '',
      gender: gender,
      dateOfBirth: DateTime(1990),
      diagnosis: const [],
      notes: '',
      packageBalance: 0,
      isArchived: false,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  final monday = DateTime(2026, 12, 21, 18);
  final friday = DateTime(2026, 12, 25, 10);

  group('the plan for a session', () {
    test('is the one written at the end of the last session', () {
      final p = planFor([_plan('a', from: 'mon', at: monday)], 'fri');
      expect(p?.treatment, 'IFT');
    });

    test('is not the one just written for the next session', () {
      final recs = [_plan('a', from: 'fri', at: friday)];
      expect(planFor(recs, 'fri'), isNull);
      expect(planAfter(recs, 'fri')?.treatment, 'IFT');
    });

    test('stays with the session it was used in', () {
      final recs = [
        _plan('a', session: 'mon', treatment: 'TENS', at: monday),
        _plan('b', from: 'mon', at: friday),
      ];
      expect(planFor(recs, 'mon')?.treatment, 'TENS');
      expect(planFor(recs, 'fri')?.treatment, 'IFT');
    });

    test('is dropped when a visit was finished since', () {
      final recs = [_plan('a', from: 'mon', at: monday)];
      expect(planFor(recs, 'fri', lastSeen: monday), isNotNull);
      expect(planFor(recs, 'fri', lastSeen: DateTime(2026, 12, 23)), isNull);
    });

    test('is nothing when nothing was planned', () {
      expect(planFor(const [], 'fri'), isNull);
      expect(planFor([_plan('a', treatment: '', at: monday)], 'fri'), isNull);
    });

    test('falls back to what was put on the 3D body for the visit', () {
      final body = DentalRecord.create('p', RecKind.physioSession, {
        'visitId': 'fri',
        'exercises': [
          {'name': 'Bridge', 'sets': 3, 'reps': 10},
        ],
      });
      expect(
        planFor(const [], 'fri', body: [body])?.exercises,
        contains('Bridge'),
      );
      expect(planFor(const [], 'sat', body: [body]), isNull);
    });

    test('is changed in place, never added twice', () {
      final p = planFor([_plan('a', from: 'mon', at: monday)], 'fri')!;
      final r = p.toRecord('p', session: 'fri', from: p.from);
      expect(r.id, 'a');
      expect(r.str('session'), 'fri');
      expect(r.str('from'), 'mon');
    });
  });

  group('what is asked', () {
    test('everything of a new physiotherapy patient', () {
      expect(consultGaps(patient: _patient(phone: ''), physio: true), [
        ConsultPart.details,
        ConsultPart.story,
        ConsultPart.health,
        ConsultPart.safety,
      ]);
    });

    test('only missing details outside physiotherapy', () {
      expect(consultGaps(patient: _patient(), physio: false), isEmpty);
      expect(consultGaps(patient: _patient(gender: ''), physio: false), [
        ConsultPart.details,
      ]);
    });

    test('the case sheet of a new homeopathy patient', () {
      expect(consultGaps(patient: _patient(), physio: false, homeopath: true), [
        ConsultPart.story,
        ConsultPart.nature,
        ConsultPart.past,
      ]);
    });

    test('nothing twice: an answered flag is left out', () {
      final all = unaskedFlags(null);
      final one = all.first;
      final s = PhysioScreening(
        answers: {one: FlagAnswer.absent},
        note: '',
        record: null,
      );
      expect(unaskedFlags(s), all.difference({one}));
    });

    test('a health check from an earlier day is confirmed, not redone', () {
      final h = HealthCheck.of(
        _patient(),
        (kind) => [
          if (kind == RecKind.physioHealth)
            DentalRecord.create(
              'p',
              RecKind.physioHealth,
              HealthCheck.toData(
                answers: {'pacemaker': FlagAnswer.absent},
                places: const {},
                medicines: '',
                surgeries: '',
                allergies: '',
                noAllergies: true,
                confirmedAt: monday,
              ),
            ),
        ],
      );
      expect(healthNeedsConfirming(h, friday), isTrue);
      expect(healthNeedsConfirming(h, monday), isFalse);
    });

    test('a first visit has no finished visit, session or story', () {
      bool first(int n, bool s, bool t) =>
          isFirstConsult(finishedVisits: n, earlierSession: s, hasStory: t);
      expect(first(0, false, false), isTrue);
      expect(first(1, false, false), isFalse);
      expect(first(0, true, false), isFalse);
      expect(first(0, false, true), isFalse);
    });
  });
}
