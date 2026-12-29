import 'dart:convert';

import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/explain3d/mouth_parts.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/perio_chart_screen.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';

/// The state the 3D "show the patient" page starts from: every charted tooth,
/// the work done and planned, and the dentist's saved view state.
///
/// Charted treatments (a row with a `treatment`, `restored` or `rootCanal`)
/// are completed work. Planned work comes from [plan] (proposed or accepted
/// treatment-plan items), since chart rows carry no planned flag.
/// [perioExam] is the newest perio exam: its readings go on the teeth.
/// [latest] is each tooth's row as the loaded visit shows it; without it the
/// newest of [entries]. [mouthExam] is the newest mouth exam the loaded visit
/// can see. [xrays] are this patient's studies; only findings a dentist stands
/// behind go on the teeth, to be shown.
Map<String, dynamic> buildDental3dSnapshot(
  List<ToothChartEntryModel> entries, {
  List<TreatmentPlanLineItemModel> plan = const [],
  String? savedJson,
  DentalRecord? perioExam,
  DentalRecord? mouthExam,
  Map<String, ToothChartEntryModel>? latest,
  Iterable<RadStudy> xrays = const [],
}) {
  final teeth = <String, Map<String, dynamic>>{};
  final treatments = <Map<String, dynamic>>[];
  // Per tooth: statuses of its treatments.
  final statuses = <String, List<String>>{};
  var scalingDone = false;
  // Braces or aligners charted on teeth: one arch-wide treatment per type.
  final charted = <ToothTreatment, ({String id, Set<String> teeth})>{};

  Map<String, dynamic> toothOf(String fdi) => teeth.putIfAbsent(
    fdi,
    () => {
      'present': true,
      'status': 'normal',
      'chip': 0,
      'conditions': <Map<String, dynamic>>[],
    },
  );

  void addTreatment({
    required String id,
    required String type,
    required List<String> on,
    required List<String> surfaces,
    required String status,
    List<String>? arches,
    String? material,
  }) {
    final visit = status == 'completed' ? 0 : 1;
    if (arches != null) {
      treatments.add({
        'id': id,
        'origin': 'chart',
        'type': type,
        'material': ?material,
        'teeth': <int>[],
        'arches': arches,
        'surfaces': <String>[],
        'status': status,
        'visit': visit,
      });
      return;
    }
    if (type == 'scaling') {
      treatments.add({
        'id': id,
        'origin': 'chart',
        'type': type,
        'teeth': <int>[],
        'arches': ['upper', 'lower'],
        'surfaces': <String>[],
        'status': status,
        'visit': visit,
      });
      return;
    }
    treatments.add({
      'id': id,
      'origin': 'chart',
      'type': type,
      'teeth': [for (final t in on) int.parse(t)],
      'surfaces': surfaces,
      'status': status,
      'visit': visit,
    });
    for (final t in on) {
      (statuses[t] ??= []).add(status);
    }
  }

  // The plan item's own name and price, for the page's list.
  void describe(TreatmentPlanLineItemModel i, String type) {
    final material = DentalChart.materialIn(i.procedureName, type);
    treatments.last.addAll({
      'name': i.procedureName,
      if (i.estimatedPrice > 0) 'price': DashFormat.rupees(i.estimatedPrice),
      // Braces and aligners already carry theirs.
      if (material != null && !treatments.last.containsKey('material'))
        'material': material,
    });
  }

  final current = latest ?? DentalChart.latest(entries);
  for (final MapEntry(key: raw, value: e) in current.entries) {
    final fdi = _toFdi(raw, e.notationSystem);
    if (fdi == null) continue;
    final tooth = toothOf(fdi);
    final surfaces = dental3dSurfaces(e.surface);
    tooth['chart'] = {
      'condition': DentalChart.condition(e.condition)?.name,
      'surfaces': surfaces,
    };
    final conditions = tooth['conditions'] as List<Map<String, dynamic>>;
    switch (DentalChart.condition(e.condition)) {
      case ToothCondition.caries:
        conditions.add({'type': 'caries', 'surfaces': surfaces});
      case ToothCondition.fractured:
        conditions.add({'type': 'fracture', 'surfaces': surfaces});
        tooth['chip'] = 0.5;
      case ToothCondition.missing || ToothCondition.unerupted:
        tooth['present'] = false;
      case ToothCondition.impacted:
        conditions.add({'type': 'impacted', 'surfaces': surfaces});
      case ToothCondition.restored:
        addTreatment(
          id: 'chart_${e.id}',
          type: 'filling',
          on: [fdi],
          surfaces: surfaces,
          status: 'completed',
        );
      case ToothCondition.rootCanal:
        addTreatment(
          id: 'chart_${e.id}',
          type: 'rct',
          on: [fdi],
          surfaces: const [],
          status: 'completed',
        );
      case ToothCondition.boneLoss:
        // Depth only when the note states it ("bone loss 3.5 mm"): the page
        // shows the number, so none is invented.
        final mm = RegExp(
          r'(\d+(?:\.\d+)?)\s*mm',
          caseSensitive: false,
        ).firstMatch(e.notes);
        final depth = mm == null ? null : double.tryParse(mm.group(1)!);
        if (depth != null && depth > 0) tooth['boneLoss'] = depth;
      case ToothCondition.periapicalLesion:
        // The viewer's "infection at root tip" condition.
        conditions.add({'type': 'abscess', 'surfaces': surfaces});
      case null:
        break;
    }
    final t = DentalChart.treatment(e.treatment);
    if (t == null) continue;
    if (t == ToothTreatment.scaling) {
      if (!scalingDone) {
        scalingDone = true;
        addTreatment(
          id: 'chart_${e.id}',
          type: 'scaling',
          on: const [],
          surfaces: const [],
          status: 'completed',
        );
      }
      continue;
    }
    if (t.isOrtho) {
      charted
          .putIfAbsent(t, () => (id: 'chart_${e.id}', teeth: <String>{}))
          .teeth
          .add(fdi);
      continue;
    }
    addTreatment(
      id: 'chart_${e.id}',
      type: t.name,
      on: [fdi],
      surfaces: surfaces,
      status: 'completed',
    );
    if (t == ToothTreatment.extraction) tooth['present'] = false;
  }

  for (final MapEntry(key: t, value: v) in charted.entries) {
    addTreatment(
      id: v.id,
      type: t.name,
      on: const [],
      surfaces: const [],
      status: 'completed',
      arches: _arches(null, v.teeth),
      material: t == ToothTreatment.braces ? 'bracesMetal' : 'alignClear',
    );
  }

  for (final i in plan) {
    if (i.isDeleted) continue;
    final s = TreatmentPlanItemStatus.fromString(i.status);
    final mouth = mouthPlanOf(i.procedureName);
    if (mouth != null) {
      if (s != TreatmentPlanItemStatus.proposed &&
          s != TreatmentPlanItemStatus.accepted) {
        continue;
      }
      treatments.add({
        'id': 'plan_${i.id}',
        'origin': 'chart',
        'type': mouth.type,
        'site': mouth.site,
        'teeth': <int>[],
        'surfaces': <String>[],
        'status': 'planned',
        'visit': 1,
      });
      describe(i, mouth.type);
      continue;
    }
    // Gum work first: "Deep Cleaning (Scaling ...)" is more than scaling.
    final gum = DentalChart.gumTreatmentFor('', i.procedureName);
    final other = gum ?? DentalChart.lookTreatmentFor(i.procedureName);
    if (other != null) {
      if (s != TreatmentPlanItemStatus.proposed &&
          s != TreatmentPlanItemStatus.accepted) {
        continue;
      }
      final on = <String>[
        for (final n in i.toothNumbers) ?_toFdi(n.trim(), 'fdi'),
      ];
      // Milk teeth only: not the whole mouth instead.
      if (on.isEmpty && i.toothNumbers.isNotEmpty) continue;
      final jawWide = other == 'whitening';
      // A veneer, sealant or bonding needs its teeth.
      if (gum == null && !jawWide && on.isEmpty) continue;
      if (!jawWide) {
        for (final f in on) {
          toothOf(f);
        }
      }
      addTreatment(
        id: 'plan_${i.id}',
        type: other,
        on: jawWide ? const [] : on,
        surfaces: const [],
        status: 'planned',
        arches: jawWide || on.isEmpty
            ? _arches(DentalChart.orthoJawIn(i.procedureName), on)
            : null,
      );
      describe(i, other);
      continue;
    }
    final t = DentalChart.treatmentForProcedure('', i.procedureName);
    if (t == null) continue;
    // Braces and aligners are billed at the start and worn for months after.
    if (s != TreatmentPlanItemStatus.proposed &&
        s != TreatmentPlanItemStatus.accepted &&
        !(t.isOrtho && s == TreatmentPlanItemStatus.invoiced)) {
      continue;
    }
    final on = <String>[
      for (final n in i.toothNumbers) ?_toFdi(n.trim(), 'fdi'),
    ];
    if (t != ToothTreatment.scaling && !t.isOrtho && on.isEmpty) continue;
    if (!t.isOrtho) {
      for (final f in on) {
        toothOf(f);
      }
    }
    addTreatment(
      id: 'plan_${i.id}',
      type: t.name,
      on: on,
      surfaces: const [],
      status: 'planned',
      arches: t.isOrtho
          ? _arches(DentalChart.orthoJawIn(i.procedureName), on)
          : null,
      material: t.isOrtho ? _material(t, i.procedureName) : null,
    );
    describe(i, t.name);
  }

  // Gum readings, after chart and plan so an exam-only tooth gets only these.
  final gumFindings = <String>{};
  var examUsed = false;
  final examTeeth = perioExam?.data['teeth'];
  if (examTeeth is Map) {
    // Pulled or replaced since the exam: it read the natural tooth.
    final replaced = _replacedSince(entries, perioExam!.recordedAt);
    for (final entry in examTeeth.entries) {
      final fdi = _toFdi('${entry.key}', 'fdi');
      if (fdi == null ||
          replaced.contains(fdi) ||
          teeth[fdi]?['present'] == false) {
        continue;
      }
      final PerioTooth p;
      try {
        p = PerioTooth.fromJson(entry.value);
      } on Object {
        continue; // One badly formed value loses only its own tooth.
      }
      final read =
          p.pd.any((v) => v != null) ||
          p.rec.any((v) => v != null) ||
          p.bop.contains(true) ||
          p.sup.contains(true) ||
          p.mobility != null ||
          p.furcation != null;
      if (p.missing || !read) continue;
      examUsed = true;
      final recession = p.rec.fold(0, (m, v) => v != null && v > m ? v : m);
      final pocket = p.pd.fold(0, (m, v) => v != null && v > m ? v : m);
      final bleeding = p.bop.where((b) => b).length / 6;
      final pus = p.sup.contains(true);
      final loose = (p.mobility ?? 0).clamp(0, 3);
      teeth.putIfAbsent(fdi, () => <String, dynamic>{}).addAll({
        'recession': recession,
        'pocket': pocket,
        // The six sites as charted (MB, B, DB, ML, L, DL); null = not measured.
        if (p.pd.any((v) => v != null)) 'pd': p.pd,
        'bleeding': bleeding,
        'pus': pus,
        'loose': loose,
        'furcation': (p.furcation ?? 0).clamp(0, 4),
      });
      if (pocket >= 4 || bleeding > 0 || recession >= 1 || pus || loose >= 1) {
        gumFindings.add(fdi);
      }
    }
  }

  for (final MapEntry(key: fdi, value: tooth) in teeth.entries) {
    final st = statuses[fdi] ?? const <String>[];
    final hasCondition =
        ((tooth['conditions'] as List?)?.isNotEmpty ?? false) ||
        gumFindings.contains(fdi);
    tooth['status'] = st.contains('inProgress')
        ? 'inProgress'
        : st.contains('planned')
        ? 'planned'
        : st.isNotEmpty
        ? 'completed'
        : hasCondition
        ? 'flagged'
        : 'normal';
  }

  // After the statuses: what an X-ray shows changes nothing on the chart.
  _addXrayFindings(teeth, xrays, entries);

  final open = treatments.any((t) => t['status'] != 'completed');
  Object? saved;
  if (savedJson != null && savedJson.isNotEmpty) {
    try {
      saved = jsonDecode(savedJson);
    } on FormatException {
      saved = null;
    }
  }
  return {
    'schema': 1,
    'teeth': teeth,
    'treatments': treatments,
    // Always there, so that what was taken away goes from the page too.
    'mouth': mouthFindings(mouthExam?.data['findings']),
    if (open)
      'visits': [
        {'id': 1, 'label': 'Planned treatment'},
      ],
    'currentVisit': 0,
    if (examUsed)
      'gumExam': perioExam!.recordedAt.toIso8601String().substring(0, 10),
    'saved': saved,
  };
}

