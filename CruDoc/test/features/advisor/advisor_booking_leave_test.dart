import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Monday.
DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 14, h, m);

WorkingHours hours({List<Away> away = const []}) => WorkingHours(
  clinic: {
    for (var d = DateTime.monday; d <= DateTime.saturday; d++)
      d: const [HoursSpan(10 * 60, 19 * 60)],
  },
  confirmed: true,
  away: away,
);

Visit visit(String id, DateTime start, {int minutes = 30}) => Visit(
  id: id,
  patientId: 'p-$id',
  scheduledStart: start,
  durationMinutes: minutes,
  address: '',
  status: VisitStatus.scheduled,
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
);

QueueEntry token(
  String id, {
  required QueueStatus status,
  QueuePriority priority = QueuePriority.normal,
  String? visitId,
}) => QueueEntry(
  id: id,
  tokenNumber: 1,
  queueDate: queueDateKeyFor(at(0)),
  status: status,
  priority: priority,
  linkedVisitId: visitId,
  checkedInAt: at(11),
  arrivedAt: at(11),
  consultationStartedAt: status == QueueStatus.inConsultation ? at(11) : null,
  createdAt: at(11),
  updatedAt: at(11),
);

void main() {
  BookingCheck? check(AdvisorSnapshot s, DateTime start) =>
      checkBooking(s, doctorUid: '', start: start, minutes: 30);

  group('checkBooking', () {
    test('says nothing about a free time', () {
      final s = AdvisorSnapshot(
        now: at(8),
        hours: hours(),
        visits: [visit('a', at(10), minutes: 60)],
      );
      expect(check(s, at(11)), isNull);
    });

    test('a crowded time offers a better one', () {
      final s = AdvisorSnapshot(
        now: at(8),
        hours: hours(),
        visits: [visit('a', at(10), minutes: 60)],
      );
      final result = check(s, at(10))!;
      expect(result.waiting, 1);
      expect(result.worstWait, 60);
      expect(result.betterStart, at(11));
    });

    test('flags a doctor who is away', () {
      final s = AdvisorSnapshot(
        now: at(8),
        hours: hours(away: [Away('', at(10), at(12))]),
      );
      final result = check(s, at(10, 30))!;
      expect(result.doctorAway, isTrue);
      expect(result.betterStart!.isBefore(at(12)), isFalse);
    });
  });

  test('planLeave moves visits out of the leave; arrived are not placed', () {
    final from = at(12);
    final to = DateTime(2026, 12, 15);
    final plan = planLeave(
      AdvisorSnapshot(
        now: at(11),
        hours: hours(),
        visits: [visit('a', at(14)), visit('b', at(15))],
        queue: [token('q', status: QueueStatus.waiting, visitId: 'b')],
      ),
      doctorUid: '',
      from: from,
      to: to,
    );

    expect(plan.moves.map((r) => r.visitId), ['a']);
    final moved = plan.moves.single.moveTo!;
    expect(moved.isBefore(from) || !moved.isBefore(to), isTrue);
    expect(plan.unplaced.map((r) => r.visitId), ['b']);
    expect(plan.unplaced.single.action, AdviceDo.message);
  });

  test('an urgent walk-in slides the booked patient not yet here', () {
    final shift = urgentShift(
      AdvisorSnapshot(
        now: at(11),
        hours: hours(),
        visits: [visit('b', at(11))],
        queue: [
          token(
            'q',
            status: QueueStatus.waiting,
            priority: QueuePriority.urgent,
          ),
        ],
      ),
      doctorUid: '',
      entryId: 'q',
    );

    expect(shift.waiting, isEmpty);
    expect(shift.moves.single.visitId, 'b');
    expect(shift.moves.single.moveTo, at(11, 15));
    expect(shift.moves.single.minutes, 15);
  });

  for (final status in [QueueStatus.waiting, QueueStatus.inConsultation]) {
    test('an urgent booked patient slides the others: ${status.name}', () {
      final shift = urgentShift(
        AdvisorSnapshot(
          now: at(11),
          hours: hours(),
          visits: [
            visit('u', at(11)),
            // Already pushed 15 minutes, without being told.
            visit('b', at(11)).copyWith(
              givenStart: at(10, 45),
              quietStart: at(11),
            ),
          ],
          queue: [
            token(
              'q',
              status: status,
              priority: QueuePriority.urgent,
              visitId: 'u',
            ),
          ],
        ),
        doctorUid: '',
        entryId: 'q',
      );
      expect(shift.moves.single.visitId, 'b');
      expect(shift.moves.single.moveTo, at(11, 30));
      // By the time they were given, not by the last move.
      expect(shift.moves.single.minutes, 45);
    });
  }
}
