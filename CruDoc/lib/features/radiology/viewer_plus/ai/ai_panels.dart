import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// ───────────────────────────── Shared AI pieces ─────────────────────────────

/// The violet AI mark: a sparkle on the AI tint.
class RadAiMark extends StatelessWidget {
  const RadAiMark({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      width: CruSize.iconTile,
      height: CruSize.iconTile,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: c.aiTint,
        shape: cruShape(CruRadius.iconTile),
      ),
      child: CruIcon(CruIcons.sparkle, size: 18, strokeWidth: 1.8, color: c.ai),
    );
  }
}

/// A violet AI action ("Run AI second read", "AI place landmarks"). With
/// no [onPressed] it shows dimmed: it can't run until the AI is connected and
/// ready.
class RadAiActionButton extends ConsumerWidget {
  const RadAiActionButton({
    super.key,
    required this.label,
    this.onPressed,
    this.expand = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool expand;

  /// Working now: can't be pressed, but is not "not connected".
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final enabled = onPressed != null || busy;
    final why = !enabled && ref.watch(radAiProviderProvider).connected
        ? 'Not ready yet'
        : 'Not connected yet';
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: CruPressable(
        onTap: busy ? null : onPressed,
        semanticLabel: enabled ? label : '$label, ${why.toLowerCase()}',
        tooltip: enabled ? null : why,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.control,
          width: expand ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
          decoration: ShapeDecoration(
            color: hovered ? cruHoverShade(c.aiTint, c) : c.aiTint,
            shape: cruShape(CruRadius.control),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CruIcon(
                CruIcons.sparkle,
                size: 16,
                strokeWidth: 1.8,
                color: c.ai,
              ),
              const SizedBox(width: CruSpace.s6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.text.w600.tint(c.ai),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Settings switches ─────────────────────────────

const _aiSwitches = <({String key, String title, String detail})>[
  (
    key: 'secondRead',
    title: 'AI second read',
    detail:
        'Checks 2D images for caries, periapical lesions, bone loss and more, for you to confirm.',
  ),
  (
    key: 'cbct',
    title: 'CBCT AI',
    detail: 'Splits a 3D scan into jaws, teeth, nerve canals and airway.',
  ),
  (
    key: 'ceph',
    title: 'Ceph landmarks',
    detail: 'Places cephalometric landmarks for you to adjust.',
  ),
  (
    key: 'draft',
    title: 'Draft the report',
    detail: 'Writes a first draft from your findings and measurements.',
  ),
  (
    key: 'differential',
    title: 'Differential diagnosis',
    detail: 'Suggests differentials for a lesion from its description.',
  ),
];

/// On/off switches for every AI feature (RadSettings.aiEnabled keys:
/// secondRead, cbct, ceph, draft, differential). Shown in Settings.
class RadAiSwitches extends ConsumerWidget {
  const RadAiSwitches({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final settings = ref.watch(radSettingsProvider).value;
    if (settings == null) return const SizedBox.shrink();
    // The 3D AI is only ever our own server's, so say how that stands; nothing
    // while it is being asked.
    final server = ref.watch(xrayAiStatusProvider);
    final parts = server.value?.parts;
    final threeD = !server.hasValue
        ? ''
        : server.value == null
        ? ' Not connected yet.'
        : parts == null
        ? " Not ready, or can't be reached."
        : parts.unproven
        ? ' A test model: check what it shows.'
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ref.watch(radAiProviderProvider).connected) ...[
          const RadNotConnected(
            title: 'The X-ray AI is not connected yet',
            body:
                'What you switch on here starts working once it is. The '
                'patient agrees first, and you see each picture before it is '
                'sent.',
          ),
          const SizedBox(height: CruSpace.s8),
        ],
        for (var i = 0; i < _aiSwitches.length; i++) ...[
          if (i > 0) const CruSeparator(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _aiSwitches[i].title,
                        style: CruType.callout.tint(c.label),
                      ),
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        '${_aiSwitches[i].detail}'
                        '${_aiSwitches[i].key == 'cbct' ? threeD : ''}',
                        style: CruType.caption.tint(c.label2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: CruSpace.s16),
                RadAiToggle(
                  label: _aiSwitches[i].title,
                  value: settings.ai(_aiSwitches[i].key),
                  onChanged: (v) =>
                      _set(ref, _aiSwitches[i].key, _aiSwitches[i].title, v),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _set(WidgetRef ref, String key, String title, bool on) async {
    final rad = ref.read(radiologyProvider);
    final s = await ref.read(radSettingsProvider.future);
    await rad.saveSettings(s.copyWith(aiEnabled: {...s.aiEnabled, key: on}));
    await rad.log(
      on ? 'Turned on AI' : 'Turned off AI',
      targetKind: 'settings',
      detail: title,
    );
  }
}

/// A switch in the AI violet.
class RadAiToggle extends StatelessWidget {
  const RadAiToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      toggled: value,
      child: CruPressable(
        onTap: () => onChanged(!value),
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          width: CruSpace.s32 + CruSpace.s8,
          height: CruSpace.s24,
          padding: const EdgeInsets.all(CruSpace.s2),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: ShapeDecoration(
            color: value
                ? c.ai
                : (hovered ? cruHoverShade(c.track, c) : c.track),
            shape: const StadiumBorder(),
          ),
          child: Container(
            width: CruSpace.s20,
            height: CruSpace.s20,
            decoration: ShapeDecoration(
              color: c.surface,
              shape: const CircleBorder(),
              shadows: const [],
            ),
          ),
        ),
      ),
    );
  }
}
