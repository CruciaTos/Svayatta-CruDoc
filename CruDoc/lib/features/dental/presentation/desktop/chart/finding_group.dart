import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The kinds of finding the chart tells apart by colour. The order is which
/// one colours the tooth when it has several: a problem still open comes
/// before work already done.
enum FindingGroup {
  decay('Decay or broken'),
  rootCanal('Root canal problem'),
  gum('Gum or bone problem'),
  impacted('Impacted'),
  treated('Treated');

  const FindingGroup(this.label);
  final String label;

  Color color(CruColors c) => switch (this) {
    decay => c.findingDecay,
    rootCanal => c.findingRootCanal,
    gum => c.findingGum,
    impacted => c.label2,
    treated => c.greenText,
  };

  /// The text colour that reads best on [color].
  Color onColor(CruColors c) {
    final fill = color(c);
    double contrast(Color text) {
      final a = text.computeLuminance(), b = fill.computeLuminance();
      return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
    }

    return contrast(c.surface) >= contrast(c.label) ? c.surface : c.label;
  }
}

extension ToothFindingGroups on ToothVisual {
  /// Every group this tooth belongs to in [layer], the main one first; empty
  /// when nothing was found. Perio and endo show only their own group, and
  /// the plan none (it shows what is to be done).
  List<FindingGroup> groups(ChartLayer layer) {
    if (missing || state == ToothState.notErupted) return const [];
    final untreated = treatment == null;
    final obturated = endo?.obturated ?? false;
    final found = [
      if (decay || fractured) FindingGroup.decay,
      if (endoOpen ||
          (untreated && condition == ToothCondition.periapicalLesion))
        FindingGroup.rootCanal,
      if ((untreated && condition == ToothCondition.boneLoss) || deepPocket)
        FindingGroup.gum,
      if (impacted) FindingGroup.impacted,
      if (state == ToothState.treated || obturated) FindingGroup.treated,
    ];
    return switch (layer) {
      ChartLayer.dental || ChartLayer.all => found,
      ChartLayer.plan => const [],
      ChartLayer.perio => [
        if (found.contains(FindingGroup.gum)) FindingGroup.gum,
      ],
      ChartLayer.endo => [
        if (found.contains(FindingGroup.rootCanal)) FindingGroup.rootCanal,
        if (rootCanal || obturated) FindingGroup.treated,
      ],
    };
  }

  /// The group that colours this tooth in [layer].
  FindingGroup? group([ChartLayer layer = ChartLayer.dental]) =>
      groups(layer).firstOrNull;
}

/// Small dots in a row, one for each of [groups], centred on [center].
/// [ring] outlines them where they lie on a filled tooth.
void findingDots(
  Canvas canvas,
  Offset center,
  List<FindingGroup> groups,
  CruColors c, {
  Color? ring,
}) {
  const r = 2.5, step = 7.0;
  for (var i = 0; i < groups.length; i++) {
    final at = center + Offset((i - (groups.length - 1) / 2) * step, 0);
    if (ring != null) canvas.drawCircle(at, r + 1, Paint()..color = ring);
    canvas.drawCircle(at, r, Paint()..color = groups[i].color(c));
  }
}