/// FDI teeth pulled or given an implant after [at]; with [missing], also those
/// charted missing after it.
Set<String> _replacedSince(
  List<ToothChartEntryModel> entries,
  DateTime at, {
  bool missing = false,
}) => {
  for (final e in entries)
    if (!e.isDeleted &&
        e.recordedAt.isAfter(at) &&
        (const {
              ToothTreatment.extraction,
              ToothTreatment.implant,
            }.contains(DentalChart.treatment(e.treatment)) ||
            missing &&
                DentalChart.condition(e.condition) == ToothCondition.missing))
      ?_toFdi(e.toothNumber, e.notationSystem),
};

/// Puts the confirmed findings of [xrays] on their teeth as
/// `xray: {state, films: [{date, found}]}`, newest film first. The state is
/// read from the tooth's newest day of films.
void _addXrayFindings(
  Map<String, Map<String, dynamic>> teeth,
  Iterable<RadStudy> xrays,
  List<ToothChartEntryModel> entries,
) {
  final studies =
      [
        for (final s in xrays)
          if (s.modality != RadModality.photo) s,
      ]..sort((a, b) {
        final c = b.studyDate.compareTo(a.studyDate);
        return c != 0 ? c : b.receivedAt.compareTo(a.receivedAt);
      });
  final films = <String, List<Map<String, dynamic>>>{};
  final newest = <String, ({String day, List<RadAiKind> kinds})>{};
  for (final s in studies) {
    final List<RadToothMark> marks;
    try {
      marks = radToothMarks(s);
    } on Object {
      continue; // One badly formed study loses only itself.
    }
    final gone = _replacedSince(entries, s.studyDate, missing: true);
    final day = DateFormat('d MMM yyyy').format(s.studyDate);
    final found = <String, Set<String>>{};
    for (final m in marks) {
      final fdi = m.confirmed ? _toFdi(m.tooth, 'fdi') : null;
      if (fdi == null ||
          gone.contains(fdi) ||
          teeth[fdi]?['present'] == false) {
        continue;
      }
      (found[fdi] ??= {}).add(m.text);
      final at = newest.putIfAbsent(fdi, () => (day: day, kinds: []));
      if (at.day == day) at.kinds.add(m.finding.kind);
    }
    for (final MapEntry(key: fdi, value: words) in found.entries) {
      (films[fdi] ??= []).add({'date': day, 'found': words.toList()});
    }
  }
  for (final MapEntry(key: fdi, value: list) in films.entries) {
    teeth.putIfAbsent(fdi, () => <String, dynamic>{})['xray'] = {
      'state': radToothState(newest[fdi]!.kinds).name,
      'films': list,
    };
  }
}

