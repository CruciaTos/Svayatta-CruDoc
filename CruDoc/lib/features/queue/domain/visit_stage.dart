import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

/// Where a patient is in today's flow. One word for what a visit and its
/// queue token say together; any stage can be reached from any other, forward
/// or back (`QueueRepository.moveToStage` / `moveVisitToStage`).
enum VisitStage {
  booked('Booked'),
  waiting('Waiting'),
  inConsultation('With you'),
  done('Done'),
  missed('Missed'),
  cancelled('Cancelled');

  const VisitStage(this.label);

  final String label;

  /// What the visit itself is while at this stage.
  VisitStatus get visitStatus => switch (this) {
    VisitStage.booked ||
    VisitStage.waiting ||
    VisitStage.inConsultation => VisitStatus.scheduled,
    VisitStage.done => VisitStatus.completed,
    VisitStage.missed => VisitStatus.missed,
    VisitStage.cancelled => VisitStatus.cancelled,
  };
}

/// The stage [visit] and its [token] are at. A called patient who has not
/// been started is still waiting, so "With you" can be tapped to start.
VisitStage visitStageOf(Visit? visit, QueueEntry? token) {
  if (visit?.status == VisitStatus.cancelled) return VisitStage.cancelled;
  final live = token == null || token.isDeleted ? null : token;
  final status = live == null
      ? tokenStatusForVisit(visit?.status ?? VisitStatus.scheduled)
      : effectiveTokenStatus(live, visit?.status);
  return switch (status) {
    QueueStatus.completed => VisitStage.done,
    QueueStatus.inConsultation => VisitStage.inConsultation,
    QueueStatus.called => VisitStage.waiting,
    QueueStatus.waiting =>
      live != null && hasArrived(live)
          ? VisitStage.waiting
          : VisitStage.booked,
    // Out of the line: a booking not here yet, or someone marked missed.
    QueueStatus.skipped =>
      visit == null || visit.status == VisitStatus.missed
          ? VisitStage.missed
          : VisitStage.booked,
    QueueStatus.cancelled => VisitStage.cancelled,
  };
}

/// The stages that can be chosen for a visit on [day] (null: a walk-in token
/// with no visit). Waiting and With you only exist on the day itself, and
/// need the queue; nobody has missed a visit that is still days away.
List<VisitStage> visitStagesFor(
  DateTime? day,
  DateTime now, {
  bool queueOn = true,
}) {
  if (day == null) {
    return [
      for (final s in VisitStage.values)
        if (s != VisitStage.booked) s,
    ];
  }
  final key = queueDateKeyFor(day);
  final today = queueDateKeyFor(now);
  final ahead = key.compareTo(today) > 0;
  return [
    VisitStage.booked,
    if (queueOn && key == today) ...[
      VisitStage.waiting,
      VisitStage.inConsultation,
    ],
    VisitStage.done,
    if (!ahead) VisitStage.missed,
    VisitStage.cancelled,
  ];
}
