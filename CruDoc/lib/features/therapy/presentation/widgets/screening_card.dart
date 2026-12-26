import 'dart:convert';

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_dialogs.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/refer_level.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/domain/red_flag_referral.dart';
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
///
/// How urgent it is shows once the rules are [signed]; until then every red
/// flag says the same.
Widget? physioFlagBanner(
  BuildContext context,
  PhysioScreening screening, {
  required VoidCallback onOpen,
  VoidCallback? onRefer,
  bool? spinePain,
  bool? signed,
}) {
  if (!screening.hasRed && !screening.hasYellow) return null;
  final c = context.cru;
  final red = screening.presentOf(FlagKind.red);
  final yellow = screening.presentOf(FlagKind.yellow);
  final hasRed = red.isNotEmpty;
  final level = hasRed && (signed ?? kReferRulesApproval != null)
      ? screening.advice(spinePain: spinePain)
      : null;
  // A flag no rule knows keeps the old message.
  final advice = level?.level == null ? null : level;
  // One mild flag on its own is a note, not an alarm.
  final isRed = hasRed && advice?.level != ReferLevel.note;
  final found = hasRed ? red : yellow;
  return CruCard(
    semanticLabel: hasRed ? 'Red flags present' : 'Yellow flags present',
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
                advice?.title ??
                    (hasRed
                        ? 'Red flag: refer before treating'
                        : 'Yellow flags noted'),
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
              if (advice != null)
                Text(
                  advice.reasons.first.says,
                  style: CruType.subhead.tint(c.label2),
                ),
              // Both kinds found: the red ones are named above, so say the
              // rest is there rather than hiding it.
              if (hasRed && yellow.isNotEmpty)
                Text(
                  'Also ${yellow.length} yellow flag'
                  '${yellow.length == 1 ? '' : 's'}',
                  style: CruType.caption.tabular.tint(c.label3),
                ),
              if (isRed && onRefer != null) ...[
                const SizedBox(height: CruSpace.s4),
                CruLink(label: 'Write referral', onPressed: onRefer),
              ],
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
    final intake = ref.watch(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioIntake,
      )),
    );
    final screening = screeningOf(recs.value ?? const <DentalRecord>[]);
    final story = firstAssessments(intake.value ?? const <DentalRecord>[])
        .firstOrNull;
    final banner = physioFlagBanner(
      context,
      screening,
      spinePain: story?.spinal,
      onRefer: ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit))
          ? () => showDialog<void>(
              context: context,
              builder: (_) => ReferralEditDialog(
                initialPatient: patient,
                draft: redFlagReferral(screening, story: story),
              ),
            )
          : null,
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
    ScreeningForm(patient: patient, existing: existing),
    tone: PhysioTone.attention,
  );
}

/// The red flags, then the yellow ones, each answered No or Yes.
class ScreeningForm extends ConsumerStatefulWidget {
  const ScreeningForm({
    super.key,
    required this.patient,
    required this.existing,
    this.only,
  });

  final Patient patient;
  final PhysioScreening existing;

  /// The flags to ask about; the rest were answered before. Null is all.
  final Set<String>? only;

  @override
  ConsumerState<ScreeningForm> createState() => _ScreeningFormState();
}

class _ScreeningFormState extends ConsumerState<ScreeningForm> {
  late final Map<String, FlagAnswer> _answers = {...widget.existing.answers};
  late final TextEditingController _note = TextEditingController(
    text: widget.existing.note,
  );
  bool _saving = false;

  /// What was saved last: a second save changes it, never adds another.
  late DentalRecord? _record = widget.existing.record;
  late String _saved = _now;

  /// The answers as they stand, to tell whether anything was changed.
  String get _now => jsonEncode(
    PhysioScreening.toData(answers: _answers, note: _note.text.trim()),
  );

  bool get _any =>
      _answers.values.any((a) => a != FlagAnswer.notAsked) ||
      _note.text.trim().isNotEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _saved;
    PhysioTalkScope.maybeOf(context)?.keep = () async {
      if (_now != _saved) await _write();
    };
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _write() async {
    final now = _now;
    final data = PhysioScreening.toData(
      answers: _answers,
      note: _note.text.trim(),
    );
    final r = _record =
        _record?.copyWith(data: data) ??
        DentalRecord.create(widget.patient.id, RecKind.physioScreening, data);
    await recordSaver(ref)(r);
    _saved = now;
  }

  Future<void> _save() async {
    final talk = PhysioTalkScope.maybeOf(context) != null;
    // In a talk every page can be passed; nothing is written for that.
    if (talk && !_any && _record == null) return physioFormDone(context);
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

  bool _asked(PhysioFlag f) =>
      (_answers[f.id] ?? FlagAnswer.notAsked) != FlagAnswer.notAsked;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final talk = PhysioTalkScope.maybeOf(context) != null;
    List<PhysioFlag> ask(FlagKind kind) => [
      for (final f in physioFlagsOf(kind))
        if (widget.only?.contains(f.id) ?? true) f,
    ];

    PhysioStep page(FlagKind kind, String title, String line) {
      final flags = ask(kind);
      final left = flags.where((f) => !_asked(f)).length;
      return PhysioStep(
        next: !talk || left == 0
            ? 'Next'
            : left == flags.length
            ? 'None of these'
            : 'No to the rest',
        // Only in a talk; the sheet's button says Next and answers nothing.
        onNext: !talk
            ? null
            : () => setState(() {
                for (final f in flags) {
                  if (!_asked(f)) _answers[f.id] = FlagAnswer.absent;
                }
              }),
        // The last page can be put off too; the form offers it before that.
        skip: 'Ask the rest later',
        onSkip:
            talk && left > 0 && ask(FlagKind.yellow).isEmpty ||
                talk && left > 0 && kind == FlagKind.yellow
            ? () {}
            : null,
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
        if (ask(FlagKind.red).isNotEmpty)
          page(FlagKind.red, 'Is it safe to treat?', 'A yes means refer first'),
        if (ask(FlagKind.yellow).isNotEmpty)
          page(
            FlagKind.yellow,
            'What could slow recovery?',
            'A yes changes how you treat',
          ),
      ],
    );
  }
}
