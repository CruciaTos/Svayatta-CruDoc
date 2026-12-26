import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/opinion.dart';
import 'package:doctor_management_app/features/therapy/data/opinion_summary.dart';
import 'package:doctor_management_app/features/therapy/presentation/special_tests_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The physio's opinion on the problem the patient has now, and until it is
/// written, what the findings could fit and why.
class OpinionSheet extends ConsumerStatefulWidget {
  const OpinionSheet({super.key, required this.patient});

  final Patient patient;

  @override
  ConsumerState<OpinionSheet> createState() => _OpinionSheetState();
}

class _OpinionSheetState extends ConsumerState<OpinionSheet> {
  bool _more = false;
  bool _drafting = false;
  String? _draftError;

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
      photos: _of(RecKind.physioPhotoSet),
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
    Future<void> write([OpinionSuggestion? from, String? draft]) async {
      final next = await showPhysioForm<String>(
        context,
        _OpinionForm(
          text:
              draft ??
              (from == null
                  ? text
                  : '${from.pattern.name}. ${from.reasons}.'),
          drafted: draft != null,
        ),
        tone: PhysioTone.treatment,
      );
      if (next == null) return;
      await save({'text': next, 'patternId': from?.pattern.id ?? ''});
      if (mounted) setState(() => _more = false);
    }

    // The rules above decided; this only puts it into sentences.
    Future<void> draft() async {
      setState(() {
        _drafting = true;
        _draftError = null;
      });
      String? written;
      String? error;
      try {
        written = await OpinionSummaryService().write(
          facts,
          all,
          names: [widget.patient.fullName],
        );
      } on AiConsentRequired catch (e) {
        error = '$e';
      } on FormatException {
        error = "The AI's draft added something you didn't record, so it was "
            'not used. Try again, or write your own.';
      } catch (e) {
        debugPrint('opinion draft failed: $e');
        error = "Couldn't reach the AI. Check the connection.";
      }
      if (!mounted) return;
      setState(() {
        _drafting = false;
        _draftError = error;
      });
      if (written != null) await write(null, written);
    }

    return PhysioFormSheet(
      title: 'Your opinion',
      line: text.isEmpty && all.isNotEmpty
          ? 'What the findings could fit'
          : null,
      action: !canEdit
          ? null
          : text.isEmpty
          ? 'Write my own'
          : 'Change',
      onAction: write,
      children: [
        if (refer.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: CruSpace.s16),
            child: Text(
              'Rule out first: ${refer.join(', ')}',
              style: CruType.row.tint(c.redText),
            ),
          ),
        if (text.isNotEmpty) ...[
          Text(text, style: CruType.body.tint(c.label)),
          if (all.isNotEmpty && !_more)
            Align(
              alignment: Alignment.centerLeft,
              child: CruLink(
                label: 'See what else could fit',
                onPressed: () => setState(() => _more = true),
              ),
            ),
        ] else if (all.isEmpty)
          Text(
            'Suggestions come from the assessment and the tests.',
            style: CruType.body.tint(c.label2),
          ),
        if (canEdit && text.isEmpty && all.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: CruCapsuleButton(
              label: _drafting ? 'Writing…' : 'Draft with AI',
              semanticLabel: 'Draft a summary of these findings with AI',
              icon: CruIcons.sparkle,
              onPressed: _drafting ? null : draft,
            ),
          ),
          if (_draftError != null)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: Text(
                _draftError!,
                style: CruType.callout.tint(c.amberText),
              ),
            ),
        ],
        ...physioRows([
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
        ]),
      ],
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.pattern.name, style: CruType.headline.tint(c.label)),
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
                  PhysioChip(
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
  const _OpinionForm({required this.text, this.drafted = false});

  final String text;

  /// Written by the AI: said so above it.
  final bool drafted;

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
      if (widget.drafted)
        Padding(
          padding: const EdgeInsets.only(bottom: CruSpace.s12),
          child: Text(
            'Drafted by AI from what you recorded. Check it and change it '
            'before you save.',
            style: CruType.callout.tint(context.cru.ai),
          ),
        ),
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
