import 'package:doctor_management_app/features/homeopathy/data/homeopathy_questions.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

/// What a consultation can ask, in the order it is asked.
enum ConsultPart {
  details('Patient details'),
  story('What brings them in'),
  health('Health check'),
  safety('Safety questions'),
  nature('Body and mind'),
  past('Past and family health'),
  papers('Reports and papers');

  const ConsultPart(this.label);
  final String label;
}

/// Nobody has seen this patient before, as far as is known: no finished
/// visit, no earlier session, and their story was never taken down.
bool isFirstConsult({
  required int finishedVisits,
  required bool earlierSession,
  required bool hasStory,
}) => finishedVisits == 0 && !earlierSession && !hasStory;

/// The parts with something nobody has asked yet. What has an answer is
/// never asked again, and an answer given in one part counts in the others.
List<ConsultPart> consultGaps({
  required Patient patient,
  required bool physio,
  FirstAssessment? story,
  HealthCheck? health,
  bool homeopath = false,
  HomeopathyCaseSheet? sheet,
}) => [
  if (missingDetails(patient).isNotEmpty) ConsultPart.details,
  if (physio) ...[
    if (story == null) ConsultPart.story,
    // Asked once, in one tap. What a treatment needs is asked with it.
    if (health == null || !health.started || health.toReview)
      ConsultPart.health,
    if (unaskedFlags(health?.screening, story).isNotEmpty) ConsultPart.safety,
  ],
  if (homeopath)
    for (final t in homeoTalksLeft(sheet))
      switch (t) {
        HomeoTalk.story => ConsultPart.story,
        HomeoTalk.nature => ConsultPart.nature,
        HomeoTalk.past => ConsultPart.past,
      },
];

/// The red and yellow flags without an answer that belong to this problem.
Set<String> unaskedFlags(PhysioScreening? s, [FirstAssessment? story]) =>
    (s ?? const PhysioScreening(answers: {}, note: '', record: null)).unaskedOf(
      physioFlagsFor(story?.places ?? const []),
    );

/// Answers from an earlier day are asked about once more: "Any change?"
bool healthNeedsConfirming(HealthCheck h, DateTime now) {
  final at = h.confirmedAt;
  return h.started &&
      at != null &&
      at.isBefore(DateTime(now.year, now.month, now.day));
}
