import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';

/// A command about the doctor's own tasks:
/// - "add task call the lab tomorrow at 5", "remind me to order gloves";
/// - "mark the task call the lab as done".
///
/// Pure: what is on the list, and the form, are the controller's business.
sealed class SpokenTask {
  const SpokenTask();
}

/// A new task, with as much of it as was said.
class SpokenNewTask extends SpokenTask {
  const SpokenNewTask(this.details);
  final TaskDetails details;
}

/// Tick off the task called [title] ('' when no title was said).
class SpokenTaskDone extends SpokenTask {
  const SpokenTaskDone(this.title);
  final String title;
}

/// Said to be not done: nothing is ticked off.
class SpokenTaskKept extends SpokenTask {
  const SpokenTaskKept();
}

/// What was said about one task.
class TaskDetails {
  const TaskDetails({this.title = '', this.due, this.repeat});

  final String title;
  final DateTime? due;
  final TodoRepeat? repeat;
}

const _lead =
    r'^(?:(?:please|okay|ok|hey|so|now|and|can you|could you|i want to|'
    r'i need to|let us|lets|just)[\s,]+)*';
const _task = r'(?:tasks?|to[\s-]?dos?|reminders?)';
const _small = r'(?:(?:a|an|the|new|another|one|my|this)\s+)*';

final _add = RegExp(
  '$_lead(?:add|create|make|set|put|give me|write)(?:\\s+up)?\\s+$_small'
  '$_task\\b(?:\\s+(?:list|item))?',
  caseSensitive: false,
);
final _new = RegExp(
  '$_lead(?:a\\s+)?new\\s+$_task\\b(?:\\s+item)?',
  caseSensitive: false,
);
final _remindMe = RegExp('${_lead}remind\\s+me\\b', caseSensitive: false);
final _taskFirst = RegExp(
  '$_lead(?:the\\s+)?(?:task|to[\\s-]?do|reminder)\\s+(?:add|create)\\b',
  caseSensitive: false,
);
final _reminderTo = RegExp(
  '$_lead(?:a\\s+)?(?:task|reminder)\\s+(?=to\\s)',
  caseSensitive: false,
);

/// "Add call the lab to my tasks".
final _addTo = RegExp(
  '$_lead(?:add|put)\\s+(.+?)\\s+(?:to|in|on|into)\\s+(?:my\\s+|the\\s+)?'
  '(?:tasks?|to[\\s-]?dos?|reminders?)(?:\\s+list)?\\s*[.!]*\$',
  caseSensitive: false,
);

const _finished = '(?:done|complete|completed|finished|over)';
final _done = [
  RegExp(
    '$_lead(?:mark|tick|check)(?:\\s+off)?\\s+$_small'
    '(?:task|to[\\s-]?do|reminder)\\b(.*?)(?:\\s+(?:as\\s+|is\\s+)?'
    '(?:$_finished|off))?\\s*[.!]*\$',
    caseSensitive: false,
  ),
  RegExp(
    '$_lead(?:mark|tick|check)(?:\\s+off)?\\s+(.+?)\\s+task\\s+'
    '(?:as\\s+)?(?:$_finished|off)\\s*[.!]*\$',
    caseSensitive: false,
  ),
  RegExp(
    '$_lead(?:complete|finish|close)\\s+$_small'
    '(?:task|to[\\s-]?do|reminder)\\b(.*?)\\s*[.!]*\$',
    caseSensitive: false,
  ),
  RegExp(
    '$_lead(?:the\\s+|my\\s+)?task\\s+(.+?)\\s+(?:is\\s+)?'
    '$_finished\\s*[.!]*\$',
    caseSensitive: false,
  ),
];

/// "…as not done", "…still pending": the opposite of ticking off.
final _notDone = RegExp(
  '\\b(?:not\\s+(?:yet\\s+)?(?:$_finished|off)(?:\\s+yet)?|'
  '(?:as(?:\\s+still)?|still)\\s+(?:pending|open|incomplete|unfinished|undone))'
  '\\s*[.!]*\$',
  caseSensitive: false,
);

