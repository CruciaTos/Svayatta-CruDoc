import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 1, 2]);
  late List<(String, Map<String, dynamic>)> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // AiConsent remembers its answer between tests; set it each time.
    await AiConsent.set(true);
    await SarvamConsent.set(true);
    calls = [];
  });

  SarvamScanReader answering(Object? result) => SarvamScanReader(
    call: (name, data) async {
      calls.add((name, data));
      return result;
    },
  );

  SarvamScanReader failing(Object error) =>
      SarvamScanReader(call: (name, data) async => throw error);

  Future<String> messageOf(SarvamScanReader reader) async {
    try {
      await reader.read(jpeg, clinicId: 'c1');
    } on SarvamScanException catch (e) {
      return e.message;
    }
    fail('expected a SarvamScanException');
  }

  test('Sarvam consent is off until it is given', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await SarvamConsent.granted, isFalse);
    await SarvamConsent.set(true);
    expect(await SarvamConsent.granted, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('ai.sarvam.consent.v1'), isTrue);
  });

  test('sends nothing when AI is off', () async {
    await AiConsent.set(false);
    await expectLater(
      answering({}).read(jpeg, clinicId: 'c1'),
      throwsA(isA<AiConsentRequired>()),
    );
    expect(calls, isEmpty);
  });

  test('sends nothing without the Sarvam opt-in', () async {
    await SarvamConsent.set(false);
    expect(await messageOf(answering({})), contains('Sarvam reading is off'));
    expect(calls, isEmpty);
  });

  test('sends nothing when the picture is too large', () async {
    await expectLater(
      answering({}).read(Uint8List(5 * 1024 * 1024 + 1), clinicId: 'c1'),
      throwsA(isA<SarvamScanException>()),
    );
    expect(calls, isEmpty);
  });

  test('calls scanExtract and turns the reply into a page', () async {
    // Typed as the plugin hands maps back.
    final page = await answering(<Object?, Object?>{
      'patient_name': ' Asha Patil ',
      'age': '42',
      'gender': '',
      'phone': '   ',
      'patient_id': 'P-7',
      'document_type': 'Prescription',
      'document_date': '12/11/26',
      'clinical_lines': <Object?>['Fever x 3 days', '', ' Tab. PCM 500 '],
      'page_text': 'Asha Patil 42/F\r\n\n  ताप ३ दिवस  \n',
      'note': ' • Patient has had fever for 3 days.\n• Patient takes PCM 500. ',
    }).read(jpeg, clinicId: 'c1');

    expect(calls.single.$1, 'scanExtract');
    expect(calls.single.$2, {
      'clinicId': 'c1',
      'imageBase64': base64Encode(jpeg),
    });
    expect(page.source, OcrSource.sarvam);
    expect(page.lines.map((l) => l.text), ['Asha Patil 42/F', 'ताप ३ दिवस']);
    final fields = page.fields!;
    expect(fields.patientName, 'Asha Patil');
    expect(fields.age, '42');
    expect(fields.gender, isNull);
    expect(fields.phone, isNull);
    expect(fields.patientId, 'P-7');
    expect(fields.documentType, 'Prescription');
    expect(fields.documentDate, '12/11/26');
    expect(fields.clinicalLines, ['Fever x 3 days', 'Tab. PCM 500']);
    expect(
      fields.rewrittenNote,
      '• Patient has had fever for 3 days.\n• Patient takes PCM 500.',
    );
  });

  test('has no note when the reply has none', () async {
    for (final note in <Object?>[null, '', '  \n ', 12]) {
      final page = await answering({
        'page_text': 'Fever',
        'note': note,
      }).read(jpeg, clinicId: 'c1');
      expect(page.fields!.rewrittenNote, isNull);
    }
  });

  test('keeps a page that has fields but no transcript', () async {
    final page = await answering({
      'patient_name': 'Asha',
      'page_text': '',
    }).read(jpeg, clinicId: 'c1');
    expect(page.lines, isEmpty);
    expect(page.fields!.patientName, 'Asha');
  });

  test('says so when nothing was readable', () async {
    for (final reply in <Object?>[
      null,
      'text',
      <String, dynamic>{},
      {
        'patient_name': '',
        'clinical_lines': ['  '],
        'page_text': ' \n ',
      },
      // A note with nothing read behind it is not a reading.
      {'note': '• Patient has a cavity.'},
    ]) {
      expect(await messageOf(answering(reply)), contains('anything readable'));
    }
  });

  test('turns callable errors into plain messages', () async {
    Future<String> of(String code, [String message = '']) =>
        messageOf(failing(CallableException(code, message)));

    expect(await of('not-found', 'NOT_FOUND'), "Sarvam reading isn't set up yet.");
    expect(await of('unimplemented'), "Sarvam reading isn't set up yet.");
    expect(await of('unavailable', 'SocketException: x y'), contains('internet'));
    expect(await of('unauthenticated'), 'Sign in again to continue.');
    expect(
      await of('resource-exhausted', "Today's limit is used up."),
      "Today's limit is used up.",
    );
    expect(
      await of('deadline-exceeded', 'DEADLINE_EXCEEDED'),
      contains('took too long'),
    );
    expect(await of('permission-denied', 'PERMISSION_DENIED'), contains('permission'));
    expect(await of('internal', 'HTTP 500'), "Sarvam couldn't read this page. Try again.");
  });

  test('turns any other failure into a plain message', () async {
    expect(
      await messageOf(failing(StateError('boom'))),
      "Couldn't reach CruDoc. Try again.",
    );
  });
}
