import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/neuro_screen.dart';
import 'package:doctor_management_app/features/therapy/domain/neuro_screen_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The latest screen of each region: a patient may have both limbs screened,
/// and the newer one must not hide the other.
Map<NeuroRegion, NeuroScreen> latestNeuro(Iterable<DentalRecord> records) {
  final latest = <NeuroRegion, NeuroScreen>{};
  for (final s in neuroScreens(records)) {
    latest.putIfAbsent(s.region, () => s);
  }
  return latest;
}

/// The neurological screens done, and what each points at.
///
/// Amber, never red, when something points above the nerve root. Red in
/// CruDoc belongs to allergies and the red-flag banner, and a screen finding
/// is a reason to refer rather than a reason to stop everything on the spot
/// — the actual stop-now questions live in the screening module.
class NeuroSheet extends ConsumerWidget {
  const NeuroSheet({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = latestNeuro(
      ref
              .watch(
                patientRecordsProvider((
                  patientId: patient.id,
                  kind: RecKind.physioNeuroScreen,
                )),
              )
              .value ??
          const [],
    );
    return PhysioFormSheet(
      title: 'Neuro screen',
      action: 'Screen again',
      onAction: () => pickNeuroRegion(context, ref, patient),
      children: physioRows([
        for (final region in NeuroRegion.values)
          if (latest[region] case final s?)
            PhysioLinkRow(
              label: region.label,
              line: neuroScreenSummary(s),
              lineColor: s.hasUpperMotorConcern ? context.cru.amberText : null,
              value: DentalFormat.date(s.date),
              onTap: () =>
                  showNeuroScreenSheet(context, ref, patient, region, s),
            ),
      ]),
    );
  }
}

/// Choose which limb to screen.
Future<void> pickNeuroRegion(
  BuildContext context,
  WidgetRef ref,
  Patient patient,
) async {
  final region = await showPhysioForm<NeuroRegion>(
    context,
    Builder(
      builder: (ctx) => PhysioFormSheet(
        title: 'Which limb?',
        children: physioRows([
          for (final r in NeuroRegion.values)
            PhysioLinkRow(
              label: r.label,
              line: '${r.subtitle}, ${neuroLevelsOf(r).length} levels',
              onTap: () => Navigator.of(ctx).pop(r),
            ),
        ]),
      ),
    ),
    tone: PhysioTone.nerves,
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
) => showPhysioForm<void>(
  context,
  _NeuroSheet(patient: patient, region: region, existing: existing),
  tone: PhysioTone.nerves,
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

    return PhysioFormSheet(
      title: '${widget.region.label} neuro screen',
      line: 'Leave what you did not test blank',
      pinned: CruSegmentedControl<NeuroSide>(
        expand: true,
        segments: const [
          CruSegment(NeuroSide.left, 'Left'),
          CruSegment(NeuroSide.right, 'Right'),
        ],
        selected: _side,
        onChanged: (s) => setState(() => _side = s),
      ),
      action: _saving ? 'Saving…' : 'Save',
      onAction: _saving ? null : _save,
      children: [
        ...physioRows([
          for (final level in levels)
            _LevelBlock(
              level: level,
              finding: _of(level.id),
              onChanged: (f) => _set(level.id, f),
            ),
        ]),
        const SizedBox(height: CruSpace.s24),
        Text(
          'Signs above the nerve root',
          style: CruType.headline.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s4),
        Text(
          'On either side. One of these changes the plan. Bladder, bowel and '
          'saddle numbness are asked in the screening.',
          style: CruType.caption.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s8),
        ...physioRows([
          for (final sign in kUpperMotorSigns)
            PhysioCheckRow(
              label: sign.label,
              line: sign.how,
              selected: _signs.contains(sign.id),
              onTap: () => setState(() {
                if (!_signs.remove(sign.id)) _signs.add(sign.id);
              }),
            ),
        ]),
        const SizedBox(height: CruSpace.s16),
        CruTextField(
          label: 'Note',
          controller: _note,
          hint: 'Anything that affected the testing',
          optional: true,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
        ),
        if (preview.started) ...[
          const SizedBox(height: CruSpace.s16),
          Text(
            neuroScreenSummary(preview),
            style: CruType.callout.w600.tint(
              preview.hasUpperMotorConcern ? c.amberText : c.label,
            ),
          ),
        ],
      ],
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
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(level.label, style: CruType.headline.tabular.tint(c.label)),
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
                child: Text('Power', style: CruType.caption.tint(c.label2)),
              ),
              Expanded(
                child: Wrap(
                  spacing: CruSpace.s6,
                  runSpacing: CruSpace.s6,
                  children: [
                    for (var g = 5; g >= 0; g--)
                      PhysioChip(
                        label: '$g',
                        selected: finding.power == g,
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
          Text(level.sensationArea, style: CruType.caption.tint(c.label2)),
          const SizedBox(height: CruSpace.s4),
          Wrap(
            spacing: CruSpace.s6,
            runSpacing: CruSpace.s6,
            children: [
              for (final r in SensationResult.values)
                if (r != SensationResult.notTested)
                  PhysioChip(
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
              style: CruType.caption.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s4),
            Wrap(
              spacing: CruSpace.s6,
              runSpacing: CruSpace.s6,
              children: [
                for (final r in ReflexResult.values)
                  if (r != ReflexResult.notTested)
                    PhysioChip(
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
