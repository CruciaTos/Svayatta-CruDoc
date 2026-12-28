/// Money not yet taken for a visit that was just finished: what counts as
/// owed, when to remind, and what the notification says. Pure.
library;

import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_unbilled.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

/// The doctor is reminded again this long after finishing.
const collectRemindAfter = Duration(minutes: 20);

/// The patient gets the WhatsApp reminder this long after finishing
/// (functions/src/reminders/payment_due.ts waits the same).
const collectPatientAfter = Duration(minutes: 30);

/// A tracked visit is forgotten after this; it stays in suggestions.
const collectKeep = Duration(days: 7);

/// The notification data 'type', and its buttons.
const kCollectNoticeType = 'collect';
const kCollectPayAction = 'collectPay';
const kCollectNoChargeAction = 'collectNoCharge';
const kCollectOffAction = 'collectOff';

/// One finished visit whose money is still to be taken on this device.
class CollectDue {
  const CollectDue({
    required this.visitId,
    required this.patientName,
    required this.finishedAt,
  });

  final String visitId;
  final String patientName;
  final DateTime finishedAt;

  Map<String, Object> toJson() => {
    'v': visitId,
    'n': patientName,
    'at': finishedAt.millisecondsSinceEpoch,
  };

  static CollectDue? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['v'], name = json['n'], at = json['at'];
    if (id is! String || id.isEmpty || at is! int) return null;
    return CollectDue(
      visitId: id,
      patientName: name is String ? name : '',
      finishedAt: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whether a prepaid session package pays for the visit at [visitAt]: a
/// session was drawn from one that day, or one was live then.
bool packageCovers(Iterable<SessionPackage> packages, DateTime visitAt) {
  final day = _day(visitAt);
  return packages.any((p) {
    if (p.used.any((u) => _day(u) == day)) return true;
    if (p.left <= 0 || _day(p.date).isAfter(day)) return false;
    final until = p.validUntil;
    return until == null || !_day(until).isBefore(day);
  });
}

/// The checks the visit answers by itself: finished, unpaid, not billed on an
/// invoice or a package.
bool stillCollectable(Visit? v) =>
    v != null &&
    !v.isDeleted &&
    !v.isPaid &&
    v.status == VisitStatus.completed &&
    (v.invoiceId ?? '').isEmpty &&
    (v.packageId ?? '').isEmpty;

/// [stillCollectable], and none of the patient's own [packages] (anyone's
/// may be passed) pays for it.
bool collectableWith(Visit v, Iterable<SessionPackage> packages) =>
    stillCollectable(v) &&
    !packageCovers(
      packages.where((p) => p.record.patientId == v.patientId),
      v.scheduledStart,
    );

/// Whether money is really still to be taken for [v]. Bills and payments are
/// read the same way as the Unbilled list ([RevenueUnbilled]).
bool visitOwes(
  Visit? v, {
  required List<InvoiceModel> invoices,
  required List<RevenueEntry> entries,
  required List<SessionPackage> packages,
  required DateTime now,
}) {
  if (!stillCollectable(v)) return false;
  final visit = v!;
  if (packageCovers(packages, visit.scheduledStart)) return false;
  return RevenueUnbilled.compute(
    plans: const [],
    visits: [visit],
    invoices: invoices,
    entries: entries,
    // A visit finished before its booked day is still today's money.
    now: visit.scheduledStart.isAfter(now) ? visit.scheduledStart : now,
  ).isNotEmpty;
}

/// When to remind about [due] again, or null once that moment has passed.
DateTime? collectReminderAt(CollectDue due, DateTime now) {
  final at = due.finishedAt.add(collectRemindAfter);
  return at.isAfter(now) ? at : null;
}

/// The notification about [due]. [reminder] is the one 20 minutes on;
/// [whatsApp] says the server has a WhatsApp reminder waiting to go.
({String title, String body, List<NoticeAction> actions}) collectNotice(
  CollectDue due, {
  bool reminder = false,
  bool whatsApp = false,
}) {
  final who = due.patientName.isEmpty ? 'the patient' : due.patientName;
  final wait = (collectPatientAfter - collectRemindAfter).inMinutes;
  NoticeAction button(String id, String label) =>
      (id: id, label: label, hint: null);
  return (
    title: reminder
        ? 'Payment not received from $who'
        : 'Collect payment from $who',
    body: reminder && whatsApp
        ? 'They get a WhatsApp reminder in $wait minutes.'
        : 'Visit finished at ${DateFormat.jm().format(due.finishedAt)}.',
    actions: [
      button(kCollectPayAction, reminder ? 'Received' : 'Collect'),
      button(kCollectNoChargeAction, 'No charge'),
      if (reminder && whatsApp) button(kCollectOffAction, "Don't send"),
    ],
  );
}
