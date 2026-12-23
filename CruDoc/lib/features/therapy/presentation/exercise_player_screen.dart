import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/therapy/body/body_stage_page.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/features/therapy/data/exercise_library.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Goes through a patient's home exercises one by one, each moving on the 3D
/// body with the dose this patient was given.
class ExercisePlayerScreen extends ConsumerStatefulWidget {
  const ExercisePlayerScreen({super.key, required this.items});

  /// Only items the body can show; see [playable].
  final List<HepItem> items;

  /// The items with a movement: a clinic's own exercise has none.
  static List<HepItem> playable(HepProgram? program) => [
    for (final i in program?.items ?? const <HepItem>[])
      if (kExerciseLibrary.any((e) => e.id == i.exerciseId)) i,
  ];

  @override
  ConsumerState<ExercisePlayerScreen> createState() =>
      _ExercisePlayerScreenState();
}

class _ExercisePlayerScreenState extends ConsumerState<ExercisePlayerScreen> {
  final _body = BodyController();
  int _index = 0;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _show() => _body.call('exercise', {
    'id': widget.items[_index].exerciseId,
    'side': _left ? 'L' : 'R',
  });

  void _go(int by) {
    setState(() => _index += by);
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final item = widget.items[_index];
    final e = kExerciseLibrary.firstWhere((e) => e.id == item.exerciseId);
    final many = widget.items.length > 1;
    final last = _index == widget.items.length - 1;
    return BodyStagePage(
      title: many
          ? 'Exercise ${_index + 1} of ${widget.items.length}'
          : 'Exercise',
      controller: _body,
      panel: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.name, style: CruType.title2.tint(c.label)),
          const SizedBox(height: CruSpace.s4),
          Text(item.doseText, style: CruType.body.tabular.tint(c.label2)),
          ListenableBuilder(
            listenable: _body,
            builder: (context, _) => !_body.oneSided
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: CruSpace.s12),
                    child: CruSegmentedControl<bool>(
                      semanticLabel: 'Side',
                      expand: true,
                      segments: const [
                        CruSegment(false, 'Right'),
                        CruSegment(true, 'Left'),
                      ],
                      selected: _left,
                      onChanged: (v) {
                        setState(() => _left = v);
                        _show();
                      },
                    ),
                  ),
          ),
          const SizedBox(height: CruSpace.s12),
          BodySteps(controller: _body, steps: e.steps),
          const SizedBox(height: CruSpace.s12),
          const ExerciseColourKey(),
          if (e.cautions.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            Text('Take care', style: CruType.body.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s4),
            Text(e.cautions, style: CruType.body.tint(c.label2)),
          ],
        ],
      ),
      footer: !many
          ? null
          : Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'Previous',
                    kind: CruButtonKind.inset,
                    expand: true,
                    onPressed: _index == 0 ? null : () => _go(-1),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: CruButton(
                    label: last ? 'Done' : 'Next',
                    expand: true,
                    onPressed: last
                        ? () => Navigator.of(context).pop()
                        : () => _go(1),
                  ),
                ),
              ],
            ),
    );
  }
}

/// What the colours on a moving body mean.
class ExerciseColourKey extends StatelessWidget {
  const ExerciseColourKey({super.key});

  /// The viewer's own muscle colours, not theme colours.
  static const _working = Color(0xFFE8A020), _stretching = Color(0xFF6E86C4);

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget item(Color dot, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: CruSize.statusDot,
          height: CruSize.statusDot,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: CruSpace.s6),
        Text(text, style: CruType.caption.tint(c.label2)),
      ],
    );
    return Wrap(
      spacing: CruSpace.s16,
      children: [item(_working, 'Working'), item(_stretching, 'Stretching')],
    );
  }
}
