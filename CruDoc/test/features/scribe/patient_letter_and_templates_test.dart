import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/models/physio_findings.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/data/visit_template_store.dart';
import 'package:doctor_management_app/features/scribe/domain/note_blocks.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';
import 'package:doctor_management_app/features/scribe/presentation/patient_letter_screen.dart';
import 'package:doctor_management_app/features/scribe/presentation/widgets/visit_type_picker.dart';
import 'package:doctor_management_app/features/scribe/services/scribe_rewrite_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

class _FakeRewrite implements ScribeRewriteService {
  _FakeRewrite({this.onPlain});

  final Future<LetterParts> Function(
    LetterParts parts,
    List<String> names,
    List<String> contacts,
  )?
  onPlain;

  @override
  Future<LetterParts> plainLetter(
    LetterParts parts, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async {
    if (onPlain != null) {
      return onPlain!(parts, patientNames, patientContacts);
    }
    return parts;
  }

  @override
  Future<String> layOut(
    String notes,
    VisitTemplate template, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async => layOutNote(notes, template);
}

class _FakeVisitTemplateStore extends VisitTemplateStore {
  _FakeVisitTemplateStore([List<VisitTemplate>? initial])
    : _items = List<VisitTemplate>.from(initial ?? const []);

  final List<VisitTemplate> _items;
  final _controller = StreamController<List<VisitTemplate>>.broadcast();

  List<VisitTemplate> get items => List.unmodifiable(_items);

  @override
  bool get canStore => true;

  @override
  Stream<List<VisitTemplate>> watch() async* {
    yield List<VisitTemplate>.from(_items);
    yield* _controller.stream;
  }

  @override
  Future<void> save(VisitTemplate t) async {
    final i = _items.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      _items[i] = t;
    } else {
      _items.add(t);
    }
    _controller.add(List<VisitTemplate>.from(_items));
  }

  @override
  Future<void> delete(String id) async {
    _items.removeWhere((x) => x.id == id);
    _controller.add(List<VisitTemplate>.from(_items));
  }

  Future<void> close() => _controller.close();
}

Patient _patient({
  String phone = '+91 98201 55678',
  String email = 'meenakshi.verma@clinicmail.in',
}) => Patient(
  id: 'pat-1',
  firstName: 'Meenakshi',
  lastName: 'Verma',
  phone: phone,
  email: email,
  gender: 'female',
  dateOfBirth: DateTime(1991, 4, 10),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ConsultationNote _confirmedNote({
  String notes = '',
  List<String> diagnoses = const [],
  List<NotedMedicine> medicines = const [],
  String advice = '',
  DateTime? followUpDate,
  PhysioFindings physio = PhysioFindings.empty,
  ConsultationNoteStatus status = ConsultationNoteStatus.confirmed,
}) => ConsultationNote(
  id: 'note-1',
  doctorId: 'doc-1',
  patientId: 'pat-1',
  visitId: 'visit-1',
  notes: notes,
  diagnosisSuggestions: diagnoses,
  medicines: medicines,
  advice: advice,
  followUpDate: followUpDate,
  physio: physio,
  status: status,
  confirmedByUid: status == ConsultationNoteStatus.confirmed ? 'doc-1' : null,
  createdAt: DateTime(2026, 11, 3, 10, 30),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ScribeRewriteService privacy and rules', () {
    test(
      'plainLetter and layOut strip patient name and contacts before HTTP call',
      () async {
        SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
        await AiConsent.set(true);

        final sentBodies = <String>[];
        var callCount = 0;
        final mockHttp = MockClient((req) async {
          sentBodies.add(req.body);
          callCount++;
          final prompt =
              (jsonDecode(req.body)['contents'][0]['parts'][0]['text'] as String)
                  .split('\n');
          String after(String title) => prompt[prompt.indexOf(title) + 1];
          final reply = callCount == 1
              ? {
                  'found': 'Simple: ${after('FOUND:')}',
                  'done': 'Simple: ${after('DONE:')}',
                  // Should be ignored because input `home` was empty.
                  'home': 'Invented extra home instruction.',
                }
              : {
                  'headings': [0, 3, 6],
                };
          return http.Response(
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
            200,
          );
        });

        final service = ScribeRewriteService(
          client: GeminiJsonClient(
            apiKey: 'test-key',
            model: 'gemini-2.5-flash',
            httpClient: mockHttp,
          ),
        );

        const names = ['Meenakshi Sundaram Verma'];
        const contacts = [
          '+91 98201 55678',
          '022-2654 7890',
          'meenakshi.verma@clinicmail.in',
        ];

        final letterOut = await service.plainLetter(
          const LetterParts(
            found: [
              'Ms. Meenakshi Verma (98201-55678) has caries tooth 36.',
            ],
            done: [
              'Temporary dressing placed; call 022 26547890 or meenakshi.verma@clinicmail.in.',
            ],
            medicines: ['Amoxicillin 500 mg, 1 tab thrice daily'],
            followUp: ['Next week'],
          ),
          patientNames: names,
          patientContacts: contacts,
        );

        // Everything taken out is put back exactly.
        expect(letterOut.found, [
          'Simple: Ms. Meenakshi Verma (98201-55678) has caries tooth 36.',
        ]);
        expect(letterOut.done, [
          'Simple: Temporary dressing placed; call 022 26547890 or '
              'meenakshi.verma@clinicmail.in.',
        ]);
        expect(letterOut.keptAsWritten, isEmpty);
        // Empty input section never takes hallucinated text from AI.
        expect(letterOut.home, isEmpty);
        expect(letterOut.medicines, ['Amoxicillin 500 mg, 1 tab thrice daily']);
        expect(letterOut.followUp, ['Next week']);

        const rawNote =
            'History\nMeenakshi Sundaram Verma came with tooth pain.\n\n'
            'Diagnosis\nPulpitis 36; call +91 98201 55678.\n\n'
            'Follow-up\nEmail meenakshi.verma@clinicmail.in in 5 days.';
        final dentalCheckup = builtInVisitTemplates.firstWhere(
          (t) => t.id == 'builtin.dentist.checkup',
        );
        final laidOut = await service.layOut(
          rawNote,
          dentalCheckup,
          patientNames: names,
          patientContacts: contacts,
        );
        expect(laidOut, contains('Presenting complaint'));
        expect(laidOut, contains('Gums'));
        expect(laidOut, contains('Treatment plan'));

        expect(sentBodies, hasLength(2));
        for (final body in sentBodies) {
          for (final secret in const [
            'Meenakshi',
            'Sundaram',
            'Verma',
            '98201',
            '55678',
            '2654',
            '7890',
            'meenakshi.verma',
            'clinicmail.in',
          ]) {
            expect(body, isNot(contains(secret)));
          }
        }
        // Medicines are not sent to AI for rewriting.
        expect(sentBodies.first, isNot(contains('Amoxicillin')));
      },
    );

    test('throws AiConsentRequired when AI consent is off', () async {
      SharedPreferences.setMockInitialValues({'ai.consent.v1': 'no'});
      await AiConsent.set(false);
      var called = false;
      final service = ScribeRewriteService(
        client: GeminiJsonClient(
          apiKey: 'test-key',
          model: 'gemini-2.5-flash',
          httpClient: MockClient((_) async {
            called = true;
            return http.Response('{}', 200);
          }),
        ),
      );

      await expectLater(
        service.plainLetter(const LetterParts(found: ['Caries 36'])),
        throwsA(isA<AiConsentRequired>()),
      );
      expect(called, isFalse);
    });
  });

