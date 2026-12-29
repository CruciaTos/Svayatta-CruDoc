import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/doctor_work_card.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/data/visit_template_store.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';
import 'package:doctor_management_app/features/scribe/presentation/patient_letter_screen.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/features/scribe/presentation/widgets/visit_type_picker.dart';
import 'package:doctor_management_app/features/scribe/services/scribe_rewrite_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Photographs the letter to the patient, the note screen, the visit types,
/// the morning list and the doctor numbers. Made-up records, for looking
/// only. Run alone:
///   flutter test test/tool/letter_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

/// Stands in for the AI: the same parts, so the screen shows its AI draft.
class _Rewrite implements ScribeRewriteService {
  @override
  Future<LetterParts> plainLetter(
    LetterParts parts, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async => parts.copyWith(found: [...parts.found]);

  @override
  Future<String> layOut(
    String notes,
    VisitTemplate template, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async => layOutNote(notes, template);
}

class _Store extends VisitTemplateStore {
  const _Store();
  @override
  bool get canStore => true;
  @override
  Stream<List<VisitTemplate>> watch() => Stream.value(const [
    VisitTemplate(
      id: 'own',
      name: 'Crown fitting',
      specialty: VisitSpecialty.dentist,
      headings: ['Tooth', 'Fit and bite', 'Advice', 'Follow-up'],
    ),
  ]);
}

final _patient = Patient(
  id: 'p',
  firstName: 'Test',
  lastName: 'Patient',
  phone: '9000000000',
  email: 'test@example.com',
  gender: 'female',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

final _note = ConsultationNote(
  id: 'n',
  doctorId: 'd',
  patientId: 'p',
  visitId: 'v',
  status: ConsultationNoteStatus.confirmed,
  confirmedByUid: 'd',
  chiefComplaint: 'Pain in a lower left tooth',
  notes:
      'Presenting complaint\n- Pain on chewing for a week\n\n'
      'Examination\n- Deep decay on 36, tender on tapping\n\n'
      'Treatment given\n- Root canal opened on 36\n\n'
      'Medicines\n- Tab PCM 650 1-0-1 x 3 days\n\n'
      'Advice\n- Do not chew on the left side until the next sitting',
  createdAt: DateTime(2026, 11, 3, 11),
);

Visit _visit(String id, String patient, DateTime at, String doctor, VisitStatus s) =>
    Visit.fromMap({
      'patientId': patient,
    }, id: id).copyWith(
      scheduledStart: at,
      attendingDoctorUid: doctor,
      status: s,
    );

ClinicMember _doctor(String uid, String name) => ClinicMember.fromMap(uid, {
  'name': name,
  'kind': 'doctor',
  'active': true,
});

void main() {
  final key = GlobalKey();

  Future<void> ready() async {
    Directory(_out).createSync(recursive: true);
    SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
    final geist = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      geist.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await geist.load();
    for (final (f, file) in const [
      ('PhosphorRegular', 'Phosphor'),
      ('PhosphorFill', 'Phosphor-Fill'),
    ]) {
      await (FontLoader('packages/crudoc_shared/$f')..addFont(
            rootBundle.load(
              'packages/crudoc_shared/lib/fonts/phosphor/$file.ttf',
            ),
          ))
          .load();
    }
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> photo(WidgetTester t, String name, double ratio) async {
    expect(t.takeException(), isNull, reason: name);
    await t.runAsync(() async {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: ratio);
      final b = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(b!.buffer.asUint8List());
      image.dispose();
    });
  }

  final now = DateTime.now();
  Widget app(Widget home, {required bool dark}) => ProviderScope(
    overrides: [
      clinicAccessProvider.overrideWith(
        (_) => Stream.value(ClinicAccess.owner('d')),
      ),
      dashboardNowProvider.overrideWithValue(now),
      patientsStreamProvider.overrideWith((_) => Stream.value([_patient])),
      workingHoursProvider.overrideWithValue(
        WorkingHours(clinic: const {}, confirmed: true),
      ),
      doctorIdentityProvider.overrideWithValue(
        const DoctorIdentity(
          fullName: 'Dr. Test Dentist',
          clinicName: 'Test Clinic',
        ),
      ),
      scribeRewriteServiceProvider.overrideWithValue(_Rewrite()),
      visitTemplateStoreProvider.overrideWithValue(const _Store()),
      visitSpecialtyProvider.overrideWithValue(VisitSpecialty.dentist),
      allVisitsProvider.overrideWith(
        (_) => Stream.value([
          _visit('1', 'p', now, 'd', VisitStatus.completed),
          _visit('2', 'q', now, 'e', VisitStatus.completed),
          _visit('3', 'r', now, '', VisitStatus.completed),
          _visit(
            '4',
            'p',
            now.add(const Duration(days: 7)),
            'd',
            VisitStatus.scheduled,
          ),
        ]),
      ),
      clinicDoctorsProvider.overrideWith(
        (_) => Stream.value([
          _doctor('d', 'Dr. Test Dentist'),
          _doctor('e', 'Dr. Second Dentist'),
        ]),
      ),
      recentRevenueEntriesProvider.overrideWith((_) => Stream.value(const [])),
      radStudiesProvider.overrideWith((_) async => const <RadStudy>[]),
      radReportsProvider.overrideWith(
        (_) async => [
          RadReport.fromJson({
            'id': 'a',
            'status': 'finalised',
            'signedBy': 'Dr. Test Dentist',
            'signedAt': now.millisecondsSinceEpoch,
          }),
        ],
      ),
    ],
    child: RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? CruTheme.evening() : CruTheme.day(),
        home: home,
      ),
    ),
  );

  for (final (name, phone, dark) in const [
    ('phone', true, false),
    ('phone_dark', true, true),
    ('pc', false, false),
    ('pc_dark', false, true),
  ]) {
    void size(WidgetTester t) {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view
        ..physicalSize = phone ? const Size(412, 915) : const Size(1280, 860)
        ..devicePixelRatio = 1;
    }

    Future<void> done(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }

    testWidgets('letter $name', skip: _out.isEmpty, (t) async {
      size(t);
      await t.runAsync(ready);
      await t.pumpWidget(
        app(PatientLetterScreen(note: _note, patient: _patient), dark: dark),
      );
      await settle(t);
      await photo(t, 'letter_$name', phone ? 2 : 1);
      await t.tap(find.text('Approve letter'));
      await settle(t);
      await photo(t, 'letter_approved_$name', phone ? 2 : 1);
      await done(t);
    });

    testWidgets('note and types $name', skip: _out.isEmpty, (t) async {
      size(t);
      await t.runAsync(ready);
      await t.pumpWidget(
        app(
          Theme(
            data: dark ? CruTheme.evening() : CruTheme.day(),
            child: SessionNoteScreen(note: _note, patient: _patient),
          ),
          dark: dark,
        ),
      );
      await settle(t);
      await photo(t, 'note_$name', phone ? 2 : 1);
      await t.pumpWidget(
        app(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        VisitTypePicker(selected: null, onSelected: (_) {}),
                        const SizedBox(height: 24),
                        TextButton(
                          onPressed: () => showVisitTypeManager(context),
                          child: const Text('manage'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          dark: dark,
        ),
      );
      await settle(t);
      await photo(t, 'picker_$name', phone ? 2 : 1);
      await t.tap(find.text('manage'));
      await settle(t);
      await photo(t, 'types_$name', phone ? 2 : 1);
      await t.tap(find.text('New visit type'));
      await settle(t);
      await photo(t, 'type_new_$name', phone ? 2 : 1);
      await done(t);
    });

    testWidgets('morning and numbers $name', skip: _out.isEmpty, (t) async {
      size(t);
      await t.runAsync(ready);
      final today = DateTime(2026, 11, 3);
      final advice = advise(
        AdvisorSnapshot(
          dentist: true,
          now: today.add(const Duration(hours: 8)),
          hours: WorkingHours(clinic: const {}, confirmed: true),
          visits: [
            _visit(
              'v1',
              'p',
              today.add(const Duration(hours: 10, minutes: 30)),
              '',
              VisitStatus.scheduled,
            ),
          ],
          queue: const [],
          patients: const {'p': AdvisorPatient(name: 'Test Patient')},
          untreated: [
            UntreatedPatient(
              patientId: 'p',
              items: [
                UntreatedItem(
                  key: 'k',
                  group: UntreatedGroup.noPlan,
                  label: 'Decay',
                  teeth: const ['36'],
                  since: DateTime(2026, 9, 1),
                  rank: 2,
                  older: false,
                ),
              ],
            ),
          ],
        ),
      ).singleWhere((a) => a.kind == AdviceKind.openWorkToday);
      await t.pumpWidget(
        app(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 384),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const DoctorWorkCard(),
                      TextButton(
                        onPressed: () => showAdviceSheet(context, advice),
                        child: const Text('open'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          dark: dark,
        ),
      );
      await settle(t);
      await photo(t, 'numbers_$name', phone ? 2 : 1);
      await t.tap(find.text('open'));
      await settle(t);
      await photo(t, 'morning_$name', phone ? 2 : 1);
      await done(t);
    });
  }
}
