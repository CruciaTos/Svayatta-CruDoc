import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_background.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/followup_clinic_requests.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dental/data/models/sterilization_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_case_models.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/models/stock_transaction_model.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/inventory/domain/inventory_builder.dart';
import 'package:doctor_management_app/features/messaging/data/providers/reminder_settings_providers.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_unbilled.dart';
import 'package:doctor_management_app/features/revenue/data/unconfirmed_payments.dart';
import 'package:doctor_management_app/features/scribe/data/services/consultation_note_local_service.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/safety_line.dart';
import 'package:doctor_management_app/features/subscription/data/scan_credits_provider.dart';
import 'package:doctor_management_app/features/therapy/data/home_facts.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/todos/data/todo_repository.dart';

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
    final timer = LifecyclePeriodicTimer(
      const Duration(minutes: 5),
      (_) => state++,
      fireOnResume: true,
    );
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

/// Completed procedure log entries of the last half year.
final _proceduresProvider = FutureProvider<List<AdvisorFact>>((ref) async {
  // A plan change usually comes with a logged sitting.
  ref.watch(clinicTreatmentPlansProvider);
  final done = await ref
      .watch(dentalRecordsRepoProvider)
      .completedProcedures(
        ref.watch(dentalDoctorIdProvider),
        DateTime.now().subtract(const Duration(days: 180)),
      );
  return [
    for (final p in done)
      AdvisorFact(patientId: p.patientId, label: p.name, date: p.at),
  ];
});

/// The tables the sync service uploads from this device.
const advisorSyncedTables = [
  'patients',
  'visits',
  'revenue_entries',
  'pending_payments',
  'medicines',
  'stock_transactions',
  'walk_in_queue',
  'dental_records',
  'radiology_docs',
];

typedef AdvisorUnsynced = ({int count, DateTime? since});

/// Counts pending local edits and uploads on [db].
Future<AdvisorUnsynced> queryAdvisorUnsynced(LocalDatabase db) async {
  var count = 0;
  int? oldest;
  Future<void> add(String table, String time, String where) async {
    try {
      final row = (await db.query(
        table,
        columns: ['COUNT(*) AS n', 'MIN(NULLIF($time, 0)) AS oldest'],
        where: where,
      )).first;
      count += (row['n'] as num?)?.toInt() ?? 0;
      final at = (row['oldest'] as num?)?.toInt();
      final known = oldest;
      if (at != null && (known == null || at < known)) oldest = at;
    } catch (e) {
      debugPrint('advisor: $table not counted: $e');
    }
  }

  for (final table in advisorSyncedTables) {
    await add(table, 'updatedAt', "syncStatus = 'pending'");
  }
  await add(
    'pending_uploads',
    'createdAt',
    "status IN ('pending', 'uploading', 'failed')",
  );
  final at = oldest;
  return (
    count: count,
    since: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
  );
}

/// What is still only on this device: records and files.
final _unsyncedProvider = FutureProvider<AdvisorUnsynced>((ref) async {
  ref.watch(authStateProvider);
  ref.watch(clinicAccessProvider);
  ref.watch(_tickProvider);
  // Demo records are never meant to leave the device.
  if (DemoSessionService.isDemoMode) return (count: 0, since: null);
  final db = await LocalDatabaseService.instance.localDatabase;
  return queryAdvisorUnsynced(db);
});

/// Confirmed consultation notes from SQLite: visit ids and patient+day keys.
Future<({Set<String> visitIds, Set<String> patientDayKeys})>
queryAdvisorNotedVisits(LocalDatabase db) async {
  final rows = await db.query(
    'consultation_notes',
    columns: ['visitId', 'patientId', 'createdAt'],
    where: "status = 'confirmed'",
  );
  final visitIds = <String>{};
  final patientDayKeys = <String>{};
  for (final r in rows) {
    if (r['visitId'] case final String id when id.isNotEmpty) {
      visitIds.add(id);
    }
    if (r['patientId'] case final String pid when pid.isNotEmpty) {
      final ms = r['createdAt'];
      if (ms is num) {
        final dt = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
        patientDayKeys.add('$pid@${queueDateKeyFor(dt)}');
      }
    }
  }
  return (visitIds: visitIds, patientDayKeys: patientDayKeys);
}

