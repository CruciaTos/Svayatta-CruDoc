/// What the patient's own report says: what the dentist found, what they
/// suggest and what it costs.
///
/// Pure. Only what is on the tooth chart or in the plan gets in, so a guess by
/// the X-ray AI is left out until the dentist accepts it onto the chart.
library;

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/chart_timeline.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';

/// One treatment in the plan that is still to be done.
class ReportWork {
  const ReportWork({
    required this.id,
    required this.name,
    this.type,
    this.teeth = const [],
    this.price = 0,
  });

  final String id;

  /// As the dentist wrote it: "Crown (zirconia)".
  final String name;

  /// The known kind of work, such as `rct`; null when it is not one.
  final String? type;
  final List<String> teeth;

  /// 0 when there is none to show.
  final double price;
}

/// One block of the report: teeth with the same problem and the same plan, or
/// planned work with no problem on the chart ([condition] null).
class ReportItem {
  const ReportItem({
    required this.id,
    required this.teeth,
    this.condition,
    this.work = const [],
  });

  /// Stable while the chart is, so the dentist's edits stay with it.
  final String id;
  final ToothCondition? condition;
  final List<String> teeth;
  final List<ReportWork> work;
}

/// The order work on one tooth is done in; anything else comes last.
const _order = [
  'extraction',
  'scaling',
  'deepClean',
  'flapSurgery',
  'gumGraft',
  'rct',
  'filling',
  'implant',
  'crown',
  'bridge',
];

int _step(ReportWork w) {
  final at = _order.indexOf(w.type ?? '');
  return at < 0 ? _order.length : at;
}

const _gumTypes = {'scaling', 'deepClean', 'flapSurgery', 'gumGraft'};

/// The report's blocks for one patient, the most serious first.
List<ReportItem> buildPatientReport({
  required String patientId,
  required Iterable<ToothChartEntryModel> chart,
  required Iterable<TreatmentPlanLineItemModel> plans,
  required Iterable<DentalProcedureLogModel> logs,
  required Iterable<Visit> visits,
  required DateTime now,
  Iterable<UntreatedWork> otherWork = const [],
  Iterable<UntreatedClosing> closings = const [],
}) {
  final open = untreated(
    chart: chart,
    // A finding stays true when the patient says no to its treatment.
    plans: plans.where(
      (p) =>
          TreatmentPlanItemStatus.fromString(p.status) !=
          TreatmentPlanItemStatus.declined,
    ),
    logs: logs,
    visits: visits,
    activePatientIds: {patientId},
    now: now,
    otherWork: otherWork,
    // Done by another dentist is done; "watching" still needs saying.
    closings: closings.where((c) => c.outcome == UntreatedOutcome.elsewhere),
    everything: true,
  ).firstOrNull;
  if (open == null) return const [];

  final planById = {for (final p in plans) 'plan:${p.id}': p};
  final work = <ReportWork>[];
  final problems = <({ToothCondition condition, List<String> teeth})>[];
  for (final i in open.items) {
    final plan = planById[i.key];
    if (plan == null) {
      final condition = i.key == 'gums'
          ? ToothCondition.boneLoss
          : DentalChart.condition(i.key.split(':').last);
      if (condition != null) {
        problems.add((condition: condition, teeth: i.teeth));
      }
      continue;
    }
    // The price is for the whole item: with part of it done, it is not what
    // is left to pay.
    final whole =
        plan.toothNumbers.where((t) => t.trim().isNotEmpty).length ==
        i.teeth.length;
    work.add(
      ReportWork(
        id: plan.id,
        name: i.label,
        type: DentalChart.viewerTreatmentFor(i.label),
        teeth: i.teeth,
        price: whole ? i.price : 0,
      ),
    );
  }

  // Read in the order it will happen: the root canal, then its cap.
  final place = {for (final (i, w) in work.indexed) w.id: i};
  work.sort((a, b) {
    final s = _step(a).compareTo(_step(b));
    return s != 0 ? s : place[a.id]!.compareTo(place[b.id]!);
  });

  // A gap is only worth raising when there is a plan to fill it.
  final latest = <String, ToothChartEntryModel>{};
  for (final e in ChartTimeline(
    visits.toList(),
    chart.where((e) => !e.isDeleted).toList(),
    now: now,
  ).visibleAt(null)) {
    latest[e.toothNumber.trim()] = e;
  }
  final gaps = {
    for (final w in work)
      for (final t in w.teeth)
        if (DentalChart.stateOf(latest[t]) == ToothState.missing) t,
  };
  for (final t in gaps) {
    problems.add((condition: ToothCondition.missing, teeth: [t]));
  }

  List<ReportWork> workFor(ToothCondition condition, List<String> teeth) => [
    for (final w in work)
      if (w.teeth.any(teeth.contains) ||
          (condition == ToothCondition.boneLoss &&
              w.teeth.isEmpty &&
              _gumTypes.contains(w.type)))
        w,
  ];

  // Teeth that would read the same share one block.
  final blocks = <String, ReportItem>{};
  final used = <String>{};
  for (final p in problems) {
    final mine = workFor(p.condition, p.teeth);
    used.addAll(mine.map((w) => w.id));
    final kinds = {
      for (final w in mine) w.type ?? w.name.toLowerCase(),
    }.toList()..sort();
    final id = '${p.condition.name}/${kinds.join('+')}';
    final before = blocks[id];
    blocks[id] = ReportItem(
      id: id,
      condition: p.condition,
      teeth: [...?before?.teeth, ...p.teeth],
      work: [
        ...?before?.work,
        for (final w in mine)
          if (before == null || before.work.every((b) => b.id != w.id)) w,
      ],
    );
  }
  return [
    ...blocks.values,
    for (final w in work)
      if (!used.contains(w.id))
        ReportItem(id: 'plan/${w.id}', teeth: w.teeth, work: [w]),
  ];
}
