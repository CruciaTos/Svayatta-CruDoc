/// What the advisor reads and what it says. Pure: no providers, no I/O.
library;

import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';

/// The few patient facts the rules need.
class AdvisorPatient {
  const AdvisorPatient({
    required this.name,
    this.phone = '',
    this.hasMedicalHistory = true,
    this.age,
    this.archived = false,
    this.assignedDoctorUids = const [],
  });
  final int? age;
  final String name;
  final String phone;
  final bool hasMedicalHistory;
  final bool archived;
  final List<String> assignedDoctorUids;
}

/// Something dated that belongs to a patient: a follow-up date, a recall,
/// a stalled package, a lab case, an accepted treatment.
class AdvisorFact {
  const AdvisorFact({
    required this.patientId,
    required this.label,
    this.date,
    this.value,
  });
  final String patientId;
  final String label;

  /// Follow-up or recall day, lab due day, or the day a plan was accepted.
  final DateTime? date;

  /// A score, where the fact is one.
  final int? value;
}

/// A revenue or expense entry summarized for trend checks.
class AdvisorMoneyFact {
  const AdvisorMoneyFact({
    required this.date,
    required this.amount,
    required this.isExpense,
    this.category = '',
  });
  final DateTime date;
  final double amount;
  final bool isExpense;
  final String category;
}

class AdvisorSnapshot {
  const AdvisorSnapshot({
    required this.now,
    required this.hours,
    this.visits = const [],
    this.queue = const [],
    this.patients = const {},
    this.doctorNames = const {},
    this.followUps = const [],
    this.recalls = const [],
    this.stalledPackages = const [],
    this.pendingLabCases = const [],
    this.acceptedTreatments = const [],
    this.untreated = const [],
    this.openWork,
    this.homeStopped = const [],
    this.homePain = const [],
    this.dues = const {},
    this.unbilledVisitIds = const [],
    this.consentPatientIds,
    this.completedProcedures = const [],
    this.finishedTreatments = const [],
    this.painScores = const [],
    this.awaitingReferrals = const [],
    this.usedUpPackages = const [],
    this.followUpRequests = const [],
    this.remindersOff = false,
    this.unsyncedCount = 0,
    this.unsyncedSince,
    this.storageUsed,
    this.storageLimit,
    this.expiringPackages = const [],
    this.notedVisitIds,
    this.notedPatientDayKeys,
    this.overduePendingPayments = const [],
    this.unpaidInvoices = const [],
    this.moneyEntries = const [],
    this.sterilizationLoggedToday,
    this.runningOutStock = const [],
    this.overdueTasks = const [],
    this.subscriptionDaysRemaining,
    this.scanCreditsBalance,
    this.documentsMissingRegNo = false,
    this.documentsMissingLetterhead = false,
    this.dismissStreaks = const {},
    this.unconfirmedPayments = const [],
    this.dentist = false,
  });

  /// The signed-in person is a dentist.
  final bool dentist;

  /// UPI/bank payments asked for on this phone with no bank SMS and no
  /// "Received" (`label` = patient name, `date` = asked at, `value` = paise).
  final List<AdvisorFact> unconfirmedPayments;

  final DateTime now;
  final WorkingHours hours;
  final List<Visit> visits;
  final List<QueueEntry> queue;
  final Map<String, AdvisorPatient> patients;

  /// Doctor uid to name. The clinic owner may also appear as ''.
  final Map<String, String> doctorNames;

  final List<AdvisorFact> followUps;
  final List<AdvisorFact> recalls;
  final List<AdvisorFact> stalledPackages;

  /// Lab work not yet received back.
  final List<AdvisorFact> pendingLabCases;

  /// Treatment the patient agreed to and that is not yet invoiced. Some of it
  /// may be done: see [untreated].
  final List<AdvisorFact> acceptedTreatments;

  /// Dental work agreed, suggested or found and never done, the most serious
  /// first.
  final List<UntreatedPatient> untreated;

  /// [untreated] plus work agreed or found too recently to chase yet: what
  /// is open for someone coming in today. Null means [untreated].
  final List<UntreatedPatient>? openWork;

  /// Patients who did their home exercises and stopped, labelled with how it
  /// went (`value` = days since).
  final List<AdvisorFact> homeStopped;

  /// Patients whose reported pain is climbing or high (`value` = the last).
  final List<AdvisorFact> homePain;

  /// Unpaid balance per patient.
  final Map<String, double> dues;

  /// Completed visits with no charge recorded.
  final List<String> unbilledVisitIds;

  /// Patients with a consent on file; null when the clinic keeps none.
  final Set<String>? consentPatientIds;

  /// Procedure log entries marked completed: one sitting each.
  final List<AdvisorFact> completedProcedures;

  /// Treatments the records say are finished (obturated root canals).
  final List<AdvisorFact> finishedTreatments;

  /// Recorded pain scores, 0 to 10, in [AdvisorFact.value].
  final List<AdvisorFact> painScores;

