import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/refer_level.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

/// A referral started from a red flag: the facts as recorded, for the physio
/// to edit and send. It gives no diagnosis, and says what was not asked.
///
/// The urgency follows the rules once they are [signed]; until then every
/// red flag is urgent.
ReferralDraft redFlagReferral(
  PhysioScreening screening, {
  FirstAssessment? story,
  bool? signed,
}) {
  final red = screening.presentOf(FlagKind.red);
  final notAsked = [
    for (final f in physioFlagsOf(FlagKind.red))
      if (screening.answerFor(f.id) == FlagAnswer.notAsked) f,
  ];
  final level = (signed ?? kReferRulesApproval != null)
      ? screening.advice(spinePain: story?.spinal).level
      : null;
  final places = story?.places ?? const [];
  return (
    reason: [for (final f in red) f.label].join('; '),
    findings: [
      if (red.isNotEmpty) 'Answered yes at the physiotherapy safety check:',
      for (final f in red) '- ${f.label}',
      if (screening.note.trim().isNotEmpty) 'Note: ${screening.note.trim()}',
      if (story != null && story.problem.trim().isNotEmpty)
        'Problem: ${story.problem.trim()}',
      if (places.isNotEmpty)
        'Pain: ${[for (final p in places) p.label].join('; ')}',
      if (notAsked.isNotEmpty)
        'Not asked: ${[for (final f in notAsked) f.label].join('; ')}',
    ].join('\n'),
    question: 'Please assess before physiotherapy continues.',
    urgency: level == ReferLevel.soon
        ? ReferralUrgency.soon
        : ReferralUrgency.urgent,
  );
}
