import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart'
    show ApptItem, ApptStatus;
import 'package:doctor_management_app/features/mobile/home_quick_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart'
    show showApptMenu;
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../../dashboard/dashboard_fixtures.dart' show fixturePatients;
import '../../golden_fonts.dart';

/// Booking on the phone also checks in who is here now. Pictures with
/// --dart-define=OUT=dir.
const _out = String.fromEnvironment('OUT');

class _Queue extends Fake implements QueueRepository {
  final checkedIn = <String>[];
  final urgent = <String>[];
  final admitted = <String>[];
  List<QueueEntry> line = [];

  @override
  Future<QueueEntry> makeUrgent({
    List<Visit> visits = const [],
    String? entryId,
  }) async {
    urgent.addAll([for (final v in visits) v.id, ?entryId]);
    return _token('u', QueueStatus.waiting);
  }

  @override
  Future<List<QueueEntry>> getTodaysQueue() async => line;

  @override
  Future<QueueEntry> callAndStart({
    String? entryId,
    bool allowConcurrent = false,
    bool announce = true,
  }) async {
    admitted.add(entryId!);
    return _token(entryId, QueueStatus.inConsultation);
  }

  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), null);

  @override
  Future<QueueEntry> checkIn({
    String? patientId,
    String? walkInName,
    String? walkInPhone,
    String? reason,
    QueuePriority priority = QueuePriority.normal,
    String? attendingDoctorUid,
    String? createdByUid,
  }) async {
    checkedIn.add(patientId!);
    final now = DateTime.now();
    return QueueEntry(
      id: 'q',
      patientId: patientId,
      tokenNumber: 4,
      queueDate: queueDateKeyFor(now),
      status: QueueStatus.waiting,
      checkedInAt: now,
      createdAt: now,
      updatedAt: now,
    );
  }
}