final _notedVisitsProvider =
    FutureProvider<({Set<String> visitIds, Set<String> patientDayKeys})>((
      ref,
    ) async {
      ref.watch(authStateProvider);
      ref.watch(clinicAccessProvider);
      ref.watch(_noteChangesProvider);
      final db = await LocalDatabaseService.instance.localDatabase;
      return queryAdvisorNotedVisits(db);
    });

/// Packages expiring within 14 days with sessions still left.
List<AdvisorFact> advisorExpiringPackages(
  List<DentalRecord> records,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  final found = <AdvisorFact>[];
  for (final p in sessionPackages(records)) {
    final valid = p.validUntil;
    if (valid == null || p.left <= 0 || p.expired) continue;
    final day = DateTime(valid.year, valid.month, valid.day);
    final leftDays = day.difference(today).inDays;
    if (leftDays < 0 || leftDays > 14) continue;
    found.add(
      AdvisorFact(
        patientId: p.record.patientId,
        label: p.name,
        date: day,
        value: p.left,
      ),
    );
  }
  return found..sort((a, b) => a.date!.compareTo(b.date!));
}

/// Inventory items calculated to run out within 7 days at current use.
List<AdvisorFact> advisorRunningOutStock(
  List<MedicineModel> medicines,
  List<StockTransactionModel> txns,
  DateTime now,
) {
  final byMed = <String, List<StockTransactionModel>>{};
  for (final t in txns) {
    (byMed[t.medicineId] ??= []).add(t);
  }
  final out = <AdvisorFact>[];
  for (final m in medicines) {
    if (!m.isActive) continue;
    final item = InventoryBuilder.item(m, byMed[m.id] ?? const [], now);
    final days = item.daysLeft;
    if (days == null || days > InventoryBuilder.runOutWithinDays) continue;
    out.add(
      AdvisorFact(
        patientId: m.id,
        label: m.name,
        value: days.floor() < 0 ? 0 : days.floor(),
      ),
    );
  }
  return out;
}

/// Whether at least one sterilisation cycle was logged today.
bool advisorSterilizationLoggedToday(
  List<SterilizationLogModel> logs,
  DateTime now,
) => logs.any(
  (l) =>
      !l.isDeleted &&
      l.cycleDate.year == now.year &&
      l.cycleDate.month == now.month &&
      l.cycleDate.day == now.day,
);

/// Maps unpaid pending payments to [AdvisorFact] (`value` = rounded rupees).
List<AdvisorFact> advisorOverduePendingPayments(List<PendingPayment> pending) =>
    [
      for (final p in pending)
        if (!p.isPaid && p.amount > 0 && p.patientId != null)
          AdvisorFact(
            patientId: p.patientId!,
            label: p.description,
            date: p.date,
            value: p.amount.round(),
          ),
    ];

/// Maps unpaid, non-cancelled invoices to [AdvisorFact] (`value` = balance).
List<AdvisorFact> advisorUnpaidInvoices(List<InvoiceModel> invoices) => [
  for (final inv in invoices)
    if (!inv.isPaid && !inv.isCancelled)
      if (PatientBill.of(inv).balance.round() case final int bal when bal > 0)
        AdvisorFact(
          patientId: inv.patientId ?? '',
          label: inv.patientName.trim().isNotEmpty
              ? inv.patientName.trim()
              : (inv.invoiceNumber.trim().isNotEmpty
                    ? inv.invoiceNumber.trim()
                    : inv.service),
          date: inv.date,
          value: bal,
        ),
];

/// Maps active income/expense entries to [AdvisorMoneyFact] for trend checks.
List<AdvisorMoneyFact> advisorMoneyEntries(List<RevenueEntry> entries) => [
  for (final e in entries)
    if (!e.isDeleted && e.amount > 0)
      AdvisorMoneyFact(
        date: e.date,
        amount: e.amount,
        isExpense: e.kind == TransactionKind.expense,
        category: e.category ?? '',
      ),
];

