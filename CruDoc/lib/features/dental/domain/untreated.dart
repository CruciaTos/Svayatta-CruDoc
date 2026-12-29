/// Dental treatment that was found, suggested or agreed, and never done.
///
/// Pure: it reads the chart, the plan and what was logged, and always gives
/// the same answer for the same records. It is only as good as the charting,
/// so nothing here ever messages a patient by itself.
library;

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/chart_timeline.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';

enum UntreatedGroup {
  /// The patient said yes; it has not been done.
  agreed('Agreed, not done', 3),

  /// Suggested, and the patient has not decided.
  suggested('Suggested, no answer yet', 14),

  /// Needs care on the chart, with nothing planned for it.
  noPlan('Found, no plan yet', 14);

  const UntreatedGroup(this.label, this.afterDays);
  final String label;

  /// Left alone for this many days first.
  final int afterDays;
}

/// Older than this, it waits under "Older" so the first day is not flooded.
const int kUntreatedOlderDays = 365;

/// How a row was closed by hand.
enum UntreatedOutcome {
  /// Look again after a date.
  watching('Watching'),
  elsewhere('Done elsewhere'),
  notInterested('Not interested');

  const UntreatedOutcome(this.label);
  final String label;

  static UntreatedOutcome? of(String name) =>
      values.where((o) => o.name == name).firstOrNull;
}

/// The rows one patient was closed for.
class UntreatedClosing {
  const UntreatedClosing({
    required this.patientId,
    required this.keys,
    required this.outcome,
    required this.at,
    this.until,
  });

  final String patientId;

  /// [UntreatedItem.key] of each row.
  final Set<String> keys;
  final UntreatedOutcome outcome;
  final DateTime at;

  /// When a watched row comes back.
  final DateTime? until;

  bool holds(DateTime now) =>
      outcome != UntreatedOutcome.watching ||
      (until != null && now.isBefore(until!));
}

/// Work done that is kept outside the procedure log, such as a filled root
/// canal or a deep cleaning.
class UntreatedWork {
  const UntreatedWork({
    required this.patientId,
    required this.name,
    required this.at,
    this.teeth = const [],
  });

  final String patientId;
  final String name;
  final DateTime at;
  final List<String> teeth;
}

/// A problem a dentist confirmed on an X-ray (see `xrayOpenWork`).
class XrayFinding {
  const XrayFinding({
    required this.patientId,
    required this.tooth,
    required this.condition,
    required this.at,
  });

  final String patientId;
  final String tooth;
  final ToothCondition condition;

  /// When the film was taken.
  final DateTime at;
}

/// Whether [c] found on [tooth] is chased when nothing is planned for it.
bool untreatedCounts(String tooth, ToothChartEntryModel e) {
  final c = DentalChart.condition(e.condition);
  return c != null &&
      DentalChart.stateOf(e) == ToothState.needsCare &&
      // Many are only watched; a planned one is in the plan.
      c != ToothCondition.impacted &&
      // It may have fallen out since.
      !DentalChart.isPrimary(tooth);
}

/// One thing still to do.
class UntreatedItem {
  const UntreatedItem({
    required this.key,
    required this.group,
    required this.label,
    required this.teeth,
    required this.since,
    required this.rank,
    required this.older,
    this.price = 0,
    this.xray = false,
  });

  /// Stable, so closing it is remembered.
  final String key;
  final UntreatedGroup group;

  /// "Root canal", "Decay".
  final String label;
  final List<String> teeth;

  /// When it was agreed, suggested or first found.
  final DateTime since;

  /// 0 root infection, 1 fracture, 2 decay, 3 the rest.
  final int rank;
  final bool older;
  final double price;

  /// Seen on an X-ray and not on the tooth chart.
  final bool xray;

  /// "Decay, tooth 36", "Decay, tooth 36 (X-ray)".
  String text([ToothNumbering numbering = ToothNumbering.fdi]) {
    final on = DentalChart.teethText(teeth, numbering);
    final said = on == null
        ? label
        : '$label, ${on[0].toLowerCase()}${on.substring(1)}';
    return xray ? '$said (X-ray)' : said;
  }
}

