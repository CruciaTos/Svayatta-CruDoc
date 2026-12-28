import 'package:doctor_management_app/features/therapy/domain/home_report.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 26, 9);

  /// Days ago to what was reported.
  HomeReport of(Map<int, HomeDay> days, {int stopAt = 7}) => HomeReport(
    stopAt: stopAt,
    days: {
      for (final e in days.entries) DateTime.utc(2026, 12, 26 - e.key): e.value,
    },
  );
  HomeDay did({int? pain, Map<String, String> feel = const {}}) =>
      HomeDay(done: const {'raise'}, pain: pain, feel: feel);
  HomeProgress? at(HomeReport r) =>
      homeProgress(r, now: now, names: const {'raise': 'Shoulder raise'});

  test('one line for the physio', () {
    final r = of({
      6: did(pain: 6),
      5: did(pain: 5),
      4: did(),
      2: did(pain: 4),
      0: did(pain: 3, feel: const {'raise': 'hard'}),
    });
    expect(
      at(r)!.line,
      'Did 5 of 7 days. Pain 6 → 3. Shoulder raise marked too hard.',
    );
    expect(at(r)!.painUp, isFalse);
    expect(at(r)!.stoppedDays, isNull);
  });

  test('the days count from when they began, at most a week', () {
    expect(at(of({0: did()}))!.line, 'Did them today.');
    expect(at(of({2: did(), 0: did()}))!.line, 'Did 2 of 3 days.');
    expect(at(of({20: did(), 1: did()}))!.line, 'Did 1 of 7 days.');
  });

  test('nothing reported, or nothing for a month, says nothing', () {
    expect(at(of(const {})), isNull);
    expect(at(of({40: did()})), isNull);
    expect(at(of({0: const HomeDay()})), isNull);
  });

  test('stopped means they were doing them and went quiet', () {
    expect(at(of({3: did()}))!.stoppedDays, isNull);
    expect(at(of({9: did(), 4: did()}))!.stoppedDays, 4);
    // Opening the page and marking pain only is not doing them.
    expect(at(of({6: did(), 0: const HomeDay(pain: 2)}))!.stoppedDays, 6);
  });

  test('pain that climbs or reaches the level is said', () {
    expect(
      at(of({2: did(pain: 3), 1: did(pain: 4), 0: did(pain: 5)}))!.painUp,
      isTrue,
    );
    expect(
      at(of({2: did(pain: 3), 1: did(pain: 3), 0: did(pain: 5)}))!.painUp,
      isFalse,
    );
    expect(at(of({1: did(pain: 3), 0: did(pain: 5)}))!.painUp, isFalse);
    expect(at(of({0: did(pain: 7)}))!.painUp, isTrue);
    expect(at(of({0: did(pain: 5)}, stopAt: 5))!.painUp, isTrue);
    expect(at(of({10: did(pain: 8)}))!.painUp, isFalse);
  });

  test('a phone a day ahead counts as today', () {
    final r = HomeReport(days: {DateTime.utc(2026, 12, 27): did(pain: 2)});
    expect(at(r)!.line, 'Did them today. Pain 2.');
  });

  test('it reads back what it saves, and drops what makes no sense', () {
    final r = of({
      0: did(pain: 3, feel: const {'raise': 'easy'}),
    }, stopAt: 6);
    expect(HomeReport.fromData(r.toData()).toData(), r.toData());
    final odd = HomeReport.fromData(const {
      'days': {
        'x': {
          'done': ['raise'],
        },
        '2026-12-26': {
          'done': ['raise'],
          'pain': 40,
          'feel': {'raise': 'awful'},
        },
      },
    });
    expect(odd.stopAt, 7);
    expect(odd.days.length, 1);
    expect(odd.days.values.single.pain, isNull);
    expect(odd.days.values.single.feel, isEmpty);
  });

  test('the newer answer for a day wins; the others stay', () {
    final old = of({1: did(pain: 5), 0: did(pain: 5)});
    final m = old.mergedWith(of({0: did(pain: 2)}, stopAt: 8));
    expect(m.days.length, 2);
    expect(m.stopAt, 8);
    expect(at(m)!.line, contains('Pain 5 → 2.'));
  });
}
