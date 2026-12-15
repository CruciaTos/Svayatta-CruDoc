/// Turns the clinic's data into ranked suggestions. Pure.
library;

import 'dart:math' as math;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/learned_durations.dart';
import 'package:doctor_management_app/features/advisor/domain/reschedule_planner.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:intl/intl.dart';

const int _maxRows = 8;

/// Waiting this long is worth a look; less for the old and the very young.
const int _longWaitMinutes = 45;
const int _frailWaitMinutes = 20;

/// Running this far past closing is worth knowing early.
const int _pastClosingMinutes = 15;

/// Assumed length of a walk-in, which has no booked duration.
const int kWalkInMinutes = 15;
const int kUrgentMinutes = 15;

/// Older than this, a stopped treatment or a silent referral is history.
const int _staleDays = 180;

/// A pain score older than this says nothing about now.
const int _painRecentDays = 90;

/// Visit reasons that usually take more than one sitting.
final _multiSitting = RegExp(
  r'root canal|\brct\b|orthodont|\bortho\b|\bbraces\b|implant|\bcrown',
  caseSensitive: false,
);
final _rootCanal = RegExp(r'root canal|\brct\b', caseSensitive: false);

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

/// Suggestions visible to [viewer], most urgent first.
///
/// Owners see everything. Non-owner doctors see doctor kinds only for their own
/// schedule and patients; other roles see only their own kinds.
List<Advice> adviseForViewer(AdvisorSnapshot snapshot, AdvisorViewer viewer) {
  if (viewer.isOwner) return advise(snapshot);
  if (viewer.roles.isEmpty) return const [];

  final wantsDoctor =
      viewer.roles.contains(AdvisorRole.doctor) && viewer.doctorUid != null;
  final otherRoles = viewer.roles.difference({AdvisorRole.doctor});
  if (otherRoles.isEmpty) {
    if (!wantsDoctor) return const [];
    final scoped = snapshot.forDoctor(viewer.doctorUid!, viewer.ownPatientIds);
    return [
      for (final a in advise(scoped))
        if (adviceMatchesRoles(a, const {AdvisorRole.doctor})) a,
    ];
  }

  final out = <Advice>[
    for (final a in advise(snapshot))
      if (adviceMatchesRoles(a, otherRoles)) a,
  ];
  if (wantsDoctor) {
    final seen = {for (final a in out) a.id};
    final scoped = snapshot.forDoctor(viewer.doctorUid!, viewer.ownPatientIds);
    for (final a in advise(scoped)) {
      if (adviceMatchesRoles(a, const {AdvisorRole.doctor}) &&
          seen.add(a.id)) {
        out.add(a);
      }
    }
    final order = [for (var i = 0; i < out.length; i++) i]
      ..sort((a, b) {
        final x = out[a], y = out[b];
        var c = x.urgency.index.compareTo(y.urgency.index);
        if (c == 0) c = x.kind.index.compareTo(y.kind.index);
        return c != 0 ? c : a.compareTo(b);
      });
    return [for (final i in order) out[i]];
  }
  return out;
}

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
    _consultationRunningLong();
    _skippedTokenForgotten();
    _longWait();
    _pastClosing();
    _sterilisationNotLogged();
    _stockRunningOut();
    _unclosed();
    _labNotBack();
    _freedSlot();
    _noShowRisk();
    _repeatCanceller();
    _noBreak();
    _noTravelTime();
    _oneDoctorOverloaded();
    _paymentUnconfirmed();
    _oldDues();
    _duesOver30();
    _invoicesUnpaid();
    _unbilled();
    _notesUnfinished();
    _consentMissing();
    _noPhone();
    _followUpOverdue();
    _treatmentNotBooked();
    _stalledPackage();
    final expiring = _packageExpiring();
    _requestsWaiting();
    _notSynced();
    _storageFull();
    _remindersOff();
    _oftenMissedSlot();
    _treatmentStopped();
    _referralSilent();
    _painNotImproving();
    _packageUsedUp();
    _newNoReturn();
    _notSeenIn6Months(expiring);
    _quietDay();
    _busyDay(congested);
    _visitLength();
    _walkInHours();
    _lateStart();
    _weekdayRunsLate();
    _homeRoute();
    _collectionLow();
    _expenseHigh();
    _staffTasksOverdue();
    _subscriptionExpiring();
    _creditsLow();
    _documentsIncomplete();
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
    double confidence = 0.95,
  }) {
    if (rows.isEmpty) return;
    final adjusted = applyDismissPenalty(
      confidence,
      s.dismissStreaks[kind] ?? 0,
    );
    _out.add(
      Advice(
        id: '${kind.name}:${facts.join(',')}',
        kind: kind,
        urgency: urgency,
        title: title,
        reason: reason,
        rows: rows.take(_maxRows).toList(),
        confidence: adjusted,
      ),
    );
  }

  late final bool _queueUsedToday = queue.any(
    (q) => q.queueDate == queueDateKeyFor(today),
  );

  double _forecastConfidence(Iterable<Visit> relevant) {
    var c = 0.5;
    if (hours.confirmed) c += 0.2;
    if (relevant.any(learned.usesLearned) ||
        (relevant.isEmpty && learned.byTreatment.isNotEmpty)) {
      c += 0.2;
    }
    if (_queueUsedToday) c += 0.1;
    return c;
  }

  Iterable<Visit> _doctorVisitsOn(String doctor, DateTime day) => [
    for (final v in _scheduledOn(day))
      if (v.attendingDoctorUid == doctor) v,
  ];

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
          title: 'Move ${_count(rows.length, 'patient')}${_forDoctor(doctor)}',
          reason: day == today
              ? _capital(drop)
              : '${_capital(_dayWord(day))}: $drop',
          rows: rows,
          confidence: _forecastConfidence(_doctorVisitsOn(doctor, day)),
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
      confidence: _forecastConfidence(_doctorVisitsOn(doctor, day)),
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
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, today)),
      );
    }
  }

  /// Patients here today who have waited too long. The doctor decides.
  void _longWait() {
    final found = <(QueueEntry, int, int?)>[];
    for (final q in queue) {
      final id = q.patientId;
      if (q.status != QueueStatus.waiting ||
          q.queueDate != queueDateKeyFor(today) ||
          !hasArrived(q, now)) {
        continue;
      }
      final waited = now.difference(q.checkedInAt).inMinutes;
      final age = id == null ? null : s.patients[id]?.age;
      final frail = age != null && (age >= 70 || age <= 5);
      if (waited < (frail ? _frailWaitMinutes : _longWaitMinutes)) continue;
      found.add((q, waited, frail ? age : null));
    }
    if (found.isEmpty) return;
    // The old and the very young first, then the longest wait.
    found.sort((a, b) {
      final c = (a.$3 == null ? 1 : 0).compareTo(b.$3 == null ? 1 : 0);
      return c != 0 ? c : b.$2.compareTo(a.$2);
    });
    String who(QueueEntry q) =>
        q.patientId == null ? (q.walkInName ?? 'Walk-in') : _name(q.patientId!);
    final (first, waited, age) = found.first;
    _add(
      AdviceKind.longWait,
      AdviceUrgency.now,
      facts: [queueDateKeyFor(today), for (final f in found) f.$1.id],
      title: found.length == 1
          ? '${who(first)} has waited $waited min'
          : '${found.length} patients are waiting too long',
      reason: age == null
          ? 'Longest wait $waited min. See them next?'
          : 'Age $age, waiting $waited min. See them next?',
      rows: [
        for (final (q, waited, age) in found)
          if (q.patientId != null)
            AdviceRow(
              title: who(q),
              subtitle:
                  '${age == null ? '' : 'Age $age · '}waiting $waited min',
              action: AdviceDo.openPatient,
              patientId: q.patientId,
              visitId: q.linkedVisitId,
            )
          else
            AdviceRow(
              title: who(q),
              subtitle: 'Walk-in · waiting $waited min',
              action: AdviceDo.openDay,
              day: today,
            ),
      ],
    );
  }

  /// Today's bookings will not fit before closing.
  void _pastClosing() {
    if (!hours.confirmed) return;
    for (final doctor in doctors) {
      final open = hours.sessions(doctor, today);
      if (open.isEmpty) continue;
      final closing = open.last.end;
      if (!now.isBefore(closing)) continue;
      final blocks = _blocks(doctor, today);
      final expected = forecast(blocks, chairs: hours.parallel, now: now);
      var finish = closing;
      final rows = <AdviceRow>[];
      for (final MapEntry(key: block, value: start)
          in expected.starts.entries) {
        final end = start.add(Duration(minutes: block.minutes));
        if (!end.isAfter(closing)) continue;
        if (end.isAfter(finish)) finish = end;
        for (final id in block.visitIds) {
          final v = byId[id]!;
          rows.add(
            AdviceRow(
              title: _name(v.patientId),
              subtitle:
                  'Expected about ${_timeFormat.format(_upToFive(start))}',
              action: AdviceDo.openPatient,
              patientId: v.patientId,
              visitId: id,
            ),
          );
        }
      }
      final over = finish.difference(closing).inMinutes;
      if (over < _pastClosingMinutes) continue;
      _add(
        AdviceKind.pastClosing,
        AdviceUrgency.now,
        facts: [queueDateKeyFor(today), doctor],
        title: 'You will finish late${_forDoctor(doctor)}',
        reason:
            'About ${_timeFormat.format(_upToFive(finish))}, $over min past '
            'closing. Hold new walk-ins?',
        rows: rows,
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, today)),
      );
    }
  }

  /// Past visits nobody marked done or missed.
  void _unclosed() {
    final from = _plus(today, -14);
    final open = [
      for (final v in visits)
        if (v.status == VisitStatus.scheduled &&
            v.scheduledStart.isBefore(today) &&
            !v.scheduledStart.isBefore(from))
          v,
    ].reversed.toList();
    if (open.isEmpty) return;
    _add(
      AdviceKind.unclosed,
      AdviceUrgency.later,
      facts: [for (final v in open.take(_maxRows)) v.id, '${open.length}'],
      title: '${_count(open.length, 'visit')} never closed',
      reason:
          'Mark them done or missed. Waiting estimates and dues depend on it.',
      rows: [
        for (final v in open)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.openDay,
            patientId: v.patientId,
            visitId: v.id,
            day: _dayOf(v.scheduledStart),
          ),
      ],
    );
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
            subtitle: '${c.label}, visit ${_dayWord(_dayOf(v.scheduledStart))}',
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
    final maxMissed = risky.fold<int>(
      2,
      (m, v) => math.max(m, missed[v.patientId] ?? 0),
    );
    _add(
      AdviceKind.noShowRisk,
      AdviceUrgency.soon,
      facts: [
        for (final v in risky) '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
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
      confidence: 0.5 + (maxMissed - 2) * 0.15,
    );
  }

  /// A draft only: it is sent from WhatsApp by hand.
  String _duesMessage(String patientId, num amount) =>
      'Hello ${_name(patientId)}, a friendly reminder that '
      '${_rupees.format(amount)} is pending. Thank you.';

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
      facts: [queueDateKeyFor(today), for (final v in owing) v.patientId],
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
            message: _duesMessage(v.patientId, s.dues[v.patientId]!),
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
      facts: [queueDateKeyFor(today), for (final v in all) v.id],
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
        for (final v in found) '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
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

  /// Agreed treatment with nothing booked, one per patient.
  late final Map<String, AdvisorFact> agreed = {
    for (final f in s.acceptedTreatments)
      if (!upcoming.contains(f.patientId) &&
          (f.date == null || _dayOf(f.date!).isBefore(_plus(today, -3))))
        f.patientId: f,
  };

  void _treatmentNotBooked() {
    final found = agreed;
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

  /// Calendar days from [date] to today.
  int _daysAgo(DateTime date) =>
      (today.difference(_dayOf(date)).inHours / 24).round();

  /// Still on the books, so worth contacting.
  bool _active(String patientId) => s.patients[patientId]?.archived == false;

  void _requestsWaiting() {
    final found = <String, AdvisorFact>{};
    for (final f in s.followUpRequests) {
      if (!_active(f.patientId) || upcoming.contains(f.patientId)) continue;
      found.putIfAbsent(f.patientId, () => f);
    }
    _add(
      AdviceKind.requestsWaiting,
      AdviceUrgency.soon,
      facts: [
        for (final f in found.values)
          '${f.patientId}@${f.date?.millisecondsSinceEpoch ?? ''}',
      ],
      title: 'Call about follow-ups',
      reason:
          '${_count(found.length, 'follow-up')} could not be booked on '
          'WhatsApp and ${found.length == 1 ? 'is' : 'are'} waiting for you.',
      rows: [
        for (final f in found.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _notSynced() {
    final since = s.unsyncedSince;
    if (s.unsyncedCount == 0 ||
        since == null ||
        now.difference(since) <= const Duration(days: 2)) {
      return;
    }
    _add(
      AdviceKind.notSynced,
      AdviceUrgency.soon,
      facts: [queueDateKeyFor(since)],
      title: 'Not backed up yet',
      reason:
          '${_count(s.unsyncedCount, 'change')} on this device '
          '${s.unsyncedCount == 1 ? 'is' : 'are'} waiting to sync, the oldest '
          'since ${_dayFormat.format(since)}. Check the internet connection.',
      rows: const [
        AdviceRow(
          title: 'Open storage settings',
          action: AdviceDo.openTab,
          target: AdviceTarget.storage,
        ),
      ],
    );
  }

  void _storageFull() {
    final used = s.storageUsed;
    final limit = s.storageLimit;
    if (used == null || limit == null || limit <= 0) return;
    if (used * 10 <= limit * 9) return;
    final percent = (used * 100 / limit).round();
    _add(
      AdviceKind.storageFull,
      AdviceUrgency.soon,
      facts: ['$limit', '${percent ~/ 5 * 5}'],
      title: 'Storage almost full',
      reason: 'CruDoc is using $percent% of its storage limit on this device.',
      rows: const [
        AdviceRow(
          title: 'Open storage settings',
          action: AdviceDo.openTab,
          target: AdviceTarget.storage,
        ),
      ],
    );
  }

  void _remindersOff() {
    if (!s.remindersOff) return;
    final tomorrow = _plus(today, 1);
    final booked = _scheduledOn(tomorrow).length;
    if (booked == 0) return;
    _add(
      AdviceKind.remindersOff,
      AdviceUrgency.soon,
      facts: [queueDateKeyFor(tomorrow)],
      title: 'Reminders are off',
      reason:
          '${_count(booked, 'booking')} tomorrow will get no appointment '
          'reminder.',
      rows: const [
        AdviceRow(
          title: 'Open reminders',
          action: AdviceDo.openTab,
          target: AdviceTarget.reminders,
        ),
      ],
    );
  }

  /// Weekday and hour slots where bookings are often missed.
  void _oftenMissedSlot() {
    final from = _plus(today, -90);
    final total = <(int, int), int>{};
    final missed = <(int, int), int>{};
    for (final v in visits) {
      final at = v.scheduledStart;
      if (at.isBefore(from) || !at.isBefore(today)) continue;
      if (v.status != VisitStatus.completed && v.status != VisitStatus.missed) {
        continue;
      }
      final slot = (at.weekday, at.hour);
      total[slot] = (total[slot] ?? 0) + 1;
      if (v.status == VisitStatus.missed) {
        missed[slot] = (missed[slot] ?? 0) + 1;
      }
    }
    final last = _plus(today, 7);
    final seen = <String>{};
    final rows = <AdviceRow>[];
    final facts = <String>[];
    String? first;
    var maxSamples = 8;
    for (final v in visits) {
      final at = v.scheduledStart;
      final slot = (at.weekday, at.hour);
      final n = total[slot] ?? 0;
      final m = missed[slot] ?? 0;
      if (v.status != VisitStatus.scheduled ||
          !at.isAfter(now) ||
          _dayOf(at).isAfter(last) ||
          n < 8 ||
          m * 10 < n * 3 ||
          !_active(v.patientId) ||
          !seen.add(v.patientId)) {
        continue;
      }
      if (n > maxSamples) maxSamples = n;
      final name = _name(v.patientId);
      final when = _whenFormat.format(at);
      first ??=
          '$m of $n bookings around '
          '${DateFormat('EEEE h a', 'en_US').format(at)} were missed.';
      facts.add('${queueDateKeyFor(at)}/${v.id}');
      rows.add(
        AdviceRow(
          title: name,
          subtitle: '$when · $m of $n missed at this time',
          action: AdviceDo.message,
          patientId: v.patientId,
          visitId: v.id,
          message: 'Hello $name, please confirm your appointment on $when.',
        ),
      );
    }
    _add(
      AdviceKind.oftenMissedSlot,
      AdviceUrgency.soon,
      facts: facts,
      title: 'Confirm often-missed times',
      reason: first ?? '',
      rows: rows,
      confidence: 0.5 + (maxSamples - 8) * 0.05,
    );
  }

  /// Multi-sitting treatment that went quiet, one per patient.
  late final Map<String, AdvisorFact> stopped = () {
    bool finished(AdvisorFact sitting) =>
        _rootCanal.hasMatch(sitting.label) &&
        s.finishedTreatments.any(
          (f) =>
              f.patientId == sitting.patientId &&
              _rootCanal.hasMatch(f.label) &&
              (f.date == null ||
                  !_dayOf(f.date!).isBefore(_dayOf(sitting.date!))),
        );

    final sittings = <AdvisorFact>[
      for (final v in visits)
        if (v.status == VisitStatus.completed &&
            _multiSitting.hasMatch(v.treatmentType ?? ''))
          AdvisorFact(
            patientId: v.patientId,
            label: v.treatmentType!.trim(),
            date: v.scheduledStart,
          ),
      for (final a in s.acceptedTreatments)
        for (final p in s.completedProcedures)
          if (p.patientId == a.patientId &&
              p.date != null &&
              p.label.trim().toLowerCase() == a.label.trim().toLowerCase())
            AdvisorFact(patientId: a.patientId, label: a.label, date: p.date),
    ];
    final latest = <String, AdvisorFact>{};
    for (final f in sittings) {
      final had = latest[f.patientId];
      if (had == null || had.date!.isBefore(f.date!)) latest[f.patientId] = f;
    }
    return {
      for (final f in latest.values)
        if (_daysAgo(f.date!) > 14 &&
            _daysAgo(f.date!) <= _staleDays &&
            _active(f.patientId) &&
            !upcoming.contains(f.patientId) &&
            !agreed.containsKey(f.patientId) &&
            !finished(f))
          f.patientId: f,
    };
  }();

  void _treatmentStopped() {
    final found = stopped.values.toList()
      ..sort((a, b) => b.date!.compareTo(a.date!));
    _add(
      AdviceKind.treatmentStopped,
      AdviceUrgency.later,
      facts: [
        for (final f in found) '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Treatment may be unfinished',
      reason:
          '${_count(found.length, 'patient')} had a sitting over 2 weeks ago '
          'and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${_capital(f.label)}, last sitting '
                '${_dayFormat.format(f.date!)}',
            action: AdviceDo.book,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _referralSilent() {
    final found = [
      for (final f in s.awaitingReferrals)
        if (f.date != null &&
            _daysAgo(f.date!) > 14 &&
            _daysAgo(f.date!) <= _staleDays &&
            _active(f.patientId))
          f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));
    _add(
      AdviceKind.referralSilent,
      AdviceUrgency.later,
      facts: [
        for (final f in found)
          '${f.patientId}/${f.label}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'No reply to referrals',
      reason:
          '${_count(found.length, 'referral')} sent over 2 weeks ago '
          '${found.length == 1 ? 'has' : 'have'} no report back.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: [
              if (f.label.trim().isNotEmpty) 'To ${f.label.trim()}',
              '${_daysAgo(f.date!)} days ago',
            ].join(', '),
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _painNotImproving() {
    final scores = <String, List<AdvisorFact>>{};
    for (final f in s.painScores) {
      if (f.date != null && f.value != null) {
        (scores[f.patientId] ??= []).add(f);
      }
    }
    final rows = <AdviceRow>[];
    final facts = <String>[];
    for (final MapEntry(key: patient, value: list) in scores.entries) {
      list.sort((a, b) => a.date!.compareTo(b.date!));
      final first = list.first.value!;
      final latest = list.last.value!;
      if (list.length < 4 ||
          latest < 4 ||
          first - latest >= 2 ||
          _daysAgo(list.last.date!) > _painRecentDays ||
          !_active(patient)) {
        continue;
      }
      facts.add('$patient/${list.length}');
      rows.add(
        AdviceRow(
          title: _name(patient),
          subtitle:
              'Pain $first at first, $latest now, over ${list.length} scores',
          action: AdviceDo.openPatient,
          patientId: patient,
        ),
      );
    }
    _add(
      AdviceKind.painNotImproving,
      AdviceUrgency.later,
      facts: facts,
      title: 'Review the plan',
      reason:
          '${_count(rows.length, 'patient')} '
          '${rows.length == 1 ? 'has' : 'have'} pain still 4 or more and less '
          'than 2 points better.',
      rows: rows,
    );
  }

  void _packageUsedUp() {
    final found = <String, AdvisorFact>{
      for (final f in s.usedUpPackages)
        if (f.date != null &&
            _daysAgo(f.date!) <= 30 &&
            !upcoming.contains(f.patientId) &&
            _active(f.patientId))
          f.patientId: f,
    };
    String package(AdvisorFact f) => f.label.trim().isEmpty
        ? 'session package'
        : '${f.label.trim()} package';
    _add(
      AdviceKind.packageUsedUp,
      AdviceUrgency.later,
      facts: [
        for (final f in found.values)
          '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Offer a renewal',
      reason:
          '${_count(found.length, 'patient')} used the last session in the past '
          '30 days and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final f in found.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${_capital(package(f))}, finished '
                '${_dayFormat.format(f.date!)}',
            action: AdviceDo.message,
            patientId: f.patientId,
            message:
                'Hello ${_name(f.patientId)}, you have used all the sessions '
                'in your ${package(f)}. Would you like to renew it?',
          ),
      ],
    );
  }

  void _newNoReturn() {
    final done = <String, List<Visit>>{};
    for (final v in visits) {
      if (v.status == VisitStatus.completed) {
        (done[v.patientId] ??= []).add(v);
      }
    }
    final found = [
      for (final MapEntry(key: patient, value: list) in done.entries)
        if (list.length == 1 &&
            _daysAgo(list.single.scheduledStart) >= 30 &&
            _daysAgo(list.single.scheduledStart) <= 90 &&
            _active(patient) &&
            !upcoming.contains(patient) &&
            // Already asked back by another card.
            !overdue.containsKey(patient) &&
            !stalled.containsKey(patient) &&
            !agreed.containsKey(patient) &&
            !stopped.containsKey(patient))
          list.single,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
    _add(
      AdviceKind.newNoReturn,
      AdviceUrgency.later,
      facts: [for (final v in found) v.id],
      title: 'Invite first-time patients back',
      reason:
          '${_count(found.length, 'patient')} came once, 30 to 90 days ago, '
          'and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: 'Visited ${_dayFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            message:
                'Hello ${_name(v.patientId)}, it has been a while since your '
                'visit on ${_dayFormat.format(v.scheduledStart)}. Would you '
                'like to book another one?',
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
        confidence: _forecastConfidence(_scheduledOn(day)),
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
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, busy.$1)),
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
      (a, b) =>
          (b.$2.actual - b.$2.booked).compareTo(a.$2.actual - a.$2.booked),
    );
    final maxSamples = found.fold<int>(
      kMinSamples,
      (m, e) => math.max(m, e.$2.samples),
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
      confidence: 0.5 + (maxSamples - kMinSamples) * 0.03,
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

    final found = <({DateTime start, int usual, int booked, int samples})>[];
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
            samples: e.value,
          ));
        }
        break;
      }
    }
    if (found.isEmpty) return;
    found.sort((a, b) => a.start.compareTo(b.start));
    final first = found.first;
    final maxSamples = found.fold<int>(6, (m, f) => math.max(m, f.samples));
    _add(
      AdviceKind.walkInHours,
      AdviceUrgency.later,
      facts: [
        for (final f in found) '${queueDateKeyFor(f.start)}/${f.start.hour}',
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
      confidence: 0.5 + (maxSamples - 6) * 0.05,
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
        confidence: 0.5 + (gaps.length - 8) * 0.05,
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
          facts: [queueDateKeyFor(day), for (final v in better) v.id],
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
      rows: const [AdviceRow(title: 'Check hours', action: AdviceDo.openHours)],
    );
  }

  String _queueName(QueueEntry q) {
    if (q.patientId != null && q.patientId!.isNotEmpty) {
      return _name(q.patientId!);
    }
    final w = q.walkInName?.trim() ?? '';
    return w.isEmpty ? 'Token #${q.tokenNumber}' : w;
  }

  void _consultationRunningLong() {
    final todayKey = queueDateKeyFor(today);
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var worstOver = 0;

    for (final q in queue) {
      if (q.queueDate != todayKey ||
          q.status != QueueStatus.inConsultation ||
          q.consultationStartedAt == null) {
        continue;
      }
      final doctor = q.attendingDoctorUid;
      final hasWaiting =
          queue.any(
            (other) =>
                other.id != q.id &&
                other.queueDate == todayKey &&
                other.attendingDoctorUid == doctor &&
                (other.status == QueueStatus.waiting ||
                    other.status == QueueStatus.called),
          ) ||
          _scheduledOn(today).any((v) {
            if (v.attendingDoctorUid != doctor || v.id == q.linkedVisitId) {
              return false;
            }
            final qList = linked[v.id];
            if (qList == null || qList.isEmpty) return true;
            return qList.any(
              (e) =>
                  e.status == QueueStatus.waiting ||
                  e.status == QueueStatus.called,
            );
          });
      if (!hasWaiting) continue;

      final v = q.linkedVisitId == null ? null : byId[q.linkedVisitId!];
      final usual = v != null
          ? learned.minutesFor(v, hours)
          : (learned.byTreatment[treatmentKey(q.reason)]?.actual ??
                hours.lengths[treatmentKey(q.reason)] ??
                kWalkInMinutes);
      if (usual < 5) continue;

      final elapsed = now.difference(q.consultationStartedAt!).inMinutes;
      if (elapsed <= usual * 2) continue;

      worstOver = math.max(worstOver, elapsed - usual);
      facts.add('${q.id}@$elapsed');
      rows.add(
        AdviceRow(
          title: _queueName(q),
          subtitle: '$elapsed min in chair (usually $usual min)${_forDoctor(doctor)}',
          action: q.patientId != null && q.patientId!.isNotEmpty
              ? AdviceDo.openPatient
              : AdviceDo.openTab,
          patientId: q.patientId,
          visitId: v?.id,
          target: q.patientId != null && q.patientId!.isNotEmpty
              ? null
              : AdviceTarget.queue,
        ),
      );
    }

    _add(
      AdviceKind.consultationRunningLong,
      AdviceUrgency.now,
      facts: facts,
      title: 'Consultation running over',
      reason:
          '${_count(rows.length, 'consultation')} ${rows.length == 1 ? 'is' : 'are'} '
          'past twice the usual length with a patient waiting ($worstOver min over).',
      rows: rows,
    );
  }

  void _skippedTokenForgotten() {
    final todayKey = queueDateKeyFor(today);
    final forgotten = [
      for (final q in queue)
        if (q.queueDate == todayKey &&
            q.status == QueueStatus.skipped &&
            now.difference(q.updatedAt).inMinutes >= 20)
          q,
    ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));

    _add(
      AdviceKind.skippedTokenForgotten,
      AdviceUrgency.now,
      facts: [for (final q in forgotten) q.id],
      title: 'Skipped token waiting',
      reason:
          '${_count(forgotten.length, 'skipped token')} '
          '${forgotten.length == 1 ? 'has' : 'have'} not been recalled for 20+ min.',
      rows: [
        for (final q in forgotten)
          AdviceRow(
            title: '#${q.tokenNumber} · ${_queueName(q)}',
            subtitle:
                'Skipped ${now.difference(q.updatedAt).inMinutes} min ago',
            action: AdviceDo.openTab,
            patientId: q.patientId,
            target: AdviceTarget.queue,
            refId: q.id,
          ),
      ],
    );
  }

  void _noBreak() {
    final rows = <AdviceRow>[];
    final facts = <String>[];
    final relevant = <Visit>[];
    var longestHours = 0.0;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final dayVisits =
            _doctorVisitsOn(doctor, day)
                .where(
                  (v) =>
                      offset > 0 ||
                      !v.scheduledStart
                          .add(Duration(minutes: learned.minutesFor(v, hours)))
                          .isBefore(now),
                )
                .toList()
              ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        if (dayVisits.length < 2) continue;

        DateTime? runStart;
        DateTime? runEnd;
        var runVisits = <Visit>[];

        void flushRun() {
          if (runStart == null || runEnd == null) return;
          final spanMin = runEnd.difference(runStart).inMinutes;
          if (spanMin >= 240) {
            final hrs = spanMin / 60;
            if (hrs > longestHours) longestHours = hrs;
            facts.add('$doctor@${queueDateKeyFor(day)}:${runStart.hour}');
            relevant.addAll(runVisits);
            rows.add(
              AdviceRow(
                title:
                    '${_capital(_dayWord(day))}: ${hrs.toStringAsFixed(hrs == hrs.roundToDouble() ? 0 : 1)} h straight${_forDoctor(doctor)}',
                subtitle:
                    '${_timeFormat.format(runStart)} to ${_timeFormat.format(runEnd)} (${runVisits.length} bookings)',
                action: AdviceDo.openDay,
                day: day,
              ),
            );
          }
        }

        for (final v in dayVisits) {
          final vStart = v.scheduledStart;
          final vEnd = vStart.add(Duration(minutes: learned.minutesFor(v, hours)));
          if (runStart == null) {
            runStart = vStart;
            runEnd = vEnd;
            runVisits = [v];
          } else if (vStart.difference(runEnd!).inMinutes < 5) {
            if (vEnd.isAfter(runEnd)) runEnd = vEnd;
            runVisits.add(v);
          } else {
            flushRun();
            runStart = vStart;
            runEnd = vEnd;
            runVisits = [v];
          }
        }
        flushRun();
      }
    }

    _add(
      AdviceKind.noBreak,
      AdviceUrgency.soon,
      facts: facts,
      title: 'Long stretch without a break',
      reason:
          '${_count(rows.length, 'stretch')} of 4+ hours booked back to back '
          '(up to ${longestHours.toStringAsFixed(1)} h).',
      rows: rows,
      confidence: _forecastConfidence(relevant),
    );
  }

  void _noTravelTime() {
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var anyToday = false;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final dayVisits =
            _doctorVisitsOn(doctor, day)
                .where(
                  (v) =>
                      offset > 0 ||
                      v.scheduledStart
                          .add(Duration(minutes: v.durationMinutes))
                          .isAfter(now),
                )
                .toList()
              ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        for (var i = 0; i + 1 < dayVisits.length; i++) {
          final a = dayVisits[i];
          final b = dayVisits[i + 1];
          if (a.visitType != VisitType.home && b.visitType != VisitType.home) {
            continue;
          }
          final aEnd = a.scheduledStart.add(
            Duration(minutes: a.durationMinutes),
          );
          final gap = b.scheduledStart.difference(aEnd).inMinutes;
          if (gap > 0) continue;
          if (offset == 0) anyToday = true;
          final home = a.visitType == VisitType.home ? a : b;
          facts.add('${a.id}->${b.id}');
          rows.add(
            AdviceRow(
              title:
                  '${_name(home.patientId)} (${_capital(_dayWord(day))}, ${_timeFormat.format(home.scheduledStart)})',
              subtitle:
                  'Home visit has no gap next to ${_name(home == a ? b.patientId : a.patientId)}',
              action: AdviceDo.openDay,
              patientId: home.patientId,
              visitId: home.id,
              day: day,
            ),
          );
        }
      }
    }

    _add(
      AdviceKind.noTravelTime,
      anyToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: facts,
      title: 'Add travel time for home visit',
      reason:
          '${_count(rows.length, 'home visit')} booked right next to another patient with no travel gap.',
      rows: rows,
    );
  }

  void _oneDoctorOverloaded() {
    if (doctors.length < 2) return;
    final rows = <AdviceRow>[];
    final facts = <String>[];
    final relevant = <Visit>[];
    var anyToday = false;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      final stats =
          <({String doctor, int openMin, int bookedMin, List<Visit> visits})>[];
      for (final doctor in doctors) {
        final spans = hours.sessions(doctor, day);
        final openMin = spans.fold<int>(
          0,
          (sum, s) => sum + s.end.difference(s.start).inMinutes,
        );
        if (openMin <= 0) continue;
        final list = _doctorVisitsOn(doctor, day).toList();
        final bookedMin = list.fold<int>(
          0,
          (sum, v) => sum + learned.minutesFor(v, hours),
        );
        stats.add((
          doctor: doctor,
          openMin: openMin,
          bookedMin: bookedMin,
          visits: list,
        ));
      }
      if (stats.length < 2) continue;

      final busy = stats
          .where((d) => d.bookedMin >= d.openMin * 0.85)
          .toList()
        ..sort((a, b) => (b.bookedMin / b.openMin).compareTo(a.bookedMin / a.openMin));
      final free = stats
          .where(
            (d) =>
                d.openMin - d.bookedMin >= 60 &&
                d.bookedMin <= d.openMin * 0.5,
          )
          .toList()
        ..sort((a, b) => (b.openMin - b.bookedMin).compareTo(a.openMin - a.bookedMin));
      if (busy.isEmpty || free.isEmpty) continue;

      final topBusy = busy.first;
      final topFree = free.first;
      if (topBusy.doctor == topFree.doctor) continue;
      if (offset == 0) anyToday = true;

      final busyName = s.doctorNames[topBusy.doctor]?.trim().isNotEmpty == true
          ? s.doctorNames[topBusy.doctor]!.trim()
          : 'One doctor';
      final freeName = s.doctorNames[topFree.doctor]?.trim().isNotEmpty == true
          ? s.doctorNames[topFree.doctor]!.trim()
          : 'Another doctor';
      final pct = ((topBusy.bookedMin / topBusy.openMin) * 100).round();
      final freeMin = topFree.openMin - topFree.bookedMin;

      facts.add('${queueDateKeyFor(day)}:${topBusy.doctor}->${topFree.doctor}');
      relevant..addAll(topBusy.visits)..addAll(topFree.visits);
      rows.add(
        AdviceRow(
          title: '${_capital(_dayWord(day))}: $busyName $pct% full',
          subtitle: '$freeName has $freeMin min open',
          action: AdviceDo.openDay,
          day: day,
        ),
      );
    }

    _add(
      AdviceKind.oneDoctorOverloaded,
      anyToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: facts,
      title: 'Balance bookings across doctors',
      reason:
          '${_count(rows.length, 'day')} where one doctor is nearly full while another is free.',
      rows: rows,
      confidence: _forecastConfidence(relevant),
    );
  }

  void _weekdayRunsLate() {
    const weekdayNames = [
      '',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final from = _plus(today, -42);
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var maxWeeks = 4;

    for (final doctor in doctors) {
      for (var weekday = 1; weekday <= 7; weekday++) {
        final overruns = <int>[];
        for (var day = from; day.isBefore(today); day = _plus(day, 1)) {
          if (day.weekday != weekday) continue;
          final dayVisits = [
            for (final v in byDay[day] ?? const <Visit>[])
              if (v.attendingDoctorUid == doctor &&
                  v.status != VisitStatus.cancelled &&
                  v.status != VisitStatus.missed)
                v,
          ];
          if (dayVisits.isEmpty) continue;
          int? worstOver;
          for (final v in dayVisits) {
            final entries = linked[v.id] ?? const <QueueEntry>[];
            for (final q in entries) {
              final end = q.completedAt;
              final start = q.consultationStartedAt;
              int? over;
              if (end != null) {
                final bookedEnd = v.scheduledStart.add(
                  Duration(minutes: v.durationMinutes),
                );
                over = end.difference(bookedEnd).inMinutes;
              } else if (start != null) {
                over = start.difference(v.scheduledStart).inMinutes;
              }
              if (over != null && (worstOver == null || over > worstOver)) {
                worstOver = over;
              }
            }
          }
          if (worstOver != null && worstOver >= 20) {
            overruns.add(worstOver);
          }
        }
        if (overruns.length < 4) continue;
        if (overruns.length > maxWeeks) maxWeeks = overruns.length;

        final typical = median(overruns);
        var nextDay = today;
        while (nextDay.weekday != weekday) {
          nextDay = _plus(nextDay, 1);
        }
        facts.add('$doctor:w$weekday:${overruns.length}');
        rows.add(
          AdviceRow(
            title: '${weekdayNames[weekday]}s${_forDoctor(doctor)}',
            subtitle:
                'Ran ${overruns.length} of the last 6 weeks $typical min over',
            action: AdviceDo.openDay,
            day: nextDay,
          ),
        );
      }
    }

    _add(
      AdviceKind.weekdayRunsLate,
      AdviceUrgency.later,
      facts: facts,
      title: 'One weekday keeps running late',
      reason:
          '${_count(rows.length, 'weekday')} ran 20+ min over in at least 4 of the last 6 weeks.',
      rows: rows,
      confidence: 0.5 + (maxWeeks - 4) * 0.1,
    );
  }

  void _repeatCanceller() {
    final from = _plus(today, -90);
    final cancels = <String, int>{};
    for (final v in visits) {
      if (v.status == VisitStatus.cancelled &&
          !v.scheduledStart.isBefore(from) &&
          !v.scheduledStart.isAfter(_plus(today, 1))) {
        cancels[v.patientId] = (cancels[v.patientId] ?? 0) + 1;
      }
    }

    final nextByPatient = <String, Visit>{};
    for (final v in visits) {
      if (v.status == VisitStatus.scheduled &&
          !v.scheduledStart.isBefore(today) &&
          (cancels[v.patientId] ?? 0) >= 3) {
        nextByPatient.putIfAbsent(v.patientId, () => v);
      }
    }

    final found = nextByPatient.values.toList()
      ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    final maxCancels = found.fold<int>(
      3,
      (m, v) => math.max(m, cancels[v.patientId] ?? 0),
    );

    _add(
      AdviceKind.repeatCanceller,
      AdviceUrgency.soon,
      facts: [
        for (final v in found) '${v.patientId}:${cancels[v.patientId]}/${v.id}',
      ],
      title: 'Confirm repeat cancellers',
      reason:
          '${_count(found.length, 'patient')} cancelled 3+ visits in 90 days '
          'and ${found.length == 1 ? 'has' : 'have'} a new booking.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                'Cancelled ${cancels[v.patientId]} times · Next ${_whenFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            visitId: v.id,
            message:
                'Hello ${_name(v.patientId)}, just checking you are still good '
                'for ${_whenFormat.format(v.scheduledStart)}.',
          ),
      ],
      confidence: 0.5 + (maxCancels - 3) * 0.1,
    );
  }

  Set<String> _packageExpiring() {
    final found = <String, AdvisorFact>{};
    for (final f in s.expiringPackages) {
      if (f.date == null || (f.value ?? 0) <= 0 || !_active(f.patientId)) {
        continue;
      }
      if (overdue.containsKey(f.patientId) ||
          stalled.containsKey(f.patientId) ||
          agreed.containsKey(f.patientId) ||
          stopped.containsKey(f.patientId)) {
        continue;
      }
      final daysLeft = _dayOf(f.date!).difference(today).inDays;
      if (daysLeft < 0 || daysLeft > 14) continue;
      final existing = found[f.patientId];
      if (existing == null || f.date!.isBefore(existing.date!)) {
        found[f.patientId] = f;
      }
    }

    final list = found.values.toList()
      ..sort((a, b) => a.date!.compareTo(b.date!));

    _add(
      AdviceKind.packageExpiring,
      AdviceUrgency.soon,
      facts: [
        for (final f in list) '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Packages expiring soon',
      reason:
          '${_count(list.length, 'patient')} ${list.length == 1 ? 'has' : 'have'} '
          'a package expiring within 14 days with sessions left.',
      rows: [
        for (final f in list)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${f.value} session${f.value == 1 ? '' : 's'} left · expires ${_dayFormat.format(f.date!)}',
            action: AdviceDo.message,
            patientId: f.patientId,
            day: f.date,
            message:
                'Hello ${_name(f.patientId)}, you still have ${f.value} '
                'session${f.value == 1 ? '' : 's'} left in ${f.label} '
                '(expires ${_dayFormat.format(f.date!)}). Would you like to book?',
          ),
      ],
    );
    return found.keys.toSet();
  }

  void _notSeenIn6Months(Set<String> expiringPatients) {
    final completedCount = <String, int>{};
    final latestSeen = <String, DateTime>{};
    for (final v in visits) {
      if (v.status != VisitStatus.completed) continue;
      completedCount[v.patientId] = (completedCount[v.patientId] ?? 0) + 1;
      final known = latestSeen[v.patientId];
      if (known == null || v.scheduledStart.isAfter(known)) {
        latestSeen[v.patientId] = v.scheduledStart;
      }
    }

    final excluded = {
      ...overdue.keys,
      ...stalled.keys,
      ...agreed.keys,
      ...stopped.keys,
      ...expiringPatients,
      for (final f in s.awaitingReferrals) f.patientId,
      for (final f in s.usedUpPackages) f.patientId,
    };

    final found = <({String patientId, int count, DateTime last})>[];
    for (final e in completedCount.entries) {
      final patient = e.key;
      if (e.value < 3) continue;
      final last = latestSeen[patient]!;
      if (_daysAgo(last) < 180) continue;
      if (!_active(patient) ||
          upcoming.contains(patient) ||
          excluded.contains(patient)) {
        continue;
      }
      found.add((patientId: patient, count: e.value, last: last));
    }
    found.sort((a, b) => b.last.compareTo(a.last));

    _add(
      AdviceKind.notSeenIn6Months,
      AdviceUrgency.later,
      facts: [
        for (final x in found) '${x.patientId}@${queueDateKeyFor(x.last)}',
      ],
      title: 'Check in with regulars',
      reason:
          '${_count(found.length, 'regular patient')} visited 3+ times but not in 6 months, with nothing booked.',
      rows: [
        for (final x in found)
          AdviceRow(
            title: _name(x.patientId),
            subtitle:
                '${x.count} visits · last seen ${_dayFormat.format(x.last)}',
            action: AdviceDo.message,
            patientId: x.patientId,
            message:
                'Hello ${_name(x.patientId)}, it has been a while since your last visit. '
                'Let us know if you would like to book a check-up.',
          ),
      ],
    );
  }

  void _notesUnfinished() {
    final notedVisits = s.notedVisitIds;
    if (notedVisits == null) return;
    final notedDays = s.notedPatientDayKeys ?? const <String>{};

    final missing = [
      for (final v in visits)
        if (v.status == VisitStatus.completed &&
            _daysAgo(v.scheduledStart) >= 2 &&
            _daysAgo(v.scheduledStart) <= 30 &&
            !notedVisits.contains(v.id) &&
            !notedDays.contains('${v.patientId}@${queueDateKeyFor(v.scheduledStart)}'))
          v,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));

    _add(
      AdviceKind.notesUnfinished,
      AdviceUrgency.soon,
      facts: [for (final v in missing) v.id],
      title: 'Finish consultation notes',
      reason:
          '${_count(missing.length, 'completed visit')} from 2+ days ago still '
          '${missing.length == 1 ? 'has' : 'have'} no note.',
      rows: [
        for (final v in missing)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                '${_dayFormat.format(v.scheduledStart)} · ${_daysAgo(v.scheduledStart)} days ago',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  /// A UPI QR or bank details went up 5+ minutes ago and no bank SMS came,
  /// nor did anyone tap "Received": the money may have gone to a UPI ID
  /// whose SMS reaches another phone, or never come at all.
  void _paymentUnconfirmed() {
    final waiting = [
      for (final f in s.unconfirmedPayments)
        if (f.date != null &&
            (f.value ?? 0) > 0 &&
            !s.now.difference(f.date!).isNegative &&
            s.now.difference(f.date!) >= const Duration(minutes: 5))
          f,
    ]..sort((a, b) => b.date!.compareTo(a.date!));
    if (waiting.isEmpty) return;
    final total = waiting.fold<int>(0, (sum, f) => sum + f.value!);
    _add(
      AdviceKind.paymentUnconfirmed,
      AdviceUrgency.now,
      facts: [
        for (final f in waiting)
          '${f.patientId}:${f.date!.millisecondsSinceEpoch}',
      ],
      title: waiting.length == 1
          ? 'Payment not confirmed'
          : 'Payments not confirmed',
      reason:
          'No bank SMS for ${_rupees.format(total / 100)} in 5 minutes. '
          'Check the UPI app the money goes to, then mark it received.',
      rows: [
        for (final f in waiting)
          AdviceRow(
            title: s.patients.containsKey(f.patientId)
                ? _name(f.patientId)
                : f.label,
            subtitle:
                '${_rupees.format(f.value! / 100)} · asked at '
                '${DateFormat.jm().format(f.date!)}',
            action: s.patients.containsKey(f.patientId)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId: s.patients.containsKey(f.patientId) ? f.patientId : null,
            target: s.patients.containsKey(f.patientId)
                ? null
                : AdviceTarget.revenue,
          ),
      ],
    );
  }

  void _duesOver30() {
    final byPatient = <String, ({int amount, DateTime oldest, String label})>{};
    for (final f in s.overduePendingPayments) {
      if (f.date == null || (f.value ?? 0) <= 0 || _daysAgo(f.date!) <= 30) {
        continue;
      }
      final prev = byPatient[f.patientId];
      final sum = (prev?.amount ?? 0) + f.value!;
      final oldest = prev == null || f.date!.isBefore(prev.oldest)
          ? f.date!
          : prev.oldest;
      final label = prev == null ? f.label : prev.label;
      byPatient[f.patientId] = (amount: sum, oldest: oldest, label: label);
    }
    if (byPatient.isEmpty) return;

    final entries = byPatient.entries.toList()
      ..sort((a, b) => b.value.amount.compareTo(a.value.amount));
    final total = entries.fold<int>(0, (s, e) => s + e.value.amount);

    _add(
      AdviceKind.duesOver30,
      AdviceUrgency.soon,
      facts: [
        for (final e in entries) '${e.key}:${e.value.amount}',
      ],
      title: 'Pending payments past 30 days',
      reason:
          '${_count(entries.length, 'patient')} owe ${_rupees.format(total)} '
          'older than 30 days.',
      rows: [
        for (final e in entries)
          AdviceRow(
            title: _name(e.key),
            subtitle:
                '${_rupees.format(e.value.amount)} · since ${_dayFormat.format(e.value.oldest)}',
            action: s.patients.containsKey(e.key)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId: s.patients.containsKey(e.key) ? e.key : null,
            target: s.patients.containsKey(e.key) ? null : AdviceTarget.revenue,
            message: s.patients.containsKey(e.key)
                ? _duesMessage(e.key, e.value.amount)
                : null,
          ),
      ],
    );
  }

  void _invoicesUnpaid() {
    final found = [
      for (final f in s.unpaidInvoices)
        if (f.date != null && (f.value ?? 0) > 0 && _daysAgo(f.date!) >= 30) f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));
    if (found.isEmpty) return;

    final total = found.fold<int>(0, (s, f) => s + (f.value ?? 0));
    _add(
      AdviceKind.invoicesUnpaid,
      AdviceUrgency.soon,
      facts: [
        for (final f in found) '${f.patientId}@${queueDateKeyFor(f.date!)}:${f.value}',
      ],
      title: 'Invoices unpaid 30+ days',
      reason:
          '${_count(found.length, 'invoice')} worth ${_rupees.format(total)} '
          '${found.length == 1 ? 'has' : 'have'} been unpaid for 30+ days.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? _name(f.patientId)
                : (f.label.isEmpty ? 'Invoice' : f.label),
            subtitle:
                '${_rupees.format(f.value ?? 0)} unpaid · ${_daysAgo(f.date!)} days old',
            action:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? f.patientId
                : null,
            target:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? null
                : AdviceTarget.revenue,
            message:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? _duesMessage(f.patientId, f.value ?? 0)
                : null,
          ),
      ],
    );
  }

  void _collectionLow() {
    final from7 = _plus(today, -6);
    final from8w = _plus(today, -62);
    var last7 = 0.0;
    final weekBuckets = List<double>.filled(8, 0.0);

    for (final e in s.moneyEntries) {
      if (e.isExpense || e.amount <= 0) continue;
      final d = _dayOf(e.date);
      if (d.isAfter(today)) continue;
      if (!d.isBefore(from7)) {
        last7 += e.amount;
      } else if (!d.isBefore(from8w)) {
        final daysBeforeLastWeek = _plus(today, -7).difference(d).inDays;
        final bucket = daysBeforeLastWeek ~/ 7;
        if (bucket >= 0 && bucket < 8) {
          weekBuckets[bucket] += e.amount;
        }
      }
    }

    final activeWeeks = [
      for (final w in weekBuckets)
        if (w > 0) w.round(),
    ];
    if (activeWeeks.length < 4) return;
    final usual = median(activeWeeks);
    if (usual <= 0 || last7 >= usual * 0.6) return;

    final pctDown = (((usual - last7) / usual) * 100).round();
    _add(
      AdviceKind.collectionLow,
      AdviceUrgency.later,
      facts: [queueDateKeyFor(today), '${last7.round()}/$usual'],
      title: 'Collections below usual',
      reason:
          'Last 7 days brought ${_rupees.format(last7.round())}, '
          '$pctDown% below your 8-week usual (${_rupees.format(usual)}/wk).',
      rows: [
        AdviceRow(
          title: 'Review collections',
          subtitle:
              '${_rupees.format(last7.round())} in 7 days vs ${_rupees.format(usual)} usual',
          action: AdviceDo.openTab,
          target: AdviceTarget.revenue,
        ),
      ],
      confidence: 0.5 + (activeWeeks.length - 4) * 0.1,
    );
  }

  void _expenseHigh() {
    final from7 = _plus(today, -6);
    final from8w = _plus(today, -62);
    final recentByCat = <String, double>{};
    final priorBucketsByCat = <String, List<double>>{};
    final displayCat = <String, String>{};

    for (final e in s.moneyEntries) {
      if (!e.isExpense || e.amount <= 0) continue;
      final d = _dayOf(e.date);
      if (d.isAfter(today)) continue;
      final rawCat = e.category.trim().isEmpty ? 'General' : e.category.trim();
      final key = rawCat.toLowerCase();
      displayCat.putIfAbsent(key, () => rawCat);
      if (!d.isBefore(from7)) {
        recentByCat[key] = (recentByCat[key] ?? 0) + e.amount;
      } else if (!d.isBefore(from8w)) {
        final daysBefore = _plus(today, -7).difference(d).inDays;
        final bucket = daysBefore ~/ 7;
        if (bucket >= 0 && bucket < 8) {
          (priorBucketsByCat[key] ??= List<double>.filled(8, 0.0))[bucket] +=
              e.amount;
        }
      }
    }

    final rows = <AdviceRow>[];
    final facts = <String>[];
    var maxWeeks = 3;

    for (final entry in recentByCat.entries) {
      final buckets = priorBucketsByCat[entry.key];
      if (buckets == null) continue;
      final active = [
        for (final w in buckets)
          if (w > 0) w.round(),
      ];
      if (active.length < 3) continue;
      final usual = median(active);
      final recent = entry.value.round();
      if (usual <= 0 || recent <= usual * 1.5 || (recent - usual) < 500) {
        continue;
      }
      if (active.length > maxWeeks) maxWeeks = active.length;
      final name = _capital(displayCat[entry.key]!);
      facts.add('${entry.key}:$recent/$usual');
      rows.add(
        AdviceRow(
          title: name,
          subtitle:
              '${_rupees.format(recent)} this week vs ${_rupees.format(usual)} usual',
          action: AdviceDo.openTab,
          target: AdviceTarget.revenue,
        ),
      );
    }

    _add(
      AdviceKind.expenseHigh,
      AdviceUrgency.later,
      facts: facts,
      title: 'Expense above usual',
      reason:
          '${_count(rows.length, 'expense category')} ran higher than usual in the last 7 days.',
      rows: rows,
      confidence: 0.5 + (maxWeeks - 3) * 0.08,
    );
  }

  void _sterilisationNotLogged() {
    if (s.sterilizationLoggedToday != false) return;
    final todayKey = queueDateKeyFor(today);
    final todayVisitCount = [
      for (final v in byDay[today] ?? const <Visit>[])
        if (v.status != VisitStatus.cancelled && v.status != VisitStatus.missed)
          v,
    ].length;
    final todayQueueCount = queue
        .where(
          (q) =>
              q.queueDate == todayKey && q.status != QueueStatus.cancelled,
        )
        .length;
    final total = math.max(todayVisitCount, todayQueueCount);
    if (total == 0) return;

    _add(
      AdviceKind.sterilisationNotLogged,
      AdviceUrgency.now,
      facts: [todayKey],
      title: 'Sterilisation not logged',
      reason: '${_count(total, 'visit')} today and no autoclave cycle logged yet.',
      rows: [
        AdviceRow(
          title: 'Log sterilisation cycle',
          subtitle: '${_count(total, 'visit')} today',
          action: AdviceDo.openTab,
          target: AdviceTarget.sterilization,
        ),
      ],
    );
  }

  void _stockRunningOut() {
    final items = [
      for (final f in s.runningOutStock)
        if ((f.value ?? 99) <= 7) f,
    ]..sort((a, b) => (a.value ?? 7).compareTo(b.value ?? 7));
    if (items.isEmpty) return;

    final urgent = (items.first.value ?? 7) <= 2;
    _add(
      AdviceKind.stockRunningOut,
      urgent ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [for (final f in items) '${f.patientId}:${f.value}'],
      title: 'Stock running out soon',
      reason:
          '${_count(items.length, 'item')} will run out within 7 days at current use.',
      rows: [
        for (final f in items)
          AdviceRow(
            title: f.label,
            subtitle: (f.value ?? 0) <= 0
                ? 'Out of stock'
                : 'About ${f.value} day${f.value == 1 ? '' : 's'} left',
            action: AdviceDo.openTab,
            target: AdviceTarget.inventory,
          ),
      ],
    );
  }

  void _staffTasksOverdue() {
    final items = [
      for (final f in s.overdueTasks)
        if (f.date != null && f.date!.isBefore(now)) f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));

    _add(
      AdviceKind.staffTasksOverdue,
      AdviceUrgency.soon,
      facts: [for (final f in items) f.patientId],
      title: 'Assigned tasks overdue',
      reason:
          '${_count(items.length, 'assigned task')} '
          '${items.length == 1 ? 'is' : 'are'} past due.',
      rows: [
        for (final f in items)
          AdviceRow(
            title: f.label,
            subtitle: 'Was due ${_dayFormat.format(f.date!)}',
            action: AdviceDo.openTab,
            target: AdviceTarget.todos,
            refId: f.patientId,
          ),
      ],
    );
  }

  void _subscriptionExpiring() {
    final days = s.subscriptionDaysRemaining;
    if (days == null || days < 0 || days > 7) return;

    _add(
      AdviceKind.subscriptionExpiring,
      days <= 2 ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [queueDateKeyFor(today), '$days'],
      title: 'Clinic plan expiring soon',
      reason: days == 0
          ? 'Your subscription expires today.'
          : 'Your subscription expires in $days day${days == 1 ? '' : 's'}.',
      rows: [
        AdviceRow(
          title: 'Open Plan & billing',
          subtitle: days == 0 ? 'Expires today' : '$days day${days == 1 ? '' : 's'} left',
          action: AdviceDo.openTab,
          target: AdviceTarget.subscription,
        ),
      ],
    );
  }

  void _creditsLow() {
    const lowMark = 10;
    final balance = s.scanCreditsBalance;
    if (balance == null || balance >= lowMark) return;

    _add(
      AdviceKind.creditsLow,
      AdviceUrgency.soon,
      facts: ['$balance'],
      title: 'Scan credits low',
      reason: '$balance scan credit${balance == 1 ? '' : 's'} left (below $lowMark).',
      rows: [
        AdviceRow(
          title: 'Buy scan credits',
          subtitle: '$balance left',
          action: AdviceDo.openTab,
          target: AdviceTarget.subscription,
        ),
      ],
    );
  }

  void _documentsIncomplete() {
    if (!s.documentsMissingRegNo && !s.documentsMissingLetterhead) return;
    final missing = <String>[
      if (s.documentsMissingLetterhead) 'letterhead',
      if (s.documentsMissingRegNo) 'registration number',
    ];
    _add(
      AdviceKind.documentsIncomplete,
      AdviceUrgency.later,
      facts: missing,
      title: 'Document details incomplete',
      reason: '${_capital(missing.join(' and '))} missing from clinic documents.',
      rows: [
        if (s.documentsMissingLetterhead)
          const AdviceRow(
            title: 'Add clinic letterhead',
            subtitle: 'Clinic name missing on PDFs',
            action: AdviceDo.openTab,
            target: AdviceTarget.documents,
          ),
        if (s.documentsMissingRegNo)
          const AdviceRow(
            title: 'Add registration number',
            subtitle: 'Missing on prescriptions and receipts',
            action: AdviceDo.openTab,
            target: AdviceTarget.documents,
          ),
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
          v.scheduledStart
              .add(Duration(minutes: v.durationMinutes))
              .isAfter(from))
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
