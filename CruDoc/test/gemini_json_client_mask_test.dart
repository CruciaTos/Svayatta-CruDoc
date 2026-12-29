// What the shared AI call sends, and what comes back: names never leave the
// device, and nothing is lost from the reply.
import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';

void main() {
  late Map<String, dynamic> sent;
  late Object? Function(String prompt) answer;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
  });

  String text(Object? part) =>
      ((part! as Map)['parts'] as List).first['text'] as String;

  Future<Map<String, dynamic>> ask(
    String prompt, {
    List<String>? names,
    bool scrub = true,
  }) =>
      GeminiJsonClient(
        apiKey: 'test',
        model: 'test',
        httpClient: MockClient((r) async {
          sent = jsonDecode(r.body) as Map<String, dynamic>;
          final reply = jsonEncode(
            answer(text((sent['contents'] as List).first)),
          );
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': reply},
                      ],
                    },
                  },
                ],
              }),
            ),
            200,
          );
        }),
      ).generateJson(
        systemPrompt: 'Write the note.',
        prompt: prompt,
        schema: Schema.object(properties: {'note': Schema.string()}),
        maskNames: names,
        scrub: scrub,
      );

  test('a short name and a phone number stay here and come back', () async {
    const said = 'Om Li, call 98765 43210. Tab PCM do not chew. ओमला सांगा.';
    answer = (p) => {
      'note': p,
      'lines': [
        {'text': p, 'n': 3},
      ],
    };
    final got = await ask(said, names: ['Om Li', 'ओम ली']);
    final prompt = text((sent['contents'] as List).first);
    for (final secret in ['Om', 'Li', '98765', 'ओम']) {
      expect(prompt, isNot(contains(secret)));
    }
    expect(prompt, contains('Tab PCM do not chew'));
    expect(text(sent['systemInstruction']), contains(PiiMask.rule));
    expect(got['note'], said);
    expect((got['lines'] as List).first, {'text': said, 'n': 3});
  });

  test('nothing to hide: the request is as written', () async {
    answer = (p) => {'note': p};
    await ask('Pain in the knee.', names: ['Om Li']);
    expect(text((sent['contents'] as List).first), 'Pain in the knee.');
    expect(text(sent['systemInstruction']), 'Write the note.');
  });

  test('a caller that masked first keeps its own placeholders', () async {
    final mine = PiiMask(names: ['Asha Patil']);
    final once = mine.mask('Asha Patil, 36 pain');
    answer = (p) => {'note': p};
    final got = await ask('$once, call 98765 43210', names: ['Asha Patil']);
    expect(got['note'], '$once, call 98765 43210');
    expect(mine.restore(got['note'] as String), contains('Asha Patil, 36'));
  });

  test('reading a new patient from speech is sent whole', () async {
    answer = (p) => {'note': p};
    await ask('Om Li 98765 43210', names: ['Om Li'], scrub: false);
    expect(text((sent['contents'] as List).first), 'Om Li 98765 43210');
  });
}