/// One patient, most serious first.
class UntreatedPatient {
  const UntreatedPatient({
    required this.patientId,
    required this.items,
    this.nextVisit,
  });

  final String patientId;

  /// Never empty.
  final List<UntreatedItem> items;

  /// Already coming in: raise it then instead of booking.
  final DateTime? nextVisit;

  /// What is left without [older] rows; null when nothing is.
  UntreatedPatient? get recent => _where((i) => !i.older);

  /// Planned work, which reception can book.
  UntreatedPatient? get planned =>
      _where((i) => i.group != UntreatedGroup.noPlan);

  /// Findings, which need the dentist first.
  UntreatedPatient? get found =>
      _where((i) => i.group == UntreatedGroup.noPlan);

  UntreatedPatient? _where(bool Function(UntreatedItem) test) {
    final kept = items.where(test).toList();
    return kept.isEmpty
        ? null
        : UntreatedPatient(
            patientId: patientId,
            items: kept,
            nextVisit: nextVisit,
          );
  }

  /// "Decay, tooth 36 and 2 more".
  String line([ToothNumbering numbering = ToothNumbering.fdi]) {
    final more = items.length - 1;
    return '${items.first.text(numbering)}${more == 0 ? '' : ' and $more more'}';
  }
}

/// A message that never says what is wrong: family may see the phone.
/// Sent by hand.
String untreatedMessage({required String name, String? doctor}) {
  final d = doctor?.trim() ?? '';
  final who = d.isEmpty
      ? 'your dentist'
      : RegExp(r'^dr\b', caseSensitive: false).hasMatch(d)
      ? d
      : 'Dr. $d';
  return 'Hello $name, $who had advised a treatment at an earlier visit. '
      'Would you like to book a time?';
}

typedef _Done = ({String type, String name, List<String> teeth, DateTime day});

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

int _daysBetween(DateTime from, DateTime to) =>
    (_dayOf(to).difference(_dayOf(from)).inHours / 24).round();

/// The kind of work [name] is: a known kind, or the name itself.
String _typeOf(String name) =>
    DentalChart.viewerTreatmentFor(name) ?? name.trim().toLowerCase();

const _gumWork = {'scaling', 'deepClean', 'flapSurgery', 'gumGraft'};

/// Whether doing [done] settles a plan for [planned].
bool _settles(String done, String planned) =>
    done == planned || (planned == 'scaling' && done == 'deepClean');

/// About the work, but not the work: "RCT follow-up", "Crown impression".
final _onlyVisit = RegExp(
  r'consult|follow[ -]?up|review|check-?up|x-?ray|\brvg\b|\bopg\b|\biopa\b|'
  r'cbct|radiograph|impression|\btrial\b|suture removal',
  caseSensitive: false,
);
final _denture = RegExp(r'denture|\brpd\b', caseSensitive: false);

/// Work that leaves decay or a fracture as it was.
final _notTreatment = RegExp(
  r'exam|scan|photo|polish|whiten|bleach|fluoride|sealant|scaling|clean|'
  r'brace|aligner|orthodon|retainer',
  caseSensitive: false,
);
final _rootWork = RegExp(
  r'root canal|\brct\b|re-?treat|apic|pulp',
  caseSensitive: false,
);

/// Whether [w] on the tooth treats the finding [c].
bool _treats(_Done w, ToothCondition c) {
  if (const {'extraction', 'implant', 'rct'}.contains(w.type)) return true;
  // A filling leaves an infected root as it was.
  if (c == ToothCondition.periapicalLesion) return _rootWork.hasMatch(w.name);
  return !_notTreatment.hasMatch(w.name);
}

int _rankOf(ToothCondition? c) => switch (c) {
  ToothCondition.periapicalLesion => 0,
  ToothCondition.fractured => 1,
  ToothCondition.caries => 2,
  _ => 3,
};

