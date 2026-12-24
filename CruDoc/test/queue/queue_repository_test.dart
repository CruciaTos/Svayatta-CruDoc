import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

import 'queue_harness.dart';

/// QueueRepository + QueueLocalService against the app's real SQLite schema
/// (see queue_harness.dart). Nothing here touches the network or the real app.
void main() {
  useQueueDatabase();

  late QueueHarness h;

  setUp(() async {
    h = await QueueHarness.create();
  });
  tearDown(QueueHarness.tearDownSession);

  Future<QueueEntry> walkIn(
    String name, {
    QueuePriority priority = QueuePriority.normal,
  }) => h.queue.checkIn(walkInName: name, priority: priority);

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
    return h.queue.checkInVisit(v);
  }

  Future<QueueStatus> statusOf(String id) async => (await h.entry(id)).status;

  group('check-in', () {
    test('needs exactly one of a patient or a walk-in name', () async {
      await expectLater(
        h.queue.checkIn(),
        throwsA(isA<QueueValidationException>()),
      );
      await expectLater(
        h.queue.checkIn(patientId: 'p1', walkInName: 'Asha'),
        throwsA(isA<QueueValidationException>()),
      );
      expect(await h.today(), isEmpty);
    });

    test('a patient booked today keeps the booking and its token', () async {
      final b = await booked('v1', earlyToday());
      final e = await h.queue.checkIn(
        patientId: 'p1',
        reason: 'Fever',
        priority: QueuePriority.urgent,
      );
      expect(e.id, b.id);
      expect(e.linkedVisitId, 'v1');
      expect(e.reason, 'Fever');
      expect(e.priority, QueuePriority.urgent);
      expect(callOrder(await h.today()).single.id, b.id);
      // A second check-in, by mistake: still one token.
      expect((await h.queue.checkIn(patientId: 'p1')).id, b.id);
      expect(await h.today(), hasLength(1));
    });

    test('a booking with no token yet, or marked not here, is used', () async {
      await h.seedVisit('v1', lateToday());
      final e = await h.queue.checkIn(patientId: 'p1');
      expect(e.linkedVisitId, 'v1');
      await h.queue.skip(e.id);
      final back = await h.queue.checkIn(patientId: 'p1');
      expect(back.id, e.id);
      expect(back.status, QueueStatus.waiting);
      expect(await h.today(), hasLength(1));
    });

    test('a finished, cancelled, home or other-day booking is not', () async {
      final done = await booked('v1', earlyToday());
      await h.queue.callAndStart(entryId: done.id);
      await h.queue.complete(done.id);
      await h.seedVisit('v2', lateToday(), status: VisitStatus.cancelled);
      await h.seedVisit('v3', lateToday(), type: VisitType.home);
      await h.seedVisit('v4', tomorrowAt(10));
      final e = await h.queue.checkIn(patientId: 'p1');
      expect(e.id, isNot(done.id));
      expect(e.linkedVisitId, isNull);
    });

    test('asked for another doctor, it is a separate visit', () async {
      final b = await booked('v1', earlyToday());
      final other = await h.queue.checkIn(
        patientId: 'p1',
        attendingDoctorUid: 'doc-2',
      );
      expect(other.id, isNot(b.id));
      // The owner's bookings carry no doctor id.
      final own = await h.queue.checkIn(
        patientId: 'p1',
        attendingDoctorUid: kTestClinicId,
      );
      expect(own.id, b.id);
    });

    test('tokens increase 1, 2, 3 through the day', () async {
      final a = await walkIn('A');
      final b = await h.queue.checkIn(patientId: 'p2');
      final c = await walkIn('C');
      expect([a.tokenNumber, b.tokenNumber, c.tokenNumber], [1, 2, 3]);
    });

    test('concurrent check-ins never share a token', () async {
      final made = await Future.wait([
        for (var i = 0; i < 8; i++) walkIn('W$i'),
      ]);
      expect(made.map((e) => e.tokenNumber).toSet(), {1, 2, 3, 4, 5, 6, 7, 8});
    });

    test('the next day starts again at token 1', () async {
      await walkIn('A');
      await walkIn('B');
      final t1 = await booked('vt1', tomorrowAt(9), patientId: 'p2');
      final t2 = await booked('vt2', tomorrowAt(10), patientId: 'p3');
      expect([t1.tokenNumber, t2.tokenNumber], [1, 2]);
      final todays = await h.today();
      expect(todays.map((e) => e.tokenNumber), [1, 2]);
      expect(
        todays.every((e) => e.queueDate == queueDateKeyFor(DateTime.now())),
        isTrue,
      );
    });
  });

  group('callNext', () {
    test('calls exactly the first of callOrder: urgent first', () async {
      await walkIn('A');
      await walkIn('B');
      final urgent = await walkIn('U', priority: QueuePriority.urgent);
      final expected = callOrder(await h.today()).first;
      expect(expected.id, urgent.id);
      final called = await h.queue.callNext();
      expect(called.id, urgent.id);
      expect(called.status, QueueStatus.called);
      expect(called.calledAt, isNotNull);
      expect(await statusOf(urgent.id), QueueStatus.called);
    });

    test('otherwise the lowest token number', () async {
      final a = await walkIn('A');
      await walkIn('B');
      final called = await h.queue.callNext();
      expect(called.id, a.id);
    });

    test('a pre-booked token whose slot has not come is not called', () async {
      final later = await booked('vlate', lateToday());
      expect(later.tokenNumber, 1);
      final w = await walkIn('Walk');
      expect(w.tokenNumber, 2);
      final called = await h.queue.callNext();
      expect(called.id, w.id);
    });

    test(
      'a late patient is called only once checked in, then by their token',
      () async {
        final early = await booked('vearly', earlyToday());
        final w = await walkIn('Walk');
        expect(callOrder(await h.today()).map((e) => e.id), [w.id]);
        final before = DateTime.now();
        await h.queue.markArrived(early.id);
        // They have waited since they came, not since their slot.
        final here = await h.entry(early.id);
        expect(here.checkedInAt.isBefore(before), isFalse);
        final called = await h.queue.callNext();
        expect(called.id, early.id);
      },
    );

    test('marking the patient arrived makes a future slot callable', () async {
      final later = await booked('vlate', lateToday());
      await expectLater(
        h.queue.callNext(),
        throwsA(isA<QueueEmptyException>()),
      );
      await h.queue.markArrived(later.id);
      final called = await h.queue.callNext();
      expect(called.id, later.id);
    });

    test(
      'markArrived moves the check-in time to now, not before the slot',
      () async {
        final later = await booked('vlate', lateToday());
        final before = DateTime.now();
        await h.queue.markArrived(later.id);
        final moved = await h.entry(later.id);
        expect(moved.checkedInAt.isBefore(before), isFalse);
        expect(moved.checkedInAt.isBefore(later.checkedInAt), isTrue);
        // A second tap changes nothing.
        await h.queue.markArrived(later.id);
        expect((await h.entry(later.id)).checkedInAt, moved.checkedInAt);
      },
    );

    test('markArrived refuses a token that is no longer waiting', () async {
      final a = await walkIn('A');
      await h.queue.callNext();
      await expectLater(
        h.queue.markArrived(a.id),
        throwsA(isA<QueueInvalidTransitionException>()),
      );
    });

    test(
      'throws QueueAlreadyServingException while someone is called',
      () async {
        final a = await walkIn('A');
        await walkIn('B');
        await h.queue.callNext();
        await expectLater(
          h.queue.callNext(),
          throwsA(
            isA<QueueAlreadyServingException>().having(
              (e) => e.activeEntry.id,
              'activeEntry',
              a.id,
            ),
          ),
        );
      },
    );

    test('and while someone is in consultation', () async {
      final a = await walkIn('A');
      await walkIn('B');
      await h.queue.callAndStart(entryId: a.id);
      await expectLater(
        h.queue.callNext(),
        throwsA(isA<QueueAlreadyServingException>()),
      );
    });

    test('allowConcurrent calls the next one anyway (physio)', () async {
      final a = await walkIn('A');
      final b = await walkIn('B');
      await h.queue.callAndStart(entryId: a.id);
      final called = await h.queue.callNext(allowConcurrent: true);
      expect(called.id, b.id);
      expect((await h.today()).where((e) => e.isActiveServing), hasLength(2));
    });

    test('throws QueueEmptyException when nobody is waiting', () async {
      await expectLater(
        h.queue.callNext(),
        throwsA(isA<QueueEmptyException>()),
      );
      final a = await walkIn('A');
      await h.queue.callAndStart(entryId: a.id);
      await h.queue.complete(a.id);
      await expectLater(
        h.queue.callNext(),
        throwsA(isA<QueueEmptyException>()),
      );
    });

    test('a stale called token from yesterday does not block today', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      await h.queueLocal.checkIn(
        QueueEntry(
          id: 'old-called',
          doctorId: kTestClinicId,
          walkInName: 'Old',
          tokenNumber: 0,
          queueDate: queueDateKeyFor(yesterday),
          status: QueueStatus.called,
          checkedInAt: yesterday,
          calledAt: yesterday,
          createdAt: yesterday,
          updatedAt: yesterday,
        ),
      );
      final a = await walkIn('A');
      final called = await h.queue.callNext();
      expect(called.id, a.id);
      expect(a.tokenNumber, 1, reason: "today's numbering starts fresh");
    });
  });

  group("today's queue", () {
    test('only today, never yesterday or soft-deleted tokens', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      await h.queueLocal.checkIn(
        QueueEntry(
          id: 'yday',
          doctorId: kTestClinicId,
          walkInName: 'Yesterday',
          tokenNumber: 0,
          queueDate: queueDateKeyFor(yesterday),
          status: QueueStatus.waiting,
          checkedInAt: yesterday,
          createdAt: yesterday,
          updatedAt: yesterday,
        ),
      );
      final a = await walkIn('A');
      final b = await walkIn('B');
      await h.queue.softDeleteEntry(b.id);
      final todays = await h.queue.getTodaysQueue();
      expect(todays.map((e) => e.id), [a.id]);
      // The deleted one is gone from call order too.
      final called = await h.queue.callNext();
      expect(called.id, a.id);
      await expectLater(
        h.queue.callNext(allowConcurrent: true),
        throwsA(isA<QueueEmptyException>()),
      );
    });
  });

  group('callAndStart', () {
    test('success: in consultation, calledAt and start set together', () async {
      final a = await walkIn('A');
      final heard = <QueueEntry>[];
      final sub = QueueRepository.consultationStarts.listen(heard.add);
      addTearDown(sub.cancel);
      final started = await h.queue.callAndStart(entryId: a.id);
      expect(started.status, QueueStatus.inConsultation);
      expect(started.calledAt, isNotNull);
      expect(started.calledAt, started.consultationStartedAt);
      final stored = await h.entry(a.id);
      expect(stored.status, QueueStatus.inConsultation);
      expect(stored.calledAt, isNotNull);
      expect(stored.calledAt, stored.consultationStartedAt);
      await Future<void>.delayed(Duration.zero);
      expect(heard.map((e) => e.id), contains(a.id));
    });

    test('without an id it takes the next in call order', () async {
      await walkIn('A');
      final u = await walkIn('U', priority: QueuePriority.urgent);
      final started = await h.queue.callAndStart();
      expect(started.id, u.id);
    });

    test(
      'an entry that is no longer waiting is refused and left untouched',
      () async {
        final completed = await walkIn('Done');
        await h.queue.callAndStart(entryId: completed.id);
        await h.queue.complete(completed.id);

        final cancelled = await walkIn('Gone');
        await h.queue.cancel(cancelled.id);

        final called = await walkIn('Called');
        await h.queue.callEntry(called.id);

        for (final e in [completed, cancelled, called]) {
          final before = await h.entry(e.id);
          await expectLater(
            h.queue.callAndStart(entryId: e.id, allowConcurrent: true),
            throwsA(isA<QueueInvalidTransitionException>()),
            reason: before.status.value,
          );
          final after = await h.entry(e.id);
          expect(after.status, before.status);
          expect(after.calledAt, before.calledAt);
          expect(after.consultationStartedAt, before.consultationStartedAt);
          expect(after.completedAt, before.completedAt);
        }
      },
    );

    test('an unknown id is a validation error', () async {
      await expectLater(
        h.queue.callAndStart(entryId: 'nope'),
        throwsA(isA<QueueValidationException>()),
      );
    });

    test('is blocked while another token is being served', () async {
      final a = await walkIn('A');
      final b = await walkIn('B');
      await h.queue.callAndStart(entryId: a.id);
      await expectLater(
        h.queue.callAndStart(entryId: b.id),
        throwsA(isA<QueueAlreadyServingException>()),
      );
      expect(await statusOf(b.id), QueueStatus.waiting);
    });

    test('allowConcurrent starts a second patient beside the first', () async {
      final a = await walkIn('A');
      final b = await walkIn('B');
      await h.queue.callAndStart(entryId: a.id);
      await h.queue.callAndStart(entryId: b.id, allowConcurrent: true);
      expect(await statusOf(a.id), QueueStatus.inConsultation);
      expect(await statusOf(b.id), QueueStatus.inConsultation);
    });

    test(
      'a failing write leaves the token waiting, not stuck as called',
      () async {
        final flaky = FlakyQueueLocal();
        final fh = await QueueHarness.create(queueLocal: flaky);
        final a = await fh.queue.checkIn(walkInName: 'A');
        flaky.failUpdates = true;
        await expectLater(
          fh.queue.callAndStart(entryId: a.id),
          throwsA(isA<StateError>()),
        );
        flaky.failUpdates = false;
        final after = await fh.entry(a.id);
        expect(after.status, QueueStatus.waiting);
        expect(after.calledAt, isNull);
        expect(after.consultationStartedAt, isNull);
        // Nothing is blocking the next try.
        final retry = await fh.queue.callAndStart(entryId: a.id);
        expect(retry.status, QueueStatus.inConsultation);
      },
    );

    test(
      'a booked patient who came early is pulled to now and started',
      () async {
        final later = await booked('vlate', lateToday());
        final started = await h.queue.callAndStart(entryId: later.id);
        expect(started.status, QueueStatus.inConsultation);
        final stored = await h.entry(later.id);
        expect(stored.checkedInAt.isBefore(later.checkedInAt), isTrue);
        expect(stored.consultationStartedAt, isNotNull);
      },
    );

    test('moves only the mates still waiting on a shared token', () async {
      final lead = await booked('g1', earlyToday(), groupId: 'grp');
      final mate = await booked(
        'g2',
        earlyToday(),
        patientId: 'p2',
        groupId: 'grp',
      );
      expect(mate.tokenNumber, lead.tokenNumber);
      await h.queue.callAndStart(entryId: lead.id);
      expect(await statusOf(lead.id), QueueStatus.inConsultation);
      expect(await statusOf(mate.id), QueueStatus.inConsultation);
    });
  });

  group('releaseCalled', () {
    test('only a called token can be released', () async {
      final waiting = await walkIn('W');
      final inConsult = await walkIn('I');
      await h.queue.callAndStart(entryId: inConsult.id, allowConcurrent: true);
      final done = await walkIn('D');
      await h.queue.callAndStart(entryId: done.id, allowConcurrent: true);
      await h.queue.complete(done.id);
      for (final e in [waiting, inConsult, done]) {
        final before = await statusOf(e.id);
        await expectLater(
          h.queue.releaseCalled(e.id),
          throwsA(isA<QueueInvalidTransitionException>()),
          reason: before.value,
        );
        expect(await statusOf(e.id), before);
      }
    });

    test('keeps the token and check-in time, clears calledAt', () async {
      final a = await walkIn('A');
      final b = await walkIn('B');
      final called = await h.queue.callNext();
      expect(called.id, a.id);
      final calledRow = await h.entry(a.id);
      await h.queue.releaseCalled(a.id);
      final back = await h.entry(a.id);
      expect(back.status, QueueStatus.waiting);
      expect(back.tokenNumber, a.tokenNumber);
      expect(back.checkedInAt, calledRow.checkedInAt);
      expect(back.calledAt, isNull);
      expect((await h.rawQueueRow(a.id))['calledAt'], isNull);
      // Back at its old place: first again, ahead of the later token.
      final order = callOrder(await h.today());
      expect(order.map((e) => e.id), [a.id, b.id]);
      expect((await h.queue.callNext()).id, a.id);
    });

    test('mates called together are released together', () async {
      final lead = await booked('g1', earlyToday(), groupId: 'grp');
      final mate = await booked(
        'g2',
        earlyToday(),
        patientId: 'p2',
        groupId: 'grp',
      );
      await h.queue.callEntry(lead.id);
      expect(await statusOf(mate.id), QueueStatus.called);
      await h.queue.releaseCalled(lead.id);
      expect(await statusOf(lead.id), QueueStatus.waiting);
      expect(await statusOf(mate.id), QueueStatus.waiting);
      expect((await h.entry(mate.id)).calledAt, isNull);
    });
  });

  group('state machine', () {
    test('start needs a called token', () async {
      final a = await walkIn('A');
      await expectLater(
        h.queue.startConsultation(a.id),
        throwsA(isA<QueueInvalidTransitionException>()),
      );
      await h.queue.callEntry(a.id);
      final started = await h.queue.startConsultation(a.id);
      expect(started.status, QueueStatus.inConsultation);
      expect((await h.entry(a.id)).consultationStartedAt, isNotNull);
      await expectLater(
        h.queue.startConsultation(a.id),
        throwsA(isA<QueueInvalidTransitionException>()),
      );
    });

    test(
      'complete works from consultation and from called, stamps completedAt',
      () async {
        final a = await walkIn('A');
        final b = await walkIn('B');
        await h.queue.callAndStart(entryId: a.id);
        await h.queue.complete(a.id);
        await h.queue.callEntry(b.id);
        await h.queue.complete(b.id);
        for (final e in [a, b]) {
          final stored = await h.entry(e.id);
          expect(stored.status, QueueStatus.completed);
          expect(stored.completedAt, isNotNull);
        }
      },
    );

    test('complete refuses waiting, skipped and cancelled tokens', () async {
      final w = await walkIn('W');
      final s = await walkIn('S');
      await h.queue.skip(s.id);
      final c = await walkIn('C');
      await h.queue.cancel(c.id);
      for (final e in [w, s, c]) {
        await expectLater(
          h.queue.complete(e.id),
          throwsA(isA<QueueInvalidTransitionException>()),
        );
      }
      expect(await statusOf(w.id), QueueStatus.waiting);
      expect(await statusOf(s.id), QueueStatus.skipped);
      expect(await statusOf(c.id), QueueStatus.cancelled);
    });

    test(
      'completing twice is harmless and keeps the first completedAt',
      () async {
        final a = await walkIn('A');
        await h.queue.callAndStart(entryId: a.id);
        await h.queue.complete(a.id);
        final first = (await h.entry(a.id)).completedAt;
        final again = await h.queue.complete(a.id);
        expect(again.status, QueueStatus.completed);
        expect((await h.entry(a.id)).completedAt, first);
      },
    );

    test(
      'skip works from waiting and called, not from consultation or done',
      () async {
        final w = await walkIn('W');
        final c = await walkIn('C');
        final i = await walkIn('I');
        final d = await walkIn('D');
        await h.queue.skip(w.id);
        await h.queue.callEntry(c.id);
        await h.queue.skip(c.id);
        await h.queue.callAndStart(entryId: i.id);
        await h.queue.callAndStart(entryId: d.id, allowConcurrent: true);
        await h.queue.complete(d.id);
        expect(await statusOf(w.id), QueueStatus.skipped);
        expect(await statusOf(c.id), QueueStatus.skipped);
        for (final e in [i, d]) {
          await expectLater(
            h.queue.skip(e.id),
            throwsA(isA<QueueInvalidTransitionException>()),
          );
        }
        expect(await statusOf(i.id), QueueStatus.inConsultation);
        expect(await statusOf(d.id), QueueStatus.completed);
      },
    );

    test(
      'requeue brings a skipped token back in its old numeric place',
      () async {
        final a = await walkIn('A');
        final b = await walkIn('B');
        await h.queue.skip(a.id);
        expect((await h.queue.callNext()).id, b.id);
        await h.queue.releaseCalled(b.id);
        await h.queue.requeue(a.id);
        final back = await h.entry(a.id);
        expect(back.status, QueueStatus.waiting);
        expect(back.tokenNumber, a.tokenNumber);
        expect(callOrder(await h.today()).first.id, a.id);
      },
    );

    test('requeue refuses anything that is not skipped', () async {
      final w = await walkIn('W');
      final c = await walkIn('C');
      await h.queue.callAndStart(entryId: c.id);
      await h.queue.complete(c.id);
      for (final e in [w, c]) {
        await expectLater(
          h.queue.requeue(e.id),
          throwsA(isA<QueueInvalidTransitionException>()),
        );
      }
      expect(await statusOf(c.id), QueueStatus.completed);
    });

    test('cancel is final: no requeue, no second cancel error', () async {
      final a = await walkIn('A');
      await h.queue.cancel(a.id);
      expect(await statusOf(a.id), QueueStatus.cancelled);
      await h.queue.cancel(a.id);
      await expectLater(
        h.queue.requeue(a.id),
        throwsA(isA<QueueInvalidTransitionException>()),
      );
    });

    test(
      'cancel works from waiting, called, consultation and skipped',
      () async {
        final ids = <String>[];
        for (final n in ['a', 'b', 'c', 'd']) {
          ids.add((await walkIn(n)).id);
        }
        await h.queue.callEntry(ids[1]);
        await h.queue.callAndStart(entryId: ids[2], allowConcurrent: true);
        await h.queue.skip(ids[3]);
        for (final id in ids) {
          await h.queue.cancel(id);
          expect(await statusOf(id), QueueStatus.cancelled);
        }
      },
    );

    test(
      'cancelling a completed token is refused, the visit stays done',
      () async {
        final e = await booked('vdone', earlyToday());
        await h.queue.callAndStart(entryId: e.id);
        await h.queue.complete(e.id);
        await expectLater(
          h.queue.cancel(e.id),
          throwsA(isA<QueueInvalidTransitionException>()),
        );
        expect(await statusOf(e.id), QueueStatus.completed);
        expect((await h.visit('vdone')).status, VisitStatus.completed);
      },
    );

    test(
      'an unknown id is a validation error, never a raw exception',
      () async {
        for (final act in <Future<Object?> Function()>[
          () => h.queue.complete('nope'),
          () => h.queue.skip('nope'),
          () => h.queue.requeue('nope'),
          () => h.queue.cancel('nope'),
          () => h.queue.releaseCalled('nope'),
          () => h.queue.startConsultation('nope'),
          () => h.queue.callEntry('nope'),
          () => h.queue.markArrived('nope'),
          () => h.queue.leaveToken('nope'),
        ]) {
          await expectLater(act(), throwsA(isA<QueueValidationException>()));
        }
      },
    );
  });

  group('shared tokens (same groupId)', () {
    setUp(() => autoMoneyTracking = true);
    tearDown(() => autoMoneyTracking = false);

    Future<List<QueueEntry>> trio() async {
      final lead = await booked('g1', earlyToday(), groupId: 'grp');
      final m2 = await booked(
        'g2',
        earlyToday(),
        patientId: 'p2',
        groupId: 'grp',
      );
      final m3 = await booked(
        'g3',
        earlyToday(),
        patientId: 'p3',
        groupId: 'grp',
      );
      return [lead, m2, m3];
    }

    test('mates share one token number', () async {
      final t = await trio();
      expect(t.map((e) => e.tokenNumber).toSet(), hasLength(1));
      expect(await h.today(), hasLength(3));
    });

    test('complete finishes every mate not already closed', () async {
      final t = await trio();
      await h.queue.skip(t[2].id); // a mate who skipped stays skipped
      // skip moves everyone not closed, so reset the stage by hand:
      await h.queueLocal.updateEntry(t[1].id, {'status': 'waiting'});
      await h.queueLocal.updateEntry(t[0].id, {'status': 'waiting'});
      await h.queue.callAndStart(entryId: t[0].id);
      // mate 3 was skipped before: starting moves only waiting mates.
      expect(await statusOf(t[2].id), QueueStatus.skipped);
      await h.queue.complete(t[0].id);
      expect(await statusOf(t[0].id), QueueStatus.completed);
      expect(await statusOf(t[1].id), QueueStatus.completed);
      expect(
        await statusOf(t[2].id),
        QueueStatus.skipped,
        reason: 'an already skipped mate stays skipped',
      );
      for (final id in ['g1', 'g2']) {
        expect((await h.visit(id)).status, VisitStatus.completed);
        expect(await h.revenueEntryCount(id), 1);
      }
      // The skipped mate was not seen: their visit is not completed or paid.
      expect((await h.visit('g3')).status, VisitStatus.scheduled);
      expect(await h.revenueEntryCount('g3'), 0);
    });

    test('cancel takes every open mate and their visits', () async {
      final t = await trio();
      await h.queue.cancel(t[0].id);
      for (final e in t) {
        expect(await statusOf(e.id), QueueStatus.cancelled);
      }
      for (final id in ['g1', 'g2', 'g3']) {
        expect((await h.visit(id)).status, VisitStatus.cancelled);
      }
    });

    test(
      'cancel leaves the visit of a mate who already finished alone',
      () async {
        final t = await trio();
        await h.queue.callAndStart(entryId: t[1].id);
        await h.queue.complete(t[1].id); // the whole token is finished
        // The lead is put back as open (a mistake being undone), then cancelled.
        await h.queueLocal.updateEntry(t[0].id, {'status': 'waiting'});
        await h.queue.cancel(t[0].id);
        expect(await statusOf(t[1].id), QueueStatus.completed);
        expect(
          (await h.visit('g2')).status,
          VisitStatus.completed,
          reason: 'a finished, paid visit is never cancelled afterwards',
        );
        expect((await h.visit('g1')).status, VisitStatus.cancelled);
      },
    );

    test('skip takes every open mate but not a finished one', () async {
      final t = await trio();
      // mate 2 is already finished
      await h.queueLocal.updateEntry(t[1].id, {'status': 'completed'});
      await h.queue.skip(t[0].id);
      expect(await statusOf(t[0].id), QueueStatus.skipped);
      expect(await statusOf(t[2].id), QueueStatus.skipped);
      expect(await statusOf(t[1].id), QueueStatus.completed);
    });

    test('calling and starting move only mates at the same stage', () async {
      final t = await trio();
      // mate 2 is not here yet (skipped); the other two are waiting
      await h.queueLocal.updateEntry(t[1].id, {'status': 'skipped'});
      await h.queue.callEntry(t[0].id);
      expect(await statusOf(t[0].id), QueueStatus.called);
      expect(await statusOf(t[2].id), QueueStatus.called);
      expect(await statusOf(t[1].id), QueueStatus.skipped);
      await h.queue.startConsultation(t[0].id);
      expect(await statusOf(t[2].id), QueueStatus.inConsultation);
      expect(await statusOf(t[1].id), QueueStatus.skipped);
    });

    test(
      'leaving takes one off, the others carry on, a pair splits up',
      () async {
        final t = await trio();
        await h.queue.leaveToken(t[2].id);
        expect(await statusOf(t[2].id), QueueStatus.cancelled);
        expect((await h.entry(t[2].id)).groupId, isNull);
        expect((await h.visit('g3')).status, VisitStatus.cancelled);
        expect(await statusOf(t[0].id), QueueStatus.waiting);
        expect((await h.entry(t[0].id)).groupId, 'grp');
        await h.queue.leaveTokenForVisit('g2');
        expect(
          (await h.entry(t[0].id)).groupId,
          isNull,
          reason: 'a lone patient is a single token again',
        );
        expect(await statusOf(t[0].id), QueueStatus.waiting);
      },
    );

    test('adding a patient to a token shares number and stage', () async {
      final a = await walkIn('A');
      final joined = await h.queue.addToToken(a.id, patientId: 'p4');
      expect(joined.tokenNumber, a.tokenNumber);
      await h.queue.callNext();
      expect(await statusOf(joined.id), QueueStatus.called);
    });
  });

  group('completing a booked visit pays exactly once', () {
    setUp(() => autoMoneyTracking = true);
    tearDown(() => autoMoneyTracking = false);

    test('clinic visit: completed, paid, one revenue entry', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.callAndStart(entryId: e.id);
      await h.queue.complete(e.id);
      final v = await h.visit('v1');
      expect(v.status, VisitStatus.completed);
      expect(v.isPaid, isTrue);
      expect(v.amountCharged, 500);
      expect(await h.revenueEntryCount('v1'), 1);
      expect(await statusOf(e.id), QueueStatus.completed);
    });

    test('completing the token twice does not pay twice', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.callAndStart(entryId: e.id);
      await h.queue.complete(e.id);
      await h.queue.complete(e.id);
      expect(await h.revenueEntryCount('v1'), 1);
    });

    test(
      'finished from the Schedule first, then the Queue: still one',
      () async {
        final e = await booked('v1', earlyToday());
        await h.queue.callAndStart(entryId: e.id);
        await h.visits.updateStatus('v1', VisitStatus.completed);
        await h.queue.complete(e.id);
        expect(await h.revenueEntryCount('v1'), 1);
        expect((await h.visit('v1')).status, VisitStatus.completed);
        expect(await statusOf(e.id), QueueStatus.completed);
      },
    );

    test(
      'a home visit gets a pending payment, not a paid revenue entry',
      () async {
        final e = await booked('hv', earlyToday(), type: VisitType.home);
        await h.queue.callAndStart(entryId: e.id);
        await h.queue.complete(e.id);
        await h.queue.complete(e.id);
        final v = await h.visit('hv');
        expect(v.status, VisitStatus.completed);
        expect(v.isPaid, isFalse);
        expect(await h.pendingPaymentCount('hv'), 1);
        expect(await h.revenueEntryCount('hv'), 0);
      },
    );

    test(
      'a shared token completes and pays each patient\'s own visit once',
      () async {
        final a = await booked('g1', earlyToday(), groupId: 'grp');
        await booked('g2', earlyToday(), patientId: 'p2', groupId: 'grp');
        await h.queue.callAndStart(entryId: a.id);
        await h.queue.complete(a.id);
        expect(await h.revenueEntryCount('g1'), 1);
        expect(await h.revenueEntryCount('g2'), 1);
      },
    );

    test('a visit that cannot be updated never blocks the queue', () async {
      final ghost = await h.queueLocal.checkIn(
        QueueEntry(
          id: 'ghost',
          doctorId: kTestClinicId,
          patientId: 'p1',
          tokenNumber: 0,
          queueDate: queueDateKeyFor(DateTime.now()),
          status: QueueStatus.inConsultation,
          linkedVisitId: 'no-such-visit',
          checkedInAt: DateTime.now(),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      final done = await h.queue.complete(ghost.id);
      expect(done.status, QueueStatus.completed);
      expect(await h.revenueEntryCount('no-such-visit'), 0);
    });

    test(
      'cancelling the token cancels the visit and takes no payment',
      () async {
        final e = await booked('v1', earlyToday());
        await h.queue.cancel(e.id);
        expect((await h.visit('v1')).status, VisitStatus.cancelled);
        expect(await h.revenueEntryCount('v1'), 0);
      },
    );

    test('leaving the token cancels that visit', () async {
      final e = await booked('v1', earlyToday());
      await h.queue.leaveToken(e.id);
      expect(await statusOf(e.id), QueueStatus.cancelled);
      expect((await h.visit('v1')).status, VisitStatus.cancelled);
    });
  });

  group('checking a booked visit in', () {
    test('ten concurrent check-ins of one visit make one token', () async {
      final v = await h.seedVisit('vc', earlyToday());
      final results = await Future.wait([
        for (var i = 0; i < 10; i++) h.queue.checkInVisit(v),
      ]);
      expect(results.map((e) => e.id).toSet(), hasLength(1));
      expect(results.map((e) => e.tokenNumber).toSet(), hasLength(1));
      final all = await h.queueLocal.getAllQueue();
      expect(all.where((e) => e.linkedVisitId == 'vc'), hasLength(1));
      expect(all, hasLength(1));
    });

    test('two different visits get different tokens', () async {
      final a = await booked('va', earlyToday());
      final b = await booked('vb', earlyToday(), patientId: 'p2');
      expect(a.tokenNumber, isNot(b.tokenNumber));
    });

    test(
      'checking in again returns the same token, even after it finished',
      () async {
        final v = await h.seedVisit('vc', earlyToday());
        final first = await h.queue.checkInVisit(v);
        await h.queue.callAndStart(entryId: first.id);
        await h.queue.complete(first.id);
        final again = await h.queue.checkInVisit(v);
        expect(again.id, first.id);
        expect(again.tokenNumber, first.tokenNumber);
        expect(again.status, QueueStatus.completed);
        expect(await h.today(), hasLength(1));
      },
    );

    test('a visit booked together shares the token of its group', () async {
      final a = await booked('g1', earlyToday(), groupId: 'grp');
      final b = await booked(
        'g2',
        earlyToday(),
        patientId: 'p2',
        groupId: 'grp',
      );
      final c = await booked('v3', earlyToday(), patientId: 'p3');
      expect(b.tokenNumber, a.tokenNumber);
      expect(c.tokenNumber, isNot(a.tokenNumber));
    });
  });

  group('sync of a released token', () {
    test(
      'a released token keeps calledAt null all the way to the row',
      () async {
        final a = await walkIn('A');
        await h.queue.callNext();
        expect((await h.rawQueueRow(a.id))['calledAt'], isNotNull);
        await h.queue.releaseCalled(a.id);
        final row = await h.rawQueueRow(a.id);
        expect(row['calledAt'], isNull);
        expect(
          row['syncStatus'],
          'pending',
          reason: 'the release is queued to upload',
        );
      },
    );
  });
}
