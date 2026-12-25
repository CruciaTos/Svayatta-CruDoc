/// Writes one collection from a patient: either one plain amount, or a set
/// of sessions each with its amount. Used by the collect screen and by a
/// bank SMS confirmed after that screen was closed.
library;

import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/repo/revenue_repo.dart';

/// Records [single]'s [singleAmount], or each session in [sessions] (visit
/// id to amount, in order). [onDone] hears of each step as it is written
/// (visit id null for the single amount; amount null for a session paid
/// elsewhere meanwhile), so a failed run can be retried for the rest.
///
/// [onRecord] hears the id of each record the money landed in, first one
/// first, so a receipt can carry a number that points back at the ledger
/// rather than one made up for the paper.
Future<void> recordCollection({
  required VisitRepository visits,
  required RevenueRepository revenue,
  required String patientId,
  required String patientName,
  required bool single,
  required double singleAmount,
  required Map<String, double> sessions,
  required PaymentMode mode,
  required String note,
  required void Function(String? visitId, double? amount) onDone,
  void Function(String recordId)? onRecord,
}) async {
  if (single) {
    final now = DateTime.now();
    final entryId = await revenue.createRevenueEntry(
      RevenueEntry(
        id: '',
        date: now,
        description: note.isEmpty ? 'Payment' : 'Payment · $note',
        amount: singleAmount,
        type: RevenueType.miscellaneous,
        payer: patientName,
        paymentMode: mode.value,
        patientId: patientId,
        createdAt: now,
        updatedAt: now,
      ),
    );
    onRecord?.call(entryId);
    onDone(null, singleAmount);
  }
  for (final MapEntry(key: visitId, value: asked) in sessions.entries) {
    var amount = asked;
    // Paid or removed elsewhere since it was asked for.
    final now = await visits.getVisit(visitId);
    if (now == null || now.isPaid) {
      onDone(visitId, null);
      continue;
    }
    final due = await revenue.getPendingPaymentForVisit(visitId);
    if (due != null && due.isPaid) {
      // The money is in the ledger already; only the visit lags behind.
      amount = due.amount;
      await visits.updateVisit(visitId, {
        'isPaid': true,
        'amountCharged': amount,
      });
    } else if (due != null) {
      // Settle the due rather than add a second entry beside it.
      if (due.amount != amount) {
        await revenue.updatePendingPayment(due.id, {'amount': amount});
      }
      await visits.markVisitationPaymentPaid(due.id, mode: mode, note: note);
    } else {
      await visits.recordPayment(
        visitId,
        amount: amount,
        mode: mode,
        note: note,
      );
    }
    onRecord?.call(visitId);
    onDone(visitId, amount);
  }
}