  group('letterPartsOf and composeLetter', () {
    test('extracts sections across specialties and omits non-patient headings', () {
      final note = _confirmedNote(
        notes: '''
Presenting complaint
- Pain in lower left molar

Examination
- Deep caries 36

Procedure done
- Pulpectomy 36

Medicines
- Ibuprofen 400 mg as needed

Advice
- Soft diet today

Follow-up
- Review in 3 days
''',
      );
      final parts = letterPartsOf(note);
      expect(parts.found, ['Deep caries 36']);
      expect(parts.done, ['Pulpectomy 36']);
      expect(parts.medicines, ['Ibuprofen 400 mg as needed']);
      expect(parts.home, ['Soft diet today']);
      expect(parts.followUp, ['Review in 3 days']);
      // Complaint stays out of letter.
      expect(parts.found.join(), isNot(contains('Pain in lower left')));
    });

    test('reads older structured notes including physio tables and homeopathy remedies', () {
      final note = _confirmedNote(
        diagnoses: ['Lumbar strain'],
        advice: 'Ice pack 10 min',
        medicines: const [
          NotedMedicine(
            name: 'Arnica 30C',
            dosage: '4 pills',
            instructions: 'twice daily',
          ),
        ],
        followUpDate: DateTime(2026, 11, 10),
        physio: const PhysioFindings(
          tables: {
            'treatment': [
              {'intervention': 'IFT', 'details': 'Lower back', 'minutes': '15'},
            ],
            'homeExercises': [
              {'exercise': 'Cat-camel', 'dosage': '10 reps', 'frequency': '2x/day'},
            ],
          },
        ),
      );
      final parts = letterPartsOf(note);
      expect(parts.found, ['Lumbar strain']);
      expect(parts.done.single, contains('IFT'));
      expect(parts.home.first, 'Ice pack 10 min');
      expect(parts.home.last, contains('Cat-camel'));
      expect(parts.medicines.single, 'Arnica 30C, 4 pills, twice daily');

      // Booked nextVisit overrides followUpDate from the note.
      final text = composeLetter(
        parts: parts,
        patientName: 'Meenakshi Verma',
        visitDate: DateTime(2026, 11, 3),
        nextVisit: DateTime(2026, 11, 12, 11, 0),
        followUpDate: note.followUpDate,
        doctor: 'Dr. Rao',
        clinic: 'Care Clinic',
      );
      expect(text, startsWith('Dear Meenakshi Verma,'));
      expect(text, contains('12 Nov 2026, 11:00 AM'));
      expect(text, isNot(contains('10 Nov 2026')));
      expect(text, contains('Dr. Rao\nCare Clinic'));
    });

    test('LetterParts.isEmpty accounts for followUp and hasAiWork excludes meds/followUp', () {
      const onlyNext = LetterParts(followUp: ['Come next Friday']);
      expect(onlyNext.isEmpty, isFalse);
      expect(onlyNext.hasAiWork, isFalse);
      expect(const LetterParts().isEmpty, isTrue);
    });
  });

