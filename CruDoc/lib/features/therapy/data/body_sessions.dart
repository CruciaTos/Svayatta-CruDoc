import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';

/// A treatment given in a session: which one, and where on the body.
class SessionTreatment {
  const SessionTreatment(this.data);

  /// `{id, name, area, side, place, at?, n?, part?}`, as the 3D page made it.
  final Map<String, dynamic> data;

  String get id => data['id'] as String? ?? '';
  String get key => treatmentKey(data);
  String get name => data['name'] as String? ?? '';

  /// "Shoulder, right".
  String get where => [
    data['place'] as String? ?? '',
    if (data['side'] == 'L') 'left' else if (data['side'] == 'R') 'right',
  ].where((s) => s.isNotEmpty).join(', ');
}

/// One session on the 3D body: a visit, or a day without one.
class BodySession {
  const BodySession({
    required this.visitId,
    required this.at,
    required this.label,
    this.record,
  });

  /// Empty when the day has no visit.
  final String visitId;
  final DateTime at;

  /// "Today", "Fri 26 Dec".
  final String label;
  final DentalRecord? record;

  /// The same session keeps its key when its record is saved.
  String get key =>
      visitId.isNotEmpty ? visitId : '${at.year}-${at.month}-${at.day}';

  List<Map<String, dynamic>> _list(String k) => [
    for (final e in (record?.data[k] as List? ?? const []))
      Map<String, dynamic>.from(e as Map),
  ];

  List<HepItem> get exercises => [
    for (final e in _list('exercises')) HepItem.fromJson(e),
  ];
  List<SessionTreatment> get treatments => [
    for (final t in _list('treatments')) SessionTreatment(t),
  ];

  /// What each treatment used up, by [SessionTreatment.key].
  Map<String, List<Supply>> get supplies => suppliesOf(record?.data);

  /// Why a treatment marked "Do not use" was given, by
  /// [SessionTreatment.key].
  Map<String, String> get reasons => {
    for (final e in (record?.data['reasons'] as Map? ?? const {}).entries)
      '${e.key}': '${e.value}',
  };

  /// When it last went to the patient, if it did.
  DateTime? get sentAt => DateTime.tryParse(record?.str('sentAt') ?? '');

  bool get isEmpty => exercises.isEmpty && treatments.isEmpty;

  /// "2 exercises, 1 treatment", or empty.
  String get summary {
    String n(int c, String w) => c == 0 ? '' : '$c $w${c == 1 ? '' : 's'}';
    return [
      n(_list('exercises').length, 'exercise'),
      n(_list('treatments').length, 'treatment'),
    ].where((s) => s.isNotEmpty).join(', ');
  }
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// One patient's 3D body records: the live chart, and what each session held.
///
/// The chart (`muscleChart`) is how the patient is now. A session
/// (`physioSession`) keeps its own exercises and treatments, and the findings
/// as they stood that day, so changing one session never rewrites another.
class BodySessionBook {
  BodySessionBook({
    required this.repo,
    required this.doctorId,
    required this.patientId,
    required this.clock,
    this.visits = const [],
    this.supplies,
    this.machines,
    this.onError,
  });

  final DentalRecordsRepository repo;
  final String doctorId;
  final String patientId;
  final DateTime Function() clock;
  final void Function(Object error)? onError;

  /// Fills in what each treatment uses and takes it off the stock.
  final SupplyStore? supplies;

  /// Keeps the electrotherapy log in step with the treatments.
  final SessionMachineLog? machines;

  /// The patient's visits; may arrive after the records do.
  List<Visit> visits;

  DentalRecord? _chart;
  List<DentalRecord> _records = [];
  Future<void> _saving = Future.value();

  /// Done when everything changed so far is stored.
  Future<void> get saved => _saving;

