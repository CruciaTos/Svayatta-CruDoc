import 'package:flutter/material.dart' hide Dialog, showDialog;

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/therapy/data/treatment_safety.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Whether a treatment suits this patient, and why not. Red here is a
/// patient-safety alarm: something known stands against it.
class TreatmentSafetyBox extends StatelessWidget {
  const TreatmentSafetyBox({super.key, required this.safety, this.onCheck});

  final TreatmentSafety safety;

  /// Asks what was never asked, offered while there is something.
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s = safety;
    final color = switch (s.level) {
      SafetyLevel.avoid => c.redText,
      SafetyLevel.care => c.amberText,
      _ => c.label2,
    };
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s12),
        decoration: BoxDecoration(
          color: s.level == SafetyLevel.care ? c.amberTint : c.inset,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.level.label, style: CruType.callout.w600.tint(color)),
                  for (final r in s.reasons)
                    Padding(
                      padding: const EdgeInsets.only(top: CruSpace.s4),
                      child: Text(r.text, style: CruType.callout.tint(c.label)),
                    ),
                  if (s.unasked.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: CruSpace.s4),
                      child: Text(
                        'Not asked: '
                        '${[for (final h in s.unasked) h.name].join(', ')}',
                        style: CruType.caption.tint(c.label2),
                      ),
                    ),
                ],
              ),
            ),
            if (s.unasked.isNotEmpty && onCheck != null) ...[
              const SizedBox(width: CruSpace.s8),
              CruCapsuleButton(
                label: 'Check',
                kind: CruCapsuleKind.surface,
                semanticLabel: 'Ask what this treatment needs',
                onPressed: onCheck,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks why a "Do not use" treatment is given all the same. Null when the
/// physio leaves it out.
Future<String?> askSafetyReason(
  BuildContext context, {
  required String treatment,
  required TreatmentSafety safety,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ReasonDialog(treatment: treatment, safety: safety),
);

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.treatment, required this.safety});

  final String treatment;
  final TreatmentSafety safety;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _why = TextEditingController();

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DentalPanelDialog(
    title: widget.treatment,
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(CruSpace.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TreatmentSafetyBox(safety: widget.safety),
          const SizedBox(height: CruSpace.s16),
          CruTextField(
            label: 'Why are you giving it?',
            controller: _why,
            help: 'Needed to give it anyway',
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    ),
    footer: Wrap(
      alignment: WrapAlignment.end,
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      children: [
        CruCapsuleButton(
          label: 'Give it anyway',
          onPressed: _why.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop(_why.text.trim()),
        ),
        CruButton(
          label: 'Leave it out',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
