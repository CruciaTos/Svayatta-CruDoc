/// Removes identifiers from text before it goes to an AI model: phone
/// numbers, e-mail addresses, Aadhaar (12 digits), ABHA (14 digits), PAN and
/// every word of [names] (the full name, and each name part of 3 or more
/// letters; case-insensitive, whole words only, so "Rahul" does not hit
/// "Rahulpur").
///
/// Placeholders are "[phone]", "[email]", "[id]" and "the patient".
String scrubPii(String text, {Iterable<String> names = const []}) {
  // E-mails first: a name inside an address must not leave half of it.
  var out = text.replaceAll(_email, '[email]');
  for (final re in _nameRegexes(names)) {
    out = out.replaceAll(re, 'the patient');
  }
  return out
      .replaceAll(_abha, '[id]')
      .replaceAll(_aadhaar, '[id]')
      .replaceAll(_phone, '[phone]')
      .replaceAll(_pan, '[id]');
}

const _edge = r'(?<![\p{L}\p{N}_-])';
const _edgeEnd = r'(?![\p{L}\p{N}_-])';

final _email = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+');

/// 14 digits, as 14 in a row or 2-4-4-4 with hyphens.
final _abha = RegExp(
  '$_edge(?:\\d{2}-\\d{4}-\\d{4}-\\d{4}|\\d{14})$_edgeEnd',
  unicode: true,
);

/// 12 digits, in a row or in three groups of 4.
final _aadhaar = RegExp(
  '$_edge(?:\\d{4}[\\s-]\\d{4}[\\s-]\\d{4}|\\d{12})$_edgeEnd',
  unicode: true,
);

/// Indian mobile: 10 digits starting 6-9, optional +91 / 91 / 0 prefix,
/// grouped 5-5, 4-3-3 or 3-3-4 with a space or hyphen.
final _phone = RegExp(
  '$_edge(?:(?:\\+|00)?91[\\s-]?|0)?[6-9]'
  '(?:\\d{4}[\\s-]?\\d{5}|\\d{2}[\\s-]?\\d{3}[\\s-]?\\d{4}|'
  '\\d{3}[\\s-]?\\d{3}[\\s-]?\\d{3})$_edgeEnd',
  unicode: true,
);

final _pan = RegExp(
  '$_edge[A-Z]{5}\\d{4}[A-Z]$_edgeEnd',
  caseSensitive: false,
  unicode: true,
);

final _letters = RegExp(r'[\p{L}\p{M}]+', unicode: true);

/// One pattern per full name (longest first), then one per name part.
/// [strict] also takes 2-letter parts, and lets a name in an Indian script
/// carry a suffix (Marathi writes "to Om" as one word).
List<RegExp> _nameRegexes(Iterable<String> names, {bool strict = false}) {
  final phrases = <String>{};
  final parts = <String>{};
  for (final n in names) {
    final words = [for (final m in _letters.allMatches(n)) m[0]!];
    if (words.isEmpty) continue;
    if (words.length > 1) phrases.add(words.join(r'[^\p{L}\p{N}]+'));
    for (final w in words) {
      if (w.length >= (strict ? 2 : 3)) parts.add(w);
    }
  }
  final longestFirst = phrases.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return [
    for (final p in [...longestFirst, ...parts])
      RegExp(
        !strict
            ? r'(?<![\p{L}\p{N}])' + p + r'(?![\p{L}\p{N}])'
            : r'(?<![\p{L}\p{M}\p{N}])' +
                  p +
                  (_latinEnd.hasMatch(p) ? r'(?![\p{L}\p{M}\p{N}])' : ''),
        caseSensitive: false,
        unicode: true,
      ),
  ];
}

final _latinEnd = RegExp(r'\p{Script=Latin}\p{M}*$', unicode: true);

/// [scrubPii] that can be undone on the device. Every removed thing gets its
/// own numbered placeholder ("[name1]", "[phone2]") which [restore] puts back
/// exactly, so a medical word that is also a name, or the clinic's own phone
/// number, is not lost from the reply.
///
/// Stricter than [scrubPii]: name words of 2 letters are removed too, and so
/// are the phone, e-mail and address on the patient record ([contacts]).
class PiiMask {
  PiiMask({
    Iterable<String> names = const [],
    Iterable<String> contacts = const [],
  }) : _patterns = [
         ('email', _email),
         ..._contactRegexes(contacts),
         for (final re in _nameRegexes(names, strict: true)) ('name', re),
         ('id', _abha),
         ('id', _aadhaar),
         ('phone', _phone),
         ('id', _pan),
       ];

  final List<(String, RegExp)> _patterns;
  final _removed = <String, String>{};
  var _last = 0;

