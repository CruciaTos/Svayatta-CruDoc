import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/todos/data/todo_repository.dart';

/// The one quiet "today at the clinic" card in the phone's notification
/// shade (Android only).
///
/// The rule it follows: there is always exactly one CruDoc card in the
/// shade, it never buzzes, and it never feels like it is chasing you.
/// Interruptions (a referral, a task given to you) are separate, counted
/// pushes from the server gate (functions/src/notify/guard.ts); this card
/// is the calm one underneath.
///
/// The app plans what the card says for the next day, in 15-minute steps,
/// and hands the plan to Android (StandingNotice.kt). Android then keeps
/// the card up to date by itself, brings it back after a restart, and
/// after a swipe waits 15, 30, 60 minutes (at most 2 hours) before it
/// returns; at night it waits for the morning.
///
/// What it says depends on who is signed in:
///   doctor      their own next patient and how many are left.
///   front desk  (anyone with the schedule permission who isn't a
///               doctor) the next arrival and the hour ahead, clinic-wide.
///   staff       their tasks due today first, then the clinic's day.
/// It never names a patient: it can show on a lock screen.
enum StandingRole { doctor, frontDesk, staff }

StandingRole standingRoleOf(ClinicAccess a) {
  if (a.kind == MemberKind.doctor) return StandingRole.doctor;
  return a.perms.contains(ClinicPermission.schedule)
      ? StandingRole.frontDesk
      : StandingRole.staff;
}

/// One plan entry: what the card says from [at] on.
@immutable
class StandingEntry {
  const StandingEntry(this.at, this.title, this.body, {this.quiet = false});

  final DateTime at;
  final String title;
  final String body;

  /// Night: once swiped away, it stays away until the morning entry.
  final bool quiet;

  Map<String, Object> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'title': title,
    'body': body,
    'quiet': quiet,
  };

  bool sameText(StandingEntry o) =>
      o.title == title && o.body == body && o.quiet == quiet;
}

/// Evening after this hour, and night until [_dayStartHour], the card
/// looks at tomorrow.
const _eveningHour = 20;
const _dayStartHour = 7;
const _step = Duration(minutes: 15);

/// What the card says over the next [span], one entry per change.
/// Pure, so it can be tested without a phone.
List<StandingEntry> planStandingNotice({
  required StandingRole role,
  required String uid,
  required bool isOwner,
  required List<Visit> visits,
  required List<Todo> todos,
  required DateTime now,
  Duration span = const Duration(hours: 24),
  List<QueueEntry> todaysQueue = const [],
}) {
  bool mine(Visit v) =>
      role != StandingRole.doctor ||
      v.attendingDoctorUid == uid ||
      (v.attendingDoctorUid.isEmpty && isOwner);

  // Today's tokens are the truth about who is still to be seen (the same
  // rule as Up next): a visit whose token is finished or cancelled is not
  // "left", whatever the visit says.
  final tokenOf = {
    for (final e in todaysQueue)
      if (!e.isDeleted && (e.linkedVisitId ?? '').isNotEmpty)
        e.linkedVisitId!: e,
  };
  VisitStatus? effective(Visit v) {
    final t = tokenOf[v.id];
    if (t == null) return v.status;
    return switch (effectiveTokenStatus(t, v.status)) {
      QueueStatus.completed => VisitStatus.completed,
      QueueStatus.cancelled => null,
      _ => v.status == VisitStatus.missed ? null : VisitStatus.scheduled,
    };
  }

  final booked =
      [
          for (final v in visits)
            if (!v.isDeleted &&
                (v.status == VisitStatus.scheduled ||
                    v.status == VisitStatus.completed ||
                    tokenOf[v.id] != null))
              if (effective(v) case final s? when s != v.status)
                v.copyWith(status: s)
              else if (effective(v) != null)
                v,
        ].where((v) => v.status != VisitStatus.missed).where(mine).toList()
        ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));

  // Here and unseen right now: the token being served, and patients who
  // came and wait (the dashboard's waiting), by visit.
  final visitStatuses = {for (final v in visits) v.id: v.status};
  final waitingHere = {
    for (final e in callOrder(todaysQueue, now, visitStatuses: visitStatuses))
      ?e.linkedVisitId,
  };
  final servingHere = {
    for (final e in todaysQueue)
      if (!e.isDeleted && e.isActiveServing) ?e.linkedVisitId,
  };
  final open = todos.where((t) => !t.done && t.assignedTo == uid).toList();

  final out = <StandingEntry>[];
  // Start on the current quarter hour so the entries line up with
  // Android's ticks.
  var t = DateTime(
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute - now.minute % 15,
  );
  final end = now.add(span);
  while (t.isBefore(end)) {
    // Who is here now only describes the present; later steps go by the
    // booked times.
    final present = !t.isAfter(now);
    final e = _entryAt(
      role,
      booked,
      open,
      t,
      servingHere: present ? servingHere : const {},
      waitingHere: present ? waitingHere : const {},
    );
    if (out.isEmpty || !out.last.sameText(e)) out.add(e);
    t = t.add(_step);
  }
  return out;
}

