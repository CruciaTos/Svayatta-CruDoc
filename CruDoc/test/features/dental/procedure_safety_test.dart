import 'dart:convert';
import 'dart:io';

import 'package:doctor_management_app/features/dental/domain/drug_groups.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_safety.dart';
import 'package:flutter_test/flutter_test.dart';

/// The code printed on the review page: any change to the page changes it.
String _codeOf(String page) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(page)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0').toUpperCase();
}

String _names(Iterable<String> l) => l.join(', ');
String _cell(Iterable<String> l) => l.join('; ');

String _whenText(Object when) => switch (when) {
  final Set<DrugGroup> g when g.length > 1 =>
    'More than one kind of blood thinner',
  final Set<DrugGroup> g => g.first.label,
  final Condition c => c.label,
  final Allergy a => 'Allergy: ${a.group.label}',
  _ => throw StateError('$when'),
};

/// The page a dentist signs, written from the rules themselves.
String _rulesPage() {
  final b = StringBuffer('''
## How it works

- The app compares the medical history with the planned procedure and shows what to settle first. The dentist decides.
- It never says "safe". With nothing to show it says "Nothing noted". A blank is shown as "Medicines not asked yet", never as "none".
- A medicine name it does not know is shown as "Not recognised, please check".
- A misspelt name is read as the closest one with a rule, and the line says so. A misspelt name never hides a warning.
- A procedure it does not know gets every check.

## 1. Before a procedure

"Plan" is from the plan of 26 December 2026. "Added" came up while building and was not in that plan. The sources are at the end.

| No. | Found | Procedure | When | What the app says | From | Source |
|---|---|---|---|---|---|---|
''');
  var n = 0;
  final valve = kProcedureRules.indexWhere((r) => r.id == 'valve') + 1;
  for (final r in kProcedureRules) {
    final on = r.on.isEmpty
        ? 'Every procedure'
        : _cell([
            for (final t in Touch.values)
              if (r.on.contains(t)) t.label,
          ]);
    final unless = r.unless.isEmpty
        ? ''
        : ' (not: ${_cell([for (final t in r.unless) t.label.toLowerCase()])})';
    b.writeln(
      '| ${++n} | ${_whenText(r.when)} | $on$unless | ${r.level.label} '
      '| ${r.says} | ${r.planned ? 'Plan' : 'Added'} | ${r.source.code} |',
    );
  }
  b.write('''

With an artificial valve and a penicillin allergy, rule $valve adds: "They are allergic to penicillin, so not amoxicillin."

### What each procedure counts as

| Procedure | Counts as |
|---|---|
''');
  for (final p in _pageProcedures) {
    final t = touchesOf(p)!;
    b.writeln(
      '| $p | ${t.isEmpty ? 'Nothing' : _cell([for (final x in Touch.values)
              if (t.contains(x)) x.label])} |',
    );
  }
  b.write('''

Extraction of more than 3 teeth at once counts as surgery.

## 2. When writing a prescription

| No. | Patient takes | Prescribed | When | What the app says | From | Source |
|---|---|---|---|---|---|---|
''');
  for (final r in kPrescriptionRules) {
    final takes = r.onlyTakes ?? {for (final g in r.takes) g.label};
    final given = r.onlyGiven ?? {for (final g in r.given) g.label};
    b.writeln(
      '| ${++n} | ${_cell(takes)} | ${_cell(given)} | ${r.level.label} '
      '| ${r.says} | ${r.planned ? 'Plan' : 'Added'} | ${r.source.code} |',
    );
  }
  b
    ..writeln(
      '| ${++n} | Allergic to the medicine or its family | That medicine or family '
      '| ${kSameAllergy.level.label} | ${kSameAllergy.says} | Plan | ${RuleSource.taught.code} |',
    )
    ..writeln(
      '| ${++n} | Allergic to penicillin | Cephalosporin '
      '| ${kPenicillinCephalosporin.level.label} | ${kPenicillinCephalosporin.says} | Added | ${RuleSource.ada.code} |',
    )
    ..writeln(
      '| ${++n} | Pregnancy | Any medicine '
      '| ${kPregnantPrescription.level.label} | ${kPregnantPrescription.says} | Plan | ${RuleSource.taught.code} |',
    )
    ..write('''

## 3. Medicine names

A missing brand means a missing warning. Please add the brands you see in your clinic. "Not checked" brands were written from general knowledge and nobody has looked them up.

| Medicine | Group | Brands seen on a medicine listing | Brands not checked |
|---|---|---|---|
''');
  for (final m in kRuleMedicines) {
    b.writeln(
      '| ${m.name} | ${_cell([for (final g in m.groups) g.label])} '
      '| ${_names(m.listed)} | ${_names(m.unlisted)} |',
    );
  }
  b.write('''

Combined tablets read as two medicines: ${_names([for (final e in kCombined.entries) '${e.key} (${e.value.map((m) => m.name).join(' with ')})'])}. Also any clopidogrel brand ending in -A, -AS, -AP or -ASP, and any statin ending in -ASP, -CV or Gold.

### Known, with no warning

The app says nothing about these. Please strike out any that should warn. Brands are in brackets, and none of them has been looked up.

${_names([for (final m in kOtherMedicines) m.unlisted.isEmpty ? m.name : '${m.name} (${_cell(m.unlisted)})'])}.

## 4. Questions for the dentist

1. **These medicines give no warning today. Should any?** ${_names([for (final m in kAskReviewer) m.name])}. The Scottish guidance lists several of them as raising the bleeding risk, and long-term steroids matter before surgery.
2. **Root canal treatment** gives no blood thinner warning. The Scottish guidance lists it with simple extractions, as likely to bleed but low risk. Should it warn?
3. **Fillings and crowns** give no antibiotic cover check for artificial valves. Is that right when the gum is moved?
4. **High blood pressure, asthma, epilepsy, thyroid disease and HIV** are asked about but have no rule. Should any have one?
5. **INR of 4**, and the 24 and 72 hour limits, are from Scotland. Do they hold for your patients?
6. **Ornidazole and tinidazole** are treated like metronidazole with warfarin. The guidance names only metronidazole.

## Sources

''');
  for (final x in RuleSource.values) {
    b.writeln(
      '- **${x.code}**: ${x.label}${x.link.isEmpty ? '' : ' ${x.link}'}',
    );
  }
  final body = b.toString();
  return '''
# Dental safety rules to review

These are all the fixed rules the app will use to warn before a procedure and beside a prescription. **No dentist has checked them yet, and nothing in the app shows them.** A dentist must go through this page, change what is wrong and sign it first.

This page is made from the code. Do not edit it: note what is wrong, and the rule is changed in the app.

Rules code: **${_codeOf(body)}**. It changes when any rule changes, and a signature counts only for the code it was given to.

$body''';
}

