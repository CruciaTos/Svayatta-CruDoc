import 'dart:convert';
import 'dart:io';

import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/refer_level.dart';
import 'package:flutter_test/flutter_test.dart';

/// The code printed on the review page: any change to the page changes it.
String _codeOf(String page) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(page)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0').toUpperCase();
}

String _labels(Iterable<String> ids) =>
    [for (final id in ids) physioFlagById(id)!.label].join(' **with** ');

/// The page the physiotherapist and the doctor sign, written from the rules.
String _rulesPage() {
  final b = StringBuffer('''
## How it works

- The physiotherapist answers each question Yes or No. The app adds up the Yes answers with the rules below.
- The most urgent rule that fits is shown first.
- It never says there are no red flags. With no Yes it says "Nothing noted", or how many questions were not asked.
- Until this page is signed, any Yes shows one message: "Red flag: refer before treating".

## 1. The rules

"Plan" is from the plan of 26 December 2026. "Added" came up while building and was not in that plan. The sources are at the end.

| No. | Patient says yes to | What the app says | Reason shown | Refer within | From | Source |
|---|---|---|---|---|---|---|
''');
  var n = 0;
  for (final r in kReferRules) {
    b.writeln(
      '| ${++n} | ${_labels(r.flags)}${r.spineOnly ? ', with neck or back pain (or if nobody has said where the pain is)' : ''} '
      '| ${r.level.label} | ${r.says} '
      '| ${r.level == ReferLevel.emergency ? 'Now' : r.within ?? 'Doctor to set'} '
      '| ${r.planned ? 'Plan' : 'Added'} | ${r.source.code} |',
    );
  }
  b
    ..writeln(
      '| ${++n} | Any two or more from part 2 | ${ReferLevel.soon.label} | ${kNotesTogether.says} '
      '| ${kNotesTogether.within ?? 'Doctor to set'} | Plan | ${ReferSource.taught.code} |',
    )
    ..write('''

## 2. Notes

One of these alone shows "${ReferLevel.note.label}" and no alarm. **Today each of them shows "refer before treating", so signing this makes them milder.**

| No. | Patient says yes to | Reason shown | From |
|---|---|---|---|
''');
  for (final e in kReferNotes.entries) {
    b.writeln(
      '| ${++n} | ${physioFlagById(e.key)!.label}${e.key == 'fever-infection' ? ', with no neck or back pain' : ''} | ${e.value} '
      '| ${kPlannedNotes.contains(e.key) ? 'Plan' : 'Added'} |',
    );
  }
  b.write('''

## 3. All the red flag questions

"New" questions were added with these rules and are asked as soon as the update is out, signed or not.

| Question | Help shown under it | New |
|---|---|---|
''');
  for (final f in physioFlagsOf(FlagKind.red)) {
    b.writeln(
      '| ${f.label} | ${f.why} | ${_new.contains(f.id) ? 'New' : ''} |',
    );
  }
  b.write('''

## 4. Questions for the physiotherapist and the doctor

1. **How soon** is "refer before treating"? Please write a time for each rule marked "Doctor to set".
2. **Unexplained weight loss** and **unexplained falls** are only a note on their own. Is that right?
3. **Fever with a hot, swollen joint** can be a joint infection. The app does not ask about the joint. Should it?
4. **Symptoms down both legs** alone is "refer before treating", with a line to send new ones to hospital. The English pathway sends new pain down both legs to hospital. Should this rule do the same?
5. **Changes in sexual function** are a sign of pressed nerves at the base of the spine and are not asked. Should they be?
6. **One calf swollen, warm or painful**: should the app also mark massage and exercise of that leg "Do not use", as it does for a known clot?
7. Is any question missing for your patients, such as past **tuberculosis**?

## Sources

''');
  for (final s in ReferSource.values) {
    b.writeln(
      '- **${s.code}**: ${s.label}${s.link.isEmpty ? '' : ' ${s.link}'}',
    );
  }
  final body = b.toString();
  return '''
# Physio referral rules to review

These are the fixed rules that decide how urgently the app says a physiotherapy patient should be sent on. **No physiotherapist or doctor has checked them yet, and the app does not use them.** It only asks the three new questions in part 3. Both must go through this page, change what is wrong and sign it first.

This page is made from the code. Do not edit it: note what is wrong, and the rule is changed in the app.

Rules code: **${_codeOf(body)}**. It changes when any rule changes, and a signature counts only for the code it was given to.

$body''';
}

const _new = {'chest-pain', 'breathless', 'calf-swelling'};

ReferAdvice _of(Set<String> present, {bool? spine, Set<String>? asked}) =>
    referAdvice(
      present: present,
      asked: asked ?? {for (final f in kPhysioFlags) f.id},
      spinePain: spine,
    );