QueueEntry _token(String id, QueueStatus status) {
  final now = DateTime.now();
  return QueueEntry(
    id: id,
    tokenNumber: 1,
    queueDate: queueDateKeyFor(now),
    status: status,
    checkedInAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

class _Patients extends Fake implements PatientRepository {
  final saved = <Patient>[];
  @override
  Future<String> createPatient(Patient patient) async {
    saved.add(
      Patient(
        id: 'new',
        firstName: patient.firstName,
        lastName: patient.lastName,
        phone: patient.phone,
        gender: patient.gender,
        dateOfBirth: patient.dateOfBirth,
        diagnosis: patient.diagnosis,
        packageBalance: 0,
        isArchived: false,
        createdAt: patient.createdAt,
        updatedAt: patient.updatedAt,
      ),
    );
    return 'new';
  }

  @override
  Future<Patient?> getPatient(String id) async => saved.single;
}

class _Visits extends Fake implements VisitRepository {}

void main() {
  late _Queue queue;
  late _Patients patients;
  final edge = GlobalKey();

  setUp(() {
    queue = _Queue();
    patients = _Patients();
    ClinicSession.instance.setAccessForTesting(ClinicAccess.owner('dr'));
    PlanModules.instance.modules.value = ['appointments', 'queue'];
  });
  tearDown(() {
    ClinicSession.instance.setAccessForTesting(null);
    PlanModules.instance.modules.value = null;
  });

  Future<void> shot(WidgetTester t, String name) async {
    if (_out.isEmpty) return;
    await t.runAsync(() async {
      final box =
          edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await (await box.toImage(
        pixelRatio: 2,
      )).toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> open(
    WidgetTester t, {
    DateTime? day,
    Size size = const Size(360, 780),
    bool evening = false,
    ApptItem? menu,
  }) async {
    await loadGoldenFonts();
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = size * 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          queueRepositoryProvider.overrideWithValue(queue),
          patientRepositoryProvider.overrideWithValue(patients),
          visitRepositoryProvider.overrideWithValue(_Visits()),
          patientsStreamProvider.overrideWith(
            (_) => Stream.value(fixturePatients),
          ),
          todaysVisitsProvider.overrideWith((_) => Stream.value(<Visit>[])),
          allVisitsProvider.overrideWith((_) => Stream.value(<Visit>[])),
          visitsForPatientProvider.overrideWith(
            (_, _) => Stream.value(<Visit>[]),
          ),
          clinicDoctorsProvider.overrideWith((_) => Stream.value(const [])),
          advisorSnapshotProvider.overrideWithValue(null),
          isQueueFeatureEnabledProvider.overrideWithValue(true),
          todaysQueueProvider.overrideWith((_) => Stream.value(queue.line)),
          apptsNowProvider.overrideWithValue(DateTime.now()),
        ],
        child: RepaintBoundary(
          key: edge,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: evening ? CruTheme.evening() : CruTheme.day(),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => menu == null
                        ? openBookVisit(context, ref, day: day)
                        : showApptMenu(context, ref, menu),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    if (menu == null) expect(find.text('Book a visit for'), findsOneWidget);
  }

  for (final evening in [false, true]) {
    testWidgets('a new walk-in is saved and given a token, evening $evening', (
      t,
    ) async {
      await open(t, evening: evening);
      await t.tap(find.text('Quick add'));
      await t.pumpAndSettle();
      await shot(t, 'quick_add_${evening ? 'eve' : 'day'}');
      // No name: nothing is saved.
      await t.tap(find.text('Walk-in now'));
      await t.pumpAndSettle();
      expect(find.text('Enter a name'), findsOneWidget);
      await t.enterText(find.byType(EditableText).at(1), 'Ramesh Kale');
      await t.tap(find.text('Walk-in now'));
      await t.pumpAndSettle();
      expect(patients.saved.single.fullName, 'Ramesh Kale');
      expect(queue.checkedIn, ['new']);
      expect(find.text('Book a visit for'), findsNothing);
      expect(find.text('Ramesh Kale is checked in: Token #4'), findsOneWidget);
    });
  }

  testWidgets('Quick add, Book visit: on to the day and time', (t) async {
    await open(t);
    await t.tap(find.text('Quick add'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).at(1), 'Ramesh Kale');
    await t.tap(find.text('Book visit'));
    await t.pumpAndSettle();
    expect(queue.checkedIn, isEmpty);
    expect(find.text('Schedule session'), findsOneWidget);
  });

  testWidgets('a returning patient: Here now in the booking form', (t) async {
    await open(t);
    await t.tap(find.text('Priya Nair'));
    await t.pumpAndSettle();
    await shot(t, 'here_now_day');
    await t.tap(find.text('Here now'));
    await t.pumpAndSettle();
    expect(queue.checkedIn, ['priya']);
    expect(find.text('Schedule session'), findsNothing);
    expect(find.text('Priya Nair is checked in: Token #4'), findsOneWidget);
  });

  testWidgets('not from a later day, nor without the queue', (t) async {
    await open(t, day: DateTime.now().add(const Duration(days: 2)));
    await t.tap(find.text('Quick add'));
    await t.pumpAndSettle();
    expect(find.text('Walk-in now'), findsNothing);
    await t.tap(find.bySemanticsLabel('Close').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Priya Nair'));
    await t.pumpAndSettle();
    expect(find.text('Schedule session'), findsOneWidget);
    expect(find.text('Here now'), findsNothing);
  });

  for (final busy in [false, true]) {
    testWidgets('Urgent, see now from the menu, doctor busy $busy', (t) async {
      if (busy) queue.line = [_token('inside', QueueStatus.inConsultation)];
      final now = DateTime.now();
      final item = ApptItem(
        visit: Visit(
          id: 'v',
          doctorId: 'dr',
          patientId: 'priya',
          scheduledStart: now.add(const Duration(days: 1)),
          durationMinutes: 30,
          address: '',
          status: VisitStatus.scheduled,
          visitType: VisitType.clinic,
          createdAt: now,
          updatedAt: now,
        ),
        patient: null,
        status: ApptStatus.booked,
        name: 'Priya Nair',
        firstName: 'Priya',
        shortName: 'Priya N.',
        isNewPatient: false,
      );
      await open(t, menu: item);
      await shot(t, 'urgent_menu');
      await t.tap(find.text('Urgent, see now'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(queue.urgent, ['v']);
      expect(queue.admitted, busy ? isEmpty : ['u']);
      expect(
        find.text(
          busy ? 'Priya Nair is next in line.' : 'Started with Priya Nair.',
        ),
        findsOneWidget,
      );
      // The wait for the day's picture, which this test does not have.
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
    });
  }

  test('Check in leaves Home, except where nothing can be booked', () {
    List<String> ids(List<String> modules, {bool phone = true}) => [
      for (final a in homeQuickActions(modules, billing: true, phone: phone))
        a.id,
    ];
    expect(ids(['appointments', 'queue']), isNot(contains('checkin')));
    expect(ids(['appointments', 'queue']), contains('book'));
    expect(ids(['queue']), contains('checkin'));
    expect(ids(['appointments', 'queue'], phone: false), contains('checkin'));
  });
}
