import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';

/// A recall that has come due and was never booked.
class HuddleRecall {
  const HuddleRecall({
    required this.patientId,
    required this.reason,
    required this.due,
  });

  final String patientId;
  final String reason;
  final DateTime due;
}

/// One of today's patients and what is still pending for them.
class HuddlePatient {
  const HuddlePatient({
    required this.visit,
    this.untreated,
    this.due = 0,
    this.recalls = const [],
  });

  final ScheduleItem visit;

  /// Treatment agreed, suggested or found, and not done.
  final UntreatedPatient? untreated;

  /// Rupees owed; the same total the patient's page shows.
  final double due;

  /// Longest overdue first.
  final List<HuddleRecall> recalls;

  bool get hasPending => untreated != null || due > 0 || recalls.isNotEmpty;
}

/// What to raise with today's patients, before they sit down.
class MorningHuddle {
  const MorningHuddle({required this.patients, this.notLoaded = const []});

  /// Everyone still to be seen today, in the order they are coming.
  final List<HuddlePatient> patients;

  /// What could not be read ("payments"), so that nothing shown for it is
  /// not taken to mean nothing is pending.
  final List<String> notLoaded;

  List<HuddlePatient> get pending => [
    for (final p in patients)
      if (p.hasPending) p,
  ];
}

MorningHuddle buildMorningHuddle({
  required DateTime now,
  required List<ScheduleItem> schedule,
  required Map<String, UntreatedPatient> untreated,
  required Map<String, double> dues,
  required List<HuddleRecall> recalls,
  List<String> notLoaded = const [],
}) {
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final dueRecalls = <String, List<HuddleRecall>>{};
  for (final r in recalls) {
    if (r.due.isBefore(tomorrow)) (dueRecalls[r.patientId] ??= []).add(r);
  }
  for (final list in dueRecalls.values) {
    list.sort((a, b) => a.due.compareTo(b.due));
  }

  final seen = <String>{};
  final patients = <HuddlePatient>[];
  for (final visit in huddleVisits(schedule)) {
    final id = visit.patient?.id;
    // Two bookings on one day are one conversation.
    if (id != null && !seen.add(id)) continue;
    patients.add(
      HuddlePatient(
        visit: visit,
        untreated: untreated[id],
        due: dues[id] ?? 0,
        recalls: dueRecalls[id] ?? const [],
      ),
    );
  }
  return MorningHuddle(patients: patients, notLoaded: notLoaded);
}

/// Everyone still to be seen, one each: patients seen together share a row
/// on the schedule.
List<ScheduleItem> huddleVisits(List<ScheduleItem> schedule) => [
  for (final row in schedule)
    for (final visit in row.members.isEmpty ? [row] : row.members)
      if (visit.status.isOpen) visit,
];
