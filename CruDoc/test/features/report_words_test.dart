import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/therapy/domain/report_words.dart';

List<String> _in(String report) => [
  for (final w in reportWords(report)) w.word.toLowerCase(),
];

void main() {
  test('what is there is marked', () {
    const reports = {
      'Undisplaced fracture of the distal radius.': ['fracture'],
      'IMPRESSION:\nSuspicious lesion in L3 vertebral body': [
        'suspicious lesion',
      ],
      'Lytic lesions in L2, likely metastases.': [
        'lytic lesions',
        'metastases',
      ],
      'Features of discitis at L4-5': ['discitis'],
      'Cord compression at C5.6 level': ['cord compression'],
      '? fracture of the scaphoid, advise CT': ['fracture'],
      'Acute DVT in the left popliteal vein': ['dvt'],
      "Pott's spine cannot be excluded": ["pott's"],
    };
    for (final e in reports.entries) {
      expect(_in(e.key), e.value, reason: e.key);
    }
  });

  test('"no fracture" is passed over', () {
    for (final r in const [
      'No fracture.',
      'No fracture or dislocation.',
      'No fracture, dislocation or lytic lesion seen.',
      'No fracture, dislocation, or suspicious lesion.',
      'There is no evidence of fracture.',
      'No obvious fracture line noted',
      'Fracture is not seen.',
      'Fracture or dislocation is not seen',
      'Fracture: Nil',
      'Negative for malignancy',
      'Bones are normal without fracture',
      'Study rules out fracture',
      'DVT ruled out',
      'Doppler: no DVT',
    ]) {
      expect(_in(r), isEmpty, reason: r);
    }
  });

  test('a "no" about something else does not hide the finding', () {
    const reports = {
      'No fracture. Suspicious lesion in L3.': ['suspicious lesion'],
      'No fracture, suspicious lesion in L3.': ['suspicious lesion'],
      'No fracture or dislocation, lytic lesion in L3.': ['lytic lesion'],
      'No fracture but a lytic lesion is seen': ['lytic lesion'],
      'No dislocation; hairline fracture present': ['fracture'],
      'No significant change in the fracture': ['fracture'],
      'No callus at the fracture': ['fracture'],
      'Fracture cannot be ruled out': ['fracture'],
      'Cannot rule out fracture': ['fracture'],
      'Not yet united fracture of the tibia': ['fracture'],
      'No disc bulge\nFracture of L1': ['fracture'],
    };
    for (final e in reports.entries) {
      expect(_in(e.key), e.value, reason: e.key);
    }
  });

  test('ordinary words are left alone', () {
    for (final r in const [
      'Mild degenerative changes at L4-5. Disc bulge.',
      'Medial meniscus tear',
      'Bone density reduced',
      '',
    ]) {
      expect(_in(r), isEmpty, reason: r);
    }
  });

  test('it points at the word in the whole text', () {
    const report = 'Findings\nAn old healed fracture of L1. Rest normal.';
    final w = reportWords(report).single;
    expect(report.substring(w.start, w.end), 'fracture');
    expect(w.sentence, 'An old healed fracture of L1.');
  });
}
