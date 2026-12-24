import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

import '../queue/queue_harness.dart';

/// The Schedule (VisitRepository) and the Queue (QueueRepository) are two
/// doors onto the same appointment. Whatever door is used, the visit, its
/// payment and its queue token must end up telling the same story.
void main() {
  useQueueDatabase();

  late QueueHarness h;

  setUp(() async {
    h = await QueueHarness.create();
    autoMoneyTracking = true;
  });
  tearDown(() {
    autoMoneyTracking = false;
    return QueueHarness.tearDownSession();
  });

  test('by default, completing a visit records no money', () async {
    autoMoneyTracking = false;
    await h.seedVisit('manual', DateTime.now(), patientId: 'p1');
    await h.visits.updateStatus('manual', VisitStatus.completed);
    expect((await h.visit('manual')).isPaid, isFalse);
    expect(await h.revenueEntryCount('manual'), 0);
  });

  Future<QueueEntry> booked(
    String visitId,
    DateTime start, {
    String patientId = 'p1',
    VisitType type = VisitType.clinic,
    String? groupId,
  }) async {
    final v = await h.seedVisit(
      visitId,
      start,
      patientId: patientId,
      type: type,
      groupId: groupId,
    );
    final e = await h.queue.checkInVisit(v);
    // Past their time, these patients have come.
    if (!start.isAfter(DateTime.now())) await h.queue.markArrived(e.id);
    return h.entry(e.id);
  }

  Future<QueueStatus> tokenOf(String visitId) async =>
      (await h.queueLocal.getEntryByLinkedVisitId(visitId))!.status;

  Future<List<String>> upNext() async => [
    for (final e in callOrder(await h.today()))
      e.linkedVisitId ?? e.id,
  ];

  group('finishing the same visit from both doors', () {
    test(
      'Schedule first, then Queue: same visit state, one payment, token done',
      () async {
        final e = await booked('v1', earlyToday());
        await h.queue.callAndStart(entryId: e.id);
        await h.visits.updateStatus('v1', VisitStatus.completed);
        expect(
          await tokenOf('v1'),
          QueueStatus.completed,
          reason: 'finishing the visit finishes its token',
        );
        await h.queue.complete(e.id); // a stale Finish tap: harmless
        final v = await h.visit('v1');
        expect(v.status, VisitStatus.completed);
        expect(v.isPaid, isTrue);
        expect(v.amountCharged, 500);
        expect(await h.revenueEntryCount('v1'), 1);
        expect(await tokenOf('v1'), QueueStatus.completed);
      },
    );

    test(
      'Queue first, then Schedule: same visit state, one payment, token done',
      () async {
        final e = await booked('v2', earlyToday());
        await h.queue.callAndStart(entryId: e.id);
        await h.queue.complete(e.id);
        await h.visits.updateStatus('v2', VisitStatus.completed);
        final v = await h.visit('v2');
        expect(v.status, VisitStatus.completed);
        expect(v.isPaid, isTrue);
        expect(v.amountCharged, 500);
        expect(await h.revenueEntryCount('v2'), 1);
        expect(await tokenOf('v2'), QueueStatus.completed);
      },
    );

    test('both orders leave identical visit state', () async {
      final a = await booked('va', earlyToday());
      final b = await booked('vb', earlyToday(), patientId: 'p2');
      await h.queue.callAndStart(entryId: a.id);
      await h.visits.updateStatus('va', VisitStatus.completed);
      await h.queue.complete(a.id);
      await h.queue.callAndStart(entryId: b.id);
      await h.queue.complete(b.id);
      await h.visits.updateStatus('vb', VisitStatus.completed);
      final va = await h.visit('va');
      final vb = await h.visit('vb');
      expect(
        (va.status, va.isPaid, va.amountCharged, va.visitType),
        (vb.status, vb.isPaid, vb.amountCharged, vb.visitType),
      );
      expect(await h.revenueEntryCount('va'), await h.revenueEntryCount('vb'));
      expect(await h.revenueEntryCount('va'), 1);
    });

    test('both at the very same moment still pay once', () async {
      final e = await booked('vrace', earlyToday());
      await h.queue.callAndStart(entryId: e.id);
      await Future.wait([
        h.queue.complete(e.id),
        h.visits.updateStatus('vrace', VisitStatus.completed),
        h.visits.updateStatus('vrace', VisitStatus.completed),
      ]);
      expect(await h.revenueEntryCount('vrace'), 1);
      expect((await h.visit('vrace')).isPaid, isTrue);
      expect(await tokenOf('vrace'), QueueStatus.completed);
    });

    test(
      'a home visit gets one pending payment whichever door finishes it',
      () async {
        final e = await booked('hv', earlyToday(), type: VisitType.home);
        await h.queue.callAndStart(entryId: e.id);
        await h.visits.updateStatus('hv', VisitStatus.completed);
        await h.queue.complete(e.id);
        await h.visits.updateStatus('hv', VisitStatus.completed);
        expect(await h.pendingPaymentCount('hv'), 1);
        expect(await h.revenueEntryCount('hv'), 0);
        expect((await h.visit('hv')).isPaid, isFalse);
        expect(await tokenOf('hv'), QueueStatus.completed);
      },
    );

    test(
      'a visit never checked in finishes from the Schedule with no token',
      () async {
        await h.seedVisit('lone', earlyToday());
        await h.visits.updateStatus('lone', VisitStatus.completed);
        expect((await h.visit('lone')).status, VisitStatus.completed);
        expect(await h.revenueEntryCount('lone'), 1);
        expect(await h.today(), isEmpty);
      },
    );

    test(
      'finishing a waiting token from the Schedule removes it from Up next',
      () async {
        await booked('v1', earlyToday());
        final b = await booked('v2', earlyToday(), patientId: 'p2');
        expect(await upNext(), ['v1', 'v2']);
        await h.visits.updateStatus('v1', VisitStatus.completed);
        expect(await upNext(), ['v2']);
        expect((await h.queue.callNext()).id, b.id);
      },
    );
  });

  group('cancelling from the Schedule', () {
    test('a waiting token is cancelled and leaves Up next', () async {
      await booked('v1', earlyToday());
      await booked('v2', earlyToday(), patientId: 'p2');
      await h.visits.cancelVisit('v1');
      expect(await tokenOf('v1'), QueueStatus.cancelled);
      expect(await upNext(), ['v2']);
      expect(await h.revenueEntryCount('v1'), 0);
    });

    test(
      'a called, skipped or in-consultation token is cancelled too',
      () async {
        final c = await booked('vc', earlyToday());
        final s = await booked('vs', earlyToday(), patientId: 'p2');
        final i = await booked('vi', earlyToday(), patientId: 'p3');
        await h.queue.callEntry(c.id);
        await h.queue.skip(s.id);
        await h.queue.callAndStart(entryId: i.id, allowConcurrent: true);
        for (final id in ['vc', 'vs', 'vi']) {
          await h.visits.cancelVisit(id);
          expect(await tokenOf(id), QueueStatus.cancelled, reason: id);
        }
        // Nobody is "being served" any more, so the queue is not stuck.
        expect((await h.today()).where((e) => e.isActiveServing), isEmpty);
      },
    );

    test('a finished token is left as it was', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.callAndStart(entryId: e.id);
      await h.queue.complete(e.id);
      await h.visits.cancelVisit('v1');
      expect(await tokenOf('v1'), QueueStatus.completed);
    });

    test(
      'everyone on a shared token is cancelled when the visits are',
      () async {
        await booked('g1', earlyToday(), groupId: 'grp');
        await booked('g2', earlyToday(), patientId: 'p2', groupId: 'grp');
        await h.visits.cancelVisit('g1');
        await h.visits.cancelVisit('g2');
        expect(await tokenOf('g1'), QueueStatus.cancelled);
        expect(await tokenOf('g2'), QueueStatus.cancelled);
        expect(await upNext(), isEmpty);
      },
    );

    test(
      'taking one patient off a shared appointment keeps the rest',
      () async {
        await booked('g1', earlyToday(), groupId: 'grp');
        await booked('g2', earlyToday(), patientId: 'p2', groupId: 'grp');
        await h.visits.cancelVisit('g2');
        expect(await tokenOf('g2'), QueueStatus.cancelled);
        expect(await tokenOf('g1'), QueueStatus.waiting);
        expect(await upNext(), ['g1']);
      },
    );

    test(
      'a cancelled booking can be brought back and gets its place again',
      () async {
        await booked('v1', earlyToday());
        await h.visits.cancelVisit('v1');
        expect(await upNext(), isEmpty);
        await h.visits.updateStatus('v1', VisitStatus.scheduled);
        expect(await tokenOf('v1'), QueueStatus.waiting);
        expect(await upNext(), ['v1']);
      },
    );

    test(
      'putting a visit back to booked does not revive a token the doctor skipped',
      () async {
        final e = await booked('v1', earlyToday());
        await h.queue.skip(e.id);
        await h.visits.updateStatus('v1', VisitStatus.scheduled);
        expect(await tokenOf('v1'), QueueStatus.skipped);
      },
    );
  });

  group('missed from the Schedule', () {
    test('a waiting or called token is skipped (can be requeued)', () async {
      final w = await booked('vw', earlyToday());
      final c = await booked('vc', earlyToday(), patientId: 'p2');
      await h.queue.callEntry(c.id);
      await h.visits.updateStatus('vw', VisitStatus.missed);
      await h.visits.updateStatus('vc', VisitStatus.missed);
      expect(await tokenOf('vw'), QueueStatus.skipped);
      expect(await tokenOf('vc'), QueueStatus.skipped);
      expect(await upNext(), isEmpty);
      expect((await h.visit('vw')).status, VisitStatus.missed);
      expect(await h.revenueEntryCount('vw'), 0);
      await h.queue.requeue(w.id); // the doctor can still bring them back
      expect(await upNext(), ['vw']);
    });

    test('a patient already in consultation is not pulled out', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.callAndStart(entryId: e.id);
      await h.visits.updateStatus('v1', VisitStatus.missed);
      expect(await tokenOf('v1'), QueueStatus.inConsultation);
    });

    test(
      'a missed visit marked booked again puts its token back in line',
      () async {
        await booked('v1', earlyToday());
        await h.visits.updateStatus('v1', VisitStatus.missed);
        await h.visits.updateStatus('v1', VisitStatus.scheduled);
        expect(await tokenOf('v1'), QueueStatus.waiting);
        expect(await upNext(), ['v1']);
      },
    );
  });

  group('rescheduling a visit that has a token', () {
    test('the waiting token follows to the new time on the same day', () async {
      final e = await booked('v1', lateToday());
      final soon = lateToday().subtract(const Duration(minutes: 20));
      await h.visits.rescheduleVisit('v1', newStart: soon);
      final moved = await h.queueLocal.getEntryByLinkedVisitId('v1');
      expect(moved!.id, e.id);
      expect(moved.tokenNumber, e.tokenNumber);
      expect(moved.checkedInAt, soon);
      expect(await h.today(), hasLength(1), reason: 'no second token');
    });

    test(
      'moved later, a patient who was here is expected again',
      () async {
        await booked('v1', lateToday());
        await h.visits.rescheduleVisit('v1', newStart: earlyToday());
        expect(await upNext(), isEmpty, reason: 'late, not here');
        await h.queue.checkIn(patientId: 'p1');
        expect(await upNext(), ['v1']);
        // Moved to a time that has come: still here.
        await h.visits.rescheduleVisit(
          'v1',
          newStart: earlyToday().add(const Duration(seconds: 1)),
        );
        expect(await upNext(), ['v1']);
        await h.visits.rescheduleVisit('v1', newStart: lateToday());
        expect(
          await upNext(),
          isEmpty,
          reason: 'no ghost left at the old time',
        );
        expect(
          (await h.queueLocal.getEntryByLinkedVisitId('v1'))!.checkedInAt,
          lateToday(),
        );
      },
    );

    test('moved to another day the old token is gone from today', () async {
      await booked('v1', earlyToday());
      await h.visits.rescheduleVisit('v1', newStart: tomorrowAt(10));
      expect(await h.today(), isEmpty);
      expect(await upNext(), isEmpty);
      // Checked in on its new day it starts that day's numbering.
      final v = await h.visit('v1');
      final fresh = await h.queue.checkInVisit(v);
      expect(fresh.tokenNumber, 1);
      expect(fresh.queueDate, queueDateKeyFor(tomorrowAt(10)));
      expect(await h.today(), isEmpty);
    });

    test(
      'not here yet, missed or called, then moved: a token on the new day',
      () async {
        final s = await booked('vs', earlyToday());
        await h.queue.skip(s.id);
        await booked('vm', earlyToday(), patientId: 'p2');
        await h.visits.updateStatus('vm', VisitStatus.missed);
        final c = await booked('vc', earlyToday(), patientId: 'p3');
        await h.queue.callEntry(c.id);
        for (final (i, id) in ['vs', 'vm', 'vc'].indexed) {
          await h.visits.rescheduleVisit(id, newStart: tomorrowAt(9 + i));
          final fresh = await h.queue.checkInVisit(await h.visit(id));
          expect(fresh.queueDate, queueDateKeyFor(tomorrowAt(9)), reason: id);
          expect(fresh.status, QueueStatus.waiting, reason: id);
          expect(fresh.arrivedAt, isNull, reason: id);
          expect(fresh.calledAt, isNull, reason: id);
        }
        expect(await h.today(), isEmpty);
      },
    );

    test('not here yet, then moved within the day: expected again', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.skip(e.id);
      await h.visits.rescheduleVisit('v1', newStart: lateToday());
      expect(await tokenOf('v1'), QueueStatus.waiting);
      expect(await upNext(), isEmpty);
      await h.queue.checkIn(patientId: 'p1');
      expect(await upNext(), ['v1']);
    });

    test('a token left on the old day by an older version is replaced', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.skip(e.id);
      await h.visitLocal.updateVisit('v1', {'scheduledStart': tomorrowAt(9)});
      final fresh = await h.queue.checkInVisit(await h.visit('v1'));
      expect(fresh.queueDate, queueDateKeyFor(tomorrowAt(9)));
      expect(await h.today(), isEmpty);
    });

    test(
      'a token already in consultation stays where it is',
      () async {
        final i = await booked('vi', earlyToday(), patientId: 'p2');
        await h.queue.callAndStart(entryId: i.id);
        await h.visits.rescheduleVisit('vi', newStart: lateToday());
        expect(await tokenOf('vi'), QueueStatus.inConsultation);
      },
    );

    test('a visit with no token yet reschedules without trouble', () async {
      await h.seedVisit('lone', earlyToday());
      await h.visits.rescheduleVisit('lone', newStart: lateToday());
      expect((await h.visit('lone')).scheduledStart, lateToday());
      expect(await h.today(), isEmpty);
    });
  });
}