/// A sentence about a task on the list, not about adding one.
final _aboutListed = RegExp(
  '$_lead(?:(?:mark|tick|check|complete|finish|close)\\b.*\\b$_task\\b|'
  '(?:the\\s+|my\\s+)?task\\s+(?!add\\b|create\\b|to\\b))',
  caseSensitive: false,
);

/// "Don't mark the task … as done".
final _dontTick = RegExp(
  '$_lead(?:don\'?t|do not)\\s+(?:mark|tick|check|complete|finish|close)\\b'
  '.*\\b$_task\\b',
  caseSensitive: false,
);

/// "Check the task for Suresh" is looking: "check" ticks off only with "off"
/// or "done".
final _justLooking = RegExp(
  '${_lead}check\\b(?!\\s+off\\b)(?!.*\\s(?:$_finished|off)\\s*[.!]*\$)',
  caseSensitive: false,
);

/// "…as done, please".
final _thanks = RegExp(
  r'[\s,]+(?:please|now|thanks|thank you)\s*[.!]*$',
  caseSensitive: false,
);

/// The task command in [text], or null when it is about something else.
SpokenTask? readTask(String text, DateTime now) {
  final s = text.trim();
  if (s.isEmpty) return null;
  final state = s.replaceFirst(_thanks, '');
  if (_dontTick.hasMatch(state) ||
      _notDone.hasMatch(state) && _aboutListed.hasMatch(state)) {
    return const SpokenTaskKept();
  }
  if (!_justLooking.hasMatch(state)) {
    for (final p in _done) {
      final m = p.firstMatch(state);
      if (m != null) return SpokenTaskDone(_tidy(m[1] ?? ''));
    }
  }
  final to = _addTo.firstMatch(s);
  if (to != null) return SpokenNewTask(readTaskDetails(to[1]!, now));
  for (final p in [_add, _new, _remindMe, _taskFirst, _reminderTo]) {
    final m = p.firstMatch(s);
    if (m != null) {
      return SpokenNewTask(readTaskDetails(s.substring(m.end), now));
    }
  }
  return null;
}

const _weekday = '(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)';
const _month =
    '(?:january|february|march|april|may|june|july|august|september|'
    'october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|'
    'nov|dec)';

RegExp _re(String p) => RegExp(p, caseSensitive: false);

final _every = _re(
  '\\b(?:(?:on\\s+)?every\\s+(day|week|month|year|$_weekday)|'
  '(daily|weekly|monthly|yearly))\\b',
);
final _inSome = _re(
  r'\b(?:in|after)\s+(\d{1,3}|a|an|one|half an)\s+'
  r'(minutes?|mins?|hours?|days?|weeks?|months?)\b',
);
// Not "on today" ("turn it on today"), and not "tomorrow's list".
final _date = _re(
  '\\b(?:(?:on(?!\\s+(?:today|tonight|tomorrow)\\b)|by|for|before|from)'
  '\\s+)?(?:the\\s+)?(?:'
  'day after tomorrow|today|tonight|tomorrow|'
  '(?:(?:this|next|coming)\\s+)?$_weekday|next week|next month|'
  '\\d{1,2}(?:\\s?(?:st|nd|rd|th))?(?:\\s+of)?\\s+$_month|'
  '$_month\\s+\\d{1,2}(?:\\s?(?:st|nd|rd|th))?'
  ")\\b(?![:'’])",
);

/// A clock time: with am / pm / o'clock anywhere, or "at 5" with nothing
/// after it that could be counted ("at 5 star hotels").
final _clock = _re(
  r"\b(?:(?:at|by|around|before)\s+)?(\d{1,2}(?:[:.]\d{2})?\s*"
  r"(?:am\b|pm\b|a\.\s?m\.?|p\.\s?m\.?|o\s?'?\s?clock\b))"
  r'(?:\s+(?:in the\s+)?(morning|afternoon|evening|night))?|'
  r'\bat\s+(\d{1,2}(?:[:.]\d{2})?)(?:\s+(?:in the\s+)?'
  r'(morning|afternoon|evening|night)\b|(?=\s*(?:$|[,.]|to\b|and\b|that\b)))',
);
final _partOfDay = _re(
  r'\b(?:(?:in|at|by)\s+(?:the\s+)?|this\s+)?'
  r'(morning|afternoon|evening|night|noon|midday)\b',
);

