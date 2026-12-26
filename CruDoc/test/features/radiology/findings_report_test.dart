import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';

RadAiFinding mark(
  String id,
  RadAiKind kind,
  String tooth, {
  String depth = '',
  String grade = '',
  String shape = '',
}) => RadAiFinding(
  id: id,
  kind: kind,
  label: '',
  confidence: 1,
  tooth: tooth,
  status: 'accepted',
  decayDepth: depth,
  boneGrade: grade,
  boneShape: shape,
);

RadStudy study(
  String id, {
  String patient = 'p',
  RadModality modality = RadModality.iopa,
  DateTime? at,
  List<RadAiFinding> hand = const [],
  Map<String, List<RadAnnotation>> annotations = const {},
  Map<String, double> calibration = const {},
  List<Map<String, dynamic>> reads = const [],
}) => RadStudy(
  id: id,
  patientId: patient,
  patientName: 'x',
  modality: modality,
  studyDate: at ?? DateTime(2026, 12, 2, 10, 30),
  receivedAt: at ?? DateTime(2026, 12, 2, 10, 30),
  createdAt: DateTime(2026, 12, 2),
  updatedAt: DateTime(2026, 12, 2),
  annotations: annotations,
  calibration: calibration,
  aiReads: reads,
  extras: {
    if (hand.isNotEmpty)
      kHandMarksKey: [
        for (final f in hand) {...f.toJson(), 'imageId': 'i'},
      ],
  },
);

// CEJ at 0, root tip 100 px down, bone [down] px down.
RadAnnotation level(String id, double down, {String tooth = '36'}) =>
    RadAnnotation(
      id: id,
      kind: RadAnnoKind.boneLevel,
      text: tooth,
      points: [const RadPoint(0, 0), RadPoint(0, down), const RadPoint(0, 100)],
    );

