import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_session_note_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_session_note_page.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What scanExtract (kind "session_note") answers for a fever visit.
const _answer = {
  'kind': 'session_note',
  'visit_date': '10/12/26',
  'vitals': [
    {'name': 'Blood pressure', 'value': '138/88'},
    {'name': 'Heart rate', 'value': '96/min'},
    {'name': 'Temperature', 'value': '100.4 F'},
    {'name': '', 'value': '6/10'},
    {'name': 'Empty', 'value': ''},
  ],
  'complaints': ['Fever for 3 days', 'Body ache', 'No vomiting', ' '],
  'examination': ['Throat congested'],
  'diagnosis': ['? viral fever'],
  'medicines': ['Tab PCM 650 1-0-1 x 3d', 'Syp cough 10ml TDS'],
  'tests': ['CBC'],
  'advice': <String>[],
  'follow_up': 'After 3 days',
  'page_text': 'c/o fever x 3d',
  'note': '• Patient complains of fever for 3 days. • Patient has no vomiting.',
  'explanation':
      'The patient complains of fever for three days. Blood pressure '
      '138/88 is slightly high.',
};

ScannedPage _photo() {
  final picture = img.Image(width: 600, height: 800)
    ..clear(img.ColorRgb8(240, 240, 236));
  final jpeg = img.encodeJpg(picture, quality: 60);
  return ScannedPage(jpeg: jpeg, thumb: jpeg, width: 600, height: 800);
}

/// Sarvam through the function, scripted.
class _Fn {
  _Fn([this.answer = _answer]);

  final Object? answer;
  final calls = <Map<String, dynamic>>[];
  Completer<void>? gate;

  Future<dynamic> call(String name, Map<String, dynamic> data) async {
    expect(name, 'scanExtract');
    calls.add(data);
    await gate?.future;
    final a = answer;
    if (a is Exception) throw a;
    return a;
  }

  SarvamSessionNoteReader get reader => SarvamSessionNoteReader(call: call);
}

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
}

