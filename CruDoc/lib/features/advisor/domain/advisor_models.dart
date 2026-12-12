/// What the advisor reads and what it says. Pure: no providers, no I/O.
library;

import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';

/// The few patient facts the rules need.
class AdvisorPatient {
  const AdvisorPatient({
    required this.name,
    this.phone = '',
    this.hasMedicalHistory = true,
  });
  final String name;
  final String phone;
  final bool hasMedicalHistory;
}

/// Something dated that belongs to a patient: a follow-up date, a recall,
/// a stalled package, a lab case, an accepted treatment.
class AdvisorFact {
  const AdvisorFact({required this.patientId, required this.label, this.date});
  final String patientId;
  final String label;

  /// Follow-up or recall day, lab due day, or the day a plan was accepted.
  final DateTime? date;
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
    this.dues = const {},
    this.unbilledVisitIds = const [],
    this.consentPatientIds,
  });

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

  /// Treatment the patient agreed to and that is not yet done.
  final List<AdvisorFact> acceptedTreatments;

  /// Unpaid balance per patient.
  final Map<String, double> dues;

  /// Completed visits with no charge recorded.
  final List<String> unbilledVisitIds;

  /// Patients with a consent on file; null when the clinic keeps none.
  final Set<String>? consentPatientIds;
}

/// Order here is the order suggestions of equal urgency are shown in.
enum AdviceKind {
  congestion,
  runningLate,
  labNotBack,
  freedSlot,
  noShowRisk,
  oldDues,
  unbilled,
  consentMissing,
  noPhone,
  followUpOverdue,
  treatmentNotBooked,
  stalledPackage,
  quietDay,
  busyDay,
  visitLength,
  walkInHours,
  lateStart,
  homeRoute,
  confirmHours,
}

enum AdviceUrgency { now, soon, later }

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
}

class Advice {
  const Advice({
    required this.id,
    required this.kind,
    required this.urgency,
    required this.title,
    required this.reason,
    required this.rows,
  });

  /// Changes when the facts change, so a dismissed one can come back.
  final String id;
  final AdviceKind kind;
  final AdviceUrgency urgency;
  final String title;

  /// Why, with the numbers.
  final String reason;
  final List<AdviceRow> rows;
}
