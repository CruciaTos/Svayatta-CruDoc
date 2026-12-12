import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/learned_durations.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Monday 8 am.
final now = DateTime(2026, 12, 14, 8);
DateTime at(int plus, int h, [int m = 0]) =>
    DateTime(now.year, now.month, now.day + plus, h, m);

final hours = WorkingHours(
  clinic: {
    for (var d = DateTime.monday; d <= DateTime.saturday; d++)
      d: const [HoursSpan(10 * 60, 19 * 60)],
  },
  confirmed: true,
);

Visit visit(
  String id,
  DateTime start, {
  String? patient,
  int minutes = 30,
  VisitStatus status = VisitStatus.scheduled,
  VisitType type = VisitType.clinic,
  String? group,
  String? treatment,
  double? lat,
}) => Visit(
  id: id,
  patientId: patient ?? 'p-$id',
  scheduledStart: start,
  durationMinutes: minutes,
  address: '',
  status: status,
  visitType: type,
  groupId: group,
  treatmentType: treatment,
  latitude: lat,
  longitude: lat == null ? null : 73,
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
);

QueueEntry token(
  String id, {
  required DateTime checkedIn,
  String? visitId,
  QueueStatus status = QueueStatus.completed,
  DateTime? started,
  DateTime? completed,
}) => QueueEntry(
  id: id,
  tokenNumber: 1,
  queueDate: queueDateKeyFor(checkedIn),
  status: status,
  checkedInAt: checkedIn,
  consultationStartedAt: started,
  completedAt: completed,
  linkedVisitId: visitId,
  createdAt: checkedIn,
  updatedAt: checkedIn,
);

Advice? card(AdvisorSnapshot s, AdviceKind kind) =>
    advise(s).where((a) => a.kind == kind).firstOrNull;