Widget _app(_Fn fn) => ProviderScope(
  child: MaterialApp(
    theme: CruTheme.day(),
    home: ScanSessionNotePage(pages: [_photo()], reader: fn.reader),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    await SarvamConsent.set(true);
    ClinicSession.instance.setAccessForTesting(ClinicAccess.owner('doc'));
  });
  tearDown(() => ClinicSession.instance.setAccessForTesting(null));

  group('SessionNoteScan', () {
    test('reads the function answer, dropping empty values', () {
      final n = SessionNoteScan.fromMap(_answer);
      expect(n.vitals.map((v) => '${v.name}=${v.value}'), [
        'Blood pressure=138/88',
        'Heart rate=96/min',
        'Temperature=100.4 F',
        'Other=6/10',
      ]);
      expect(n.complaints, ['Fever for 3 days', 'Body ache', 'No vomiting']);
      expect(n.writeUp, [
        'Patient complains of fever for 3 days.',
        'Patient has no vomiting.',
      ]);
      expect(n.sections.map((s) => s.$1), [
        'Symptoms',
        'Examination',
        "Doctor's impression",
        'Medicines',
        'Tests advised',
        'Follow-up',
      ]);
      expect(n.title, 'Fever for 3 days');
    });

    test('anything unexpected reads as nothing', () {
      expect(SessionNoteScan.fromMap('nope').isEmpty, isTrue);
      expect(SessionNoteScan.fromMap({'vitals': 'x'}).isEmpty, isTrue);
    });

    test('is saved as headings and "- " items', () {
      final text = SessionNoteScan.fromMap(_answer).toNoteText();
      expect(
        text,
        startsWith(
          'Vitals\n- Blood pressure: 138/88\n- Heart rate: 96/min\n'
          '- Temperature: 100.4 F\n- Other: 6/10\n\nSymptoms\n'
          '- Fever for 3 days\n',
        ),
      );
      expect(text, contains("Doctor's impression\n- ? viral fever"));
      expect(text, isNot(contains('explanation')));
    });

    test('pages merge in order, the same vital once', () {
      final a = SessionNoteScan.fromMap(_answer);
      final b = SessionNoteScan.fromMap({
        'vitals': [
          {'name': 'Blood pressure', 'value': '138/88'},
          {'name': 'Weight', 'value': '72 kg'},
        ],
        'medicines': ['Tab Pan 40 OD'],
      });
      final m = SessionNoteScan.merge([a, b]);
      expect(m.vitals.length, 5);
      expect(m.medicines.last, 'Tab Pan 40 OD');
      expect(m.followUp, 'After 3 days');
    });
  });

  group('SarvamSessionNoteReader', () {
    test('asks for a session-note reading of each page', () async {
      final fn = _Fn();
      final note = await fn.reader.read([
        _photo().jpeg,
        _photo().jpeg,
      ], clinicId: 'doc');
      expect(fn.calls.length, 2);
      expect(fn.calls.first['kind'], 'session_note');
      expect(fn.calls.first['clinicId'], 'doc');
      expect(note.medicines.length, 4);
    });

    test('needs both consents', () async {
      await SarvamConsent.set(false);
      await expectLater(
        _Fn().reader.read([_photo().jpeg], clinicId: 'doc'),
        throwsA(isA<SarvamScanException>()),
      );
      await AiConsent.set(false);
      await expectLater(
        _Fn().reader.read([_photo().jpeg], clinicId: 'doc'),
        throwsA(isA<AiConsentRequired>()),
      );
    });

    test('says why Sarvam refused, and when nothing was found', () async {
      final refused = _Fn(
        const CallableException(
          'resource-exhausted',
          "Today's limit of 100 Sarvam pages is used up. Try again tomorrow.",
        ),
      );
      await expectLater(
        refused.reader.read([_photo().jpeg], clinicId: 'doc'),
        throwsA(
          isA<SarvamScanException>().having(
            (e) => e.message,
            'message',
            contains("Today's limit"),
          ),
        ),
      );
      await expectLater(
        _Fn(const {
          'kind': 'session_note',
        }).reader.read([_photo().jpeg], clinicId: 'doc'),
        throwsA(
          isA<SarvamScanException>().having(
            (e) => e.message,
            'message',
            contains("couldn't find a session note"),
          ),
        ),
      );
    });
  });

  group('page', () {
    testWidgets('shows the structured output and the explanation', (
      tester,
    ) async {
      _phone(tester);
      final fn = _Fn()..gate = Completer<void>();
      await tester.pumpWidget(_app(fn));
      await _settle(tester);
      expect(find.text('Reading the note…'), findsOneWidget);
      expect(find.text('SAVE TO SESSION NOTES'), findsNothing);

      fn.gate!.complete();
      await _settle(tester);
      expect(find.text('Structured output'), findsOneWidget);
      expect(find.byType(SessionVitalsTable), findsOneWidget);
      expect(find.text('138/88'), findsOneWidget);
      expect(find.text('Heart rate'), findsOneWidget);
      expect(find.text('Fever for 3 days'), findsOneWidget);
      expect(find.text("Doctor's impression"), findsOneWidget);
      expect(find.text('SAVE TO SESSION NOTES'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byType(SessionExplanationCard),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('slightly high'), findsOneWidget);
      expect(
        find.text('General information from the note, not a diagnosis.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('says what was translated, and what could not be', (
      tester,
    ) async {
      _phone(tester);
      final fn = _Fn({
        ..._answer,
        'translated_from': ['mr-IN', 'hi-IN'],
        'translation_incomplete': true,
      });
      await tester.pumpWidget(_app(fn));
      await _settle(tester);
      expect(
        find.textContaining('translated from Marathi and Hindi into English'),
        findsOneWidget,
      );
      expect(find.textContaining('could not be translated'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an English note says nothing about translation', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_app(_Fn()));
      await _settle(tester);
      expect(find.textContaining('translated from'), findsNothing);
      expect(find.textContaining('Read by Sarvam AI from the note'), findsOne);
    });

    testWidgets('a refusal can be tried again', (tester) async {
      _phone(tester);
      final fn = _Fn(
        const CallableException('deadline-exceeded', 'DEADLINE_EXCEEDED'),
      );
      await tester.pumpWidget(_app(fn));
      await _settle(tester);
      expect(
        find.text('Sarvam took too long to read this page. Try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Try again'));
      await _settle(tester);
      expect(fn.calls.length, 2);
    });

    testWidgets('asks before the first page goes to Sarvam', (tester) async {
      _phone(tester);
      await SarvamConsent.set(false);
      final fn = _Fn();
      await tester.pumpWidget(_app(fn));
      await _settle(tester);
      expect(find.text('Read this note with Sarvam AI?'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await _settle(tester);
      expect(fn.calls.length, 1);
      expect(await SarvamConsent.granted, isTrue);
      expect(find.text('Structured output'), findsOneWidget);
    });

    testWidgets('without the clinic AI switched on, nothing is sent', (
      tester,
    ) async {
      _phone(tester);
      await AiConsent.set(false);
      final fn = _Fn();
      await tester.pumpWidget(_app(fn));
      await _settle(tester);
      expect(fn.calls, isEmpty);
      expect(find.textContaining('AI is off'), findsOneWidget);
    });
  });
}