const _pageProcedures = [
  'Dental Consultation',
  'Scaling & Polishing (Full Mouth)',
  'Deep Cleaning (Scaling & Root Planing)',
  'Composite Restoration',
  'Root Canal Treatment',
  'Porcelain Fused to Metal (PFM) Crown',
  'Simple Tooth Extraction',
  'Surgical / Disimpaction Extraction',
  'Single Dental Implant',
  'Implant crown',
  'Gum Graft',
  'Gum Flap Surgery',
  'Biopsy',
  'Incision and drainage',
  'Intraoral Periapical X-Ray (IOPA)',
  'Panoramic Radiograph (OPG)',
  'Braces (Upper & Lower)',
  'Clear Aligners (Upper & Lower)',
];

Map<String, dynamic> _data({
  List<String>? meds,
  List<String>? allergic,
  List<String> has = const [],
  String notes = '',
}) => {
  'systemic': has,
  'noConditions': has.isEmpty,
  'medications': [
    for (final m in meds ?? const <String>[])
      {'name': m, 'dose': '', 'frequency': ''},
  ],
  'noMedicines': meds != null && meds.isEmpty,
  'allergies': [
    for (final a in allergic ?? const <String>[]) {'to': a, 'reaction': ''},
  ],
  'nka': allergic != null && allergic.isEmpty,
  'notesText': notes,
};

/// Everything asked; nothing found unless given.
SafetyHistory _h({
  List<String> meds = const [],
  List<String> allergic = const [],
  List<String> has = const [],
  String notes = '',
}) => SafetyHistory.of(
  _data(meds: meds, allergic: allergic, has: has, notes: notes),
);

List<String> _ids(SafetyCheck c) => [for (final x in c.concerns) x.rule];

SafetyCheck _for(SafetyHistory h, String procedure, {int teeth = 1}) =>
    procedureCheck(h, [PlannedProcedure(procedure, teeth: teeth)]);

