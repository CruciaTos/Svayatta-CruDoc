import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/services/local_storage_manager.dart';
import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notifications.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/services/visits_local_service.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/domain/xray_open_work.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/dental/records/untreated_records.dart';
import 'package:doctor_management_app/features/inventory/data/services/inventory_local_service.dart';
import 'package:doctor_management_app/features/patients/data/services/patient_local_service.dart';
import 'package:doctor_management_app/features/queue/data/services/queue_local_service.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/revenue/data/collect_later.dart';
import 'package:doctor_management_app/features/revenue/data/services/invoice_local_service.dart';
import 'package:doctor_management_app/features/revenue/data/services/revenue_local_service.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_unbilled.dart';
import 'package:doctor_management_app/features/revenue/data/unconfirmed_payments.dart';
import 'package:doctor_management_app/features/therapy/domain/package_drop_off.dart';
import 'package:doctor_management_app/features/therapy/data/home_facts.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/firebase_options.dart';

const String kAdvisorPeriodicTask = 'advisor_periodic_check';
const String _phoneNotifiedKey = 'advisor.phoneNotified';
const String _phoneLastNotifiedMsKey = 'advisor.phoneLastNotifiedMs';
const String _morningScheduledIdsKey = 'advisor.morningScheduledIds';

String _metaKey(String tenantId) => 'advisor.meta.$tenantId';

/// Saves non-PHI clinic metadata needed when the background worker builds a
/// snapshot without Firestore.
Future<void> cacheAdvisorBackgroundMeta({
  required String tenantId,
  required Map<String, String> doctorNames,
  required bool isDental,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _metaKey(tenantId),
      jsonEncode({'doctorNames': doctorNames, 'isDental': isDental}),
    );
  } catch (_) {}
}

/// Schedules predictable morning advisor notifications via `zonedSchedule`.
/// Used on both Android (backup if WorkManager is delayed) and iOS (where
/// background refresh is not dependable).
class AdvisorNotificationScheduler {
  AdvisorNotificationScheduler._();

  static String? _lastSignature;

  static Future<void> sync({
    required List<Advice> advice,
    required DateTime now,
    required AdviceMay may,
    WorkingHours? hours,
    bool requestPermissions = true,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final notifiedToday = _readNotifiedToday(prefs, now);
      final planned = planMorningNotifications(
        advice: advice,
        now: now,
        notifiedToday: notifiedToday,
      );
      final sig = [
        for (final n in planned)
          '${n.id}:${n.when.millisecondsSinceEpoch}:${n.advice.id}',
      ].join('|');
      if (sig == _lastSignature) return;

      final prevIds = {
        for (final raw
            in prefs.getStringList(_morningScheduledIdsKey) ?? const [])
          ?int.tryParse(raw),
      };
      final nextIds = {for (final n in planned) n.id};

      for (final oldId in prevIds.difference(nextIds)) {
        await PushNotifications.instance.cancel(oldId);
      }
      for (final n in planned) {
        final notice = adviceNotice(n.advice, may, hours);
        await PushNotifications.instance.schedule(
          id: n.id,
          title: notice.title,
          body: notice.body,
          when: n.when,
          data: notice.data,
          actions: notice.actions,
          requestPermissions: requestPermissions,
        );
      }
      await prefs.setStringList(_morningScheduledIdsKey, [
        for (final id in nextIds) '$id',
      ]);
      _lastSignature = sig;
    } catch (e) {
      debugPrint('[AdvisorNotifications] morning sync failed: $e');
    }
  }

  static Future<void> cancelAll() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    _lastSignature = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final prevIds = [
        for (final raw
            in prefs.getStringList(_morningScheduledIdsKey) ?? const [])
          ?int.tryParse(raw),
      ];
      for (final id in prevIds) {
        await PushNotifications.instance.cancel(id);
      }
      await prefs.remove(_morningScheduledIdsKey);
    } catch (e) {
      debugPrint('[AdvisorNotifications] cancel failed: $e');
    }
  }
}

