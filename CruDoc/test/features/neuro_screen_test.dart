import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/neuro_screen.dart';
import 'package:doctor_management_app/features/therapy/domain/neuro_screen_models.dart';

/// A neurological screen decides whether a physio treats, monitors or
/// refers. These tests are about the two ways it could do harm: claiming a
/// level it has not earned, and failing to surface a sign that points above
/// the nerve root.
void main() {
  NeuroLevelFinding finding(
    String level, {
    NeuroSide side = NeuroSide.right,
    int? power,
    SensationResult sensation = SensationResult.notTested,
    ReflexResult reflex = ReflexResult.notTested,
  }) => NeuroLevelFinding(
    levelId: level,
    side: side,
    power: power,
    sensation: sensation,
    reflex: reflex,
  );

  NeuroScreen screen(
    List<NeuroLevelFinding> findings, {
    Set<String> signs = const {},
    NeuroRegion region = NeuroRegion.lowerLimb,
    String note = '',
  }) => NeuroScreen.fromRecord(
    DentalRecord.create(
      'p1',
      RecKind.physioNeuroScreen,
      NeuroScreen.toData(
        region: region,
        findings: findings,
        upperMotorSigns: signs,
        note: note,
      ),
      at: DateTime(2026, 11, 26),
    ),
  );

  group('a level is not claimed on one finding', () {
    test('one weak myotome is a finding, not a level', () {
      // The commonest false positive in a patient who is in pain.
      final f = finding('l5', power: 4);
      expect(f.powerReduced, isTrue);
      expect(f.rootSignCount, 1);
      expect(f.hasIsolatedFinding, isTrue);
      expect(f.isInvolved, isFalse);
    });

    test('two abnormal checks at one level is a level', () {
      final f = finding('l5', power: 4, sensation: SensationResult.reduced);
      expect(f.rootSignCount, 2);
      expect(f.isInvolved, isTrue);
    });

    test('all three abnormal is still one level', () {
      final f = finding(
        's1',
        power: 3,
        sensation: SensationResult.absent,
        reflex: ReflexResult.absent,
      );
      expect(f.rootSignCount, 3);
      expect(f.isInvolved, isTrue);
    });

    test('the summary reports a single finding without naming a level', () {
      final s = screen([finding('l5', power: 4)]);
      final line = neuroScreenSummary(s);
      expect(line, '1 single finding, no clear level');
      expect(line, isNot(contains('L5')));
      expect(line.toLowerCase(), isNot(contains('consistent with')));
    });

    test('the summary says consistent with, never a diagnosis', () {
      final s = screen([
        finding('l5', power: 4, sensation: SensationResult.reduced),
      ]);
      expect(neuroScreenSummary(s), 'Consistent with R L5');
      for (final word in [
        'radiculopathy',
        'diagnosis',
        'nerve damage',
        'confirmed',
        'disc',
      ]) {
        expect(
          neuroScreenSummary(s).toLowerCase(),
          isNot(contains(word)),
          reason: word,
        );
      }
    });

    test('levels on different sides are reported separately', () {
      final s = screen([
        finding(
          'l5',
          side: NeuroSide.left,
          power: 4,
          sensation: SensationResult.reduced,
        ),
        finding(
          's1',
          side: NeuroSide.right,
          power: 4,
          reflex: ReflexResult.absent,
        ),
      ]);
      expect(neuroScreenSummary(s), contains('L L5'));
      expect(neuroScreenSummary(s), contains('R S1'));
    });
  });

  group('untested is never normal', () {
    test('an untested level contributes nothing either way', () {
      final f = finding('c6');
      expect(f.anythingTested, isFalse);
      expect(f.testedCount, 0);
      expect(f.rootSignCount, 0);
      expect(f.isInvolved, isFalse);
      expect(f.hasIsolatedFinding, isFalse);
    });

    test('a screen with nothing recorded says it was not screened', () {
      expect(neuroScreenSummary(screen(const [])), 'Not screened');
      expect(screen(const []).started, isFalse);
    });

    test('power of zero is a real finding and never comes from a blank', () {
      // Grade 0 means no contraction at all. It must not arise from an
      // empty field, so the model stores null for untested.
      expect(finding('l4').power, isNull);
      expect(finding('l4').powerTested, isFalse);
      final zero = finding('l4', power: 0);
      expect(zero.powerTested, isTrue);
      expect(zero.powerReduced, isTrue);
    });

    test('an untested level is not written to the record', () {
      final data = NeuroScreen.toData(
        region: NeuroRegion.lowerLimb,
        findings: [finding('l4', power: 5), finding('l5')],
        upperMotorSigns: const {},
        note: '',
      );
      expect((data['findings'] as List).length, 1);
    });

    test('a power grade outside 0 to 5 is dropped, not clamped', () {
      final f = NeuroLevelFinding.fromData(const {
        'level': 'l4',
        'side': 'right',
        'power': 9,
        'sensation': 'normal',
        'reflex': 'normal',
      });
      expect(f.power, isNull);
    });

    test('an unknown result name reads as not tested', () {
      final f = NeuroLevelFinding.fromData(const {
        'level': 'l4',
        'side': 'right',
        'sensation': 'maybe',
        'reflex': 'who knows',
      });
      expect(f.sensation, SensationResult.notTested);
      expect(f.reflex, ReflexResult.notTested);
    });

    test('full power with normal sensation is no loss, and says so', () {
      final s = screen([
        finding(
          'l4',
          power: 5,
          sensation: SensationResult.normal,
          reflex: ReflexResult.normal,
        ),
      ]);
      expect(neuroScreenSummary(s), 'No neurological loss found');
    });
  });

  group('signs above the nerve root', () {
    test('a brisk reflex does not localise to that level', () {
      // Brisk is abnormal, but upward. Counting it as a root sign would
      // point at the wrong place entirely.
      final f = finding('s1', reflex: ReflexResult.brisk);
      expect(f.reflex.isBrisk, isTrue);
      expect(f.rootSignCount, 0);
      expect(f.isInvolved, isFalse);
    });

    test('a brisk reflex raises the concern on its own', () {
      final s = screen([finding('s1', reflex: ReflexResult.brisk)]);
      expect(s.hasUpperMotorConcern, isTrue);
      expect(s.briskReflexes.length, 1);
      expect(neuroScreenSummary(s), contains('needs medical review'));
    });

    test('an upper motor sign raises it with no level findings at all', () {
      final s = screen(const [], signs: {'babinski'});
      expect(s.hasUpperMotorConcern, isTrue);
      expect(s.started, isTrue);
      expect(neuroScreenSummary(s), contains('above the nerve root'));
    });

    test('the concern leads the summary, ahead of any level', () {
      final s = screen(
        [
          finding('l5', power: 4, sensation: SensationResult.reduced),
          finding('s1', reflex: ReflexResult.brisk),
        ],
        signs: {'clonus'},
      );
      final line = neuroScreenSummary(s);
      expect(
        line.indexOf('above the nerve root'),
        lessThan(line.indexOf('Consistent with')),
      );
    });

    test('no concern when nothing points upward', () {
      final s = screen([finding('l4', power: 5, reflex: ReflexResult.normal)]);
      expect(s.hasUpperMotorConcern, isFalse);
      expect(neuroScreenSummary(s), isNot(contains('medical review')));
    });
  });

  group('the level data', () {
    test('ids and labels are unique', () {
      final ids = <String>{};
      final labels = <String>{};
      for (final l in kNeuroLevels) {
        expect(ids.add(l.id), isTrue, reason: l.id);
        expect(labels.add(l.label), isTrue, reason: l.label);
      }
    });

    test('every level says what to test and where to feel', () {
      for (final l in kNeuroLevels) {
        expect(l.muscleTest.trim(), isNotEmpty, reason: l.label);
        expect(l.sensationArea.trim(), isNotEmpty, reason: l.label);
      }
    });

    test(
      'levels with no screening reflex say so rather than inventing one',
      () {
        // C8, T1, L2 and L5 have no reliable screening reflex. A form that
        // asked anyway would invite a made-up answer.
        final without = {
          for (final l in kNeuroLevels)
            if (!l.hasReflex) l.label,
        };
        expect(without, {'C8', 'T1', 'L2', 'L5'});
      },
    );

    test('both regions have levels, and lookup resolves', () {
      for (final r in NeuroRegion.values) {
        expect(neuroLevelsOf(r), isNotEmpty, reason: r.label);
      }
      for (final l in kNeuroLevels) {
        expect(neuroLevelById(l.id)?.label, l.label);
      }
      expect(neuroLevelById('t12'), isNull);
    });

    test('upper motor signs each say how to test them', () {
      expect(kUpperMotorSigns, isNotEmpty);
      final ids = <String>{};
      for (final s in kUpperMotorSigns) {
        expect(ids.add(s.id), isTrue, reason: s.id);
        expect(s.label.trim(), isNotEmpty);
        expect(s.how.trim(), isNotEmpty, reason: s.id);
      }
    });
  });

  group('round trip and ordering', () {
    test('a screen survives being written and read back', () {
      final s = screen(
        [
          finding(
            'l5',
            side: NeuroSide.left,
            power: 3,
            sensation: SensationResult.reduced,
            reflex: ReflexResult.normal,
          ),
        ],
        signs: {'clonus', 'gait'},
        note: 'Tested after the walk test',
      );
      final f = s.findingFor('l5', NeuroSide.left)!;
      expect(f.power, 3);
      expect(f.sensation, SensationResult.reduced);
      expect(f.reflex, ReflexResult.normal);
      expect(s.upperMotorSigns, {'clonus', 'gait'});
      expect(s.note, 'Tested after the walk test');
      expect(s.region, NeuroRegion.lowerLimb);
    });

    test('findingFor does not confuse the two sides', () {
      final s = screen([
        finding('l5', side: NeuroSide.left, power: 3),
        finding('l5', side: NeuroSide.right, power: 5),
      ]);
      expect(s.findingFor('l5', NeuroSide.left)!.power, 3);
      expect(s.findingFor('l5', NeuroSide.right)!.power, 5);
      expect(s.findingFor('s1', NeuroSide.left), isNull);
    });

    test('screens come back newest first', () {
      final recs = [
        for (final day in [1, 20, 10])
          DentalRecord.create(
            'p1',
            RecKind.physioNeuroScreen,
            NeuroScreen.toData(
              region: NeuroRegion.lowerLimb,
              findings: const [],
              upperMotorSigns: const {},
              note: 'day $day',
            ),
            at: DateTime(2026, 11, day),
          ),
      ];
      expect([for (final s in neuroScreens(recs)) s.date.day], [20, 10, 1]);
    });
  });
}
