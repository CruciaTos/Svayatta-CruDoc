/// Clinic hours typed into a notification ("7am to 8pm for week days"), and
/// hours written back as text. Pure, works offline.
library;

import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _day =
    r'(?:mon|tue|tues|wed|weds|thu|thur|thurs|fri|sat|sun)(?:day|sday|nesday|rsday|urday)?s?\b';
final _dayGroup = RegExp(
  r'\b(?:week ?days?|week ?ends?|every ?day|all days|daily|' +
      _day +
      r'(?:\s*(?:to|-|–|till)\s*' +
      _day +
      r')?)',
);
final _span = RegExp(
  r'(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?\s*(?:to|-|–|till|until)\s*'
  r'(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?',
);
final _closed = RegExp(r'\b(?:closed|off|holiday)\b');

List<int> _daysOf(String group) {
  if (group.startsWith(RegExp('week ?day'))) return [1, 2, 3, 4, 5];
  if (group.startsWith(RegExp('week ?end'))) return [6, 7];
  if (group.startsWith('every') || group == 'all days' || group == 'daily') {
    return [1, 2, 3, 4, 5, 6, 7];
  }
  final found = [
    for (final m in RegExp(
      r'\b(mon|tue|wed|thu|fri|sat|sun)',
    ).allMatches(group))
      _names.indexWhere((n) => n.toLowerCase() == m[1]) + 1,
  ];
  if (found.length < 2) return found;
  // "mon to sat" is every day between the two, going round the week.
  return [
    for (var i = 0; i <= (found.last - found.first) % 7; i++)
      (found.first - 1 + i) % 7 + 1,
  ];
}

HoursSpan? _spanOf(RegExpMatch m) {
  final h1 = int.parse(m[1]!), h2 = int.parse(m[4]!);
  final m1 = int.parse(m[2] ?? '0'), m2 = int.parse(m[5] ?? '0');
  if (h1 > 23 || h2 > 23 || m1 > 59 || m2 > 59) return null;
  int at(int h, String suffix) =>
      h > 12 ? h : h % 12 + (suffix == 'pm' ? 12 : 0);
  final s1 = m[3], s2 = m[6];
  final int start;
  if (s1 != null) {
    start = at(h1, s1);
  } else if (s2 == 'pm') {
    // "5 to 9pm" is evening, "9 to 5pm" starts in the morning.
    start = at(h1, h1 % 12 < h2 % 12 && h1 <= 6 ? 'pm' : 'am');
  } else {
    start = h1 > 12 || h1 >= 7 ? h1 : h1 + 12;
  }
  var end = s2 != null ? at(h2, s2) : h2;
  if (s2 == null && end * 60 + m2 <= start * 60 + m1 && end <= 12) end += 12;
  final from = start * 60 + m1, to = end * 60 + m2;
  return to > from && to <= 1440 ? HoursSpan(from, to) : null;
}

/// [current] with what [text] says applied, or null when it says nothing that
/// can be read. Days not mentioned keep their hours; hours without days apply
/// to the days the clinic is open now.
WeekHours? parseHoursReply(String text, WeekHours current) {
  var rest = text.toLowerCase().replaceAll(RegExp(r'\b([ap])\.m\.?'), r'$1m');
  final closed = <int>{};
  final clauses = <String>[];
  for (var clause in rest.split(
    RegExp(r'[,;\n]|\band\b(?=[^,;]*(?:closed|off|holiday))'),
  )) {
    if (_closed.hasMatch(clause) && !_span.hasMatch(clause)) {
      for (final m in _dayGroup.allMatches(clause)) {
        closed.addAll(_daysOf(m[0]!));
      }
    } else {
      clauses.add(clause);
    }
  }

  final open = [
    for (var d = 1; d <= 7; d++)
      if (current[d]?.isNotEmpty ?? false) d,
  ];
  final spans = <int, List<HoursSpan>>{};
  var days = <int>[];
  var fresh = false;
  for (final clause in clauses) {
    final named = [
      for (final m in _dayGroup.allMatches(clause)) ..._daysOf(m[0]!),
    ];
    final excluded = <int>{
      for (final m in RegExp(r'\b(?:except|but not)\s+(.*)').allMatches(clause))
        for (final d in _dayGroup.allMatches(m[1]!)) ..._daysOf(d[0]!),
    };
    if (named.isNotEmpty) {
      // "Mon, Tue 9 to 5": days still waiting for their hours add up.
      days = [if (fresh) ...days, ...named];
      fresh = true;
    }
    final here = <HoursSpan>[];
    for (final m in _span.allMatches(clause)) {
      final span = _spanOf(m);
      if (span == null) return null;
      here.add(span);
    }
    if (here.isEmpty) continue;
    fresh = false;
    var target = days.isNotEmpty
        ? days
        : open.isNotEmpty
        ? open
        : [1, 2, 3, 4, 5, 6];
    target = [
      for (final d in target)
        if (!excluded.contains(d)) d,
    ];
    for (final d in target) {
      (spans[d] ??= []).addAll(here);
    }
  }
  if (spans.isEmpty && closed.isEmpty) return null;
  return {
    ...current,
    for (final e in spans.entries)
      e.key: e.value..sort((a, b) => a.start.compareTo(b.start)),
    for (final d in closed) d: const <HoursSpan>[],
  };
}

String _clock(int minute) {
  final h = minute ~/ 60 % 24, m = minute % 60;
  final suffix = h < 12 ? 'am' : 'pm';
  final twelve = h % 12 == 0 ? 12 : h % 12;
  return m == 0 ? '$twelve$suffix' : '$twelve:${'$m'.padLeft(2, '0')}$suffix';
}

/// "Mon–Fri 9am–1pm, 5pm–9pm; Sat 9am–1pm; Sun closed".
String describeHours(WeekHours week) {
  String of(int d) {
    final spans = week[d] ?? const <HoursSpan>[];
    if (spans.isEmpty) return 'closed';
    return spans.map((s) => '${_clock(s.start)}–${_clock(s.end)}').join(', ');
  }

  final out = <String>[];
  var from = 1;
  for (var d = 2; d <= 8; d++) {
    if (d <= 7 && of(d) == of(from)) continue;
    final days = from == d - 1
        ? _names[from - 1]
        : '${_names[from - 1]}–${_names[d - 2]}';
    out.add('$days ${of(from)}');
    from = d;
  }
  return out.join('; ');
}