  /// Referrals sent out with no report yet; labelled with who they went to.
  final List<AdvisorFact> awaitingReferrals;

  /// Session packages with every session used and no other one running,
  /// dated by the last session.
  final List<AdvisorFact> usedUpPackages;

  /// Follow-up bookings handed back to the clinic and not yet handled.
  final List<AdvisorFact> followUpRequests;

  /// Messaging is in the plan but appointment reminders are switched off.
  final bool remindersOff;

  /// Records and files on this device not yet in the cloud, and the oldest.
  final int unsyncedCount;
  final DateTime? unsyncedSince;

  /// Bytes used and allowed on this device; null when not known.
  final int? storageUsed;
  final int? storageLimit;

  /// Consecutive dismissals per [AdviceKind] on this device.
  final Map<AdviceKind, int> dismissStreaks;

  /// Session packages expiring soon with sessions still left.
  final List<AdvisorFact> expiringPackages;

  /// Visit ids (or `patientId@yyyy-MM-dd` keys) that have a confirmed note;
  /// null when note presence cannot be checked on this device.
  final Set<String>? notedVisitIds;
  final Set<String>? notedPatientDayKeys;

  /// Unpaid pending payments older than 30 days (`value` = rupees).
  final List<AdvisorFact> overduePendingPayments;

  /// Unpaid invoices 30+ days old (`value` = balance rupees).
  final List<AdvisorFact> unpaidInvoices;

  /// Income and expense entries from the last 9 weeks.
  final List<AdvisorMoneyFact> moneyEntries;

  /// Whether a sterilisation cycle was logged today; null when not tracked.
  final bool? sterilizationLoggedToday;

  /// Inventory items expected to run out within 7 days (`value` = days left).
  final List<AdvisorFact> runningOutStock;

  /// Overdue assigned staff to-dos (`patientId` = task id, `label` = title).
  final List<AdvisorFact> overdueTasks;

  /// Days until the clinic plan expires; null when unknown or not expiring.
  final int? subscriptionDaysRemaining;

  /// Remaining scan credits when an active balance record exists; null when unset.
  final int? scanCreditsBalance;

  /// Missing clinic/doctor registration number or clinic letterhead details.
  final bool documentsMissingRegNo;
  final bool documentsMissingLetterhead;

  /// Copy limited to one doctor's schedule and [ownPatientIds].
  AdvisorSnapshot forDoctor(String doctorUid, Set<String> ownPatientIds) {
    final doctorVisits = [
      for (final v in visits)
        if (v.attendingDoctorUid == doctorUid) v,
    ];
    final doctorVisitIds = {for (final v in doctorVisits) v.id};
    final doctorQueue = [
      for (final q in queue)
        if (q.attendingDoctorUid == doctorUid ||
            (q.attendingDoctorUid.isEmpty &&
                q.linkedVisitId != null &&
                doctorVisitIds.contains(q.linkedVisitId)))
          q,
    ];
    List<AdvisorFact> ownFacts(List<AdvisorFact> items) => [
      for (final f in items)
        if (ownPatientIds.contains(f.patientId)) f,
    ];
    return AdvisorSnapshot(
      dentist: dentist,
      now: now,
      hours: hours,
      visits: doctorVisits,
      queue: doctorQueue,
      patients: {for (final id in ownPatientIds) id: ?patients[id]},
      doctorNames: {doctorUid: ?doctorNames[doctorUid]},
      followUps: ownFacts(followUps),
      recalls: ownFacts(recalls),
      stalledPackages: ownFacts(stalledPackages),
      pendingLabCases: ownFacts(pendingLabCases),
      acceptedTreatments: ownFacts(acceptedTreatments),
      untreated: [
        for (final u in untreated)
          if (ownPatientIds.contains(u.patientId)) u,
      ],
      openWork: openWork == null
          ? null
          : [
              for (final u in openWork!)
                if (ownPatientIds.contains(u.patientId)) u,
            ],
      homeStopped: ownFacts(homeStopped),
      homePain: ownFacts(homePain),
      dues: {
        for (final e in dues.entries)
          if (ownPatientIds.contains(e.key)) e.key: e.value,
      },
      unbilledVisitIds: [
        for (final id in unbilledVisitIds)
          if (doctorVisitIds.contains(id)) id,
      ],
      consentPatientIds: consentPatientIds?.intersection(ownPatientIds),
      completedProcedures: ownFacts(completedProcedures),
      finishedTreatments: ownFacts(finishedTreatments),
      painScores: ownFacts(painScores),
      awaitingReferrals: ownFacts(awaitingReferrals),
      usedUpPackages: ownFacts(usedUpPackages),
      followUpRequests: ownFacts(followUpRequests),
      expiringPackages: ownFacts(expiringPackages),
      notedVisitIds: notedVisitIds,
      notedPatientDayKeys: notedPatientDayKeys,
      dismissStreaks: dismissStreaks,
      unconfirmedPayments: ownFacts(unconfirmedPayments),
    );
  }
}

