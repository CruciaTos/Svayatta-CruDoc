/// When the clinic sees patients. Pure; stored at
/// `clinics/{tenant}/doc_settings/hours`.
library;

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';

/// One sitting on a weekday, in minutes from midnight.
class HoursSpan {
  const HoursSpan(this.start, this.end);
  final int start;
  final int end;

  int get minutes => end - start;
}

/// A stretch a doctor has said they won't be there.
class Away {
  const Away(this.doctorUid, this.from, this.to);
  final String doctorUid;
  final DateTime from;
  final DateTime to;

  bool overlaps(DateTime start, DateTime end) =>
      start.isBefore(to) && end.isAfter(from);
}

/// A week of sittings. A weekday with no spans is a day off.
typedef WeekHours = Map<int, List<HoursSpan>>;

class WorkingHours {
  const WorkingHours({
    required this.clinic,
    this.doctors = const {},
    this.parallel = 1,
    this.lengths = const {},
    this.confirmed = false,
    this.away = const [],
  });

  /// Used by every doctor without their own entry.
  final WeekHours clinic;
  final Map<String, WeekHours> doctors;

  /// Patients one doctor sees at the same time (chairs, therapy beds).
  final int parallel;

  /// Visit length the clinic accepted per treatment (lower-case name).
  final Map<String, int> lengths;

  /// False while the hours are only guessed from past bookings.
  final bool confirmed;

  /// Leave and early exits.
  final List<Away> away;

  bool isAway(String doctorUid, DateTime start, DateTime end) =>
      away.any((a) => a.doctorUid == doctorUid && a.overlaps(start, end));

  /// The sittings of [day] for [doctorUid], as date-times, without leave.
  List<({DateTime start, DateTime end})> sessions(
    String doctorUid,
    DateTime day,
  ) {
    final week = doctors[doctorUid] ?? clinic;
    DateTime at(int m) => DateTime(day.year, day.month, day.day, 0, m);
    var open = [
      for (final s in week[day.weekday] ?? const <HoursSpan>[])
        if (s.end > s.start) (start: at(s.start), end: at(s.end)),
    ];
    for (final a in away) {
      if (a.doctorUid != doctorUid) continue;
      open = [
        for (final s in open)
          if (!a.overlaps(s.start, s.end))
            s
          else ...[
            if (s.start.isBefore(a.from)) (start: s.start, end: a.from),
            if (s.end.isAfter(a.to)) (start: a.to, end: s.end),
          ],
      ];
    }
    return open;
  }

  int openMinutes(String doctorUid, DateTime day) => sessions(
    doctorUid,
    day,
  ).fold(0, (sum, s) => sum + s.end.difference(s.start).inMinutes);

  WorkingHours copyWith({
    WeekHours? clinic,
    Map<String, WeekHours>? doctors,
    int? parallel,
    Map<String, int>? lengths,
    bool? confirmed,
    List<Away>? away,
  }) => WorkingHours(
    clinic: clinic ?? this.clinic,
    doctors: doctors ?? this.doctors,
    parallel: parallel ?? this.parallel,
    lengths: lengths ?? this.lengths,
    confirmed: confirmed ?? this.confirmed,
    away: away ?? this.away,
  );

  Map<String, dynamic> toMap() => {
    'clinic': _weekToMap(clinic),
    'doctors': {for (final e in doctors.entries) e.key: _weekToMap(e.value)},
    'parallel': parallel,
    'lengths': lengths,
    'confirmed': confirmed,
    'away': [
      for (final a in away)
        {
          'doctor': a.doctorUid,
          'from': a.from.millisecondsSinceEpoch,
          'to': a.to.millisecondsSinceEpoch,
        },
    ],
  };

  static WorkingHours fromMap(Map<String, dynamic> m) => WorkingHours(
    clinic: _weekFromMap(m['clinic']),
    doctors: {
      if (m['doctors'] case final Map<dynamic, dynamic> d)
        for (final e in d.entries) '${e.key}': _weekFromMap(e.value),
    },
    parallel: ((m['parallel'] as num?)?.toInt() ?? 1).clamp(
      1,
      kMaxOverlappingVisits,
    ),
    lengths: {
      if (m['lengths'] case final Map<dynamic, dynamic> l)
        for (final e in l.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
    },
    confirmed: m['confirmed'] == true,
    away: [
      if (m['away'] case final List<dynamic> list)
        for (final a in list)
          if (a is Map && a['from'] is num && a['to'] is num)
            Away(
              '${a['doctor'] ?? ''}',
              DateTime.fromMillisecondsSinceEpoch((a['from'] as num).toInt()),
              DateTime.fromMillisecondsSinceEpoch((a['to'] as num).toInt()),
            ),
    ],
  );

  static Map<String, dynamic> _weekToMap(WeekHours w) => {
    for (final e in w.entries)
      '${e.key}': [
        for (final s in e.value) {'from': s.start, 'to': s.end},
      ],
  };

  static WeekHours _weekFromMap(Object? raw) => {
    if (raw is Map)
      for (final e in raw.entries)
        if (int.tryParse('${e.key}') case final int day when e.value is List)
          day: [
            for (final s in e.value as List)
              if (s is Map)
                HoursSpan(
                  (s['from'] as num?)?.toInt() ?? 0,
                  (s['to'] as num?)?.toInt() ?? 0,
                ),
          ],
  };

  /// A first guess from the last 8 weeks of bookings, for the doctor to
  /// confirm. Without history: Monday to Saturday, 10 am to 7 pm.
  static WorkingHours infer(List<Visit> visits, DateTime now) {
    final from = now.subtract(const Duration(days: 56));
    final starts = <int, List<int>>{};
    final ends = <int, List<int>>{};
    var overlapped = 0;
    final live = [
      for (final v in visits)
        if (!v.isDeleted &&
            v.status != VisitStatus.cancelled &&
            v.scheduledStart.isAfter(from) &&
            v.scheduledStart.isBefore(now))
          v,
    ]..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    Visit? previous;
    for (final v in live) {
      final s = v.scheduledStart.hour * 60 + v.scheduledStart.minute;
      (starts[v.scheduledStart.weekday] ??= []).add(s);
      (ends[v.scheduledStart.weekday] ??= []).add(s + v.durationMinutes);
      final p = previous;
      if (p != null &&
          p.attendingDoctorUid == v.attendingDoctorUid &&
          (v.groupId == null || v.groupId != p.groupId) &&
          p.overlapsWith(v)) {
        overlapped++;
      }
      previous = v;
    }

    final week = <int, List<HoursSpan>>{};
    for (var day = DateTime.monday; day <= DateTime.sunday; day++) {
      final s = starts[day];
      if (s == null || s.length < 2) continue;
      s.sort();
      final e = ends[day]!..sort();
      // Ignore the odd 6 am or midnight entry.
      final first = s[(s.length * 0.05).floor()];
      final last = e[((e.length - 1) * 0.95).round()];
      week[day] = [HoursSpan(first ~/ 60 * 60, (last + 59) ~/ 60 * 60)];
    }
    if (week.isEmpty) {
      for (var day = DateTime.monday; day <= DateTime.saturday; day++) {
        week[day] = const [HoursSpan(10 * 60, 19 * 60)];
      }
    }
    return WorkingHours(
      clinic: week,
      // Routine double-booking means more than one chair, not congestion.
      parallel: live.length >= 20 && overlapped / live.length > 0.25 ? 2 : 1,
    );
  }
}
