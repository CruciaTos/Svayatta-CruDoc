import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/delay_messages.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/advisor/presentation/urgent_admit.dart';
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

class _Undo extends Fake implements RowUndo {
  _Undo(this.onApply);
  final VoidCallback onApply;
  @override
  Future<void> apply({VoidCallback? sync}) async => onApply();
}

class _Queue extends Fake implements QueueRepository {
  final undone = <String>[];
  final checkedIn = <String>[];
  final urgent = <String>[];
  final admitted = <String>[];
  List<QueueEntry> line = [];
  String? linked;
  QueueEntry token(String id, QueueStatus s) => _token(id, s, linked: linked);

  @override
  Future<QueueEntry> makeUrgent({
    List<Visit> visits = const [],
    String? entryId,
  }) async {
    urgent.addAll([for (final v in visits) v.id, ?entryId]);
    return token('u', QueueStatus.waiting);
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
    return token(entryId, QueueStatus.inConsultation);
  }

  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), _Undo(() => undone.add(visitIds.join())));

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

QueueEntry _token(String id, QueueStatus status, {String? linked}) {
  final now = DateTime.now();
  return QueueEntry(
    id: id,
    tokenNumber: 1,
    linkedVisitId: linked,
    priority: linked == null ? QueuePriority.normal : QueuePriority.urgent,
    consultationStartedAt: status == QueueStatus.inConsultation ? now : null,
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

class _Visits extends Fake implements VisitRepository {
  final quiet = <String>[];
  final tell = <String>[];
  final told = <String>[];
  @override
  Future<void> rescheduleVisit(
    String visitId, {
    required DateTime newStart,
    int? newDurationMinutes,
    bool acknowledgeOverlap = false,
    bool quiet = false,
    bool tell = false,
  }) async {
    if (quiet) this.quiet.add(visitId);
    if (tell) this.tell.add(visitId);
  }

  @override
  Future<void> markPatientTold(String visitId) async => told.add(visitId);
}

class _Launcher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

final launched = <String>[];

void main() {
  UrlLauncherPlatform.instance = _Launcher();
  late _Queue queue;
  late _Patients patients;
  late _Visits visits;
  final edge = GlobalKey();
  var byHand = false;
  SendChannels channels = (whatsApp: true, email: false);

  setUp(() {
    queue = _Queue();
    patients = _Patients();
    visits = _Visits();
    byHand = false;
    channels = (whatsApp: true, email: false);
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
    AdvisorSnapshot? day0,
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
          visitRepositoryProvider.overrideWithValue(visits),
          patientsStreamProvider.overrideWith(
            (_) => Stream.value(fixturePatients),
          ),
          todaysVisitsProvider.overrideWith((_) => Stream.value(<Visit>[])),
          allVisitsProvider.overrideWith((_) => Stream.value(<Visit>[])),
          visitsForPatientProvider.overrideWith(
            (_, _) => Stream.value(<Visit>[]),
          ),
          clinicDoctorsProvider.overrideWith((_) => Stream.value(const [])),
          advisorSnapshotProvider.overrideWithValue(day0),
          isQueueFeatureEnabledProvider.overrideWithValue(true),
          clinicCanProvider.overrideWith((_, _) => true),
          delayMessagesByHandProvider.overrideWith((_) => Stream.value(byHand)),
          sendChannelsProvider.overrideWith((_) async => channels),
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

  // The urgent visit takes [minutes]; three others follow at once.
  Future<void> urgentDay(WidgetTester t, int minutes) async {
    launched.clear();
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    Visit at(String id, String patient, DateTime when, int length) => Visit(
      id: id,
      doctorId: 'dr',
      patientId: patient,
      scheduledStart: when,
      durationMinutes: length,
      address: '',
      status: VisitStatus.scheduled,
      createdAt: now,
      updatedAt: now,
    );
    final urgent = at('v', 'priya', start, minutes);
    final others = [
      for (final p in fixturePatients.where((p) => p.id != 'priya').take(3))
        at('v-${p.id}', p.id, start.add(const Duration(minutes: 1)), 5),
    ];
    queue.linked = 'v';
    await open(
      t,
      menu: ApptItem(
        visit: urgent,
        patient: null,
        status: ApptStatus.booked,
        name: 'Priya Nair',
        firstName: 'Priya',
        shortName: 'Priya N.',
        isNewPatient: false,
      ),
      day0: AdvisorSnapshot(
        now: now,
        hours: const WorkingHours(clinic: {}, confirmed: false),
        visits: [urgent, ...others],
        patients: {
          for (final p in fixturePatients)
            p.id: AdvisorPatient(name: p.fullName),
        },
        queue: [queue.token('u', QueueStatus.inConsultation)],
      ),
    );
    await t.tap(find.text('Urgent, see now'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  }

  testWidgets('a short wait: moved quietly, one line, one Undo', (t) async {
    await urgentDay(t, 5);
    expect(visits.quiet, hasLength(3));
    expect(find.byType(UrgentShiftPanel), findsNothing);
    expect(
      find.textContaining('3 moved back, up to'),
      findsOneWidget,
    );
    await shot(t, 'shift_short');
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(queue.undone, [...visits.quiet.reversed, 'v']);
  });

  testWidgets('a long wait: the server messages everyone', (t) async {
    await urgentDay(t, 45);
    expect(visits.tell, hasLength(3));
    expect(visits.quiet, isEmpty);
    expect(find.byType(UrgentShiftPanel), findsNothing);
    expect(find.textContaining('They will be messaged.'), findsOneWidget);
    await shot(t, 'shift_auto');
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(queue.undone, [...visits.tell.reversed, 'v']);
  });

  testWidgets('a long wait with no channel: the doctor is asked', (t) async {
    channels = (whatsApp: false, email: false);
    await urgentDay(t, 45);
    expect(visits.tell, isEmpty);
    expect(find.text('WhatsApp 3 patients'), findsOneWidget);
  });

  test('who the server can reach', () {
    final p = fixturePatients.first;
    const both = (whatsApp: true, email: true);
    expect(canReach(both, null), isFalse);
    expect(canReach(both, p.copyWith(phone: '', email: '')), isFalse);
    expect(canReach(both, p.copyWith(phone: '', email: 'a@b.in')), isTrue);
    expect(
      canReach((whatsApp: true, email: false), p.copyWith(phone: '')),
      isFalse,
    );
    expect(
      canReach(
        (whatsApp: false, email: true),
        p.copyWith(phone: '9876543210', email: ''),
      ),
      isFalse,
    );
  });

  testWidgets('sent by hand: everyone ticked, one left out', (t) async {
    byHand = true;
    await urgentDay(t, 45);
    expect(visits.tell, isEmpty);
    expect(find.byType(UrgentShiftPanel), findsOneWidget);
    expect(find.text('WhatsApp 3 patients'), findsOneWidget);
    await shot(t, 'shift_long');
    await t.tap(find.byType(Checkbox).at(1));
    await t.pumpAndSettle();
    await t.tap(find.text('WhatsApp 2 patients'));
    await t.pumpAndSettle();
    expect(launched.single, contains('wa.me'));
    expect(visits.told, [visits.quiet[0]]);
    await shot(t, 'shift_next');
    await t.tap(find.textContaining('Next: '));
    await t.pumpAndSettle();
    expect(visits.told, [visits.quiet[0], visits.quiet[2]]);
    expect(find.text('Done'), findsOneWidget);
    // Only the one nobody messaged goes back.
    await t.tap(find.text('Undo times'));
    await t.pumpAndSettle();
    expect(queue.undone, [visits.quiet[1]]);
    expect(find.text('Time restored'), findsOneWidget);
  });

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