  /// A placeholder, as [mask] writes them.
  static final token = RegExp(r'\[(?:name|phone|email|id|address)\d*\]');

  /// What the model is told when anything was removed.
  static const rule =
      'Words in square brackets such as [name1] or [phone2] stand for private '
      'details. Copy them exactly as they are, never explain them or guess '
      'what they hide.';

  bool get removedAny => _removed.isNotEmpty;

  String mask(String text) {
    var out = text;
    for (final (kind, re) in _patterns) {
      out = out.replaceAllMapped(re, (m) {
        // Past any number a caller that masked first has already used.
        while (text.contains(RegExp('\\[[a-z]+${_last + 1}\\]'))) {
          _last++;
        }
        final tag = '[$kind${++_last}]';
        _removed[tag] = m[0]!;
        return tag;
      });
    }
    return out;
  }

  String restore(String text) {
    var out = text;
    // Newest first: a later placeholder may hold an earlier one.
    for (final e in _removed.entries.toList().reversed) {
      out = out.replaceAll(e.key, e.value);
    }
    return out;
  }

  /// [restore] in every text inside a decoded JSON value.
  Object? restoreJson(Object? v) => switch (v) {
    final String s => restore(s),
    final List<Object?> l => [for (final e in l) restoreJson(e)],
    final Map<String, dynamic> m => <String, dynamic>{
      for (final e in m.entries) e.key: restoreJson(e.value),
    },
    _ => v,
  };
}

/// What a patient record holds about reaching them: e-mails, phone numbers
/// (6 digits or more, however they are spaced) and the lines of an address.
List<(String, RegExp)> _contactRegexes(Iterable<String> contacts) {
  final out = <(String, RegExp)>[];
  final pieces = <String>{};
  RegExp words(String s) => RegExp(
    '(?<![\\p{L}\\p{M}\\p{N}])'
    '${[for (final m in _word.allMatches(s)) m[0]!].join(r'[^\p{L}\p{M}\p{N}]+')}'
    '(?![\\p{L}\\p{M}\\p{N}])',
    caseSensitive: false,
    unicode: true,
  );
  for (final raw in contacts) {
    final c = raw.trim();
    if (c.isEmpty) continue;
    final digits = c.replaceAll(RegExp(r'\D'), '');
    final letters = _letters.allMatches(c).fold(0, (n, m) => n + m[0]!.length);
    if (c.contains('@')) {
      out.add((
        'email',
        RegExp(RegExp.escape(c), caseSensitive: false, unicode: false),
      ));
    } else if (letters == 0 || (digits.length >= 6 && letters < 5)) {
      for (final one in c.split(RegExp(r'[/,;]'))) {
        final d = one.replaceAll(RegExp(r'\D'), '');
        if (d.length < 6) continue;
        // With and without the country code.
        for (final v in {d, if (d.length > 10) d.substring(d.length - 10)}) {
          out.add((
            'phone',
            RegExp('(?<!\\d)\\+?${v.split('').join(r'[\s().-]*')}(?!\\d)'),
          ));
        }
      }
    } else if (!RegExp(r'https?:|www\.|goo\.gl').hasMatch(c)) {
      for (final part in [c, ...c.split(RegExp(r'[,\n;]'))]) {
        // And without a house number in front, and the PIN code alone.
        for (final v in [
          part,
          part.replaceFirst(RegExp(r'^[\s\d/#.-]+'), ''),
          ?RegExp(r'\d{6}').firstMatch(part)?[0],
        ]) {
          if (v.replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true), '')
                  .length >=
              4) {
            pieces.add(v.trim());
          }
        }
      }
    }
  }
  return [
    ...out,
    for (final p in pieces.toList()..sort((a, b) => b.length - a.length))
      ('address', words(p)),
  ];
}

final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);

const _scripts = [
  'Latin',
  'Devanagari',
  'Bengali',
  'Gurmukhi',
  'Gujarati',
  'Oriya',
  'Tamil',
  'Telugu',
  'Kannada',
  'Malayalam',
  'Arabic',
];

Set<String> _scriptsIn(String text) {
  final letters = _letters
      .allMatches(text)
      .map((m) => m[0]!)
      .join();
  return {
    for (final s in _scripts)
      if (RegExp('\\p{Script=$s}', unicode: true).hasMatch(letters)) s,
  };
}

/// False when [text] has writing in a script none of [names] is written in:
/// the name could be in it, spelt a way that can't be matched.
bool canMaskNames(String text, Iterable<String> names) =>
    _scriptsIn(names.join(' ')).containsAll(_scriptsIn(text));
