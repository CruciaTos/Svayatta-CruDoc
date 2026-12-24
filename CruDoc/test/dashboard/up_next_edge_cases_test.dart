// Edge cases for the Up next / Serving / schedule logic: pure
// `buildDashboard` and `callOrder` tests, no UI. Every test pins `now`.
//
// Complements dashboard_builder_test.dart and queue_call_order_test.dart;
// cases they already cover (urgent-before-normal, lower token wins, future
// pre-booked token never blocking, servingName basics, kindLabel, ...) are
// not repeated here.

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_builder.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

// ---------------------------------------------------------------------------
// Builders
// ---------------------------------------------------------------------------

/// Wednesday 23 September 2026 at [h]:[m].
DateTime at(int h, int m, [int s = 0]) => DateTime(2026, 9, 23, h, m, s);

final DateTime noon = at(12, 0);
final DateTime _created = DateTime(2026, 1, 1);

Patient pat(
  String id, {
  String first = 'Test',
  String last = 'Patient',
  String gender = 'Female',
}) =>
    Patient(
      id: id,
      firstName: first,
      lastName: last,
      phone: '9800000000',
      gender: gender,
      dateOfBirth: DateTime(1990, 1, 1),
      diagnosis: const [],
      packageBalance: 0,
      isArchived: false,
      createdAt: _created,
      updatedAt: _created,
    );

Visit vis(
  String id,
  String patientId,
  DateTime start, {
  VisitStatus status = VisitStatus.scheduled,
  VisitType type = VisitType.clinic,
  String address = '',
  int minutes = 15,
  String? group,
  bool deleted = false,
}) =>
    Visit(
      id: id,
      patientId: patientId,
      scheduledStart: start,
      durationMinutes: minutes,
      address: address,
      status: status,
      visitType: type,
      groupId: group,
      isDeleted: deleted,
      createdAt: _created,
      updatedAt: _created,
    );

/// A queue token. [date] defaults to the check-in's local date.
QueueEntry tok(
  String id,
  int number,
  DateTime checkedIn, {
  QueueStatus status = QueueStatus.waiting,
  bool urgent = false,
  String? patientId,
  String? name,
  String? visitId,
  String? group,
  String? date,
  bool deleted = false,
}) =>
    QueueEntry(
      id: id,
      patientId: patientId,
      walkInName: name,
      tokenNumber: number,
      queueDate: date ?? queueDateKeyFor(checkedIn),
      status: status,
      priority: urgent ? QueuePriority.urgent : QueuePriority.normal,
      checkedInAt: checkedIn,
      linkedVisitId: visitId,
      groupId: group,
      isDeleted: deleted,
      createdAt: checkedIn,
      updatedAt: checkedIn,
    );

DashboardData dash({
  DateTime? now,
  List<QueueEntry> queue = const [],
  List<Visit> visits = const [],
  List<Patient> patients = const [],
}) =>
    buildDashboard(
      now: now ?? noon,
      queue: queue,
      visits: visits,
      patients: patients,
    );

List<String> ids(Iterable<QueueEntry> list) => [for (final e in list) e.id];
List<String> rowIds(DashboardData d) => [for (final r in d.schedule!) r.id];

/// A pre-booked token for a visit at [slot], checked in at the slot time.
({QueueEntry entry, Visit visit}) booked(
  String id,
  int number,
  DateTime slot, {
  bool urgent = false,
  String patientId = 'p1',
}) =>
    (
      entry: tok(id, number, slot,
          patientId: patientId, visitId: 'v_$id', urgent: urgent),
      visit: vis('v_$id', patientId, slot),
    );

