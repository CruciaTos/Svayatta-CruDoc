import 'dart:ui' show Rect;

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/suggest/note_suggester.dart';

OcrPage _page(
  List<String> lines, {
  ReadFields? fields,
  OcrSource source = OcrSource.onDevice,
}) => OcrPage(
  source: source,
  fields: fields,
  lines: [for (final l in lines) OcrLine(l)],
);

String? _note(List<String> lines) => suggestNote(_page(lines));

String _b(List<String> bullets) =>
    [for (final b in bullets) '$kNoteBullet$b'].join('\n');

const _busy = [
  'c/o fever, cough, cold, headache, bodyache since 2 days',
  'h/o hypertension, diabetes',
  'O/E throat congestion',
  'BP 150/90 mmHg',
  'Provisional diagnosis: acute pharyngitis',
  'Tab Azithromycin 500 mg OD x 3 days',
  'Tab Paracetamol 650 mg TDS x 5 days',
  'Syp Ascoril 10 ml TDS',
  'Tab Cetirizine 10 mg HS x 5 days',
  'Adv steam inhalation, warm saline gargles, plenty of fluids',
  'Review after 5 days',
];

void main() {
  group('writing it up', () {
    test('a finding hangs on its complaint', () {
      expect(
        _note(['toothache, cavity tooth 16']),
        '• Patient has toothache, with a cavity in tooth 16.',
      );
    });

    test('shorthand is spelled out and put in order', () {
      expect(
        _note([
          'Adv RCT',
          'Tab. Dolo 650 BD x 5 days',
          'C/O toothache, cavity tooth 16',
        ]),
        _b([
          'Patient complains of toothache, with a cavity in tooth 16.',
          'Tablet Dolo 650 twice daily for 5 days.',
          'Advised root canal treatment.',
        ]),
      );
    });

    test('examination and diagnosis keep their own words', () {
      expect(
        _note([
          'O/E deep caries 36, tender on percussion',
          'Dx: irreversible pulpitis',
        ]),
        _b([
          'On examination: deep caries 36, tender on percussion.',
          'Diagnosis: irreversible pulpitis.',
        ]),
      );
    });

    test('history, known case and symptoms listed together', () {
      expect(
        _note(['c/o pain, swelling since 3 days', 'K/C/O diabetes']),
        _b([
          'Patient complains of pain and swelling since 3 days.',
          'Known case of diabetes.',
        ]),
      );
      expect(_note(['H/O asthma']), '• History of asthma.');
      expect(_note(['Pt has fever']), '• Patient has fever.');
    });

    test('medicine lines', () {
      expect(
        _note([
          'Rx',
          'Cap Amoxicillin 500mg TDS x 5d',
          'Syp Benadryl 5 ml HS',
          'Inj Voveran SOS',
          'Eye drops Moxi OD',
        ]),
        'Prescription\n${_b([
          'Capsule Amoxicillin 500mg three times daily for 5 days.',
          'Syrup Benadryl 5 ml at bedtime.',
          'Injection Voveran when needed.',
          // "OD" on an eye medicine may mean the right eye.
          'Eye drops Moxi OD.',
        ])}',
      );
      expect(
        _note(['Tab XYZ-Plus 2.5 mg QID, Cap Q10 OD']),
        _b([
          'Tablet XYZ-Plus 2.5 mg four times daily.',
          'Capsule Q10 once daily.',
        ]),
      );
    });

    test('headings carry to the lines under them', () {
      expect(
        _note([
          'Diagnosis:',
          'Viral fever',
          'Advice:',
          'Plenty of fluids',
          'Avoid cold food',
        ]),
        _b([
          'Diagnosis: viral fever.',
          'Advised plenty of fluids.',
          'Advised to avoid cold food.',
        ]),
      );
    });

    test('what is not understood stays in the page\'s words', () {
      expect(
        _note(['c/o toothache', 'wants whitening before wedding']),
        _b([
          'Patient complains of toothache.',
          'Wants whitening before wedding.',
        ]),
      );
      // "resolved" is not a word to join on.
      expect(_note(['pain resolved']), '• Pain resolved.');
    });

    test('nothing is added', () {
      final note = _note(['toothache, cavity tooth 16'])!;
      expect(note.toLowerCase(), isNot(contains('due to')));
      expect(note, isNot(contains('He ')));
      expect(RegExp(r'\d+').allMatches(note).map((m) => m[0]), ['16']);
    });
  });

  group('read on a real phone', () {
    test('a name line with a visarga for a colon stays out', () {
      expect(
        _note([
          'रुग्णाचे नाव\u0903 श्री सोहम बोरीडकर',
          'तक्रार: दातदुखी',
          'सल्ला: गरम पाण्याने गुळण्या',
          'Tab Paracetamol 650 mg',
        ]),
        _b([
          'तक्रार: दातदुखी',
          'Tablet Paracetamol 650 mg.',
          'सल्ला: गरम पाण्याने गुळण्या',
        ]),
      );
    });

    test('no patient-name line is ever in a note', () {
      for (final line in [
        'रुग्णाचे नाव\u0903 श्री सोहम बोरीडकर',
        'रुग्णाचे नाव सोहम बोरीडकर',
        'नाव\u0903 सोहम बोरीडकर',
        'मरीज़ का नाम\u0903 सोहम बोरीडकर',
        'Patient Name\u0903 Soham Boridkar',
        'Name\uA789 Soham Boridkar',
        'Patient: soham Boridkar',
      ]) {
        for (final source in OcrSource.values) {
          for (final page in [
            _page([line, 'c/o toothache'], source: source),
            _page(
              [line],
              source: source,
              fields: ReadFields(clinicalLines: [line, 'c/o toothache']),
            ),
            _page(
              [line, 'c/o toothache'],
              source: source,
              fields: ReadFields(rewrittenNote: '$line\nToothache.'),
            ),
          ]) {
            final note = suggestNote(page)!;
            expect(note.toLowerCase(), contains('toothache'), reason: line);
            expect(
              note,
              isNot(matches(RegExp('boridkar|बोरीडकर', caseSensitive: false))),
              reason: line,
            );
          }
        }
      }
    });

    test('a clinical line that opens "Patient:" is kept', () {
      for (final line in [
        'Patient: severe pain since 2 days',
        'Patient: Toothache since 2 days',
      ]) {
        expect(_note([line])!.toLowerCase(), contains('since 2 days'));
      }
    });

    test('what follows a name on the same line is kept', () {
      const line = 'Patient: soham Boridkar  C/O toothache';
      for (final page in [
        _page([line]),
        _page([line], fields: const ReadFields(clinicalLines: [line])),
      ]) {
        expect(suggestNote(page), '• Patient complains of toothache.');
      }
    });

    test('a finding on its own line joins the complaint', () {
      expect(
        _note([
          'C/O toothache',
          'Cavity tooth 16',
          'No fever',
          'Adv: RCT',
          'Tab Zerodol SP BD x 3 days',
        ]),
        _b([
          'Patient complains of toothache, with a cavity in tooth 16.',
          'No fever.',
          'Tablet Zerodol SP twice daily for 3 days.',
          'Advised root canal treatment.',
        ]),
      );
    });

    test('lines are joined only when it is clear which goes with which', () {
      // One of each, apart and in either order.
      expect(
        _note(['Cavity tooth 16', 'No fever', 'C/O toothache']),
        _b([
          'Patient complains of toothache, with a cavity in tooth 16.',
          'No fever.',
        ]),
      );
      // Two findings, neither next to the complaint.
      expect(
        _note([
          'C/O toothache',
          'Adv: RCT',
          'Cavity tooth 16',
          'Calculus lower teeth',
        ])!,
        isNot(contains('with')),
      );
      // Somewhere else, not felt in a place, doubted or denied.
      for (final lines in [
        ['C/O knee pain', 'Cavity tooth 16'],
        ['C/O fever', 'Cavity tooth 16'],
        ['C/O toothache', '? cavity tooth 16'],
        ['C/O toothache', 'No cavity tooth 16'],
        ['No toothache', 'Cavity tooth 16'],
      ]) {
        expect(_note(lines), isNot(contains(', with')), reason: '$lines');
      }
    });
  });

  group('negation and doubt', () {
    test('a "no" is never joined to a "yes"', () {
      expect(
        _note(['toothache, no swelling']),
        _b(['Patient has toothache.', 'No swelling.']),
      );
      expect(_note(['no h/o diabetes']), '• No history of diabetes.');
      expect(
        _note(['denies fever, cough and cold']),
        '• Denies fever, cough and cold.',
      );
    });

    test('a list after "no" stays under it', () {
      expect(
        _note(['No pain, swelling, bleeding']),
        '• No pain, swelling, bleeding.',
      );
      expect(_note(['fever, cough absent']), '• Fever, cough absent.');
      expect(_note(['Swelling -ve, Pain +ve']), '• Swelling -ve, Pain +ve.');
    });

    test('words that reach across a list keep it whole', () {
      for (final line in [
        'Fracture, dislocation ruled out',
        'Fever, cough subsided',
        'Diabetes, hypertension: no',
        'Family history: diabetes, asthma',
        'Previously had jaundice, typhoid',
      ]) {
        expect(_note([line]), '• $line.');
      }
      expect(_note(['Smoking - No']), '• Smoking - No.');
      expect(
        _note(['c/o pain no swelling']),
        '• Complaints: pain no swelling.',
      );
    });

    test('headings that change the meaning stay attached', () {
      expect(
        _note(['Allergies:', 'Penicillin', 'Family history:', 'Diabetes']),
        _b(['Family history: Diabetes.', 'Allergies: Penicillin.']),
      );
      expect(_note(['Ruled out:', 'fracture']), '• Ruled out: fracture.');
      expect(
        _note(['Advice:', 'soft diet', 'BP 120/80', 'scaling done']),
        _b(['BP 120/80.', 'Scaling done.', 'Advised soft diet.']),
      );
    });

    test('a "no" at the end of a line reaches the next', () {
      expect(_note(['No history of', 'diabetes']), '• No history of diabetes.');
      expect(
        _note(['Patient denies fever,', 'cough and cold']),
        '• Patient denies fever, cough and cold.',
      );
      expect(_note(['toothache', 'no', 'swelling']), contains('No swelling'));
    });

    test('if the "no" cannot be read, its object is left out too', () {
      final note = suggestNote(
        const OcrPage(
          lines: [
            OcrLine('c/o toothache'),
            OcrLine('No history of', confidence: 0.2),
            OcrLine('diabetes'),
          ],
        ),
      );
      expect(note, '• Patient complains of toothache.');
      // And a "no" whose object cannot be read says nothing.
      expect(
        suggestNote(
          const OcrPage(
            lines: [
              OcrLine('c/o toothache'),
              OcrLine('no'),
              OcrLine('swelling', confidence: 0.1),
            ],
          ),
        ),
        '• Patient complains of toothache.',
      );
    });

    test('a question mark means possible', () {
      expect(_note(['? caries']), '• Possible caries.');
      expect(_note(['Dx: ? pulpitis']), '• Diagnosis: possible pulpitis.');
      expect(
        _note(['toothache ? abscess']),
        _b(['Patient has toothache.', 'Possible abscess.']),
      );
      expect(_note(['no ? fracture']), '• No ? fracture.');
    });

    test('Hindi and Marathi are tidied, not translated', () {
      expect(
        _note(['- निदान: दंत क्षय', 'सल्ला:', 'गरम पाण्याच्या गुळण्या करा']),
        _b(['निदान: दंत क्षय', 'सल्ला: गरम पाण्याच्या गुळण्या करा']),
      );
      expect(_note(['दर्द है, सूजन नहीं']), '• दर्द है, सूजन नहीं');
    });
  });

  group('what is left out', () {
    test('letterhead, patient details, doctor and phone', () {
      expect(
        _note([
          'Sai Dental Clinic',
          'Dr. Anil Mehta BDS',
          'Shop 4, MG Road, Pune 411001',
          'Mob: 98765 43210',
          'Date: 12/05/2026',
          'Patient: Mr Soham Boridkar  Age/Sex: 34/M',
          'Rx',
          'Tab Zerodol SP BD x 3 days',
          'Tab Pan 40 OD',
          'Adv: warm saline rinses, soft diet',
          'Signature',
        ]),
        'Prescription, 12/05/2026\n${_b(['Tablet Zerodol SP twice daily for 3 days.', 'Tablet Pan 40 once daily.', 'Advised warm saline rinses.', 'Advised soft diet.'])}',
      );
    });

    test('a clinical part on a details line is kept', () {
      expect(
        _note(['Mr Soham Boridkar 34/M C/O toothache']),
        '• Patient complains of toothache.',
      );
    });

    test('short clinical lines are all covered', () {
      final note = _note([
        'c/o bleeding gums',
        'Gingivitis',
        'Cracked tooth',
        'scaling done',
      ])!;
      for (final kept in ['bleeding gums', 'ingivitis', 'racked tooth']) {
        expect(note, contains(kept));
      }
    });

    test('a lab report keeps its results', () {
      expect(
        _note([
          'City Path Labs',
          'LABORATORY REPORT',
          'Name: Soham Boridkar',
          'Test Result Unit Reference Range',
          'Haemoglobin 9.2 g/dL 13.0 - 17.0',
          'WBC Count 7600 /cumm 4000 - 11000',
          'HBsAg Negative',
          '*** End of Report ***',
        ]),
        'Lab report\n${_b(['Haemoglobin 9.2 g/dL 13.0 - 17.0.', 'WBC Count 7600 /cumm 4000 - 11000.', 'HBsAg Negative.'])}',
      );
    });

    test('table cells are put back beside their labels', () {
      final note = suggestNote(
        const OcrPage(
          lines: [
            OcrLine('HBsAg', box: Rect.fromLTWH(0.05, 0.5, 0.2, 0.02)),
            OcrLine('Negative', box: Rect.fromLTWH(0.6, 0.5, 0.2, 0.02)),
          ],
        ),
      );
      expect(note, '• HBsAg Negative.');
    });

    test('scrawl and empty pages give nothing', () {
      expect(
        _note(['~;l| ,,, ^^', 'jn4r q;;t zzx', '|||| 11 ~', 'Xk qz']),
        isNull,
      );
      expect(_note([]), isNull);
      expect(_note(['Sai Dental Clinic', 'Mob: 98765 43210']), isNull);
      expect(
        suggestNote(
          const OcrPage(lines: [OcrLine('c/o toothache', confidence: 0.3)]),
        ),
        isNull,
      );
    });

    test('the kind is named only when plain', () {
      expect(_note(['c/o toothache', 'Adv: X-ray']), isNot(startsWith('Im')));
      expect(
        _note(['USG Abdomen Report', 'Impression: fatty liver']),
        startsWith('Imaging report\n'),
      );
      expect(
        _note(['DISCHARGE SUMMARY', 'Diagnosis: dengue fever']),
        'Discharge summary\n• Diagnosis: dengue fever.',
      );
      expect(
        _note([
          'MEDICAL CERTIFICATE',
          'This is to certify that he had viral fever',
        ]),
        startsWith('Certificate\n'),
      );
    });
  });

  group('room', () {
    test('the free note rewords to fit before dropping anything', () {
      const lines = [
        'c/o toothache, cavity tooth 16',
        'Dx: irreversible pulpitis',
        'Tab. Dolo 650 TDS x 5 days',
        'Cap Amoxicillin 500 mg TDS x 5 days',
        'Adv RCT, warm saline rinses, soft diet',
        'Review after 5 days',
      ];
      final note = _note(lines)!;
      expect(note.characters.length, lessThanOrEqualTo(kFileNoteLimit));
      for (final kept in [
        'toothache',
        'tooth 16',
        'pulpitis',
        'Dolo 650',
        'Amoxicillin 500 mg',
        'RCT',
        'warm saline rinses',
        'soft diet',
        'Review after',
      ]) {
        expect(note, contains(kept));
      }
    });

    test('negated items are merged only with each other', () {
      final note = suggestNote(
        _page([
          'Adv warm saline rinses, soft diet, steam inhalation',
          'Adv no smoking',
          'Adv no alcohol',
        ]),
        limit: 100,
      )!;
      final lines = note.split('\n');
      expect(note.characters.length, lessThanOrEqualTo(100));
      expect(lines.where((l) => l.contains('no ')).length, 1);
      expect(
        lines.singleWhere((l) => l.contains('no ')),
        isNot(contains('rinses')),
      );
    });

    test('past the limit, whole least important bullets go', () {
      final note = _note(_busy)!;
      expect(note.characters.length, lessThanOrEqualTo(kFileNoteLimit));
      expect(note, contains('Prov. Dx: acute pharyngitis'));
      expect(note, contains('Azithromycin 500 mg'));
      expect(note, contains('Cetirizine 10 mg HS x 5 days'));
      expect(note, isNot(contains('hypertension')));
      for (final line in note.split('\n')) {
        expect(line, startsWith(kNoteBullet));
      }
    });

    test('a tiny limit gives whole bullets or nothing', () {
      expect(
        suggestNote(_page(['toothache, cavity tooth 16']), limit: 10),
        isNull,
      );
    });

    test("the paid reader's page has room for everything", () {
      final note = suggestNote(_page(_busy, source: OcrSource.sarvam))!;
      expect(note.characters.length, greaterThan(kFileNoteLimit));
      expect(note.characters.length, lessThanOrEqualTo(kSarvamNoteLimit));
      for (final kept in [
        'History of hypertension, diabetes.',
        'BP 150/90 mmHg.',
        'Provisional diagnosis: acute pharyngitis.',
        'Advised plenty of fluids.',
        'Review after 5 days.',
      ]) {
        expect(note, contains(kept));
      }
    });

    test("the reader's clinical lines are composed in full", () {
      final note = suggestNote(
        _page(
          ['City Care Hospital'],
          source: OcrSource.sarvam,
          fields: const ReadFields(clinicalLines: _busy),
        ),
      )!;
      expect(note, contains('Syrup Ascoril 10 ml three times daily.'));
      expect(note, contains('Review after 5 days.'));
    });
  });

  group("the reader's write-up", () {
    const page = [
      'c/o toothache 3 days, no swelling',
      '? caries 16',
      'Tab Dolo 650 BD x 5 days',
    ];
    const good =
        'Patient has had toothache for 3 days.\n'
        'No swelling.\n'
        'Possible caries in 16.\n'
        'Tablet Dolo 650 twice daily for 5 days.';

    String? with_(String written, {List<String> lines = page, int? limit}) {
      final p = _page(lines, fields: ReadFields(rewrittenNote: written));
      return limit == null ? suggestNote(p) : suggestNote(p, limit: limit);
    }

    final own = _note(page);

    test('is used when it says only what the page says', () {
      expect(with_(good), _b(good.split('\n')));
      expect(
        with_('- Patient has had toothache for 3 days.\n\n* No swelling.'),
        _b(['Patient has had toothache for 3 days.', 'No swelling.']),
      );
    });

    for (final (why, written) in [
      ('a new number', 'Toothache for 4 days.'),
      ('a new dose', 'Tablet Dolo 500 twice daily.'),
      ('a number in words', 'Toothache for seven days.'),
      ('another timing', 'Tablet Dolo 650 three times daily.'),
      ('a cause', 'Toothache due to caries 16.'),
      ('a lost "no"', 'Toothache with swelling.'),
      ('a new "no"', 'No toothache.'),
      ('a "no" nobody wrote', 'Toothache. No fever.'),
      ('a lost doubt', 'Caries in 16.'),
    ]) {
      test('is refused for $why', () => expect(with_(written), own));
    }

    for (final (why, written) in [
      ('a new medicine', 'Tablet Combiflam twice daily.'),
      ('a second new medicine', '$good\nCap. Becosules.'),
      ('a new syrup', 'Syrup Benadryl at bedtime.'),
      ('a new diagnosis', 'Possible pulpitis.'),
      ('a new condition', 'Toothache. Diabetes.'),
      ('a new symptom', 'Toothache and fever.'),
      ('a new allergy', 'Allergic to penicillin.'),
    ]) {
      test('is refused for naming $why', () => expect(with_(written), own));
    }

    test('may name what was only misread or reshaped', () {
      const lines = [
        'Tab Do1o 650 BD',
        'Cap Arnoxicillin TDS',
        'tender 36, allergy to sulpha',
      ];
      const written =
          'Tablet Dolo 650 twice daily.\n'
          'Capsule Amoxicillin three times daily.\n'
          'Tenderness 36.\n'
          'Allergic to sulfa.';
      expect(
        with_(written, lines: lines),
        'Prescription\n${_b(written.split('\n'))}',
      );
    });

    test('is cut to whole bullets within a short limit', () {
      final note = with_(good, limit: 60)!;
      expect(note.characters.length, lessThanOrEqualTo(60));
      for (final line in note.split('\n')) {
        expect(_b(good.split('\n')).split('\n'), contains(line));
      }
    });

    test('is kept whole from the paid reader', () {
      final long = [
        for (var i = 0; i < 8; i++)
          'Patient has had toothache for 3 days and no swelling.',
        'Tablet Dolo 650 twice daily for 5 days.',
      ];
      final written = [
        for (var i = 0; i < long.length; i++) long[i],
      ].join('\n');
      final note = suggestNote(
        _page(
          page,
          source: OcrSource.sarvam,
          fields: ReadFields(rewrittenNote: written),
        ),
      )!;
      expect(note.characters.length, greaterThan(kFileNoteLimit));
      expect(note, _b(long));
    });

    test('numbers may come from the clinical lines', () {
      final note = suggestNote(
        _page(
          [],
          source: OcrSource.sarvam,
          fields: const ReadFields(
            clinicalLines: ['Hb 9.2 g/dL'],
            rewrittenNote: 'Haemoglobin is 9.2 g/dL.',
          ),
        ),
      );
      expect(note, '• Haemoglobin is 9.2 g/dL.');
    });
  });
}
