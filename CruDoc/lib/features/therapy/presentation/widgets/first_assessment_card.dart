import 'dart:convert';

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
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the patient came with, as they told it, with a way to change it or
/// to begin a new problem.
class FirstAssessmentSheet extends ConsumerWidget {
  const FirstAssessmentSheet({super.key, required this.patient});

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
    if (now == null) return const SizedBox.shrink();
    final rows = [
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
    ];

    return PhysioFormSheet(
      title: now.problem.isEmpty ? 'First assessment' : now.problem,
      line: 'First assessed ${DentalFormat.date(now.at)}',
      action: canEdit ? 'Change' : null,
      onAction: () => showFirstAssessment(context, patient, now),
      children: [
        ...physioRows([
          for (final (name, text) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(name, style: CruType.text.tint(c.label2)),
                  ),
                  Expanded(
                    child: Text(text, style: CruType.row.w500.tint(c.label)),
                  ),
                ],
              ),
            ),
        ]),
        if (canEdit)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: CruLink(
                label: 'They came with a new problem',
                onPressed: () => showFirstAssessment(context, patient, null),
              ),
            ),
          ),
      ],
    );
  }
}

Future<void> showFirstAssessment(
  BuildContext context,
  Patient patient,
  FirstAssessment? existing,
) => showPhysioForm<void>(
  context,
  FirstAssessmentForm(patient: patient, existing: existing),
);

class FirstAssessmentForm extends ConsumerStatefulWidget {
  const FirstAssessmentForm({
    super.key,
    required this.patient,
    this.existing,
    this.goal,
  });

  final Patient patient;
  final FirstAssessment? existing;

  /// A goal already written down today, before the story itself: it is
  /// changed here, not added again.
  final PhysioGoal? goal;

  @override
  ConsumerState<FirstAssessmentForm> createState() =>
      _FirstAssessmentFormState();
}

class _FirstAssessmentFormState extends ConsumerState<FirstAssessmentForm> {
  late final _problem = TextEditingController(text: widget.existing?.problem);
  late final _limits = TextEditingController(text: widget.existing?.limits);
  late final _goal = TextEditingController(text: widget.goal?.text);
  late List<BodyPlace> _places = widget.existing?.places ?? [];
  late final _answers = {
    for (final q in IntakeQuestion.values)
      q: widget.existing?.answers(q) ?? <String>{},
  };
  bool _saving = false;

  /// What was saved last: a second save changes it, never adds another.
  late DentalRecord? _record = widget.existing?.record;
  late DentalRecord? _goalRecord = widget.goal?.record;
  late String _goalSaved = widget.goal?.text ?? '';
  late String _saved = _now;

  Map<String, dynamic> get _data => FirstAssessment.toData(
    problem: _problem.text.trim(),
    places: _places,
    answers: _answers,
    limits: _limits.text.trim(),
  );

  /// The answers as they stand, to tell whether anything was changed.
  String get _now => jsonEncode(_data);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _saved;
    PhysioTalkScope.maybeOf(context)?.keep = _write;
  }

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

  /// Saves what is new since the last time: the story, and the goal on its
  /// own, which can be all there is.
  Future<void> _write() async {
    final id = widget.patient.id, save = recordSaver(ref);
    final data = _data, now = _now, goal = _goal.text.trim();
    if (now != _saved) {
      final r = _record =
          _record?.copyWith(data: data) ??
          DentalRecord.create(id, RecKind.physioIntake, data);
      await save(r);
      _saved = now;
    }
    if (goal.isNotEmpty && goal != _goalSaved) {
      final data = PhysioGoal.toData(
        text: goal,
        target: null,
        status: GoalStatus.open,
        note: '',
      );
      final g = _goalRecord =
          _goalRecord?.copyWith(data: data) ??
          DentalRecord.create(id, RecKind.physioGoal, data);
      await save(g);
      _goalSaved = goal;
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await _write();
      if (mounted) physioFormDone(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: CruSpace.s32);
    Widget ask(IntakeQuestion q) => ChipQuestion<String>(
      label: q.label,
      options: q.options,
      selected: _answers[q]!,
      onTap: (id) => _tap(q, id),
    );
    // Two short questions a page, in the order a first talk goes.
    return PhysioSteps(
      saving: _saving,
      canSave: !_empty,
      saveEarly: true,
      onSave: _save,
      steps: [
        PhysioStep(
          title: 'What brings them in?',
          children: [
            CruTextField(
              label: 'In their words',
              labelStyle: CruType.headline.tint(context.cru.label),
              controller: _problem,
              hint: 'Right knee pain on the stairs',
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
            ),
            gap,
            Text(
              'Where is it?',
              style: CruType.headline.tint(context.cru.label),
            ),
            const SizedBox(height: CruSpace.s12),
            PlacePicker(
              places: _places,
              onChanged: (l) => setState(() => _places = l),
            ),
          ],
        ),
        PhysioStep(
          title: 'How it began',
          children: [ask(IntakeQuestion.onset), gap, ask(IntakeQuestion.since)],
        ),
        PhysioStep(
          title: 'The pain',
          children: [
            ask(IntakeQuestion.feels),
            gap,
            ask(IntakeQuestion.timing),
          ],
        ),
        PhysioStep(
          title: 'What changes it',
          children: [
            ask(IntakeQuestion.worse),
            gap,
            ask(IntakeQuestion.better),
          ],
        ),
        PhysioStep(
          title: 'Until now',
          children: [ask(IntakeQuestion.past), gap, ask(IntakeQuestion.work)],
        ),
        PhysioStep(
          // The goal lives with the goals; it is only asked for a new problem.
          title: widget.existing == null ? 'Getting back to it' : 'Daily life',
          children: [
            CruTextField(
              label: 'What can they not do now?',
              controller: _limits,
              optional: true,
              hint: 'Kneel, climb stairs, lift the child',
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
            ),
            if (widget.existing == null) ...[
              const SizedBox(height: CruSpace.s20),
              CruTextField(
                label: 'What do they want to get back to?',
                controller: _goal,
                optional: true,
                help: 'Added to their goals',
                textCapitalization: TextCapitalization.sentences,
              ),
            ],
          ],
        ),
      ],
    );
  }
}
