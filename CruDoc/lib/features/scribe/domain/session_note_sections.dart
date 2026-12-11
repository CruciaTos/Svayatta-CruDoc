/// A session note read back by its headings ("Vitals", "Symptoms",
/// "Medicines"…), the way Sarvam's reading and the Headings menu write them:
/// the heading on its own line, then "- " items. What the doctor edits or
/// types under those headings is read the same, so chips and a prescription
/// can be filled from any note, not only a scanned one.
class SessionNoteSections {
  SessionNoteSections._(this._items);

  factory SessionNoteSections.parse(String text) {
    final items = <String, List<String>>{};
    String? current;
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final bullet = line.startsWith('- ') || line.startsWith('• ');
      if (!bullet) {
        final key = _headings[_clean(line)];
        if (key != null || _isHeadingLike(line)) {
          // A heading we know starts that section; any other heading ("As
          // written") ends it, so a transcript is never read as items.
          current = key;
          continue;
        }
      }
      if (current == null) continue;
      final item = bullet ? line.substring(2).trim() : line;
      if (item.isNotEmpty) items.putIfAbsent(current, () => []).add(item);
    }
    return SessionNoteSections._(items);
  }

  final Map<String, List<String>> _items;

  static String _clean(String line) => line
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r':$'), '')
      .trim();

  /// A short line with no sentence in it, like "As written".
  static bool _isHeadingLike(String line) =>
      line.length <= 40 && !line.contains(RegExp(r'[.,;0-9]'));

  static const _headings = {
    'vitals': 'vitals',
    'symptoms': 'symptoms',
    'complaints': 'symptoms',
    'chief complaint': 'symptoms',
    'examination': 'examination',
    "doctor's impression": 'diagnosis',
    'impression': 'diagnosis',
    'diagnosis': 'diagnosis',
    'medicines': 'medicines',
    'medications': 'medicines',
    'tests advised': 'tests',
    'tests': 'tests',
    'investigations': 'tests',
    'advice': 'advice',
    'follow-up': 'followUp',
    'follow up': 'followUp',
  };

  List<String> _of(String key) => _items[key] ?? const [];

  /// "Blood pressure: 138/88" as name and reading; a line without a colon
  /// is all reading.
  List<({String name, String value})> get vitals => [
    for (final v in _of('vitals'))
      if (v.contains(':'))
        (
          name: v.substring(0, v.indexOf(':')).trim(),
          value: v.substring(v.indexOf(':') + 1).trim(),
        )
      else
        (name: '', value: v),
  ];

  List<String> get symptoms => _of('symptoms');
  List<String> get examination => _of('examination');
  List<String> get diagnosis => _of('diagnosis');
  List<String> get tests => _of('tests');
  List<String> get advice => _of('advice');
  List<String> get followUp => _of('followUp');

  /// Each medicine line split into the prescription's columns.
  List<DrugGuess> get medicines => [
    for (final m in _of('medicines')) DrugGuess.parse(m),
  ];

  bool get isEmpty => _items.isEmpty;

  /// Days from the visit for a follow-up written like "After 3 days",
  /// "in 2 weeks" or "1 month"; null when none says so.
  int? get followUpDays {
    for (final line in followUp) {
      final m = RegExp(
        r'(\d+)\s*(day|week|wk|month|mo)',
        caseSensitive: false,
      ).firstMatch(line);
      if (m == null) continue;
      final n = int.parse(m[1]!);
      final unit = m[2]!.toLowerCase();
      final days = unit.startsWith('d')
          ? n
          : unit.startsWith('w')
          ? n * 7
          : n * 30;
      if (days > 0 && days <= 366) return days;
    }
    return null;
  }

  /// The date the note's follow-up names, counted from [visit]: "After 3
  /// days" and "in 2 weeks" are counted from the visit; "21 Dec", "21st
  /// December", "Dec 21", "21/12" and "Monday" name the next such day. Null
  /// when there is none, or it falls before the visit.
  DateTime? followUpDate(DateTime visit) {
    for (final line in followUp) {
      final d = FollowUpDate.parse(line, visit);
      if (d != null) return d;
    }
    return null;
  }

  /// Short label for a vital's chip: "Blood pressure" → "BP".
  static String vitalLabel(String name) {
    final n = name.toLowerCase();
    if (n.contains('blood pressure') || n == 'bp') return 'BP';
    if (n.contains('heart') || n.contains('pulse')) return 'HR';
    if (n.contains('temp')) return 'Temp';
    if (n.contains('spo2') || n.contains('saturation')) return 'SpO₂';
    if (n.contains('respir')) return 'RR';
    if (n.contains('weight')) return 'Wt';
    if (n.contains('height')) return 'Ht';
    if (n.contains('sugar') || n.contains('glucose')) return 'Sugar';
    return name;
  }
}

/// A medicine line ("Tab PCM 650 1-0-1 x 3d after food") split as well as
/// it can be. Whatever isn't recognised stays in [name], so nothing the
/// doctor wrote is lost; the prescription rows are theirs to correct.
class DrugGuess {
  const DrugGuess({
    required this.name,
    this.dosage = '',
    this.frequency = '',
    this.duration = '',
    this.instructions = '',
  });

  final String name;
  final String dosage;
  final String frequency;
  final String duration;
  final String instructions;

