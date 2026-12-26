import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/domain/heard_flags.dart';

const _transcript = '''
Doctor: Any trouble passing urine?
Patient: Haan, I can't feel when I need to pass urine, two days se.
Patient: रात को दर्द से नींद खुल जाती है, लेटने पर भी।
Patient: My mother had cancer.
''';

List<HeardFlag> _heard(List<Object?> raw) => heardFlagsFrom(raw, _transcript);

void main() {
  test('the words shown are the ones in the transcript', () {
    final heard = _heard([
      {
        'flag': 'bladder-bowel',
        'words': 'I can’t feel when I need to pass urine',
      },
    ]);
    expect(heard.single.words, "I can't feel when I need to pass urine");
    expect(heard.single.flag!.label, 'Bladder or bowel changes');
    expect(heard.single.answer, isNull);
  });

  test('Hindi stays Hindi', () {
    final heard = _heard([
      {'flag': 'night-pain', 'words': 'रात को दर्द से नींद खुल जाती है'},
    ]);
    expect(heard.single.words, 'रात को दर्द से नींद खुल जाती है');
  });

  test('a small slip still finds the words, an invention shows none', () {
    final heard = _heard([
      {
        'flag': 'bladder-bowel',
        'words': 'I cannot feel when I need to pass urine',
      },
      {'flag': 'cancer-history', 'words': 'They removed a lump last year'},
      {'flag': 'weight-loss'},
    ]);
    expect(
      {for (final h in heard) h.id: h.words.isEmpty},
      {'bladder-bowel': false, 'cancer-history': true, 'weight-loss': true},
    );
    expect(heard.first.words, contains('feel when I need to pass urine'));
  });

  test('unknown and yellow flags, repeats and nonsense are dropped', () {
    expect(
      _heard([
        {'flag': 'broken-heart', 'words': 'x'},
        {'flag': 'low-mood', 'words': 'x'},
        'text',
        null,
      ]),
      isEmpty,
    );
    expect(heardFlagsFrom(null, _transcript), isEmpty);
    expect(heardFlagsFrom('none', _transcript), isEmpty);
    final twice = _heard([
      {'flag': 'bladder-bowel', 'words': 'made up sentence entirely'},
      {'flag': 'bladder-bowel', 'words': 'need to pass urine'},
    ]);
    expect(twice.single.words, 'need to pass urine');
  });

  test('they come in the order the physio screens them', () {
    final heard = _heard([
      {'flag': 'night-pain'},
      {'flag': 'bladder-bowel'},
    ]);
    expect([for (final h in heard) h.id], ['bladder-bowel', 'night-pain']);
  });

  test('an answer is kept', () {
    const h = HeardFlag(id: 'cancer-history', words: 'I had cancer');
    final back = HeardFlag.listFrom([h.answered(false).toJson(), h.toJson()]);
    expect([for (final b in back) b.answer], [false, null]);
    expect(back.first.words, 'I had cancer');
  });

  test('the instructions name every red flag and no yellow one', () {
    for (final f in kPhysioFlags) {
      expect(
        heardFlagsPrompt.contains('- ${f.id}: ${f.label}'),
        f.kind == FlagKind.red,
        reason: f.id,
      );
    }
  });
}
