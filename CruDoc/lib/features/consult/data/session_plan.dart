import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';

/// What is meant to happen in one session (kind `sessionPlan`). Written at
/// the end of the session before, or while the session runs.
class SessionPlan {
  const SessionPlan({
    this.record,
    this.treatment = '',
    this.exercises = '',
    this.check = '',
  });

  SessionPlan.of(DentalRecord r)
    : this(
        record: r,
        treatment: r.str('treatment'),
        exercises: r.str('exercises'),
        check: r.str('check'),
      );

  final DentalRecord? record;
  final String treatment;
  final String exercises;

  /// What to measure or ask about again.
  final String check;

  bool get isEmpty => treatment.isEmpty && exercises.isEmpty && check.isEmpty;

  /// The session it was used in; empty while it waits.
  String get session => record?.str('session') ?? '';

  /// The session it was written at the end of.
  String get from => record?.str('from') ?? '';

  bool sameWords(SessionPlan o) =>
      treatment == o.treatment && exercises == o.exercises && check == o.check;

  /// These words, kept as [patientId]'s plan: over [record] when there is one.
  DentalRecord toRecord(
    String patientId, {
    required String session,
    required String from,
  }) {
    final data = {
      'session': session,
      'from': from,
      'treatment': treatment,
      'exercises': exercises,
      'check': check,
    };
    return record?.copyWith(data: data) ??
        DentalRecord.create(patientId, RecKind.sessionPlan, data);
  }
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

List<SessionPlan> _newest(Iterable<DentalRecord> recs) => [
  for (final r in [...recs]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
    SessionPlan.of(r),
];

/// The plan for the session [key] (a visit or a token id): the one already
/// used in it, else the one waiting from last time, else what was put on the
/// 3D body for this visit beforehand. Null when nothing was planned.
///
/// A plan older than [lastSeen], the last finished visit, was for that visit
/// and is not brought up again.
SessionPlan? planFor(
  Iterable<DentalRecord> plans,
  String key, {
  DateTime? lastSeen,
  Iterable<DentalRecord> body = const [],
}) {
  final all = _newest(plans);
  final own = all.where((p) => p.session == key).firstOrNull;
  if (own != null) return own;
  final waiting = all
      .where(
        (p) =>
            p.session.isEmpty &&
            p.from != key &&
            !p.isEmpty &&
            (lastSeen == null ||
                !_day(p.record!.recordedAt).isBefore(_day(lastSeen))),
      )
      .firstOrNull;
  if (waiting != null) return waiting;
  final drawn = body.where((r) => r.str('visitId') == key).firstOrNull;
  return drawn == null ? null : _fromBody(drawn);
}

/// The plan for the session after [key], when it was begun already.
SessionPlan? planAfter(Iterable<DentalRecord> plans, String key) =>
    _newest(plans).where((p) => p.session.isEmpty && p.from == key).firstOrNull;

BodySession _session(DentalRecord r) => BodySession(
  visitId: r.str('visitId'),
  at: r.recordedAt,
  label: '',
  record: r,
);

/// Something was put into the 3D body session [r].
bool sessionHolds(DentalRecord r) => !_session(r).isEmpty;

SessionPlan? _fromBody(DentalRecord r) {
  final s = _session(r);
  if (s.isEmpty) return null;
  String line(String name, String rest) => rest.isEmpty ? name : '$name: $rest';
  return SessionPlan(
    treatment: [for (final t in s.treatments) line(t.name, t.where)].join('\n'),
    exercises: [
      for (final e in s.exercises) line(e.name, e.doseText),
    ].join('\n'),
  );
}