  group('PatientLetterScreen approval and fallback flow', () {
    Widget wrapScreen(
      ConsultationNote note, {
      required Patient patient,
      required ScribeRewriteService rewrite,
      ClinicAccess? access,
      List<Visit> visits = const [],
    }) {
      return ProviderScope(
        overrides: [
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(access ?? ClinicAccess.owner('doc-1')),
          ),
          doctorIdentityProvider.overrideWithValue(
            const DoctorIdentity(
              fullName: 'Dr. Ananya Rao',
              clinicName: 'Smile Care',
            ),
          ),
          allVisitsProvider.overrideWith((_) => Stream.value(visits)),
          scribeRewriteServiceProvider.overrideWithValue(rewrite),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: PatientLetterScreen(note: note, patient: patient),
        ),
      );
    }

    testWidgets(
      'AI draft requires explicit doctor approval before send actions appear and resets on edit',
      (tester) async {
        SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
        await AiConsent.set(true);

        final p = _patient();
        final note = _confirmedNote(
          notes: 'Examination\nCaries 36\n\nMedicines\nParacetamol 500 mg',
        );
        final rewrite = _FakeRewrite(
          onPlain: (parts, names, contacts) async {
            expect(names, ['Meenakshi Verma']);
            expect(contacts, [p.phone, p.email]);
            return parts.copyWith(found: ['You have tooth decay in tooth 36.']);
          },
        );

        await tester.pumpWidget(
          wrapScreen(note, patient: p, rewrite: rewrite),
        );
        await tester.pumpAndSettle();

        expect(find.text('AI draft'), findsOneWidget);
        expect(find.text('Approve letter'), findsOneWidget);
        expect(find.text('WhatsApp'), findsNothing);
        expect(find.text('Email'), findsNothing);
        expect(find.text('Print or PDF'), findsNothing);

        await tester.tap(find.text('Approve letter'));
        await tester.pumpAndSettle();

        expect(find.text('Approved'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);
        expect(find.text('Email'), findsOneWidget);
        expect(find.text('Print or PDF'), findsOneWidget);

        // Editing approved text clears approval so doctor must approve again.
        await tester.enterText(
          find.byType(TextField),
          'Edited letter before sending.',
        );
        await tester.pumpAndSettle();

        expect(find.text('Approved'), findsNothing);
        expect(find.text('Approve letter'), findsOneWidget);
        expect(find.text('WhatsApp'), findsNothing);
      },
    );

    testWidgets('falls back to device wording when AI consent is off', (tester) async {
      SharedPreferences.setMockInitialValues({'ai.consent.v1': 'no'});
      await AiConsent.set(false);

      final rewrite = _FakeRewrite(
        onPlain: (_, _, _) async => throw const AiConsentRequired(),
      );
      await tester.pumpWidget(
        wrapScreen(
          _confirmedNote(notes: 'Examination\nCaries 36'),
          patient: _patient(),
          rewrite: rewrite,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AI draft'), findsNothing);
      expect(
        find.textContaining('your note’s own wording'),
        findsOneWidget,
      );
      expect(find.text('Approve letter'), findsOneWidget);
    });

    testWidgets('unconfirmed draft note cannot be approved or edited', (tester) async {
      final rewrite = _FakeRewrite();
      await tester.pumpWidget(
        wrapScreen(
          _confirmedNote(
            notes: 'Examination\nCaries 36',
            status: ConsultationNoteStatus.draft,
          ),
          patient: _patient(),
          rewrite: rewrite,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Confirm this session note before writing a letter'),
        findsOneWidget,
      );
      expect(find.text('Approve letter'), findsNothing);
    });

    testWidgets('read-only staff cannot approve or edit letter', (tester) async {
      SharedPreferences.setMockInitialValues({'ai.consent.v1': 'no'});
      await AiConsent.set(false);

      const viewer = ClinicAccess(
        clinicId: 'c1',
        uid: 'u1',
        roleId: 'custom',
        roleName: 'Viewer',
        kind: MemberKind.staff,
        perms: {ClinicPermission.clinicalView},
      );
      await tester.pumpWidget(
        wrapScreen(
          _confirmedNote(notes: 'Examination\nCaries 36'),
          patient: _patient(),
          rewrite: _FakeRewrite(),
          access: viewer,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Approve letter'), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.enabled, isFalse);
    });
  });

  group('Visit templates domain and manager UI', () {
    test('built-ins exist per specialty and dropEmptyHeadings removes empty sections', () {
      for (final sp in const [
        VisitSpecialty.dentist,
        VisitSpecialty.physiotherapy,
        VisitSpecialty.homeopathy,
        VisitSpecialty.general,
      ]) {
        expect(visitTemplatesFor(sp, const []), isNotEmpty);
        expect(
          visitTemplatesFor(sp, const []).every((t) => t.specialty == sp),
          isTrue,
        );
      }

      // Tolerates newer/unknown map entries safely.
      expect(VisitTemplate.fromMap('x', 'bad'), isNull);
      expect(VisitTemplate.fromMap('x', {'name': '', 'headings': ['A']}), isNull);
      expect(
        VisitTemplate.fromMap('custom1', {
          'name': 'Recall',
          'headings': ['Teeth', 42, 'Gums'],
          'specialty': VisitSpecialty.dentist,
        })?.headings,
        ['Teeth', 'Gums'],
      );

      // Consecutive empty headings + placeholder values never steal or invent content.
      const headings = ['Teeth', 'Gums', 'Advice'];
      const raw = 'Teeth\nGums\nCaries 36 absent\nNot mentioned.\nAdvice\nBrush twice daily';
      final cleaned = dropEmptyHeadings(raw, headings);
      expect(cleaned, contains('Gums'));
      expect(cleaned, contains('Advice'));
      expect(cleaned, isNot(contains('Teeth')));
      expect(cleaned, isNot(contains('Not mentioned')));
    });

    test('layOutNote matches aliases and preserves loose or unmatched text', () {
      const tpl = VisitTemplate(
        id: 't1',
        name: 'Review',
        headings: ['Presenting complaint', 'Assessment', 'Follow-up'],
      );
      const raw =
          'Patient arrived on time.\n\n'
          'Chief complaint\nSensitivity to cold\n\n'
          'Diagnosis\nReversible pulpitis\n\n'
          'Extra note\nBring old X-ray';
      final out = layOutNote(raw, tpl);
      final blocks = noteBlocks(out);
      expect(blocks.first.heading, '');
      expect(blocks.first.lines, ['Patient arrived on time.']);
      expect(
        blocks.firstWhere((b) => b.heading == 'Presenting complaint').lines,
        ['Sensitivity to cold'],
      );
      expect(
        blocks.firstWhere((b) => b.heading == 'Assessment').lines,
        ['Reversible pulpitis'],
      );
      expect(
        blocks.firstWhere((b) => b.heading == 'Extra note').lines,
        ['Bring old X-ray'],
      );
      expect(blocks.any((b) => b.heading == 'Follow-up'), isFalse);
    });

    testWidgets('clinic can add, rename/edit and delete custom visit types', (
      tester,
    ) async {
      final store = _FakeVisitTemplateStore();
      addTearDown(store.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clinicAccessProvider.overrideWith(
              (_) => Stream.value(ClinicAccess.owner('doc-1')),
            ),
            visitTemplateStoreProvider.overrideWithValue(store),
            visitSpecialtyProvider.overrideWithValue(VisitSpecialty.dentist),
          ],
          child: MaterialApp(
            theme: CruTheme.day(),
            home: Scaffold(
              body: VisitTypePicker(
                selected: null,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open manager via "Edit types".
      await tester.tap(find.text('Edit types'));
      await tester.pumpAndSettle();

      // Add new custom type.
      await tester.tap(find.text('New visit type'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(CruTextField, 'Name'),
          matching: find.byType(TextField),
        ),
        'Implant review',
      );
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(CruTextField, 'Headings, one on each line'),
          matching: find.byType(TextField),
        ),
        'Site\nAdvice',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(store.items.length, 1);
      expect(store.items.single.name, 'Implant review');
      expect(find.text('Implant review'), findsWidgets);

      // Edit/rename via popup menu -> Edit.
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(CruTextField, 'Name'),
          matching: find.byType(TextField),
        ),
        'Implant check',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(store.items.single.name, 'Implant check');
      expect(find.text('Implant check'), findsWidgets);

      // Delete via popup menu -> Delete -> confirm.
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(store.items, isEmpty);
      expect(find.text('Implant check'), findsNothing);
    });

    testWidgets('selecting a visit type notifies caller', (tester) async {
      final store = _FakeVisitTemplateStore(const [
        VisitTemplate(
          id: 'c1',
          name: 'Surgical review',
          headings: ['Site', 'Advice'],
          specialty: VisitSpecialty.dentist,
        ),
      ]);
      addTearDown(store.close);
      VisitTemplate? selected;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            clinicAccessProvider.overrideWith(
              (_) => Stream.value(ClinicAccess.owner('doc-1')),
            ),
            visitTemplateStoreProvider.overrideWithValue(store),
            visitSpecialtyProvider.overrideWithValue(VisitSpecialty.dentist),
          ],
          child: MaterialApp(
            theme: CruTheme.day(),
            home: Scaffold(
              body: VisitTypePicker(
                selected: null,
                onSelected: (v) => selected = v,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Surgical review'));
      await tester.pump();
      expect(selected?.id, 'c1');
    });
  });
}
