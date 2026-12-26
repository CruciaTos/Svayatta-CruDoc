import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_questions.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What [procedure] needs to know about the patient's health: what they have,
/// and what nobody asked yet with a button that asks only that. No advice: the
/// dentist decides. Takes no room when the work needs nothing.
class ProcedureHealth extends ConsumerWidget {
  const ProcedureHealth({
    super.key,
    required this.patient,
    required this.procedure,
    this.padding = EdgeInsets.zero,
  });

  final Patient patient;

  /// "Extraction", or several with commas.
  final String procedure;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needs = questionsFor(procedure);
    // Nothing is called "not asked" before it has been looked up.
    if (needs.isEmpty ||
        HealthCheck.kinds.any(
          (kind) => !ref
              .watch(
                patientRecordsProvider((patientId: patient.id, kind: kind)),
              )
              .hasValue,
        )) {
      return const SizedBox.shrink();
    }
    final h = watchHealthCheck(ref, patient, dentist: true);
    final items = [
      for (final i in h.items)
        if (needs.contains(i.id)) i,
    ];
    final has = [
      for (final i in items)
        if (h.has(i.id)) i.name,
    ];
    final unasked = [
      for (final i in items)
        if (h.answer(i.id) == FlagAnswer.notAsked) i,
    ];
    if (has.isEmpty && unasked.isEmpty) return const SizedBox.shrink();
    final c = context.cru;
    final ask =
        unasked.isNotEmpty &&
        ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s12),
        decoration: BoxDecoration(
          color: has.isEmpty ? c.inset : c.amberTint,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (has.isNotEmpty)
                    Text(
                      'Has ${has.join(', ')}',
                      style: CruType.callout.w600.tint(c.amberText),
                    ),
                  if (unasked.isNotEmpty)
                    Text(
                      unasked.length > 3
                          ? '${unasked.length} health questions not asked'
                          : 'Not asked: ${[for (final i in unasked) i.name].join(', ')}',
                      style: CruType.caption.tint(c.label2),
                    ),
                ],
              ),
            ),
            if (ask) ...[
              const SizedBox(width: CruSpace.s8),
              CruCapsuleButton(
                label: 'Ask',
                kind: CruCapsuleKind.surface,
                semanticLabel: 'Ask what this procedure needs',
                onPressed: () => askHealthFor(
                  context,
                  ref,
                  patient,
                  about: procedure.contains(',') ? 'treatment' : procedure,
                  ids: {for (final i in unasked) i.id},
                  dentist: true,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Diabetes, blood thinners": what a dentist should know of, from everyone's
/// answers. Empty when nothing is known.
String dentalHealthLine(HealthCheck h) {
  final l = [for (final i in h.present) h.line(i)];
  return [
    for (final (n, s) in l.indexed) n == 0 ? s : lowerFirst(s),
  ].join(', ');
}
