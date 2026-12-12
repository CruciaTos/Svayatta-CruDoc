/// How long consultations really take, from queue timings. Pure.
library;

import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';

/// Fewer timed consultations than this are not trusted.
const int kMinSamples = 10;

const int _minMinutes = 2;
const int _maxMinutes = 240;

/// The form treatment names are compared in.
String treatmentKey(String? treatment) =>
    (treatment ?? '').trim().toLowerCase();

/// The middle value, rounded to a whole number. [values] must not be empty.
int median(List<int> values) {
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : ((sorted[mid - 1] + sorted[mid]) / 2).round();
}

/// Medians of one treatment across the clinic.
class TreatmentStat {
  const TreatmentStat({
    required this.samples,
    required this.actual,
    required this.booked,
  });
  final int samples;

  /// Median minutes the consultation took.
  final int actual;

  /// Median minutes that had been booked for it.
  final int booked;
}

class LearnedDurations {
  const LearnedDurations._(this._byDoctor, this.byTreatment);

  factory LearnedDurations.learn(List<QueueEntry> queue, List<Visit> visits) {
    final byId = {
      for (final v in visits)
        if (!v.isDeleted) v.id: v,
    };
    final doctor = <(String, String), List<int>>{};
    final actual = <String, List<int>>{};
    final booked = <String, List<int>>{};
    for (final q in queue) {
      final from = q.consultationStartedAt, to = q.completedAt;
      final visit = byId[q.linkedVisitId];
      if (q.isDeleted || from == null || to == null || visit == null) continue;
      final treatment = treatmentKey(visit.treatmentType);
      final minutes = to.difference(from).inMinutes;
      if (treatment.isEmpty ||
          minutes < _minMinutes ||
          minutes > _maxMinutes) {
        continue;
      }
      (doctor[(visit.attendingDoctorUid, treatment)] ??= []).add(minutes);
      (actual[treatment] ??= []).add(minutes);
      (booked[treatment] ??= []).add(visit.durationMinutes);
    }
    return LearnedDurations._(
      {
        for (final e in doctor.entries)
          if (e.value.length >= kMinSamples) e.key: median(e.value),
      },
      {
        for (final e in actual.entries)
          if (e.value.length >= kMinSamples)
            e.key: TreatmentStat(
              samples: e.value.length,
              actual: median(e.value),
              booked: median(booked[e.key]!),
            ),
      },
    );
  }

  /// (doctor uid, treatment) to median minutes.
  final Map<(String, String), int> _byDoctor;

  /// Only treatments with at least [kMinSamples].
  final Map<String, TreatmentStat> byTreatment;

  /// Whether a learned duration (10+ timed visits) is used for [visit].
  bool usesLearned(Visit visit) {
    final treatment = treatmentKey(visit.treatmentType);
    return _byDoctor.containsKey((visit.attendingDoctorUid, treatment)) ||
        byTreatment.containsKey(treatment);
  }

  /// Expected length of [visit] in minutes.
  int minutesFor(Visit visit, WorkingHours hours) {
    final treatment = treatmentKey(visit.treatmentType);
    return _byDoctor[(visit.attendingDoctorUid, treatment)] ??
        byTreatment[treatment]?.actual ??
        hours.lengths[treatment] ??
        visit.durationMinutes;
  }
}
