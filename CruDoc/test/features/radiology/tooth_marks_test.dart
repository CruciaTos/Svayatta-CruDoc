import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/viewer/measure.dart';

RadAiFinding finding(
  String id,
  RadAiKind kind,
  String tooth, {
  String status = 'pending',
  String label = '',
}) => RadAiFinding(
  id: id,
  kind: kind,
  label: label,
  confidence: 0.8,
  tooth: tooth,
  status: status,
);

RadStudy study({
  List<Map<String, dynamic>> reads = const [],
  Map<String, List<RadAnnotation>> annotations = const {},
}) => RadStudy.fromJson({
  'id': 's',
  'aiReads': reads,
  'annotations': {
    for (final e in annotations.entries)
      e.key: [for (final a in e.value) a.toJson()],
  },
});

RadAnnotation level(double bone, {String tooth = '36'}) => RadAnnotation(
  id: 'lvl',
  kind: RadAnnoKind.boneLevel,
  text: tooth,
  points: [const RadPoint(10, 0), RadPoint(14, bone), const RadPoint(10, 100)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bone level is measured along the root', () {
    expect(RadMeasure.boneLevel(level(32).points)!.part, closeTo(0.32, 1e-9));
    expect(RadMeasure.valueText(level(32), null), '32% of the root');
    expect(RadMeasure.valueText(level(32), 0.1), '32% of the root · 3.2 mm');
    // Above the enamel edge, and past the tip.
    expect(RadMeasure.boneLevel(level(-9).points)!.part, 0);
    expect(RadMeasure.boneLevel(level(130).points)!.part, 1);
  });

  test('a normal bone level is a measurement, not a finding', () {
    expect(
      radToothMarks(
        study(
          annotations: {
            'i': [level(8)],
          },
        ),
      ),
      isEmpty,
    );
    final m = radToothMarks(
      study(
        annotations: {
          'i': [level(32)],
        },
      ),
    ).single;
    expect((m.tooth, m.finding.kind), ('36', RadAiKind.boneLoss));
  });

  test('the worst bone loss for staging: newest X-ray of each tooth', () {
    RadStudy on(DateTime at, List<RadAnnotation> marks, {bool photo = false}) =>
        RadStudy.fromJson({
          'id': '$at',
          'modality': photo ? 'photo' : 'iopa',
          'studyDate': at.millisecondsSinceEpoch,
          'annotations': {
            'i': [for (final m in marks) m.toJson()],
          },
        });
    final first = DateTime(2026, 1, 5), last = DateTime(2026, 6, 5);
    final studies = [
      // 36 was 60% once; what counts is the newer film.
      on(first, [level(60), level(25, tooth: '46')]),
      on(last, [
        level(32),
        level(20),
        level(90, tooth: ''),
        level(80, tooth: '75'),
      ]),
      on(DateTime(2026, 7), [level(95, tooth: '11')], photo: true),
    ];
    expect(radWorstBoneLoss(studies), (pct: 32, tooth: '36', date: last));
    // Out since: the next worst.
    expect(radWorstBoneLoss(studies, without: {'36'}), (
      pct: 25,
      tooth: '46',
      date: first,
    ));
    expect(radWorstBoneLoss(const []), isNull);
  });

  test('a second reading keeps what the dentist accepted', () {
    Rect at(double x) => Rect.fromLTWH(x, 0.2, 0.05, 0.1);
    RadAiFinding caries(String id, String tooth, double x) =>
        finding(id, RadAiKind.caries, tooth).copyWith(box: at(x));
    Map<String, dynamic> run(String id, List<RadAiFinding> found) => {
      'id': id,
      'imageId': 'i',
      'findings': [for (final f in found) f.toJson()],
    };
    var s = study(
      reads: [
        run('r1', [
          caries('a', '16', 0.1),
          caries('b', '26', 0.5),
          caries('c', '36', 0.7),
        ]),
      ],
    );
    s = radChangeFinding(
      s,
      'a',
      (f) => f.copyWith(status: 'accepted', chartId: 'row'),
    );
    s = radChangeFinding(s, 'b', (f) => f.copyWith(status: 'edited'));

    // Nothing this time: what the dentist did is still there.
    final empty = s.copyWith(aiReads: [...s.aiReads, run('r2', const [])]);
    expect(radToothMarks(empty).map((m) => m.id), ['a', 'b']);
    expect(radToothMarks(empty).first.finding.chartId, 'row');

    // The same places again, a second place on 16, and a new tooth.
    final again = radMarkRepeats(s, 'i', [
      caries('d', '16', 0.11),
      caries('e', '', 0.5),
      caries('f', '16', 0.3),
      caries('g', '46', 0.8),
    ]);
    expect(again.map((f) => f.status), [
      kRepeatStatus,
      kRepeatStatus,
      'pending',
      'pending',
    ]);
    s = s.copyWith(aiReads: [...s.aiReads, run('r2', again)]);
    expect(radToothMarks(s).map((m) => m.id), ['f', 'a', 'b', 'g']);

    // Removed later, it does not come back as a suggestion.
    s = radChangeFinding(s, 'a', (f) => f.copyWith(status: 'rejected'));
    expect(radToothMarks(s).map((m) => m.id), ['f', 'b', 'g']);
  });

  test('a corrected finding says what it is now, and where', () {
    String text(RadAiKind kind, String note, {String surface = ''}) =>
        RadToothMark(
          imageId: 'i',
          source: RadMarkSource.ai,
          finding: finding(
            'x',
            kind,
            '16',
            label: note,
          ).copyWith(surface: surface),
        ).text;
    expect(text(RadAiKind.caries, 'Distal caries'), 'Distal caries');
    expect(
      text(RadAiKind.caries, 'Distal caries', surface: 'D'),
      'Distal caries',
    );
    expect(
      text(RadAiKind.fractured, 'mesial cusp'),
      'Fractured tooth: mesial cusp',
    );
    expect(text(RadAiKind.caries, '', surface: 'MO'), 'Caries (M, O)');
    expect(text(RadAiKind.other, 'Odd shadow'), 'Odd shadow');
  });

  test('what was looked for, in words', () {
    expect(RadAiKind.inWords(['crown']), 'crowns');
    expect(
      RadAiKind.inWords(['missing', 'crown', 'impacted', 'new-kind']),
      'missing teeth, crowns and impacted teeth',
    );
    expect(RadAiKind.inWords(const []), '');
  });

  test('hand marks, AI and changes are kept and read back', () {
    var s = study(
      reads: [
        {
          'id': 'old',
          'imageId': 'i',
          'findings': [finding('gone', RadAiKind.crown, '11').toJson()],
        },
        {
          'id': 'new',
          'imageId': 'i',
          'findings': [
            finding('a', RadAiKind.caries, '46').toJson(),
            finding('b', RadAiKind.implant, '14').toJson(),
          ],
        },
      ],
    );
    s = radWithHandMark(s, 'i', finding('h', RadAiKind.crown, '21'));
    // Through storage, as another device reads it.
    s = RadStudy.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect([for (final m in radToothMarks(s)) m.id], ['b', 'h', 'a']);

    s = radChangeFinding(s, 'a', (f) => f.copyWith(status: 'accepted'));
    s = radChangeFinding(s, 'b', (f) => f.copyWith(status: 'rejected'));
    final text = radReportText(s);
    expect(text.teeth, {
      '21': 'Crown',
      '46': 'Caries (AI-assisted, confirmed)',
    });
    // Pressing it twice adds nothing.
    expect(radReportText(s, into: text.teeth).teeth, text.teeth);

    s = radChangeFinding(s, 'h', (_) => null);
    expect([for (final m in radToothMarks(s)) m.id], ['a']);
  });

  test('an edited suggestion still waits for the dentist', () {
    final m = RadToothMark(
      imageId: 'i',
      source: RadMarkSource.ai,
      finding: finding('a', RadAiKind.caries, '46', status: 'edited'),
    );
    expect((m.waiting, m.confirmed), (true, false));
  });

  test('words in a report give the tooth its look', () {
    expect(RadAiKind.inText('Crown, root canal treated'), [
      RadAiKind.rootCanal,
      RadAiKind.crown,
    ]);
    expect(RadAiKind.inText('No caries. No signs of bone loss'), isEmpty);
    expect(
      radToothState(RadAiKind.inText('Crown; periapical radiolucency')),
      ToothState.needsCare,
    );
    expect(radToothState(const []), ToothState.healthy);
  });

  test('each kind is read back from its own words, and only it', () {
    for (final k in RadAiKind.known) {
      // A faulty filling is also a filling.
      expect(RadAiKind.inText(k.label), [
        k,
        if (k == RadAiKind.overhang || k == RadAiKind.fillingVoids)
          RadAiKind.filling,
      ], reason: k.label);
    }
    expect(RadAiKind.inText('Peri-implantitis'), [RadAiKind.periImplant]);
    expect(RadAiKind.inText('Implant, bone loss'), [
      RadAiKind.boneLoss,
      RadAiKind.implant,
    ]);
    expect(RadAiKind.inText('No cyst. Needs veneer'), isEmpty);
    expect(radToothState([RadAiKind.bentRoot]), ToothState.healthy);
    expect(radToothState([RadAiKind.cystLike]), ToothState.needsCare);
  });

  test('every kind the chart can hold is written the way it reads', () {
    for (final k in RadAiKind.known) {
      final c = radChartFor(k);
      if (c.condition != null) {
        expect(DentalChart.condition(c.condition!.name), c.condition);
      }
      if (c.treatment != null) {
        expect(DentalChart.treatment(c.treatment!.name), c.treatment);
      }
    }
    expect(radCanChart(finding('x', RadAiKind.caries, '')), isFalse);
    expect(radCanChart(finding('x', RadAiKind.calculus, '36')), isFalse);
  });

  test('a kind from a newer version is not taken for caries', () {
    expect(RadAiFinding.fromJson({'kind': 'new'}).kind, RadAiKind.other);
  });

  test('our own AI: what is sent, and what comes back', () async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    late http.Request sent;
    OwnRadAiProvider own(String body, [int status = 200]) => OwnRadAiProvider(
      server: XrayAiServer(
        url: 'https://ai.test/',
        token: () async => 'tok',
        client: MockClient((r) async {
          sent = r;
          return http.Response(body, status);
        }),
      ),
    );
    final ai = own(
      '{"model":"teeth-1","findings":[{"kind":"crown","tooth":"21",'
      '"confidence":0.9,"box":[0,0,0.1,0.1],"status":"accepted"}]}',
    );
    final f = await ai.secondRead(utf8.encode('png'), modality: 'OPG');
    expect(sent.url.toString(), 'https://ai.test/v1/findings');
    expect(sent.headers['Authorization'], 'Bearer tok');
    expect((jsonDecode(sent.body) as Map).keys, {'modality', 'image'});
    expect(ai.model, 'teeth-1');
    expect(f.single.kind, RadAiKind.crown);
    expect(f.single.isPending, isTrue);

    expect(
      await own(
        '{"model":"m","findings":[]}',
      ).secondRead(utf8.encode('png'), modality: 'OPG'),
      isEmpty,
    );
    for (final bad in ['{"model":"m"}', '{"error":"x"}']) {
      await expectLater(
        own(bad).secondRead(utf8.encode('png'), modality: 'OPG'),
        throwsFormatException,
      );
    }
    await expectLater(
      own('no', 500).secondRead(utf8.encode('png'), modality: 'OPG'),
      throwsA(isA<XrayAiException>()),
    );
  });
}
