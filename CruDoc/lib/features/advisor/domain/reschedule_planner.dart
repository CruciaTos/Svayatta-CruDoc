/// Predicts how long patients will wait and finds the fewest, gentlest moves
/// that fix it. Pure.
library;

import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

/// A wait longer than this is worth acting on.
const int kWaitLimitMinutes = 20;

/// Never move more than this many appointments at once.
const int kMaxMoves = 3;

/// Today, nobody is asked to change a time that is closer than this.
const Duration kMoveNotice = Duration(minutes: 60);

/// How far ahead a moved appointment may land.
const int kMoveSearchDays = 7;

const int _stepMinutes = 15;

/// One appointment on a doctor's day (a group seen together is one block).
class Block {
  const Block({
    required this.visitIds,
    required this.booked,
    required this.minutes,
    required this.createdAt,
    this.movable = true,
    this.startedAt,
    this.priority = false,
    this.tag,
  });

  final List<String> visitIds;
  final DateTime booked;

  /// Expected length, learned from history where possible.
  final int minutes;
  final DateTime createdAt;

  /// False once arrived, in consultation or a home visit.
  final bool movable;

  /// Set while the consultation is running.
  final DateTime? startedAt;

  /// An urgent patient: next, whatever the booked times.
  final bool priority;

  /// The queue entry behind an urgent block.
  final String? tag;

  Block at(DateTime time) => Block(
    visitIds: visitIds,
    booked: time,
    minutes: minutes,
    createdAt: createdAt,
    movable: false,
  );
}

class DayForecast {
  const DayForecast(this.waits, this.starts);

  /// Minutes of waiting per block, in the order of [starts].
  final Map<Block, int> waits;
  final Map<Block, DateTime> starts;

  int get worst => waits.values.fold(0, (m, w) => w > m ? w : m);
  int get total => waits.values.fold(0, (s, w) => s + w);
}

class Move {
  const Move(this.block, this.to);
  final Block block;
  final DateTime to;
}

class ReschedulePlan {
  const ReschedulePlan({
    required this.moves,
    required this.worstBefore,
    required this.worstAfter,
  });
  final List<Move> moves;
  final int worstBefore;
  final int worstAfter;
}