void main() {
  test('nothing to say about an empty, confirmed clinic', () {
    expect(advise(AdvisorSnapshot(now: now, hours: hours)), isEmpty);
  });

  test('a crowded day nothing can be moved in is left to the doctor', () {
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        visits: [
          for (var i = 0; i < 3; i++)
            visit('h$i', at(0, 11), minutes: 40, type: VisitType.home),
        ],
      ),
      AdviceKind.congestion,
    );
    expect(advice, isNotNull);
    expect(advice!.title, '2 patients will wait');
    expect(advice.rows.map((r) => r.action), everyElement(AdviceDo.message));
  });

  test('grouped visits move together', () {
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        visits: [
          visit('a', at(0, 10), minutes: 60, type: VisitType.home),
          visit('b', at(0, 10), group: 'g'),
          visit('c', at(0, 10), group: 'g'),
        ],
        patients: const {'p-b': AdvisorPatient(name: 'Asha', phone: '1')},
      ),
      AdviceKind.congestion,
    )!;

    expect(advice.urgency, AdviceUrgency.now);
    expect(advice.title, 'Move 2 patients');
    expect(advice.rows.map((r) => r.visitId), ['b', 'c']);
    expect(advice.rows.map((r) => r.moveTo).toSet(), hasLength(1));
    expect(advice.rows.first.message, startsWith('Hello Asha, your'));
    expect(advice.rows.last.title, 'Patient');
  });

  test('running late tells the patients still to come', () {
    final advice = card(
      AdvisorSnapshot(
        now: at(0, 11),
        hours: hours,
        visits: [
          visit('a', at(0, 10), minutes: 90),
          visit('b', at(0, 11)),
        ],
        queue: [
          token(
            'q',
            checkedIn: at(0, 10),
            visitId: 'a',
            status: QueueStatus.inConsultation,
            started: at(0, 10),
          ),
        ],
      ),
      AdviceKind.runningLate,
    )!;

    expect(advice.rows.single.visitId, 'b');
    expect(advice.rows.single.message, contains('about 30 minutes late'));
  });

  test('old dues only when the patient is coming today', () {
    AdvisorSnapshot snapshot(int plus) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [visit('a', at(plus, 10), patient: 'p')],
      dues: const {'p': 1200},
    );

    expect(
      card(snapshot(0), AdviceKind.oldDues)!.rows.single.subtitle,
      '₹1,200 pending',
    );
    expect(card(snapshot(3), AdviceKind.oldDues), isNull);
  });

  test('consent is only checked when the clinic keeps consents', () {
    AdvisorSnapshot snapshot(Set<String>? consents) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [visit('a', at(0, 10), treatment: 'Root Canal')],
      consentPatientIds: consents,
    );

    expect(card(snapshot(null), AdviceKind.consentMissing), isNull);
    expect(card(snapshot({}), AdviceKind.consentMissing), isNotNull);
    expect(card(snapshot({'p-a'}), AdviceKind.consentMissing), isNull);
  });

  test('a cancelled slot is offered only while it is free', () {
    final cancelled = visit('x', at(0, 11), status: VisitStatus.cancelled);
    AdvisorSnapshot snapshot(List<Visit> extra) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [cancelled, visit('later', at(0, 16)), ...extra],
    );

    final row = card(snapshot([]), AdviceKind.freedSlot)!.rows.single;
    expect(row.action, AdviceDo.move);
    expect(row.visitId, 'later');
    expect(row.moveTo, at(0, 11));
    expect(
      card(snapshot([visit('t', at(0, 11))]), AdviceKind.freedSlot),
      isNull,
    );
  });

  test('an overdue follow-up is dropped once a visit is booked', () {
    AdvisorSnapshot snapshot(List<Visit> visits) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: visits,
      followUps: [AdvisorFact(patientId: 'p', label: '', date: at(-5, 0))],
    );

    expect(
      card(snapshot([]), AdviceKind.followUpOverdue)!.rows.single.action,
      AdviceDo.book,
    );
    expect(card(snapshot([]), AdviceKind.quietDay), isNotNull);
    expect(
      card(
        snapshot([visit('a', at(20, 10), patient: 'p')]),
        AdviceKind.followUpOverdue,
      ),
      isNull,
    );
  });

  test('visit length needs ten timed consultations', () {
    AdvisorSnapshot snapshot(int samples) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [
        for (var i = 0; i < samples; i++)
          visit(
            '$i',
            at(-i - 1, 10),
            status: VisitStatus.completed,
            treatment: 'Scaling',
          ),
      ],
      queue: [
        for (var i = 0; i < samples; i++)
          token(
            'q$i',
            checkedIn: at(-i - 1, 10),
            visitId: '$i',
            started: at(-i - 1, 10),
            completed: at(-i - 1, 10, 43),
          ),
      ],
    );

    final row = card(snapshot(10), AdviceKind.visitLength)!.rows.single;
    expect(row.treatment, 'scaling');
    expect(row.minutes, 45);
    expect(card(snapshot(9), AdviceKind.visitLength), isNull);

    final s = snapshot(10);
    final learned = LearnedDurations.learn(s.queue, s.visits);
    expect(learned.minutesFor(s.visits.first, hours), 43);
  });

  test('late starts and busy walk-in hours are noticed', () {
    final s = AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [
        for (var i = 1; i <= 8; i++)
          visit('$i', at(-i, 10), status: VisitStatus.completed),
        // Today, a Monday, is already partly booked at 11 am.
        visit('next', at(0, 11)),
      ],
      queue: [
        for (var i = 1; i <= 8; i++)
          token('s$i', checkedIn: at(-i, 10), started: at(-i, 10, 25)),
        for (final monday in const [-7, -14])
          for (var i = 0; i < 3; i++)
            token('w$monday-$i', checkedIn: at(monday, 11, i)),
      ],
    );

    expect(card(s, AdviceKind.lateStart)!.reason, contains('25 min'));
    expect(card(s, AdviceKind.walkInHours)!.rows.single.day, at(0, 0));
  });

  test('zigzagging home visits get a shorter order', () {
    AdvisorSnapshot snapshot(List<double> latitudes) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [
        for (final (i, lat) in latitudes.indexed)
          visit('$i', at(0, 10 + i * 2), type: VisitType.home, lat: lat),
      ],
    );

    final advice = card(snapshot([18, 18.2, 18.01]), AdviceKind.homeRoute)!;
    expect(advice.rows.map((r) => r.visitId), ['0', '2', '1']);
    expect(card(snapshot([18, 18.01, 18.2]), AdviceKind.homeRoute), isNull);
  });

  test('most urgent first, then kind order', () {
    final advice = advise(
      AdvisorSnapshot(
        now: now,
        hours: hours.copyWith(confirmed: false),
        visits: [
          visit('a', at(0, 10), patient: 'p'),
          visit('b', at(1, 10)),
        ],
        patients: const {'p-b': AdvisorPatient(name: 'B')},
        dues: const {'p': 500},
        followUps: [AdvisorFact(patientId: 'z', label: '', date: at(-2, 0))],
      ),
    );

    expect(advice.map((a) => a.kind), [
      AdviceKind.oldDues,
      AdviceKind.noPhone,
      AdviceKind.quietDay,
      AdviceKind.confirmHours,
      AdviceKind.followUpOverdue,
    ]);
  });
}
