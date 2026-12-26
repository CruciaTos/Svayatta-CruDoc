// Red flags the Scribe thinks the patient spoke of, each with the patient's
// own words, for the physio to answer yes or no.
//
// The AI only points at words. It never sets a flag, and never says how
// urgent one is: a yes goes into the screening, and the fixed rules
// (refer_level.dart) take it from there. If it hears nothing, nothing is
// said: a question it did not raise is still "not asked".

import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';

/// One thing the patient may have said.
class HeardFlag {
  const HeardFlag({required this.id, required this.words, this.answer});

  /// A red [PhysioFlag]'s id.
  final String id;

  /// As they stand in the transcript; empty when they were not found there.
  final String words;

  /// The physio's yes or no; null until answered.
  final bool? answer;

  PhysioFlag? get flag => physioFlagById(id);

  HeardFlag answered(bool yes) => HeardFlag(id: id, words: words, answer: yes);

  Map<String, dynamic> toJson() => {
    'flag': id,
    'words': words,
    if (answer != null) 'answer': answer,
  };

  static List<HeardFlag> listFrom(Object? raw) => [
    if (raw is List)
      for (final e in raw)
        if (e is Map && _isRed('${e['flag']}'))
          HeardFlag(
            id: '${e['flag']}',
            words: e['words'] is String ? e['words'] as String : '',
            answer: e['answer'] is bool ? e['answer'] as bool : null,
          ),
  ];
}

/// The flags the Scribe may raise.
final List<String> kHeardFlagIds = [
  for (final f in physioFlagsOf(FlagKind.red)) f.id,
];

bool _isRed(String id) => kHeardFlagIds.contains(id);

/// What the Scribe is told to look for, added to its instructions.
String get heardFlagsPrompt =>
    '''
11. possibleRedFlags: signs of a serious illness that the patient may have
    described about their own body in this conversation. For each, give the
    flag and the patient's exact words, copied letter for letter from the
    transcript in the language they were spoken in, never translated,
    corrected or shortened with dots, at most 25 words.
    Leave out: anything the patient said no to; anything about a relative or
    another person; a question the clinician asked that was not answered
    yes; an old problem that is over, except a past cancer. When you cannot
    tell, include it: the clinician decides. Never write that a sign is
    absent. Return an empty list when there is nothing.
    The flags:
${[for (final f in physioFlagsOf(FlagKind.red)) '    - ${f.id}: ${f.label}'].join('\n')}
''';

/// Reads the Scribe's reply against what was really said. The words shown to
/// the physio are always cut from [transcript], so the AI cannot put words
/// in the patient's mouth.
List<HeardFlag> heardFlagsFrom(Object? raw, String transcript) {
  final out = <String, HeardFlag>{};
  if (raw is! List) return const [];
  final said = _tokens(transcript);
  for (final e in raw) {
    if (e is! Map) continue;
    final id = '${e['flag']}';
    if (!_isRed(id) || (out[id]?.words.isNotEmpty ?? false)) continue;
    final words = _cut(
      transcript,
      said,
      e['words'] is String ? e['words'] as String : '',
    );
    out[id] = HeardFlag(id: id, words: words);
  }
  return [for (final id in kHeardFlagIds) ?out[id]];
}

typedef _Token = ({String word, int start, int end});

final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);

List<_Token> _tokens(String text) => [
  for (final m in _word.allMatches(text))
    (word: m[0]!.toLowerCase(), start: m.start, end: m.end),
];

/// The stretch of [transcript] that [quote] was taken from: word for word, or
/// at least 7 words in 10 of it. Empty when there is none.
String _cut(String transcript, List<_Token> said, String quote) {
  final wanted = [for (final t in _tokens(quote)) t.word];
  if (wanted.isEmpty || said.length < wanted.length) return '';
  final need = <String, int>{};
  for (final w in wanted) {
    need[w] = (need[w] ?? 0) + 1;
  }
  var best = 0, at = 0;
  for (var i = 0; i + wanted.length <= said.length; i++) {
    final left = {...need};
    var hits = 0;
    for (var j = 0; j < wanted.length; j++) {
      final w = said[i + j].word;
      if ((left[w] ?? 0) > 0) {
        left[w] = left[w]! - 1;
        hits += said[i + j].word == wanted[j] ? 2 : 1;
      }
    }
    if (hits > best) {
      best = hits;
      at = i;
    }
  }
  final found = [for (var j = 0; j < wanted.length; j++) said[at + j].word]
      .where(need.containsKey)
      .length;
  if (found * 10 < wanted.length * 7) return '';
  return transcript
      .substring(said[at].start, said[at + wanted.length - 1].end)
      .replaceAll(RegExp(r'\s+'), ' ');
}
