import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/home_report.dart';

/// Who stopped their home exercises, and whose reported pain is climbing.
class HomeFacts {
  const HomeFacts(this.stopped, this.pain);

  final List<AdvisorFact> stopped;
  final List<AdvisorFact> pain;
}

/// From every patient's `physioHomeReport`.
HomeFacts homeFacts(Iterable<DentalRecord> reports, DateTime now) {
  final stopped = <AdvisorFact>[], pain = <AdvisorFact>[];
  for (final r in reports) {
    final h = homeProgress(HomeReport.fromData(r.data), now: now);
    if (h == null) continue;
    if (h.painUp) {
      pain.add(
        AdvisorFact(patientId: r.patientId, label: h.line, value: h.lastPain),
      );
    }
    if (h.stoppedDays != null) {
      stopped.add(
        AdvisorFact(
          patientId: r.patientId,
          label: h.line,
          value: h.stoppedDays,
        ),
      );
    }
  }
  return HomeFacts(stopped, pain);
}