void main() {
  // -------------------------------------------------------------------------
  group('Empty and single', () {
    test('empty queue and empty day: nothing up next, nothing serving, '
        'zero counts', () {
      final d = dash();
      expect(d.upNext, isNull);
      expect(d.nextBooking, isNull);
      expect(d.schedule, isEmpty);
      expect(d.glance!.seen, 0);
      expect(d.glance!.total, 0);
      expect(d.glance!.waiting, 0);
      expect(d.glance!.averageWaitMinutes, isNull);
      expect(d.glance!.progress, 0);
    });

    test('one waiting walk-in: up next with the wait since check-in', () {
      final d = dash(queue: [tok('a', 3, at(11, 50), name: 'Asha')]);
      final u = d.upNext!;
      expect(u.entryId, 'a');
      expect(u.name, 'Asha');
      expect(u.tokenNumber, 3);
      expect(u.waitMinutes, 10);
      expect(u.servingName, isNull);
      expect(u.servingEntryId, isNull);
      expect(u.servingCalledOnly, isFalse);
      expect(u.bookedFor, isNull);
      expect(u.details, 'Walk-in · not registered');
      expect(d.schedule!.single.status, ScheduleStatus.waiting);
      expect(d.glance!.waiting, 1);
      expect(d.glance!.averageWaitMinutes, 10);
    });
  });

  // -------------------------------------------------------------------------
  group('Call order', () {
    test('the whole order follows the token, not the check-in order', () {
      final q = [
        tok('c', 3, at(10, 0), name: 'C'),
        tok('a', 1, at(11, 0), name: 'A'),
        tok('b', 2, at(10, 30), name: 'B'),
      ];
      expect(ids(callOrder(q)), ['a', 'b', 'c']);
      expect(dash(queue: q).upNext!.entryId, 'a');
    });

    test('an urgent token jumps ahead of every lower normal token', () {
      final q = [
        tok('n1', 1, at(10, 0), name: 'N1'),
        tok('n2', 2, at(10, 5), name: 'N2'),
        tok('u9', 9, at(11, 55), name: 'U9', urgent: true),
      ];
      expect(ids(callOrder(q)), ['u9', 'n1', 'n2']);
      expect(dash(queue: q).upNext!.entryId, 'u9');
    });

    test('two urgent tokens are ordered by token, the rest follow', () {
      final q = [
        tok('n1', 1, at(9, 0), name: 'N1'),
        tok('u8', 8, at(10, 0), name: 'U8', urgent: true),
        tok('u3', 3, at(11, 0), name: 'U3', urgent: true),
      ];
      expect(ids(callOrder(q)), ['u3', 'u8', 'n1']);
    });

    test('token 0 entries come after numbered ones; up next has no number '
        'when only unnumbered tokens wait', () {
      final mixed = [
        tok('z', 0, at(8, 0), name: 'Z'),
        tok('n', 40, at(11, 0), name: 'N'),
      ];
      expect(ids(callOrder(mixed)), ['n', 'z']);

      final onlyZero = dash(queue: [
        tok('late', 0, at(11, 30), name: 'Late'),
        tok('early', 0, at(10, 30), name: 'Early'),
      ]).upNext!;
      expect(onlyZero.entryId, 'early');
      expect(onlyZero.tokenNumber, isNull);
      expect(onlyZero.waitMinutes, 90);
    });

    test('equal tokens: the earlier check-in goes first', () {
      final q = [
        tok('b', 5, at(11, 30), name: 'B'),
        tok('a', 5, at(11, 10), name: 'A'),
      ];
      expect(ids(callOrder(q)), ['a', 'b']);
    });

    test('equal token and time: the id decides, whatever the input order', () {
      final q = [
        for (final id in ['m', 'c', 'x', 'a'])
          tok(id, 7, at(11, 0), name: id.toUpperCase()),
      ];
      final expected = ['a', 'c', 'm', 'x'];
      expect(ids(callOrder(q)), expected);
      expect(ids(callOrder(q.reversed)), expected);
      expect(dash(queue: q).upNext!.entryId, 'a');
      expect(dash(queue: q.reversed.toList()).upNext!.entryId, 'a');
    });

    test('token numbers above 99 order numerically', () {
      final q = [
        tok('t1000', 1000, at(11, 0), name: 'K'),
        tok('t100', 100, at(11, 0), name: 'H'),
        tok('t99', 99, at(11, 0), name: 'N'),
        tok('t999', 999, at(11, 0), name: 'M'),
      ];
      expect(ids(callOrder(q)), ['t99', 't100', 't999', 't1000']);
      expect(dash(queue: q).upNext!.tokenNumber, 99);
    });

    test('a requeued (skipped then waiting again) token keeps its place by '
        'token, even with a fresh check-in time', () {
      final q = [
        tok('t4', 4, at(11, 10), name: 'Four'),
        tok('t3', 3, at(11, 58), name: 'Three'), // requeued just now
        tok('t2', 2, at(11, 0), name: 'Two'),
      ];
      expect(ids(callOrder(q)), ['t2', 't3', 't4']);
    });

    test('a skipped token is not up next and shows as a skipped row', () {
      final d = dash(queue: [
        tok('s', 1, at(10, 0), name: 'Skipped', status: QueueStatus.skipped),
        tok('w', 2, at(10, 30), name: 'Waiting'),
      ]);
      expect(d.upNext!.entryId, 'w');
      final skipped = d.schedule!.firstWhere((r) => r.id == 'q_s');
      expect(skipped.status, ScheduleStatus.skipped);
      expect(skipped.waitMinutes, isNull);
      expect(d.glance!.waiting, 1);
      // Skipped still counts as to-be-seen.
      expect(d.glance!.total, 2);
    });

    test('hasArrived: a walk-in is always here, a booking once checked in',
        () {
      final walkIn = tok('w', 1, at(12, 30), name: 'W'); // clock skew
      expect(hasArrived(walkIn), isTrue);
      final b = booked('p', 1, at(12, 0)).entry;
      expect(hasArrived(b), isFalse);
      expect(hasArrived(b.copyWith(arrivedAt: at(12, 0))), isTrue);
    });

    test('callOrder ignores called, in-consultation, skipped, completed, '
        'cancelled and deleted tokens', () {
      final q = [
        for (final s in QueueStatus.values.where((s) => s != QueueStatus.waiting))
          tok('x_${s.name}', 1, at(10, 0), status: s, name: s.name),
        tok('gone', 1, at(10, 0), name: 'Gone', deleted: true),
        tok('ok', 9, at(10, 0), name: 'Ok'),
      ];
      expect(ids(callOrder(q)), ['ok']);
    });

    test('compareCallOrder is antisymmetric and total on distinct tokens', () {
      final es = [
        tok('a', 0, at(9, 0), name: 'a'),
        tok('b', 2, at(9, 0), name: 'b'),
        tok('c', 2, at(9, 0), name: 'c', urgent: true),
        tok('d', 2, at(8, 0), name: 'd'),
      ];
      for (final x in es) {
        for (final y in es) {
          expect(compareCallOrder(x, y).sign, -compareCallOrder(y, x).sign);
          if (x.id != y.id) expect(compareCallOrder(x, y), isNot(0));
        }
      }
    });
  });

  // -------------------------------------------------------------------------
  group('Pre-booked arrival', () {
    DashboardData at1230(DateTime now) {
      final b = booked('p', 2, at(12, 30));
      return dash(
        now: now,
        queue: [b.entry],
        visits: [b.visit],
        patients: [pat('p1')],
      );
    }

    test('one minute before the slot: not up next, still booked, and the '
        'next booking', () {
      final d = at1230(at(12, 29));
      expect(d.upNext, isNull);
      expect(d.schedule!.single.status, ScheduleStatus.booked);
      expect(d.schedule!.single.waitMinutes, isNull);
      expect(d.nextBooking, at(12, 30));
      expect(d.glance!.waiting, 0);
    });

    test('at the slot minute: still booked, not late yet', () {
      final d = at1230(at(12, 30));
      expect(d.upNext, isNull);
      expect(d.schedule!.single.status, ScheduleStatus.booked);
      expect(d.schedule!.single.late, isFalse);
      expect(d.nextBooking, at(12, 30));
    });

    test('past the slot and not checked in: late, not waiting, and no wait '
        'counted', () {
      final d = at1230(at(12, 31));
      expect(d.upNext, isNull);
      expect(d.schedule!.single.status, ScheduleStatus.booked);
      expect(d.schedule!.single.late, isTrue);
      expect(d.schedule!.single.waitMinutes, isNull);
      expect(d.glance!.waiting, 0);
      expect(d.glance!.averageWaitMinutes, isNull);
      expect(d.nextBooking, isNull);
    });

    test('one second before the slot is still not arrived', () {
      expect(at1230(at(12, 29, 59)).upNext, isNull);
    });

    test('up next hands over from a walk-in to a lower-numbered booking '
        'when they are checked in, not when their slot comes', () {
      final b = booked('p', 2, at(12, 30));
      final walkIn = tok('w', 5, at(12, 0), name: 'Walker');
      DashboardData on(DateTime now, {DateTime? arrived}) => dash(
            now: now,
            queue: [walkIn, b.entry.copyWith(arrivedAt: arrived)],
            visits: [b.visit],
            patients: [pat('p1')],
          );
      expect(on(at(12, 29)).upNext!.entryId, 'w');
      expect(on(at(12, 31)).upNext!.entryId, 'w');
      expect(on(at(12, 31), arrived: at(12, 31)).upNext!.entryId, 'p');
    });

    test('markArrived on an early booking (check-in moved to now): up next '
        'with 0 wait, row stays at the slot time and is not a booking', () {
      final visit = vis('v1', 'p1', at(13, 0));
      final entry = tok('e', 4, noon, patientId: 'p1', visitId: 'v1')
          .copyWith(arrivedAt: noon);
      final d = dash(queue: [entry], visits: [visit], patients: [pat('p1')]);
      expect(d.upNext!.entryId, 'e');
      expect(d.upNext!.waitMinutes, 0);
      expect(d.upNext!.bookedFor, at(13, 0));
      final row = d.schedule!.single;
      expect(row.status, ScheduleStatus.waiting);
      expect(row.time, at(13, 0));
      expect(row.waitMinutes, 0);
      expect(d.nextBooking, isNull);
    });

    test('a late arrival (slot an hour ago) waits from when they came', () {
      final b = booked('late', 1, at(11, 0));
      final d = dash(
        queue: [
          b.entry.copyWith(checkedInAt: at(11, 50), arrivedAt: at(11, 50)),
        ],
        visits: [b.visit],
        patients: [pat('p1')],
      );
      expect(d.upNext!.waitMinutes, 10);
      expect(d.schedule!.single.waitMinutes, 10);
      expect(d.schedule!.single.late, isFalse);
      expect(d.schedule!.single.status, ScheduleStatus.waiting);
    });

    test('a walk-in checked in in the future (clock skew) is waiting with a '
        'wait of 0, never negative', () {
      final d = dash(queue: [tok('w', 1, at(12, 5), name: 'Skew')]);
      expect(d.upNext!.waitMinutes, 0);
      final row = d.schedule!.single;
      expect(row.status, ScheduleStatus.waiting);
      expect(row.waitMinutes, 0);
      expect(d.glance!.averageWaitMinutes, 0);
    });

    test('a booking and a walk-in are both measured from check-in, in '
        'the same schedule; the average uses both', () {
      final b = booked('p', 1, at(11, 30));
      final d = dash(
        queue: [
          b.entry.copyWith(arrivedAt: at(11, 30)),
          tok('w', 2, at(11, 50), name: 'Walker'),
        ],
        visits: [b.visit],
        patients: [pat('p1')],
      );
      final byId = {for (final r in d.schedule!) r.id: r};
      expect(byId['q_p']!.waitMinutes, 30);
      expect(byId['q_w']!.waitMinutes, 10);
      expect(d.glance!.averageWaitMinutes, 20);
      expect(d.upNext!.entryId, 'p');
    });

    test('an urgent flag on a not-yet-arrived booking does not jump the '
        'arrived walk-in', () {
      final b = booked('p', 1, at(12, 30), urgent: true);
      final d = dash(
        queue: [tok('w', 2, at(11, 0), name: 'Walker'), b.entry],
        visits: [b.visit],
        patients: [pat('p1')],
      );
      expect(d.upNext!.entryId, 'w');
      expect(d.nextBooking, at(12, 30));
    });

    test('an arrived urgent booking goes ahead of a lower-numbered normal '
        'walk-in and carries its booked time', () {
      final b = booked('p', 5, at(11, 30), urgent: true);
      final d = dash(
        queue: [
          tok('w', 1, at(11, 0), name: 'Walker'),
          b.entry.copyWith(arrivedAt: at(11, 30)),
        ],
        visits: [b.visit],
        patients: [pat('p1')],
      );
      expect(d.upNext!.entryId, 'p');
      expect(d.upNext!.bookedFor, at(11, 30));
    });
  });

  // -------------------------------------------------------------------------
  group('Serving', () {
    QueueEntry waiter() => tok('next', 9, at(11, 30), name: 'Next');

    test('called only: servingCalledOnly and the serving token id', () {
      final u = dash(queue: [
        tok('s', 1, at(11, 0), status: QueueStatus.called, name: 'Farhan'),
        waiter(),
      ]).upNext!;
      expect(u.servingName, 'Farhan');
      expect(u.servingEntryId, 's');
      expect(u.servingCalledOnly, isTrue);
    });

    test('in consultation: not called-only', () {
      final u = dash(queue: [
        tok('s', 1, at(11, 0),
            status: QueueStatus.inConsultation, name: 'Farhan'),
        waiter(),
      ]).upNext!;
      expect(u.servingEntryId, 's');
      expect(u.servingCalledOnly, isFalse);
    });

    test('the waiting card still names its own patient while someone is '
        'served, with a different entry id (physio can run both)', () {
      final u = dash(queue: [
        tok('s', 1, at(11, 0),
            status: QueueStatus.inConsultation, name: 'Farhan'),
        waiter(),
      ]).upNext!;
      expect(u.entryId, 'next');
      expect(u.entryId, isNot(u.servingEntryId));
      expect(u.isNextInCallOrder, isTrue);
    });

    test('two serving entries: the one in consultation is used, in any '
        'input order', () {
      final called = tok('a', 1, at(11, 0),
          status: QueueStatus.called, name: 'Called');
      final inConsult = tok('b', 2, at(11, 10),
          status: QueueStatus.inConsultation, name: 'InConsult');
      for (final order in [
        [called, inConsult, waiter()],
        [inConsult, called, waiter()],
        [waiter(), inConsult, called],
      ]) {
        final u = dash(queue: order).upNext!;
        expect(u.servingEntryId, 'b');
        expect(u.servingName, 'InConsult');
        expect(u.servingCalledOnly, isFalse);
      }
    });

    test('two serving entries of the same status: the first in call order '
        'is used, in any input order', () {
      final a = tok('a', 2, at(11, 0),
          status: QueueStatus.inConsultation, name: 'Two');
      final b = tok('b', 1, at(11, 10),
          status: QueueStatus.inConsultation, name: 'One');
      for (final order in [
        [a, b, waiter()],
        [b, a, waiter()],
      ]) {
        expect(dash(queue: order).upNext!.servingEntryId, 'b');
      }
    });

    test('a shared token being served shows everyone on it', () {
      final u = dash(queue: [
        tok('s1', 3, at(11, 0),
            status: QueueStatus.inConsultation, name: 'Asha', group: 'g'),
        tok('s2', 3, at(11, 0),
            status: QueueStatus.inConsultation, name: 'Bala', group: 'g'),
        waiter(),
      ]).upNext!;
      expect(u.servingName, 'Asha & Bala');
      expect(u.servingEntryId, 's1');
    });

    test('a stale called token from yesterday does not block or show', () {
      final u = dash(queue: [
        tok('old', 4, at(9, 0).subtract(const Duration(days: 1)),
            status: QueueStatus.called, name: 'Yesterday'),
        waiter(),
      ]).upNext!;
      expect(u.servingName, isNull);
      expect(u.servingEntryId, isNull);
      expect(u.servingCalledOnly, isFalse);
    });

    test('a soft-deleted serving token is ignored', () {
      final u = dash(queue: [
        tok('gone', 1, at(11, 0),
            status: QueueStatus.inConsultation, name: 'Gone', deleted: true),
        waiter(),
      ]).upNext!;
      expect(u.servingName, isNull);
    });

    test('completed tokens neither serve nor wait; they count as seen', () {
      final d = dash(queue: [
        tok('d', 1, at(10, 0), status: QueueStatus.completed, name: 'Done'),
      ]);
      expect(d.upNext, isNull);
      expect(d.schedule!.single.status, ScheduleStatus.done);
      expect(d.glance!.seen, 1);
      expect(d.glance!.total, 1);
      expect(d.glance!.progress, 1);
    });

    test('a serving token with nobody waiting gives no up next card', () {
      final d = dash(queue: [
        tok('s', 1, at(11, 0),
            status: QueueStatus.called, name: 'Alone'),
      ]);
      expect(d.upNext, isNull);
      expect(d.schedule!.single.status, ScheduleStatus.called);
    });
  });

  // -------------------------------------------------------------------------
  group('Ignored entries', () {
    test('cancelled tokens leave no row, no up next, no serving', () {
      final d = dash(queue: [
        tok('c', 1, at(10, 0), status: QueueStatus.cancelled, name: 'Cancel'),
        tok('w', 2, at(10, 30), name: 'Waiting'),
      ]);
      expect(rowIds(d), ['q_w']);
      expect(d.upNext!.entryId, 'w');
      expect(d.upNext!.servingName, isNull);
    });

    test('only cancelled tokens: empty schedule and no up next', () {
      final d = dash(queue: [
        tok('c', 1, at(10, 0), status: QueueStatus.cancelled, name: 'Cancel'),
      ]);
      expect(d.schedule, isEmpty);
      expect(d.upNext, isNull);
    });

    test('a soft-deleted waiting token is never up next', () {
      final d = dash(queue: [
        tok('gone', 1, at(10, 0), name: 'Gone', deleted: true),
      ]);
      expect(d.upNext, isNull);
      expect(d.schedule, isEmpty);
    });

    test("yesterday's tokens are ignored: no row, no up next", () {
      final y = at(9, 0).subtract(const Duration(days: 1));
      final d = dash(queue: [
        tok('y', 1, y, name: 'Yesterday'),
        tok('y2', 2, y, name: 'Yesterday 2', status: QueueStatus.completed),
      ]);
      expect(d.schedule, isEmpty);
      expect(d.upNext, isNull);
      expect(d.glance!.total, 0);
    });

    test("today's token beats yesterday's lower-numbered one", () {
      final y = at(9, 0).subtract(const Duration(days: 1));
      final d = dash(queue: [
        tok('y', 1, y, name: 'Yesterday'),
        tok('t', 1, at(11, 0), name: 'Today'),
      ]);
      expect(d.upNext!.entryId, 't');
      expect(rowIds(d), ['q_t']);
    });
  });

  // -------------------------------------------------------------------------
  group('Midnight and date edges', () {
    test('23:59:59: a token checked in at 23:59 today is up next, wait 0',
        () {
      final now = at(23, 59, 59);
      final d = dash(now: now, queue: [tok('a', 1, at(23, 59), name: 'Late')]);
      expect(d.upNext!.entryId, 'a');
      expect(d.upNext!.waitMinutes, 0);
    });

    test("00:00:01 next day: yesterday's late waiting token is gone", () {
      final now = DateTime(2026, 9, 24, 0, 0, 1);
      final d = dash(now: now, queue: [
        tok('old', 9, at(23, 59), name: 'Old'), // queueDate 2026-09-23
      ]);
      expect(d.upNext, isNull);
      expect(d.schedule, isEmpty);
    });

    test('00:00:01 next day: a token checked in at 00:00 is up next', () {
      final now = DateTime(2026, 9, 24, 0, 0, 1);
      final d = dash(now: now, queue: [
        tok('new', 1, DateTime(2026, 9, 24), name: 'New'),
        tok('old', 9, at(23, 59), name: 'Old'),
      ]);
      expect(d.upNext!.entryId, 'new');
      expect(d.upNext!.waitMinutes, 0);
      expect(rowIds(d), ['q_new']);
    });

    test('queueDate decides, not check-in time: a token dated today but '
        'checked in before midnight still counts, and its wait spans '
        'midnight', () {
      final now = DateTime(2026, 9, 24, 0, 11);
      final d = dash(now: now, queue: [
        tok('x', 1, at(23, 50), name: 'X', date: '2026-09-24'),
      ]);
      expect(d.upNext!.entryId, 'x');
      expect(d.upNext!.waitMinutes, 21);
    });

    test('a token dated yesterday but checked in today is ignored '
        '(queueDate decides)', () {
      final d = dash(queue: [
        tok('x', 1, at(11, 0), name: 'X', date: '2026-09-22'),
      ]);
      expect(d.upNext, isNull);
      expect(d.schedule, isEmpty);
    });

    test('visits: a 23:59 visit belongs to yesterday after midnight, a '
        '00:00:30 one to the new day', () {
      final now = DateTime(2026, 9, 24, 0, 0, 1);
      final d = dash(
        now: now,
        visits: [
          vis('late', 'p1', at(23, 59)),
          vis('early', 'p1', DateTime(2026, 9, 24, 0, 0, 30)),
        ],
        patients: [pat('p1')],
      );
      expect(rowIds(d), ['v_early']);
      expect(d.nextBooking, DateTime(2026, 9, 24, 0, 0, 30));
    });

    test('year end: 31 Dec 23:59:59 sees its own tokens and not 1 Jan ones',
        () {
      final now = DateTime(2026, 12, 31, 23, 59, 59);
      final d = dash(now: now, queue: [
        tok('today', 1, DateTime(2026, 12, 31, 23, 0), name: 'Today'),
        tok('next', 1, DateTime(2027, 1, 1, 8, 0), name: 'Next'),
      ]);
      expect(rowIds(d), ['q_today']);
      expect(d.upNext!.entryId, 'today');
      expect(d.upNext!.waitMinutes, 59);
    });

    test('leap day 29 Feb 2028 is a normal day', () {
      final now = DateTime(2028, 2, 29, 12);
      final d = dash(now: now, queue: [
        tok('leap', 1, DateTime(2028, 2, 29, 11), name: 'Leap'),
        tok('mar1', 1, DateTime(2028, 3, 1, 11), name: 'Mar1'),
      ]);
      expect(rowIds(d), ['q_leap']);
      expect(d.upNext!.waitMinutes, 60);
    });
  });

  // -------------------------------------------------------------------------
  group('Visits without a queue token', () {
    test('a booked visit with no token is a booked row, never up next', () {
      final d = dash(
        visits: [vis('v', 'p1', at(15, 0))],
        patients: [pat('p1')],
      );
      expect(d.upNext, isNull);
      expect(d.schedule!.single.id, 'v_v');
      expect(d.schedule!.single.status, ScheduleStatus.booked);
      expect(d.nextBooking, at(15, 0));
    });

    test('a visit whose only token was cancelled shows again as a booked '
        'row', () {
      final d = dash(
        queue: [
          tok('t', 1, at(14, 0),
              patientId: 'p1', visitId: 'v', status: QueueStatus.cancelled),
        ],
        visits: [vis('v', 'p1', at(14, 0))],
        patients: [pat('p1')],
      );
      expect(rowIds(d), ['v_v']);
      expect(d.schedule!.single.status, ScheduleStatus.booked);
    });

    test('a live token keeps its row even if its visit was cancelled '
        '(the patient is in the building)', () {
      final d = dash(
        queue: [
          tok('t', 1, at(11, 0), patientId: 'p1', visitId: 'v')
              .copyWith(arrivedAt: at(11, 0)),
        ],
        visits: [vis('v', 'p1', at(11, 0), status: VisitStatus.cancelled)],
        patients: [pat('p1')],
      );
      expect(rowIds(d), ['q_t']);
      expect(d.upNext!.entryId, 't');
    });

    test('a visit with its token queued is not duplicated, whatever the '
        'token status', () {
      for (final s in [
        QueueStatus.waiting,
        QueueStatus.called,
        QueueStatus.inConsultation,
        QueueStatus.completed,
        QueueStatus.skipped,
      ]) {
        final d = dash(
          queue: [tok('t', 1, at(11, 0),
              patientId: 'p1', visitId: 'v', status: s)],
          visits: [vis('v', 'p1', at(11, 0))],
          patients: [pat('p1')],
        );
        expect(rowIds(d), ['q_t'], reason: s.name);
      }
    });

    test('a home visit is a booked row with a maps link and never up next, '
        'even when a walk-in waits', () {
      final d = dash(
        queue: [tok('w', 1, at(11, 30), name: 'Walker')],
        visits: [
          vis('h', 'p1', at(15, 0),
              type: VisitType.home, address: 'MG Road, Pune'),
        ],
        patients: [pat('p1')],
      );
      expect(d.upNext!.entryId, 'w');
      expect(d.upNext!.isHomeVisit, isFalse);
      final row = d.schedule!.firstWhere((r) => r.id == 'v_h');
      expect(row.status, ScheduleStatus.booked);
      expect(row.kindLabel, 'Home visit');
      expect(row.mapsUrl,
          contains(Uri.encodeComponent('MG Road, Pune')));
      expect(d.nextBooking, at(15, 0));
    });

    test('a home visit alone leaves up next empty', () {
      final d = dash(
        visits: [vis('h', 'p1', at(15, 0), type: VisitType.home)],
        patients: [pat('p1')],
      );
      expect(d.upNext, isNull);
    });

    test('an arrived token linked to a home visit carries the address', () {
      final d = dash(
        queue: [
          tok('t', 1, at(11, 0), patientId: 'p1', visitId: 'h')
              .copyWith(arrivedAt: at(11, 0)),
        ],
        visits: [
          vis('h', 'p1', at(11, 0),
              type: VisitType.home, address: '  12 Park St  '),
        ],
        patients: [pat('p1')],
      );
      expect(d.upNext!.isHomeVisit, isTrue);
      expect(d.upNext!.homeAddress, '12 Park St');
    });

    test('a completed visit with no token is done and counted as seen', () {
      final d = dash(
        visits: [vis('v', 'p1', at(9, 0), status: VisitStatus.completed)],
        patients: [pat('p1')],
      );
      expect(d.schedule!.single.status, ScheduleStatus.done);
      expect(d.glance!.seen, 1);
      expect(d.glance!.total, 1);
    });

    test('a missed visit with no token is missed and not in the total', () {
      final d = dash(
        visits: [
          vis('m', 'p1', at(9, 0), status: VisitStatus.missed),
          vis('b', 'p1', at(15, 0)),
        ],
        patients: [pat('p1')],
      );
      expect(
        {for (final r in d.schedule!) r.id: r.status},
        {'v_m': ScheduleStatus.missed, 'v_b': ScheduleStatus.booked},
      );
      expect(d.glance!.seen, 0);
      expect(d.glance!.total, 1);
    });

    test('two visits at the same start both show, in input order', () {
      final d = dash(
        visits: [vis('vB', 'p1', at(10, 0)), vis('vA', 'p1', at(10, 0))],
        patients: [pat('p1')],
      );
      expect(rowIds(d), ['v_vB', 'v_vA']);
    });

    test('100 visits at the same start keep their input order '
        '(the sort is stable)', () {
      final visits = [
        for (var i = 0; i < 100; i++)
          vis('v${(99 - i).toString().padLeft(3, '0')}', 'p1', at(10, 0)),
      ];
      final d = dash(visits: visits, patients: [pat('p1')]);
      expect(rowIds(d), [for (final v in visits) 'v_${v.id}']);
    });

    test('overlapping visit durations both show, in time order', () {
      final d = dash(
        visits: [
          vis('b', 'p1', at(14, 30), minutes: 30),
          vis('a', 'p1', at(14, 0), minutes: 60),
        ],
        patients: [pat('p1')],
      );
      expect(rowIds(d), ['v_a', 'v_b']);
      expect(d.nextBooking, at(14, 0));
    });

    test('a visit exactly at now is still the next booking', () {
      final d = dash(
          visits: [vis('v', 'p1', noon)], patients: [pat('p1')]);
      expect(d.nextBooking, noon);
      expect(d.schedule!.single.status, ScheduleStatus.booked);
    });

    test('a visit one minute ago stays on the schedule but is not the next '
        'booking', () {
      final d = dash(
          visits: [vis('v', 'p1', at(11, 59))], patients: [pat('p1')]);
      expect(rowIds(d), ['v_v']);
      expect(d.nextBooking, isNull);
    });

    test('nextBooking picks the earliest future one from unsorted input', () {
      final d = dash(
        visits: [
          vis('a', 'p1', at(17, 0)),
          vis('b', 'p1', at(14, 0)),
          vis('c', 'p1', at(11, 0)),
          vis('d', 'p1', at(13, 0)),
        ],
        patients: [pat('p1')],
      );
      expect(d.nextBooking, at(13, 0));
    });

    test('nextBooking ignores cancelled, missed, completed and deleted '
        'visits', () {
      final d = dash(
        visits: [
          vis('c', 'p1', at(12, 30), status: VisitStatus.cancelled),
          vis('m', 'p1', at(12, 35), status: VisitStatus.missed),
          vis('d', 'p1', at(12, 40), status: VisitStatus.completed),
          vis('x', 'p1', at(12, 45), deleted: true),
          vis('ok', 'p1', at(13, 0)),
        ],
        patients: [pat('p1')],
      );
      expect(d.nextBooking, at(13, 0));
    });

    test('nextBooking skips a booking that already arrived early', () {
      final early = booked('e', 1, at(12, 30));
      final d = dash(
        // Arrived early: check-in moved to now.
        queue: [early.entry.copyWith(checkedInAt: noon, arrivedAt: noon)],
        visits: [early.visit, vis('later', 'p1', at(14, 0))],
        patients: [pat('p1')],
      );
      expect(d.upNext!.entryId, 'e');
      expect(d.nextBooking, at(14, 0));
    });
  });

  // -------------------------------------------------------------------------
  group('Shared tokens (groups)', () {
    test('patients on one token are one schedule row and one in the counts',
        () {
      final d = dash(queue: [
        tok('ga', 4, at(11, 30), name: 'Asha', group: 'g'),
        tok('gb', 4, at(11, 30), name: 'Bala', group: 'g'),
      ]);
      expect(d.schedule, hasLength(1));
      expect(d.schedule!.single.name, 'Asha & Bala');
      expect(d.glance!.waiting, 1);
      expect(d.glance!.total, 1);
    });

    test('up next names a three-person token "first + 2" and points at the '
        'first entry in call order', () {
      final u = dash(queue: [
        tok('gc', 4, at(11, 30), name: 'Chitra', group: 'g'),
        tok('ga', 4, at(11, 30), name: 'Asha', group: 'g'),
        tok('gb', 4, at(11, 30), name: 'Bala', group: 'g'),
        tok('other', 5, at(11, 0), name: 'Other', group: 'h'),
      ]).upNext!;
      expect(u.entryId, 'ga');
      expect(u.name, 'Chitra + 2'); // names follow input order
      expect(u.tokenNumber, 4);
    });

    test('a two-person token is named "A & B" in up next', () {
      final u = dash(queue: [
        tok('ga', 4, at(11, 30), name: 'Asha', group: 'g'),
        tok('gb', 4, at(11, 30), name: 'Bala', group: 'g'),
      ]).upNext!;
      expect(u.name, 'Asha & Bala');
    });

    test('visits booked together (one group, no tokens) are one row', () {
      final d = dash(
        visits: [
          vis('a', 'pa', at(17, 0), group: 'g'),
          vis('b', 'pb', at(17, 0), group: 'g'),
        ],
        patients: [
          pat('pa', first: 'Asha', last: 'Rao'),
          pat('pb', first: 'Bala', last: 'Rao'),
        ],
      );
      expect(d.schedule, hasLength(1));
      expect(d.schedule!.single.name, 'Asha Rao & Bala Rao');
    });

    test('an empty groupId string is not a group', () {
      final d = dash(queue: [
        tok('a', 1, at(11, 0), name: 'A', group: ''),
        tok('b', 2, at(11, 0), name: 'B', group: ''),
      ]);
      expect(d.schedule, hasLength(2));
      expect(d.upNext!.name, 'A');
    });
  });

  // -------------------------------------------------------------------------
  group('Missing or odd patient data', () {
    test('a patient id missing from the list: falls back to the walk-in '
        'name, then to "Walk-in", and never crashes', () {
      final named = dash(queue: [
        tok('a', 1, at(11, 0), patientId: 'ghost', name: 'Ravi'),
      ]);
      expect(named.upNext!.name, 'Ravi');
      expect(named.upNext!.patient, isNull);
      expect(named.upNext!.details, 'Walk-in · not registered');

      final unnamed = dash(queue: [
        tok('a', 1, at(11, 0), patientId: 'ghost'),
      ]);
      expect(unnamed.upNext!.name, 'Walk-in');
      expect(unnamed.schedule!.single.firstName, 'Walk-in');
      expect(unnamed.schedule!.single.kindLabel, 'Walk-in');
      expect(unnamed.schedule!.single.ageSex, isNull);
    });

    test('a registered patient with an empty name falls back to the walk-in '
        'name or "Walk-in"', () {
      final blank = pat('p1', first: '', last: '');
      final d1 = dash(
        queue: [tok('a', 1, at(11, 0), patientId: 'p1')],
        patients: [blank],
      );
      expect(d1.upNext!.name, 'Walk-in');
      final d2 = dash(
        queue: [tok('a', 1, at(11, 0), patientId: 'p1', name: 'Typed')],
        patients: [blank],
      );
      expect(d2.upNext!.name, 'Typed');
    });

    test('a whitespace-only walk-in name is treated as no name', () {
      final d = dash(queue: [tok('a', 1, at(11, 0), name: '   ')]);
      expect(d.upNext!.name, 'Walk-in');
    });

    test('a patient with only a last name uses it as name and first name',
        () {
      final d = dash(
        queue: [tok('a', 1, at(11, 0), patientId: 'p1')],
        patients: [pat('p1', first: '', last: 'Nair')],
      );
      expect(d.upNext!.name, 'Nair');
      expect(d.schedule!.single.firstName, 'Nair');
    });

    test('a null patient list means still loading: no up next at all', () {
      final d = buildDashboard(
        now: noon,
        queue: [tok('a', 1, at(11, 0), name: 'A')],
        visits: const [],
        patients: null,
      );
      expect(d.upNext, isNull);
      expect(d.schedule, isNull);
    });
  });

  // -------------------------------------------------------------------------
  group('Large queue', () {
    // An independent definition of the call order, as a sort key.
    List<int> key(QueueEntry e) => [
          e.priority == QueuePriority.urgent ? 0 : 1,
          e.tokenNumber > 0 ? 0 : 1,
          e.tokenNumber > 0 ? e.tokenNumber : 0,
          e.checkedInAt.millisecondsSinceEpoch,
        ];

    int cmp(QueueEntry a, QueueEntry b) {
      final ka = key(a), kb = key(b);
      for (var i = 0; i < ka.length; i++) {
        if (ka[i] != kb[i]) return ka[i].compareTo(kb[i]);
      }
      return a.id.compareTo(b.id);
    }

    List<QueueEntry> make() {
      final rnd = Random(7);
      final yesterday = at(9, 0).subtract(const Duration(days: 1));
      return [
        for (var i = 0; i < 200; i++)
          tok(
            'e${i.toString().padLeft(3, '0')}',
            rnd.nextInt(30), // 0 = no number yet; plenty of duplicates
            at(8, 0).add(Duration(minutes: rnd.nextInt(180))),
            urgent: rnd.nextInt(5) == 0,
            name: 'P$i',
            status: switch (rnd.nextInt(10)) {
              0 => QueueStatus.completed,
              1 => QueueStatus.cancelled,
              _ => QueueStatus.waiting,
            },
            deleted: rnd.nextInt(25) == 0,
            date: rnd.nextInt(20) == 0 ? queueDateKeyFor(yesterday) : null,
          ),
      ];
    }

    List<QueueEntry> expected(List<QueueEntry> all) => [
          for (final e in all)
            if (e.status == QueueStatus.waiting &&
                !e.isDeleted &&
                e.queueDate == '2026-09-23')
              e,
        ]..sort(cmp);

    test('200 entries: callOrder equals the independently computed order',
        () {
      final all = make();
      final want = ids(expected(all));
      expect(want.length, greaterThan(100)); // the sample is meaningful
      expect(ids(callOrder(
          all.where((e) => e.queueDate == '2026-09-23'))), want);
    });

    test('200 entries: up next is the first of that order, in any input '
        'order', () {
      final all = make();
      final want = ids(expected(all));
      expect(dash(queue: all).upNext!.entryId, want.first);
      expect(dash(queue: all.reversed.toList()).upNext!.entryId, want.first);
      final shuffled = [...all]..shuffle(Random(3));
      expect(dash(queue: shuffled).upNext!.entryId, want.first);
    });

    test('200 entries: the schedule holds exactly the live entries of today',
        () {
      final all = make();
      final live = [
        for (final e in all)
          if (!e.isDeleted &&
              e.queueDate == '2026-09-23' &&
              e.status != QueueStatus.cancelled)
            'q_${e.id}',
      ]..sort();
      expect(([...rowIds(dash(queue: all))]..sort()), live);
    });
  });
}
