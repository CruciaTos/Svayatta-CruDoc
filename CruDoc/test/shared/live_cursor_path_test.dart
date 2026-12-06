import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor_path.dart';

void main() {
  test('never a straight line, and lands exactly on the target', () {
    const start = Offset(40, 60);
    const end = Offset(640, 420);
    final line = end - start;
    final normal = Offset(-line.dy, line.dx) / line.distance;

    for (var seed = 0; seed < 60; seed++) {
      final path = LiveCursorPath(start, end, random: math.Random(seed));
      var widest = 0.0;
      for (var i = 0; i <= 100; i++) {
        final off = path.at(i / 100) - start;
        widest = math.max(widest, (off.dx * normal.dx + off.dy * normal.dy).abs());
      }
      expect(widest, greaterThan(8), reason: 'seed $seed was too straight');
      expect(path.at(0), start);
      expect(path.at(1), end);
      expect(path.duration.inMilliseconds, inInclusiveRange(220, 380));
    }
  });

  test('two glides over the same ground differ', () {
    const start = Offset(0, 0);
    const end = Offset(500, 0);
    final a = LiveCursorPath(start, end, random: math.Random(1)).at(0.5);
    final b = LiveCursorPath(start, end, random: math.Random(2)).at(0.5);
    expect(a, isNot(b));
  });
}
