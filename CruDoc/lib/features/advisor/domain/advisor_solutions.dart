/// The buttons each suggestion row offers: what it does first, then the other
/// way to deal with it. Pure.
library;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';

/// Nothing here spends money, deletes or sends by itself: WhatsApp opens a
/// draft, and "Ask Curo" is offered only for booking and summaries.
List<AdviceDo> solutionsFor(AdviceKind kind, AdviceRow row) {
  final visit = row.visitId != null;
  final second = switch (row.action) {
    AdviceDo.move => AdviceDo.openDay,
    AdviceDo.book => AdviceDo.askCuro,
    AdviceDo.collect => AdviceDo.noCharge,
    AdviceDo.message => switch (kind) {
      AdviceKind.congestion || AdviceKind.runningLate => AdviceDo.openQueue,
      AdviceKind.noShowRisk ||
      AdviceKind.repeatCanceller ||
      AdviceKind.oftenMissedSlot => visit ? AdviceDo.reschedule : null,
      AdviceKind.treatmentNotBooked ||
      AdviceKind.stalledPackage ||
      AdviceKind.packageExpiring ||
      AdviceKind.packageUsedUp ||
      AdviceKind.newNoReturn ||
      AdviceKind.notSeenIn6Months ||
      AdviceKind.quietDay => AdviceDo.book,
      _ => null,
    },
    AdviceDo.openPatient => switch (kind) {
      AdviceKind.longWait ||
      AdviceKind.consultationRunningLong => AdviceDo.openQueue,
      AdviceKind.pastClosing ||
      AdviceKind.labNotBack => visit ? AdviceDo.reschedule : null,
      AdviceKind.oldDues ||
      AdviceKind.duesOver30 ||
      AdviceKind.invoicesUnpaid =>
        row.message == null ? null : AdviceDo.message,
      AdviceKind.noPhone => AdviceDo.editPatient,
      AdviceKind.requestsWaiting => AdviceDo.book,
      AdviceKind.painNotImproving ||
      AdviceKind.referralSilent => AdviceDo.askCuro,
      _ => null,
    },
    AdviceDo.openDay =>
      kind == AdviceKind.unclosed
          ? AdviceDo.markDone
          : visit
          ? AdviceDo.reschedule
          : null,
    AdviceDo.openTab =>
      row.refId == null
          ? null
          : switch (kind) {
              AdviceKind.skippedTokenForgotten => AdviceDo.requeue,
              AdviceKind.staffTasksOverdue => AdviceDo.finishTask,
              _ => null,
            },
    _ => null,
  };
  // A walk-in who has waited too long is in the queue, not in the day's book.
  if (kind == AdviceKind.longWait && row.action == AdviceDo.openDay) {
    return const [AdviceDo.openQueue];
  }
  return [row.action, ?second];
}