StandingEntry _entryAt(
  StandingRole role,
  List<Visit> booked,
  List<Todo> open,
  DateTime t, {
  Set<String> servingHere = const {},
  Set<String> waitingHere = const {},
}) {
  DateTime endOf(Visit v) =>
      v.scheduledStart.add(Duration(minutes: v.durationMinutes));
  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  bool waiting(Visit v) => v.status == VisitStatus.scheduled;
  final today = booked.where((v) => sameDay(v.scheduledStart, t)).toList();
  // Someone with the doctor stays "now" past their slot; someone waiting
  // past theirs is still to be seen, and is counted apart.
  final left = today
      .where(
        (v) =>
            waiting(v) &&
            (endOf(v).isAfter(t) ||
                servingHere.contains(v.id) ||
                waitingHere.contains(v.id)),
      )
      .toList();
  final late = left
      .where(
        (v) =>
            waitingHere.contains(v.id) &&
            !servingHere.contains(v.id) &&
            !endOf(v).isAfter(t),
      )
      .toList();
  final now = left
      .where(
        (v) =>
            !late.contains(v) &&
            (servingHere.contains(v.id) || !v.scheduledStart.isAfter(t)),
      )
      .toList();
  final next = left.where((v) => v.scheduledStart.isAfter(t)).toList();
  final dueToday = open
      .where((x) => x.dueAt != null && !x.dueAt!.isAfter(_endOfDay(t)))
      .toList();
  final night = t.hour >= _eveningHour || t.hour < _dayStartHour;

  String tasks() => dueToday.isEmpty
      ? ''
      : '${dueToday.length} task${dueToday.length == 1 ? '' : 's'} due';
  String join(List<String> parts) =>
      parts.where((p) => p.isNotEmpty).join(' · ');
  String patients(int n) => '$n patient${n == 1 ? '' : 's'}';

  // The day is on: there is still someone to see (late clinics too).
  if (left.isNotEmpty) {
    switch (role) {
      case StandingRole.doctor:
        if (now.isEmpty && late.isNotEmpty) {
          return StandingEntry(
            t,
            '${patients(late.length)} waiting now',
            join([
              if (next.isNotEmpty)
                'Next booked at ${_hm(next.first.scheduledStart)}',
              tasks(),
            ]),
          );
        }
        if (now.isNotEmpty) {
          final v = now.first;
          return StandingEntry(
            t,
            'With a patient until ${_hm(endOf(v))}',
            join([
              next.isEmpty
                  ? 'Last one today'
                  : 'Next at ${_hm(next.first.scheduledStart)}',
              if (next.length > 1) '${next.length - 1} more after that',
              tasks(),
            ]),
          );
        }
        return StandingEntry(
          t,
          'Next patient at ${_hm(next.first.scheduledStart)}',
          join(['${patients(left.length)} left today', tasks()]),
        );
      case StandingRole.frontDesk:
        final hour = t.add(const Duration(hours: 1));
        final soon = next.where((v) => v.scheduledStart.isBefore(hour)).length;
        return StandingEntry(
          t,
          next.isEmpty
              ? 'Last patient in until ${_hm(endOf((now.isNotEmpty ? now : late).last))}'
              : 'Next arrival at ${_hm(next.first.scheduledStart)}',
          join([
            if (soon > 0) '$soon in the next hour',
            '${left.length} left today',
            tasks(),
          ]),
        );
      case StandingRole.staff:
        if (dueToday.isNotEmpty) {
          return StandingEntry(
            t,
            '${dueToday.length} task${dueToday.length == 1 ? '' : 's'} due today',
            join([
              dueToday.first.title,
              if (next.isNotEmpty)
                'next patient ${_hm(next.first.scheduledStart)}',
            ]),
          );
        }
        return StandingEntry(
          t,
          next.isEmpty
              ? 'Last patient in until ${_hm(endOf((now.isNotEmpty ? now : late).last))}'
              : 'Next patient at ${_hm(next.first.scheduledStart)}',
          '${left.length} left today',
        );
    }
  }

  // Evening, night, or a day with nothing booked: look at what's coming.
  final from = t.hour < _dayStartHour ? t : _endOfDay(t);
  final upcoming = booked
      .where((v) => waiting(v) && v.scheduledStart.isAfter(from))
      .toList();
  final day = upcoming.isEmpty ? null : upcoming.first.scheduledStart;
  final ofDay = day == null
      ? const <Visit>[]
      : upcoming.where((v) => sameDay(v.scheduledStart, day)).toList();
  final whenWord = day == null ? '' : _dayWord(day, t);

  if (!night && today.isNotEmpty) {
    // The day's patients are done; tasks still open lead.
    return StandingEntry(
      t,
      dueToday.isEmpty ? 'Done for today' : '${tasks()} today',
      join([
        '${patients(today.length)} seen',
        if (day != null) '$whenWord ${ofDay.length}, first at ${_hm(day)}',
      ]),
    );
  }
  if (day != null) {
    return StandingEntry(
      t,
      '$whenWord: ${patients(ofDay.length)}',
      join(['First at ${_hm(day)}', if (!night) tasks()]),
      quiet: night,
    );
  }
  return StandingEntry(
    t,
    night ? 'Nothing booked yet' : 'No patients booked today',
    join([if (!night) tasks(), 'Tap to open CruDoc']),
    quiet: night,
  );
}

