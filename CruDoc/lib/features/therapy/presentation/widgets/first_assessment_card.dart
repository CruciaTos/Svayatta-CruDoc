import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the patient came with, as they told it.
class FirstAssessmentCard extends ConsumerWidget {
  const FirstAssessmentCard({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final now = firstAssessments(
      ref
              .watch(
                patientRecordsProvider((
                  patientId: patient.id,
                  kind: RecKind.physioIntake,
                )),
              )
              .value ??
          const [],
    ).firstOrNull;
    final rows = [
      if (now != null) ...[
        if (now.places.isNotEmpty)
          ('Where', [for (final p in now.places) p.label].join('; ')),
        for (final (name, q) in const [
          ('Began', IntakeQuestion.onset),
          ('Since', IntakeQuestion.since),
          ('Feels', IntakeQuestion.feels),
          ('Worst', IntakeQuestion.timing),
          ('Worse with', IntakeQuestion.worse),
          ('Eased by', IntakeQuestion.better),
          ('Tried', IntakeQuestion.past),
          ('Days', IntakeQuestion.work),
        ])
          if (now.line(q) case final t when t.isNotEmpty) (name, t),
        if (now.limits.isNotEmpty) ('Cannot do', now.limits),
      ],
    ];

    void open(FirstAssessment? existing) => showPhysioForm<void>(
      context,
      FirstAssessmentForm(patient: patient, existing: existing),
    );

    return CruCard(
      semanticLabel: 'First assessment',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CruIconTile(
                icon: CruIcons.patients,
                tone: CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      now == null || now.problem.isEmpty
                          ? 'First assessment'
                          : now.problem,
                      style: CruType.headline.w600.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      now == null
                          ? 'Not done yet'
                          : 'First assessed ${DentalFormat.date(now.at)}',
                      style: CruType.caption.tabular.tint(c.label2),
                    ),
                  ],
                ),
              ),
              if (canEdit)
                CruCapsuleButton(
                  label: now == null ? 'Start' : 'Edit',
                  icon: now == null ? CruIcons.plus : null,
                  semanticLabel: now == null
                      ? 'Start the first assessment'
                      : 'Edit the first assessment',
                  onPressed: () => open(now),
                ),
            ],
          ),
          if (rows.isNotEmpty) const SizedBox(height: CruSpace.s12),
          for (final (name, text) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 88,
                    child: Text(name, style: CruType.callout.tint(c.label2)),
                  ),
                  Expanded(
                    child: Text(text, style: CruType.callout.tint(c.label)),
                  ),
                ],
              ),
            ),
          if (now != null && canEdit)
            Align(
              alignment: Alignment.centerLeft,
              child: CruLink(label: 'New problem', onPressed: () => open(null)),
            ),
        ],
      ),
    );
  }
}

class FirstAssessmentForm extends ConsumerStatefulWidget {
  const FirstAssessmentForm({super.key, required this.patient, this.existing});

  final Patient patient;
  final FirstAssessment? existing;

  @override
  ConsumerState<FirstAssessmentForm> createState() =>
      _FirstAssessmentFormState();
}

class _FirstAssessmentFormState extends ConsumerState<FirstAssessmentForm> {
  late final _problem = TextEditingController(text: widget.existing?.problem);
  late final _limits = TextEditingController(text: widget.existing?.limits);
  final _goal = TextEditingController();
  late List<BodyPlace> _places = widget.existing?.places ?? [];
  late final _answers = {
    for (final q in IntakeQuestion.values)
      q: widget.existing?.answers(q) ?? <String>{},
  };
  bool _saving = false;

  @override
  void dispose() {
    _problem.dispose();
    _limits.dispose();
    _goal.dispose();
    super.dispose();
  }

  void _tap(IntakeQuestion q, String id) => setState(() {
    final a = _answers[q]!;
    if (a.remove(id)) return;
    // "Nothing" stands alone.
    if (q.one || id == 'none' || id == 'nothing') a.clear();
    a
      ..removeAll(const {'none', 'nothing'})
      ..add(id);
  });

  bool get _empty =>
      _problem.text.trim().isEmpty &&
      _places.isEmpty &&
      _limits.text.trim().isEmpty &&
      _answers.values.every((a) => a.isEmpty);

  Future<void> _save() async {
    setState(() => _saving = true);
    final id = widget.patient.id;
    try {
      final data = FirstAssessment.toData(
        problem: _problem.text.trim(),
        places: _places,
        answers: _answers,
        limits: _limits.text.trim(),
      );
      await saveDentalRecord(
        ref,
        widget.existing?.record.copyWith(data: data) ??
            DentalRecord.create(id, RecKind.physioIntake, data),
      );
      if (_goal.text.trim().isNotEmpty) {
        await saveDentalRecord(
          ref,
          DentalRecord.create(
            id,
            RecKind.physioGoal,
            PhysioGoal.toData(
              text: _goal.text.trim(),
              target: null,
              status: GoalStatus.open,
              note: '',
            ),
          ),
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // The goal lives with the goals; it is only asked for a new problem.
    const gap = SizedBox(height: CruSpace.s24);
    return PhysioFormSheet(
      title: widget.existing == null
          ? 'First assessment'
          : 'Edit first assessment',
      action: _saving ? 'Saving…' : 'Save',
      onAction: _saving || _empty ? null : _save,
      children: [
        CruTextField(
          label: 'What brings them in?',
          controller: _problem,
          hint: 'Right knee pain on the stairs',
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
        ),
        gap,
        Text('Where is it?', style: CruType.callout.w600.tint(c.label)),
        const SizedBox(height: CruSpace.s8),
        PlacePicker(
          places: _places,
          onChanged: (l) => setState(() => _places = l),
        ),
        for (final q in IntakeQuestion.values) ...[
          gap,
          ChipQuestion<String>(
            label: q.label,
            options: q.options,
            selected: _answers[q]!,
            onTap: (id) => _tap(q, id),
          ),
        ],
        gap,
        CruTextField(
          label: 'What can they not do now?',
          controller: _limits,
          optional: true,
          hint: 'Kneel, climb stairs, lift the child',
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
        ),
        if (widget.existing == null) ...[
          const SizedBox(height: CruSpace.s16),
          CruTextField(
            label: 'What do they want to get back to?',
            controller: _goal,
            optional: true,
            help: 'Added to their goals',
            textCapitalization: TextCapitalization.sentences,
          ),
        ],
      ],
    );
  }
}
