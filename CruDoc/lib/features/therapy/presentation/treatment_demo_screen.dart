import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/body/body_stage_page.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Shows a treatment on the 3D body: where it goes, and what it does inside.
class TreatmentDemoScreen extends StatefulWidget {
  const TreatmentDemoScreen({
    super.key,
    this.treatment = 'us',
    this.area,
    this.side,
  });

  /// The demo for a logged modality, on the site it was given to.
  factory TreatmentDemoScreen.forModality(String modalityId, String site) {
    final at = bodySite(site);
    return TreatmentDemoScreen(
      treatment: bodyTreatmentFor(modalityId, site),
      area: at.area,
      side: at.side,
    );
  }

  final String treatment;
  final String? area;
  final String? side;

  @override
  State<TreatmentDemoScreen> createState() => _TreatmentDemoScreenState();
}

class _TreatmentDemoScreenState extends State<TreatmentDemoScreen> {
  final _body = BodyController();
  bool _doctor = false;

  @override
  void initState() {
    super.initState();
    _body.call('treat', {
      'id': widget.treatment,
      'area': ?widget.area,
      'side': widget.side ?? 'R',
    });
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _body,
    builder: (context, _) {
      final t = _body.treatment;
      return BodyStagePage(
        title: 'Show treatment',
        controller: _body,
        onView: t == null
            ? null
            : CruCapsuleButton(
                label: t.close ? 'Whole body' : 'Zoom in',
                kind: CruCapsuleKind.surface,
                onPressed: () => _body.call('close', !t.close),
              ),
        panel: t == null ? const SizedBox.shrink() : _panel(context, t),
      );
    },
  );

  Widget _panel(BuildContext context, BodyTreatment t) {
    final c = context.cru;
    Widget words(String title, String text) => Padding(
      padding: const EdgeInsets.only(top: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: CruType.body.w600.tint(c.label)),
          const SizedBox(height: CruSpace.s4),
          Text(text, style: CruType.body.tint(c.label2)),
        ],
      ),
    );
    final treatment = CruDropdownField<BodyOption>(
      label: 'Treatment',
      value: _body.treatments.where((o) => o.id == t.id).firstOrNull,
      items: _body.treatments,
      itemLabel: (o) => o.name,
      onChanged: (o) => _body.call('treat', {'id': o.id, 'area': ?t.area}),
    );
    final part = CruDropdownField<BodyOption>(
      label: 'Body part',
      value: _body.areas.where((o) => o.id == t.area).firstOrNull,
      items: _body.areas,
      itemLabel: (o) => o.name,
      placeholder: 'Tapped point',
      onChanged: (o) => _body.call('area', o.id),
    );
    // The middle of the neck has no side.
    final side = t.area == 'neckc'
        ? null
        : CruSegmentedControl<String>(
            semanticLabel: 'Side',
            expand: true,
            segments: const [CruSegment('R', 'Right'), CruSegment('L', 'Left')],
            selected: t.side,
            onChanged: (s) => _body.call('side', s),
          );
    final reader = CruSegmentedControl<bool>(
      semanticLabel: 'Who is reading',
      expand: true,
      segments: const [
        CruSegment(false, 'For patient'),
        CruSegment(true, 'For you'),
      ],
      selected: _doctor,
      onChanged: (v) => setState(() => _doctor = v),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Side by side on a phone, so the words stay in sight.
        if (usesDesktopLayout(context)) ...[
          treatment,
          const SizedBox(height: CruSpace.s12),
          part,
          if (side != null) ...[const SizedBox(height: CruSpace.s12), side],
          const SizedBox(height: CruSpace.s20),
          reader,
        ] else ...[
          Row(
            children: [
              Expanded(child: treatment),
              const SizedBox(width: CruSpace.s8),
              Expanded(child: part),
            ],
          ),
          const SizedBox(height: CruSpace.s8),
          Row(
            children: [
              if (side != null) ...[
                Expanded(flex: 2, child: side),
                const SizedBox(width: CruSpace.s8),
              ],
              Expanded(flex: 3, child: reader),
            ],
          ),
        ],
        const SizedBox(height: CruSpace.s8),
        BodySteps(
          controller: _body,
          titles: [for (final s in t.steps) s.name],
          steps: [for (final s in t.steps) _doctor ? s.doctor : s.patient],
        ),
        if (!_doctor)
          words('Tell us first if', t.tell)
        else ...[
          if (t.warning.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s16),
              child: Text(t.warning, style: CruType.body.w600.tint(c.redText)),
            ),
          if (t.layers.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            Text('Under this point', style: CruType.body.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s4),
            for (var i = 0; i < t.layers.length; i++)
              _LayerRow(
                layer: t.layers[i],
                onTap: t.layers[i].can ? () => _body.call('depth', i) : null,
              ),
            const SizedBox(height: CruSpace.s4),
            Text(
              'Depths are from this model, not your patient.',
              style: CruType.caption.tint(c.label3),
            ),
          ],
          words('Settings', t.settings),
          words('Take care', t.care),
          words('How well it works', t.evidence),
        ],
      ],
    );
  }
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({required this.layer, required this.onTap});

  final BodyLayer layer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CruRadius.control),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s12,
          vertical: CruSpace.s8,
        ),
        decoration: BoxDecoration(
          color: layer.on ? c.inset : null,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                layer.name,
                style: (layer.on ? CruType.text.w600 : CruType.text).tint(
                  onTap == null ? c.label2 : c.label,
                ),
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            Text(layer.depth, style: CruType.caption.tabular.tint(c.label2)),
          ],
        ),
      ),
    );
  }
}
