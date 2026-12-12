import 'package:doctor_management_app/features/advisor/domain/reschedule_planner.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:flutter_test/flutter_test.dart';

/// Monday.
final day = DateTime(2026, 12, 14);
DateTime at(int h, [int m = 0, int plus = 0]) =>
    DateTime(day.year, day.month, day.day + plus, h, m);

WorkingHours hoursUntil(int closing) => WorkingHours(
  clinic: {
    for (var d = DateTime.monday; d <= DateTime.saturday; d++)
      d: [HoursSpan(10 * 60, closing * 60)],
  },
  confirmed: true,
);

var _made = 0;
Block block(String id, DateTime time, int minutes, {bool movable = true}) =>
    Block(
      visitIds: [id],
      booked: time,
      minutes: minutes,
      createdAt: DateTime(2026, 12, 1).add(Duration(minutes: _made++)),
      movable: movable,
    );

ReschedulePlan? plan(List<Block> blocks, WorkingHours hours) => planReschedule(
  day: day,
  now: at(8),
  doctorUid: '',
  hours: hours,
  dayBlocks: (d) => d == day ? blocks : const [],
);

void expectWithinHours(ReschedulePlan result, WorkingHours hours) {
  for (final move in result.moves) {
    final end = move.to.add(Duration(minutes: move.block.minutes));
    expect(
      hours
          .sessions('', move.to)
          .any((s) => !move.to.isBefore(s.start) && !end.isAfter(s.end)),
      isTrue,
      reason: '${move.to} is outside working hours',
    );
  }
}

void main() {
  test('a congested day is fixed without moving fixed appointments', () {
    final hours = hoursUntil(19);
    final result = plan([
      block('arrived', at(10), 60, movable: false),
      block('c', at(10), 30),
      block('d', at(10, 30), 30),
      block('home', at(11), 30, movable: false),
    ], hours)!;

    expect(result.worstBefore, greaterThan(kWaitLimitMinutes));
    expect(result.worstAfter, lessThanOrEqualTo(kWaitLimitMinutes));
    expect(result.moves.length, lessThanOrEqualTo(kMaxMoves));
    expect(
      {for (final m in result.moves) ...m.block.visitIds},
      everyElement(isIn(['c', 'd'])),
    );
    expectWithinHours(result, hours);
  });

  test('a fine day yields no plan', () {
    expect(
      plan([
        block('a', at(10), 30),
        block('b', at(10, 30), 30),
      ], hoursUntil(19)),
      isNull,
    );
  });

  test('a full day pushes moves to another day, inside working hours', () {
    final hours = hoursUntil(12);
    final result = plan([
      block('a', at(10), 60),
      block('b', at(10), 60),
      block('c', at(11), 60),
    ], hours)!;

    expect(result.worstAfter, lessThanOrEqualTo(kWaitLimitMinutes));
    expect(result.moves.any((m) => m.to.day != day.day), isTrue);
    expectWithinHours(result, hours);
  });
}
