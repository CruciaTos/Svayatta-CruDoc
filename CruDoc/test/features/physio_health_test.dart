import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/modality_catalog.dart';
import 'package:doctor_management_app/features/therapy/data/opinion.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_note_draft.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/special_tests.dart';
import 'package:doctor_management_app/features/therapy/data/treatment_safety.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

class _Repo extends DentalRecordsRepository {
  final rows = <String, DentalRecord>{};
  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async => [
    for (final r in rows.values)
      if (r.patientId == p && r.kind == k) r,
  ];
  @override
  Future<void> save(String d, DentalRecord r) async => rows[r.id] = r;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

/// A finished check: everything not named was asked and is not there.
HealthCheck _check(
  Map<String, List<String>> has, {
  Set<String> notAsked = const {},
  Set<String> flags = const {},
  int age = 40,
  bool man = false,
}) {
  FlagAnswer of(String id) => has.containsKey(id)
      ? FlagAnswer.present
      : notAsked.contains(id)
      ? FlagAnswer.notAsked
      : FlagAnswer.absent;
  return HealthCheck(
    age: age,
    man: man,
    record: DentalRecord.create(
      'p',
      RecKind.physioHealth,
      HealthCheck.toData(
        answers: {for (final h in kHealthItems) h.id: of(h.id)},
        places: {
          for (final e in has.entries)
            e.key: [for (final p in e.value) BodyPlace.parse(p)!],
        },
        medicines: '',
        surgeries: '',
        allergies: '',
        noAllergies: false,
        confirmedAt: DateTime.now(),
      ),
    ),
    screening: screeningOf([
      DentalRecord.create(
        'p',
        RecKind.physioScreening,
        PhysioScreening.toData(
          answers: {
            for (final h in kHealthItems)
              if (h.flag != null) h.flag!: of(h.id),
            for (final f in flags) f: FlagAnswer.present,
          },
          note: '',
        ),
      ),
    ]),
  );
}

SafetyLevel _at(HealthCheck h, String id, String? place) =>
    treatmentSafety(h, id, place == null ? null : BodyPlace.parse(place)).level;

String _rulesPage() {
  const level = {
    SafetyLevel.avoid: 'Do not use',
    SafetyLevel.care: 'Take care',
  };
  String cause(String id) => id == 'child'
      ? 'A child'
      : id.startsWith('flag:')
      ? 'Red flag: ${kFlagNames[id.substring(5)]}'
      : healthItemById(id)!.label;
  final b = StringBuffer('''
# Physio rules to review

These are all the fixed rules the app uses to warn about a treatment and to suggest an opinion. They were written from commonly taught contraindications and tests, and **no physiotherapist has checked them yet**. A qualified physiotherapist must go through this page before a clinic relies on it.

This page is made from the code. Do not edit it: note what is wrong, and the rule is changed in the app.

## When a treatment is not safe

The strictest rule that applies wins. The app never says "safe": with nothing against it, it says "No known problem", and until the questions are asked, "Not checked yet". Where a problem has a place (such as a metal plate in the right knee), "there" is that place and "elsewhere" is the rest of the body. The physiotherapist can still give a treatment marked "Do not use", after writing why.

| Problem | Treatments | There, or anywhere | Elsewhere | Only when treating | Why |
|---|---|---|---|---|---|
''');
  for (final r in kSafetyRules) {
    final on = r.on.length == kSafetyTreatments.length
        ? 'All'
        : [
            for (final e in kSafetyTreatments.entries)
              if (r.on.contains(e.key)) e.value,
          ].join(', ');
    b.writeln(
      '| ${cause(r.cause)} | $on | ${level[r.level]} '
      '| ${level[r.elsewhere] ?? (healthItemById(r.cause)?.placed ?? false ? 'Nothing' : '')} '
      '| ${[for (final a in r.areas ?? const <BodyZone>{}) a.label].join(', ')} '
      '| ${r.why} |',
    );
  }
  b.write('''

## What the findings could fit

A finding adds its points; a test done and negative takes one away. A pattern is shown from 3 points, at most three at a time, and those with an examination finding come first. It is never saved as a diagnosis: the physiotherapist writes the opinion.

| Could fit | Where | Speaks for it (points) | Refer |
|---|---|---|---|
''');
  for (final p in kOpinionPatterns) {
    b.writeln(
      '| ${p.name} | ${[for (final z in p.zones) z.label].join(', ')} '
      '| ${[for (final c in p.clues) '${c.text} (${c.weight})'].join('; ')} '
      '| ${p.refer ?? ''} |',
    );
  }
  b.write('''

## What a posture photo points out

The physiotherapist checks every point before saving, and nothing is measured from a point that is only a guess. A photo shows how someone stood at that moment. In the table above it adds one point at most to a pattern, and not seeing something is never counted against one.

| Measured | Photo | From | Pointed out |
|---|---|---|---|
''');
  for (final k in PostureMeasureKind.values) {
    b.writeln('| ${k.label} | ${k.views} | ${k.from} | ${k.rule} |');
  }
  return b.toString();
}

void main() {
  const avoid = SafetyLevel.avoid,
      care = SafetyLevel.care,
      clear = SafetyLevel.clear,
      unknown = SafetyLevel.unknown;

  group('rules', () {
    test('name only things that exist', () {
      final page = File('assets/body_viewer/treats.js').readAsStringSync();
      final onPage = {
        for (final m in RegExp(r"\{id:'(\w+)',g:").allMatches(page)) m[1]!,
      };
      expect(kSafetyTreatments.keys.toSet(), onPage);
      final areas = page.substring(page.indexOf('export const AREAS'));
      expect(kBodyAreas.toSet(), {
        for (final m in RegExp(r"(\w+):\['").allMatches(areas)) m[1]!,
      });
      for (final a in kBodyAreas) {
        expect(BodyZone.ofArea(a), isNotNull, reason: a);
      }
      final flags = {for (final f in kPhysioFlags) f.id};
      for (final r in kSafetyRules) {
        expect(onPage.containsAll(r.on), isTrue, reason: r.cause);
        if (r.cause.startsWith('flag:')) {
          expect(flags, contains(r.cause.substring(5)));
          expect(kFlagNames, contains(r.cause.substring(5)));
        } else if (r.cause != 'child') {
          expect(healthItemById(r.cause), isNotNull, reason: r.cause);
        }
      }
      expect({for (final h in kHealthItems) h.id}.length, kHealthItems.length);
      for (final h in kHealthItems) {
        if (h.flag != null) expect(flags, contains(h.flag));
      }
      for (final m in kModalities) {
        machineSafety(_check({}), m.id, 'R knee');
      }
    });

    test('an implant rules out current everywhere', () {
      final h = _check({'pacemaker': []});
      for (final t in ['tens', 'ift', 'nmes', 'eneedle', 'swd', 'magnet']) {
        expect(_at(h, t, 'foot|L'), avoid, reason: t);
      }
      expect(_at(h, 'us', 'shoulder|L'), avoid);
      expect(_at(h, 'us', 'knee|L'), care);
      expect(_at(h, 'massage', 'knee|L'), clear);
    });

    test('a metal plate counts where it is', () {
      final h = _check({
        'metal': ['knee|R'],
      });
      expect(_at(h, 'swd', 'knee|R'), avoid);
      expect(_at(h, 'swd', 'thigh|R'), care);
      expect(_at(h, 'swd', 'knee|L'), care);
      expect(_at(h, 'us', 'knee|R'), clear);
      // Nobody said where, or where it is being treated.
      expect(_at(_check({'metal': []}), 'swd', 'knee|R'), avoid);
      expect(_at(h, 'swd', null), avoid);
      expect(
        treatmentSafety(h, 'swd', BodyPlace.parse('knee|R')).text,
        'Do not use. Metal implant (knee, right): metal heats up in the '
        'field.',
      );
    });

    test('a clot counts for the whole leg, on its side', () {
      final h = _check({
        'clot': ['calf|L'],
      });
      expect(_at(h, 'massage', 'thigh|L'), avoid);
      expect(_at(h, 'massage', 'calf|R'), clear);
      expect(_at(h, 'massage', 'shoulder|L'), clear);
    });

    test('pregnancy: not over the back and belly, and never for a man', () {
      final h = _check({'pregnant': []});
      expect(_at(h, 'tens', 'lowback'), avoid);
      expect(_at(h, 'tens', 'knee|L'), care);
      expect(_at(h, 'swd', 'foot|L'), avoid);
      expect(_at(_check({'pregnant': []}, man: true), 'swd', 'foot|L'), clear);
    });

    test('red flags stop traction; cancer is answered with them', () {
      expect(
        _at(_check({}, flags: {'bladder-bowel'}), 'traclum', 'lowback'),
        avoid,
      );
      final h = _check({
        'cancer': ['chest'],
      });
      expect(h.record!.data['answers'], isNot(contains('cancer')));
      expect(h.has('cancer'), isTrue);
      expect(_at(h, 'us', 'chest'), avoid);
      expect(_at(h, 'us', 'knee|L'), care);
    });

    test('never asked is not the same as nothing', () {
      final none = HealthCheck();
      for (final t in kSafetyTreatments.keys) {
        expect(_at(none, t, 'knee|R'), unknown, reason: t);
      }
      final h = _check({}, notAsked: {'pacemaker', 'needle-fear'});
      expect(_at(h, 'tens', 'knee|R'), unknown);
      expect(_at(h, 'hot', 'knee|R'), clear);
      // A known problem is still said, with what was not asked.
      final both = _check({'numb': []}, notAsked: {'pacemaker'});
      final s = treatmentSafety(both, 'tens', BodyPlace.parse('knee|R'));
      expect(s.level, avoid);
      expect(s.unasked.single.id, 'pacemaker');
    });

    test('a finished check with nothing in it leaves nothing against', () {
      for (final t in kSafetyTreatments.keys) {
        for (final a in kBodyAreas) {
          final s = treatmentSafety(
            _check({}),
            t,
            BodyPlace.ofTreatment({'area': a, 'side': 'R'}),
          );
          expect(s.level, clear, reason: '$t $a');
        }
      }
    });

    test('the page table says the same as the rules', () {
      final h = _check({
        'metal': ['knee|R'],
        'thinners': [],
      });
      final t = safetyTable(h);
      final i = ((t['at'] as Map)['swd'] as Map)['knee|R'] as int;
      expect((t['texts'] as List)[i][0], 'avoid');
      final j = ((t['at'] as Map)['dry'] as Map)['foot|L'] as int;
      expect((t['texts'] as List)[j][0], 'care');
      expect(t.toString().length, lessThan(60000));
    });

    test('a typed site and a tapped point find their place', () {
      final h = _check({
        'metal': ['knee|R'],
      });
      expect(machineSafety(h, 'swd', 'R knee').level, avoid);
      expect(machineSafety(h, 'swd', 'L knee').level, care);
      expect(machineSafety(h, 'swd', '').level, avoid);
      expect(
        BodyPlace.ofTreatment({'area': '', 'near': 'ham', 'side': 'L'}),
        const BodyPlace(BodyZone.thigh, 'L'),
      );
    });
  });

  test('a reason stays with its treatment, and reaches the note', () async {
    final repo = _Repo();
    final b = BodySessionBook(
      repo: repo,
      doctorId: 'd',
      patientId: 'p',
      clock: DateTime.now,
      machines: SessionMachineLog(repo: repo, doctorId: 'd', patientId: 'p'),
    );
    await b.load();
    final swd = {
      'id': 'swd',
      'name': 'Short wave diathermy',
      'area': 'knee',
      'side': 'R',
      'place': 'Knee',
    };
    final hot = {...swd, 'id': 'hot', 'name': 'Hot pack'};
    b.setTreatments(b.today, [swd], reasons: {treatmentKey(swd): 'Titanium'});
    b.setTreatments(b.today, [swd, hot]);
    expect(b.today.reasons, {treatmentKey(swd): 'Titanium'});
    expect(
      sessionNoteDraft(b.today),
      contains('given against the health check, because: Titanium'),
    );
    await b.saved;
    final log = await repo.forPatient('d', 'p', RecKind.physioModality);
    expect(
      log.singleWhere((r) => r.str('modalityId') == 'swd').str('reason'),
      'Titanium',
    );
    b.setTreatments(b.today, [hot]);
    expect(b.today.reasons, isEmpty);
    await b.saved;
  });

  // Written from the code, so the reviewer reads what the app does. After a
  // change: flutter test test/features/physio_health_test.dart
  // --dart-define=WRITE_RULES=true
  test('the review page lists the rules as they are', () {
    final f = File('docs/physio_safety_rules.md');
    if (const bool.fromEnvironment('WRITE_RULES')) {
      f.writeAsStringSync(_rulesPage());
    }
    expect(f.readAsStringSync().replaceAll('\r\n', '\n'), _rulesPage());
  });

  group('opinion', () {
    final now = DateTime.now();
    DentalRecord test_(String id, String result, String side, [int ago = 0]) =>
        DentalRecord.create(
          'p',
          RecKind.physioTestResult,
          TestResult.toData(testId: id, side: side, result: result, note: ''),
          at: now.subtract(Duration(days: ago)),
        );
    FirstAssessment story(
      List<String> places,
      Map<IntakeQuestion, Set<String>> a,
    ) => FirstAssessment(
      DentalRecord.create(
        'p',
        RecKind.physioIntake,
        FirstAssessment.toData(
          problem: 'x',
          places: [for (final p in places) BodyPlace.parse(p)!],
          answers: a,
          limits: '',
        ),
      ),
    );

    test('patterns name only tests, moves and answers that exist', () {
      for (final p in kOpinionPatterns) {
        for (final c in p.clues) {
          expect(c.text, isNotEmpty);
          if (c is StoryClue) {
            expect(c.question.options.keys, containsAll(c.any), reason: p.id);
          }
          if (c is StiffClue) {
            expect(
              kRomRegions
                  .singleWhere((r) => r.id == c.region)
                  .moves
                  .map((m) => m.name),
              contains(c.move),
            );
          }
          if (c is TestClue) expect(specialTestById(c.id), isNotNull);
          if (c is PostureClue) {
            expect(kPostureFindings, contains(c.finding), reason: p.id);
          }
        }
      }
      expect(
        {for (final p in kOpinionPatterns) p.id}.length,
        kOpinionPatterns.length,
      );
    });

    test('nothing recorded, nothing suggested', () {
      expect(suggestOpinions(CaseFacts(health: _check({}), now: now)), isEmpty);
    });

    test('a torn ligament is found, with why and what is left', () {
      final f = CaseFacts(
        story: story(
          ['knee|R'],
          {
            IntakeQuestion.onset: {'injury'},
            IntakeQuestion.feels: {'giving-way'},
          },
        ),
        health: _check({}, age: 25),
        tests: [test_('lachman', 'positive', 'right')],
        now: now,
      );
      final s = suggestOpinions(f).first;
      expect(s.pattern.id, 'knee-acl');
      expect(s.reasons, 'Lachman test, after an injury, giving way');
      expect(s.toTest.single.id, 'ant_drawer_knee');
      expect(
        suggestOpinions(f, dismissed: {'knee-acl'}).map((e) => e.pattern.id),
        isNot(contains('knee-acl')),
      );
    });

    test('the other knee and an old problem do not count', () {
      CaseFacts f(DentalRecord t) => CaseFacts(
        story: story(['knee|R'], {}),
        health: _check({}),
        tests: [t],
        now: now,
      );
      expect(suggestOpinions(f(test_('lachman', 'positive', 'left'))), isEmpty);
      expect(
        suggestOpinions(f(test_('lachman', 'positive', 'right', 200))),
        isEmpty,
      );
      expect(
        suggestOpinions(f(test_('lachman', 'positive', 'right'))),
        hasLength(1),
      );
    });

    test('the latest result of a test is the one that counts', () {
      final f = CaseFacts(
        story: story(['knee|R'], {}),
        health: _check({}),
        tests: [
          test_('lachman', 'positive', 'right', 9),
          test_('lachman', 'negative', 'right'),
        ],
        now: now,
      );
      expect(f.test('lachman'), isFalse);
    });

    test('the story alone says so', () {
      final s = suggestOpinions(
        CaseFacts(
          story: story(
            ['lowback'],
            {
              IntakeQuestion.timing: {'morning-long'},
              IntakeQuestion.better: {'moving'},
              IntakeQuestion.since: {'chronic'},
            },
          ),
          health: _check({}, age: 28),
          now: now,
        ),
      ).first;
      expect(s.pattern.id, 'back-inflammatory');
      expect(s.strength, 'From the story only');
      expect(s.pattern.refer, isNotNull);
    });

    test('red flags come first', () {
      expect(
        ruleOutFirst(
          CaseFacts(
            health: _check({}, flags: {'night-pain'}),
            now: now,
          ),
        ),
        hasLength(1),
      );
    });
  });
}
