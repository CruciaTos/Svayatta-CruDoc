import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';

import 'queue_harness.dart';

/// "Urgent, see now": here, next in line, and booked for now.
void main() {
  useQueueDatabase();

  late QueueHarness h;
  setUp(() async => h = await QueueHarness.create());
  tearDown(QueueHarness.tearDownSession);

  void isNow(DateTime t) =>
      expect(DateTime.now().difference(t).inMinutes.abs(), lessThan(2));

  for (final (label, start) in [
    ('later today', lateToday()),
    ('tomorrow', tomorrowAt(10)),
  ]) {
    for (final hasToken in [false, true]) {
      test('an appointment $label moves to now, token $hasToken', () async {
        final v = await h.seedVisit('v', start);
        if (hasToken) await h.queue.checkInVisit(v);
        final token = await h.queue.makeUrgent(visits: [v]);
        isNow((await h.visit('v')).scheduledStart);
        expect(token.priority, QueuePriority.urgent);
        expect(token.linkedVisitId, 'v');
        expect(
          visitStageOf(await h.visit('v'), token),
          VisitStage.waiting,
        );
        expect(await h.today(), hasLength(1));
      });
    }
  }

  test('a late one keeps its time, a missed one is waiting again', () async {
    final late = await h.seedVisit('late', earlyToday());
    await h.queue.makeUrgent(visits: [late]);
    expect((await h.visit('late')).scheduledStart, earlyToday());

    final missed = await h.seedVisit(
      'missed',
      earlyToday(),
      patientId: 'p2',
      status: VisitStatus.missed,
    );
    final token = await h.queue.makeUrgent(visits: [missed]);
    expect(
      visitStageOf(await h.visit('missed'), token),
      VisitStage.waiting,
    );
  });

  test('goes before everyone waiting, never over who is inside', () async {
    final inside = await h.queue.checkIn(patientId: 'p1');
    await h.queue.callAndStart(entryId: inside.id);
    await h.queue.checkIn(patientId: 'p2');
    final v = await h.seedVisit('v', lateToday(), patientId: 'p3');
    final token = await h.queue.makeUrgent(visits: [v]);
    expect((await h.entry(inside.id)).status, QueueStatus.inConsultation);
    expect((await h.entry(token.id)).status, QueueStatus.waiting);
    await h.queue.complete(inside.id);
    expect((await h.queue.callNext()).id, token.id);
  });

  test('a walk-in by its token; people seen together go together', () async {
    await h.queue.checkIn(walkInName: 'Asha');
    final ravi = await h.queue.checkIn(walkInName: 'Ravi');
    final token = await h.queue.makeUrgent(entryId: ravi.id);
    expect(token.priority, QueuePriority.urgent);
    expect((await h.queue.callNext()).id, ravi.id);

    final a = await h.seedVisit('a', lateToday(), patientId: 'p4', groupId: 'g');
    final b = await h.seedVisit('b', lateToday(), patientId: 'p5', groupId: 'g');
    await h.queue.makeUrgent(visits: [a, b]);
    for (final id in ['a', 'b']) {
      isNow((await h.visit(id)).scheduledStart);
      final t = (await h.queueLocal.getEntryByLinkedVisitId(id))!;
      expect(t.priority, QueuePriority.urgent);
      expect(t.status, QueueStatus.waiting);
    }
  });

  test('one Undo puts the appointment and the line back', () async {
    for (final start in [lateToday(), tomorrowAt(10)]) {
      final v = await h.seedVisit('v${start.day}', start);
      final (_, undo) = await h.queue.undoable(() async {
        final token = await h.queue.makeUrgent(visits: [v]);
        await h.queue.callAndStart(entryId: token.id, allowConcurrent: true);
      }, visitIds: [v.id]);
      await undo!.apply();
      expect((await h.visit(v.id)).scheduledStart, start);
      expect((await h.visit(v.id)).status, VisitStatus.scheduled);
      expect(await h.today(), isEmpty);
    }
  });

  test('quiet moves add up, telling and Undo settle them', () async {
    final start = tomorrowAt(10);
    final later = start.add(const Duration(minutes: 15));
    final last = start.add(const Duration(minutes: 30));
    Future<void> quiet(DateTime to) => h.visits.rescheduleVisit(
      'v',
      newStart: to,
      acknowledgeOverlap: true,
      quiet: true,
    );
    await h.seedVisit('v', start);
    await quiet(later);
    expect((await h.visit('v')).scheduledStart, later);
    expect((await h.visit('v')).patientStart, start);

    final (_, undo) = await h.queue.undoable(() => quiet(last), visitIds: ['v']);
    expect((await h.visit('v')).patientStart, start);
    await undo!.apply();
    expect((await h.visit('v')).scheduledStart, later);
    expect((await h.visit('v')).patientStart, start);

    await h.visits.markPatientTold('v');
    expect((await h.visit('v')).patientStart, later);

    // An ordinary move is one the patient hears about.
    await h.visits.rescheduleVisit('v', newStart: last);
    final v = await h.visit('v');
    expect((v.patientStart, v.givenStart, v.quietStart), (last, null, null));
  });
}