void main() {
  test('the area filter needs two areas and never empties the list', () {
    final both = radToothMarks(
      study(
        's',
        hand: [
          mark('a', RadAiKind.caries, '36'),
          mark('b', RadAiKind.boneLoss, '46'),
        ],
      ),
    );
    expect(radInArea(both, RadArea.perio).map((m) => m.id), ['b']);
    expect(radInArea(both, RadArea.endo), both, reason: 'nothing there');
    expect(radActiveArea(both.take(1), RadArea.restorative), isNull);
  });

  test('a new or moved finding outside the area is noticed', () {
    final before = study('s', hand: [mark('a', RadAiKind.caries, '36')]);
    final added = study(
      's',
      hand: [
        mark('a', RadAiKind.caries, '36'),
        mark('b', RadAiKind.boneLoss, '46'),
      ],
    );
    final moved = study('s', hand: [mark('a', RadAiKind.periapical, '36')]);
    expect(radHidesNew(before, added, RadArea.restorative), isTrue);
    expect(radHidesNew(before, added, RadArea.perio), isFalse);
    expect(radHidesNew(before, moved, RadArea.restorative), isTrue);
    expect(radHidesNew(before, before, RadArea.perio), isFalse);
  });

  test('details are optional, kept when unknown, and reach the words', () {
    final old = RadAiFinding.fromJson({'id': 'a', 'kind': 'caries'});
    expect(old.decayDepth, '');
    expect(old.toJson().containsKey('decayDepth'), isFalse);
    final newer = RadAiFinding.fromJson({
      'id': 'a',
      'kind': 'caries',
      'decayDepth': 'cementum',
    });
    expect(newer.toJson()['decayDepth'], 'cementum');

    final s = study(
      's',
      hand: [
        mark('a', RadAiKind.caries, '36', depth: 'nearPulp'),
        mark(
          'b',
          RadAiKind.boneLoss,
          '46',
          grade: 'severe',
          shape: 'vertical',
        ),
      ],
    );
    final text = radReportText(s).teeth;
    expect(text['36'], 'Caries, depth: near the pulp');
    expect(text['46'], 'Bone loss, grade: severe, shape: vertical');
    final plain = radPatientWords(
      RadReport(
        id: 'r',
        studyId: 's',
        patientId: 'p',
        toothFindings: text,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(plain['36'], contains('close to the nerve'));
    expect(plain['46'], contains('A lot of bone is lost.'));
    expect(plain['46'], contains('more on one side'));
  });

  test('a detail picked later rewrites the line, not a second one', () {
    final s = study(
      's',
      hand: [mark('a', RadAiKind.caries, '36', depth: 'dentin')],
    );
    expect(
      radReportText(s, into: {'36': 'Caries; watch it'}).teeth['36'],
      'Caries, depth: dentin; watch it',
    );
  });

  test('only the same patient, same day, dental X-rays are one visit', () {
    final main = study('m', modality: RadModality.opg);
    final found = radSameVisit(main, [
      main,
      study('ok'),
      study('other-patient', patient: 'q'),
      study('next-day', at: DateTime(2026, 12, 3)),
      study('cbct', modality: RadModality.cbct),
    ]);
    expect(found.map((s) => s.id), ['ok']);
    expect(
      radSameVisit(study('m', patient: ''), [study('a', patient: '')]),
      isEmpty,
    );
  });

  test('two X-rays that differ are both kept, and one can be taken out', () {
    final main = study(
      'm',
      modality: RadModality.opg,
      hand: [mark('a', RadAiKind.caries, '36')],
    );
    final one = study(
      'one',
      at: DateTime(2026, 12, 2, 10),
      hand: [
        mark('b', RadAiKind.periapical, '36'),
        mark('c', RadAiKind.calculus, ''),
      ],
    );
    final two = study('two', hand: [mark('d', RadAiKind.caries, '36')]);
    final a = radXrayLabel(one, [main, one, two]);
    final b = radXrayLabel(two, [main, one, two], taken: {a});
    expect([a, b], ['IOPA 1', 'IOPA 2']);

    var teeth = radReportText(main).teeth;
    final first = radIncludeXray(one, a, teeth);
    expect(first.general, ['Calculus (from IOPA 1)']);
    teeth = radIncludeXray(two, b, first.teeth).teeth;
    expect(
      teeth['36'],
      'Caries; Periapical lesion (from IOPA 1); Caries (from IOPA 2)',
    );
    // Run again: nothing twice. This study's own finding is not swallowed.
    expect(radIncludeXray(two, b, teeth).teeth, teeth);
    expect(radReportText(main, into: teeth).teeth, teeth);
    expect(
      radReportText(main, into: {'36': 'Caries (from IOPA 2)'}).teeth['36'],
      'Caries (from IOPA 2); Caries',
    );

    expect(
      radWithoutXray(teeth, a)['36'],
      'Caries; Caries (from IOPA 2)',
    );
    expect(radWithoutXray(first.teeth, a)['36'], 'Caries');
    expect(
      radWithoutXrayLines('Kept\nCalculus (from IOPA 1)', a),
      'Kept',
    );
  });

  test('an old report opens; included X-rays round-trip', () {
    final old = RadReport.fromJson({'id': 'r', 'studyId': 's'});
    expect(old.included, isEmpty);
    expect(old.toJson().containsKey('included'), isFalse);
    final r = old.copyWith(included: [(studyId: 'x', label: 'IOPA')]);
    expect(RadReport.fromJson(r.toJson()).included, r.included);
  });

  test('gum chart bone levels: newest scaled X-ray, confirmed only', () {
    final older = study(
      'old',
      at: DateTime(2026, 1, 1),
      annotations: {
        'i': [level('a', 50), level('z', 30, tooth: '46')],
      },
      calibration: {'i': 0.1},
    );
    final newest = study(
      'new',
      annotations: {
        'i': [level('b', 8), level('c', 30)],
      },
      calibration: {'i': 0.1},
    );
    final unscaled = study(
      'px',
      at: DateTime(2027),
      annotations: {
        'i': [level('d', 60)],
      },
    );
    final waiting = study(
      'ai',
      at: DateTime(2027),
      reads: [
        {
          'imageId': 'i',
          'findings': [
            {
              'id': 'f',
              'kind': 'boneLoss',
              'tooth': '36',
              'boneLossMm': 9,
              'status': 'pending',
            },
          ],
        },
      ],
    );
    final out = radBoneLevels([older, newest, unscaled, waiting]);
    expect(out['36']!.date, newest.studyDate);
    // Two on one X-ray, both kept; a normal level still counts.
    expect(out['36']!.mm.map((v) => v.toStringAsFixed(1)), ['3.0', '0.8']);
    expect(out['46']!.date, older.studyDate);
  });
}
