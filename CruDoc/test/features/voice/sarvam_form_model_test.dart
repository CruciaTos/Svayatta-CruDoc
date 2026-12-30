import 'dart:convert';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/features/voice/services/sarvam_form_model.dart';
import 'package:doctor_management_app/features/voice/services/voice_form_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 30, 10); // a Wednesday
  late List<http.Request> sent;

  VoiceFormAi reader(
    Object? answer, {
    int status = 200,
    String? token = 'token',
  }) {
    sent = [];
    return VoiceFormAi(
      client: SarvamFormModel(
        url: Uri.parse('https://voice.test/form'),
        idToken: () async => token,
        httpClient: MockClient((r) async {
          sent.add(r);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'text': answer is String ? answer : jsonEncode(answer),
                'inputTokens': 5,
                'outputTokens': 2,
              }),
            ),
            status,
          );
        }),
      ),
    );
  }

  Map<String, dynamic> body() =>
      jsonDecode(sent.single.body) as Map<String, dynamic>;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
  });
  tearDown(() => ApiGateway.urlForTesting = null);

  test('sends the sentence signed in, with the fields and the days', () async {
    final out = await reader(
      '```json\n{"stock": 200, "junk": 1}\n```',
    ).read(VoiceForm.item, 'dolo 650 do sau tablets', now: now);
    expect(out, {'stock': 200}, reason: 'fences and unknown fields dropped');
    expect(sent.single.headers['Authorization'], 'Bearer token');
    expect(body()['system'], contains('- stock (whole number): How many'));
    expect(body()['prompt'], contains('"dolo 650 do sau tablets"'));
    expect(body()['prompt'], contains('(parso) 2027-01-01'));
    expect(body()['prompt'], contains('Monday 2027-01-04'));
  });

  test('"kal" is yesterday for money, tomorrow for the rest', () {
    expect(VoiceFormAi.calendar(now), contains('tomorrow (kal) 2026-12-31'));
    expect(
      VoiceFormAi.calendar(now, past: true),
      contains('yesterday (kal) 2026-12-29'),
    );
  });

  test('choices are written the way the form writes them', () async {
    final out = await reader({
      'status': 'paid',
      'treatments': [
        {'name': 'Root canal', 'price': 5000},
      ],
    }).read(VoiceForm.invoice, 'root canal five thousand paid', now: now);
    expect(out!['status'], 'Paid');
    expect((out['treatments'] as List).single['price'], 5000);
    final odd = await reader({
      'kind': 'refund',
    }).read(VoiceForm.transaction, 'refund', now: now);
    expect(odd!['kind'], isNull);
  });

  test('a medicine strength nobody said is taken out', () async {
    Future<Object?> name(String said, String answer) async => (await reader({
      'name': answer,
    }).read(VoiceForm.item, said, now: now))!['name'];
    expect(
      await name('paracetamol syrup fifty bottles', 'Paracetamol 50mg Syrup'),
      'Paracetamol Syrup',
    );
    expect(await name('dolo 650', 'Dolo 650mg'), 'Dolo 650mg');
    expect(await name('dolo 1650', 'Dolo 650mg'), 'Dolo');
    expect(
      await name('azithromycin five hundred mg', 'Azithromycin 500mg'),
      'Azithromycin 500mg',
    );
    final invoice = await reader({
      'medicines': [
        {'name': 'Ibuprofen 400 mg', 'dosage': '', 'price': 90},
      ],
    }).read(VoiceForm.invoice, 'ibuprofen ninety rupees', now: now);
    expect((invoice!['medicines'] as List).single['name'], 'Ibuprofen');
  });

  test('a home visit is only set when a place was said', () async {
    Future<Object?> home(String said, bool answer) async => (await reader({
      'homeVisit': answer,
    }).read(VoiceForm.appointment, said, now: now))!['homeVisit'];
    expect(await home('tomorrow at five', false), isNull);
    expect(await home('home visit tomorrow', true), isTrue);
    expect(await home('make it in the clinic', false), isFalse);
  });

  test("a payer's name gets its capitals", () async {
    final out = await reader({
      'payer': 'asha verma',
    }).read(VoiceForm.transaction, 'from asha verma', now: now);
    expect(out!['payer'], 'Asha Verma');
  });

  test("the open patient's name stays on the phone", () async {
    final out = await reader({'notes': '[name1] prefers evenings'}).read(
      VoiceForm.appointment,
      'Asha prefers evenings',
      now: now,
      current: {'patientName': 'Asha'},
    );
    expect(sent.single.body, isNot(contains('Asha')));
    expect(out!['notes'], 'Asha prefers evenings');
  });

  test('no consent or no sign-in: nothing is sent', () async {
    final signedOut = reader({}, token: null);
    expect(await signedOut.read(VoiceForm.item, 'gloves', now: now), isNull);
    expect(sent, isEmpty);
    await AiConsent.set(false);
    await expectLater(
      reader({}).read(VoiceForm.item, 'gloves', now: now),
      throwsA(isA<AiConsentRequired>()),
    );
    expect(sent, isEmpty);
  });

  test('an older voice server leaves the form to the rules', () async {
    final ai = reader({}, status: 404);
    expect(await ai.read(VoiceForm.item, 'gloves', now: now), isNull);
    expect(sent, hasLength(1));
  });

  test('phones use the voice relay, Windows the API gateway', () {
    expect(SarvamFormModel.defaultUrl().host, startsWith('voice-relay'));
    expect(SarvamFormModel.defaultUrl().path, '/form');
    ApiGateway.urlForTesting = 'https://gateway.test';
    expect(
      '${SarvamFormModel.defaultUrl()}',
      'https://gateway.test/v1/sarvam/form',
    );
  });
}
