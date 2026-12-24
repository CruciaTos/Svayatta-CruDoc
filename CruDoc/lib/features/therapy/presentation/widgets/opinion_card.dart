import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/opinion.dart';
import 'package:doctor_management_app/features/therapy/presentation/special_tests_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The physio's opinion on the problem the patient has now, and until it is
/// written, what the findings could fit and why.
class OpinionCard extends ConsumerStatefulWidget {
  const OpinionCard({super.key, required this.patient});

  final Patient patient;

  @override
  ConsumerState<OpinionCard> createState() => _OpinionCardState();
}

class _OpinionCardState extends ConsumerState<OpinionCard> {
  bool _more = false;

  List<DentalRecord> _of(String kind) =>
      ref
          .watch(
            patientRecordsProvider((patientId: widget.patient.id, kind: kind)),
          )
          .value ??
      const [];

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final story = firstAssessments(_of(RecKind.physioIntake)).firstOrNull;
    final intakeId = story?.record.id ?? '';
    final mine =
        ([..._of(RecKind.physioOpinion)]
              ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
            .where((r) => r.str('intakeId') == intakeId)
            .firstOrNull;
    final dismissed = {
      for (final e in mine?.data['dismissed'] as List? ?? const []) '$e',
    };
    final facts = CaseFacts(
      story: story,
      health: watchHealthCheck(ref, widget.patient),
      tests: _of(RecKind.physioTestResult),
      rom: _of(RecKind.physioRom),
      neuro: _of(RecKind.physioNeuroScreen),
      now: DateTime.now(),
    );
    final text = mine?.str('text') ?? '';
    final all = suggestOpinions(facts, dismissed: dismissed);
    final shown = text.isEmpty || _more ? all : const <OpinionSuggestion>[];
    final refer = ruleOutFirst(facts);

    Map<String, dynamic> data(Map<String, dynamic> change) => {
      ...?mine?.data,
      'intakeId': intakeId,
      ...change,
    };
    Future<void> save(Map<String, dynamic> change) => saveDentalRecord(
      ref,
      mine?.copyWith(data: data(change)) ??
          DentalRecord.create(
            widget.patient.id,
            RecKind.physioOpinion,
            data(change),
          ),
    );
    Future<void> write([OpinionSuggestion? from]) async {
      final next = await showPhysioForm<String>(
        context,
        _OpinionForm(
          text: from == null ? text : '${from.pattern.name}. ${from.reasons}.',
        ),
      );
      if (next == null) return;
      await save({'text': next, 'patternId': from?.pattern.id ?? ''});
      if (mounted) setState(() => _more = false);
    }

    return CruCard(
      semanticLabel: 'Opinion',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CruIconTile(
                icon: CruIcons.check,
                tone: CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your opinion',
                      style: CruType.headline.w600.tint(c.label),
                    ),
                    if (text.isEmpty) ...[
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        all.isEmpty
                            ? 'Suggestions come from the assessment and tests'
                            : 'What the findings could fit',
                        style: CruType.caption.tint(c.label2),
                      ),
                    ],
                  ],
                ),
              ),
              if (canEdit)
                CruCapsuleButton(
                  label: text.isEmpty ? 'Write' : 'Edit',
                  semanticLabel: text.isEmpty
                      ? 'Write your opinion'
                      : 'Edit your opinion',
                  onPressed: write,
                ),
            ],
          ),
          if (refer.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s12),
            Text(
              'Rule out first: ${refer.join(', ')}',
              style: CruType.callout.w600.tint(c.redText),
            ),
          ],
          if (text.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s12),
            Text(text, style: CruType.body.tint(c.label)),
            if (all.isNotEmpty && !_more)
              Align(
                alignment: Alignment.centerLeft,
                child: CruLink(
                  label: 'See what else could fit',
                  onPressed: () => setState(() => _more = true),
                ),
              ),
          ],
          for (final s in shown)
            _Suggestion(
              suggestion: s,
              patient: widget.patient,
              onUse: canEdit ? () => write(s) : null,
              onDismiss: canEdit
                  ? () => save({
                      'dismissed': [...dismissed, s.pattern.id],
                    })
                  : null,
            ),
        ],
      ),
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({
    required this.suggestion,
    required this.patient,
    required this.onUse,
    required this.onDismiss,
  });

  final OpinionSuggestion suggestion;
  final Patient patient;
  final VoidCallback? onUse;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.cru, s = suggestion;
    Widget line(String name, String text, [Color? color]) => Padding(
      padding: const EdgeInsets.only(top: CruSpace.s4),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$name: ',
              style: TextStyle(color: c.label2),
            ),
            TextSpan(text: text),
          ],
        ),
        style: CruType.callout.tint(color ?? c.label),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: CruSpace.s12),
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        border: Border.all(color: c.cardBorder),
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.pattern.name, style: CruType.body.w600.tint(c.label)),
          Text(s.strength, style: CruType.caption.tint(c.label2)),
          line('For', s.reasons),
          if (s.against.isNotEmpty) line('Against', '${s.doubts} not found'),
          if (s.pattern.refer case final r?) line('Refer', r, c.amberText),
          if (s.toTest.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s8),
            Text('Still to test', style: CruType.callout.tint(c.label2)),
            const SizedBox(height: CruSpace.s8),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                for (final t in s.toTest)
                  DentalChoiceChip(
                    label: t.name,
                    selected: false,
                    onTap: () => openSpecialTest(context, patient, t),
                  ),
              ],
            ),
          ],
          if (onUse != null) ...[
            const SizedBox(height: CruSpace.s12),
            Wrap(
              spacing: CruSpace.s8,
              children: [
                CruCapsuleButton(
                  label: 'Use',
                  semanticLabel: 'Start your opinion from ${s.pattern.name}',
                  onPressed: onUse,
                ),
                CruCapsuleButton(
                  label: 'Not this',
                  semanticLabel: 'Not ${s.pattern.name}',
                  onPressed: onDismiss,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _OpinionForm extends StatefulWidget {
  const _OpinionForm({required this.text});

  final String text;

  @override
  State<_OpinionForm> createState() => _OpinionFormState();
}

class _OpinionFormState extends State<_OpinionForm> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhysioFormSheet(
    title: 'Your opinion',
    action: 'Save',
    onAction: () => Navigator.of(context).pop(_text.text.trim()),
    children: [
      CruTextField(
        label: 'What do you think it is, and why?',
        controller: _text,
        maxLines: 5,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
      ),
    ],
  );
}