/// Everyone in [activePatientIds] with something still to do, the most
/// serious first and the longest waiting before the rest.
///
/// With [everything], nothing is left out for being recent, watched or a milk
/// tooth, and a finding is listed beside the plan that covers it: what the
/// patient's own report needs.
List<UntreatedPatient> untreated({
  required Iterable<ToothChartEntryModel> chart,
  required Iterable<TreatmentPlanLineItemModel> plans,
  required Iterable<DentalProcedureLogModel> logs,
  required Iterable<Visit> visits,
  required Set<String> activePatientIds,
  required DateTime now,
  Iterable<UntreatedWork> otherWork = const [],
  Iterable<UntreatedClosing> closings = const [],
  bool everything = false,
  Iterable<XrayFinding> xray = const [],
  // Also what was agreed or found too recently to chase yet.
  bool includeNew = false,
}) {
  Map<String, List<T>> by<T>(Iterable<T> all, String Function(T) id) {
    final map = <String, List<T>>{};
    for (final x in all) {
      if (activePatientIds.contains(id(x))) (map[id(x)] ??= []).add(x);
    }
    return map;
  }

  final charts = by(chart.where((e) => !e.isDeleted), (e) => e.patientId);
  final items = by(
    plans.where((p) => !p.isDeleted && !p.pendingDelete),
    (p) => p.patientId,
  );
  final done = by(
    logs.where(
      (l) =>
          !l.isDeleted &&
          !l.pendingDelete &&
          DentalProcedureStatus.fromString(l.status) ==
              DentalProcedureStatus.completed,
    ),
    (l) => l.patientId,
  );
  final others = by(otherWork, (w) => w.patientId);
  final closed = by(closings, (c) => c.patientId);
  final films = by(xray, (f) => f.patientId);
  final seen = by(visits.where((v) => !v.isDeleted), (v) => v.patientId);
  final today = _dayOf(now);

  final out = <UntreatedPatient>[];
  for (final id in {...charts.keys, ...items.keys, ...films.keys}) {
    final own = seen[id] ?? const <Visit>[];
    final found = _ofPatient(
      chart: charts[id] ?? const [],
      plans: items[id] ?? const [],
      logs: done[id] ?? const [],
      others: others[id] ?? const [],
      closings: closed[id] ?? const [],
      xray: films[id] ?? const [],
      visits: own,
      now: now,
      everything: everything,
      includeNew: includeNew,
    );
    if (found.isEmpty) continue;
    DateTime? next;
    for (final v in own) {
      if (v.status != VisitStatus.scheduled ||
          v.scheduledStart.isBefore(today)) {
        continue;
      }
      if (next == null || v.scheduledStart.isBefore(next)) {
        next = v.scheduledStart;
      }
    }
    out.add(UntreatedPatient(patientId: id, items: found, nextVisit: next));
  }
  out.sort((a, b) {
    final r = a.items.first.rank.compareTo(b.items.first.rank);
    if (r != 0) return r;
    final s = a.items.first.since.compareTo(b.items.first.since);
    return s != 0 ? s : a.patientId.compareTo(b.patientId);
  });
  return out;
}

