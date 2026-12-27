import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Asks which tooth and what was found: for a box just drawn, or to correct
/// [finding]. Null when closed.
Future<RadAiFinding?> askRadFinding(
  BuildContext context,
  RadAiFinding finding, {
  bool isNew = false,
}) => showDialog<RadAiFinding>(
  context: context,
  builder: (_) => RadFindingDialog(finding: finding, isNew: isNew),
);

class RadFindingDialog extends ConsumerStatefulWidget {
  const RadFindingDialog({
    super.key,
    required this.finding,
    this.isNew = false,
  });

  final RadAiFinding finding;
  final bool isNew;

  @override
  ConsumerState<RadFindingDialog> createState() => _RadFindingDialogState();
}

class _RadFindingDialogState extends ConsumerState<RadFindingDialog> {
  late String _tooth = widget.finding.tooth;
  late RadAiKind? _kind = widget.isNew ? null : widget.finding.kind;
  late final Set<String> _surfaces = {
    for (final ch in widget.finding.surface.toUpperCase().split(''))
      if ('MODBL'.contains(ch) && ch.isNotEmpty) ch,
  };
  late final _note = TextEditingController(text: widget.finding.label);
  late String _depth = widget.finding.decayDepth;
  late String _grade = widget.finding.boneGrade;
  late String _shape = widget.finding.boneShape;
  late bool _milk = DentalChart.isPrimary(_tooth);
  String? _notice;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final kind = _kind;
    if (kind == null) {
      setState(() => _notice = 'Pick what you see.');
      return;
    }
    // The old words named the old finding.
    final note = _note.text.trim();
    final stale =
        !widget.isNew &&
        kind != widget.finding.kind &&
        note == widget.finding.label.trim();
    Navigator.of(context).pop(
      widget.finding.copyWith(
        kind: kind,
        tooth: _tooth,
        label: stale ? '' : note,
        surface: _onSurfaces(kind)
            ? [
                for (final s in ['M', 'O', 'D', 'B', 'L'])
                  if (_surfaces.contains(s)) s,
              ].join()
            : '',
        // A detail of another kind of finding is not carried over.
        decayDepth: _onSurfaces(kind) ? _depth : '',
        boneGrade: kind == RadAiKind.boneLoss ? _grade : '',
        boneShape: kind == RadAiKind.boneLoss ? _shape : '',
      ),
    );
  }

  /// One optional pick; tapping it again takes it back.
  Widget _pick<T extends Enum>(
    String title,
    List<T> values,
    String Function(T v) label,
    String chosen,
    ValueChanged<String> onPick,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(title),
      Wrap(
        spacing: CruSpace.s8,
        runSpacing: CruSpace.s8,
        children: [
          for (final v in values)
            DentalChoiceChip(
              label: label(v),
              selected: v.name == chosen,
              onTap: () =>
                  setState(() => onPick(v.name == chosen ? '' : v.name)),
            ),
        ],
      ),
    ],
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: CruSpace.s16, bottom: CruSpace.s8),
    child: Text(text, style: CruType.groupLabel.tint(context.cru.label3)),
  );

  /// The buttons read as the clinic numbers teeth; the saved id stays FDI.
  Widget _teeth(List<String> teeth, ToothNumbering numbering) => LayoutBuilder(
    builder: (context, box) {
      // Both halves of the jaw on one line where there is room, else a line
      // each, so a tooth is always where the dentist expects it.
      final half = teeth.length ~/ 2;
      final oneLine = box.maxWidth >= 560;
      Widget row(List<String> part) => Row(
        children: [
          for (final t in part)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(CruSpace.s2),
                child: _ToothButton(
                  label: toothLabel(t, numbering),
                  selected: t == _tooth,
                  // Tapped again: no tooth.
                  onTap: () => setState(() => _tooth = t == _tooth ? '' : t),
                ),
              ),
            ),
        ],
      );
      return oneLine
          ? row(teeth)
          : Column(
              children: [row(teeth.sublist(0, half)), row(teeth.sublist(half))],
            );
    },
  );

  @override
  Widget build(BuildContext context) {
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    return CruFormDialog(
      title: widget.isNew ? 'What did you find?' : 'Edit finding',
      submitLabel: 'Save',
      notice: _notice,
      onSubmit: _save,
      width: CruSize.formDialog - 120,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tooth',
                  style: CruType.groupLabel.tint(context.cru.label3),
                ),
              ),
              CruSegmentedControl<bool>(
                semanticLabel: 'Dentition',
                segments: const [
                  CruSegment(false, 'Permanent'),
                  CruSegment(true, 'Milk teeth'),
                ],
                selected: _milk,
                onChanged: (v) => setState(() => _milk = v),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s8),
          _teeth(
            _milk ? DentalChart.childUpper : DentalChart.adultUpper,
            numbering,
          ),
          const SizedBox(height: CruSpace.s4),
          _teeth(
            _milk ? DentalChart.childLower : DentalChart.adultLower,
            numbering,
          ),
          for (final (g, area) in [
            for (final a in RadArea.values) (RadToothGroup.problem, a),
            (RadToothGroup.treated, null),
            (RadToothGroup.missing, null),
          ]) ...[
            _label(area == null ? g.label : '${g.label}: ${area.label}'),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                for (final k in RadAiKind.known)
                  if (k.group == g && (area == null || k.area == area))
                    DentalChoiceChip(
                      label: k.label,
                      selected: k == _kind,
                      onTap: () => setState(() {
                        _kind = k;
                        _notice = null;
                      }),
                    ),
              ],
            ),
          ],
          if (_onSurfaces(_kind)) ...[
            _label('Surfaces'),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                for (final (letter, name) in const [
                  ('M', 'Mesial'),
                  ('O', 'Occlusal'),
                  ('D', 'Distal'),
                  ('B', 'Buccal'),
                  ('L', 'Lingual'),
                ])
                  DentalChoiceChip(
                    label: name,
                    selected: _surfaces.contains(letter),
                    onTap: () => setState(
                      () => _surfaces.remove(letter) || _surfaces.add(letter),
                    ),
                  ),
              ],
            ),
          ],
          if (_onSurfaces(_kind))
            _pick(
              'Decay depth (optional)',
              RadDecayDepth.values,
              (d) => d.label,
              _depth,
              (v) => _depth = v,
            ),
          if (_kind == RadAiKind.boneLoss) ...[
            _pick(
              'Bone loss grade (optional)',
              RadBoneGrade.values,
              (g) => g.label,
              _grade,
              (v) => _grade = v,
            ),
            _pick(
              'Shape (optional)',
              RadBoneShape.values,
              (s) => s.label,
              _shape,
              (v) => _shape = v,
            ),
          ],
          const SizedBox(height: CruSpace.s16),
          CruTextField(
            label: 'Note',
            controller: _note,
            optional: true,
            showValid: false,
            textCapitalization: TextCapitalization.sentences,
          ),
        ],
      ),
    );
  }
}

class _ToothButton extends StatelessWidget {
  const _ToothButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: 'Tooth $label',
        builder: (context, hovered) => Container(
          height: CruSize.squareButton,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? c.chosenFill
                : hovered
                ? cruHoverShade(c.inset, c)
                : c.inset,
            shape: cruShape(CruRadius.iconTile),
          ),
          child: Text(
            label,
            style: CruType.caption.w600.tabular.tint(
              selected ? c.chosenText : c.label,
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether a finding of this kind sits on certain surfaces of its tooth.
bool _onSurfaces(RadAiKind? k) =>
    k == RadAiKind.caries || k == RadAiKind.secondaryCaries;