  static final _frequency = RegExp(
    r'\b\d(?:\s?-\s?\d){2,3}\b|\b(?:OD|BD|BID|TDS|TID|QID|QD|HS|SOS|PRN)\b',
    caseSensitive: false,
  );
  static final _duration = RegExp(
    r'(?:\bx\s*|\bfor\s+)(\d+)\s*(d|days?|w|wks?|weeks?|m|months?)\b',
    caseSensitive: false,
  );
  static final _dose = RegExp(
    r'\b\d+(?:\.\d+)?\s*(?:mg|mcg|µg|g|ml|iu|units?)\b',
    caseSensitive: false,
  );
  static final _how = RegExp(
    r'\b(?:after|before|with)\s+(?:food|meals?|breakfast|lunch|dinner)\b|'
    r'\bempty stomach\b|\bat (?:night|bedtime)\b|\b(?:AC|PC)\b',
    caseSensitive: false,
  );

  factory DrugGuess.parse(String line) {
    var rest = line.trim();
    String take(RegExp re, [String Function(RegExpMatch)? as]) {
      final m = re.firstMatch(rest);
      if (m == null) return '';
      rest = rest.replaceRange(m.start, m.end, ' ');
      return as == null ? m[0]!.trim() : as(m);
    }

    final frequency = take(_frequency);
    final duration = take(_duration, (m) {
      final n = m[1]!;
      final u = m[2]!.toLowerCase();
      final word = u.startsWith('d')
          ? 'day'
          : u.startsWith('w')
          ? 'week'
          : 'month';
      return '$n $word${n == '1' ? '' : 's'}';
    });
    final how = take(_how);
    final dose = take(_dose);
    final name = rest
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s,;:-]+|[\s,;:-]+$'), '')
        .trim();
    return DrugGuess(
      name: name.isEmpty ? line.trim() : name,
      dosage: dose,
      frequency: frequency,
      duration: duration,
      instructions: how,
    );
  }
}

/// A follow-up date written the way doctors write it.
abstract final class FollowUpDate {
  static const _months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec',
  ];
  static const _weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];

  static final _monthName = _months.join('|');

  /// [text] as a date (midnight, local), counted from [from]; null when it
  /// names none or one before [from]'s day.
  static DateTime? parse(String text, DateTime from) {
    final today = DateTime(from.year, from.month, from.day);
    final t = text.toLowerCase();

    // "21 Dec", "21st of December 2026".
    var m = RegExp(
      '\\b(\\d{1,2})(?:st|nd|rd|th)?\\s*(?:of\\s+)?($_monthName)[a-z]*\\.?'
      '(?:[\\s,]+(\\d{4}))?',
    ).firstMatch(t);
    if (m != null) {
      return _make(today, int.parse(m[1]!), _months.indexOf(m[2]!) + 1, m[3]);
    }
    // "Dec 21", "December 21st, 2026".
    m = RegExp(
      '\\b($_monthName)[a-z]*\\.?\\s*(\\d{1,2})(?:st|nd|rd|th)?'
      '(?:[\\s,]+(\\d{4}))?',
    ).firstMatch(t);
    if (m != null) {
      return _make(today, int.parse(m[2]!), _months.indexOf(m[1]!) + 1, m[3]);
    }
    // "21/12", "21-12-2026": day first, as in India.
    m = RegExp(
      r'\b(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?\b',
    ).firstMatch(t);
    if (m != null) {
      var year = m[3];
      if (year != null && year.length == 2) year = '20$year';
      return _make(today, int.parse(m[1]!), int.parse(m[2]!), year);
    }
    // "after 3 days", "in 2 weeks", "1 month".
    m = RegExp(r'(\d+)\s*(day|week|wk|month|mo)').firstMatch(t);
    if (m != null) {
      final n = int.parse(m[1]!);
      final unit = m[2]!;
      final days = unit.startsWith('d')
          ? n
          : unit.startsWith('w')
          ? n * 7
          : n * 30;
      if (days > 0 && days <= 366) return today.add(Duration(days: days));
    }
    if (t.contains('tomorrow')) return today.add(const Duration(days: 1));
    // "Monday", "next Friday": the next one after the visit.
    for (var i = 0; i < _weekdays.length; i++) {
      if (t.contains(_weekdays[i]) ||
          t.contains(_weekdays[i].substring(0, 3))) {
        final ahead = (i + 1 - today.weekday + 7) % 7;
        return today.add(Duration(days: ahead == 0 ? 7 : ahead));
      }
    }
    return null;
  }

  /// A real calendar date. Without a year it is the next time that day
  /// comes round, on or after [today] (within about ten months).
  static DateTime? _make(DateTime today, int day, int month, String? year) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    DateTime? at(int y) {
      final d = DateTime(y, month, day);
      return d.month == month && d.day == day ? d : null;
    }

    if (year != null) {
      final d = at(int.parse(year));
      return d != null && !d.isBefore(today) ? d : null;
    }
    final d = at(today.year);
    if (d != null && !d.isBefore(today)) return d;
    // Next year's, unless that is so far off it was more likely a slip
    // for a day just gone.
    final next = at(today.year + 1);
    return next != null && next.difference(today).inDays <= 300 ? next : null;
  }
}