/// What [text] says about a task: its due date and time, if any, taken out
/// of the title.
TaskDetails readTaskDetails(String text, DateTime now) {
  var rest = ' ${text.trim()} ';
  String? take(RegExp p, [String? Function(Match m)? read]) {
    final m = p.firstMatch(rest);
    if (m == null) return null;
    final got = read == null ? m[0] : read(m);
    if (got == null) return null;
    rest = '${rest.substring(0, m.start)} ${rest.substring(m.end)}';
    return got.trim().toLowerCase();
  }

  final today = DateTime(now.year, now.month, now.day);
  TodoRepeat? repeat;
  DateTime? day;
  DateTime? exact;

  final every = take(_every, (m) => m[1] ?? m[2]);
  if (every != null) {
    repeat = switch (every) {
      'day' || 'daily' => TodoRepeat.daily,
      'month' || 'monthly' => TodoRepeat.monthly,
      'year' || 'yearly' => TodoRepeat.yearly,
      _ => TodoRepeat.weekly,
    };
    if (every.endsWith('day') && every != 'day') {
      day = VoiceCommand.parse(every, now).date;
    }
  }

  final some = take(_inSome);
  if (some != null) {
    final m = _inSome.firstMatch(some)!;
    final n = int.tryParse(m[1]!) ?? 1;
    final unit = m[2]!;
    if (m[1] == 'half an') {
      exact = now.add(const Duration(minutes: 30));
    } else if (unit.startsWith('min')) {
      exact = now.add(Duration(minutes: n));
    } else if (unit.startsWith('hour')) {
      exact = now.add(Duration(hours: n));
    } else if (unit.startsWith('day')) {
      day = DateTime(today.year, today.month, today.day + n);
    } else if (unit.startsWith('week')) {
      day = DateTime(today.year, today.month, today.day + 7 * n);
    } else {
      day = _monthsOn(today, n);
    }
  }

  var part = '';
  final date = take(_date);
  if (date != null) {
    if (date.endsWith('tonight')) {
      day = today;
      part = 'night';
    } else if (date.endsWith('next week')) {
      day = DateTime(today.year, today.month, today.day + 7);
    } else if (date.endsWith('next month')) {
      day = _monthsOn(today, 1);
    } else {
      day = VoiceCommand.parse(
        date.replaceFirst(RegExp(r'^(on|by|for|before|from)\s+'), ''),
        now,
      ).date;
    }
  }

  (int, int)? time;
  final clock = take(_clock);
  if (clock != null) time = _timeOf(clock);
  // "Morning" is a time only with a day, or as "in the morning".
  if (time == null && exact == null) {
    final p = take(
      _partOfDay,
      (m) => day != null || m[0]!.trim().contains(' ') ? m[1] : null,
    );
    if (p != null) part = p.toLowerCase();
  }
  time ??= switch (part) {
    'morning' => (9, 0),
    'noon' || 'midday' => (12, 0),
    'afternoon' => (14, 0),
    'evening' => (18, 0),
    'night' => (20, 0),
    _ => null,
  };

  var due = exact;
  if (due == null && (day != null || time != null || repeat != null)) {
    final d = day ?? today;
    final (h, m) = time ?? (9, 0);
    due = DateTime(d.year, d.month, d.day, h, m);
    if (!due.isAfter(now)) {
      if (day == null) {
        due = DateTime(d.year, d.month, d.day + 1, h, m);
      } else if (time == null) {
        // "Today", said after nine: in an hour, not already late.
        final soon = DateTime(now.year, now.month, now.day, now.hour + 1);
        due = soon.day == now.day
            ? soon
            : DateTime(now.year, now.month, now.day, 23, 55);
      }
    }
  }
  return TaskDetails(title: _tidy(rest), due: due, repeat: repeat);
}

