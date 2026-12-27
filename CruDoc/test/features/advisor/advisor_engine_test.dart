import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/learned_durations.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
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

UntreatedPatient undonePatient(
  String patient, {
  UntreatedGroup group = UntreatedGroup.agreed,
  String label = 'Crown',
  DateTime? next,
  bool older = false,
}) => UntreatedPatient(
  patientId: patient,
  nextVisit: next,
  items: [
    UntreatedItem(
      key: 'k-$patient',
      group: group,
      label: label,
      teeth: const ['36'],
      since: at(-30, 10),
      rank: 3,
      older: older,
    ),
  ],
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

  test('long waits, a late finish and unclosed visits are told', () {
    final late = at(0, 18, 30);
    final snapshot = AdvisorSnapshot(
      now: late,
      hours: hours,
      patients: const {'p-old': AdvisorPatient(name: 'Old', age: 78)},
      visits: [
        visit('a', at(0, 18, 30)),
        visit('b', at(0, 18, 30)),
        visit('gone', at(-2, 11)),
      ],
      queue: [
        QueueEntry(
          id: 'q',
          patientId: 'p-old',
          tokenNumber: 1,
          queueDate: queueDateKeyFor(late),
          status: QueueStatus.waiting,
          checkedInAt: at(0, 18, 5),
          createdAt: at(0, 18, 5),
          updatedAt: at(0, 18, 5),
        ),
      ],
    );
    expect(card(snapshot, AdviceKind.longWait)!.title, 'Old has waited 25 min');
    expect(card(snapshot, AdviceKind.pastClosing), isNotNull);
    expect(card(snapshot, AdviceKind.unclosed)!.rows.single.visitId, 'gone');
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
        visits: [visit('a', at(0, 10), minutes: 90), visit('b', at(0, 11))],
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

  const known = {
    'p': AdvisorPatient(name: 'Asha', phone: '1'),
    'q': AdvisorPatient(name: 'Ravi', phone: '2'),
  };
  AdvisorFact fact(
    int day, {
    String patient = 'p',
    String label = '',
    int? v,
  }) =>
      AdvisorFact(patientId: patient, label: label, date: at(day, 9), value: v);
  Visit done(String id, int day, {String patient = 'p', String? treatment}) =>
      visit(
        id,
        at(day, 11),
        patient: patient,
        status: VisitStatus.completed,
        treatment: treatment,
      );
  List<String> who(Advice? a) => [for (final r in a!.rows) r.patientId!];

  test('a first-time patient is invited back after 30 to 90 days', () {
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: known,
        visits: [
          done('a', -45),
          // Came twice.
          done('b', -45, patient: 'q'),
          done('c', -40, patient: 'q'),
        ],
      ),
      AdviceKind.newNoReturn,
    );
    expect(who(advice), ['p']);
    expect(advice!.rows.single.action, AdviceDo.message);
  });

  test('a quiet multi-sitting treatment is told once, unless finished', () {
    AdvisorSnapshot snapshot({
      List<AdvisorFact> finished = const [],
      List<UntreatedPatient> undone = const [],
    }) => AdvisorSnapshot(
      now: now,
      hours: hours,
      patients: known,
      visits: [done('a', -20, treatment: 'Root canal')],
      finishedTreatments: finished,
      untreated: undone,
    );
    final advice = card(snapshot(), AdviceKind.treatmentStopped);
    expect(advice!.rows.single.action, AdviceDo.book);
    expect(
      card(
        snapshot(finished: [fact(-20, label: 'root canal')]),
        AdviceKind.treatmentStopped,
      ),
      isNull,
    );
    // Already on the agreed treatment card.
    expect(
      card(snapshot(undone: [undonePatient('p')]), AdviceKind.treatmentStopped),
      isNull,
    );
  });

  test('one logged sitting finishes a filling, not a root canal', () {
    Advice? stopped(String label) => card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: known,
        acceptedTreatments: [fact(-40, label: label)],
        completedProcedures: [fact(-20, label: label)],
      ),
      AdviceKind.treatmentStopped,
    );
    expect(who(stopped('Root canal')), ['p']);
    expect(stopped('Filling'), isNull);
  });

  test('untreated work is messaged, or raised at the visit already booked', () {
    final snapshot = AdvisorSnapshot(
      now: now,
      hours: hours,
      patients: {
        for (final id in ['p', 'q', 'r'])
          id: AdvisorPatient(name: id, phone: '9800000000'),
      },
      untreated: [
        undonePatient('p', next: at(2, 11)),
        undonePatient('q'),
        undonePatient('r', group: UntreatedGroup.noPlan, label: 'Decay'),
      ],
    );
    final planned = card(snapshot, AdviceKind.treatmentNotBooked)!;
    expect(who(planned), ['q', 'p']);
    expect(planned.rows.first.action, AdviceDo.message);
    expect(planned.rows.first.message, isNot(contains('Crown')));
    expect(planned.rows.last.action, AdviceDo.openPatient);
    expect(planned.rows.last.subtitle, contains('raise it then'));
    // The dentist decides first, so it is on a card of its own.
    final found = card(snapshot, AdviceKind.findingNoPlan)!;
    expect(who(found), ['r']);
    expect(found.rows.single.action, AdviceDo.openPatient);
  });

  test('more than fit end in the whole list', () {
    final ids = [for (var i = 0; i < 12; i++) 'x$i'];
    final rows = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: {for (final id in ids) id: AdvisorPatient(name: id)},
        untreated: [for (final id in ids) undonePatient(id)],
      ),
      AdviceKind.treatmentNotBooked,
    )!.rows;
    expect(rows, hasLength(8));
    expect(rows.last.title, 'See all 12');
    expect(rows.last.target, AdviceTarget.untreated);
  });

  test('older than a year stays off the cards', () {
    expect(
      advise(
        AdvisorSnapshot(
          now: now,
          hours: hours,
          patients: known,
          untreated: [undonePatient('p', older: true)],
        ),
      ),
      isEmpty,
    );
  });

  test('pain that has not come down by 2 asks for a plan review', () {
    List<AdvisorFact> scores(String patient, List<int> values) => [
      for (final (i, v) in values.indexed)
        fact(-20 + i, patient: patient, v: v),
    ];
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: known,
        painScores: [
          ...scores('p', [7, 6, 6, 6]),
          ...scores('q', [7, 6, 5, 5]),
        ],
      ),
      AdviceKind.painNotImproving,
    );
    expect(who(advice), ['p']);
  });

  test('a referral is chased only after 14 days', () {
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: known,
        awaitingReferrals: [
          fact(-20),
          fact(-14, patient: 'q'),
        ],
      ),
      AdviceKind.referralSilent,
    );
    expect(who(advice), ['p']);
    expect(advice!.rows.single.subtitle, '20 days ago');
  });

  test('a used-up package is offered again while it is recent', () {
    final advice = card(
      AdvisorSnapshot(
        now: now,
        hours: hours,
        patients: known,
        usedUpPackages: [
          fact(-10, label: 'Knee'),
          fact(-31, patient: 'q'),
        ],
      ),
      AdviceKind.packageUsedUp,
    );
    expect(who(advice), ['p']);
    expect(advice!.rows.single.message, contains('Knee package'));
  });

  test('reminders off matters only with bookings tomorrow', () {
    AdvisorSnapshot snapshot(int day) => AdvisorSnapshot(
      now: now,
      hours: hours,
      visits: [visit('a', at(day, 11))],
      remindersOff: true,
    );
    final advice = card(snapshot(1), AdviceKind.remindersOff);
    expect(advice!.rows.single.target, AdviceTarget.reminders);
    expect(card(snapshot(2), AdviceKind.remindersOff), isNull);
  });

  test('a slot missed often asks its next patients to confirm', () {
    AdvisorSnapshot snapshot(int missed) => AdvisorSnapshot(
      now: now,
      hours: hours,
      patients: known,
      visits: [
        // Eight earlier Mondays at 11.
        for (var i = 1; i <= 8; i++)
          visit(
            'v$i',
            at(-7 * i, 11),
            status: i <= missed ? VisitStatus.missed : VisitStatus.completed,
          ),
        visit('next', at(0, 11), patient: 'p'),
      ],
    );
    final advice = card(snapshot(3), AdviceKind.oftenMissedSlot);
    expect(advice!.rows.single.visitId, 'next');
    expect(advice.reason, '3 of 8 bookings around Monday 11 AM were missed.');
    expect(card(snapshot(2), AdviceKind.oftenMissedSlot), isNull);
  });

  test('unsynced changes are told after 2 days', () {
    AdvisorSnapshot snapshot(int day) => AdvisorSnapshot(
      now: now,
      hours: hours,
      unsyncedCount: 3,
      unsyncedSince: at(day, 8),
    );
    expect(card(snapshot(-3), AdviceKind.notSynced), isNotNull);
    expect(card(snapshot(-2), AdviceKind.notSynced), isNull);
  });

  test('storage is told only above 90% of the limit', () {
    AdvisorSnapshot snapshot(int used) => AdvisorSnapshot(
      now: now,
      hours: hours,
      storageUsed: used,
      storageLimit: 1000,
    );
    expect(card(snapshot(950), AdviceKind.storageFull), isNotNull);
    expect(card(snapshot(900), AdviceKind.storageFull), isNull);
  });

  test('a follow-up handed back waits until a visit is booked', () {
    AdvisorSnapshot snapshot(List<Visit> visits) => AdvisorSnapshot(
      now: now,
      hours: hours,
      patients: known,
      visits: visits,
      followUpRequests: [fact(-1, label: "Didn't pick a time")],
    );
    final advice = card(snapshot(const []), AdviceKind.requestsWaiting);
    expect(who(advice), ['p']);
    expect(
      card(
        snapshot([visit('a', at(2, 11), patient: 'p')]),
        AdviceKind.requestsWaiting,
      ),
      isNull,
    );
  });

  test('home exercises: more pain comes first, stopping after', () {
    final snapshot = AdvisorSnapshot(
      now: now,
      hours: hours,
      patients: {
        for (final id in ['a', 'b']) id: AdvisorPatient(name: id, phone: '9'),
      },
      homePain: const [
        AdvisorFact(patientId: 'a', label: 'Pain 3 → 7.', value: 7),
      ],
      homeStopped: const [
        AdvisorFact(patientId: 'a', label: 'Did 1 of 7 days.', value: 5),
        AdvisorFact(patientId: 'b', label: 'Did 2 of 7 days.', value: 6),
      ],
    );
    expect(who(card(snapshot, AdviceKind.homePainUp)), ['a']);
    final stopped = card(snapshot, AdviceKind.homeExerciseStopped);
    expect(who(stopped), ['b']);
    expect(
      stopped!.rows.single.subtitle,
      'Nothing for 6 days. Did 2 of 7 days.',
    );
  });

  group('morning list (openWorkToday)', () {
    AdvisorSnapshot day(int patients, {bool newOnly = false}) {
      final ids = [for (var i = 0; i < patients; i++) 'p$i'];
      return AdvisorSnapshot(
        now: now,
        hours: hours,
        dentist: true,
        patients: {
          for (final id in ids) id: AdvisorPatient(name: id, phone: '1'),
        },
        visits: [
          for (final (i, id) in ids.indexed)
            visit('v$id', at(0, 10, i), patient: id),
        ],
        untreated: [if (!newOnly) for (final id in ids) undonePatient(id)],
        openWork: [for (final id in ids) undonePatient(id)],
      );
    }

    test('includes work too new to chase', () {
      final s = day(1, newOnly: true);
      expect(card(s, AdviceKind.openWorkToday)!.rows.single.patientId, 'p0');
      expect(card(s, AdviceKind.treatmentNotBooked), isNull);
    });

    test('lists every patient it counts', () {
      expect(card(day(11), AdviceKind.openWorkToday)!.rows, hasLength(11));
    });

    test('a viewer not shown the list keeps them on the other card', () {
      final cards = adviseForViewer(
        day(2),
        const AdvisorViewer(isOwner: false, roles: {AdvisorRole.receptionist}),
      );
      expect(
        cards
            .firstWhere((a) => a.kind == AdviceKind.treatmentNotBooked)
            .rows
            .map((r) => r.patientId),
        ['p0', 'p1'],
      );
    });

    test(
      'lists today booked dental patients with open work in time order and keeps earliest visit',
      () {
        final snapshot = AdvisorSnapshot(
          now: now,
          hours: hours,
          dentist: true,
          patients: const {
            'a': AdvisorPatient(name: 'Asha Rao', phone: '900001'),
            'b': AdvisorPatient(name: 'Bala Menon', phone: '900002'),
            'old': AdvisorPatient(name: 'Omkar Das', phone: '900003'),
            'tmrw': AdvisorPatient(name: 'Tara Iyer', phone: '900004'),
          },
          visits: [
            visit('v-b', at(0, 10, 30), patient: 'b'),
            visit('v-a2', at(0, 16, 0), patient: 'a'),
            visit('v-a1', at(0, 11, 15), patient: 'a'),
            visit('v-old', at(0, 12, 0), patient: 'old'),
            visit('v-tmrw', at(1, 10, 0), patient: 'tmrw'),
          ],
          untreated: [
            undonePatient('a', label: 'Crown'),
            undonePatient('b', label: 'Filling'),
            undonePatient('old', label: 'Old crown', older: true),
            undonePatient('tmrw', label: 'Inlay'),
          ],
        );

        final open = card(snapshot, AdviceKind.openWorkToday);
        expect(open, isNotNull);
        // Work agreed over a year ago is still open for someone coming in.
        expect(open!.rows.map((r) => r.patientId).toList(), ['b', 'a', 'old']);
        expect(open.rows.map((r) => r.visitId).toList(), [
          'v-b',
          'v-a1',
          'v-old',
        ]);
        expect(open.rows.first.title, contains('10:30'));
        expect(open.rows.first.title, contains('Bala Menon'));
        expect(open.rows.first.subtitle, contains('Filling'));
        expect(
          open.rows.map((r) => r.action),
          everyElement(AdviceDo.openPatient),
        );
        // Patient booked today with open work is not repeated under unbooked treatment.
        expect(
          card(
            snapshot,
            AdviceKind.treatmentNotBooked,
          )!.rows.map((r) => r.patientId),
          ['tmrw'],
        );
      },
    );

    test('silent when not a dentist or when nobody today has open work', () {
      final nonDentist = AdvisorSnapshot(
        now: now,
        hours: hours,
        dentist: false,
        patients: const {'a': AdvisorPatient(name: 'Asha Rao', phone: '1')},
        visits: [visit('v1', at(0, 11), patient: 'a')],
        untreated: [undonePatient('a', label: 'Crown')],
      );
      expect(card(nonDentist, AdviceKind.openWorkToday), isNull);

      final emptyToday = AdvisorSnapshot(
        now: now,
        hours: hours,
        dentist: true,
        patients: const {'a': AdvisorPatient(name: 'Asha Rao', phone: '1')},
        visits: [visit('v1', at(0, 11), patient: 'a')],
      );
      expect(card(emptyToday, AdviceKind.openWorkToday), isNull);
    });

    test('visible to dentist/owner, hidden from non-doctors, scoped to own patients', () {
      final snapshot = AdvisorSnapshot(
        now: now,
        hours: hours,
        dentist: true,
        patients: const {
          'mine': AdvisorPatient(
            name: 'Meera Nair',
            phone: '1',
            assignedDoctorUids: ['doc-1'],
          ),
          'theirs': AdvisorPatient(
            name: 'Kiran Joshi',
            phone: '2',
            assignedDoctorUids: ['doc-2'],
          ),
        },
        visits: [
          visit('v1', at(0, 10), patient: 'mine').copyWith(
            attendingDoctorUid: 'doc-1',
          ),
          visit('v2', at(0, 11), patient: 'theirs').copyWith(
            attendingDoctorUid: 'doc-2',
          ),
        ],
        untreated: [
          undonePatient('mine', label: 'Root canal'),
          undonePatient('theirs', label: 'Crown'),
        ],
      );

      final ownerOpen = adviseForViewer(
        snapshot,
        AdvisorViewer.owner,
      ).where((a) => a.kind == AdviceKind.openWorkToday).firstOrNull;
      expect(ownerOpen?.rows.map((r) => r.patientId), ['mine', 'theirs']);

      final doc1Viewer = const AdvisorViewer(
        isOwner: false,
        roles: {AdvisorRole.doctor},
        doctorUid: 'doc-1',
      ).withOwnPatients(ownPatientIdsForDoctor(snapshot, 'doc-1'));
      final doc1Open = adviseForViewer(
        snapshot,
        doc1Viewer,
      ).where((a) => a.kind == AdviceKind.openWorkToday).firstOrNull;
      expect(doc1Open?.rows.map((r) => r.patientId), ['mine']);

      for (final role in const [
        AdvisorRole.receptionist,
        AdvisorRole.assistant,
        AdvisorRole.accountant,
        AdvisorRole.admin,
      ]) {
        final otherViewer = AdvisorViewer(isOwner: false, roles: {role});
        final cards = adviseForViewer(
          snapshot,
          otherViewer,
        ).where((a) => a.kind == AdviceKind.openWorkToday);
        expect(cards, isEmpty);
      }
    });
  });
}
