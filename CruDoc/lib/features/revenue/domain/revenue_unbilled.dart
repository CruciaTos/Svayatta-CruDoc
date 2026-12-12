import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';

/// One patient's work that has not been billed yet.
class UnbilledPatient {
  const UnbilledPatient({
    required this.patientId,
    required this.planNames,
    required this.planTotal,
    required this.visitDates,
  });

  final String patientId;

  /// Accepted treatment-plan items, in plan order.
  final List<String> planNames;

  /// Rupees on those items (visits carry no amount).
  final double planTotal;

  /// Completed visits with nothing billed, newest first.
  final List<DateTime> visitDates;
}

class RevenueUnbilled {
  RevenueUnbilled._();

  /// How far back completed visits are looked at.
  static const int visitWindowDays = 90;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Derives what is still unbilled from existing records.
  ///
  /// Plan items: accepted, priced, and no live invoice for the patient dated
  /// on/after the day the item was last changed (accepting it).
  /// Visits: completed in the last [visitWindowDays] days, not marked paid,
  /// with no live invoice on/after the visit day and no revenue entry for
  /// that visit (or the same patient on the same day).
  static List<UnbilledPatient> compute({
    required List<TreatmentPlanLineItemModel> plans,
    required List<Visit> visits,
    required List<InvoiceModel> invoices,
    required List<RevenueEntry> entries,
    required DateTime now,
  }) {
    final invoiceDays = <String, List<DateTime>>{};
    for (final i in invoices) {
      final pid = i.patientId;
      if (pid == null || i.status.toLowerCase() == 'cancelled') continue;
      (invoiceDays[pid] ??= []).add(_day(i.date));
    }
    bool invoicedOnOrAfter(String patientId, DateTime from) {
      final f = _day(from);
      return (invoiceDays[patientId] ?? const []).any((d) => !d.isBefore(f));
    }

    final entryVisitIds = <String>{};
    final entryPatientDays = <String>{};
    for (final e in entries) {
      if (e.isDeleted) continue;
      final v = e.visitId;
      if (v != null && v.isNotEmpty) entryVisitIds.add(v);
      final p = e.patientId;
      if (p != null && p.isNotEmpty) {
        entryPatientDays.add('$p|${_day(e.date).millisecondsSinceEpoch}');
      }
    }

    final planNames = <String, List<String>>{};
    final planTotals = <String, double>{};
    final sorted = [...plans]..sort((a, b) => a.sequence.compareTo(b.sequence));
    for (final p in sorted) {
      if (p.isDeleted || p.pendingDelete) continue;
      if (p.status != TreatmentPlanItemStatus.accepted.code) continue;
      if (p.estimatedPrice <= 0) continue;
      if (invoicedOnOrAfter(p.patientId, p.updatedAt)) continue;
      (planNames[p.patientId] ??= []).add(p.procedureName);
      planTotals[p.patientId] = (planTotals[p.patientId] ?? 0) + p.estimatedPrice;
    }

    final since = _day(now).subtract(const Duration(days: visitWindowDays));
    final visitDates = <String, List<DateTime>>{};
    for (final v in visits) {
      if (v.isDeleted || v.isPaid) continue;
      if (v.status != VisitStatus.completed) continue;
      final day = _day(v.scheduledStart);
      if (day.isBefore(since) || day.isAfter(_day(now))) continue;
      if (entryVisitIds.contains(v.id)) continue;
      if (entryPatientDays.contains(
        '${v.patientId}|${day.millisecondsSinceEpoch}',
      )) {
        continue;
      }
      if (invoicedOnOrAfter(v.patientId, day)) continue;
      (visitDates[v.patientId] ??= []).add(day);
    }

    final ids = {...planTotals.keys, ...visitDates.keys};
    final out = [
      for (final id in ids)
        UnbilledPatient(
          patientId: id,
          planNames: planNames[id] ?? const [],
          planTotal: planTotals[id] ?? 0,
          visitDates: ([...?visitDates[id]]..sort((a, b) => b.compareTo(a))),
        ),
    ];
    out.sort((a, b) {
      final t = b.planTotal.compareTo(a.planTotal);
      if (t != 0) return t;
      final ad = a.visitDates.isEmpty ? null : a.visitDates.first;
      final bd = b.visitDates.isEmpty ? null : b.visitDates.first;
      if (ad == null || bd == null) return ad == null ? (bd == null ? 0 : 1) : -1;
      return bd.compareTo(ad);
    });
    return out;
  }
}