/// "5 pm", "at 5", "7:30 in the evening". A bare 1–7 is the afternoon, as
/// everywhere else in the clinic's day.
(int, int)? _timeOf(String s) {
  final m = RegExp(r'(\d{1,2})(?:[:.](\d{2}))?').firstMatch(s);
  if (m == null) return null;
  var h = int.parse(m[1]!);
  final min = int.parse(m[2] ?? '0');
  if (h > 23 || min > 59) return null;
  final after = s.substring(m.end);
  final am = RegExp(r'^\s*a\.?\s?m|morning').hasMatch(after);
  final pm = RegExp(r'^\s*p\.?\s?m|afternoon|evening|night').hasMatch(after);
  if (pm && h < 12) {
    h += 12;
  } else if (am && h == 12) {
    h = 0;
  } else if (!am && !pm && h >= 1 && h <= 7) {
    h += 12;
  }
  return (h, min);
}

/// [n] months after [d], or that month's last day when it is shorter.
DateTime _monthsOn(DateTime d, int n) {
  final last = DateTime(d.year, d.month + n + 1, 0).day;
  return DateTime(d.year, d.month + n, d.day < last ? d.day : last);
}

/// Verbs whose "on" belongs to them: "turn the autoclave on".
final _switching = RegExp(
  r'\b(?:turn|switch|put|keep|leave|log|sign)\b',
  caseSensitive: false,
);

/// The words left as a title: no joining word in front, no stray stops,
/// a capital first.
String _tidy(String s) {
  var t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  t = t.replaceAll(RegExp(r'\s+([,.])'), r',').trim();
  String was;
  do {
    was = t;
    t = t
        .replaceFirst(RegExp(r'^[\s,.:;!-]+'), '')
        .replaceFirst(RegExp(r'[\s,.:;!-]+$'), '')
        .replaceFirst(
          RegExp(
            r'^(?:to|that|called|named|titled|saying|about|for|of|and|'
            r'i have to|i need to)\s+',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r'^(?:to|that|called|for|about)$|\s+(?:at|by|and)$',
            caseSensitive: false,
          ),
          '',
        );
    if (t.toLowerCase().endsWith(' on') && !_switching.hasMatch(t)) {
      t = t.substring(0, t.length - 3);
    }
  } while (t != was);
  if (t.length > 200) t = t.substring(0, 200).trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

const _plain = {
  'the', 'a', 'an', 'to', 'my', 'for', 'of', 'and', 'with', 'about', //
  'called', 'as', 'is', 'on', 'at',
};

Set<String> _keys(String s) => {
  for (final m in RegExp(
    r'[\p{L}\p{N}]+',
    unicode: true,
  ).allMatches(s.toLowerCase()))
    if (!_plain.contains(m[0])) m[0]!,
};

/// Whether every word of [said] is in [task]'s title. Only then is it ticked
/// off unasked: a word that isn't may be another person's name.
bool saidInFull(String said, Todo task) {
  final want = _keys(said);
  return want.isNotEmpty && want.every(_keys(task.title).contains);
}

/// The open tasks [said] may mean, best first; all of them when nothing was
/// said. One alone is only returned when most of what was said is in it.
List<Todo> matchTasks(String said, List<Todo> open) {
  final want = _keys(said);
  if (want.isEmpty) return open;
  var best = 0.0;
  final scored = <(Todo, double)>[];
  for (final t in open) {
    final have = _keys(t.title);
    final hit = want.where(have.contains).length / want.length;
    if (hit < 0.6) continue;
    if (hit > best) best = hit;
    scored.add((t, hit));
  }
  // The same words and no more: that one, not the longer ones like it.
  final same = [
    for (final (t, _) in scored)
      if (_keys(t.title).length == want.length &&
          _keys(t.title).containsAll(want))
        t,
  ];
  if (same.length == 1) return same;
  return [
    for (final (t, hit) in scored)
      if (hit == best) t,
  ];
}