List<UntreatedItem> _ofPatient({
  required List<ToothChartEntryModel> chart,
  required List<TreatmentPlanLineItemModel> plans,
  required List<DentalProcedureLogModel> logs,
  required List<UntreatedWork> others,
  required List<UntreatedClosing> closings,
  required List<XrayFinding> xray,
  required List<Visit> visits,
  required DateTime now,
  required bool everything,
  required bool includeNew,
}) {
  final rows = <String, List<ToothChartEntryModel>>{};
  // The same order the chart itself uses, so the list agrees with it.
  for (final e in ChartTimeline(visits, chart, now: now).visibleAt(null)) {
    (rows[e.toothNumber.trim()] ??= []).add(e);
  }
  ToothChartEntryModel? latest(String tooth) => rows[tooth]?.last;

  List<String> clean(List<String> teeth) => [
    for (final t in teeth)
      if (t.trim().isNotEmpty) t.trim(),
  ];

  final work = <_Done>[
    for (final l in logs)
      (
        type: _typeOf(l.procedureName),
        name: l.procedureName,
        teeth: clean(l.toothNumbers),
        day: _dayOf(l.performedAt),
      ),
    for (final w in others)
      (
        type: _typeOf(w.name),
        name: w.name,
        teeth: clean(w.teeth),
        day: _dayOf(w.at),
      ),
    // Billed from the plan, which is how some clinics mark it done.
    for (final p in plans)
      if (TreatmentPlanItemStatus.fromString(p.status) ==
          TreatmentPlanItemStatus.invoiced)
        (
          type: _typeOf(p.procedureName),
          name: p.procedureName,
          teeth: clean(p.toothNumbers),
          day: _dayOf(p.updatedAt),
        ),
  ];
  // Drawn on the chart without being logged. Only the row that first shows
  // it: saving a note on an old filling is not a new filling.
  for (final MapEntry(key: tooth, value: list) in rows.entries) {
    String? before;
    for (final e in list) {
      final type =
          DentalChart.treatment(e.treatment)?.name ??
          switch (DentalChart.condition(e.condition)) {
            ToothCondition.rootCanal => ToothTreatment.rct.name,
            ToothCondition.restored => ToothTreatment.filling.name,
            _ => null,
          };
      if (type != null && type != before) {
        work.add((
          type: type,
          name: type,
          teeth: [tooth],
          day: _dayOf(e.recordedAt),
        ));
      }
      before = type;
    }
  }

  work.removeWhere((w) => _onlyVisit.hasMatch(w.name));

  bool on(_Done w, String tooth) => w.teeth.contains(tooth);

  /// The teeth of [p] not done yet; null when all of it is.
  List<String>? left(TreatmentPlanLineItemModel p) {
    final type = _typeOf(p.procedureName);
    final from = _dayOf(p.createdAt);
    final since = [
      for (final w in work)
        if (!w.day.isBefore(from)) w,
    ];
    final same = [
      for (final w in since)
        if (_settles(w.type, type)) w,
    ];
    final teeth = clean(p.toothNumbers);
    if (teeth.isEmpty) return same.isEmpty ? const [] : null;
    // Work logged without a tooth number is matched by its kind.
    if (same.any((w) => w.teeth.isEmpty)) return null;
    // One bridge or denture is made for all its teeth at once.
    final whole =
        type == ToothTreatment.bridge.name ||
        _denture.hasMatch(p.procedureName);
    if (whole && same.isNotEmpty) return null;
    final forGap = whole || type == ToothTreatment.implant.name;
    bool open(String tooth) {
      if (same.any((w) => on(w, tooth))) return false;
      if (!forGap &&
          (DentalChart.stateOf(latest(tooth)) == ToothState.missing ||
              since.any(
                (w) => w.type == ToothTreatment.extraction.name && on(w, tooth),
              ))) {
        return false;
      }
      // Saved another way, so it is not coming out.
      return type != ToothTreatment.extraction.name ||
          !since.any(
            (w) =>
                on(w, tooth) &&
                const {'rct', 'crown', 'filling', 'bridge'}.contains(w.type),
          );
    }

    final rest = teeth.where(open).toList();
    return rest.isEmpty ? null : rest;
  }

  final out = <UntreatedItem>[];
  void add({
    required String key,
    required UntreatedGroup group,
    required String label,
    required List<String> teeth,
    required DateTime since,
    required DateTime changed,
    required int rank,
    double price = 0,
    bool xray = false,
  }) {
    final days = _daysBetween(since, now);
    if (!everything && !includeNew && days < group.afterDays) return;
    // A row closed before the finding last changed says nothing about it.
    if (closings.any(
      (c) => c.keys.contains(key) && c.holds(now) && !c.at.isBefore(changed),
    )) {
      return;
    }
    out.add(
      UntreatedItem(
        key: key,
        group: group,
        label: label,
        teeth: teeth,
        since: since,
        rank: rank,
        older: days > kUntreatedOlderDays,
        price: price,
        xray: xray,
      ),
    );
  }

  final covered = <String>{};
  var gumsCovered = false;
  final sameWork = <String>{};
  final open = [...plans]
    ..sort((a, b) {
      // An agreed item stands for the same work suggested twice.
      int s(TreatmentPlanLineItemModel p) =>
          TreatmentPlanItemStatus.fromString(p.status) ==
              TreatmentPlanItemStatus.accepted
          ? 0
          : 1;
      final c = s(a).compareTo(s(b));
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
  for (final p in open) {
    final status = TreatmentPlanItemStatus.fromString(p.status);
    final group = switch (status) {
      TreatmentPlanItemStatus.accepted => UntreatedGroup.agreed,
      TreatmentPlanItemStatus.proposed => UntreatedGroup.suggested,
      _ => null,
    };
    if (group == null) continue;
    final teeth = left(p);
    if (teeth == null) continue;
    final type = _typeOf(p.procedureName);
    covered.addAll(teeth);
    if (_gumWork.contains(type)) gumsCovered = true;
    if (!sameWork.add('$type/${([...teeth]..sort()).join(',')}')) continue;
    final name = p.procedureName.trim();
    final since = group == UntreatedGroup.agreed ? p.updatedAt : p.createdAt;
    var rank = type == ToothTreatment.rct.name ? 0 : 3;
    for (final t in teeth) {
      final r = _rankOf(DentalChart.condition(latest(t)?.condition));
      if (r < rank) rank = r;
    }
    add(
      key: 'plan:${p.id}',
      group: group,
      label: name.isEmpty ? 'Treatment' : name,
      teeth: teeth,
      since: since,
      changed: p.createdAt,
      rank: rank,
      price: p.estimatedPrice,
    );
  }

  /// The patient said no to it after it was found.
  bool declined(
    DateTime since,
    bool Function(String type, List<String>) test,
  ) => plans.any(
    (p) =>
        TreatmentPlanItemStatus.fromString(p.status) ==
            TreatmentPlanItemStatus.declined &&
        !_dayOf(p.updatedAt).isBefore(_dayOf(since)) &&
        test(_typeOf(p.procedureName), clean(p.toothNumbers)),
  );

  /// Whether work since [from] has dealt with [c] on [tooth].
  bool treatedSince(String tooth, ToothCondition c, DateTime from) {
    final day = _dayOf(from);
    return work.any(
      (w) =>
          !w.day.isBefore(day) &&
          (c == ToothCondition.boneLoss
              ? _gumWork.contains(w.type)
              : on(w, tooth) && _treats(w, c)),
    );
  }

  /// The earliest film that already showed what [tooth] is charted with,
  /// with nothing in between: a row closed back then stays closed.
  DateTime? onFilm(String tooth, ToothCondition c, DateTime changed) {
    DateTime? first;
    for (final f in xray) {
      if (f.tooth != tooth || f.condition != c || !f.at.isBefore(changed)) {
        continue;
      }
      if (treatedSince(tooth, c, f.at) ||
          rows[tooth]!.any(
            (e) =>
                !_dayOf(e.recordedAt).isBefore(_dayOf(f.at)) &&
                (DentalChart.condition(e.condition) != c ||
                    DentalChart.stateOf(e) != ToothState.needsCare),
          )) {
        continue;
      }
      if (first == null || f.at.isBefore(first)) first = f.at;
    }
    return first;
  }

  final gums =
      <({String tooth, DateTime since, DateTime changed, bool xray})>[];
  for (final MapEntry(key: tooth, value: list) in rows.entries) {
    final current = list.last;
    final condition = DentalChart.condition(current.condition);
    if (condition == null ||
        !(everything
            ? DentalChart.stateOf(current) == ToothState.needsCare
            : untreatedCounts(tooth, current))) {
      continue;
    }
    // When it first needed care, and when it became what it is now.
    var since = current.recordedAt;
    var changed = current.recordedAt;
    var same = true;
    for (final e in list.reversed) {
      if (DentalChart.stateOf(e) != ToothState.needsCare) break;
      since = e.recordedAt;
      same = same && DentalChart.condition(e.condition) == condition;
      if (same) changed = e.recordedAt;
    }
    final film = onFilm(tooth, condition, changed);
    if (film != null) {
      changed = film;
      if (film.isBefore(since)) since = film;
    }
    if (condition == ToothCondition.boneLoss) {
      gums.add((tooth: tooth, since: since, changed: changed, xray: false));
      continue;
    }
    if (!everything && covered.contains(tooth)) continue;
    // The chart may say "needs care" again after work: then it still does.
    final last = _dayOf(current.recordedAt);
    if (work.any(
      (w) => on(w, tooth) && !w.day.isBefore(last) && _treats(w, condition),
    )) {
      continue;
    }
    if (declined(since, (_, teeth) => teeth.contains(tooth))) continue;
    add(
      key: 'tooth:$tooth:${condition.name}',
      group: UntreatedGroup.noPlan,
      label: DentalChart.conditionLabel(condition),
      teeth: [tooth],
      since: since,
      changed: changed,
      rank: _rankOf(condition),
    );
  }

  // Seen on a film and not on the chart. Of several films, the first that
  // nothing has settled since.
  final filmed = <String>{};
  for (final f in [...xray]..sort((a, b) => a.at.compareTo(b.at))) {
    final c = f.condition;
    final bone = c == ToothCondition.boneLoss;
    final current = latest(f.tooth);
    if (current != null) {
      // The chart speaks for it: it says the same and is still open, or it
      // was written on or after the film.
      if (DentalChart.condition(current.condition) == c &&
          DentalChart.stateOf(current) == ToothState.needsCare &&
          !treatedSince(f.tooth, c, current.recordedAt)) {
        continue;
      }
      if (!_dayOf(current.recordedAt).isBefore(_dayOf(f.at))) continue;
    }
    if (treatedSince(f.tooth, c, f.at) ||
        (!bone && !everything && covered.contains(f.tooth)) ||
        declined(
          f.at,
          (type, teeth) =>
              bone ? _gumWork.contains(type) : teeth.contains(f.tooth),
        ) ||
        !filmed.add('${f.tooth}:${c.name}')) {
      continue;
    }
    if (bone) {
      gums.add((tooth: f.tooth, since: f.at, changed: f.at, xray: true));
      continue;
    }
    add(
      key: 'tooth:${f.tooth}:${c.name}',
      group: UntreatedGroup.noPlan,
      label: DentalChart.conditionLabel(c),
      teeth: [f.tooth],
      since: f.at,
      changed: f.at,
      rank: _rankOf(c),
      xray: true,
    );
  }

  // Bone loss is one treatment, however many teeth show it.
  if (everything || !gumsCovered) {
    // Charted teeth already dealt with don't come back with a new film.
    final charted = gums.where((g) => !g.xray).toList();
    if (charted.isNotEmpty) {
      var since = charted.first.since, changed = charted.first.changed;
      for (final g in charted) {
        if (g.since.isBefore(since)) since = g.since;
        if (g.changed.isAfter(changed)) changed = g.changed;
      }
      if (treatedSince('', ToothCondition.boneLoss, changed) ||
          declined(since, (type, _) => _gumWork.contains(type))) {
        gums.removeWhere((g) => !g.xray);
      }
    }
    if (gums.isNotEmpty) {
      gums.sort((a, b) => a.tooth.compareTo(b.tooth));
      var since = gums.first.since, changed = gums.first.changed;
      for (final g in gums) {
        if (g.since.isBefore(since)) since = g.since;
        if (g.changed.isAfter(changed)) changed = g.changed;
      }
      add(
        key: 'gums',
        group: UntreatedGroup.noPlan,
        label: gums.length == 1 ? 'Bone loss' : 'Gum treatment',
        teeth: [for (final g in gums) g.tooth],
        since: since,
        changed: changed,
        rank: 3,
        xray: gums.any((g) => g.xray),
      );
    }
  }

  out.sort((a, b) {
    if (a.older != b.older) return a.older ? 1 : -1;
    final r = a.rank.compareTo(b.rank);
    return r != 0 ? r : a.since.compareTo(b.since);
  });
  return out;
}
