import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Intake screening: the red and yellow flags, and the banner a present red
/// flag raises above everything else on the patient's page.
///
/// Red is reserved in CruDoc for allergies and patient safety, which is
/// exactly what a red flag is, so the banner uses it. Yellow flags change how
/// care is given rather than whether it is safe, so they get amber and never
/// the alarm.

/// The banner for a patient whose screening found something, or null when
/// there is nothing to say. Shown above the patient's cards, not among them.
Widget? physioFlagBanner(
  BuildContext context,
  PhysioScreening screening, {
  required VoidCallback onOpen,
}) {
  if (!screening.hasRed && !screening.hasYellow) return null;
  final c = context.cru;
  final red = screening.presentOf(FlagKind.red);
  final yellow = screening.presentOf(FlagKind.yellow);
  final isRed = red.isNotEmpty;
  final found = isRed ? red : yellow;
  return CruCard(
    semanticLabel: isRed ? 'Red flags present' : 'Yellow flags present',
    padding: const EdgeInsets.symmetric(
      horizontal: CruSpace.s16,
      vertical: CruSpace.s12,
    ),
    child: Row(
      children: [
        CruIconTile(
          icon: CruIcons.warning,
          tone: isRed ? CruTileTone.red : CruTileTone.amber,
        ),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isRed
                    ? 'Red flag: refer before treating'
                    : 'Yellow flags noted',
                style: CruType.callout.w600.tint(
                  isRed ? c.redText : c.amberText,
                ),
              ),
              Text(
                [for (final f in found) f.label].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.tint(c.label2),
              ),
              // Both kinds found: the red ones are named above, so say the
              // rest is there rather than hiding it.
              if (isRed && yellow.isNotEmpty)
                Text(
                  'Also ${yellow.length} yellow flag'
                  '${yellow.length == 1 ? '' : 's'}',
                  style: CruType.caption.tabular.tint(c.label3),
                ),
            ],
          ),
        ),
        CruCapsuleButton(label: 'Review', onPressed: onOpen),
      ],
    ),
  );
}

/// The banner in place, reading the patient's screening itself.
///
/// Takes no room at all when there is nothing to warn about, so it can sit
/// unconditionally at the top of the physiotherapy page.
class ScreeningBanner extends ConsumerWidget {
  const ScreeningBanner({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioScreening,
      )),
    );
    final banner = physioFlagBanner(
      context,
      screeningOf(recs.value ?? const <DentalRecord>[]),
      onOpen: () => showScreeningSheet(context, ref, patient),
    );
    if (banner == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.cardGap),
      child: banner,
    );
  }
}

/// The checklist. Each flag is asked and answered, and "not asked" stays
/// visible until it is: a half-finished screening must look half-finished.
Future<void> showScreeningSheet(
  BuildContext context,
  WidgetRef ref,
  Patient patient,
) async {
  final recs = await ref.read(
    patientRecordsProvider((
      patientId: patient.id,
      kind: RecKind.physioScreening,
    )).future,
  );
  if (!context.mounted) return;
  final existing = screeningOf(recs);
  await showPhysioForm<void>(
    context,
    _ScreeningSheet(patient: patient, existing: existing),
    tone: PhysioTone.safety,
  );
}

class _ScreeningSheet extends ConsumerStatefulWidget {
  const _ScreeningSheet({required this.patient, required this.existing});

  final Patient patient;
  final PhysioScreening existing;

  @override
  ConsumerState<_ScreeningSheet> createState() => _ScreeningSheetState();
}

class _ScreeningSheetState extends ConsumerState<_ScreeningSheet> {
  late final Map<String, FlagAnswer> _answers = {...widget.existing.answers};
  late final TextEditingController _note = TextEditingController(
    text: widget.existing.note,
  );
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final data = PhysioScreening.toData(
      answers: _answers,
      note: _note.text.trim(),
    );
    final old = widget.existing.record;
    await saveDentalRecord(
      ref,
      old != null
          ? old.copyWith(data: data)
          : DentalRecord.create(
              widget.patient.id,
              RecKind.physioScreening,
              data,
            ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;

    PhysioStep page(FlagKind kind, String title, String line) {
      final flags = physioFlagsOf(kind).toList();
      final left = [
        for (final f in flags)
          if (_answers[f.id] == null || _answers[f.id] == FlagAnswer.notAsked)
            f,
      ].length;
      return PhysioStep(
        title: title,
        // Left blank is "not asked", never "no": say how many still are.
        line: left == 0 || left == flags.length ? line : '$left not asked yet',
        children: [
          ...physioRows([
            for (final f in flags)
              PhysioYesNoRow(
                label: f.label,
                line: f.why,
                yes: kind == FlagKind.red ? c.redText : c.amberText,
                value: switch (_answers[f.id]) {
                  FlagAnswer.present => true,
                  FlagAnswer.absent => false,
                  _ => null,
                },
                onChanged: (v) => setState(() {
                  if (v == null) {
                    _answers.remove(f.id);
                  } else {
                    _answers[f.id] = v ? FlagAnswer.present : FlagAnswer.absent;
                  }
                }),
              ),
          ]),
          if (kind == FlagKind.yellow) ...[
            const SizedBox(height: CruSpace.s16),
            CruTextField(
              label: 'Note',
              controller: _note,
              optional: true,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
            ),
          ],
        ],
      );
    }

    return PhysioSteps(
      saving: _saving,
      saveEarly: true,
      canSave: _answers.isNotEmpty || widget.existing.started,
      onSave: _save,
      steps: [
        page(FlagKind.red, 'Is it safe to treat?', 'A yes means refer first'),
        page(
          FlagKind.yellow,
          'What could slow recovery?',
          'A yes changes how you treat',
        ),
      ],
    );
  }
}
