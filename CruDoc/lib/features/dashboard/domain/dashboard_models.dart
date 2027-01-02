import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

export 'package:crudoc_shared/appearance/evening_session.dart';

/// Status of one schedule row, derived from `QueueStatus` / `VisitStatus`.
enum ScheduleStatus {
  inConsultation,
  called,
  waiting,
  booked,
  done,
  missed,
  skipped;

  bool get isNow => this == inConsultation || this == called;

  /// Still expected to be seen today.
  bool get isOpen =>
      this == inConsultation ||
      this == called ||
      this == waiting ||
      this == booked ||
      this == skipped;
}

/// One row in Today's schedule: a booked visit, a queue token, or both
/// (a booked visit that has been checked in).
class ScheduleItem {
  const ScheduleItem({
    required this.id,
    required this.time,
    required this.name,
    required this.firstName,
    required this.status,
    this.ageSex,
    this.reason,
    this.kindLabel,
    this.waitMinutes,
    this.late = false,
    this.tokenNumber,
    this.patient,
    this.queueEntryId,
    this.visitId,
    this.mapsUrl,
    this.homeVisit,
    this.travelStartedAt,
    this.members = const [],
  });

  final String id;

  /// Appointment time, or check-in time for a walk-in.
  final DateTime time;
  final String name;
  final String firstName;
  final ScheduleStatus status;

  /// "45 M".
  final String? ageSex;

  /// Reason for the visit, when one was recorded.
  final String? reason;

  /// "Returning", "New patient", "Walk-in", "Home visit".
  final String? kindLabel;

  /// For waiting rows.
  final int? waitMinutes;

  /// Booked for a time that has passed, and not checked in yet.
  final bool late;
  final int? tokenNumber;
  final Patient? patient;
  final String? queueEntryId;
  final String? visitId;

  /// Google Maps link to a home visit's address; null for clinic visits or
  /// when no address was saved.
  final String? mapsUrl;

  /// The visit itself, when it is at the patient's home.
  final Visit? homeVisit;

  /// When the doctor set off for a home visit they have not reached yet.
  final DateTime? travelStartedAt;

  /// Everyone in this row when patients are seen together; empty for one.
  final List<ScheduleItem> members;
}

class GlanceData {
  const GlanceData({
    required this.seen,
    required this.total,
    required this.waiting,
    this.averageWaitMinutes,
  });

  final int seen;

  /// Everyone expected today (seen + still to see).
  final int total;
  final int waiting;
  final int? averageWaitMinutes;

  int get stillToSee => total - seen;
  double get progress => total == 0 ? 0 : seen / total;
}

class CollectedToday {
  const CollectedToday({
    required this.today,
    required this.sameDayLastWeek,
    required this.weekdayName,
  });

  final double today;
  final double sameDayLastWeek;

  /// "Wednesday".
  final String weekdayName;

  double get difference => today - sameDayLastWeek;
}

/// The earliest waiting patient.
class UpNextData {
  const UpNextData({
    required this.entryId,
    required this.name,
    required this.waitMinutes,
    required this.details,
    required this.isNextInCallOrder,
    this.tokenNumber,
    this.reason,
    this.patient,
    this.servingName,
    this.servingEntryId,
    this.servingCalledOnly = false,
    this.isHomeVisit = false,
    this.homeAddress,
    this.homeVisit,
    this.bookedFor,
  });

  final String entryId;
  final String name;
  final int waitMinutes;

  /// The linked visit's booked time; null for a walk-in.
  final DateTime? bookedFor;

  /// The linked visit is a home visit (physiotherapy visitation).
  final bool isHomeVisit;
  final String? homeAddress;
  final Visit? homeVisit;

  /// "23 y · Female · Returning · Last visit 14 Aug, seasonal allergy".
  final String details;

  /// True when `QueueRepository.callNext` would call this token: this card
  /// and the repository take the same first entry of `callOrder`.
  final bool isNextInCallOrder;
  final int? tokenNumber;
  final String? reason;
  final Patient? patient;

  /// Someone already being served, if any.
  final String? servingName;

  /// The queue token of [servingName], so the card can offer to finish it or
  /// put it back.
  final String? servingEntryId;

  /// The one being served was called but the consultation never started, so
  /// it can be put back in line.
  final bool servingCalledOnly;
}

class CollectionDay {
  const CollectionDay({
    required this.date,
    required this.amount,
    required this.isToday,
  });

  final DateTime date;
  final double amount;
  final bool isToday;
}

class CollectionsData {
  const CollectionsData({required this.days});

  /// Oldest first, today last.
  final List<CollectionDay> days;

  double get total => days.fold(0, (sum, d) => sum + d.amount);
  double get max => days.fold(0, (m, d) => d.amount > m ? d.amount : m);
}

enum AttentionKind { lowStock, expiring }

class AttentionItem {
  const AttentionItem({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
  });

  final AttentionKind kind;
  final String title;
  final String subtitle;
  final String actionLabel;
}

/// Everything the dashboard shows, computed from repository data.
/// Sections are null while their source is still loading.
class DashboardData {
  const DashboardData({
    required this.now,
    this.glance,
    this.collected,
    this.upNext,
    this.line = const [],
    this.nextBooking,
    this.serving,
    this.schedule,
    this.collections,
    this.attention,
  });

  final DateTime now;
  final GlanceData? glance;
  final CollectedToday? collected;
  final UpNextData? upNext;

  /// Everyone waiting, in call order: [upNext] and those after. Patients
  /// seen together are one.
  final List<UpNextData> line;

  /// The next booked visit that hasn't checked in (for "No one waiting").
  final DateTime? nextBooking;

  /// Who is being served now: the consultation in progress, else the first
  /// one called (the same pick as [UpNextData.servingName]).
  final ScheduleItem? serving;
  final List<ScheduleItem>? schedule;
  final CollectionsData? collections;
  final List<AttentionItem>? attention;

  bool get scheduleReady => schedule != null;
}
