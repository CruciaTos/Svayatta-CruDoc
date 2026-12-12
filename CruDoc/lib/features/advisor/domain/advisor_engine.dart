/// Turns the clinic's data into ranked suggestions. Pure.
library;

import 'dart:math' as math;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/learned_durations.dart';
import 'package:doctor_management_app/features/advisor/domain/reschedule_planner.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:intl/intl.dart';

const int _maxRows = 8;

/// Assumed length of a walk-in, which has no booked duration.
const int kWalkInMinutes = 15;
const int kUrgentMinutes = 15;

/// How far past the leave new times are looked for.
const int _leaveSearchDays = 14;

/// Treatments that should not start without a consent on file.
const _consentTreatments = [
  'extraction',
  'implant',
  'root canal',
  'rct',
  'surgery',
  'sedation',
];

/// Most urgent first.
List<Advice> advise(AdvisorSnapshot snapshot) => _Advisor(snapshot).run();

final _timeFormat = DateFormat('h:mm a', 'en_US');
final _dayFormat = DateFormat('EEE d MMM', 'en_US');
final _whenFormat = DateFormat('EEE d MMM, h:mm a', 'en_US');
final _rupees = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
);

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);
DateTime _plus(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);
String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
String _capital(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
int _nearestFive(int minutes) => (minutes / 5).round() * 5;

/// Someone who should be asked to come back.
typedef _Due = ({DateTime? date, String text});

class _Advisor {
  _Advisor(this.s)
    : now = s.now,
      today = _dayOf(s.now),
      hours = s.hours,
      learned = LearnedDurations.learn(s.queue, s.visits);

  final AdvisorSnapshot s;
  final DateTime now;
  final DateTime today;
  final WorkingHours hours;
  final LearnedDurations learned;
  final _out = <Advice>[];

  /// Everything not deleted, in time order.
  late final List<Visit> visits = [
    for (final v in s.visits)
      if (!v.isDeleted) v,
  ]..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));

  late final Map<String, Visit> byId = {for (final v in visits) v.id: v};

  late final Map<DateTime, List<Visit>> byDay = () {
    final map = <DateTime, List<Visit>>{};
    for (final v in visits) {
      (map[_dayOf(v.scheduledStart)] ??= []).add(v);
    }
    return map;
  }();

  late final List<QueueEntry> queue = [
    for (final q in s.queue)
      if (!q.isDeleted) q,
  ];

  /// Queue entries per linked visit.
  late final Map<String, List<QueueEntry>> linked = () {
    final map = <String, List<QueueEntry>>{};
    for (final q in queue) {
      final id = q.linkedVisitId;
      if (id != null && id.isNotEmpty) (map[id] ??= []).add(q);
    }
    return map;
  }();

  /// Doctors with bookings in the last 30 days or ahead.
  late final List<String> doctors = () {
    final from = _plus(today, -30);
    final found = <String>{
      for (final v in visits)
        if (v.status != VisitStatus.cancelled &&
            !v.scheduledStart.isBefore(from))
          v.attendingDoctorUid,
    };
    return found.isEmpty ? [''] : (found.toList()..sort());
  }();

  /// Patients with a visit still to happen, today included.
  late final Set<String> upcoming = {
    for (final v in visits)
      if (v.status == VisitStatus.scheduled &&
          !v.scheduledStart.isBefore(today))
        v.patientId,
  };

  late final Map<String, DateTime> lastCompleted = {
    for (final v in visits)
      if (v.status == VisitStatus.completed) v.patientId: v.scheduledStart,
  };

  /// Overdue follow-ups and due recalls with nothing booked, newest first.
  late final Map<String, _Due> overdue = () {
    final found = <(String, DateTime, String)>[];
    void consider(AdvisorFact f, DateTime day, String text) {
      if (upcoming.contains(f.patientId)) return;
      final seen = lastCompleted[f.patientId];
      if (seen != null && !seen.isBefore(day)) return;
      found.add((f.patientId, day, text));
    }

    for (final f in s.followUps) {
      if (f.date == null) continue;
      final day = _dayOf(f.date!);
      if (!day.isBefore(today) || day.isBefore(_plus(today, -60))) continue;
      consider(f, day, 'Follow-up was due ${_dayFormat.format(day)}');
    }
    for (final f in s.recalls) {
      if (f.date == null) continue;
      final day = _dayOf(f.date!);
      if (day.isAfter(today)) continue;
      final what = f.label.trim().isEmpty ? '' : ': ${f.label.trim()}';
      consider(f, day, 'Recall due ${_dayFormat.format(day)}$what');
    }
    found.sort((a, b) => b.$2.compareTo(a.$2));
    final map = <String, _Due>{};
    for (final (patient, day, text) in found) {
      map.putIfAbsent(patient, () => (date: day, text: text));
    }
    return map;
  }();

  /// Stalled packages with nothing booked, one per patient.
  late final Map<String, AdvisorFact> stalled = {
    for (final f in s.stalledPackages)
      if (!upcoming.contains(f.patientId)) f.patientId: f,
  };

  List<Advice> run() {
    final congested = _congestion();
    _runningLate();
    _labNotBack();
    _freedSlot();
    _noShowRisk();
    _oldDues();
    _unbilled();
    _consentMissing();
    _noPhone();
    _followUpOverdue();
    _treatmentNotBooked();
    _stalledPackage();
    _quietDay();
    _busyDay(congested);
    _visitLength();
    _walkInHours();
    _lateStart();
    _homeRoute();
    _confirmHours();

    final order = [for (var i = 0; i < _out.length; i++) i]
      ..sort((a, b) {
        final x = _out[a], y = _out[b];
        var c = x.urgency.index.compareTo(y.urgency.index);
        if (c == 0) c = x.kind.index.compareTo(y.kind.index);
        return c != 0 ? c : a.compareTo(b);
      });
    return [for (final i in order) _out[i]];
  }

  // Shared helpers.

  void _add(
    AdviceKind kind,
    AdviceUrgency urgency, {
    required Iterable<String> facts,
    required String title,
    required String reason,
    required List<AdviceRow> rows,
  }) {
    if (rows.isEmpty) return;
    _out.add(
      Advice(
        id: '${kind.name}:${facts.join(',')}',
        kind: kind,
        urgency: urgency,
        title: title,
        reason: reason,
        rows: rows.take(_maxRows).toList(),
      ),
    );
  }

  String _name(String patientId) {
    final name = s.patients[patientId]?.name.trim() ?? '';
    return name.isEmpty ? 'Patient' : name;
  }

  /// " for Dr X", only when the clinic has more than one doctor.
  String _forDoctor(String uid) {
    if (s.doctorNames.values.toSet().length < 2) return '';
    final name = s.doctorNames[uid]?.trim() ?? '';
    return name.isEmpty ? '' : ' for $name';
  }

  String _dayWord(DateTime day) {
    if (day == today) return 'today';
    if (day == _plus(today, 1)) return 'tomorrow';
    return _dayFormat.format(day);
  }

  List<Visit> _scheduledOn(DateTime day) => [
    for (final v in byDay[day] ?? const <Visit>[])
      if (v.status == VisitStatus.scheduled) v,
  ];

  /// One doctor's appointments on [day], as the planner sees them.
  List<Block> _blocks(String doctor, DateTime day) {
    final groups = <String, List<Visit>>{};
    for (final v in _scheduledOn(day)) {
      if (v.attendingDoctorUid != doctor) continue;
      final group = v.groupId;
      final key = group == null || group.isEmpty ? 'v:${v.id}' : 'g:$group';
      (groups[key] ??= []).add(v);
    }

    final isToday = day == today;
    final blocks = <Block>[];
    for (final members in groups.values) {
      final entries = [for (final v in members) ...?linked[v.id]];
      if (entries.isNotEmpty &&
          entries.every(
            (q) =>
                q.status == QueueStatus.completed ||
                q.status == QueueStatus.cancelled,
          )) {
        continue;
      }
      final booked = members.first.scheduledStart;
      // Long past and never checked in: not someone waiting for a chair.
      if (isToday &&
          entries.isEmpty &&
          booked.isBefore(
            now.subtract(const Duration(minutes: kWaitLimitMinutes)),
          )) {
        continue;
      }
      // An urgent booked patient who is here goes next.
      final urgentEntry = isToday
          ? entries
                .where(
                  (q) =>
                      q.priority == QueuePriority.urgent &&
                      (q.status == QueueStatus.waiting ||
                          q.status == QueueStatus.called) &&
                      hasArrived(q, now),
                )
                .firstOrNull
          : null;
      DateTime? startedAt;
      if (isToday) {
        for (final q in entries) {
          if (q.status == QueueStatus.inConsultation) {
            startedAt ??= q.consultationStartedAt;
          }
        }
      }
      final arrived = isToday && entries.any((q) => hasArrived(q, now));
      blocks.add(
        Block(
          visitIds: [for (final v in members) v.id],
          booked: booked,
          minutes: members
              .map((v) => learned.minutesFor(v, hours))
              .reduce(math.max),
          createdAt: members
              .map((v) => v.createdAt)
              .reduce((a, b) => a.isBefore(b) ? a : b),
          movable:
              !arrived && !members.any((v) => v.visitType == VisitType.home),
          startedAt: startedAt,
          priority: urgentEntry != null,
          tag: urgentEntry?.id,
        ),
      );
    }
    // Walk-ins with no booking still take a chair: whoever is inside, and an
    // urgent one even before being called.
    if (isToday) {
      for (final q in queue) {
        if ((q.linkedVisitId ?? '').isNotEmpty) continue;
        if (q.attendingDoctorUid != doctor) continue;
        if (q.queueDate != queueDateKeyFor(today)) continue;
        final urgent = q.priority == QueuePriority.urgent;
        final inside = q.status == QueueStatus.inConsultation;
        final due =
            urgent &&
            (q.status == QueueStatus.waiting || q.status == QueueStatus.called);
        if (!inside && !due) continue;
        blocks.add(
          Block(
            visitIds: const [],
            booked: q.checkedInAt,
            minutes: urgent ? kUrgentMinutes : kWalkInMinutes,
            createdAt: q.checkedInAt,
            movable: false,
            startedAt: inside ? q.consultationStartedAt : null,
            priority: urgent,
            tag: q.id,
          ),
        );
      }
    }
    return blocks;
  }

  /// Share of the doctor's [day] that is booked; null on a day off.
  double? _load(String doctor, DateTime day) {
    final open = hours.openMinutes(doctor, day) * hours.parallel;
    if (open == 0) return null;
    return _bookedMinutes(doctor, day) / open;
  }

  int _bookedMinutes(String doctor, DateTime day) =>
      _blocks(doctor, day).fold(0, (sum, b) => sum + b.minutes);

  // Rules.

  /// Returns the doctor days that got a card.
  Set<(String, DateTime)> _congestion() {
    final found = <(String, DateTime)>{};
    for (var offset = 0; offset <= 7; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        if (_blocks(doctor, day).isEmpty) continue;
        final plan = planReschedule(
          day: day,
          now: now,
          doctorUid: doctor,
          hours: hours,
          dayBlocks: (d) => _blocks(doctor, d),
        );
        if (plan == null || plan.worstAfter >= plan.worstBefore) {
          if (_crowded(doctor, day)) found.add((doctor, day));
          continue;
        }

        final rows = <AdviceRow>[];
        for (final move in plan.moves) {
          // A group is never split by the row cap.
          if (rows.length + move.block.visitIds.length > _maxRows) continue;
          for (final id in move.block.visitIds) {
            final v = byId[id]!;
            final name = _name(v.patientId);
            final sameDay = _dayOf(move.to) == _dayOf(v.scheduledStart);
            rows.add(
              AdviceRow(
                title: name,
                subtitle:
                    '${_timeFormat.format(v.scheduledStart)} to '
                    '${(sameDay ? _timeFormat : _whenFormat).format(move.to)}',
                action: AdviceDo.move,
                patientId: v.patientId,
                visitId: id,
                moveTo: move.to,
                message:
                    'Hello $name, your appointment has been moved from '
                    '${_whenFormat.format(v.scheduledStart)} to '
                    '${_whenFormat.format(move.to)}.',
              ),
            );
          }
        }
        final drop =
            'longest wait drops from ${plan.worstBefore} to '
            '${plan.worstAfter} min.';
        _add(
          AdviceKind.congestion,
          day == today ? AdviceUrgency.now : AdviceUrgency.soon,
          facts: [
            queueDateKeyFor(day),
            doctor,
            for (final r in rows) r.visitId!,
          ],
          title:
              'Move ${_count(rows.length, 'patient')}${_forDoctor(doctor)}',
          reason: day == today
              ? _capital(drop)
              : '${_capital(_dayWord(day))}: $drop',
          rows: rows,
        );
        if (rows.isNotEmpty) found.add((doctor, day));
      }
    }
    return found;
  }

  /// Too crowded and nothing can be moved: say so, and leave it to the doctor.
  bool _crowded(String doctor, DateTime day) {
    final isToday = day == today;
    final blocks = _blocks(doctor, day);
    // With someone inside today, the running late card says it already.
    if (isToday && blocks.any((b) => b.startedAt != null)) return false;
    final expected = forecast(
      blocks,
      chairs: hours.parallel,
      now: isToday ? now : null,
    );
    if (expected.worst <= kWaitLimitMinutes) return false;

    final rows = <AdviceRow>[];
    var waiting = 0;
    for (final MapEntry(key: block, value: start) in expected.starts.entries) {
      if (expected.waits[block]! <= kWaitLimitMinutes) continue;
      for (final id in block.visitIds) {
        final v = byId[id]!;
        final name = _name(v.patientId);
        waiting++;
        final about = _timeFormat.format(_upToFive(start));
        rows.add(
          AdviceRow(
            title: name,
            subtitle:
                'Booked ${_timeFormat.format(v.scheduledStart)}, '
                'expected about $about',
            action: isToday ? AdviceDo.message : AdviceDo.openDay,
            patientId: v.patientId,
            visitId: id,
            day: day,
            message: isToday
                ? 'Hello $name, we are busy today and expect to see you '
                      'around $about.'
                : null,
          ),
        );
      }
    }
    if (rows.isEmpty) return false;
    final worst = _nearestFive(expected.worst);
    _add(
      AdviceKind.congestion,
      isToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [
        queueDateKeyFor(day),
        doctor,
        'crowded',
        for (final r in rows) r.visitId!,
      ],
      title: '${_count(waiting, 'patient')} will wait${_forDoctor(doctor)}',
      reason:
          'Up to $worst min ${_dayWord(day)}, and no appointment can be moved. '
          'Your call.',
      rows: rows,
    );
    return true;
  }

  void _runningLate() {
    for (final doctor in doctors) {
      final blocks = _blocks(doctor, today);
      if (!blocks.any((b) => b.startedAt != null)) continue;
      final day = forecast(blocks, chairs: hours.parallel, now: now);
      final rows = <AdviceRow>[];
      int? first;
      for (final block in day.starts.keys) {
        final wait = day.waits[block]!;
        if (block.startedAt != null || wait <= kWaitLimitMinutes) continue;
        first ??= _nearestFive(wait);
        for (final id in block.visitIds) {
          if (rows.length >= 5) break;
          final v = byId[id]!;
          final name = _name(v.patientId);
          rows.add(
            AdviceRow(
              title: name,
              subtitle: 'Booked ${_timeFormat.format(v.scheduledStart)}',
              action: AdviceDo.message,
              patientId: v.patientId,
              visitId: id,
              message:
                  'Hello $name, we are running about ${_nearestFive(wait)} '
                  'minutes late today.',
            ),
          );
        }
      }
      _add(
        AdviceKind.runningLate,
        AdviceUrgency.now,
        facts: [
          queueDateKeyFor(today),
          doctor,
          for (final r in rows) r.visitId!,
        ],
        title: 'Running late${_forDoctor(doctor)}',
        reason: 'The next patient could wait about $first min.',
        rows: rows,
      );
    }
  }

  void _labNotBack() {
    final last = _plus(today, 3);
    final found = <(Visit, AdvisorFact)>[];
    for (final c in s.pendingLabCases) {
      final visit = visits
          .where(
            (v) =>
                v.patientId == c.patientId &&
                v.status == VisitStatus.scheduled &&
                !v.scheduledStart.isBefore(today) &&
                !_dayOf(v.scheduledStart).isAfter(last),
          )
          .firstOrNull;
      if (visit == null) continue;
      final due = c.date == null ? null : _dayOf(c.date!);
      final needed = _plus(_dayOf(visit.scheduledStart), -1);
      // Due in good time and that day not yet past: still on schedule.
      if (due != null && due.isBefore(needed) && !due.isBefore(today)) continue;
      found.add((visit, c));
    }
    if (found.isEmpty) return;
    found.sort((a, b) => a.$1.scheduledStart.compareTo(b.$1.scheduledStart));
    final soonest = _dayOf(found.first.$1.scheduledStart);
    _add(
      AdviceKind.labNotBack,
      soonest.isAfter(_plus(today, 1)) ? AdviceUrgency.soon : AdviceUrgency.now,
      facts: [
        for (final (v, c) in found)
          '${queueDateKeyFor(v.scheduledStart)}/${v.id}/${c.label}',
      ],
      title: 'Chase the lab',
      reason:
          '${_count(found.length, 'lab case')} not back, with the visit '
          'coming up.',
      rows: [
        for (final (v, c) in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                '${c.label}, visit ${_dayWord(_dayOf(v.scheduledStart))}',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _freedSlot() {
    final notice = now.add(const Duration(hours: 1));
    final slots = <(String, DateTime), Visit>{};
    for (final v in visits) {
      if (v.status != VisitStatus.cancelled ||
          !v.scheduledStart.isAfter(notice) ||
          _dayOf(v.scheduledStart).isAfter(_plus(today, 2))) {
        continue;
      }
      final taken = visits.any(
        (o) =>
            o.attendingDoctorUid == v.attendingDoctorUid &&
            (o.status == VisitStatus.scheduled ||
                o.status == VisitStatus.completed) &&
            o.overlapsWith(v),
      );
      if (!taken) {
        slots.putIfAbsent((v.attendingDoctorUid, v.scheduledStart), () => v);
      }
    }

    final rows = <AdviceRow>[];
    final facts = <String>[];
    final offered = <String>{};
    final used = <Visit>[];
    for (final slot in slots.values) {
      final last = _plus(_dayOf(slot.scheduledStart), 7);
      var found = 0;
      for (final v in visits) {
        if (found == 3) break;
        if (v.status != VisitStatus.scheduled ||
            v.attendingDoctorUid != slot.attendingDoctorUid ||
            v.visitType != VisitType.clinic ||
            (v.groupId?.isNotEmpty ?? false) ||
            v.patientId == slot.patientId ||
            !v.scheduledStart.isAfter(slot.scheduledStart) ||
            _dayOf(v.scheduledStart).isAfter(last) ||
            linked.containsKey(v.id) ||
            learned.minutesFor(v, hours) > slot.durationMinutes ||
            !offered.add(v.patientId)) {
          continue;
        }
        found++;
        final name = _name(v.patientId);
        rows.add(
          AdviceRow(
            title: name,
            subtitle:
                '${_whenFormat.format(v.scheduledStart)} to '
                '${_whenFormat.format(slot.scheduledStart)}'
                '${_forDoctor(v.attendingDoctorUid)}',
            action: AdviceDo.move,
            patientId: v.patientId,
            visitId: v.id,
            moveTo: slot.scheduledStart,
            message:
                'Hello $name, an earlier slot is free on '
                '${_whenFormat.format(slot.scheduledStart)}. '
                'Would you like it?',
          ),
        );
        facts.add('${slot.id}>${v.id}');
      }
      if (found > 0) used.add(slot);
    }
    if (used.isEmpty) return;
    final first = used
        .map((v) => v.scheduledStart)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    _add(
      AdviceKind.freedSlot,
      _dayOf(first) == today ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [queueDateKeyFor(first), ...facts],
      title: used.length == 1
          ? 'Fill the free slot'
          : 'Fill ${used.length} free slots',
      reason: used.length == 1
          ? 'A visit at ${_timeFormat.format(first)} '
                '${_dayWord(_dayOf(first))} was cancelled and the time is '
                'still free.'
          : '${used.length} cancelled times are still free.',
      rows: rows,
    );
  }

  /// Scheduled visits in the next 48 hours, one per patient.
  List<Visit> _next48Hours() {
    final until = now.add(const Duration(hours: 48));
    final seen = <String>{};
    return [
      for (final v in visits)
        if (v.status == VisitStatus.scheduled &&
            v.scheduledStart.isAfter(now) &&
            !v.scheduledStart.isAfter(until) &&
            seen.add(v.patientId))
          v,
    ];
  }

  void _noShowRisk() {
    final missed = <String, int>{};
    for (final v in visits) {
      if (v.status == VisitStatus.missed) {
        missed[v.patientId] = (missed[v.patientId] ?? 0) + 1;
      }
    }
    final risky = [
      for (final v in _next48Hours())
        if ((missed[v.patientId] ?? 0) >= 2) v,
    ];
    _add(
      AdviceKind.noShowRisk,
      AdviceUrgency.soon,
      facts: [
        for (final v in risky)
          '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
      ],
      title: 'Confirm before the visit',
      reason:
          '${_count(risky.length, 'patient')} coming soon missed 2 or more '
          'visits before.',
      rows: [
        for (final v in risky)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                'Missed ${missed[v.patientId]}, next '
                '${_whenFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            visitId: v.id,
            message:
                'Hello ${_name(v.patientId)}, please confirm your '
                'appointment on ${_whenFormat.format(v.scheduledStart)}.',
          ),
      ],
    );
  }

  void _oldDues() {
    final seen = <String>{};
    final owing = [
      for (final v in _scheduledOn(today))
        if ((s.dues[v.patientId] ?? 0) > 0 && seen.add(v.patientId)) v,
    ];
    final total = owing.fold(0.0, (sum, v) => sum + s.dues[v.patientId]!);
    _add(
      AdviceKind.oldDues,
      AdviceUrgency.now,
      facts: [
        queueDateKeyFor(today),
        for (final v in owing) v.patientId,
      ],
      title: 'Collect pending dues',
      reason:
          '${_count(owing.length, 'patient')} coming today '
          '${owing.length == 1 ? 'owes' : 'owe'} ${_rupees.format(total)}.',
      rows: [
        for (final v in owing)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: '${_rupees.format(s.dues[v.patientId])} pending',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _unbilled() {
    final found = [
      for (final id in s.unbilledVisitIds)
        if (byId[id] case final Visit v when v.status != VisitStatus.cancelled)
          v,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
    _add(
      AdviceKind.unbilled,
      AdviceUrgency.soon,
      facts: [for (final v in found) v.id],
      title: 'Add missing charges',
      reason:
          '${_count(found.length, 'finished visit')} '
          '${found.length == 1 ? 'has' : 'have'} no charge recorded.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _consentMissing() {
    final consents = s.consentPatientIds;
    final consent = <String, Visit>{};
    final history = <String, Visit>{};
    for (final v in _scheduledOn(today)) {
      final treatment = treatmentKey(v.treatmentType);
      if (consents != null &&
          !consents.contains(v.patientId) &&
          _consentTreatments.any(treatment.contains)) {
        consent[v.patientId] = v;
      }
      final seen = lastCompleted[v.patientId];
      final returning =
          seen != null &&
          visits.any(
            (o) =>
                o.patientId == v.patientId &&
                o.status == VisitStatus.completed &&
                o.scheduledStart.isBefore(v.scheduledStart),
          );
      if (!returning && s.patients[v.patientId]?.hasMedicalHistory == false) {
        history[v.patientId] = v;
      }
    }
    final all = {...history, ...consent}.values.toList()
      ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    String missing(String patient) {
      if (!history.containsKey(patient)) return 'Consent not on file';
      if (!consent.containsKey(patient)) return 'Medical history not filled';
      return 'Consent and medical history missing';
    }

    _add(
      AdviceKind.consentMissing,
      AdviceUrgency.now,
      facts: [
        queueDateKeyFor(today),
        for (final v in all) v.id,
      ],
      title: 'Fill in before the sitting',
      reason:
          '${_count(all.length, 'patient')} today '
          '${all.length == 1 ? 'has' : 'have'} a consent or medical history '
          'missing.',
      rows: [
        for (final v in all)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                '${missing(v.patientId)}, '
                '${_timeFormat.format(v.scheduledStart)}',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _noPhone() {
    final found = [
      for (final v in _next48Hours())
        if (s.patients[v.patientId]?.phone.trim().isEmpty ?? false) v,
    ];
    _add(
      AdviceKind.noPhone,
      AdviceUrgency.soon,
      facts: [
        for (final v in found)
          '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
      ],
      title: 'Add phone numbers',
      reason:
          '${_count(found.length, 'patient')} booked soon '
          '${found.length == 1 ? 'has' : 'have'} no phone number.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _followUpOverdue() {
    _add(
      AdviceKind.followUpOverdue,
      AdviceUrgency.later,
      facts: [
        for (final e in overdue.entries)
          '${e.key}@${queueDateKeyFor(e.value.date!)}',
      ],
      title: 'Book overdue visits',
      reason:
          '${_count(overdue.length, 'patient')} '
          '${overdue.length == 1 ? 'is' : 'are'} past a follow-up or recall '
          'date with nothing booked.',
      rows: [
        for (final e in overdue.entries)
          AdviceRow(
            title: _name(e.key),
            subtitle: e.value.text,
            action: AdviceDo.book,
            patientId: e.key,
          ),
      ],
    );
  }

  void _treatmentNotBooked() {
    final cutoff = _plus(today, -3);
    final found = <String, AdvisorFact>{
      for (final f in s.acceptedTreatments)
        if (!upcoming.contains(f.patientId) &&
            (f.date == null || _dayOf(f.date!).isBefore(cutoff)))
          f.patientId: f,
    };
    _add(
      AdviceKind.treatmentNotBooked,
      AdviceUrgency.later,
      facts: [for (final f in found.values) '${f.patientId}/${f.label}'],
      title: 'Book agreed treatment',
      reason:
          '${_count(found.length, 'patient')} agreed to treatment but '
          '${found.length == 1 ? 'has' : 'have'} no visit booked.',
      rows: [
        for (final f in found.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.book,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _stalledPackage() {
    _add(
      AdviceKind.stalledPackage,
      AdviceUrgency.later,
      facts: [for (final f in stalled.values) '${f.patientId}/${f.label}'],
      title: 'Restart paused packages',
      reason:
          '${_count(stalled.length, 'patient')} '
          '${stalled.length == 1 ? 'has' : 'have'} sessions left and nothing '
          'booked.',
      rows: [
        for (final f in stalled.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.message,
            patientId: f.patientId,
            message:
                'Hello ${_name(f.patientId)}, you still have sessions left '
                'in ${f.label}. Shall we book your next one?',
          ),
      ],
    );
  }

  void _quietDay() {
    final candidates = <String>{...overdue.keys, ...stalled.keys};
    if (candidates.isEmpty) return;
    var working = 0;
    // Looks far enough ahead to skip closed days.
    for (var offset = 1; offset <= 14 && working < 3; offset++) {
      final day = _plus(today, offset);
      var open = 0;
      var booked = 0;
      for (final doctor in doctors) {
        final minutes = hours.openMinutes(doctor, day);
        if (minutes == 0) continue;
        open += minutes * hours.parallel;
        booked += _bookedMinutes(doctor, day);
      }
      if (open == 0) continue;
      working++;
      if (booked * 100 >= open * 40) continue;
      final when = _dayFormat.format(day);
      _add(
        AdviceKind.quietDay,
        AdviceUrgency.soon,
        facts: [queueDateKeyFor(day), ...candidates.take(_maxRows)],
        title: '$when is quiet',
        reason:
            'Only ${(booked * 100 / open).round()}% booked. '
            '${_count(candidates.length, 'patient')} '
            '${candidates.length == 1 ? 'is' : 'are'} due a visit.',
        rows: [
          for (final id in candidates.take(_maxRows))
            AdviceRow(
              title: _name(id),
              subtitle: overdue[id]?.text ?? stalled[id]!.label,
              action: AdviceDo.message,
              patientId: id,
              day: day,
              message:
                  'Hello ${_name(id)}, we have time on $when. Would you like '
                  'to book a visit?',
            ),
        ],
      );
      return;
    }
  }

  void _busyDay(Set<(String, DateTime)> congested) {
    for (final doctor in doctors) {
      // The next 7 working days with how full each is.
      final days = <(DateTime, double)>[];
      for (var offset = 1; offset <= 21 && days.length < 7; offset++) {
        final day = _plus(today, offset);
        final load = _load(doctor, day);
        if (load != null) days.add((day, load));
      }
      final busy = days
          .where(
            (d) =>
                d.$2 > 0.9 &&
                !d.$1.isAfter(_plus(today, 7)) &&
                !congested.contains((doctor, d.$1)),
          )
          .firstOrNull;
      final light = days.where((d) => d.$2 < 0.5).firstOrNull;
      if (busy == null || light == null) continue;
      final full = _dayFormat.format(busy.$1);
      final free = _dayFormat.format(light.$1);
      _add(
        AdviceKind.busyDay,
        AdviceUrgency.later,
        facts: [queueDateKeyFor(busy.$1), queueDateKeyFor(light.$1), doctor],
        title: '$full is nearly full${_forDoctor(doctor)}',
        reason:
            '${(busy.$2 * 100).round()}% booked, while $free is only '
            '${(light.$2 * 100).round()}% booked.',
        rows: [
          AdviceRow(
            title: 'Offer new bookings on $free',
            action: AdviceDo.openDay,
            day: light.$1,
          ),
        ],
      );
    }
  }

  void _visitLength() {
    final found = <(String, TreatmentStat, int)>[];
    for (final e in learned.byTreatment.entries) {
      final stat = e.value;
      final minutes = (stat.actual + 4) ~/ 5 * 5;
      if (stat.actual - stat.booked < 10) continue;
      if ((hours.lengths[e.key] ?? 0) >= minutes) continue;
      found.add((e.key, stat, minutes));
    }
    found.sort(
      (a, b) => (b.$2.actual - b.$2.booked).compareTo(
        a.$2.actual - a.$2.booked,
      ),
    );
    _add(
      AdviceKind.visitLength,
      AdviceUrgency.later,
      facts: [for (final (name, _, minutes) in found) '$name/$minutes'],
      title: 'Book more time',
      reason: found.isEmpty
          ? ''
          : '${_capital(found.first.$1)} usually takes '
                '${found.first.$2.actual} min but '
                '${found.first.$2.booked} min is booked.',
      rows: [
        for (final (name, stat, minutes) in found)
          AdviceRow(
            title: '${_capital(name)}: $minutes min',
            subtitle: 'Takes ${stat.actual} min, booked ${stat.booked} min',
            action: AdviceDo.setLength,
            treatment: name,
            minutes: minutes,
          ),
      ],
    );
  }

  void _walkInHours() {
    final from = _plus(today, -28);
    final observed = <int, Set<String>>{};
    final counts = <(int, int), int>{};
    for (final q in queue) {
      final at = q.checkedInAt;
      if (at.isBefore(from) || !at.isBefore(today)) continue;
      (observed[at.weekday] ??= {}).add(queueDateKeyFor(at));
      if (q.isPrebooked) continue;
      counts[(at.weekday, at.hour)] = (counts[(at.weekday, at.hour)] ?? 0) + 1;
    }

    final found = <({DateTime start, int usual, int booked})>[];
    for (final e in counts.entries) {
      final (weekday, hour) = e.key;
      final weeks = observed[weekday]!.length;
      if (weeks < 2 || e.value < 3 * weeks) continue;
      for (var offset = 0; offset <= 7; offset++) {
        final day = _plus(today, offset);
        final start = DateTime(day.year, day.month, day.day, hour);
        if (day.weekday != weekday || !start.isAfter(now)) continue;
        final end = start.add(const Duration(hours: 1));
        final booked = _scheduledOn(day)
            .where(
              (v) =>
                  v.scheduledStart.isBefore(end) &&
                  v.scheduledEnd.isAfter(start),
            )
            .length;
        if (booked > 0) {
          found.add((
            start: start,
            usual: (e.value / weeks).round(),
            booked: booked,
          ));
        }
        break;
      }
    }
    if (found.isEmpty) return;
    found.sort((a, b) => a.start.compareTo(b.start));
    final first = found.first;
    _add(
      AdviceKind.walkInHours,
      AdviceUrgency.later,
      facts: [
        for (final f in found)
          '${queueDateKeyFor(f.start)}/${f.start.hour}',
      ],
      title: 'Keep walk-in hours light',
      reason:
          'About ${first.usual} walk-ins usually arrive around '
          '${_timeFormat.format(first.start)} on that weekday.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _whenFormat.format(f.start),
            subtitle:
                'About ${f.usual} walk-ins expected, ${f.booked} already '
                'booked',
            action: AdviceDo.openDay,
            day: _dayOf(f.start),
          ),
      ],
    );
  }

  void _lateStart() {
    final from = _plus(today, -28);
    final firstStart = <(String, DateTime), DateTime>{};
    for (final q in queue) {
      final at = q.consultationStartedAt;
      if (at == null) continue;
      final key = (q.attendingDoctorUid, _dayOf(at));
      final known = firstStart[key];
      if (known == null || at.isBefore(known)) firstStart[key] = at;
    }
    for (final doctor in doctors) {
      final gaps = <int>[];
      for (var day = from; day.isBefore(today); day = _plus(day, 1)) {
        final started = firstStart[(doctor, day)];
        if (started == null) continue;
        final booked = (byDay[day] ?? const <Visit>[])
            .where(
              (v) =>
                  v.attendingDoctorUid == doctor &&
                  v.visitType == VisitType.clinic &&
                  v.status != VisitStatus.cancelled &&
                  v.status != VisitStatus.missed,
            )
            .firstOrNull;
        if (booked == null) continue;
        gaps.add(started.difference(booked.scheduledStart).inMinutes);
      }
      if (gaps.length < 8) continue;
      final late = median(gaps);
      if (late < 20) continue;
      _add(
        AdviceKind.lateStart,
        AdviceUrgency.later,
        facts: [doctor, '${late ~/ 10 * 10}'],
        title: 'Start bookings later${_forDoctor(doctor)}',
        reason:
            'Over ${gaps.length} days, the first patient was usually seen '
            '$late min after the first booked time.',
        rows: const [
          AdviceRow(title: 'Change clinic hours', action: AdviceDo.openHours),
        ],
      );
    }
  }

  void _homeRoute() {
    for (var offset = 0; offset <= 1; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final groups = <String>{};
        final stops = [
          for (final v in _scheduledOn(day))
            if (v.attendingDoctorUid == doctor &&
                v.visitType == VisitType.home &&
                v.latitude != null &&
                v.longitude != null &&
                groups.add(v.groupId ?? v.id))
              v,
        ];
        if (stops.length < 3) continue;

        final left = stops.sublist(1);
        final better = [stops.first];
        while (left.isNotEmpty) {
          final here = better.last;
          final next = left.reduce(
            (a, b) => _km(here, a) <= _km(here, b) ? a : b,
          );
          left.remove(next);
          better.add(next);
        }
        final was = _routeKm(stops), will = _routeKm(better);
        if (was - will < 3 || was - will < was * 0.2) continue;
        _add(
          AdviceKind.homeRoute,
          AdviceUrgency.later,
          facts: [
            queueDateKeyFor(day),
            for (final v in better) v.id,
          ],
          title: 'Reorder home visits${_forDoctor(doctor)}',
          reason:
              'Saves about ${(was - will).round()} km ${_dayWord(day)}: '
              '${was.round()} km becomes ${will.round()} km.',
          rows: [
            for (final (i, v) in better.indexed)
              AdviceRow(
                title: '${i + 1}. ${_name(v.patientId)}',
                subtitle: 'Booked ${_timeFormat.format(v.scheduledStart)}',
                action: AdviceDo.openDay,
                patientId: v.patientId,
                visitId: v.id,
                day: day,
              ),
          ],
        );
      }
    }
  }

  void _confirmHours() {
    if (hours.confirmed) return;
    _add(
      AdviceKind.confirmHours,
      AdviceUrgency.soon,
      facts: const [],
      title: 'Confirm your clinic hours',
      reason: 'They are guessed from past bookings until you confirm them.',
      rows: const [
        AdviceRow(title: 'Check hours', action: AdviceDo.openHours),
      ],
    );
  }
}

double _routeKm(List<Visit> stops) {
  var total = 0.0;
  for (var i = 1; i < stops.length; i++) {
    total += _km(stops[i - 1], stops[i]);
  }
  return total;
}

/// Straight-line distance between two visits that have coordinates.
double _km(Visit a, Visit b) {
  double rad(double degrees) => degrees * math.pi / 180;
  final lat = rad(b.latitude! - a.latitude!);
  final lon = rad(b.longitude! - a.longitude!);
  final h =
      math.pow(math.sin(lat / 2), 2) +
      math.cos(rad(a.latitude!)) *
          math.cos(rad(b.latitude!)) *
          math.pow(math.sin(lon / 2), 2);
  return 2 * 6371 * math.asin(math.sqrt(h));
}

/// What booking [minutes] at [start] would do to the day.
class BookingCheck {
  const BookingCheck({
    required this.waiting,
    required this.worstWait,
    required this.outsideHours,
    this.doctorAway = false,
    this.betterStart,
  });

  /// Patients, the new one included, pushed past the waiting limit by it.
  final int waiting;
  final int worstWait;
  final bool outsideHours;
  final bool doctorAway;
  final DateTime? betterStart;
}

/// Null when the booking is fine (or in the past).
BookingCheck? checkBooking(
  AdvisorSnapshot snapshot, {
  required String doctorUid,
  required DateTime start,
  required int minutes,
  String? excludeVisitId,
}) {
  final a = _Advisor(snapshot);
  if (start.isBefore(a.now)) return null;
  final day = _dayOf(start);
  List<Block> blocksOf(DateTime d) => [
    for (final b in a._blocks(doctorUid, d))
      if (!b.visitIds.contains(excludeVisitId)) b,
  ];
  final chairs = a.hours.parallel;
  final nowFor = day == a.today ? a.now : null;
  final blocks = blocksOf(day);
  final booking = Block(
    visitIds: const [],
    booked: start,
    minutes: minutes,
    createdAt: a.now,
    movable: false,
  );
  final before = forecast(blocks, chairs: chairs, now: nowFor);
  final after = forecast([...blocks, booking], chairs: chairs, now: nowFor);

  var waiting = 0;
  var worst = 0;
  for (final MapEntry(key: block, value: wait) in after.waits.entries) {
    if (wait <= kWaitLimitMinutes) continue;
    if ((before.waits[block] ?? 0) > kWaitLimitMinutes) continue;
    waiting += block.visitIds.isEmpty ? 1 : block.visitIds.length;
    if (wait > worst) worst = wait;
  }
  final end = start.add(Duration(minutes: minutes));
  final outside =
      a.hours.confirmed &&
      !a.hours
          .sessions(doctorUid, day)
          .any((s) => !start.isBefore(s.start) && !end.isAfter(s.end));
  final away = a.hours.isAway(doctorUid, start, end);
  if (waiting == 0 && !outside && !away) return null;

  final better = findSlot(
    block: booking,
    from: day,
    now: a.now,
    doctorUid: doctorUid,
    hours: a.hours,
    blocksOf: blocksOf,
    nowFor: (d) => d == a.today ? a.now : null,
  );
  return BookingCheck(
    waiting: waiting,
    worstWait: worst,
    outsideHours: outside,
    doctorAway: away,
    betterStart: better?.time,
  );
}

class LeavePlan {
  const LeavePlan({required this.moves, required this.unplaced});

  /// One row per visit, ready to apply.
  final List<AdviceRow> moves;

  /// Booked in the leave but with no new time: already here, or nothing free.
  final List<AdviceRow> unplaced;
}

/// New times for everything [doctorUid] has booked from [from] up to [to].
LeavePlan planLeave(
  AdvisorSnapshot snapshot, {
  required String doctorUid,
  required DateTime from,
  required DateTime to,
}) {
  final a = _Advisor(snapshot);
  final affected = [
    for (final v in a.visits)
      if (v.status == VisitStatus.scheduled &&
          v.attendingDoctorUid == doctorUid &&
          v.scheduledStart.isBefore(to) &&
          v.scheduledStart.add(Duration(minutes: v.durationMinutes)).isAfter(
            from,
          ))
        v,
  ];

  // Visits seen together move together.
  final groups = <String, List<Visit>>{};
  for (final v in affected) {
    final group = v.groupId;
    final key = group == null || group.isEmpty ? 'v:${v.id}' : 'g:$group';
    (groups[key] ??= []).add(v);
  }

  final days = <DateTime, List<Block>>{};
  List<Block> blocksOf(DateTime d) => days[d] ??= [
    for (final b in a._blocks(doctorUid, d))
      if (!b.visitIds.any((id) => affected.any((v) => v.id == id))) b,
  ];

  AdviceRow row(Visit v, {DateTime? moveTo, String why = ''}) {
    final name = a._name(v.patientId);
    final was = _whenFormat.format(v.scheduledStart);
    return AdviceRow(
      title: name,
      subtitle: moveTo == null
          ? '$was · $why'
          : '$was to ${_whenFormat.format(moveTo)}',
      action: moveTo == null ? AdviceDo.message : AdviceDo.move,
      patientId: v.patientId,
      visitId: v.id,
      moveTo: moveTo,
      message: moveTo == null
          ? 'Hello $name, the doctor is not available for your appointment '
                'on $was. Please reply to book a new time.'
          : 'Hello $name, the doctor is not available then, so your '
                'appointment has been moved from $was to '
                '${_whenFormat.format(moveTo)}.',
    );
  }

  final searchDays =
      _dayOf(to).difference(_dayOf(from)).inDays + _leaveSearchDays;
  final moves = <AdviceRow>[];
  final unplaced = <AdviceRow>[];
  for (final members in groups.values) {
    final first = members.first;
    final arrived =
        _dayOf(first.scheduledStart) == a.today &&
        members.any(
          (v) => a.linked[v.id]?.any((q) => hasArrived(q, a.now)) ?? false,
        );
    if (arrived) {
      unplaced.addAll([for (final v in members) row(v, why: 'already here')]);
      continue;
    }
    final block = Block(
      visitIds: [for (final v in members) v.id],
      booked: first.scheduledStart,
      minutes: members
          .map((v) => a.learned.minutesFor(v, a.hours))
          .reduce(math.max),
      createdAt: first.createdAt,
    );
    final slot = findSlot(
      block: block,
      from: _dayOf(from),
      now: a.now,
      doctorUid: doctorUid,
      hours: a.hours,
      blocksOf: blocksOf,
      nowFor: (d) => d == a.today ? a.now : null,
      closed: (t, minutes) =>
          t.isBefore(to) && t.add(Duration(minutes: minutes)).isAfter(from),
      searchDays: searchDays,
    );
    if (slot == null) {
      unplaced.addAll([for (final v in members) row(v, why: 'no free time')]);
      continue;
    }
    blocksOf(_dayOf(slot.time)).add(block.at(slot.time));
    moves.addAll([for (final v in members) row(v, moveTo: slot.time)]);
  }
  return LeavePlan(moves: moves, unplaced: unplaced);
}

/// What an urgent patient does to the rest of today.
class UrgentShift {
  const UrgentShift({required this.moves, required this.waiting});

  /// Booked and not here yet: their time slides back.
  final List<AdviceRow> moves;

  /// Already here (or a home visit): they just need telling.
  final List<AdviceRow> waiting;
}

DateTime _upToFive(DateTime t) =>
    DateTime(t.year, t.month, t.day, t.hour, (t.minute / 5).ceil() * 5);

/// How the urgent queue entry [entryId] delays [doctorUid]'s other patients.
/// Gaps in the day absorb what they can.
UrgentShift urgentShift(
  AdvisorSnapshot snapshot, {
  required String doctorUid,
  required String entryId,
}) {
  final a = _Advisor(snapshot);
  final blocks = a._blocks(doctorUid, a.today);
  final chairs = a.hours.parallel;
  final without = forecast(
    [
      for (final b in blocks)
        if (b.tag != entryId) b,
    ],
    chairs: chairs,
    now: a.now,
  );
  final withUrgent = forecast(blocks, chairs: chairs, now: a.now);

  final moves = <AdviceRow>[];
  final waiting = <AdviceRow>[];
  for (final MapEntry(key: block, value: start) in withUrgent.starts.entries) {
    if (block.tag == entryId || block.startedAt != null) continue;
    final was = without.starts[block];
    if (was == null) continue;
    final delay = start.difference(was);
    if (delay.inMinutes < 1) continue;
    for (final id in block.visitIds) {
      final v = a.byId[id]!;
      final name = a._name(v.patientId);
      final to = _upToFive(v.scheduledStart.add(delay));
      bool open(DateTime from) {
        final end = from.add(Duration(minutes: v.durationMinutes));
        return a.hours
            .sessions(doctorUid, a.today)
            .any((s) => !from.isBefore(s.start) && !end.isAfter(s.end));
      }

      // Booked inside the hours, but the new time would not be.
      final impossible =
          a.hours.confirmed && open(v.scheduledStart) && !open(to);
      if (block.movable && !impossible) {
        moves.add(
          AdviceRow(
            title: name,
            subtitle:
                '${_timeFormat.format(v.scheduledStart)} to '
                '${_timeFormat.format(to)}',
            action: AdviceDo.move,
            patientId: v.patientId,
            visitId: id,
            moveTo: to,
            message:
                'Hello $name, an emergency case has come in, so your '
                'appointment is now at ${_timeFormat.format(to)} today.',
          ),
        );
      } else {
        final expected = _timeFormat.format(_upToFive(start));
        waiting.add(
          AdviceRow(
            title: name,
            subtitle: impossible
                ? 'No room before closing. Expected about $expected, you decide.'
                : 'Expected about $expected',
            action: AdviceDo.message,
            patientId: v.patientId,
            visitId: id,
            message:
                'Hello $name, an emergency case is ahead of you. We expect '
                'to see you around $expected.',
          ),
        );
      }
    }
  }
  return UrgentShift(moves: moves, waiting: waiting);
}
