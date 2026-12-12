import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_case_models.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_unbilled.dart';
import 'package:doctor_management_app/features/scribe/data/services/consultation_note_local_service.dart';

/// The advisor's id for a doctor: the clinic owner is ''.
String advisorDoctorUid(String uid) =>
    uid == ClinicSession.instance.tenantId ? '' : uid;

/// What was saved, or null when nobody has saved hours yet.
final savedHoursProvider = StreamProvider<WorkingHours?>((ref) {
  ref.watch(clinicAccessProvider);
  return WorkingHoursRepository.instance.watch();
});

/// The hours in use: the saved ones once confirmed, else a guess from past
/// bookings (with any accepted visit lengths). Null while loading.
final workingHoursProvider = Provider<WorkingHours?>((ref) {
  final saved = ref.watch(savedHoursProvider);
  if (!saved.hasValue && !saved.hasError) return null;
  final stored = saved.value;
  if (stored != null && stored.confirmed) return stored;
  final visits =
      _optional(() => ref.watch(allVisitsProvider).value) ?? const <Visit>[];
  final guess = WorkingHours.infer(visits, DateTime.now());
  return stored == null
      ? guess
      : guess.copyWith(lengths: stored.lengths, away: stored.away);
});

/// Saves [hours] and reloads what reads them.
Future<void> saveWorkingHours(
  ProviderContainer container,
  WorkingHours hours,
) async {
  await WorkingHoursRepository.instance.save(hours);
  container.invalidate(savedHoursProvider);
}

/// Time passing changes the advice too.
final _tickProvider = NotifierProvider<_Tick, int>(_Tick.new);

class _Tick extends Notifier<int> {
  @override
  int build() {
    final timer = Timer.periodic(const Duration(minutes: 5), (_) => state++);
    ref.onDispose(timer.cancel);
    return 0;
  }
}

/// A source that is loading, failing or not there counts as empty.
T? _optional<T>(T? Function() read) {
  try {
    return read();
  } catch (e) {
    debugPrint('advisor source skipped: $e');
    return null;
  }
}

final _noteChangesProvider = StreamProvider<int>((ref) async* {
  var version = 0;
  yield version;
  await for (final _ in ConsultationNoteLocalService.changes) {
    yield ++version;
  }
});

/// Each patient's latest follow-up date from a confirmed session note.
final _followUpsProvider = FutureProvider<List<AdvisorFact>>((ref) async {
  ref.watch(authStateProvider);
  ref.watch(clinicAccessProvider);
  ref.watch(_noteChangesProvider);
  final db = await LocalDatabaseService.instance.localDatabase;
  final rows = await db.query(
    'consultation_notes',
    columns: ['patientId', 'followUpDate', 'createdAt'],
    where: "status = 'confirmed' AND followUpDate IS NOT NULL",
    orderBy: 'createdAt DESC',
  );
  final seen = <String>{};
  return [
    for (final r in rows)
      if (r['patientId'] case final String id
          when id.isNotEmpty && seen.add(id))
        AdvisorFact(
          patientId: id,
          label: 'Follow-up',
          date: DateTime.fromMillisecondsSinceEpoch(r['followUpDate'] as int),
        ),
  ];
});