/// Packages fully used by patients with no other package still running.
List<AdvisorFact> advisorUsedUpPackages(List<DentalRecord> records) {
  final packages = sessionPackages(records);
  final running = {
    for (final p in packages)
      if (p.left > 0 && !p.expired) p.record.patientId,
  };
  return [
    for (final p in packages)
      if (p.total > 0 && p.completed && p.used.isNotEmpty)
        if (!running.contains(p.record.patientId))
          AdvisorFact(
            patientId: p.record.patientId,
            label: p.name,
            date: p.used.last,
          ),
  ]..sort((a, b) => a.date!.compareTo(b.date!));
}

/// Referrals sent out that have had no report or reply.
List<AdvisorFact> advisorAwaitingReferrals(List<DentalRecord> records) {
  const open = {
    ReferralStatus.sent,
    ReferralStatus.acknowledged,
    ReferralStatus.seen,
  };
  return [
    for (final r in records.map(DentalReferral.fromRecord))
      if (r.direction == ReferralDirection.out &&
          open.contains(r.status) &&
          r.reply.trim().isEmpty)
        AdvisorFact(
          patientId: r.patientId,
          label: r.contactName,
          date:
              r.history
                  .where((h) => h.status == ReferralStatus.sent.name)
                  .firstOrNull
                  ?.at ??
              r.recordedAt,
        ),
  ];
}

