import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/neuro_screen.dart';
import 'package:doctor_management_app/features/therapy/domain/neuro_screen_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Patient Details card: the neurological screen, and what it points at.
///
/// Amber, never red, when something points above the nerve root. Red in
/// CruDoc belongs to allergies and the red-flag banner, and a screen finding
/// is a reason to refer rather than a reason to stop everything on the spot
/// — the actual stop-now questions live in the screening module.
class NeuroScreenCard extends ConsumerWidget {
  const NeuroScreenCard({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioNeuroScreen,
      )),
    );
    final screens = neuroScreens(recs.value ?? const <DentalRecord>[]);

    // The latest screen of each region: a patient may have both limbs
    // screened, and the newer one must not hide the other.
    final latest = <NeuroRegion, NeuroScreen>{};
    for (final s in screens) {
      latest.putIfAbsent(s.region, () => s);
    }
    final concern = latest.values.any((s) => s.hasUpperMotorConcern);

    return CruCard(
      semanticLabel: 'Neurological screen',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CruIconTile(
                icon: CruIcons.scan,
                tone: concern ? CruTileTone.amber : CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Neuro screen',
                      style: CruType.headline.w600.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      latest.isEmpty
                          ? 'Power, sensation and reflexes by level'
                          : '${latest.length} region'
                                '${latest.length == 1 ? '' : 's'} screened',
                      style: CruType.caption.tabular.tint(c.label2),
                    ),
                  ],
                ),
              ),
              CruCapsuleButton(
                label: latest.isEmpty ? 'Screen' : '+ Screen',
                icon: latest.isEmpty ? CruIcons.plus : null,
                onPressed: () => pickNeuroRegion(context, ref, patient),
              ),
            ],
          ),
          for (final region in NeuroRegion.values)
            if (latest[region] case final s?)
              InkWell(
                borderRadius: BorderRadius.circular(CruRadius.control),
                onTap: () =>
                    showNeuroScreenSheet(context, ref, patient, region, s),
                child: Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              region.label,
                              style: CruType.body.w600.tint(c.label),
                            ),
                            Text(
                              neuroScreenSummary(s),
                              style: CruType.caption.tint(
                                s.hasUpperMotorConcern ? c.amberText : c.label2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      Text(
                        DentalFormat.date(s.date),
                        style: CruType.caption.tabular.tint(c.label3),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Choose which limb to screen.
Future<void> pickNeuroRegion(
  BuildContext context,
  WidgetRef ref,
  Patient patient,
) async {
  final region = await showModalBottomSheet<NeuroRegion>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final c = ctx.cru;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s16,
            0,
            CruSpace.s16,
            CruSpace.s16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Which limb?', style: CruType.headline.tint(c.label)),
              const SizedBox(height: CruSpace.s16),
              for (final r in NeuroRegion.values)
                InkWell(
                  borderRadius: BorderRadius.circular(CruRadius.control),
                  onTap: () => Navigator.of(ctx).pop(r),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.label, style: CruType.body.w600.tint(c.label)),
                        Text(
                          '${r.subtitle} · '
                          '${neuroLevelsOf(r).length} levels',
                          style: CruType.caption.tint(c.label2),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (region == null || !context.mounted) return;
  await showNeuroScreenSheet(context, ref, patient, region, null);
}

/// Record or revise a screen of one region.
Future<void> showNeuroScreenSheet(
  BuildContext context,
  WidgetRef ref,
  Patient patient,
  NeuroRegion region,
  NeuroScreen? existing,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      _NeuroSheet(patient: patient, region: region, existing: existing),
);

class _NeuroSheet extends ConsumerStatefulWidget {
  const _NeuroSheet({
    required this.patient,
    required this.region,
    required this.existing,
  });

  final Patient patient;
  final NeuroRegion region;
  final NeuroScreen? existing;

  @override
  ConsumerState<_NeuroSheet> createState() => _NeuroSheetState();
}

class _NeuroSheetState extends ConsumerState<_NeuroSheet> {
  /// Keyed by `levelId|side`.
  final Map<String, NeuroLevelFinding> _findings = {};
  late final Set<String> _signs = {...?widget.existing?.upperMotorSigns};
  late final TextEditingController _note = TextEditingController(
    text: widget.existing?.note ?? '',
  );
  bool _saving = false;

  /// Which side is being entered. A screen is done one side at a time, and
  /// showing both at once doubles the form for no gain.
  NeuroSide _side = NeuroSide.right;

  String _key(String levelId, NeuroSide side) => '$levelId|${side.name}';

  @override
  void initState() {
    super.initState();
    for (final f in widget.existing?.findings ?? const <NeuroLevelFinding>[]) {
      _findings[_key(f.levelId, f.side)] = f;
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  NeuroLevelFinding _of(String levelId) =>
      _findings[_key(levelId, _side)] ??
      NeuroLevelFinding(levelId: levelId, side: _side);

  void _set(String levelId, NeuroLevelFinding f) =>
      setState(() => _findings[_key(levelId, _side)] = f);

  Future<void> _save() async {
    setState(() => _saving = true);
    final data = NeuroScreen.toData(
      region: widget.region,
      findings: _findings.values.toList(),
      upperMotorSigns: _signs,
      note: _note.text.trim(),
    );
    final old = widget.existing;
    await saveDentalRecord(
      ref,
      old != null
          ? old.record.copyWith(data: data)
          : DentalRecord.create(
              widget.patient.id,
              RecKind.physioNeuroScreen,
              data,
            ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final levels = neuroLevelsOf(widget.region);

    // What this would conclude if saved now, so the physio sees it before
    // it becomes a line on the card.
    final preview = NeuroScreen(
      region: widget.region,
      findings: _findings.values.toList(),
      upperMotorSigns: _signs,
      note: '',
      record: DentalRecord.create(
        widget.patient.id,
        RecKind.physioNeuroScreen,
        const {},
      ),
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s16,
          0,
          CruSpace.s16,
          CruSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.region.label} neuro screen',
              style: CruType.headline.tint(c.label),
            ),
            const SizedBox(height: CruSpace.s4),
            Text(
              'Leave anything you did not test blank. Not tested and normal '
              'are different answers.',
              style: CruType.caption.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s12),
            CruSegmentedControl<NeuroSide>(
              segments: const [
                CruSegment(NeuroSide.left, 'Left'),
                CruSegment(NeuroSide.right, 'Right'),
              ],
              selected: _side,
              onChanged: (s) => setState(() => _side = s),
            ),
            const SizedBox(height: CruSpace.s16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final level in levels)
                      _LevelBlock(
                        level: level,
                        finding: _of(level.id),
                        onChanged: (f) => _set(level.id, f),
                      ),
                    const SizedBox(height: CruSpace.s8),
                    Text(
                      'SIGNS ABOVE THE NERVE ROOT',
                      style: CruType.groupLabel.tint(c.label2),
                    ),
                    const SizedBox(height: CruSpace.s4),
                    Text(
                      'Present on either side. One of these changes the '
                      'plan whatever the levels showed.',
                      style: CruType.caption.tint(c.label3),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    for (final sign in kUpperMotorSigns)
                      Padding(
                        padding: const EdgeInsets.only(bottom: CruSpace.s8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            CruRadius.control,
                          ),
                          onTap: () => setState(() {
                            if (!_signs.remove(sign.id)) _signs.add(sign.id);
                          }),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _signs.contains(sign.id)
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                size: 20,
                                color: _signs.contains(sign.id)
                                    ? c.amberText
                                    : c.label3,
                              ),
                              const SizedBox(width: CruSpace.s8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sign.label,
                                      style: CruType.callout.tint(c.label),
                                    ),
                                    Text(
                                      sign.how,
                                      style: CruType.caption.tint(c.label3),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: CruSpace.s8),
                    // Said once, pointing at where the stop-now questions
                    // actually live rather than asking them again here.
                    Text(
                      'Bladder or bowel change, saddle numbness, worsening '
                      'weakness and symptoms down both legs are in the red '
                      'and yellow flag screening, not here.',
                      style: CruType.caption.tint(c.label3),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    CruTextField(
                      label: 'Note',
                      controller: _note,
                      hint: 'Anything that affected the testing',
                      optional: true,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.sentences,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s12),
            Container(
              padding: const EdgeInsets.all(CruSpace.s12),
              decoration: BoxDecoration(
                color: preview.hasUpperMotorConcern ? c.amberTint : c.inset,
                borderRadius: BorderRadius.circular(CruRadius.control),
              ),
              child: Text(
                neuroScreenSummary(preview),
                style: CruType.caption.tint(
                  preview.hasUpperMotorConcern ? c.amberText : c.label,
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s12),
            CruButton(
              label: _saving ? 'Saving…' : 'Save screen',
              expand: true,
              onPressed: _saving ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}

/// One level: power, sensation and, where there is one, the reflex.
class _LevelBlock extends StatelessWidget {
  const _LevelBlock({
    required this.level,
    required this.finding,
    required this.onChanged,
  });

  final NeuroLevel level;
  final NeuroLevelFinding finding;
  final ValueChanged<NeuroLevelFinding> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;

    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                level.label,
                style: CruType.callout.w600.tabular.tint(c.label),
              ),
              const SizedBox(width: CruSpace.s8),
              if (finding.isInvolved)
                CruPill(
                  text: 'Two or more',
                  background: c.amberTint,
                  foreground: c.amberText,
                ),
            ],
          ),
          Text(level.muscleTest, style: CruType.caption.tint(c.label2)),
          const SizedBox(height: CruSpace.s8),

          // Power, MRC 0 to 5. No chip selected means not tested.
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text('Power', style: CruType.caption.tint(c.label3)),
              ),
              Expanded(
                child: Wrap(
                  spacing: CruSpace.s6,
                  runSpacing: CruSpace.s6,
                  children: [
                    for (var g = 5; g >= 0; g--)
                      DentalChoiceChip(
                        label: '$g',
                        selected: finding.power == g,
                        tabular: true,
                        onTap: () => onChanged(
                          NeuroLevelFinding(
                            levelId: finding.levelId,
                            side: finding.side,
                            // Tapping the chosen grade again clears it back
                            // to not tested.
                            power: finding.power == g ? null : g,
                            sensation: finding.sensation,
                            reflex: finding.reflex,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s8),

          // Sensation.
          Text(level.sensationArea, style: CruType.caption.tint(c.label3)),
          const SizedBox(height: CruSpace.s4),
          Wrap(
            spacing: CruSpace.s6,
            runSpacing: CruSpace.s6,
            children: [
              for (final r in SensationResult.values)
                if (r != SensationResult.notTested)
                  DentalChoiceChip(
                    label: r.label,
                    selected: finding.sensation == r,
                    onTap: () => onChanged(
                      NeuroLevelFinding(
                        levelId: finding.levelId,
                        side: finding.side,
                        power: finding.power,
                        sensation: finding.sensation == r
                            ? SensationResult.notTested
                            : r,
                        reflex: finding.reflex,
                      ),
                    ),
                  ),
            ],
          ),

          // Reflex, only where the level has one to test.
          if (level.hasReflex) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              '${level.reflex} reflex',
              style: CruType.caption.tint(c.label3),
            ),
            const SizedBox(height: CruSpace.s4),
            Wrap(
              spacing: CruSpace.s6,
              runSpacing: CruSpace.s6,
              children: [
                for (final r in ReflexResult.values)
                  if (r != ReflexResult.notTested)
                    DentalChoiceChip(
                      label: r.label,
                      selected: finding.reflex == r,
                      onTap: () => onChanged(
                        NeuroLevelFinding(
                          levelId: finding.levelId,
                          side: finding.side,
                          power: finding.power,
                          sensation: finding.sensation,
                          reflex: finding.reflex == r
                              ? ReflexResult.notTested
                              : r,
                        ),
                      ),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