  Future<void> load() async {
    await supplies?.load();
    final chart = await repo.forPatient(
      doctorId,
      patientId,
      RecKind.muscleChart,
    );
    chart.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _chart = chart.firstOrNull;
    _records = await repo.forPatient(
      doctorId,
      patientId,
      RecKind.physioSession,
    );
    // Two devices can each start a record for one visit: the newest wins.
    _records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// Every session, newest first. Today is always one, visit or not.
  List<BodySession> get sessions {
    final now = clock();
    final today = _day(now);
    final live = [
      for (final v in visits)
        if (v.status != VisitStatus.cancelled) v,
    ]..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    final used = <String>{};
    final perDay = <DateTime, int>{};
    for (final v in live) {
      perDay.update(_day(v.scheduledStart), (n) => n + 1, ifAbsent: () => 1);
    }
    final out = <BodySession>[];
    for (final v in live) {
      final day = _day(v.scheduledStart);
      final record =
          _records.where((r) => r.str('visitId') == v.id).firstOrNull ??
          // Recorded that day before the visit was booked.
          _records
              .where(
                (r) =>
                    r.str('visitId').isEmpty &&
                    _day(r.recordedAt) == day &&
                    !used.contains(r.id),
              )
              .firstOrNull;
      if (record != null) used.add(record.id);
      out.add(
        BodySession(
          visitId: v.id,
          at: v.scheduledStart,
          label: _label(v.scheduledStart, now, time: perDay[day]! > 1),
          record: record,
        ),
      );
    }
    // Days with a record and no visit, or whose visit was cancelled.
    final claimed = {for (final v in live) v.id};
    for (final r in _records) {
      if (used.contains(r.id) || claimed.contains(r.str('visitId'))) continue;
      final day = _day(r.recordedAt);
      if (r.str('visitId').isEmpty &&
          out.any((s) => s.visitId.isEmpty && _day(s.at) == day)) {
        continue;
      }
      out.add(
        BodySession(
          visitId: r.str('visitId'),
          at: r.recordedAt,
          label: _label(r.recordedAt, now),
          record: r,
        ),
      );
    }
    if (!out.any((s) => _day(s.at) == today)) {
      out.add(BodySession(visitId: '', at: now, label: 'Today'));
    }
    return out..sort((a, b) => b.at.compareTo(a.at));
  }

  static String _label(DateTime d, DateTime now, {bool time = false}) {
    final day = _day(d);
    final text = day == _day(now)
        ? 'Today'
        : DateFormat(d.year == now.year ? 'EEE d MMM' : 'd MMM yyyy').format(d);
    return time ? '$text, ${DateFormat('h:mm a').format(d)}' : text;
  }

  /// Today's session; with several, the one nearest to now.
  BodySession get today {
    final now = clock();
    final all = sessions.where((s) => _day(s.at) == _day(now)).toList()
      ..sort(
        (a, b) =>
            a.at.difference(now).abs().compareTo(b.at.difference(now).abs()),
      );
    return all.first;
  }

  BodySession byKey(String? key) =>
      sessions.where((s) => s.key == key).firstOrNull ?? today;

  bool _past(BodySession s) => _day(s.at).isBefore(_day(clock()));

  /// The findings as they stood at [s]: the live chart from today on. For a
  /// past session, its own copy, else the last one before it.
  List<BodyFinding> findings(BodySession s) {
    List<BodyFinding> read(DentalRecord? r) => [
      for (final f in (r?.data['findings'] as List? ?? const []))
        BodyFinding.fromJson(Map<String, dynamic>.from(f as Map)),
    ];
    if (!_past(s)) return read(_chart);
    if (s.record?.data['findings'] != null) return read(s.record);
    final end = _day(s.at).add(const Duration(days: 1));
    // The chart has not changed since, so it is how it stood then.
    if (_chart != null && _chart!.updatedAt.isBefore(end)) return read(_chart);
    final earlier = [
      for (final r in _records)
        if (r.data['findings'] != null && r.recordedAt.isBefore(s.at)) r,
    ]..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return read(earlier.firstOrNull);
  }

  /// Changing findings from today on changes the live chart, and today's
  /// session keeps a copy. In a past session only that session changes.
  void setFindings(BodySession s, List<Map<String, dynamic>> list) {
    if (_past(s)) return _put(s, {'findings': list});
    _keepOldChart();
    final data = {'findings': list};
    final chart =
        _chart?.copyWith(data: {..._chart!.data, ...data}) ??
        DentalRecord.create(patientId, RecKind.muscleChart, data);
    _chart = chart;
    _store(chart);
    _put(today, {'findings': list});
  }

  /// A chart made before sessions kept copies: file it under the day it was
  /// made, once, before the first change replaces it.
  void _keepOldChart() {
    final old = _chart;
    if (old == null || _records.any((r) => r.data['findings'] != null)) return;
    final day = _day(old.updatedAt);
    if (!day.isBefore(_day(clock()))) return;
    final session =
        sessions.where((s) => _day(s.at) == day).firstOrNull ??
        BodySession(visitId: '', at: old.updatedAt, label: '');
    _put(session, {
      'findings': [
        for (final f in (old.data['findings'] as List? ?? const []))
          Map<String, dynamic>.from(f as Map),
      ],
    });
  }

  /// What the patient had the time before [s] and does not have in it yet:
  /// suggestions, for the physio to take one by one. None for a past day.
  ({String label, List<HepItem> exercises, List<SessionTreatment> treatments})?
  lastTime(BodySession s) {
    if (_past(s)) return null;
    final last = sessions
        .where((e) => _day(e.at).isBefore(_day(s.at)) && !e.isEmpty)
        .firstOrNull;
    if (last == null) return null;
    final has = {for (final e in s.exercises) e.exerciseId};
    final had = {for (final t in s.treatments) t.key};
    return (
      label: last.label,
      exercises: [
        for (final e in last.exercises)
          if (!has.contains(e.exerciseId)) e,
      ],
      treatments: [
        for (final t in last.treatments)
          if (!had.contains(t.key)) t,
      ],
    );
  }

  void setExercises(BodySession s, List<Map<String, dynamic>> list) =>
      _put(s, {'exercises': list});

  /// [reasons]: why, for the ones now added against the health check.
  void setTreatments(
    BodySession s,
    List<Map<String, dynamic>> list, {
    Map<String, String> reasons = const {},
  }) {
    final old = sessions.where((e) => e.key == s.key).firstOrNull;
    final had = {for (final t in old?.treatments ?? const []) t.key};
    final used = old?.supplies ?? const {};
    final why = {...?old?.reasons, ...reasons};
    final other = [...?used[treatmentKey(kOtherUse)]];
    // What was already said to be used is what the new treatment used.
    List<Supply> kit(Map<String, dynamic> t) => [
      for (final s in _usual(t))
        if (other.indexWhere(s.same) case final i when i >= 0)
          s.copyWith(qty: other.removeAt(i).qty)
        else
          s,
    ];
    _put(s, {
      'treatments': list,
      if (why.isNotEmpty)
        'reasons': {
          for (final t in list) treatmentKey(t): ?why[treatmentKey(t)],
        },
      if (supplies != null)
        'supplies': _json({
          for (final t in list)
            // One from before supplies were kept stays without them.
            treatmentKey(t):
                ?(used[treatmentKey(t)] ??
                (had.contains(treatmentKey(t)) ? null : kit(t))),
          if (other.isNotEmpty) treatmentKey(kOtherUse): other,
        }),
    });
  }

  /// What treatment [t] used the last time this patient had it, else what
  /// the clinic usually takes.
  List<Supply> _usual(Map<String, dynamic> t) {
    final kits = supplies!.kits, id = t['id'] as String? ?? '';
    final past = [..._records]
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    for (final r in past) {
      for (final e in suppliesOf(r.data).entries) {
        if (e.key.split('|').first != id) continue;
        return kits.linked([
          for (final s in e.value) s.open ? s.copyWith(qty: 0) : s,
        ]);
      }
    }
    return kits.linked(kits.usual(id));
  }

  void setSupplies(BodySession s, String key, List<Supply> list) {
    final old = sessions.where((e) => e.key == s.key).firstOrNull;
    if (old?.record == null) return;
    _put(s, {
      'supplies': _json({...old!.supplies, key: list}),
    });
  }

  /// What was really used in [s]: each amount replaces what the session had
  /// for that supply, or with `more` comes on top. Returns what it had before,
  /// for [putBack].
  Map<String, List<Supply>> use(
    BodySession s,
    List<({Supply supply, int? qty, bool more})> list,
  ) {
    final old = byKey(s.key).supplies;
    final next = {
      for (final e in old.entries) e.key: [...e.value],
    };
    for (final u in list) {
      var first = true;
      for (final l in next.values) {
        for (final (i, h) in l.indexed) {
          if (!h.same(u.supply)) continue;
          final said = u.qty ?? h.qty;
          l[i] = h.copyWith(
            qty: first
                ? (u.more ? h.qty + said : said)
                : (u.more || u.qty == null ? h.qty : 0),
            itemId: u.supply.itemId.isEmpty ? null : u.supply.itemId,
          );
          first = false;
        }
      }
      if (first) {
        (next[treatmentKey(kOtherUse)] ??= []).add(
          u.supply.copyWith(qty: u.qty ?? 0),
        );
      }
    }
    _put(s, {'supplies': _json(next)});
    return old;
  }

  void putBack(BodySession s, Map<String, List<Supply>> before) =>
      _put(s, {'supplies': _json(before)});

  static Map<String, dynamic> _json(Map<String, List<Supply>> m) => {
    for (final e in m.entries) e.key: [for (final s in e.value) s.toJson()],
  };

  /// Notes when [s] went to the patient; null when their link was closed.
  void setSent(BodySession s, DateTime? at) {
    final old = sessions.where((e) => e.key == s.key).firstOrNull?.record;
    if (old == null) return;
    final next = old.copyWith(
      data: {...old.data, 'sentAt': at?.toIso8601String() ?? ''},
    );
    _records = [
      next,
      for (final r in _records)
        if (r.id != next.id) r,
    ];
    _store(next, was: old);
  }

  void _put(BodySession s, Map<String, dynamic> change) {
    final old = sessions.where((e) => e.key == s.key).firstOrNull?.record;
    // Nothing to write down about a session nothing was given in.
    if (old == null &&
        change.values.every(
          (v) => v is List ? v.isEmpty : (v as Map).isEmpty,
        )) {
      return;
    }
    final data = {...?old?.data, 'visitId': s.visitId, ...change};
    final next =
        old?.copyWith(data: data, recordedAt: s.at) ??
        DentalRecord.create(patientId, RecKind.physioSession, data, at: s.at);
    _records = [
      next,
      for (final r in _records)
        if (r.id != next.id) r,
    ];
    _store(next, was: old);
  }

  /// One after the other, so an older copy never lands on a newer one.
  void _store(DentalRecord r, {DentalRecord? was}) {
    _saving = _saving.then((_) async {
      try {
        await repo.save(doctorId, r);
        if (r.kind == RecKind.physioSession) {
          await supplies?.take(was, r);
          await machines?.follow(was, r);
        }
      } catch (e) {
        onError?.call(e);
      }
    });
  }
}
