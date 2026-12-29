import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/untreated_records.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';

/// The blocks of a patient's own report. Waits for everything it reads: with
/// a part missing, finished work could be suggested again.
final patientReportProvider = FutureProvider.autoDispose
    .family<List<ReportItem>, String>((ref, patientId) async {
      Future<List<DentalRecord>> records(String kind) => ref.watch(
        patientRecordsProvider((patientId: patientId, kind: kind)).future,
      );
      final chart = ref.watch(patientToothChartProvider(patientId).future);
      final plans = ref.watch(patientTreatmentPlanProvider(patientId).future);
      final logs = ref.watch(patientProcedureLogProvider(patientId).future);
      final endo = records(RecKind.endo);
      final srp = records(RecKind.srp);
      final closed = records(RecKind.untreatedClosed);
      final visits =
          ref.watch(patientSummaryProvider(patientId)).value?.visits ??
          const <Visit>[];
      return buildPatientReport(
        patientId: patientId,
        chart: await chart,
        plans: await plans,
        logs: await logs,
        visits: visits,
        now: DateTime.now(),
        otherWork: untreatedOtherWork(endo: await endo, srp: await srp),
        closings: untreatedClosings(await closed),
      );
    });
