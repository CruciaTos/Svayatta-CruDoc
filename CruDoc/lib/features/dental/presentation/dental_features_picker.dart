import 'package:flutter/material.dart';
import 'package:doctor_management_app/features/dental/dental_features.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';

/// Allows a dentist to pick any mix of dental features they use.
/// At least one feature must stay on.
class DentalFeaturesPicker extends StatelessWidget {
  const DentalFeaturesPicker({
    super.key,
    this.title,
    required this.selected,
    required this.onChanged,
  });

  final String? title;
  final Set<DentalFeature> selected;
  final ValueChanged<Set<DentalFeature>> onChanged;

  @override
  Widget build(BuildContext context) {
    const allFeatures = DentalFeature.offered;
    // At least one offered feature stays on (hidden old ones don't count).
    final onCount = allFeatures.where(selected.contains).length;

    return SettingsGroup(
      title: title,
      children: [
        for (final f in allFeatures)
          SettingsRow(
            title: f.label,
            detail: f.detail,
            on: selected.contains(f),
            onTap: selected.contains(f) && onCount == 1
                ? null
                : () => onChanged(
                    selected.contains(f)
                        ? ({...selected}..remove(f))
                        : {...selected, f},
                  ),
          ),
      ],
    );
  }
}