/// Order here is the order suggestions of equal urgency are shown in.
enum AdviceKind {
  congestion,
  runningLate,
  consultationRunningLong,
  skippedTokenForgotten,
  longWait,
  pastClosing,
  sterilisationNotLogged,
  stockRunningOut,
  labNotBack,
  freedSlot,
  requestsWaiting,
  paymentUnconfirmed,
  notSynced,
  storageFull,
  remindersOff,
  noShowRisk,
  repeatCanceller,
  oftenMissedSlot,
  noBreak,
  noTravelTime,
  oneDoctorOverloaded,
  oldDues,
  duesOver30,
  invoicesUnpaid,
  unbilled,
  unclosed,
  notesUnfinished,
  consentMissing,
  noPhone,
  followUpOverdue,
  treatmentNotBooked,
  findingNoPlan,
  openWorkToday,
  stalledPackage,
  packageExpiring,
  treatmentStopped,
  homePainUp,
  homeExerciseStopped,
  referralSilent,
  painNotImproving,
  packageUsedUp,
  newNoReturn,
  notSeenIn6Months,
  quietDay,
  busyDay,
  visitLength,
  walkInHours,
  lateStart,
  weekdayRunsLate,
  homeRoute,
  collectionLow,
  expenseHigh,
  staffTasksOverdue,
  subscriptionExpiring,
  creditsLow,
  documentsIncomplete,
  confirmHours,
}

enum AdviceUrgency { now, soon, later }

/// User-facing confidence band for an [Advice].
enum ConfidenceLevel {
  sure('Sure'),
  likely('Likely'),
  earlyGuess('Early guess');

  const ConfidenceLevel(this.label);
  final String label;

  static ConfidenceLevel of(double confidence) {
    if (confidence >= 0.8) return ConfidenceLevel.sure;
    if (confidence >= 0.5) return ConfidenceLevel.likely;
    return ConfidenceLevel.earlyGuess;
  }
}

/// Applies the 3-strikes dismissal penalty (-0.1 per 3 consecutive dismissals)
/// and clamps to [0.1, 0.95].
double applyDismissPenalty(double baseConfidence, int consecutiveDismissals) {
  final steps = consecutiveDismissals <= 0 ? 0 : consecutiveDismissals ~/ 3;
  final raw = baseConfidence - steps * 0.1;
  if (raw < 0.1) return 0.1;
  if (raw > 0.95) return 0.95;
  return raw;
}

/// What the button on a row does.
enum AdviceDo {
  /// Reschedule [AdviceRow.visitId] to [AdviceRow.moveTo].
  move,

  /// Open WhatsApp to the patient with [AdviceRow.message].
  message,

  /// Book a visit for [AdviceRow.patientId].
  book,
  openPatient,
  openDay,

  /// Accept [AdviceRow.minutes] as the length of [AdviceRow.treatment].
  setLength,
  openHours,

  /// Go to [AdviceRow.target].
  openTab,

  /// Take the money for [AdviceRow.visitId].
  collect,

  // Second solutions, offered next to the row's own action.
  openQueue,

  /// Mark [AdviceRow.visitId] as nothing to pay.
  noCharge,
  markDone,
  reschedule,
  editPatient,

  /// Put the skipped token [AdviceRow.refId] back in the queue.
  requeue,

  /// Tick off the task [AdviceRow.refId].
  finishTask,

  /// Hand the row to the Curo chat.
  askCuro,
}

/// A place in the app a row can open.
enum AdviceTarget {
  reminders,
  storage,
  queue,
  revenue,
  sterilization,
  inventory,
  todos,
  subscription,
  documents,

  /// Treatment plans, on "Not done yet".
  untreated,
}

class AdviceRow {
  const AdviceRow({
    required this.title,
    required this.action,
    this.subtitle = '',
    this.patientId,
    this.visitId,
    this.moveTo,
    this.message,
    this.day,
    this.treatment,
    this.minutes,
    this.target,
    this.refId,
  });

  final String title;
  final String subtitle;
  final AdviceDo action;
  final String? patientId;
  final String? visitId;
  final DateTime? moveTo;
  final String? message;
  final DateTime? day;
  final String? treatment;
  final int? minutes;
  final AdviceTarget? target;

  /// The queue token or task the row is about.
  final String? refId;
}

class Advice {
  const Advice({
    required this.id,
    required this.kind,
    required this.urgency,
    required this.title,
    required this.reason,
    required this.rows,
    this.confidence = 0.95,
  });

  /// Changes when the facts change, so a dismissed one can come back.
  final String id;
  final AdviceKind kind;
  final AdviceUrgency urgency;
  final String title;

  /// Why, with the numbers.
  final String reason;
  final List<AdviceRow> rows;

  /// 0.1 to 0.95.
  final double confidence;

  ConfidenceLevel get confidenceLevel => ConfidenceLevel.of(confidence);
}