final advisorSnapshotProvider = Provider<AdvisorSnapshot?>((ref) {
  ref.watch(_tickProvider);
  final hours = ref.watch(workingHoursProvider);
  final visits = _optional(() => ref.watch(allVisitsProvider).value);
  final patients = _optional(() => ref.watch(patientsStreamProvider).value);
  if (hours == null || visits == null || patients == null) return null;

  final revenue = ref.watch(clinicCanProvider(ClinicPermission.revenue));
  final clinical = ref.watch(clinicCanProvider(ClinicPermission.clinicalView));
  final inventory = ref.watch(clinicCanProvider(ClinicPermission.inventory));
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
  var expiring = const <AdvisorFact>[];
  var lab = const <AdvisorFact>[];
  var accepted = const <AdvisorFact>[];
  var untreated = const <UntreatedPatient>[];
  var home = const HomeFacts([], []);
  Set<String>? consents;
  var procedureChecks = const <String, String>{};
  Set<String>? withHistory;
  var plans = const <TreatmentPlanLineItemModel>[];
  var procedures = const <AdvisorFact>[];
  var finished = const <AdvisorFact>[];
  var pain = const <AdvisorFact>[];
  var referrals = const <AdvisorFact>[];
  var usedUp = const <AdvisorFact>[];
  Set<String>? notedVisitIds;
  Set<String>? notedPatientDayKeys;
  final isDental = _optional(() => ref.watch(isDentalProvider)) == true;
  if (onDevice && (clinical || revenue)) {
    plans =
        _optional(() => ref.watch(clinicTreatmentPlansProvider).value) ??
        const [];
  }
  if (onDevice && clinical) {
    followUps =
        _optional(() => ref.watch(_followUpsProvider).value) ?? const [];
    final noted = _optional(() => ref.watch(_notedVisitsProvider).value);
    if (noted != null) {
      notedVisitIds = noted.visitIds;
      notedPatientDayKeys = noted.patientDayKeys;
    }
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
        AdvisorFact(patientId: d.patientId, label: d.reasonLine, date: d.since),
    ];
    final pkgRecords = records(RecKind.physioPackage) ?? const <DentalRecord>[];
    expiring = advisorExpiringPackages(pkgRecords, now);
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
    untreated = _optional(() => ref.watch(untreatedProvider)) ?? const [];
    if (ref.watch(featureOnProvider(FeatureSwitch.homeReports))) {
      home = homeFacts(records(RecKind.physioHomeReport) ?? const [], now);
    }
    procedures =
        _optional(() => ref.watch(_proceduresProvider).value) ?? const [];
    finished = [
      for (final r in records(RecKind.endo) ?? const <DentalRecord>[])
        if (r.str('status') == 'obturated')
          AdvisorFact(
            patientId: r.patientId,
            label: 'root canal',
            date: r.date('obturatedOn'),
          ),
    ];
    pain = [
      for (final r in records(RecKind.physioProgress) ?? const <DentalRecord>[])
        if (r.integer('pain') case final int score)
          AdvisorFact(
            patientId: r.patientId,
            label: 'Pain',
            date: r.recordedAt,
            value: score,
          ),
    ];
    referrals = advisorAwaitingReferrals(records(RecKind.referral) ?? const []);
    usedUp = advisorUsedUpPackages(pkgRecords);
    if (isDental) {
      Set<String>? ids(String kind) {
        final list = records(kind);
        return list == null ? null : {for (final r in list) r.patientId};
      }

      consents = ids(RecKind.consent);
      withHistory = ids(RecKind.omHistory);
      procedureChecks = procedureChecksFor(
        [
          for (final v in visits)
            (id: v.id, patientId: v.patientId, treatment: v.treatmentType),
        ],
        records(RecKind.omHistory) ?? const [],
        signed: ref.watch(dentalRulesSignedProvider),
      );
    }
  }

  bool? sterilizationLoggedToday;
  if (onDevice && isDental && (clinical || inventory)) {
    final logs = _optional(() => ref.watch(clinicSterilizationProvider).value);
    if (logs != null) {
      sterilizationLoggedToday = advisorSterilizationLoggedToday(logs, now);
    }
  }

  var runningOutStock = const <AdvisorFact>[];
  if (onDevice && inventory) {
    final meds = _optional(() => ref.watch(medicinesStreamProvider).value);
    final txns = _optional(
      () => ref.watch(recentStockTransactionsProvider).value,
    );
    if (meds != null && txns != null) {
      runningOutStock = advisorRunningOutStock(meds, txns, now);
    }
  }

  final dues = <String, double>{};
  var overduePending = const <AdvisorFact>[];
  var unpaidInvoices = const <AdvisorFact>[];
  var moneyEntries = const <AdvisorMoneyFact>[];
  var unbilled = const <String>[];
  if (onDevice && revenue) {
    final pendingList =
        _optional(() => ref.watch(pendingPaymentsProvider).value) ?? const [];
    for (final p in pendingList) {
      final id = p.patientId;
      if (id != null && !p.isPaid && p.amount > 0) {
        dues[id] = (dues[id] ?? 0) + p.amount;
      }
    }
    overduePending = advisorOverduePendingPayments(pendingList);
    final invoices = _optional(() => ref.watch(invoicesStreamProvider).value);
    if (invoices != null) {
      unpaidInvoices = advisorUnpaidInvoices(invoices);
    }
    final entries = _optional(
      () => ref.watch(recentRevenueEntriesProvider).value,
    );
    if (entries != null) {
      moneyEntries = advisorMoneyEntries(entries);
    }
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
      final packages = sessionPackages(
        records(RecKind.physioPackage) ?? const <DentalRecord>[],
      );
      unbilled = [
        for (final v in visits)
          if (collectableWith(v, packages) &&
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

  // Only the owner can switch reminders back on.
  final access = ref.watch(clinicAccessProvider).value;
  final canSettings = ref.watch(clinicCanProvider(ClinicPermission.settings));
  final remindersOff =
      canSettings &&
      (access == null || access.isOwner) &&
      _optional(
            () =>
                ref.watch(whatsAppRemindersAvailableProvider) &&
                !ref.watch(whatsAppRemindersEnabledProvider),
          ) ==
          true;
  AdvisorUnsynced? unsynced;
  int? storageUsed;
  int? storageLimit;
  var overdueTasks = const <AdvisorFact>[];
  int? subscriptionDaysRemaining;
  int? scanCreditsBalance;
  var documentsMissingRegNo = false;
  var documentsMissingLetterhead = false;
  if (onDevice && canSettings) {
    unsynced = _optional(() => ref.watch(_unsyncedProvider).value);
    // Null unless past 90% of the limit.
    final storage = _optional(() => ref.watch(storageNearlyFullProvider).value);
    storageUsed = storage?.totalBytes;
    storageLimit = storage?.limitBytes;
  }
  if (canSettings) {
    final todos =
        _optional(() => ref.watch(myTodosProvider).value) ?? const <Todo>[];
    overdueTasks = [
      for (final t in todos)
        if (!t.done && t.assignedTo.isNotEmpty && t.overdue(now))
          AdvisorFact(patientId: t.id, label: t.title, date: t.dueAt),
    ];
    final sub = _optional(() => ref.watch(subscriptionInfoProvider).value);
    if (sub != null &&
        !sub.isExpired &&
        !sub.isCancelled &&
        sub.expiresDate != null &&
        sub.daysRemaining != null &&
        sub.daysRemaining! >= 0 &&
        sub.daysRemaining! <= 7) {
      subscriptionDaysRemaining = sub.daysRemaining;
    }
    scanCreditsBalance = _optional(
      () => ref.watch(scanCreditsMaybeProvider).value,
    );
    final docSettings = _optional(
      () => ref.watch(clinicDocSettingsProvider).value,
    );
    final docProfile = _optional(() => ref.watch(myDocProfileProvider).value);
    if (docSettings != null) {
      documentsMissingLetterhead = docSettings.name.trim().isEmpty;
      final clinicReg = docSettings.regNo.trim();
      final docReg = docProfile?.regNo.trim() ?? '';
      documentsMissingRegNo = clinicReg.isEmpty && docReg.isEmpty;
    }
  }
  // The same listener Notifications uses.
  final requests = [
    for (final r
        in _optional(() => ref.watch(followUpsNeedingClinicProvider).value) ??
            const <FollowUpNeedsClinic>[])
      if (r.reason != 'patient_declined')
        AdvisorFact(patientId: r.patientId, label: r.line, date: r.at),
  ];

  // The owner's visits carry either no doctor or the owner's uid.
  final owner = ClinicSession.instance.tenantId ?? '';
  if (onDevice && owner.isNotEmpty) {
    unawaited(
      cacheAdvisorBackgroundMeta(
        tenantId: owner,
        doctorNames: doctorNames,
        isDental: _optional(() => ref.watch(isDentalProvider)) == true,
      ),
    );
  }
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
          archived: p.isArchived,
          phone: p.phone,
          hasMedicalHistory: withHistory?.contains(p.id) ?? true,
          age: advisorAge(p.knownDateOfBirth, now),
          assignedDoctorUids: p.assignedDoctorUids,
        ),
    },
    doctorNames: doctorNames,
    followUps: followUps,
    recalls: recalls,
    stalledPackages: stalled,
    pendingLabCases: lab,
    acceptedTreatments: accepted,
    untreated: untreated,
    homeStopped: home.stopped,
    procedureChecks: procedureChecks,
    homePain: home.pain,
    dues: dues,
    unbilledVisitIds: unbilled,
    consentPatientIds: consents,
    completedProcedures: procedures,
    finishedTreatments: finished,
    painScores: pain,
    awaitingReferrals: referrals,
    usedUpPackages: usedUp,
    followUpRequests: requests,
    remindersOff: remindersOff,
    unsyncedCount: unsynced?.count ?? 0,
    unsyncedSince: unsynced?.since,
    storageUsed: storageUsed,
    storageLimit: storageLimit,
    expiringPackages: expiring,
    notedVisitIds: notedVisitIds,
    notedPatientDayKeys: notedPatientDayKeys,
    overduePendingPayments: overduePending,
    unpaidInvoices: unpaidInvoices,
    moneyEntries: moneyEntries,
    sterilizationLoggedToday: sterilizationLoggedToday,
    runningOutStock: runningOutStock,
    overdueTasks: overdueTasks,
    subscriptionDaysRemaining: subscriptionDaysRemaining,
    scanCreditsBalance: scanCreditsBalance,
    documentsMissingRegNo: documentsMissingRegNo,
    documentsMissingLetterhead: documentsMissingLetterhead,
    dismissStreaks:
        ref.watch(adviceConfidenceFeedbackProvider).value ?? const {},
    unconfirmedPayments: [
      for (final p
          in _optional(() => ref.watch(unconfirmedPaymentsProvider).value) ??
              const <UnconfirmedPayment>[])
        unconfirmedPaymentFact(p),
    ],
  );
});