void main() {
  const emergency = ReferLevel.emergency,
      soon = ReferLevel.soon,
      note = ReferLevel.note;

  test('every red flag has a rule or a note, and every rule a flag', () {
    final red = {for (final f in physioFlagsOf(FlagKind.red)) f.id};
    expect({for (final r in kReferRules) ...r.flags, ...kReferNotes.keys}, red);
    for (final id in red) {
      expect(_of({id}).level, isNotNull, reason: id);
    }
    expect(red.containsAll(kPlannedNotes), isTrue);
    final ids = [for (final r in kReferRules) r.id];
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('the most urgent rules come first', () {
    final order = [for (final r in kReferRules) r.level.index];
    expect(order, [...order]..sort((a, b) => b.compareTo(a)));
  });

  test('what each answer adds up to', () {
    final cases = <(Set<String>, bool?, ReferLevel?)>[
      ({}, null, null),
      ({'bladder-bowel'}, null, emergency),
      ({'saddle-anaesthesia'}, false, emergency),
      ({'breathless'}, null, emergency),
      ({'chest-pain', 'breathless'}, null, emergency),
      ({'calf-swelling', 'breathless'}, null, emergency),
      ({'bilateral-leg', 'progressive-weakness'}, null, emergency),
      ({'trauma', 'bladder-bowel'}, null, emergency),
      ({'chest-pain'}, null, soon),
      ({'progressive-weakness'}, null, soon),
      ({'bilateral-leg'}, null, soon),
      ({'calf-swelling'}, null, soon),
      ({'trauma'}, null, soon),
      ({'fever-infection'}, true, soon),
      ({'fever-infection'}, null, soon),
      ({'fever-infection'}, false, note),
      ({'cancer-history'}, null, note),
      ({'steroid-use'}, null, note),
      ({'night-pain'}, null, note),
      ({'weight-loss'}, null, note),
      ({'unexplained-falls'}, null, note),
      ({'cancer-history', 'night-pain'}, null, soon),
      ({'steroid-use', 'unexplained-falls'}, null, soon),
      ({'fever-infection', 'weight-loss'}, false, soon),
      ({'cancer-history', 'trauma'}, null, soon),
    ];
    for (final (flags, spine, level) in cases) {
      expect(
        _of(flags, spine: spine).level,
        level,
        reason: '$flags, spine $spine',
      );
    }
  });

  test('adding a flag never makes it milder', () {
    final red = [for (final f in physioFlagsOf(FlagKind.red)) f.id];
    for (final spine in [true, false, null]) {
      for (final a in red) {
        for (final b in red) {
          final one = _of({a}, spine: spine).level!.index;
          final two = _of({a, b}, spine: spine).level!.index;
          expect(two >= one, isTrue, reason: '$a then $b, spine $spine');
        }
      }
    }
  });

  test('every flag that is present is named in some reason', () {
    final red = {for (final f in physioFlagsOf(FlagKind.red)) f.id};
    final named = {
      for (final r in _of(red).reasons)
        for (final f in r.flags) f.id,
    };
    expect(named, red);
  });

  test('a joined rule says it once', () {
    final a = _of({'chest-pain', 'breathless'});
    expect([for (final r in a.reasons) r.rule], ['chest-breathless']);
    expect(a.reasons.single.found, contains('Chest pain'));
    expect(a.reasons.single.found, contains('breathlessness'));
  });

  test('silence never looks like an all-clear', () {
    final none = referAdvice(present: const {}, asked: const {});
    final red = physioFlagsOf(FlagKind.red).length;
    expect(none.title, '$red safety questions not asked yet');
    final oneLeft = {for (final f in kPhysioFlags) f.id}..remove('trauma');
    expect(_of({}, asked: oneLeft).title, '1 safety question not asked yet');
    expect(_of({}).title, 'Nothing noted');
    final said = [
      for (final r in kReferRules) r.says,
      ...kReferNotes.values,
      kNotesTogether.says,
    ];
    for (final s in said) {
      expect(
        RegExp(r'\b(safe|no red flags?)\b|—', caseSensitive: false).hasMatch(s),
        isFalse,
        reason: s,
      );
      expect(s.endsWith('.'), isTrue, reason: s);
    }
  });

  // Written from the code, so the reviewers read what the app does. After a
  // change: flutter test test/features/physio_refer_test.dart
  // --dart-define=WRITE_RULES=true
  test('the review page lists the rules as they are', () {
    final f = File('docs/physio_refer_rules.md');
    if (const bool.fromEnvironment('WRITE_RULES')) {
      f.writeAsStringSync(_rulesPage());
    }
    final page = f.readAsStringSync().replaceAll('\r\n', '\n');
    expect(page, _rulesPage());
    // A signature counts only for the rules it was given to, and only with
    // the doctor's time limits filled in.
    final approval = kReferRulesApproval;
    if (approval != null) {
      expect(page, contains('Rules code: **${approval.code}**'));
      expect(kNotesTogether.within, isNotNull);
      for (final r in kReferRules) {
        if (r.level == soon) expect(r.within, isNotNull, reason: r.id);
      }
    }
  });
}