/// The viewer's material for braces or aligners, read from the plan [name].
String _material(ToothTreatment t, String name) {
  if (t == ToothTreatment.aligners) {
    return DentalChart.alignerButtonsIn(name) ? 'alignButtons' : 'alignClear';
  }
  return switch (DentalChart.bracesKindIn(name) ?? BracesKind.metal) {
    BracesKind.metal => 'bracesMetal',
    BracesKind.ceramic => 'bracesCeramic',
    BracesKind.coloured => 'bracesColour',
  };
}

/// The viewer's arches for [jaw]; without one, the jaws [teeth] (FDI) are
/// in, or both.
List<String> _arches(OrthoJaw? jaw, Iterable<String> teeth) {
  final upper = teeth.any((t) => t.startsWith('1') || t.startsWith('2'));
  final lower = teeth.any((t) => t.startsWith('3') || t.startsWith('4'));
  return switch (jaw) {
    OrthoJaw.upper => ['upper'],
    OrthoJaw.lower => ['lower'],
    OrthoJaw.both => ['upper', 'lower'],
    null when upper && !lower => ['upper'],
    null when lower && !upper => ['lower'],
    null => ['upper', 'lower'],
  };
}

/// FDI permanent tooth (11-48) from a stored number; null for milk teeth or
/// anything else.
String? _toFdi(String raw, String notation) {
  final n = int.tryParse(raw.trim());
  if (n == null) return null;
  if (notation.toLowerCase() == 'universal') {
    if (n < 1 || n > 32) return null;
    final q = (n - 1) ~/ 8;
    final i = (n - 1) % 8;
    return switch (q) {
      0 => '${10 + 8 - i}',
      1 => '${20 + i + 1}',
      2 => '${30 + 8 - i}',
      _ => '${40 + i + 1}',
    };
  }
  final quadrant = n ~/ 10;
  final pos = n % 10;
  if (quadrant < 1 || quadrant > 4 || pos < 1 || pos > 8) return null;
  return '$n';
}

/// M / D / O / B / L from the stored comma-separated surfaces, without repeats.
List<String> dental3dSurfaces(String? stored) {
  final out = <String>[];
  for (final s in DentalChart.surfaces(stored)) {
    final code = switch (s) {
      ToothSurface.mesial => 'M',
      ToothSurface.distal => 'D',
      ToothSurface.occlusal || ToothSurface.incisal => 'O',
      ToothSurface.buccal || ToothSurface.cervical => 'B',
      ToothSurface.lingual => 'L',
    };
    if (!out.contains(code)) out.add(code);
  }
  return out;
}
