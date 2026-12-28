import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/heard_flags.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the patient may have said about a red flag, each to be answered yes
/// or no. A yes goes into the safety check; a no only stays with the note.
class HeardFlagsCard extends ConsumerStatefulWidget {
  const HeardFlagsCard({
    super.key,
    required this.patientId,
    required this.heard,
    required this.onAnswered,
    this.enabled = true,
  });

  final String patientId;
  final List<HeardFlag> heard;

  /// Keeps the answers with the note. Throws when that fails.
  final Future<void> Function(List<HeardFlag> heard) onAnswered;

  /// Whether this person may answer.
  final bool enabled;

  @override
  ConsumerState<HeardFlagsCard> createState() => _HeardFlagsCardState();
}

class _HeardFlagsCardState extends ConsumerState<HeardFlagsCard> {
  bool _saving = false;

  Future<void> _answer(HeardFlag h, bool yes) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      // The screening first: a yes must not be lost with the note.
      if (yes) await _screen(h.id);
      await widget.onAnswered([
        for (final x in widget.heard) x.id == h.id ? x.answered(yes) : x,
      ]);
    } catch (_) {
      if (mounted) recToast(context, 'Could not save. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _screen(String id) async {
    final key = (patientId: widget.patientId, kind: RecKind.physioScreening);
    // Read again: it may have been filled in since.
    ref.invalidate(patientRecordsProvider(key));
    final now = screeningOf(await ref.read(patientRecordsProvider(key).future));
    if (now.answerFor(id) == FlagAnswer.present || !mounted) return;
    final data = PhysioScreening.toData(
      answers: {...now.answers, id: FlagAnswer.present},
      note: now.note,
    );
    await saveDentalRecord(
      ref,
      now.record?.copyWith(data: data) ??
          DentalRecord.create(widget.patientId, RecKind.physioScreening, data),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final open = widget.heard.where((h) => h.answer == null).length;
    return CruCard(
      semanticLabel: 'Questions about safety',
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            open == 0 ? 'Checked with the patient' : 'Check with the patient',
            style: CruType.callout.w600.tint(open == 0 ? c.label : c.amberText),
          ),
          for (final h in widget.heard) ...[
            const SizedBox(height: CruSpace.s12),
            Text(
              h.words.isEmpty
                  ? 'The words were not found in the transcript. Ask again.'
                  : 'Patient said “${h.words}”',
              style: CruType.subhead.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${h.flag?.label ?? h.id}?',
                    style: CruType.body.tint(c.label),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                if (h.answer case final yes?)
                  Text(
                    yes ? 'Yes' : 'No',
                    style: CruType.callout.w600.tint(
                      yes ? c.redText : c.label2,
                    ),
                  )
                else if (widget.enabled) ...[
                  CruCapsuleButton(
                    label: 'Yes',
                    semanticLabel: 'Yes, ${h.flag?.label}',
                    onPressed: _saving ? null : () => _answer(h, true),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  CruCapsuleButton(
                    label: 'No',
                    semanticLabel: 'No, ${h.flag?.label}',
                    onPressed: _saving ? null : () => _answer(h, false),
                  ),
                ] else
                  Text(
                    'Not answered',
                    style: CruType.subhead.tint(c.amberText),
                  ),
              ],
            ),
          ],
          const SizedBox(height: CruSpace.s12),
          Text(
            'The AI can miss things. The safety check still has to be asked.',
            style: CruType.caption.tint(c.label2),
          ),
        ],
      ),
    );
  }
}
