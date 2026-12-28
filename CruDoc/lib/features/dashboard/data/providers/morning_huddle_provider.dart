import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/morning_huddle.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/payments_block.dart'
    show patientDueTotal;
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';

/// What is still pending for each of today's patients. For dentists; null
/// for anyone else and while it loads.
///
/// Dues are left out, not shown as nothing owed, for people whose role does
/// not include billing.
final morningHuddleProvider = Provider<MorningHuddle?>((ref) {
  if (!ref.watch(isDentistProvider)) return null;
  final data = ref.watch(dashboardDataProvider);
  final schedule = data.schedule;
  if (schedule == null) return null;

  final notLoaded = <String>[];

  final untreated = ref.watch(untreatedProvider);
  if (untreated == null) {
    // It says null for a failure too: look at what it reads.
    final failed =
        ref.watch(clinicTreatmentPlansProvider).hasError ||
        ref.watch(clinicRecordsProvider(RecKind.untreatedClosed)).hasError ||
        ref.watch(clinicRecordsProvider(RecKind.endo)).hasError ||
        ref.watch(clinicRecordsProvider(RecKind.srp)).hasError;
    if (!failed) return null;
    notLoaded.add('treatment');
  }

  final recalls = ref.watch(clinicRecordsProvider(RecKind.recall));
  if (recalls.hasError) {
    notLoaded.add('recalls');
  } else if (!recalls.hasValue) {
    return null;
  }

  final dues = <String, double>{};
  if (ref.watch(clinicCanProvider(ClinicPermission.billing))) {
    if (ref.watch(pendingPaymentsProvider).hasError ||
        ref.watch(invoicesStreamProvider).hasError) {
      notLoaded.add('payments');
    }
    for (final visit in huddleVisits(schedule)) {
      final id = visit.patient?.id;
      if (id == null || dues.containsKey(id)) continue;
      final summary = ref.watch(patientSummaryProvider(id)).value;
      final billing = ref.watch(patientBillingProvider(id));
      if (summary == null) continue;
      if (billing.bills == null || billing.unpaid == null) return null;
      dues[id] = patientDueTotal(summary, billing, true);
    }
  }

  return buildMorningHuddle(
    now: data.now,
    schedule: schedule,
    untreated: {for (final u in untreated ?? const []) u.patientId: u},
    dues: dues,
    recalls: [
      for (final r in recalls.value ?? const <DentalRecord>[])
        if (recallStatusOf(r).isOpen)
          HuddleRecall(
            patientId: r.patientId,
            reason: r.str('reason'),
            due: r.recordedAt,
          ),
    ],
    notLoaded: notLoaded,
  );
});