DateTime _endOfDay(DateTime t) => DateTime(t.year, t.month, t.day, 23, 59);

String _hm(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'am' : 'pm'}';
}

String _dayWord(DateTime day, DateTime from) {
  final a = DateTime(from.year, from.month, from.day);
  final b = DateTime(day.year, day.month, day.day);
  final diff = b.difference(a).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return names[day.weekday - 1];
}

/// Keeps Android's plan in step with the schedule, the tasks and who is
/// signed in. Replans at most once a minute, and again on every return to
/// the app (the plan only runs a day ahead).
class StandingNoticeWatcher extends ConsumerStatefulWidget {
  const StandingNoticeWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<StandingNoticeWatcher> createState() =>
      _StandingNoticeWatcherState();
}

class _StandingNoticeWatcherState extends ConsumerState<StandingNoticeWatcher>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('crudoc/standing_notice');
  static bool get _android => !kIsWeb && Platform.isAndroid;

  Timer? _debounce;
  String? _sent;

  @override
  void initState() {
    super.initState();
    if (!_android) return;
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(clinicAccessProvider, (a, b) => _soon());
    ref.listenManual(todaysVisitsProvider, (a, b) => _soon());
    ref.listenManual(upcomingVisitsProvider, (a, b) => _soon());
    ref.listenManual(todaysQueueProvider, (a, b) => _soon());
    ref.listenManual(myTodosProvider, (a, b) => _soon(), fireImmediately: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_android) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _soon();
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _apply);
  }

  Future<void> _apply() async {
    if (!mounted) return;
    final access = ref.read(clinicAccessProvider);
    try {
      if (!access.hasValue) return;
      final a = access.value;
      if (a == null) {
        _sent = null;
        await _channel.invokeMethod('clear');
        return;
      }
      final today = ref.read(todaysVisitsProvider).value;
      // Wait for the schedule rather than plan an empty day.
      if (today == null) return;
      final upcoming = ref.read(upcomingVisitsProvider).value ?? const [];
      final byId = {
        for (final v in [...today, ...upcoming]) v.id: v,
      };
      final plan = planStandingNotice(
        role: standingRoleOf(a),
        uid: a.uid,
        isOwner: a.isOwner,
        visits: byId.values.toList(),
        todos: ref.read(myTodosProvider).value ?? const [],
        now: DateTime.now(),
        todaysQueue: ref.read(todaysQueueProvider).value ?? const [],
      );
      final json = jsonEncode([for (final e in plan) e.toJson()]);
      if (json == _sent) return;
      _sent = json;
      await _channel.invokeMethod('setPlan', {'plan': json});
    } catch (e) {
      debugPrint('[StandingNotice] $e');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