/// Top-level background entrypoint for Android WorkManager.
@pragma('vm:entry-point')
void advisorBackgroundCallback() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      await runAdvisorBackgroundCheck();
    } catch (e, st) {
      debugPrint('[AdvisorBackground] failed: $e\n$st');
    }
    return true;
  });
}

/// Registers the 15-minute periodic WorkManager check on Android.
Future<void> registerAdvisorBackgroundWork() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await Workmanager().initialize(advisorBackgroundCallback);
    await Workmanager().registerPeriodicTask(
      kAdvisorPeriodicTask,
      kAdvisorPeriodicTask,
      frequency: const Duration(minutes: 15),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } catch (e) {
    debugPrint('[AdvisorBackground] register failed: $e');
  }
}

/// Cancels background checks and scheduled advisor alerts on sign-out.
Future<void> cancelAdvisorBackgroundWork() async {
  await AdvisorNotificationScheduler.cancelAll();
  await CollectNotices.cancelAll();
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await Workmanager().cancelByUniqueName(kAdvisorPeriodicTask);
  } catch (e) {
    debugPrint('[AdvisorBackground] cancel failed: $e');
  }
}

/// Firebase, the signed-in person and their clinic, from the device alone.
/// Null in demo mode or when there is no one to act as.
Future<ClinicAccess?> _backgroundAccess() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (DemoSessionService.isDemoMode) return null;

  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } on FirebaseException catch (e) {
    if (e.code != 'duplicate-app') return null;
  } catch (_) {
    return null;
  }

  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null || uid.isEmpty) return null;

  final access = await ClinicSession.instance.loadCachedOnly(uid);
  if (access == null) return null;

  if (!await LocalDatabaseService.instance.hasPassphraseStored()) return null;
  return access;
}

/// The clinic hours as this device knows them (guessed when never saved), for
/// a notification button. Null when nobody who may change them is signed in.
Future<WorkingHours?> advisorLocalHours() async {
  final access = await _backgroundAccess();
  if (access == null || !access.can(ClinicPermission.settings)) return null;
  final prefs = await SharedPreferences.getInstance();
  final snapshot = await _buildLocalSnapshot(access, prefs, DateTime.now());
  return snapshot?.hours;
}

/// Runs one background evaluation over on-device data only (no Firestore).
Future<void> runAdvisorBackgroundCheck({DateTime? nowOverride}) async {
  final access = await _backgroundAccess();
  if (access == null) return;

  final now = nowOverride ?? DateTime.now();
  final prefs = await SharedPreferences.getInstance();

  final snapshot = await _buildLocalSnapshot(access, prefs, now);
  if (snapshot == null) return;

  var viewer = AdvisorViewer.fromAccess(access);
  if (!viewer.isOwner && viewer.doctorUid != null) {
    viewer = viewer.withOwnPatients(
      ownPatientIdsForDoctor(snapshot, viewer.doctorUid!),
    );
  }

  final dismissed = {...?prefs.getStringList('advisor.dismissed')};
  final advice = [
    for (final a in adviseForViewer(snapshot, viewer))
      if (!dismissed.contains(a.id)) a,
  ];

  final may = (
    schedule: access.can(ClinicPermission.schedule),
    settings: access.can(ClinicPermission.settings),
    editPatients: access.can(ClinicPermission.patientsEdit),
  );
  await AdvisorNotificationScheduler.sync(
    advice: advice,
    now: now,
    may: may,
    hours: snapshot.hours,
    requestPermissions: false,
  );

  final notifiedToday = _readNotifiedToday(prefs, now);
  final lastMs = prefs.getInt(_phoneLastNotifiedMsKey);
  final lastAt = lastMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastMs);
  final chosen = selectBackgroundNotification(
    advice: advice,
    hours: snapshot.hours,
    now: now,
    notifiedToday: notifiedToday,
    lastNotifiedAt: lastAt,
    doctorUid: viewer.doctorUid,
  );
  if (chosen == null) return;

  final notice = adviceNotice(chosen, may, snapshot.hours);
  await PushNotifications.instance.show(
    id: stableAdvisorNoticeId('instant:${chosen.id}'),
    title: notice.title,
    body: notice.body,
    data: notice.data,
    actions: notice.actions,
    forceSystemNotification: true,
    requestPermissions: false,
  );

  final todayKey = _dayKey(now);
  await prefs.setStringList(_phoneNotifiedKey, [
    todayKey,
    ...notifiedToday,
    chosen.id,
  ]);
  await prefs.setInt(_phoneLastNotifiedMsKey, now.millisecondsSinceEpoch);
}

