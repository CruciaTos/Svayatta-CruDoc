import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';

import 'queue_harness.dart';

/// Any stage from any other, forward or back, with the visit and its token
/// always saying the same thing.
void main() {
  useQueueDatabase();

  late QueueHarness h;
  setUp(() async => h = await QueueHarness.create());
  tearDown(QueueHarness.tearDownSession);

  Future<VisitStage> stageOf(String visitId) async => visitStageOf(
    await h.visit(visitId),
    await h.queueLocal.getEntryByLinkedVisitId(visitId),
  );

  for (final (label, start) in [
    ('before its time', lateToday),
    ('after its time', earlyToday),
  ]) {
    for (final from in VisitStage.values) {
      for (final to in VisitStage.values) {
        test('$label: ${from.name} to ${to.name}', () async {
          final v = await h.seedVisit('v', start());
          await h.queue.checkInVisit(v);
          expect(await stageOf('v'), VisitStage.booked, reason: 'not here');
          await h.queue.moveVisitToStage(v, from);
          expect(await stageOf('v'), from);
          await h.queue.moveVisitToStage(v, to);
          expect(await stageOf('v'), to);
          expect((await h.visit('v')).status, to.visitStatus);
          expect(await h.today(), hasLength(1));
        });
      }
    }
  }

  test('a home visit keeps when the doctor left, arrived and treated', () async {
    final v = await h.seedVisit('v', lateToday());
    Future<QueueEntry> token() async =>
        (await h.queueLocal.getEntryByLinkedVisitId('v'))!;
    await h.queue.moveVisitToStage(v, VisitStage.onTheWay);
    final left = (await token()).travelStartedAt;
    expect(left, isNotNull);
    expect((await token()).arrivedAt, isNull);
    expect(visitTimes(await token()).travel, isNull);
    await h.queue.moveVisitToStage(v, VisitStage.waiting);
    expect((await token()).travelStartedAt, left);
    expect(visitTimes(await token()).travel, isNotNull);
    await h.queue.moveVisitToStage(v, VisitStage.inConsultation);
    await h.queue.moveVisitToStage(v, VisitStage.done);
    expect(visitTimes(await token()).treatment, isNotNull);
    expect(visitTimes(await token()).travel, isNotNull);
    await h.queue.moveVisitToStage(v, VisitStage.booked);
    expect((await token()).travelStartedAt, isNull);
  });

  test('only home visits today can be on the way', () {
    final now = DateTime(2026, 12, 25, 9);
    expect(visitStagesFor(now, now), isNot(contains(VisitStage.onTheWay)));
    expect(
      visitStagesFor(now, now, home: true),
      contains(VisitStage.onTheWay),
    );
    expect(visitStagesFor(null, now), isNot(contains(VisitStage.onTheWay)));
  });

  test('a visit with no token yet gets one when it needs it', () async {
    final v = await h.seedVisit('v', lateToday());
    await h.queue.moveVisitToStage(v, VisitStage.waiting);
    expect(await stageOf('v'), VisitStage.waiting);
  });

  test('a visit on another day cannot be in the line', () async {
    final v = await h.seedVisit('v', tomorrowAt(10));
    await expectLater(
      h.queue.moveVisitToStage(v, VisitStage.waiting),
      throwsA(isA<QueueValidationException>()),
    );
    await h.queue.moveVisitToStage(v, VisitStage.cancelled);
    await h.queue.moveVisitToStage(v, VisitStage.booked);
    expect((await h.visit('v')).status, VisitStatus.scheduled);
  });

  test('one patient at a time, unless sessions run together', () async {
    final a = await h.seedVisit('a', earlyToday());
    final b = await h.seedVisit('b', earlyToday(), patientId: 'p2');
    await h.queue.moveVisitToStage(a, VisitStage.inConsultation);
    await expectLater(
      h.queue.moveVisitToStage(b, VisitStage.inConsultation),
      throwsA(isA<QueueAlreadyServingException>()),
    );
    await h.queue.moveVisitToStage(
      b,
      VisitStage.inConsultation,
      allowConcurrent: true,
    );
    expect(await stageOf('b'), VisitStage.inConsultation);
  });

  test('patients seen together move together; missed is one person', () async {
    final a = await h.seedVisit('a', earlyToday(), groupId: 'g');
    final b = await h.seedVisit(
      'b',
      earlyToday(),
      patientId: 'p2',
      groupId: 'g',
    );
    await h.queue.checkInVisit(a);
    await h.queue.checkInVisit(b);
    await h.queue.moveVisitToStage(a, VisitStage.done);
    expect(await stageOf('b'), VisitStage.done);
    await h.queue.moveVisitToStage(a, VisitStage.waiting);
    expect(await stageOf('b'), VisitStage.waiting);
    await h.queue.moveVisitToStage(a, VisitStage.missed);
    expect(await stageOf('b'), VisitStage.waiting);
  });

  test('a registered walk-in who is seen gets one visit', () async {
    final e = await h.queue.checkIn(patientId: 'p1');
    await h.queue.moveToStage(e.id, VisitStage.inConsultation);
    final id = (await h.entry(e.id)).linkedVisitId!;
    await h.queue.complete(e.id);
    expect((await h.visit(id)).status, VisitStatus.completed);
    await h.queue.moveToStage(e.id, VisitStage.waiting);
    expect((await h.visit(id)).status, VisitStatus.scheduled);
    await h.queue.moveToStage(e.id, VisitStage.done);
    expect((await h.entry(e.id)).linkedVisitId, id);
    expect(await h.today(), hasLength(1));
  });

  test('a walk-in with no patient record moves without a visit', () async {
    final e = await h.queue.checkIn(walkInName: 'Asha');
    for (final s in [
      VisitStage.done,
      VisitStage.waiting,
      VisitStage.cancelled,
      VisitStage.inConsultation,
      VisitStage.missed,
    ]) {
      await h.queue.moveToStage(e.id, s);
      expect(visitStageOf(null, await h.entry(e.id)), s);
    }
    expect((await h.entry(e.id)).linkedVisitId, isNull);
  });

  test('deleting a visit takes its token out of the line', () async {
    final v = await h.seedVisit('v', earlyToday());
    await h.queue.checkInVisit(v);
    await h.visits.softDeleteVisit('v');
    expect(await h.today(), isEmpty);
  });

  test('a missed visit given a time ahead is booked again', () async {
    await h.seedVisit('v', earlyToday(), status: VisitStatus.missed);
    await h.visits.rescheduleVisit('v', newStart: tomorrowAt(10));
    expect((await h.visit('v')).status, VisitStatus.scheduled);
  });

  test('requeueing a missed visit puts it back in the line', () async {
    final v = await h.seedVisit('v', earlyToday());
    final e = await h.queue.checkInVisit(v);
    await h.queue.moveVisitToStage(v, VisitStage.missed);
    await h.queue.requeue(e.id);
    expect((await h.entry(e.id)).status, QueueStatus.waiting);
    expect(await stageOf('v'), VisitStage.waiting);
  });
}
