import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/domain/xray_open_work.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/untreated_records.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';

typedef _Rows = ({
  List<ToothChartEntryModel> chart,
  List<DentalProcedureLogModel> logs,
});

final _untreatedRowsProvider = FutureProvider<_Rows>((ref) async {
  ref.watch(dentalDataVersionProvider);
  final doctorId = ref.watch(dentalDoctorIdProvider);
  final repo = ref.watch(dentalRepositoryProvider);
  return (
    chart: await repo.getUntreatedChartRows(doctorId),
    logs: await repo.getCompletedProcedureLogs(doctorId),
  );
});

/// Everyone in the clinic with treatment still to do; null while loading.
final untreatedProvider = Provider<List<UntreatedPatient>?>(_find);

/// [untreatedProvider] plus what was agreed or found too recently to chase:
/// for someone who is coming in anyway.
final openWorkProvider = Provider<List<UntreatedPatient>?>(
  (ref) => _find(ref, includeNew: true),
);

List<UntreatedPatient>? _find(Ref ref, {bool includeNew = false}) {
  if (!ref.watch(featureOnProvider(FeatureSwitch.untreatedFinder))) {
    return const [];
  }
  final rows = ref.watch(_untreatedRowsProvider).value;
  final plans = ref.watch(clinicTreatmentPlansProvider).value;
  final visits = ref.watch(allVisitsProvider).value;
  final patients = ref.watch(patientsStreamProvider).value;
  final closed = ref.watch(clinicRecordsProvider(RecKind.untreatedClosed));
  final endo = ref.watch(clinicRecordsProvider(RecKind.endo));
  final srp = ref.watch(clinicRecordsProvider(RecKind.srp));
  // Films are clinical records: not read for a login that may not see them.
  final films = ref.watch(clinicCanProvider(ClinicPermission.clinicalView))
      ? ref.watch(radStudiesProvider)
      : null;
  // Without any one of these, treated work could show as untreated.
  if (rows == null ||
      plans == null ||
      visits == null ||
      patients == null ||
      !closed.hasValue ||
      !endo.hasValue ||
      !srp.hasValue ||
      // Films that can't be read are done without.
      (films != null && !films.hasValue && !films.hasError)) {
    return null;
  }
  return untreated(
    chart: rows.chart,
    plans: plans,
    logs: rows.logs,
    visits: visits,
    activePatientIds: {
      for (final p in patients)
        if (!p.isArchived) p.id,
    },
    now: DateTime.now(),
    otherWork: untreatedOtherWork(
      endo: endo.requireValue,
      srp: srp.requireValue,
    ),
    closings: untreatedClosings(closed.requireValue),
    xray: xrayOpenWork(films?.value ?? const []),
    includeNew: includeNew,
  );
}

/// What one patient still has to do; null when nothing (or not known yet).
final patientUntreatedProvider = Provider.family<UntreatedPatient?, String>(
  (ref, patientId) => ref
      .watch(untreatedProvider)
      ?.where((p) => p.patientId == patientId)
      .firstOrNull,
);

/// The doctor each patient last saw, for the message.
final lastDoctorNameProvider = Provider.family<String?, String>((
  ref,
  patientId,
) {
  Visit? last;
  for (final v in ref.watch(allVisitsProvider).value ?? const <Visit>[]) {
    if (v.patientId != patientId ||
        v.isDeleted ||
        v.status != VisitStatus.completed) {
      continue;
    }
    if (last == null || v.scheduledStart.isAfter(last.scheduledStart)) last = v;
  }
  final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
  for (final d in doctors) {
    if (d.uid == last?.attendingDoctorUid ||
        (d.isOwner && (last?.attendingDoctorUid ?? '').isEmpty)) {
      return d.name;
    }
  }
  return null;
});

/// Set to open Treatment plans on "Not done yet"; the screen clears it.
final openUntreatedProvider = StateProvider<bool>((ref) => false);

/// Closes [items] for the patient and says so, with Undo.
Future<void> closeUntreated(
  BuildContext context,
  WidgetRef ref, {
  required String patientId,
  required String name,
  required Iterable<UntreatedItem> items,
  required UntreatedOutcome outcome,
  DateTime? until,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final repo = ref.read(dentalRecordsRepoProvider);
  final record = untreatedClosedRecord(
    patientId,
    [for (final i in items) i.key],
    outcome,
    until: until,
  );
  try {
    await saveDentalRecord(ref, record);
  } catch (e) {
    debugPrint('untreated row not closed: $e');
    if (context.mounted) recToast(context, "Couldn't save it. Try again.");
    return;
  }
  AppNotices.undo(
    '$name: ${outcome.label.toLowerCase()}',
    () => repo.delete(record.id),
    messenger: messenger,
  );
}
