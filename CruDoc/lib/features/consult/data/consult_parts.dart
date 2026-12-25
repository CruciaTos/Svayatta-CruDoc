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
}) => [
  if (missingDetails(patient).isNotEmpty) ConsultPart.details,
  if (physio) ...[
    if (story == null) ConsultPart.story,
    if (health == null || !health.started || health.unasked > 0)
      ConsultPart.health,
    if (unaskedFlags(health?.screening).isNotEmpty) ConsultPart.safety,
  ],
];

/// The red and yellow flags without an answer.
Set<String> unaskedFlags(PhysioScreening? s) => {
  for (final f in kPhysioFlags)
    if ((s?.answerFor(f.id) ?? FlagAnswer.notAsked) == FlagAnswer.notAsked)
      f.id,
};

/// The parts of the body with a question left. All of them once every one is
/// answered: then the check is opened to change something.
List<HealthGroup> healthGroupsToAsk(HealthCheck h) {
  final left = {
    for (final i in h.items)
      if (h.answer(i.id) == FlagAnswer.notAsked) i.group,
  };
  return [
    for (final g in HealthGroup.values)
      if (left.isEmpty || left.contains(g)) g,
  ];
}

/// Answers from an earlier day are asked about once more: "Any change?"
bool healthNeedsConfirming(HealthCheck h, DateTime now) {
  final at = h.confirmedAt;
  return h.started &&
      at != null &&
      at.isBefore(DateTime(now.year, now.month, now.day));
}