Future<AdvisorSnapshot?> _buildLocalSnapshot(
  ClinicAccess access,
  SharedPreferences prefs,
  DateTime now,
) async {
  try {
    final db = await LocalDatabaseService.instance.localDatabase;
    if (!db.isOpen) return null;

    final owner = access.clinicId;
    final patients = await PatientLocalService.instance.getAllPatients();
    final visits = await VisitLocalService.instance.getAllVisits();
    final queue = await QueueLocalService.instance.getAllQueue();

    final cachedHours = await WorkingHoursRepository.instance.cachedOnce();
    final hours = cachedHours != null && cachedHours.confirmed
        ? cachedHours
        : WorkingHours.infer(
            visits,
            now,
          ).copyWith(lengths: cachedHours?.lengths, away: cachedHours?.away);

    var doctorNames = const <String, String>{};
    var isDental = false;
    final rawMeta = prefs.getString(_metaKey(owner));
    if (rawMeta != null && rawMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map) {
          isDental = decoded['isDental'] == true;
          final rawNames = decoded['doctorNames'];
          if (rawNames is Map) {
            doctorNames = {
              for (final e in rawNames.entries) '${e.key}': '${e.value}',
            };
          }
        }
      } catch (_) {}
    }

    final clinical = access.can(ClinicPermission.clinicalView);
    final revenue = access.can(ClinicPermission.revenue);
    final inventory = access.can(ClinicPermission.inventory);
    final canSettings = access.can(ClinicPermission.settings);

    var plans = const <TreatmentPlanLineItemModel>[];
    if (clinical || revenue) {
      try {
        plans = await DentalRepository.instance.getAllTreatmentPlanLineItems(
          owner,
        );
      } catch (_) {}
    }

    var followUps = const <AdvisorFact>[];
    var recalls = const <AdvisorFact>[];
    var stalled = const <AdvisorFact>[];
    var expiring = const <AdvisorFact>[];
    var accepted = const <AdvisorFact>[];
    var undone = const <UntreatedPatient>[];
    List<UntreatedPatient>? openWork;
    var home = const HomeFacts([], []);
    final off = await featuresOff();
    var procedures = const <AdvisorFact>[];
    var finished = const <AdvisorFact>[];
    var pain = const <AdvisorFact>[];
    var referrals = const <AdvisorFact>[];
    var usedUp = const <AdvisorFact>[];
    Set<String>? consents;
    Set<String>? withHistory;
    Set<String>? notedVisitIds;
    Set<String>? notedPatientDayKeys;

    if (clinical) {
      try {
        final noteRows = await db.query(
          'consultation_notes',
          columns: ['patientId', 'followUpDate', 'createdAt'],
          where: "status = 'confirmed' AND followUpDate IS NOT NULL",
          orderBy: 'createdAt DESC',
        );
        final seen = <String>{};
        followUps = [
          for (final r in noteRows)
            if (r['patientId'] case final String id
                when id.isNotEmpty && seen.add(id))
              AdvisorFact(
                patientId: id,
                label: 'Follow-up',
                date: DateTime.fromMillisecondsSinceEpoch(
                  (r['followUpDate'] as num).toInt(),
                ),
              ),
        ];
      } catch (_) {}

      try {
        final noted = await queryAdvisorNotedVisits(db);
        notedVisitIds = noted.visitIds;
        notedPatientDayKeys = noted.patientDayKeys;
      } catch (_) {}

      Future<List<DentalRecord>> recs(String kind) async {
        try {
          return await DentalRecordsRepository.instance.all(owner, kind);
        } catch (_) {
          return const [];
        }
      }

      final recallRecords = await recs(RecKind.recall);
      recalls = [
        for (final r in recallRecords)
          if (recallStatusOf(r).isOpen)
            AdvisorFact(
              patientId: r.patientId,
              label: r.str('reason'),
              date: r.recordedAt,
            ),
      ];

      if (!off.contains(FeatureSwitch.homeReports)) {
        home = homeFacts(await recs(RecKind.physioHomeReport), now);
      }
      final pkgRecords = await recs(RecKind.physioPackage);
      expiring = advisorExpiringPackages(pkgRecords, now);
      final today = DateTime(now.year, now.month, now.day);
      final upcomingIds = {
        for (final v in visits)
          if (!v.isDeleted &&
              v.status == VisitStatus.scheduled &&
              !v.scheduledStart.isBefore(today))
            v.patientId,
      };
      final activeIds = {for (final p in patients) p.id};
      final openRecallIds = {
        for (final r in recallRecords)
          if (recallStatusOf(r).isOpen) r.patientId,
      };
      stalled = [
        for (final d in packageDropOffs(
          packages: sessionPackages(pkgRecords),
          activePatientIds: activeIds,
          patientsWithUpcomingVisit: upcomingIds,
          patientsWithOpenRecall: openRecallIds,
          now: now,
        ))
          AdvisorFact(
            patientId: d.patientId,
            label: d.reasonLine,
            date: d.since,
          ),
      ];
      usedUp = advisorUsedUpPackages(pkgRecords);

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

      try {
        // Not through recs(): a read that failed must not make finished work
        // look untreated.
        final records = DentalRecordsRepository.instance;
        if (!off.contains(FeatureSwitch.untreatedFinder)) {
          final chart = await DentalRepository.instance.getUntreatedChartRows(
            owner,
          );
          final logs = await DentalRepository.instance
              .getCompletedProcedureLogs(owner);
          final active = {
            for (final p in patients)
              if (!p.isArchived) p.id,
          };
          final otherWork = untreatedOtherWork(
            endo: await records.all(owner, RecKind.endo),
            srp: await records.all(owner, RecKind.srp),
          );
          final closings = untreatedClosings(
            await records.all(owner, RecKind.untreatedClosed),
          );
          var xray = const <XrayFinding>[];
          try {
            xray = xrayOpenWork(await RadiologyRepository().studies(owner));
          } catch (_) {
            // Films that can't be read are done without.
          }
          List<UntreatedPatient> find({bool includeNew = false}) => untreated(
            chart: chart,
            plans: plans,
            logs: logs,
            visits: visits,
            activePatientIds: active,
            now: now,
            otherWork: otherWork,
            closings: closings,
            xray: xray,
            includeNew: includeNew,
          );
          undone = find();
          openWork = find(includeNew: true);
        }
      } catch (_) {}

      try {
        final done = await DentalRecordsRepository.instance.completedProcedures(
          owner,
          now.subtract(const Duration(days: 180)),
        );
        procedures = [
          for (final p in done)
            AdvisorFact(patientId: p.patientId, label: p.name, date: p.at),
        ];
      } catch (_) {}

      finished = [
        for (final r in await recs(RecKind.endo))
          if (r.str('status') == 'obturated')
            AdvisorFact(
              patientId: r.patientId,
              label: 'root canal',
              date: r.date('obturatedOn'),
            ),
      ];

      pain = [
        for (final r in await recs(RecKind.physioProgress))
          if (r.integer('pain') case final int score)
            AdvisorFact(
              patientId: r.patientId,
              label: 'Pain',
              date: r.recordedAt,
              value: score,
            ),
      ];

      referrals = advisorAwaitingReferrals(await recs(RecKind.referral));

      if (isDental) {
        consents = {for (final r in await recs(RecKind.consent)) r.patientId};
        withHistory = {
          for (final r in await recs(RecKind.omHistory)) r.patientId,
        };
      }
    }

    bool? sterilizationLoggedToday;
    if (isDental && (clinical || inventory)) {
      try {
        final logs = await DentalRepository.instance.getSterilizationLogs(
          owner,
        );
        sterilizationLoggedToday = advisorSterilizationLoggedToday(logs, now);
      } catch (_) {}
    }

    var runningOutStock = const <AdvisorFact>[];
    if (inventory) {
      try {
        final meds = await InventoryLocalService.instance.getAllMedicines();
        final txns = await InventoryLocalService.instance.getRecentTransactions(
          limit: 250,
        );
        runningOutStock = advisorRunningOutStock(meds, txns, now);
      } catch (_) {}
    }

    final dues = <String, double>{};
    var overduePending = const <AdvisorFact>[];
    var unpaidInvoices = const <AdvisorFact>[];
    var moneyEntries = const <AdvisorMoneyFact>[];
    var unbilled = const <String>[];
    if (revenue) {
      try {
        final pending = await RevenueLocalService.instance
            .getAllPendingPayments();
        for (final p in pending) {
          final id = p.patientId;
          if (id != null && !p.isPaid && p.amount > 0) {
            dues[id] = (dues[id] ?? 0) + p.amount;
          }
        }
        overduePending = advisorOverduePendingPayments(pending);
        final entries = await RevenueLocalService.instance
            .getAllRevenueEntries();
        moneyEntries = advisorMoneyEntries(entries);
        final invoices = await InvoiceLocalService().getInvoicesForDoctor(
          owner,
        );
        unpaidInvoices = advisorUnpaidInvoices(invoices);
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
          await DentalRecordsRepository.instance.all(
            owner,
            RecKind.physioPackage,
          ),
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
      } catch (_) {}
    }

    AdvisorUnsynced? unsynced;
    int? storageUsed;
    int? storageLimit;
    if (canSettings) {
      unsynced = await queryAdvisorUnsynced(db);
      try {
        final report = await LocalStorageManager.instance.report();
        if (report.limitBytes > 0 &&
            report.totalBytes * 10 > report.limitBytes * 9) {
          storageUsed = report.totalBytes;
          storageLimit = report.limitBytes;
        }
      } catch (_) {}
    }

    final dismissStreaks = _readDismissStreaks(prefs);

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
      acceptedTreatments: accepted,
      untreated: undone,
      openWork: openWork,
      homeStopped: home.stopped,
      homePain: home.pain,
      dues: dues,
      unbilledVisitIds: unbilled,
      consentPatientIds: consents,
      completedProcedures: procedures,
      finishedTreatments: finished,
      painScores: pain,
      awaitingReferrals: referrals,
      usedUpPackages: usedUp,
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
      dismissStreaks: dismissStreaks,
      unconfirmedPayments: [
        for (final p in UnconfirmedPayments.readFrom(prefs))
          unconfirmedPaymentFact(p),
      ],
    );
  } catch (e) {
    debugPrint('[AdvisorBackground] local snapshot failed: $e');
    return null;
  }
}

String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

Set<String> _readNotifiedToday(SharedPreferences prefs, DateTime now) {
  final today = _dayKey(now);
  final stored = prefs.getStringList(_phoneNotifiedKey) ?? const [];
  if (stored.isNotEmpty && stored.first == today) {
    return stored.skip(1).toSet();
  }
  return <String>{};
}

Map<AdviceKind, int> _readDismissStreaks(SharedPreferences prefs) {
  final raw = prefs.getString('advisor.kindDismissStreaks');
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