/// Made-up patients, written with the code. The 50 that decide a release are
/// for the dentist to write, and go in the same shape.
final _patients =
    <(String, List<String>, List<String>, List<String>, String, Set<String>)>[
      // What they are, medicines, conditions, allergies, procedure, rules.
      ('healthy', [], [], [], 'Simple Tooth Extraction', {}),
      (
        'sugar only',
        ['Metformin 500'],
        ['Diabetes'],
        [],
        'Dental Consultation',
        {},
      ),
      (
        'sugar',
        ['Glycomet GP 1'],
        ['Diabetes'],
        [],
        'Extraction',
        {'diabetes'},
      ),
      (
        'sugar, filling',
        ['Glycomet'],
        ['Diabetes'],
        [],
        'Composite Restoration',
        {},
      ),
      ('warfarin', ['Warf 5'], [], [], 'Extraction', {'warfarin'}),
      ('warfarin, filling', ['Warf 5'], [], [], 'Composite Restoration', {}),
      (
        'Acitrom',
        ['Tab Acitrom 2mg HS'],
        [],
        [],
        'Single Dental Implant',
        {'warfarin'},
      ),
      ('misspelt', ['Acitrum 2'], [], [], 'Extraction', {'warfarin'}),
      (
        'Eliquis, one tooth',
        ['Eliquis 5'],
        [],
        [],
        'Simple Tooth Extraction',
        {'doac'},
      ),
      (
        'Eliquis, implant',
        ['Eliquis 5'],
        [],
        [],
        'Single Dental Implant',
        {'doac-surgery'},
      ),
      (
        'Xarelto, deep clean',
        ['Xarelto 20'],
        [],
        [],
        'Deep Cleaning',
        {'doac'},
      ),
      ('Pradaxa, polish', ['Pradaxa 110'], [], [], 'Scaling & Polishing', {}),
      ('Ecosprin', ['Ecosprin 75'], [], [], 'Extraction', {'antiplatelet'}),
      ('two in one', ['Clopitab-A 75'], [], [], 'Extraction', {'antiplatelet'}),
      (
        'hidden in a statin',
        ['Rosuvas Gold 10'],
        [],
        [],
        'Extraction',
        {'antiplatelet'},
      ),
      (
        'warfarin and aspirin',
        ['Warf 3', 'Ecosprin 75'],
        [],
        [],
        'Extraction',
        {'warfarin', 'thinners-together', 'antiplatelet'},
      ),
      ('Clexane', ['Clexane 60'], [], [], 'Biopsy', {'heparin'}),
      (
        'a blood thinner',
        ['blood thinner'],
        [],
        [],
        'Extraction',
        {'thinner-unnamed'},
      ),
      ('stent, no thinner', [], ['Heart disease'], [], 'Extraction', {'heart'}),
      (
        'stent, on one',
        ['Brilinta 90'],
        ['Heart disease'],
        [],
        'Extraction',
        {'antiplatelet'},
      ),
      ('stroke', [], ['Stroke'], [], 'Gum Flap Surgery', {'stroke'}),
      (
        'Osteofos',
        ['Osteofos 70 weekly'],
        ['Osteoporosis'],
        [],
        'Extraction',
        {'jaw'},
      ),
      (
        'Osteofos, RCT',
        ['Osteofos 70'],
        ['Osteoporosis'],
        [],
        'Root Canal Treatment',
        {},
      ),
      (
        'yearly drip',
        ['Zoledronic acid yearly'],
        [],
        [],
        'Single Dental Implant',
        {'jaw'},
      ),
      ('Prolia', ['Inj Prolia 60mg'], [], [], 'Extraction', {'jaw'}),
      ('weak bones', [], ['Osteoporosis'], [], 'Extraction', {'bones'}),
      (
        'radiotherapy',
        [],
        ['Radiotherapy to head or neck'],
        [],
        'Extraction',
        {'radiotherapy'},
      ),
      (
        'radiotherapy, clean',
        [],
        ['Radiotherapy to head or neck'],
        [],
        'Scaling',
        {},
      ),
      (
        'cancer',
        [],
        ['Cancer / radiotherapy'],
        [],
        'Surgical extraction',
        {'cancer'},
      ),
      (
        'valve, clean',
        [],
        ['Artificial heart valve or past heart infection'],
        [],
        'Scaling & Polishing',
        {'valve'},
      ),
      (
        'valve, RCT',
        [],
        ['Artificial heart valve or past heart infection'],
        [],
        'RCT',
        {'valve'},
      ),
      (
        'valve, braces',
        [],
        ['Artificial heart valve or past heart infection'],
        [],
        'Braces',
        {},
      ),
      (
        'valve and warfarin',
        ['Warf 5'],
        ['Artificial heart valve or past heart infection'],
        [],
        'Extraction',
        {'warfarin', 'valve'},
      ),
      ('pregnant, X-ray', [], ['Pregnancy'], [], 'IOPA', {'pregnancy'}),
      ('pregnant, talk', [], ['Pregnancy'], [], 'Consultation', {}),
      ('pregnant, filling', [], ['Pregnancy'], [], 'Filling', {'pregnancy'}),
      (
        'bleeds',
        [],
        ['Bleeding disorder'],
        [],
        'Extraction',
        {'bleeding-disorder'},
      ),
      ('kidneys', [], ['Kidney disease'], [], 'Extraction', {'kidney'}),
      ('hepatitis', [], ['Hepatitis'], [], 'Gum Graft', {'liver'}),
      (
        'LA allergy',
        [],
        [],
        ['Lignocaine'],
        'Filling',
        {'anaesthetic-allergy'},
      ),
      ('LA allergy, polish', [], [], ['Lignocaine'], 'Polishing', {}),
      ('latex', [], [], ['Latex'], 'Dental Consultation', {'latex-allergy'}),
      ('dust', [], [], ['Dust'], 'Extraction', {}),
      (
        'pressure',
        ['Telma-H 40', 'Amlong 5'],
        ['Hypertension'],
        [],
        'Extraction',
        {},
      ),
      ('thyroid', ['Thyronorm 50'], ['Thyroid'], [], 'Extraction', {}),
      ('unknown procedure', ['Warf 5'], [], [], 'Zumba lift', {'warfarin'}),
      (
        'two procedures',
        ['Ecosprin'],
        [],
        [],
        'Extraction and denture',
        {'antiplatelet'},
      ),
      ('aftercare', ['Warf 5'], [], [], 'Extraction follow-up', {}),
      ('crown on an implant', ['Osteofos'], [], [], 'Implant crown', {}),
      ('many at once', ['Apigat 5'], [], [], 'Extraction of 5 teeth', {'doac'}),
    ];