/// An [UnconfirmedPayment] as the advisor reads it.
AdvisorFact unconfirmedPaymentFact(UnconfirmedPayment p) => AdvisorFact(
  patientId: p.patientId,
  label: p.patientName,
  date: p.since,
  value: p.paise,
);

/// Whole years; null when the date of birth is not a real one.
int? advisorAge(DateTime? born, DateTime now) {
  if (born == null || born.isAfter(now) || born.year < 1900) return null;
  final had =
      now.month > born.month ||
      (now.month == born.month && now.day >= born.day);
  return now.year - born.year - (had ? 0 : 1);
}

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
    final prefs = await SharedPreferences.getInstance();
    // A notification's Dismiss may have added some since this was read.
    await prefs.reload();
    final all = <String>{...?prefs.getStringList(_key), id}.toList();
    final kept = all.length > _keep ? all.sublist(all.length - _keep) : all;
    state = AsyncData({...kept});
    await prefs.setStringList(_key, kept);
  }
}

/// Consecutive dismissals per [AdviceKind] stored on this device.
final adviceConfidenceFeedbackProvider =
    AsyncNotifierProvider<AdviceConfidenceFeedback, Map<AdviceKind, int>>(
      AdviceConfidenceFeedback.new,
    );

class AdviceConfidenceFeedback extends AsyncNotifier<Map<AdviceKind, int>> {
  static const _key = 'advisor.kindDismissStreaks';

