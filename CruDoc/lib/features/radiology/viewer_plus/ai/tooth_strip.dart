import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// All the teeth in two rows, each coloured by what was found on it, and a
/// line that counts them. Tapping a tooth with findings picks it.
class RadToothStrip extends StatelessWidget {
  const RadToothStrip({
    super.key,
    required this.marks,
    required this.selected,
    required this.onSelect,
    this.numbering = ToothNumbering.fdi,
  });

  final List<RadToothMark> marks;
  final String? selected;
  final ValueChanged<String> onSelect;
  final ToothNumbering numbering;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final byTooth = <String, List<RadToothMark>>{};
    for (final m in marks) {
      if (DentalChart.isValid(m.tooth)) (byTooth[m.tooth] ??= []).add(m);
    }
    // Milk teeth only when nothing was found on a permanent one.
    final milk =
        byTooth.isNotEmpty && byTooth.keys.every(DentalChart.isPrimary);
    ToothState stateOf(String t) => radToothState([
      for (final m in byTooth[t] ?? const <RadToothMark>[])
        if (m.confirmed) m.finding.kind,
    ]);
    bool waits(String t) => byTooth[t]?.any((m) => m.waiting) ?? false;

    Widget row(List<String> teeth) => Row(
      children: [
        for (var i = 0; i < teeth.length; i++) ...[
          if (i == teeth.length ~/ 2) const SizedBox(width: CruSpace.s6),
          Expanded(
            child: _Cell(
              label: toothLabel(teeth[i], numbering),
              state: stateOf(teeth[i]),
              waiting: waits(teeth[i]),
              selected: teeth[i] == selected,
              onTap: byTooth.containsKey(teeth[i])
                  ? () => onSelect(teeth[i])
                  : null,
            ),
          ),
        ],
      ],
    );

    int count(ToothState s) =>
        byTooth.keys.where((t) => stateOf(t) == s).length;
    final care = count(ToothState.needsCare);
    final legend = [
      (c.amberText, care, care == 1 ? 'needs care' : 'need care'),
      (c.greenText, count(ToothState.treated), 'treated'),
      (c.label2, count(ToothState.missing), 'missing'),
      (c.ai, byTooth.keys.where(waits).length, 'to check'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(milk ? DentalChart.childUpper : DentalChart.adultUpper),
        const SizedBox(height: CruSpace.s4),
        row(milk ? DentalChart.childLower : DentalChart.adultLower),
        // The count line opens rather than pushing what is under it at once.
        _Grow(
          child: legend.any((l) => l.$2 > 0)
              ? Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s8),
                  child: Wrap(
                    spacing: CruSpace.s12,
                    runSpacing: CruSpace.s4,
                    children: [
                      for (final (color, n, name) in legend)
                        if (n > 0)
                          Text(
                            '$n $name',
                            style: CruType.caption.w600.tabular.tint(color),
                          ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _Grow extends StatelessWidget {
  const _Grow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final time = CruMotion.of(context);
    // AnimatedSize can't take a zero time.
    return time == Duration.zero
        ? child
        : AnimatedSize(
            duration: time,
            curve: CruMotion.curve,
            alignment: Alignment.topLeft,
            child: child,
          );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.label,
    required this.state,
    required this.waiting,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final ToothState state;
  final bool waiting;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final colors = toothColors(c, state);
    final plain = state == ToothState.healthy;
    // Only what the dentist confirmed is said of a tooth: never "healthy".
    final said = [
      if (!plain) DentalChart.stateLabel(state),
      if (waiting) 'to check',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Semantics(
        selected: selected,
        child: CruPressable(
          onTap: onTap,
          scaleOnPress: false,
          semanticLabel:
              'Tooth $label, ${said.isEmpty ? 'no findings marked' : said.join(', ')}',
          builder: (context, hovered) => AnimatedContainer(
            duration: CruMotion.of(context),
            curve: CruMotion.curve,
            height: CruSize.capsule,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: plain ? (waiting ? c.aiTint : c.inset) : colors.fill,
              shape: cruShape(
                CruRadius.keycap,
                side: selected
                    ? BorderSide(color: c.label, width: 1.5)
                    : waiting
                    ? BorderSide(color: c.ai)
                    : BorderSide.none,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedDefaultTextStyle(
                duration: CruMotion.of(context),
                curve: CruMotion.curve,
                style: DefaultTextStyle.of(context).style.merge(
                  CruType.micro.w600.tabular.copyWith(
                    color: plain ? (waiting ? c.ai : c.label3) : colors.text,
                    decoration: state == ToothState.missing
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
