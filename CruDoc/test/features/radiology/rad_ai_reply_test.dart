import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';

const _decay =
    '{"kind":"caries","label":"Distal caries","confidence":0.9,'
    '"box":[0.1,0.1,0.2,0.2],"tooth":36}';

/// What the app makes of the model answering [text]; null for no answer.
Future<List<RadAiFinding>> _read(String? text) => GeminiRadAiProvider(
  apiKey: 'test',
  client: MockClient(
    (_) async => http.Response(
      jsonEncode({
        'candidates': [
          if (text == null)
            {'finishReason': 'SAFETY'}
          else
            {
              'content': {
                'parts': [
                  {'text': text},
                ],
              },
            },
        ],
      }),
      200,
    ),
  ),
).secondRead(utf8.encode('png'), modality: 'OPG');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
  });

  test('every finding in the answer reaches the dentist', () async {
    final one = await _read('[$_decay]');
    expect(one.single.kind, RadAiKind.caries);
    expect(one.single.tooth, '36');
    expect(await _read('[$_decay,$_decay]'), hasLength(2));
    expect(await _read('```json\n{"findings":[$_decay]}\n```'), hasLength(1));
  });

  test('nothing found only when the model says so', () async {
    expect(await _read('[]'), isEmpty);
    for (final bad in [
      null, // blocked
      '', // blank
      '[$_decay,{"kind":"car', // cut off
      '{}',
      '[{"kind":"something else"}]',
    ]) {
      await expectLater(_read(bad), throwsFormatException, reason: '$bad');
    }
  });

  test('one odd value does not lose the finding', () async {
    final f = await _read(
      '[{"kind":"boneLoss","label":"Bone loss","confidence":"high",'
      '"box":["a",0,1,1],"tooth":null,"boneLossMm":"3 mm"}]',
    );
    expect(f.single.label, 'Bone loss');
    expect(f.single.box, isNull);
    expect(f.single.tooth, '');
    expect(f.single.boneLossMm, isNull);
  });

  test('secondary caries is not told twice, and an extra tooth is known', () {
    expect(RadAiKind.inText('Secondary caries'), [RadAiKind.secondaryCaries]);
    expect(RadAiKind.inText('Caries, Secondary caries'), [
      RadAiKind.caries,
      RadAiKind.secondaryCaries,
    ]);
    expect(RadAiKind.inText('Supernumerary tooth'), [RadAiKind.extraTooth]);
    expect(RadAiKind.inText('No furcation involvement'), isEmpty);
    expect(radToothState([RadAiKind.pulpStone]), ToothState.healthy);
    expect(radToothState([RadAiKind.furcation]), ToothState.needsCare);
  });

  test('the server\'s own names read right to the patient', () {
    expect(RadAiKind.inText('Broken-down tooth'), [RadAiKind.fractured]);
    expect(
      RadAiKind.inWords(['crown', 'wisdomTooth', 'unknown']),
      'crowns and wisdom teeth',
    );
  });
}
