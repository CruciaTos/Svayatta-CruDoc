import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/patients/data/services/patient_local_service.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';

import 'queue_harness.dart';

/// Undo puts back exactly what an action changed, and nothing else.
void main() {
  useQueueDatabase();

  late QueueHarness h;
  setUp(() async => h = await QueueHarness.create());
  tearDown(() {
    autoMoneyTracking = false;
    QueueHarness.tearDownSession();
  });

  /// Every row a person can see, without the sync bookkeeping.
  Future<Map<String, Object?>> picture() async {
    final db = await LocalDatabaseService.instance.localDatabase;
    return {
      for (final t in [
        'walk_in_queue',
        'visits',
        'revenue_entries',
        'pending_payments',
      ])
        for (final r in await db.query(t))
          if (r['isDeleted'] != 1)
            '$t/${r['id']}': {
              for (final c in r.entries)
                if (!const {
                  'updatedAt',
                  'syncStatus',
                  'pendingDelete',
                  'lastSyncedAt',
                }.contains(c.key))
                  c.key: c.value,
            },
    };
  }

  /// Runs [action], checks it changed something, undoes it and checks that
  /// everything is as it was.
  Future<void> thereAndBack(
    Future<void> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async {
    final before = await picture();
    final (_, undo) = await h.queue.undoable(
      action,
      entryIds: entryIds,
      visitIds: visitIds,
      deletes: deletes,
    );
    expect(await picture(), isNot(before), reason: 'the action did something');
    expect(undo, isNotNull);
    await undo!.apply();
    expect(await picture(), before);
  }

  for (final money in [false, true]) {
    for (final from in VisitStage.values) {
      for (final to in VisitStage.values) {
        if (from == to) continue;
        test('${from.name} to ${to.name} and back'
            '${money ? ', with automatic money' : ''}', () async {
          autoMoneyTracking = money;
          final v = await h.seedVisit('v', lateToday());
          await h.queue.checkInVisit(v);
          if (from != VisitStage.booked) {
            await h.queue.moveVisitToStage(v, from);
          }
          await thereAndBack(
            () => h.queue.moveVisitToStage(v, to),
            visitIds: ['v'],
          );
        });
      }
    }
  }

  test('checking in a booking that had no token takes the token away',
      () async {
    final v = await h.seedVisit('v', lateToday());
    await thereAndBack(
      () => h.queue.moveVisitToStage(v, VisitStage.waiting),
      visitIds: ['v'],
    );
    expect(await h.today(), isEmpty);
    // And it can be done again.
    await h.queue.moveVisitToStage(v, VisitStage.waiting);
    expect(await h.today(), hasLength(1));
  });

  test('a new check-in', () async {
    await thereAndBack(() => h.queue.checkIn(patientId: 'p1'));
    await thereAndBack(() => h.queue.checkIn(walkInName: 'Asha'));
  });

  test('calling a walk-in in takes back the visit it made', () async {
    final e = await h.queue.checkIn(patientId: 'p1');
    await thereAndBack(
      () => h.queue.callAndStart(entryId: e.id),
      entryIds: [e.id],
    );
    await thereAndBack(() => h.queue.callNext(), entryIds: [e.id]);
  });

  test('finish and start the next', () async {
    final a = await h.queue.checkIn(patientId: 'p1');
    final b = await h.queue.checkIn(patientId: 'p2');
    await h.queue.callAndStart(entryId: a.id);
    await thereAndBack(() async {
      await h.queue.complete(a.id);
      await h.queue.callAndStart(entryId: b.id);
    }, entryIds: [a.id, b.id]);
  });

  test('skip, requeue, cancel and send back', () async {
    final e = await h.queue.checkIn(patientId: 'p1');
    final ids = [e.id];
    await thereAndBack(() => h.queue.skip(e.id), entryIds: ids);
    await thereAndBack(() => h.queue.cancel(e.id), entryIds: ids);
    await h.queue.skip(e.id);
    await thereAndBack(() => h.queue.requeue(e.id), entryIds: ids);
    await h.queue.requeue(e.id);
    await h.queue.callNext();
    await thereAndBack(() => h.queue.releaseCalled(e.id), entryIds: ids);
  });

  test('everyone on one token comes back together', () async {
    final a = await h.seedVisit('a', earlyToday(), groupId: 'g');
    final b = await h.seedVisit(
      'b',
      earlyToday(),
      patientId: 'p2',
      groupId: 'g',
    );
    await h.queue.checkInVisit(a);
    await h.queue.checkInVisit(b);
    await thereAndBack(
      () => h.queue.moveVisitToStage(a, VisitStage.done),
      visitIds: ['a'],
    );
    await thereAndBack(() async {
      await h.queue.leaveTokenForVisit('b');
      await h.visits.leaveGroup(b, [a]);
      await h.visits.cancelVisit('b');
    }, visitIds: ['a', 'b']);
  });

  test('combine', () async {
    final a = await h.seedVisit('a', lateToday());
    final b = await h.seedVisit('b', lateToday(), patientId: 'p2');
    await h.queue.checkInVisit(a);
    await h.queue.checkInVisit(b);
    await thereAndBack(() async {
      final g = await h.visits.combineVisits([a, b]);
      await h.queue.adoptVisitGroup(['a', 'b'], g);
    }, visitIds: ['a', 'b']);
  });

  test('reschedule to another day brings the token back too', () async {
    final v = await h.seedVisit('v', lateToday());
    await h.queue.moveVisitToStage(v, VisitStage.waiting);
    await thereAndBack(
      () => h.visits.rescheduleVisit('v', newStart: tomorrowAt(10)),
      visitIds: ['v'],
    );
  });

  test('a deleted visit', () async {
    final v = await h.seedVisit('v', lateToday());
    await h.queue.checkInVisit(v);
    await thereAndBack(
      () => h.visits.softDeleteVisit('v'),
      visitIds: ['v'],
      deletes: true,
    );
    expect((await h.visit('v')).status, VisitStatus.scheduled);
  });

  test('someone else on the queue is not touched', () async {
    final a = await h.queue.checkIn(patientId: 'p1');
    final b = await h.queue.checkIn(patientId: 'p2');
    final (_, undo) = await h.queue.undoable(() async {
      await h.queue.skip(a.id);
      // As if synced in from another device meanwhile.
      await h.queue.cancel(b.id);
    }, entryIds: [a.id]);
    await undo!.apply();
    expect((await h.entry(a.id)).status, QueueStatus.waiting);
    expect((await h.entry(b.id)).status, QueueStatus.cancelled);
  });

  test('changed since: refuses and changes nothing', () async {
    final v = await h.seedVisit('v', lateToday());
    final (_, undo) = await h.queue.undoable(
      () => h.queue.moveVisitToStage(v, VisitStage.waiting),
      visitIds: ['v'],
    );
    await h.queue.moveVisitToStage(v, VisitStage.done);
    final now = await picture();
    await expectLater(undo!.apply(), throwsA(isA<UndoStaleException>()));
    expect(await picture(), now);
  });

  test('something else edited meanwhile is kept', () async {
    final v = await h.seedVisit('v', lateToday());
    final (_, undo) = await h.queue.undoable(
      () => h.queue.moveVisitToStage(v, VisitStage.cancelled),
      visitIds: ['v'],
    );
    final db = await LocalDatabaseService.instance.localDatabase;
    await db.update('visits', {'treatmentType': 'Rang back'}, where: "id = 'v'");
    await undo!.apply();
    final now = await h.visit('v');
    expect(now.status, VisitStatus.scheduled);
    expect(now.treatmentType, 'Rang back');
  });

  test('undoing a call-in says so, for the scribe it opened', () async {
    final e = await h.queue.checkIn(patientId: 'p1');
    final undone = <String>[];
    final sub = QueueRepository.consultationUndone.listen(undone.add);
    addTearDown(sub.cancel);
    final (_, undo) = await h.queue.undoable(
      () => h.queue.callAndStart(entryId: e.id),
      entryIds: [e.id],
    );
    await undo!.apply();
    await pumpEventQueue();
    expect(undone, [e.id]);
  });

  test('a failed action throws as before', () async {
    await expectLater(
      h.queue.undoable(() => h.queue.callNext()),
      throwsA(isA<Exception>()),
    );
  });

  test('a deleted patient comes back, and is not sent as deleted', () async {
    final db = await LocalDatabaseService.instance.localDatabase;
    Future<Map<String, Object?>> row() async =>
        (await db.query('patients', where: "id = 'p1'")).single;
    final was = await row();
    final undo = await RowUndo.deletion(
      'patients',
      'p1',
      () => PatientLocalService.instance.softDeletePatient('p1'),
    );
    expect(await row(), isNot(was));
    await undo!.apply();
    final now = await row();
    expect(now['pendingDelete'], 0);
    for (final c in was.keys) {
      if (const {'updatedAt', 'syncStatus'}.contains(c)) continue;
      expect(now[c], was[c], reason: c);
    }
  });
}
