import 'dart:math';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart';
import 'package:doctor_management_app/features/scan/data/suggest/patient_matcher.dart';

final _now = DateTime(2026, 11, 29);
final _created = DateTime(2024, 1, 5);

/// A patient; without [born] the date of birth is a placeholder.
Patient _p(
  String id,
  String first,
  String last, {
  String phone = '',
  String gender = '',
  int? born,
  String oldId = '',
  String abha = '',
  bool archived = false,
  List<String> assigned = const [],
}) => Patient(
  id: id,
  firstName: first,
  lastName: last,
  phone: phone,
  gender: gender,
  dateOfBirth: born == null ? _created : DateTime(born, 3, 2),
  diagnosis: const [],
  oldId: oldId,
  abhaNumber: abha,
  packageBalance: 0,
  isArchived: archived,
  createdAt: _created,
  updatedAt: _created,
  assignedDoctorUids: assigned,
);

OcrPage _page(List<String> lines, {ReadFields? fields}) =>
    OcrPage(lines: [for (final l in lines) OcrLine(l)], fields: fields);

final _clinic = [
  _p('soham', 'Soham', 'Boridkar', gender: 'Male', born: 1992),
  _p('priya', 'Priya', 'Kulkarni', gender: 'Female', born: 1988),
  _p('ravi', 'Ravi', 'Patil', gender: 'Male'),
  _p('anilm', 'Anil', 'Mehta', gender: 'Male'),
  _p('sunita', 'Sunita', 'Deshpande', gender: 'Female'),
  _p('rahul', 'Rahul', 'Joshi', gender: 'Male'),
];

PatientSuggestion _match(
  List<String> lines, {
  List<Patient>? patients,
  ReadFields? fields,
  List<String> staff = const [],
  List<String> ownPhones = const [],
}) => matchPatient(
  _page(lines, fields: fields),
  PatientIndex(patients ?? _clinic, now: _now),
  staffNames: staff,
  ownPhones: ownPhones,
);

void _sure(PatientSuggestion s, String id, [String? why]) {
  expect(s.kind, MatchKind.confident, reason: why);
  expect(s.candidates.single.patient.id, id, reason: why);
}

List<String> _ids(PatientSuggestion s) => [
  for (final c in s.candidates) c.patient.id,
];

