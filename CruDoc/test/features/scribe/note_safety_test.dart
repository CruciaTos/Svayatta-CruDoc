/// What must never happen to a patient letter or a laid-out note, and what
/// must never reach the AI.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/data/visit_template_store.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';
import 'package:doctor_management_app/features/scribe/presentation/patient_letter_screen.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/features/scribe/services/scribe_rewrite_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

ConsultationNote _note(
  String notes, {
  List<NotedMedicine> medicines = const [],
  DateTime? followUpDate,
}) => ConsultationNote(
  id: 'n',
  doctorId: 'd',
  patientId: 'p',
  visitId: 'v',
  notes: notes,
  medicines: medicines,
  followUpDate: followUpDate,
  status: ConsultationNoteStatus.confirmed,
  confirmedByUid: 'd',
  createdAt: DateTime(2026, 11, 3),
);

LetterParts _parts(String notes) => letterPartsOf(_note(notes));

VisitTemplate _type(String id) =>
    builtInVisitTemplates.firstWhere((t) => t.id == 'builtin.$id');

/// A model that answers with [answer] of each part it was sent, and keeps
/// what was sent.
({ScribeRewriteService service, List<String> sent}) _model(
  String Function(String part) answer,
) {
  final sent = <String>[];
  final client = MockClient((req) async {
    final prompt =
        jsonDecode(req.body)['contents'][0]['parts'][0]['text'] as String;
    sent.add(prompt);
    final lines = prompt.split('\n');
    String part(String from, String? to) => lines
        .sublist(
          lines.indexOf(from) + 1,
          to == null ? lines.length : lines.indexOf(to) - 1,
        )
        .join('\n');
    final reply = prompt.startsWith('HEADINGS:')
        ? <String, Object>{'headings': <int>[]}
        : {
            'found': answer(part('FOUND:', 'DONE:')),
            'done': answer(part('DONE:', 'HOME:')),
            'home': answer(part('HOME:', null)),
          };
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': jsonEncode(reply)},
                ],
              },
            },
          ],
        }),
      ),
      200,
    );
  });
  return (
    service: ScribeRewriteService(
      client: GeminiJsonClient(
        apiKey: 'test-key',
        model: 'gemini-2.5-flash',
        httpClient: client,
      ),
    ),
    sent: sent,
  );
}

/// [word] standing on its own, in any script and case.
Matcher _hasWord(String word) => matches(
  RegExp(
    '(?<![\\p{L}\\p{M}\\p{N}])${RegExp.escape(word)}(?![\\p{L}\\p{M}\\p{N}])',
    caseSensitive: false,
    unicode: true,
  ),
);

class _NoAi implements ScribeRewriteService {
  int calls = 0;
  Completer<LetterParts>? wait;

  @override
  Future<LetterParts> plainLetter(
    LetterParts parts, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) {
    calls++;
    return wait?.future ?? Future.value(parts);
  }