  @override
  Future<Map<AdviceKind, int>> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final byName = {for (final k in AdviceKind.values) k.name: k};
      return {
        for (final e in decoded.entries)
          if (byName[e.key] case final kind? when e.value is num)
            kind: (e.value as num).toInt(),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> recordDismiss(AdviceKind kind) async {
    final current = {...?state.value};
    current[kind] = (current[kind] ?? 0) + 1;
    await _save(current);
  }

  Future<void> recordActed(AdviceKind kind) async {
    final current = {...?state.value};
    if (current.remove(kind) == null) return;
    await _save(current);
  }

  Future<void> _save(Map<AdviceKind, int> next) async {
    state = AsyncData(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({for (final e in next.entries) e.key.name: e.value}),
    );
  }
}

/// Who is viewing the advisor right now (role + doctor scoping).
final advisorViewerProvider = Provider<AdvisorViewer>((ref) {
  final access = ref.watch(clinicAccessProvider).value;
  final snapshot = ref.watch(advisorSnapshotProvider);
  final viewer = AdvisorViewer.fromAccess(
    access,
    isDemo: DemoSessionService.isDemoMode,
  );
  if (viewer.isOwner || viewer.doctorUid == null || snapshot == null) {
    return viewer;
  }
  return viewer.withOwnPatients(
    ownPatientIdsForDoctor(snapshot, viewer.doctorUid!),
  );
});

/// What to suggest right now, most urgent first (includes Early guess).
final adviceProvider = Provider<List<Advice>>((ref) {
  final snapshot = ref.watch(advisorSnapshotProvider);
  final viewer = ref.watch(advisorViewerProvider);
  final dismissed = ref.watch(dismissedAdviceProvider).value;
  if (snapshot == null || dismissed == null) return const [];
  try {
    return [
      for (final a in adviseForViewer(snapshot, viewer))
        if (!dismissed.contains(a.id)) a,
    ];
  } catch (e, st) {
    debugPrint('advisor failed: $e\n$st');
    return const [];
  }
});

/// Suggestions strong enough for the Suggestions box and notification list
/// (Likely or Sure).
final likelyAdviceProvider = Provider<List<Advice>>((ref) {
  final all = ref.watch(adviceProvider);
  return [
    for (final a in all)
      if (a.confidenceLevel != ConfidenceLevel.earlyGuess) a,
  ];
});
