import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Where on the body: tap the parts, then the side on an arm or leg.
class PlacePicker extends StatelessWidget {
  const PlacePicker({super.key, required this.places, required this.onChanged});

  final List<BodyPlace> places;
  final ValueChanged<List<BodyPlace>> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final zones = {for (final p in places) p.zone};

    void side(BodyZone z, String s) {
      final sides = {
        for (final p in places)
          if (p.zone == z) ?p.side,
      };
      if (!sides.remove(s)) sides.add(s);
      onChanged([
        for (final p in places)
          if (p.zone != z) p,
        if (sides.isEmpty) BodyPlace(z),
        for (final x in sides) BodyPlace(z, x),
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: [
            for (final z in BodyZone.values)
              PhysioChip(
                label: z.label,
                selected: zones.contains(z),
                onTap: () => onChanged(
                  zones.contains(z)
                      ? [
                          for (final p in places)
                            if (p.zone != z) p,
                        ]
                      : [...places, BodyPlace(z)],
                ),
              ),
          ],
        ),
        for (final z in BodyZone.values)
          if (z.sided && zones.contains(z))
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(z.label, style: CruType.callout.tint(c.label)),
                  ),
                  for (final (s, name) in const [('L', 'Left'), ('R', 'Right')])
                    Padding(
                      padding: const EdgeInsets.only(left: CruSpace.s8),
                      child: PhysioChip(
                        label: name,
                        selected: places.contains(BodyPlace(z, s)),
                        onTap: () => side(z, s),
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}

/// A question answered with one or more taps.
class ChipQuestion<T> extends StatelessWidget {
  const ChipQuestion({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Map<T, String> options;
  final Set<T> selected;
  final ValueChanged<T> onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: CruType.headline.tint(context.cru.label)),
      const SizedBox(height: CruSpace.s12),
      Wrap(
        spacing: CruSpace.s8,
        runSpacing: CruSpace.s8,
        children: [
          for (final e in options.entries)
            PhysioChip(
              label: e.value,
              selected: selected.contains(e.key),
              onTap: () => onTap(e.key),
            ),
        ],
      ),
    ],
  );
}
