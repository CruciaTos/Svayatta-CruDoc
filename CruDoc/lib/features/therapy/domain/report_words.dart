// Words in a written report the physio should not miss: "fracture",
// "suspicious lesion". It marks the sentence to read, never what it means,
// and "no fracture" is passed over. No AI.

/// One sentence worth reading, and what in it was found.
class ReportWord {
  const ReportWord({
    required this.word,
    required this.sentence,
    required this.start,
    required this.end,
  });

  /// As written in the report.
  final String word;
  final String sentence;

  /// Where [word] stands in the whole text.
  final int start;
  final int end;
}

final _alarm = RegExp(
  r'(?<![a-z])('
  r'fractur\w*|dislocat\w+|'
  r'(?:suspicious|aggressive|lytic|sclerotic|destructive|sinister|space.occupying) '
  r'(?:\w+ )?(?:lesions?|mass|masses|deposits?|areas?)|'
  r'metasta\w+|mets|malignan\w+|carcinoma|sarcoma|myeloma|lymphoma|'
  r'neoplas\w+|tumou?rs?|cancer\w*|'
  r'cauda equina|cord (?:compression|oedema|edema|signal)|myelopath\w+|'
  r'myelomalacia|spinal cord injury|'
  r'discitis|spondylodiscitis|osteomyelitis|septic|abscess\w*|'
  r'tubercul\w+|koch\W?s|pott\W?s|'
  r'dvt|deep vein thrombosis|(?:pulmonary )?embol\w+|thrombosis|thrombus|'
  r'avascular necrosis|osteonecrosis|avn|'
  r'aneurysms?|marrow (?:infiltrat\w+|replacement)|pathological'
  r')(?![a-z])',
  caseSensitive: false,
);

/// Said before the word: it was looked for and not seen.
final _notSeen = RegExp(
  r'\b(?:no|not|nor|without|negative for|absence of|absent|free of|'
  r'rules? out|ruled out|excludes?|excluded|denies|never|nil)\b',
  caseSensitive: false,
);

/// Said after it: "fracture is not seen", "no evidence" already caught above.
final _notSeenAfter = RegExp(
  r'^\W*(?:(?:is|are|was|were|has been|have been|line|lines|or \w+)\W+)*'
  r'(?:not (?:seen|noted|identified|visible|visuali[sz]ed|evident|'
  r'demonstrated|present|detected|found)|absent|ruled out|excluded|nil|'
  r'negative|: ?(?:no|nil|none|absent|negative))\b',
  caseSensitive: false,
);

/// Takes a "no" back: "no change in the fracture", "cannot rule out", "but".
final _takesBack = RegExp(
  r'\b(?:but|however|although|except|apart from|other than|with|showing|'
  r'shows?|suggests?|suggesting|suspicious|due to|because of|secondary to)\b',
  caseSensitive: false,
);

/// A "no" that is not about the finding being there.
final _aboutElse = RegExp(
  r'\b(?:cannot|can ?not|can\Wt|could not|not) (?:be )?(?:entirely |completely |'
  r'fully )?(?:rule[sd]?|excluded?|exclude|ruled) ?(?:out)?|'
  r'\bto (?:rule out|exclude)\b|'
  r'\bno (?:significant |interval |obvious |major )*'
  r'(?:change|healing|union|callus|improvement|displacement|progression|'
  r'increase|decrease)\b|'
  r'\bnot (?:yet )?(?:healed|united|fused|displaced)\b',
  caseSensitive: false,
);

/// The findings in [report] to read, in the order they stand. Empty says
/// nothing about the report: it still has to be read.
List<ReportWord> reportWords(String report) {
  final out = <ReportWord>[];
  // A sentence, a line, or a "; " part. "L4.5" and "e.g." are not ends.
  final sentences = RegExp(r'[^.;\n]+(?:\.(?=\S)[^.;\n]*)*[.;\n]?');
  for (final m in sentences.allMatches(report)) {
    final s = m[0]!;
    for (final a in _alarm.allMatches(s)) {
      if (_isDenied(s, a)) continue;
      out.add(
        ReportWord(
          word: a[1]!,
          sentence: s.trim(),
          start: m.start + a.start,
          end: m.start + a.end,
        ),
      );
    }
  }
  return out;
}

bool _isDenied(String sentence, RegExpMatch a) {
  final before = sentence.substring(0, a.start);
  final after = sentence.substring(a.end);
  if (_aboutElse.hasMatch(before)) return false;
  if (_notSeenAfter.hasMatch(after)) return true;
  final no = _notSeen.allMatches(before).lastOrNull;
  if (no == null) return false;
  final between = before.substring(no.end);
  if (_takesBack.hasMatch(between)) return false;
  final comma = between.lastIndexOf(',');
  if (comma < 0) return true;
  // "No fracture, dislocation or lytic lesion" is one list. "No fracture,
  // lytic lesion in L3" is not, and nor is a list with no "or": read it.
  return _or.hasMatch(between.substring(comma)) ||
      RegExp(r'^\s*(?:,|or\b|nor\b)').hasMatch(after) && _or.hasMatch(after);
}

final _or = RegExp(r'\b(?:or|nor)\b', caseSensitive: false);