void main() {
  group('names', () {
    test('transliterates Devanagari with silent vowels dropped', () {
      expect(transliterate('सोहम'), 'soham');
      expect(transliterate('बोरीडकर'), 'boridkar');
      expect(transliterate('कुलकर्णी'), 'kulkarni');
      expect(transliterate('देशपांडे'), 'deshpande');
      expect(transliterate('राजेंद्र'), 'rajendra');
      expect(transliterate('सुनीता'), 'sunita');
    });

    test('the badly read example is confident', () {
      final s = _match(['Patient: Mr Siham Borrdkar']);
      _sure(s, 'soham');
      expect(s.readName, 'Siham Borrdkar');
      expect(s.candidates.single.reasons, contains('Name matches'));
    });

    test('OCR confusions and spelling variants', () {
      for (final line in [
        'Name: S0ham 8oridkar',
        'Name: 5oham Boriclkar',
        'Patient Name - Sohaam Boridkar',
        'PATIENT NAME : SOHAM BORIDKAR',
        'Pt. Name Soham Boridkar',
        'Name of Patient: Soharn Boridkar',
        "Patient's Name :- Shri. Soham Boridkar   Age: 34 Yrs",
      ]) {
        _sure(_match([line]), 'soham', line);
      }
    });

    test('swapped, middle name, joined and split', () {
      for (final line in [
        'Patient: Boridkar Soham',
        'Patient: Soham Anil Boridkar',
        'Patient: Boridkar Soham Anil',
        'Patient: SohamBoridkar',
        'Patient: Soham Bori dkar',
        'Patient: BoridkarSoham',
      ]) {
        _sure(_match([line]), 'soham', line);
      }
    });

    test('initials and a first name alone are offered, not assumed', () {
      for (final line in [
        'Patient: S. Boridkar',
        'Patient: Boridkar S',
        'Patient: Soham',
        'Name: Boridkar',
      ]) {
        final s = _match([line]);
        expect(s.kind, MatchKind.choices, reason: line);
        expect(_ids(s), ['soham'], reason: line);
      }
    });

    test('a different initial or surname is not that patient', () {
      expect(_match(['Patient: P. Boridkar']).kind, MatchKind.none);
      expect(_match(['Patient: Soham Gokhale']).kind, MatchKind.none);
      expect(_match(['Patient: Soham Gokhale']).readName, 'Soham Gokhale');
    });

    test("a father's name in the middle does not make a sure match", () {
      final patients = [_p('anil', 'Anil', 'Boridkar')];
      final s = _match(['Patient: Soham Anil Boridkar'], patients: patients);
      expect(s.kind, isNot(MatchKind.confident));
    });

    test('names that differ by a real letter are never assumed', () {
      final rani = _match(['Patient: Rani Patil']);
      expect(rani.kind, isNot(MatchKind.confident));
      final sneha = _match(
        ['Patient: Sneha Shah'],
        patients: [_p('neha', 'Neha', 'Shah')],
      );
      expect(sneha.kind, isNot(MatchKind.confident));
      final rajesh = _match(
        ['Patient: Rajesh Patil'],
        patients: [_p('ramesh', 'Ramesh', 'Patil')],
      );
      expect(rajesh.kind, isNot(MatchKind.confident));
    });

    test('look-alike real names are only ever offered', () {
      for (final (read, known) in [
        ('Rahul Patil', 'Rahul Patel'),
        ('Rahul Paatil', 'Rahul Patel'),
        ('RahulPatil', 'Rahul Patel'),
        ('Rahul Patel', 'Rahul Patil'),
        ('Asha Jain', 'Asha Jani'),
        ('Asha Verma', 'Asha Sharma'),
        ('Ganpat Powar', 'Ganpat Pawar'),
        ('Reema Shah', 'Seema Shah'),
        ('Ankit Joshi', 'Amit Joshi'),
        ('Sunita Rao', 'Sunil Rao'),
        ('Amita Rao', 'Amit Rao'),
        ('रीमा शाह', 'Seema Shah'),
      ]) {
        final names = known.split(' ');
        final patients = [
          _p('x', names.first, names.last, phone: '9876543210'),
        ];
        for (final lines in [
          ['Patient: $read'],
          [read],
          ['Patient: $read', 'Mob: 9876543210'],
        ]) {
          expect(
            _match(lines, patients: patients).kind,
            isNot(MatchKind.confident),
            reason: '$lines against $known',
          );
        }
      }
      expect(
        _match(
          ['Patient: Rahul Patil'],
          patients: [_p('x', 'Rahul', 'Patel')],
        ).kind,
        MatchKind.choices,
      );
    });

    test('a respelling of a real name is still sure', () {
      for (final (read, known) in [
        ('Deepak Chavan', 'Dipak Chavan'),
        ('Pooja Pawar', 'Puja Pawar'),
        ('Rahul Paatil', 'Rahul Patil'),
        ('Siham Borrdkar', 'Soham Boridkar'),
      ]) {
        final names = known.split(' ');
        _sure(
          _match(
            ['Patient: $read'],
            patients: [_p('x', names.first, names.last)],
          ),
          'x',
          read,
        );
      }
    });

    test("a word that is another patient's name blocks certainty", () {
      final patients = [
        _p('patel', 'Rahul', 'Patel'),
        _p('other', 'Meena', 'Patil'),
      ];
      final s = _match(['Patient: Rahul Patil'], patients: patients);
      expect(s.kind, MatchKind.choices);
      expect(_ids(s).first, 'patel');
    });

    test('an exact name beats a near one', () {
      final patients = [
        _p('soham', 'Soham', 'Boridkar'),
        _p('sohan', 'Sohan', 'Boridkar'),
      ];
      _sure(_match(['Patient: Soham Boridkar'], patients: patients), 'soham');
    });

    test('Devanagari on the page, Latin in the list', () {
      for (final line in [
        'रुग्णाचे नाव: श्री. सोहम बोरीडकर',
        'नाव : सोहम बोरीडकर   वय: ३४',
        'मरीज़ का नाम - सोहम बोरीडकर',
        'रुग्ण: सोहम बोरीडकर',
      ]) {
        _sure(_match([line]), 'soham', line);
      }
      expect(_match(['नाव: सोहम बोरीडकर']).readName, 'सोहम बोरीडकर');
    });

    test('Latin on the page, Devanagari in the list', () {
      final patients = [_p('deva', 'सोहम', 'बोरीडकर')];
      _sure(
        _match(['Patient Name: Soham Boridkar'], patients: patients),
        'deva',
      );
    });

    test('the other reading of a line counts', () {
      final s = matchPatient(
        const OcrPage(
          lines: [
            OcrLine('~~| ;;', alternates: ['Patient: Priya Kulkarni']),
          ],
        ),
        PatientIndex(_clinic, now: _now),
      );
      _sure(s, 'priya');
    });

    test('value on the next line', () {
      _sure(_match(['Patient Name', ': Soham Boridkar', 'Age']), 'soham');
    });

    test('value to the right, by position', () {
      final s = matchPatient(
        const OcrPage(
          lines: [
            OcrLine('Patient Name', box: Rect.fromLTWH(0.05, 0.2, 0.2, 0.02)),
            OcrLine('Age / Sex', box: Rect.fromLTWH(0.05, 0.24, 0.2, 0.02)),
            OcrLine('Priya Kulkarni', box: Rect.fromLTWH(0.4, 0.2, 0.25, 0.02)),
            OcrLine('38 / F', box: Rect.fromLTWH(0.4, 0.24, 0.1, 0.02)),
          ],
        ),
        PatientIndex(_clinic, now: _now),
      );
      _sure(s, 'priya');
      expect(s.candidates.single.reasons, contains('Age 38 matches'));
    });
  });

  group('read on a real phone', () {
    final only = [_p('soham', 'soham', 'Boridkar', gender: 'Male', born: 1996)];

    test('a visarga read for the colon', () {
      final s = _match([
        'रुग्णाचे नाव\u0903 श्री सोहम बोरीडकर',
        'तक्रार: दातदुखी',
        'सल्ला: गरम पाण्याने गुळण्या',
        'Tab Paracetamol 650 mg',
      ], patients: only);
      _sure(s, 'soham');
      expect(s.readName, 'सोहम बोरीडकर');
    });

    test('other colon look-alikes after a label', () {
      for (final line in [
        'नाव\u0903 सोहम बोरीडकर',
        'नाव \u0903 सोहम बोरीडकर',
        'Patient Name\u0903 Soham Boridkar',
        'Name\uA789 Soham Boridkar',
        'Patient\uFF1A Soham Boridkar',
        'Name\u02D0Soham Boridkar',
      ]) {
        _sure(_match([line], patients: only), 'soham', line);
      }
    });

    test('a rough first name with the right surname, age and sex', () {
      final s = _match(['Patient: Mr Sinam Borrdkar 30 / M'], patients: only);
      expect(s.kind, MatchKind.choices);
      expect(_ids(s), ['soham']);
      expect(s.readName, 'Sinam Borrdkar');
      expect(s.candidates.single.reasons, [
        'Surname matches',
        'Age 30 matches',
        'Gender matches',
      ]);
    });

    test('a rough first name needs the details and none against', () {
      for (final line in [
        'Patient: Sinam Borrdkar',
        'Patient: Sinam Borrdkar 62 / M',
        'Patient: Sinam Borrdkar 30 / F',
        'Patient: Priya Borrdkar 30 / M',
        'Patient: Sinam Gokhale 30 / M',
      ]) {
        expect(
          _match([line], patients: only).kind,
          MatchKind.none,
          reason: line,
        );
      }
      final other = _match(
        ['Patient: Rahul Patil 30 / M'],
        patients: [_p('x', 'Rohit', 'Patel', gender: 'Male', born: 1996)],
      );
      expect(other.kind, MatchKind.none);
    });
  });

  group('doctors, relatives and other names', () {
    test('doctor and referrer lines are never the patient', () {
      for (final lines in [
        ['Dr. Anil Mehta', 'MBBS, MD'],
        ['Anil Mehta', 'M.B.B.S., M.D.'],
        ['Ref. by: Anil Mehta'],
        ['Referred by', 'Anil Mehta'],
        ['Consultant: Anil Mehta'],
        ['Consultant Name: Anil Mehta'],
        ['Name: Dr. Anil Mehta'],
        ['डॉ. अनिल मेहता'],
        ['Anil Mehta Dental Clinic'],
        ['Dr. Anil Mehta', 'Rx', 'Anil Mehta'],
        ['Dr. Anil Mehta MDS', 'Rx', 'Anil Mehta'],
      ]) {
        final s = _match(lines);
        expect(s.kind, MatchKind.none, reason: '$lines');
        expect(s.readName, isNull, reason: '$lines');
      }
    });

    test('staff names are ignored unless labelled as the patient', () {
      expect(
        _match(['Anil Mehta'], staff: ['Dr. Anil Mehta']).kind,
        MatchKind.none,
      );
      expect(
        _match(['A. Mehta', 'Anil Mehta'], staff: ['Anil Mehta']).kind,
        MatchKind.none,
      );
      _sure(_match(['Patient: Anil Mehta'], staff: ['Anil Mehta']), 'anilm');
    });

    test('an explicit patient label wins even for a doctor', () {
      _sure(_match(['Patient: Dr. Anil Mehta']), 'anilm');
    });

    test('the patient beside a referrer', () {
      final s = _match([
        'Ref by: Dr. Anil Mehta',
        'Patient: Soham Boridkar    Ref Dr: Anil Mehta',
      ]);
      _sure(s, 'soham');
      expect(s.readName, 'Soham Boridkar');
    });

    test('other kinds of name label are not the patient', () {
      for (final line in [
        "Father's Name: Anil Mehta",
        'Guardian Name: Anil Mehta',
        'Test Name: Anil Mehta',
        'Drug Name: Anil Mehta',
        'Hospital Name: Anil Mehta',
        'Doctor Name: Anil Mehta',
        'S/o Anil Mehta',
        'वडिलांचे नाव: अनिल मेहता',
      ]) {
        final s = _match([line]);
        expect(s.kind, MatchKind.none, reason: line);
        expect(s.readName, isNull, reason: line);
      }
    });
  });

  group('without a label', () {
    test('a full name near the top counts', () {
      _sure(_match(['Soham Boridkar', 'toothache']), 'soham');
      _sure(_match(['Seen today Boridkar Soham', 'toothache']), 'soham');
    });

    test('a titled name counts and is offered for adding', () {
      final s = _match(['Mrs. Meera Gokhale   45/F']);
      expect(s.kind, MatchKind.none);
      expect(s.readName, 'Meera Gokhale');
    });

    test('weak unlabelled names are nothing', () {
      for (final lines in [
        ['Sohan Bordikr came'],
        ['Sohan'],
        ['S Boridkar'],
      ]) {
        expect(_match(lines).kind, MatchKind.none, reason: '$lines');
      }
    });

    test('ordinary words never match short names', () {
      final patients = [
        _p('a', 'Dat', 'Rep'),
        _p('b', 'Blood', 'Test'),
        _p('c', 'Om', 'Das'),
      ];
      final s = _match([
        'Date Report',
        'Blood Test',
        'Complete Blood Count',
        'Name of Test: Lipid Profile',
      ], patients: patients);
      expect(s.kind, MatchKind.none);
      expect(s.readName, isNull);
    });

    test('scrawl gives nothing', () {
      final s = _match([
        '~;l| ,,, ^^',
        'jn4r q;;t zzx',
        'Name: x7~ |l1',
        'Ir tt oo 11',
      ]);
      expect(s.kind, MatchKind.none);
      expect(s.candidates, isEmpty);
      expect(s.readName, isNull);
    });

    test('an empty page gives nothing', () {
      expect(_match([]).kind, MatchKind.none);
      expect(PatientSuggestion.none.candidates, isEmpty);
    });
  });

  group('one name alone', () {
    Patient named(
      String id,
      String first,
      String last, {
      String gender = '',
      int? born,
      int seen = 1,
    }) => Patient(
      id: id,
      firstName: first,
      lastName: last,
      phone: '',
      gender: gender,
      dateOfBirth: born == null ? _created : DateTime(born, 3, 2),
      diagnosis: const [],
      packageBalance: 0,
      isArchived: false,
      createdAt: _created,
      updatedAt: DateTime(2026, 1, seen),
    );

    final omkars = [
      named('pashte', 'Omkar', 'Pashte', gender: 'Female', born: 1996, seen: 3),
      named('bhojne', 'Omkar', 'Bhojne', gender: 'Male', born: 1996, seen: 9),
      named('other', 'Ravi', 'Kumar', gender: 'Male'),
    ];

    PatientSuggestion offered(
      List<String> lines,
      List<String> ids, {
      List<Patient>? patients,
      List<String> staff = const [],
    }) {
      final s = _match(lines, patients: patients ?? omkars, staff: staff);
      expect(s.kind, MatchKind.choices, reason: '$lines');
      expect(s.nameOnly, isTrue, reason: '$lines');
      expect(_ids(s), ids, reason: '$lines');
      return s;
    }

    void nothing(
      List<String> lines, {
      List<Patient>? patients,
      List<String> staff = const [],
    }) {
      final s = _match(lines, patients: patients ?? omkars, staff: staff);
      expect(s.kind, MatchKind.none, reason: '$lines');
      expect(s.candidates, isEmpty, reason: '$lines');
    }

    test('a first name with no label offers everyone who has it, the latest '
        'first', () {
      for (final line in [
        'OMKAR',
        'Omkar',
        'Mr. Omkar',
        'Omkaar',
        '0MKAR',
        'Ornkar',
        'OPG - Omkar',
        'X-ray Omkar 12/11/2026',
        'ओमकार',
      ]) {
        offered([line], ['bhojne', 'pashte']);
      }
    });

    test('it counts as its own line among other writing', () {
      offered(
        [
          'Rx',
          'OMKAR',
          'C/O pain in lower right molar since 3 days',
          'Tab Amoxicillin 500 mg 1-0-1 for 5 days',
        ],
        ['bhojne', 'pashte'],
      );
    });

    test('one patient with the name is still only a choice', () {
      final s = offered(['Pashte'], ['pashte']);
      expect(s.candidates.single.reasons, ['Surname matches']);
      final first = offered(
        ['Omkar'],
        ['pashte'],
        patients: [omkars.first, omkars.last],
      );
      expect(first.candidates.single.reasons, ['First name matches']);
    });

    test('a stored middle name counts', () {
      offered(
        ['Prakash'],
        ['m'],
        patients: [named('m', 'Omkar Prakash', 'Pashte')],
      );
    });

    test('labelled, it lists every one of them', () {
      final five = [
        for (var i = 1; i <= 5; i++) named('p$i', 'Omkar', 'Kale', seen: i),
      ];
      for (final line in ['Patient: Omkar', 'Name: Omkar', 'Mr. Omkar']) {
        offered([line], ['p5', 'p4', 'p3', 'p2', 'p1'], patients: five);
      }
    });

    test('a surname several share offers all of them', () {
      final family = [
        for (var i = 1; i <= 6; i++) named('p$i', 'Meera', 'Boridkar', seen: i),
      ];
      for (final line in ['Boridkar', 'Patient: Boridkar']) {
        offered([line], ['p6', 'p5', 'p4', 'p3', 'p2', 'p1'], patients: family);
      }
    });

    test('twenty are listed, more than twenty are nobody', () {
      List<Patient> many(int n) => [
        for (var i = 0; i < n; i++) named('p$i', 'Omkar', 'Kale'),
      ];
      expect(_match(['Omkar'], patients: many(20)).candidates, hasLength(20));
      nothing(['Omkar'], patients: many(21));
      nothing(['Kale'], patients: many(21));
      nothing(['Patient: Omkar'], patients: many(21));
      expect(_match(['Patient: Omkar'], patients: many(21)).readName, isNull);
    });

    test('age and sex narrow them', () {
      offered(['Omkar', '30 / F'], ['pashte']);
      offered(['Omkar 30/M'], ['bhojne']);
      offered(['OMKAR', 'Age: 30'], ['bhojne', 'pashte']);
      nothing(['Omkar', '62 / M'], patients: [omkars.first]);
    });

    test('a name nobody has is nothing', () {
      for (final line in ['Sneha', 'Gokhale', 'Omar', 'Om', 'Onkar Kale']) {
        nothing([line]);
      }
      nothing(['Patil'], patients: [named('x', 'Rahul', 'Patel')]);
      nothing(['Patient: Patil'], patients: [named('x', 'Rahul', 'Patel')]);
      nothing(['Amita'], patients: [named('x', 'Amit', 'Rao')]);
    });

    test('a name inside a sentence is not one on its own', () {
      for (final lines in [
        ['Call Omkar tomorrow'],
        ['Omkar came with pain'],
        ['Report given to Omkar'],
        ['Brother Omkar'],
        ['S/o Omkar'],
        ["Father's name", 'Omkar'],
        ['Please send the reports to', 'Omkar'],
        ['Omkar advised to review after one week'],
        ['Omkar P'],
        ['Test Name: Omkar'],
        ['Pashte Road'],
        ['Near Pashte Chowk'],
      ]) {
        nothing(lines);
      }
    });

    test('clinical and common words are never a name', () {
      final odd = [
        named('a', 'Pain', 'Fever'),
        named('b', 'Blood', 'Report'),
        named('c', 'Upper', 'Molar'),
      ];
      nothing([
        'Pain',
        'Fever',
        'Blood',
        'Report',
        'Upper',
        'Molar',
      ], patients: odd);
    });

    test("doctors', referrers' and clinics' lines are not the patient", () {
      for (final lines in [
        ['Dr. Omkar'],
        ['Dr. Pashte'],
        ['Ref by: Omkar'],
        ['Ref. Dr', 'Omkar'],
        ['Referred by', 'Omkar'],
        ['Pashte MDS'],
        ['Pashte Dental Clinic'],
      ]) {
        nothing(lines);
      }
    });

    test("a patient with the doctor's surname is offered unless the line says "
        'doctor', () {
      final patients = [named('aai', 'Meera', 'Boridkar')];
      for (final staff in [
        ['Soham Boridkar'],
        ['Dr. Soham Boridkar'],
        ['Dr. Boridkar', 'Boridkar Dental Clinic'],
      ]) {
        offered(['Boridkar'], ['aai'], patients: patients, staff: staff);
        offered(
          ['Dr. Soham Boridkar', 'Rx', 'Boridkar'],
          ['aai'],
          patients: patients,
          staff: staff,
        );
        nothing(['Dr. Boridkar'], patients: patients, staff: staff);
        nothing(['Dr Soham Boridkar'], patients: patients, staff: staff);
        nothing(['Soham Boridkar'], patients: patients, staff: staff);
      }
    });

    test('a member of staff known by that one word is not the patient', () {
      nothing(['Omkar'], staff: ['Omkar']);
    });

    test('a labelled name nobody has leaves other lines alone', () {
      final s = _match(['Patient: Rahul Sharma', 'Omkar'], patients: omkars);
      expect(s.kind, MatchKind.none);
      expect(s.readName, 'Rahul Sharma');
    });
  });

  group('telling patients apart', () {
    final twins = [
      _p(
        'old',
        'Soham',
        'Boridkar',
        gender: 'Male',
        born: 1960,
        phone: '+91 98765 43210',
        oldId: 'CL-1001',
        abha: '91-1234-5678-9012',
      ),
      _p(
        'young',
        'Soham',
        'Boridkar',
        gender: 'Male',
        born: 1992,
        phone: '9123456780',
        oldId: 'CL-2002',
      ),
    ];

    test('nothing to separate them: both are offered', () {
      final s = _match(['Patient: Soham Boridkar'], patients: twins);
      expect(s.kind, MatchKind.choices);
      expect(_ids(s), unorderedEquals(['old', 'young']));
    });

    test('age in its written forms', () {
      for (final line in [
        'Age: 34 Y',
        '34/M',
        '34 yrs',
        'Age/Sex : 34 Years / Male',
        'वय ३४',
        'M/34',
      ]) {
        final s = _match(['Patient: Soham Boridkar', line], patients: twins);
        _sure(s, 'young', line);
        expect(s.candidates.single.reasons, contains('Age 34 matches'));
      }
    });

    test('gender', () {
      final pair = [
        _p('m', 'Kiran', 'Shah', gender: 'Male'),
        _p('f', 'Kiran', 'Shah', gender: 'Female'),
      ];
      for (final line in ['Sex: F', 'Gender: Female', 'स्त्री']) {
        _sure(_match(['Patient: Kiran Shah', line], patients: pair), 'f', line);
      }
    });

    test('phone, record number and ABHA', () {
      for (final line in [
        'Mob: +91 98765 43210',
        'Phone 98765-43210',
        'UHID: CL-1001',
        'Patient ID : CL 1001',
        'ABHA No: 91-1234-5678-9012',
      ]) {
        final s = _match(['Patient: Soham Boridkar', line], patients: twins);
        if (line.contains('CL 1001')) {
          // A spaced number reads only as far as the space.
          expect(s.kind, MatchKind.choices);
        } else {
          _sure(s, 'old', line);
        }
      }
    });

    test('the record number on the next line', () {
      _sure(
        _match(['Patient: Soham Boridkar', 'UHID', 'CL-2002'], patients: twins),
        'young',
      );
    });

    test("the clinic's own phone is ignored", () {
      final s = _match(
        ['Patient: Soham Boridkar', 'Mob: 98765 43210'],
        patients: twins,
        ownPhones: ['+919876543210'],
      );
      expect(s.kind, MatchKind.choices);
    });

    test("a phone on a doctor's line is the doctor's", () {
      final s = _match(['Dr. Kale Mob 98765 43210'], patients: twins);
      expect(s.kind, MatchKind.none);
    });

    test('a phone alone is a choice, not a certainty', () {
      final s = _match(['Mob: 98765 43210'], patients: twins);
      expect(s.kind, MatchKind.choices);
      expect(_ids(s), ['old']);
      expect(s.candidates.single.reasons, ['Phone matches']);
    });

    test('a phone with a reasonable name is sure', () {
      final s = _match(['Name: Soham', 'Mob: 9123456780'], patients: twins);
      _sure(s, 'young');
      expect(
        s.candidates.single.reasons,
        containsAll(['First name matches', 'Phone matches']),
      );
    });

    test("a family's phone with another name is not sure", () {
      final s = _match([
        'Name: Meera Boridkar',
        'Mob: 9123456780',
      ], patients: twins);
      expect(s.kind, MatchKind.choices);
      expect(s.readName, 'Meera Boridkar');
    });

    test('wrong sex and age together stop certainty', () {
      final s = _match(['Patient: Soham Boridkar', 'Age: 70  Sex: F']);
      expect(s.kind, MatchKind.choices);
      expect(_ids(s), ['soham']);
    });

    test('unknown age, sex and phone are not held against anyone', () {
      final patients = [
        _p('blank', 'Soham', 'Boridkar'),
        Patient(
          id: 'quick',
          firstName: 'Priya',
          lastName: 'Kulkarni',
          phone: '',
          gender: '',
          dateOfBirth: DateTime(1995),
          diagnosis: const [],
          notes: 'Added quickly. Details to be completed.',
          packageBalance: 0,
          isArchived: false,
          createdAt: _created.add(const Duration(days: 700)),
          updatedAt: _created,
        ),
      ];
      final a = _match([
        'Patient: Soham Boridkar',
        'Age: 60 Sex: M',
        'Mob: 9000000001',
      ], patients: patients);
      _sure(a, 'blank');
      expect(a.candidates.single.score, greaterThanOrEqualTo(0.99));
      final b = _match([
        'Patient: Priya Kulkarni',
        'Age: 70',
      ], patients: patients);
      _sure(b, 'quick');
      expect(b.candidates.single.score, greaterThanOrEqualTo(0.99));
    });

    test('durations are not ages', () {
      final s = _match(['Patient: Soham Boridkar', 'pain since 3 years']);
      expect(s.candidates.single.score, closeTo(1, 0.001));
    });
  });

  group("a reader's fields", () {
    test('count as labelled evidence', () {
      final s = _match(
        ['unreadable'],
        fields: const ReadFields(
          patientName: 'Mrs. Priya Kulkarni',
          age: '38 Y',
          gender: 'F',
        ),
      );
      _sure(s, 'priya');
      expect(s.readName, 'Priya Kulkarni');
    });

    test('still exclude doctors', () {
      for (final name in ['Dr. Anil Mehta', 'Anil Mehta']) {
        final s = _match(
          ['unreadable'],
          fields: ReadFields(patientName: name),
          staff: ['Anil Mehta'],
        );
        expect(s.kind, MatchKind.none, reason: name);
      }
    });

    test('phone and record number', () {
      final patients = [
        _p('x', 'Asha', 'Rao', phone: '9988776655', oldId: 'R77'),
      ];
      final s = _match(
        [],
        patients: patients,
        fields: const ReadFields(phone: '99887 76655', patientId: 'R77'),
      );
      expect(s.kind, MatchKind.choices);
      expect(s.candidates.single.reasons, [
        'Phone matches',
        'Patient ID matches',
      ]);
    });
  });

  group('who may be seen', () {
    final all = [
      _p('open', 'A', 'One'),
      _p('mine', 'B', 'Two', assigned: ['me']),
      _p('theirs', 'C', 'Three', assigned: ['them']),
      _p('gone', 'D', 'Four', archived: true),
    ];
    ClinicAccess access(Set<ClinicPermission> perms, String scope) =>
        ClinicAccess(
          clinicId: 'clinic',
          uid: 'me',
          roleId: 'doctor',
          roleName: 'Doctor',
          kind: MemberKind.doctor,
          perms: perms,
          clinicalAccessScope: scope,
        );
    List<String> seen(ClinicAccess? a) => [
      for (final p in visiblePatients(all, a)) p.id,
    ];

    test('no clinic: everyone not archived', () {
      expect(seen(null), ['open', 'mine', 'theirs']);
    });

    test('without the permission: nobody', () {
      expect(seen(access({}, 'clinic')), isEmpty);
    });

    test('a doctor held to their own patients', () {
      final perms = {ClinicPermission.patientsView};
      expect(seen(access(perms, 'assigned')), ['open', 'mine']);
      expect(seen(access(perms, 'clinic')), ['open', 'mine', 'theirs']);
    });
  });

  test('20,000 patients match a page quickly', () {
    final random = Random(7);
    const starts = [
      'Sa', 'Ra', 'Pri', 'An', 'Su', 'Ma', 'De', 'Vi', 'Ke', 'Ni', 'Go', //
      'Bha', 'Ch', 'Ja', 'Ku', 'Po', 'Sho', 'Ta', 'Ya', 'Ha',
    ];
    const middles = ['ni', 'ra', 'sh', 'vi', 'ma', 'la', 'ti', 'ke', 'de', ''];
    const ends = ['l', 'n', 'ta', 'sh', 'kar', 'de', 'ya', 'ni', 'm', 'wal'];
    String made() =>
        '${starts[random.nextInt(starts.length)]}'
        '${middles[random.nextInt(middles.length)]}'
        '${middles[random.nextInt(middles.length)]}'
        '${ends[random.nextInt(ends.length)]}';
    const common = ['Patil', 'Shah', 'Joshi', 'Kulkarni', 'Sharma'];
    final patients = [
      for (var i = 0; i < 20000; i++)
        _p(
          'p$i',
          made(),
          i.isEven ? common[random.nextInt(common.length)] : made(),
          phone: '9${100000000 + i}',
        ),
      _p('soham', 'Soham', 'Boridkar'),
    ];
    final index = PatientIndex(patients, now: _now);
    final page = _page([
      'City Care Hospital',
      'Dr. Anil Mehta MBBS',
      'Patient: Mr Siham Borrdkar   Age: 34 / M',
      for (var i = 0; i < 30; i++)
        'Advised ${made()} ${made()} tablets after food daily',
    ]);
    final unlabelled = _page([
      'Boridkar Soham',
      for (var i = 0; i < 40; i++) '${made()} ${made()} ${made()}',
    ]);
    matchPatient(page, index);
    final watch = Stopwatch()..start();
    final labelled = matchPatient(page, index);
    final first = watch.elapsedMilliseconds;
    watch.reset();
    final searched = matchPatient(unlabelled, index);
    final second = watch.elapsedMilliseconds;
    // ignore: avoid_print
    print('labelled $first ms, unlabelled $second ms');
    _sure(labelled, 'soham');
    expect(_ids(searched), contains('soham'));
    expect(first, lessThan(1000));
    expect(second, lessThan(1500));
  });
}