void main() {
  group('medicine names', () {
    test('no name is given to two medicines', () {
      final seen = <String, String>{};
      for (final m in [
        ...kRuleMedicines,
        ...kOtherMedicines,
        ...kAskReviewer,
      ]) {
        for (final n in m.allNames) {
          final key = medicineWords(n).join(' ');
          expect(seen[key], isNull, reason: '$n: ${m.name}');
          seen[key] = m.name;
        }
      }
    });

    test('every name in the list is read as itself', () {
      for (final m in [
        ...kRuleMedicines,
        ...kOtherMedicines,
        ...kAskReviewer,
      ]) {
        for (final n in m.allNames) {
          for (final typed in [n, 'Tab. ${n.toUpperCase()} 10 mg OD']) {
            final r = readMedicine(typed);
            expect(r.unread, isEmpty, reason: typed);
            expect(r.found.first.medicine.name, m.name, reason: typed);
            expect(r.found.first.guessed, isFalse, reason: typed);
          }
        }
      }
    });

    test('combined tablets give both', () {
      for (final typed in [
        'Clopitab-A 75',
        'Deplatt A 150',
        'Ecosprin-C',
        'Clodrel Plus',
        'Rosuvas Gold 10',
        'Plagril-A',
      ]) {
        final names = [
          for (final f in readMedicine(typed).found) f.medicine.name,
        ];
        expect(names, contains('aspirin'), reason: typed);
        expect(names, contains('clopidogrel'), reason: typed);
      }
      expect(
        [for (final f in readMedicine('Atorva ASP 75').found) f.medicine.name],
        ['atorvastatin', 'aspirin'],
      );
      expect(
        [for (final f in readMedicine('Rosuvas CV 10').found) f.medicine.name],
        ['rosuvastatin', 'clopidogrel'],
      );
    });

    test('a misspelling is read, and says so', () {
      for (final (typed, name) in [
        ('Warferin 5', 'warfarin'),
        ('Ecospirin 75', 'aspirin'),
        ('Clopidogral', 'clopidogrel'),
        ('Rivaroxiban', 'rivaroxaban'),
        ('Alendronat', 'alendronate'),
        ('Zoldronic acid', 'zoledronic acid'),
      ]) {
        final f = readMedicine(typed).found.single;
        expect(f.medicine.name, name, reason: typed);
        expect(f.guessed, isTrue, reason: typed);
        expect(f.text, contains('please check'));
      }
    });

    test('a misspelt medicine with no rule is not waved through', () {
      expect(readMedicine('Metformn 500').unread, ['Metformn 500']);
      expect(readMedicine('Amlodipin').unread, ['Amlodipin']);
    });

    test('a name it does not know comes back, whatever the script', () {
      for (final t in [
        'Xyz 10',
        'BP tablet',
        'इकोस्प्रिन',
        '500 mg',
        'Clouds',
      ]) {
        expect(readMedicine(t).unread, [t]);
      }
      final part = readMedicine('Telma Zork 40');
      expect(part.found.single.medicine.name, 'telmisartan');
      expect(part.unread.single, contains('zork'));
    });

    test('a scanned prescription offers the lines it knows', () {
      final found = medicinesInScan('''
Dr A. K. Rao, MD
12 Clinic Road, Pune 411001
Name: Asha Rao   Age 61
1) Tab. Ecosprin 75 mg   0-1-0
2) Tab Warferin 2mg HS
3. Glycomet GP 1  BD
4) Tab Zorkium 10 OD
Review after 1 month''');
      expect(
        [for (final f in found) f.medicine.name],
        ['aspirin', 'warfarin', 'metformin'],
      );
      expect(found[1].guessed, isTrue);
      expect(found[0].typed, 'Tab. Ecosprin 75 mg   0-1-0');
    });

    test('"blood thinner" beside a name adds nothing', () {
      expect(
        readMedicine('Ecosprin (blood thinner)').found.single.medicine.name,
        'aspirin',
      );
    });
  });

  group('history', () {
    test('nothing recorded is not the same as none', () {
      final c = _for(SafetyHistory.of(null), 'Extraction');
      expect(c.concerns, isEmpty);
      expect(c.lines, [
        'Medicines not asked yet',
        'Medical conditions not asked yet',
        'Allergies not asked yet',
      ]);
    });

    test('an old record with blanks still shows as not asked', () {
      final h = SafetyHistory.of(const {
        'systemic': ['Diabetes'],
        'medications': [],
        'allergies': [],
        'nka': false,
      });
      expect(h.conditionsAsked, isTrue);
      expect(h.medicinesAsked, isFalse);
      expect(h.allergiesAsked, isFalse);
      expect(h.conditions.keys, [Condition.diabetes]);
    });

    test('"nil" is an answer', () {
      final h = SafetyHistory.of(
        _data(meds: ['Nil'], allergic: ['No known allergies']),
      );
      expect(h.medicinesAsked, isTrue);
      expect(h.allergiesAsked, isTrue);
      expect(h.unreadMedicines, isEmpty);
      expect(h.unreadAllergies, isEmpty);
    });

    test('lists written in the notes on a phone count', () {
      final h = SafetyHistory.of(const {
        'notesText':
            'Previous problems:\nConditions: Diabetes, Hypertension\n'
            'Allergies: Penicillin (rash), Sulfa\n'
            'Medicines: Metformin 500 mg twice a day, Warf 5 mg, Zork',
      });
      expect(h.medicinesAsked, isTrue);
      expect(h.allergiesAsked, isTrue);
      expect(h.conditionsAsked, isTrue);
      expect(
        [for (final m in h.medicines) m.medicine.name],
        ['metformin', 'warfarin'],
      );
      expect(h.unreadMedicines, ['Zork']);
      expect(
        [for (final a in h.allergies) a.medicine.name],
        ['penicillin', 'sulfamethoxazole'],
      );
      expect(h.conditions.keys, contains(Condition.diabetes));
    });

    test('a mention in the notes warns, but does not count as asked', () {
      final h = SafetyHistory.of(const {
        'notesText': 'Pain lower left. Had angioplasty in 2021, on Ecosprin.',
      });
      expect(h.medicines.single.medicine.name, 'aspirin');
      expect(h.conditions.keys, [Condition.heart]);
      expect(h.medicinesAsked, isFalse);
      expect(
        _for(h, 'Extraction').lines.first,
        startsWith('aspirin in the notes: Expect longer bleeding'),
      );
    });

    test('denials, relatives and dental words are left alone', () {
      for (final n in [
        'No diabetes. Not on warfarin or any blood thinner.',
        'Mother had cancer, father had a stroke.',
        'Denies pregnancy',
        'CAD/CAM crown planned with a surgical stent',
        'Class II caries, ASA II',
        'No known allergies',
      ]) {
        final h = _h(notes: n);
        expect(h.medicines, isEmpty, reason: n);
        expect(h.conditions, isEmpty, reason: n);
        expect(h.allergies, isEmpty, reason: n);
      }
    });

    test('a denial covers only what follows it', () {
      final h = _h(notes: 'On warfarin, no diabetes');
      expect(h.medicines.single.medicine.name, 'warfarin');
      expect(h.conditions, isEmpty);
    });

    test('an allergy in the notes is not a medicine they take', () {
      final h = _h(notes: 'Allergic to aspirin, takes warfarin');
      expect(h.allergies.single.medicine.name, 'aspirin');
      expect(h.medicines.single.medicine.name, 'warfarin');
    });
  });

  group('procedures', () {
    test('surgery hides behind no other word', () {
      for (final p in [
        'Extraction after consultation',
        'Extraction (after consultation)',
        'X-ray guided implant',
        'Implant surgery with immediate loading',
        'Consultation and extraction',
        'Orthodontic extraction',
        'Implant + crown',
        'Tooth removal',
        'Mini screw placement',
        'Crown lengthening',
      ]) {
        expect(touchesOf(p), contains(Touch.bleeds), reason: p);
        expect(touchesOf(p), contains(Touch.bone), reason: p);
      }
    });

    test('a visit about it is not it', () {
      for (final p in [
        'Extraction follow-up',
        'Implant review',
        'Review of extraction',
        'Suture removal',
        'Crown removal',
        'Post-op check',
      ]) {
        expect(touchesOf(p), isEmpty, reason: p);
      }
    });

    test('more than three teeth is surgery', () {
      expect(touchesOf('Extraction', teeth: 3), isNot(contains(Touch.surgery)));
      expect(touchesOf('Extraction', teeth: 4), contains(Touch.surgery));
      final c = _for(_h(meds: ['Eliquis']), 'Extraction', teeth: 4);
      expect(_ids(c), ['doac-surgery']);
    });

    test('an unknown one gets every check, and says so', () {
      expect(touchesOf('Zumba lift'), isNull);
      expect(touchesOf('Filling and zumba'), isNull);
      final c = _for(_h(meds: ['Osteofos']), 'Zumba lift');
      expect(_ids(c), ['jaw']);
      expect(c.unread.single, contains('Zumba lift'));
      expect(_ids(procedureCheck(_h(meds: ['Osteofos']), const [])), ['jaw']);
    });
  });

  group('before a procedure', () {
    test('made-up patients give what is expected', () {
      expect(_patients, hasLength(50));
      for (final (who, meds, has, allergic, procedure, rules) in _patients) {
        final c = _for(_h(meds: meds, has: has, allergic: allergic), procedure);
        expect(_ids(c).toSet(), rules, reason: who);
        expect(
          c.unread,
          who == 'unknown procedure' ? hasLength(1) : isEmpty,
          reason: who,
        );
        expect(c.notAsked, isEmpty, reason: who);
      }
    });

    test('the line names the medicine and its reason', () {
      final c = _for(_h(meds: ['Warf 5']), 'Extraction').concerns.single;
      expect(c.level, CheckLevel.before);
      expect(c.text, startsWith('Warf 5 (warfarin): Check a recent INR'));
    });

    test('the pressing ones come first', () {
      final c = _for(
        _h(meds: ['Ecosprin', 'Warf 5'], has: ['Diabetes']),
        'Extraction',
      );
      expect([for (final x in c.concerns) x.level.index], [0, 0, 1, 1]);
    });

    test('cover for a valve minds a penicillin allergy', () {
      final c = _for(
        _h(
          has: ['Artificial heart valve or past heart infection'],
          allergic: ['Penicillin'],
        ),
        'Extraction',
      );
      expect(c.concerns.single.says, contains('not amoxicillin'));
    });

    test('names it cannot read stand beside the rest', () {
      final c = _for(
        _h(meds: ['Zork 10', 'Warf 5'], allergic: ['Blorp']),
        'Extraction',
      );
      expect(_ids(c), ['warfarin']);
      expect(c.unread, [
        'Not recognised, please check: Zork 10',
        'Not recognised, please check: allergy to Blorp',
      ]);
    });

    test('it never says all is well', () {
      expect(_for(_h(), 'Extraction').lines, ['Nothing noted']);
      final said = [
        for (final r in kProcedureRules) r.says,
        for (final r in kPrescriptionRules) r.says,
        kSameAllergy.says,
        kPenicillinCephalosporin.says,
        kPregnantPrescription.says,
      ];
      for (final s in said) {
        expect(
          RegExp(r'\b(safe|clear|no problem)\b|—').hasMatch(s),
          isFalse,
          reason: s,
        );
        expect(s.endsWith('.'), isTrue, reason: s);
      }
    });
  });

  group('prescription', () {
    List<String> rx(SafetyHistory h, String given) =>
        _ids(prescriptionCheck(h, [given]));

    test('allergy to the family', () {
      final h = _h(allergic: ['Penicillin']);
      expect(rx(h, 'Augmentin 625'), ['allergy']);
      expect(rx(h, 'Amoxicillin 500'), ['allergy']);
      expect(rx(h, 'Cefixime 200'), ['penicillin-cephalosporin']);
      expect(rx(h, 'Azithromycin 500'), isEmpty);
      expect(rx(_h(allergic: ['Brufen']), 'Zerodol-P'), ['allergy']);
      expect(rx(_h(allergic: ['Aspirin']), 'Combiflam'), ['allergy']);
    });

    test('warfarin', () {
      final h = _h(meds: ['Warf 5']);
      expect(rx(h, 'Metrogyl 400'), ['warfarin-metronidazole']);
      expect(rx(h, 'Miconazole gel'), ['warfarin-azole']);
      expect(rx(h, 'Amoxicillin'), ['warfarin-antibiotic']);
      expect(rx(h, 'Ketorol DT'), ['thinner-painkiller']);
      expect(rx(h, 'Dolo 650'), isEmpty);
    });

    test('the other blood thinners', () {
      expect(rx(_h(meds: ['Eliquis']), 'Ibuprofen'), ['thinner-painkiller']);
      expect(rx(_h(meds: ['Eliquis']), 'Azithral 500'), ['doac-macrolide']);
      expect(rx(_h(meds: ['Eliquis']), 'Tegretol'), ['thinner-carbamazepine']);
      expect(rx(_h(meds: ['Clopilet']), 'Omez 20'), ['clopidogrel-weaker']);
      expect(rx(_h(meds: ['Clopilet']), 'Azithral'), isEmpty);
      expect(rx(_h(meds: ['Clopilet']), 'Tegretol'), isEmpty);
      expect(rx(_h(meds: ['Ecosprin']), 'Omez 20'), isEmpty);
      expect(rx(_h(meds: ['Brilinta']), 'Clarithromycin'), [
        'ticagrelor-macrolide',
      ]);
      expect(rx(_h(meds: ['Brilinta']), 'Tegretol'), ['thinner-carbamazepine']);
    });

    test('pregnancy, and a name it cannot read', () {
      final c = prescriptionCheck(_h(has: ['Pregnancy']), ['Zork', 'Dolo 650']);
      expect(_ids(c), ['pregnant-prescription']);
      expect(c.unread, ['Not recognised, please check: Zork']);
    });
  });

  test('every rule can speak, and has a name of its own', () {
    final ids = [
      for (final r in kProcedureRules) r.id,
      for (final r in kPrescriptionRules) r.id,
    ];
    expect(ids.toSet(), hasLength(ids.length));
    final spoken = {for (final p in _patients) ...p.$6};
    expect({for (final r in kProcedureRules) r.id}.difference(spoken), isEmpty);
  });

  // Written from the code, so the dentist reads what the app does. After a
  // change: flutter test test/features/dental/procedure_safety_test.dart
  // --dart-define=WRITE_RULES=true
  test('the review page lists the rules as they are', () {
    final f = File('docs/dental_safety_rules.md');
    if (const bool.fromEnvironment('WRITE_RULES')) {
      f.writeAsStringSync(_rulesPage());
    }
    final page = f.readAsStringSync().replaceAll('\r\n', '\n');
    expect(page, _rulesPage());
    // A signature counts only for the rules it was given to.
    final approval = kDentalRulesApproval;
    if (approval != null) {
      expect(page, contains('Rules code: **${approval.code}**'));
    }
  });
}
