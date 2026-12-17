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
List<RegExp> _nameRegexes(Iterable<String> names) {
  final phrases = <String>{};
  final parts = <String>{};
  for (final n in names) {
    final words = [for (final m in _letters.allMatches(n)) m[0]!];
    if (words.isEmpty) continue;
    if (words.length > 1) phrases.add(words.join(r'[^\p{L}\p{N}]+'));
    for (final w in words) {
      if (w.length >= 3) parts.add(w);
    }
  }
  final longestFirst = phrases.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return [
    for (final p in [...longestFirst, ...parts])
      RegExp(
        r'(?<![\p{L}\p{N}])' + p + r'(?![\p{L}\p{N}])',
        caseSensitive: false,
        unicode: true,
      ),
  ];
}