  @override
  Future<String> layOut(
    String notes,
    VisitTemplate template, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async {
    calls++;
    return notes;
  }
}

final _patient = Patient(
  id: 'p',
  firstName: 'Om',
  lastName: 'Joshi',
  phone: '+91 98201 55678',
  email: 'om.j@mail.in',
  gender: 'male',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Widget _app(Widget home, ScribeRewriteService rewrite) => ProviderScope(
  overrides: [
    clinicAccessProvider.overrideWith(
      (_) => Stream.value(ClinicAccess.owner('d')),
    ),
    doctorIdentityProvider.overrideWithValue(
      const DoctorIdentity(fullName: 'Dr. Rao', clinicName: 'Smile Care'),
    ),
    allVisitsProvider.overrideWith((_) => Stream.value(const [])),
    visitTemplatesProvider.overrideWithValue(builtInVisitTemplates),
    scribeRewriteServiceProvider.overrideWithValue(rewrite),
  ],
  child: MaterialApp(
    theme: CruTheme.day(),
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => home)),
        child: const Text('open'),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
    await AiConsent.set(true);
  });

  group('what the letter takes from the note', () {
    test('medicines on the heading line, or with no blank line above', () {
      final one = _parts('Medicines: Amoxicillin 500 mg TDS for 5 days');
      expect(one.medicines, ['Amoxicillin 500 mg TDS for 5 days']);

      final two = _parts('Medicines: Amoxicillin 500 mg TDS\nTab PCM 650 SOS');
      expect(two.medicines, ['Amoxicillin 500 mg TDS', 'Tab PCM 650 SOS']);

      final run = _parts(
        'Assessment\nPulpitis 36\nMedicines\nAmoxicillin 500 mg TDS',
      );
      expect(run.found, ['Pulpitis 36']);
      expect(run.medicines, ['Amoxicillin 500 mg TDS']);

      final apart = _parts('Medicines\n\n- Amoxicillin 500 mg');
      expect(apart.medicines, ['Amoxicillin 500 mg']);
    });

    test('root canal headings and Aftercare are read, the rest is listed', () {
      final p = _parts(
        'Tooth\n36\n\nAnaesthetic\nNone\n\nCanals and lengths\nMB 21 mm\n\n'
        'Temporary filling\nCavit\n\nAftercare\nSoft food\n\n'
        'Plan\nCrown later\n\nPatient asked about braces.',
      );
      expect(p.found, ['Tooth: 36']);
      expect(p.done, [
        'Anaesthetic: None',
        'Canals and lengths: MB 21 mm',
        'Temporary filling: Cavit',
      ]);
      expect(p.home, ['Soft food']);
      expect(p.leftOut, ['Plan', 'Patient asked about braces.']);
    });

    test('a labelled line inside findings does not hide the ones after it', () {
      final p = _parts(
        'Examination\nHistory: diabetic\nPalpation: tender L4\nCaries 36',
      );
      expect(p.found, ['Palpation: tender L4', 'Caries 36']);
      expect(p.leftOut, ['History']);
    });

    test('allergies and past medicines are never medicines to take', () {
      for (final note in [
        'Medicine allergies\n- Penicillin',
        'Medication history\n- Warfarin, stopped in 2024',
        'Medicines\n\nAllergies\nPenicillin',
        'Medicines\n- Allergic to penicillin',
        'Medicines\nAllergies: Penicillin',
        'Medicines\nAllergies: Penicillin\nSulfa drugs',
      ]) {
        final p = _parts(note);
        expect(p.medicines, isEmpty, reason: note);
        expect(p.leftOut, isNotEmpty, reason: note);
      }
    });

    test('a dose typed over an older note wins over the old fields', () {
      final note = _note(
        'Subjective\nMedications: Amoxicillin 250 mg\n\n'
        'Plan\nAdvice: Soft diet\nFollow-up: 15 Nov 2026',
        medicines: const [NotedMedicine(name: 'Amoxicillin', dosage: '500 mg')],
        followUpDate: DateTime(2026, 11, 10),
      );
      final p = letterPartsOf(note);
      expect(p.medicines, ['Amoxicillin 250 mg']);
      expect(p.home, ['Soft diet']);
      expect(p.followUp, ['15 Nov 2026']);
    });

    test('an unsigned draft prescription is not a medicines list', () {
      final p = letterPartsOf(
        _note(
          'Draft prescription (not signed, prepared by the AI assistant). '
          'Review before issuing.\n- Amoxicillin 500 mg',
          medicines: const [
            NotedMedicine(name: 'Amoxicillin', dosage: '500 mg'),
          ],
        ),
      );
      expect(p.medicines, isEmpty);
      expect(p.leftOut.join(' '), contains('not signed'));
      expect(p.leftOut.join(' '), contains('Amoxicillin'));
    });

    test('a booking keeps what the note says about coming back', () {
      final text = composeLetter(
        parts: _parts(
          'Follow-up\nCome after 5 days for suture removal. Come at once if '
          'swelling increases',
        ),
        patientName: 'Om Joshi',
        visitDate: DateTime(2026, 11, 3),
        nextVisit: DateTime(2027, 3, 30, 11),
        followUpDate: DateTime(2026, 11, 8),
      );
      expect(text, contains('Booked: Tue 30 Mar 2027, 11:00 AM'));
      expect(text, contains('suture removal'));
      expect(text, contains('swelling increases'));
      expect(text, isNot(contains('8 Nov 2026')));
    });

    test('a dentist check-up has a Medicines heading', () {
      expect(_type('dentist.checkup').headings, contains('Medicines'));
    });
  });

  group('laying out a note', () {
    test('a heading that says something stays with its lines', () {
      final out = layOutNote(
        'Tooth 36\nDeep caries\n\nTooth 46\nFilling lost\n\nPain\n6/10',
        _type('dentist.checkup'),
        assigned: [2, 2, 1],
      );
      expect(out, contains('Teeth\n- Tooth 36: Deep caries'));
      expect(out, contains('- Tooth 46: Filling lost'));
      expect(out, contains('- Pain: 6/10'));
    });

    test('a line that is also a heading name is not thrown away', () {
      expect(
        dropEmptyHeadings(
          'Presenting complaint\nPain\n\n'
          'Treatment done\nCanals shaped\nTemporary filling',
          _type('dentist.rct').headings + const ['Pain'],
        ),
        'Presenting complaint\nPain\n\n'
        'Treatment done\nCanals shaped\nTemporary filling',
      );
      const hindi = 'तक्रार\nउजव्या दाढेत दुखते';
      expect(dropEmptyHeadings(hindi, const ['तक्रार']), hindi);
    });

    test('"None reported" is an answer and stays', () {
      for (final said in ['None reported', 'None', 'Nil', 'Not examined']) {
        expect(
          dropEmptyHeadings('Allergies\n$said', const ['Allergies']),
          'Allergies\n$said',
        );
      }
    });
  });

  group('what reaches the AI', () {
    const contacts = [
      '+91 98201 55678',
      'om.j@mail.in',
      '12 Shanti Nagar, Kothrud, Pune 411038',
    ];
    const secrets = [
      '98201',
      '55678',
      'om.j',
      'mail.in',
      'Shanti',
      'Nagar',
      'Kothrud',
      'Pune',
      '411038',
    ];

    test('no name, phone, email or address, and all of it comes back', () async {
      const found = [
        'Om has caries 36. OM JOSHI lives at Shanti Nagar, Kothrud.',
        'Reach on 98201-55678 or om.j@mail.in, Pune 411038.',
      ];
      final m = _model((part) => part);
      final out = await m.service.plainLetter(
        const LetterParts(found: found),
        patientNames: ['Om Joshi'],
        patientContacts: contacts,
      );
      final note = m.sent.single;
      expect(note, isNot(_hasWord('Om')));
      expect(note, isNot(_hasWord('Joshi')));
      for (final s in secrets) {
        expect(note, isNot(contains(s)), reason: s);
      }
      expect(out.found, found);

      await m.service.layOut(
        'History\n${found.join('\n')}',
        _type('dentist.checkup'),
        patientNames: ['Om Joshi'],
        patientContacts: contacts,
      );
      final layout = m.sent.last.split('LINES:').last;
      expect(layout, isNot(_hasWord('Om')));
      expect(layout, isNot(_hasWord('Joshi')));
      for (final s in secrets) {
        expect(layout, isNot(contains(s)), reason: s);
      }
    });

    test('a Devanagari name is taken out, with or without a suffix', () async {
      const found = ['ओम ला ताप आहे. ओमला जोशी म्हणतात 36.'];
      final m = _model((part) => part);
      final out = await m.service.plainLetter(
        const LetterParts(found: found),
        patientNames: ['ओम जोशी'],
      );
      expect(m.sent.single, isNot(contains('ओम')));
      expect(m.sent.single, isNot(contains('जोशी')));
      expect(out.found, found);
    });

    test('writing the name is not spelt in is not sent at all', () async {
      final m = _model((part) => part);
      await expectLater(
        m.service.plainLetter(
          const LetterParts(found: ['राहुल को दर्द है']),
          patientNames: ['Rahul Sharma'],
        ),
        throwsA(isA<AiKeptOnDevice>()),
      );
      await expectLater(
        m.service.layOut(
          'History\nराहुल को दर्द है',
          _type('dentist.checkup'),
          patientNames: ['Rahul Sharma'],
        ),
        throwsA(isA<AiKeptOnDevice>()),
      );
      expect(m.sent, isEmpty);
    });

    test('a medical word that is also a name, and a clinic number, '
        'come back', () async {
      final m = _model((part) => part.isEmpty ? '' : 'You: $part');
      final out = await m.service.plainLetter(
        const LetterParts(
          done: ['Mini implant placed at 36'],
          home: ['Call 9876543210 if bleeding does not stop'],
        ),
        patientNames: ['Mini Thomas'],
        patientContacts: ['0', 'na'],
      );
      expect(out.done, ['You: Mini implant placed at 36']);
      expect(out.home, ['You: Call 9876543210 if bleeding does not stop']);
      // A placeholder phone of "0" masks nothing.
      expect(m.sent.single, contains('at 36'));
    });

    test('a changed, added or dropped fact keeps the note’s words', () async {
      for (final (source, reply) in [
        ('Deep caries 36 and 46', 'You have deep decay in tooth 36.'),
        ('Rinse for 7 days', 'Rinse for 5 days.'),
        ('Do not chew on the left', 'Do not chew on the right.'),
        ('Caries 36', 'You have decay in lower tooth 36.'),
        ('Review on 10 Nov', 'Come back on 10 December.'),
        ('Mini implant at 36', 'An implant is at 36.'),
      ]) {
        final m = _model((part) => part.isEmpty ? '' : reply);
        final out = await m.service.plainLetter(
          LetterParts(found: [source]),
          patientNames: ['Mini Thomas'],
        );
        expect(out.found, [source], reason: reply);
        expect(out.keptAsWritten, ['What we found'], reason: reply);
      }
    });
  });

  testWidgets('a note with no patient record is laid out without AI', (
    tester,
  ) async {
    final ai = _NoAi();
    await tester.pumpWidget(
      _app(SessionNoteScreen(note: _note('History\nOm came with pain')), ai),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lay out by visit type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check-up'));
    await tester.pumpAndSettle();
    expect(ai.calls, 0);
    expect(find.text('Edit session note'), findsOneWidget);
    expect(find.textContaining('Laid out on this device'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('the letter says what is left out, and asks before an edited '
      'one is lost', (tester) async {
    await tester.pumpWidget(
      _app(
        PatientLetterScreen(
          note: _note('History\nPain for 2 days\n\nExamination\nCaries 36'),
          patient: _patient,
        ),
        _NoAi(),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Not in this letter: History.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'My own words.');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(PatientLetterScreen), findsNothing);
  });

  testWidgets('leaving while the AI is writing throws nothing', (tester) async {
    final ai = _NoAi()..wait = Completer<LetterParts>();
    await tester.pumpWidget(
      _app(
        PatientLetterScreen(
          note: _note('Examination\nCaries 36'),
          patient: _patient,
        ),
        ai,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    ai.wait!.complete(const LetterParts(found: ['Caries 36']));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