/// Walks the day in booking order with [chairs] patients at a time.
/// [now] is given only for today: nothing unstarted can begin in the past.
DayForecast forecast(List<Block> blocks, {int chairs = 1, DateTime? now}) {
  final ordered = [...blocks]
    ..sort((a, b) {
      // Whoever is inside already holds a chair.
      final running = (a.startedAt == null ? 1 : 0).compareTo(
        b.startedAt == null ? 1 : 0,
      );
      if (running != 0) return running;
      final urgent = (a.priority ? 0 : 1).compareTo(b.priority ? 0 : 1);
      if (urgent != 0) return urgent;
      final c = a.booked.compareTo(b.booked);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
  final free = List<DateTime?>.filled(chairs < 1 ? 1 : chairs, null);
  final waits = <Block, int>{};
  final starts = <Block, DateTime>{};
  for (final b in ordered) {
    var chair = 0;
    for (var i = 1; i < free.length; i++) {
      final f = free[i], best = free[chair];
      if (f == null || (best != null && f.isBefore(best))) chair = i;
    }
    var start = b.startedAt ?? b.booked;
    if (b.startedAt == null) {
      final f = free[chair];
      if (f != null && f.isAfter(start)) start = f;
      if (now != null && now.isAfter(start)) start = now;
    }
    // Someone admitted on top of a running consultation (an emergency) keeps
    // the chair for both lengths.
    final busy = free[chair];
    var end = (busy != null && busy.isAfter(start) ? busy : start).add(
      Duration(minutes: b.minutes),
    );
    // Still inside past the expected time: assume a few minutes more.
    if (b.startedAt != null && now != null && now.isAfter(end)) {
      end = now.add(const Duration(minutes: 5));
    }
    free[chair] = end;
    final wait = start.difference(b.booked).inMinutes;
    waits[b] = b.startedAt != null || wait < 0 ? 0 : wait;
    starts[b] = start;
  }
  return DayForecast(waits, starts);
}

/// Null when the day is fine or nothing can be moved to improve it.
///
/// [dayBlocks] returns the doctor's appointments on any date near [day].
ReschedulePlan? planReschedule({
  required DateTime day,
  required DateTime now,
  required String doctorUid,
  required WorkingHours hours,
  required List<Block> Function(DateTime day) dayBlocks,
}) {
  final chairs = hours.parallel;
  final today = DateTime(now.year, now.month, now.day);
  DateTime? nowFor(DateTime d) => d == today ? now : null;

  final days = <DateTime, List<Block>>{};
  List<Block> blocksOf(DateTime d) => days[d] ??= [...dayBlocks(d)];
  DayForecast forecastOf(DateTime d) =>
      forecast(blocksOf(d), chairs: chairs, now: nowFor(d));

  final before = forecastOf(day);
  if (before.worst <= kWaitLimitMinutes) return null;

  final moves = <Move>[];
  while (moves.length < kMaxMoves) {
    final current = forecastOf(day);
    if (current.worst <= kWaitLimitMinutes) break;

    Move? best;
    var bestScore = 0.0;
    for (final block in blocksOf(day)) {
      if (!block.movable) continue;
      if (block.booked.isBefore(now.add(kMoveNotice))) continue;
      final without = [...blocksOf(day)]..remove(block);
      final gain =
          current.total -
          forecast(without, chairs: chairs, now: nowFor(day)).total;
      if (gain <= 0) continue;
      final target = findSlot(
        block: block,
        from: day,
        now: now,
        doctorUid: doctorUid,
        hours: hours,
        blocksOf: (d) => d == day ? without : blocksOf(d),
        nowFor: nowFor,
      );
      if (target == null) continue;
      final score = gain / (60 + target.cost);
      // On a tie, whoever booked last moves first.
      if (score > bestScore ||
          (score == bestScore &&
              best != null &&
              block.createdAt.isAfter(best.block.createdAt))) {
        best = Move(block, target.time);
        bestScore = score;
      }
    }
    if (best == null) break;

    blocksOf(day).remove(best.block);
    final to = best.to;
    blocksOf(DateTime(to.year, to.month, to.day)).add(best.block.at(to));
    moves.add(best);
  }

  if (moves.isEmpty) return null;
  return ReschedulePlan(
    moves: moves,
    worstBefore: before.worst,
    worstAfter: forecastOf(day).worst,
  );
}

/// The gentlest free start for [block] from [from] onwards, or null.
/// [closed] rules out times the doctor won't be there.
({DateTime time, int cost})? findSlot({
  required Block block,
  required DateTime from,
  required DateTime now,
  required String doctorUid,
  required WorkingHours hours,
  required List<Block> Function(DateTime) blocksOf,
  required DateTime? Function(DateTime) nowFor,
  bool Function(DateTime start, int minutes)? closed,
  int searchDays = kMoveSearchDays,
}) {
  final candidates = <({DateTime time, int cost})>[];
  final bookedMinute = block.booked.hour * 60 + block.booked.minute;
  for (var offset = 0; offset <= searchDays; offset++) {
    final d = DateTime(from.year, from.month, from.day + offset);
    for (final s in hours.sessions(doctorUid, d)) {
      for (
        var t = s.start;
        !t.add(Duration(minutes: block.minutes)).isAfter(s.end);
        t = t.add(const Duration(minutes: _stepMinutes))
      ) {
        if (t.isBefore(now.add(kMoveNotice)) || t == block.booked) continue;
        if (closed != null && closed(t, block.minutes)) continue;
        final shift = (t.hour * 60 + t.minute - bookedMinute).abs();
        // Coming earlier is harder on a patient than coming later.
        final earlier = offset == 0 && t.isBefore(block.booked);
        candidates.add((
          time: t,
          cost: offset * 360 + (earlier ? shift * 3 ~/ 2 : shift),
        ));
      }
    }
  }
  candidates.sort((a, b) {
    final c = a.cost.compareTo(b.cost);
    return c != 0 ? c : a.time.compareTo(b.time);
  });

  final baseline = <DateTime, int>{};
  for (final c in candidates) {
    final d = DateTime(c.time.year, c.time.month, c.time.day);
    final blocks = blocksOf(d);
    final was = baseline[d] ??= forecast(
      blocks,
      chairs: hours.parallel,
      now: nowFor(d),
    ).total;
    final moved = block.at(c.time);
    final after = forecast(
      [...blocks, moved],
      chairs: hours.parallel,
      now: nowFor(d),
    );
    // A free slot: the moved patient waits little and nobody else waits more.
    if (after.total - (after.waits[moved] ?? 0) <= was &&
        (after.waits[moved] ?? 0) <= 5) {
      return c;
    }
  }
  return null;
}
