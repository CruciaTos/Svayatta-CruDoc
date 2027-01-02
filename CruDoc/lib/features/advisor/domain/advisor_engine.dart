/// Turns the clinic's data into ranked suggestions. Pure.
library;

import 'dart:math' as math;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/learned_durations.dart';
import 'package:doctor_management_app/features/advisor/domain/reschedule_planner.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:intl/intl.dart';

part 'advisor_ops_rules.dart';
part 'advisor_patient_rules.dart';
part 'advisor_planning_rules.dart';
part 'advisor_schedule_rules.dart';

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
///
/// [showsOpenToday] is false for a viewer who is not shown today's open work,
/// so those patients stay on the other cards.
List<Advice> advise(AdvisorSnapshot snapshot, {bool showsOpenToday = true}) =>
    _Advisor(snapshot, showsOpenToday: showsOpenToday).run();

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
    for (final a in advise(snapshot, showsOpenToday: false))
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
  _Advisor(this.s, {this.showsOpenToday = true})
    : now = s.now,
      today = _dayOf(s.now),
      hours = s.hours,
      learned = LearnedDurations.learn(s.queue, s.visits);

  final AdvisorSnapshot s;
  final bool showsOpenToday;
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

  /// Who each patient last saw.
  late final Map<String, String> lastDoctor = {
    for (final v in visits)
      if (v.status == VisitStatus.completed) v.patientId: v.attendingDoctorUid,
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

  /// Untreated work from the last year, the most serious first.
  late final Map<String, UntreatedPatient> undone = {
    for (final u in s.untreated)
      if (u.recent case final recent? when _active(u.patientId))
        u.patientId: recent,
  };

  /// All dental work still open, however new or old.
  late final Map<String, UntreatedPatient> openWork = {
    for (final u in s.openWork ?? s.untreated)
      if (_active(u.patientId)) u.patientId: u,
  };

  /// A dentist's patients booked today who still have dental work to do.
  late final Map<String, Visit> openToday = {
    if (s.dentist)
      // Latest first, so the earliest visit of the day is the one kept.
      for (final v in _scheduledOn(today).reversed)
        if (openWork.containsKey(v.patientId)) v.patientId: v,
  };

  /// Agreed or suggested treatment with nothing booked.
  late final Map<String, UntreatedPatient> agreed = {
    for (final u in undone.values)
      if (u.planned case final planned?
          when u.nextVisit == null && !upcoming.contains(u.patientId))
        u.patientId: planned,
  };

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
      // One logged sitting finishes a filling, but not a root canal.
      for (final a in s.acceptedTreatments)
        for (final p in s.completedProcedures)
          if (_multiSitting.hasMatch(a.label) &&
              p.patientId == a.patientId &&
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
    _openWorkToday();
    _treatmentNotBooked();
    _findingNoPlan();
    _stalledPackage();
    final expiring = _packageExpiring();
    _requestsWaiting();
    _notSynced();
    _storageFull();
    _remindersOff();
    _oftenMissedSlot();
    _treatmentStopped();
    _homePainUp();
    _homeExerciseStopped();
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
    int maxRows = _maxRows,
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
        rows: rows.take(maxRows).toList(),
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
          !entries.any(hasArrived) &&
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
                      hasArrived(q),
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
      // Here, or their time has come and they may walk in any minute.
      final arrived =
          isToday &&
          entries.isNotEmpty &&
          (entries.any(hasArrived) || !booked.isAfter(now));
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
          // Admitted at once, they are still the one the day makes room for.
          tag:
              urgentEntry?.id ??
              (isToday ? entries : const <QueueEntry>[])
                  .where(
                    (q) =>
                        q.priority == QueuePriority.urgent &&
                        q.status == QueueStatus.inConsultation,
                  )
                  .firstOrNull
                  ?.id,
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

  /// Calendar days from [date] to today.
  int _daysAgo(DateTime date) =>
      (today.difference(_dayOf(date)).inHours / 24).round();

  /// Still on the books, so worth contacting.
  bool _active(String patientId) => s.patients[patientId]?.archived == false;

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

  String _queueName(QueueEntry q) {
    if (q.patientId != null && q.patientId!.isNotEmpty) {
      return _name(q.patientId!);
    }
    final w = q.walkInName?.trim() ?? '';
    return w.isEmpty ? 'Token #${q.tokenNumber}' : w;
  }

  /// A draft only: it is sent from WhatsApp by hand.
  String _duesMessage(String patientId, num amount) =>
      'Hello ${_name(patientId)}, a friendly reminder that '
      '${_rupees.format(amount)} is pending. Thank you.';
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
          (v) => a.linked[v.id]?.any((q) => hasArrived(q)) ?? false,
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

/// A wait this long needs no message: people expect it.
const int kQuietDelayMinutes = 20;

/// What an urgent patient does to the rest of today. Each row's minutes are
/// how late the patient will be seen by the time they were given; null when
/// there is no room for them before closing.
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
            minutes: to.difference(v.patientStart).inMinutes,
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
            minutes: impossible ? null : delay.inMinutes,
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