final advisorSnapshotProvider = Provider<AdvisorSnapshot?>((ref) {
  ref.watch(_tickProvider);
  final hours = ref.watch(workingHoursProvider);
  final visits = _optional(() => ref.watch(allVisitsProvider).value);
  final patients = _optional(() => ref.watch(patientsStreamProvider).value);
  if (hours == null || visits == null || patients == null) return null;

  final revenue = ref.watch(clinicCanProvider(ClinicPermission.revenue));
  final clinical = ref.watch(clinicCanProvider(ClinicPermission.clinicalView));
  // Records, plans and notes live in the on-device database, which the web
  // build lacks; bills and dues would be extra reads there.
  const onDevice = !kIsWeb;
  final now = DateTime.now();

  List<DentalRecord>? records(String kind) =>
      _optional(() => ref.watch(clinicRecordsProvider(kind)).value);

  final doctors =
      _optional(() => ref.watch(clinicDoctorsProvider).value) ?? const [];
  final doctorNames = {
    for (final d in doctors) d.uid: d.name,
    for (final d in doctors)
      if (d.isOwner) '': d.name,
  };

  var followUps = const <AdvisorFact>[];
  var recalls = const <AdvisorFact>[];
  var stalled = const <AdvisorFact>[];
  var lab = const <AdvisorFact>[];
  var accepted = const <AdvisorFact>[];
  Set<String>? consents;
  Set<String>? withHistory;
  var plans = const <TreatmentPlanLineItemModel>[];
  if (onDevice && (clinical || revenue)) {
    plans =
        _optional(() => ref.watch(clinicTreatmentPlansProvider).value) ??
        const [];
  }
  if (onDevice && clinical) {
    followUps =
        _optional(() => ref.watch(_followUpsProvider).value) ?? const [];
    recalls = [
      for (final r in records(RecKind.recall) ?? const <DentalRecord>[])
        if (recallStatusOf(r).isOpen)
          AdvisorFact(
            patientId: r.patientId,
            label: r.str('reason'),
            date: r.recordedAt,
          ),
    ];
    stalled = [
      for (final d
          in _optional(() => ref.watch(packageDropOffProvider).value) ??
              const [])
        AdvisorFact(
          patientId: d.patientId,
          label: d.reasonLine,
          date: d.since,
        ),
    ];
    lab = [
      for (final c
          in _optional(() => ref.watch(allLabCasesProvider)) ??
              const <LabCase>[])
        if (c.stage != LabCaseStage.received && c.stage != LabCaseStage.fitted)
          AdvisorFact(patientId: c.patientId, label: c.type, date: c.due),
    ];
    accepted = [
      for (final p in plans)
        if (!p.isDeleted &&
            !p.pendingDelete &&
            p.status == TreatmentPlanItemStatus.accepted.code)
          AdvisorFact(
            patientId: p.patientId,
            label: p.procedureName,
            date: p.updatedAt,
          ),
    ];
    if (_optional(() => ref.watch(isDentalProvider)) == true) {
      Set<String>? ids(String kind) {
        final list = records(kind);
        return list == null ? null : {for (final r in list) r.patientId};
      }

      consents = ids(RecKind.consent);
      withHistory = ids(RecKind.omHistory);
    }
  }

  final dues = <String, double>{};
  var unbilled = const <String>[];
  if (onDevice && revenue) {
    for (final p
        in _optional(() => ref.watch(pendingPaymentsProvider).value) ??
            const []) {
      final id = p.patientId;
      if (id != null && !p.isPaid && p.amount > 0) {
        dues[id] = (dues[id] ?? 0) + p.amount;
      }
    }
    final invoices = _optional(() => ref.watch(invoicesStreamProvider).value);
    final entries = _optional(
      () => ref.watch(recentRevenueEntriesProvider).value,
    );
    // Without the bills and payments, billed work would look unbilled.
    if (invoices != null && entries != null) {
      final days = {
        for (final u in RevenueUnbilled.compute(
          plans: plans,
          visits: visits,
          invoices: invoices,
          entries: entries,
          now: now,
        ))
          u.patientId: u.visitDates.toSet(),
      };
      final paidFor = {
        for (final e in entries)
          if (!e.isDeleted && e.visitId != null) e.visitId!,
      };
      unbilled = [
        for (final v in visits)
          if (!v.isDeleted &&
              !v.isPaid &&
              v.status == VisitStatus.completed &&
              !paidFor.contains(v.id) &&
              (days[v.patientId]?.contains(
                    DateTime(
                      v.scheduledStart.year,
                      v.scheduledStart.month,
                      v.scheduledStart.day,
                    ),
                  ) ??
                  false))
            v.id,
      ];
    }
  }

  // The owner's visits carry either no doctor or the owner's uid.
  final owner = ClinicSession.instance.tenantId ?? '';
  final queue =
      _optional(() => ref.watch(allQueueProvider).value) ??
      const <QueueEntry>[];

  return AdvisorSnapshot(
    now: now,
    hours: hours,
    visits: [
      for (final v in visits)
        v.attendingDoctorUid == owner && owner.isNotEmpty
            ? v.copyWith(attendingDoctorUid: '')
            : v,
    ],
    queue: [
      for (final q in queue)
        q.attendingDoctorUid == owner && owner.isNotEmpty
            ? q.copyWith(attendingDoctorUid: '')
            : q,
    ],
    patients: {
      for (final p in patients)
        p.id: AdvisorPatient(
          name: p.fullName,
          phone: p.phone,
          hasMedicalHistory: withHistory?.contains(p.id) ?? true,
        ),
    },
    doctorNames: doctorNames,
    followUps: followUps,
    recalls: recalls,
    stalledPackages: stalled,
    pendingLabCases: lab,
    acceptedTreatments: accepted,
    dues: dues,
    unbilledVisitIds: unbilled,
    consentPatientIds: consents,
  );
});

/// Suggestions the user said no to, on this device.
final dismissedAdviceProvider =
    AsyncNotifierProvider<DismissedAdvice, Set<String>>(DismissedAdvice.new);

class DismissedAdvice extends AsyncNotifier<Set<String>> {
  static const _key = 'advisor.dismissed';
  static const _keep = 300;

  @override
  Future<Set<String>> build() async {
    final prefs = await SharedPreferences.getInstance();
    return {...?prefs.getStringList(_key)};
  }

  Future<void> dismiss(String id) async {
    final all = [...?state.value, id];
    final kept = all.length > _keep ? all.sublist(all.length - _keep) : all;
    state = AsyncData({...kept});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, kept);
  }
}

/// What to suggest right now, most urgent first.
final adviceProvider = Provider<List<Advice>>((ref) {
  final snapshot = ref.watch(advisorSnapshotProvider);
  final dismissed = ref.watch(dismissedAdviceProvider).value;
  if (snapshot == null || dismissed == null) return const [];
  try {
    return [
      for (final a in advise(snapshot))
        if (!dismissed.contains(a.id)) a,
    ];
  } catch (e, st) {
    debugPrint('advisor failed: $e\n$st');
    return const [];
  }
});
