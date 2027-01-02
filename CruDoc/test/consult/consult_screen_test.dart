import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/wrap_up_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/homeopathy/data/homeopathy_questions.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/homeopathy/data/repo/homeopathy_repository.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/messaging/data/providers/whatsapp_providers.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart'
    show activityUnreadProvider;
import 'package:doctor_management_app/features/mobile/mobile_home.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/data/repo/consultation_note_repository.dart';
import 'package:doctor_management_app/features/scribe/services/scribe_processing_service.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fixtures.dart' as f;
import '../patients/patients_fixtures.dart' show loadGoldenFonts;

/// The consultation from Home, start to finish. With
/// `--dart-define=OUT=dir` it also photographs every step.
const _out = String.fromEnvironment('OUT');

class _Records extends Fake implements DentalRecordsRepository {
  final rows = <String, DentalRecord>{};

  /// How long a read takes, and whether the next save goes wrong.
  Duration slow = Duration.zero;
  bool failsOnce = false;

  List<DentalRecord> of(String kind) => [
    for (final r in rows.values)
      if (r.kind == kind) r,
  ];

  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async {
    if (slow > Duration.zero) await Future<void>.delayed(slow);
    return [
      for (final r in rows.values)
        if (r.patientId == p && r.kind == k) r,
    ]..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
  }

  @override
  Future<void> save(String doctorId, DentalRecord r) async {
    if (failsOnce) {
      failsOnce = false;
      throw StateError('disk full');
    }
    rows[r.id] = r;
    DentalRecordsRepository.notifyRecordsChanged();
  }
}

/// One patient's case sheet, kept the way the phone keeps it.
class _Sheets extends Fake implements HomeopathyRepository {
  HomeopathyCaseSheet? sheet;
  final _changes = StreamController<void>.broadcast();

  /// No signal: the cloud never answers.
  bool offline = false;
  bool failsOnce = false;

  @override
  Future<HomeopathyCaseSheet?> getCaseSheetForPatient(String id) async => sheet;

  @override
  Stream<HomeopathyCaseSheet?> watchCaseSheetForPatient(String id) async* {
    if (offline && sheet == null) await Completer<void>().future;
    yield sheet;
    await for (final _ in _changes.stream) {
      yield sheet;
    }
  }

  @override
  Future<void> saveCaseSheet(HomeopathyCaseSheet s) async {
    if (failsOnce) {
      failsOnce = false;
      throw StateError('disk full');
    }
    // Through the stored form, as it would be on the phone.
    sheet = HomeopathyCaseSheet.fromMap(
      s.copyWith(updatedAt: DateTime.now()).toMap(),
    );
    _changes.add(null);
    if (offline) await Completer<void>().future;
  }
}

/// Nothing is recorded here: the recorder only has to open.
class _Notes extends Fake implements ConsultationNoteRepository {}

class _Writer extends Fake implements ScribeProcessingService {}

class _Patients extends Fake implements PatientRepository {
  final saved = <Map<String, dynamic>>[];

  @override
  Future<void> updatePatient(String id, Map<String, dynamic> data) async =>
      saved.add(data);
}

class _Queue extends Fake implements QueueRepository {
  _Queue(this.token);

  final ValueNotifier<QueueEntry> token;
  bool fails = false;

  void _to(QueueStatus s) => token.value = token.value.copyWith(status: s);

  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), null);

  @override
  Future<QueueEntry> callAndStart({
    String? entryId,
    bool allowConcurrent = false,
    bool announce = true,
  }) async {
    if (fails) throw StateError('taken');
    _to(QueueStatus.inConsultation);
    return token.value;
  }

  @override
  Future<QueueEntry> complete(String entryId) async {
    _to(QueueStatus.completed);
    return token.value;
  }
}

final _now = DateTime.now();
DateTime _daysAgo(int n) => _now.subtract(Duration(days: n));

Visit _visit(String id, DateTime at, VisitStatus status) => Visit(
  id: id,
  patientId: 'priya',
  scheduledStart: at,
  durationMinutes: 30,
  address: '',
  status: status,
  treatmentType: 'Knee pain',
  isPaid: status == VisitStatus.completed,
  amountCharged: 500,
  createdAt: at,
  updatedAt: at,
);

DentalRecord _record(String id, String kind, Map<String, dynamic> d, int ago) =>
    DentalRecord(
      id: id,
      patientId: 'priya',
      kind: kind,
      data: d,
      recordedAt: _daysAgo(ago),
      createdAt: _daysAgo(ago),
      updatedAt: _daysAgo(ago),
    );

/// Everything a returning patient was already asked.
List<DentalRecord> _asked() {
  final flags = {for (final f in kPhysioFlags) f.id: FlagAnswer.absent};
  return [
    _record('intake', RecKind.physioIntake, {'problem': 'Knee pain'}, 7),
    _record(
      'flags',
      RecKind.physioScreening,
      PhysioScreening.toData(answers: flags, note: ''),
      7,
    ),
    _record(
      'health',
      RecKind.physioHealth,
      HealthCheck.toData(
        answers: {for (final h in kHealthItems) h.id: FlagAnswer.absent},
        places: const {},
        medicines: '',
        surgeries: '',
        allergies: 'Latex',
        noAllergies: false,
        confirmedAt: _daysAgo(7),
      ),
      7,
    ),
  ];
}

class _World {
  _World(this.t, {required this.name, this.evening = false});

  final WidgetTester t;
  final String name;
  final bool evening;
  final records = _Records();
  final patients = _Patients();
  final sheets = _Sheets();
  final drafts = <ConsultationNote>[];
  final edge = GlobalKey();
  final token = ValueNotifier(
    QueueEntry(
      id: 'q',
      patientId: 'priya',
      tokenNumber: 4,
      queueDate: queueDateKeyFor(_now),
      status: QueueStatus.waiting,
      checkedInAt: _now.subtract(const Duration(minutes: 6)),
      arrivedAt: _now.subtract(const Duration(minutes: 6)),
      linkedVisitId: 'v',
      createdAt: _now,
      updatedAt: _now,
    ),
  );
  late final queue = _Queue(token);

  Stream<List<QueueEntry>> _tokens() async* {
    yield [token.value];
    yield* Stream.periodic(
      const Duration(milliseconds: 20),
      (_) => [token.value],
    );
  }

  Future<void> open({
    required Patient patient,
    bool returning = false,
    bool physio = true,
    bool homeopath = false,
    VisitStatus? schedule,
    Size size = const Size(411, 913),
  }) async {
    SharedPreferences.setMockInitialValues({});
    // The recorder's microphone, which a test does not have.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (_) async => null,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = size * 2;
    t.view.padding = const FakeViewPadding(top: 80, bottom: 48);
    t.view.viewPadding = const FakeViewPadding(top: 80, bottom: 48);
    addTearDown(t.view.reset);
    await loadGoldenFonts();
    final visits = [
      _visit('v', _now, schedule ?? VisitStatus.scheduled),
      if (returning) _visit('old', _daysAgo(7), VisitStatus.completed),
    ];
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dashboardNowProvider.overrideWithValue(_now),
          recentRevenueEntriesProvider.overrideWith((_) => Stream.value([])),
          medicinesStreamProvider.overrideWith((_) => Stream.value([])),
          doctorIdentityProvider.overrideWithValue(f.fixtureIdentity),
          todaysScribeNotesProvider.overrideWithValue([]),
          subscriptionInfoProvider.overrideWith(
            (_) => Stream.value(f.fixturePlan),
          ),
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('dr-deshpande')),
          ),
          activityUnreadProvider.overrideWithValue(false),
          adviceProvider.overrideWithValue(const []),
          isPhysiotherapyProvider.overrideWithValue(physio),
          isDentistProvider.overrideWithValue(false),
          if (homeopath)
            activeDoctorSpecialtyProvider.overrideWith(
              (_) => Stream.value(DoctorSpecialty.fromString('Homeopath')),
            ),
          homeopathyRepositoryProvider.overrideWithValue(sheets),
          dentalDoctorIdProvider.overrideWithValue('dr-deshpande'),
          dentalRecordsRepoProvider.overrideWithValue(records),
          patientRepositoryProvider.overrideWithValue(patients),
          queueRepositoryProvider.overrideWithValue(queue),
          patientFilesProvider.overrideWith((_, _) async => []),
          consultationNoteRepositoryProvider.overrideWithValue(_Notes()),
          scribeProcessingServiceProvider.overrideWithValue(_Writer()),
          sessionDraftsProvider.overrideWith((_, _) => Stream.value(drafts)),
          sessionHistoryProvider.overrideWith((_, _) => Stream.value([])),
          allVisitsProvider.overrideWith((_) => Stream.value(visits)),
          visitsForPatientProvider.overrideWith((_, _) => Stream.value(visits)),
          visitWhatsAppStatusProvider.overrideWith(
            (_, _) => Stream.value(null),
          ),
          patientsStreamProvider.overrideWith((_) => Stream.value([patient])),
          todaysQueueProvider.overrideWith((_) => _tokens()),
          allQueueProvider.overrideWith((_) => _tokens()),
        ],
        child: RepaintBoundary(
          key: edge,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: evening ? CruTheme.evening() : CruTheme.day(),
            home: Scaffold(
              backgroundColor: evening
                  ? CruColors.evening.canvas
                  : const Color(0xFFDCE8FF),
              body: schedule != null
                  ? const MobileScheduleScreen()
                  : const MobileHomeScreen(enabledModules: ['appointments']),
            ),
          ),
        ),
      ),
    );
    await settle();
    if (find.text('Not now').evaluate().isNotEmpty) {
      await t.tap(find.text('Not now'));
      await settle();
    }
    if (schedule != null) return;
    await t.ensureVisible(find.text('Start consultation'));
    await settle(4);
    await shot('0_home');
  }

  Future<void> settle([int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(String label) async {
    await t.tap(find.text(label).last);
    await settle(8);
  }

  Future<void> back() async {
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(8);
  }

  Future<void> start({bool frames = false}) async {
    await t.tap(find.text('Start consultation'));
    await t.pump();
    for (var i = 0; i < 6; i++) {
      await t.pump(Duration(milliseconds: i == 0 ? 1 : 16));
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      if (frames) await shot('1_grow_$i');
    }
    await settle(14);
  }

  Future<void> shot(String step) async {
    if (_out.isEmpty) return;
    await t.runAsync(() async {
      final img =
          await (edge.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 1.5);
      final b = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(_out).createSync(recursive: true);
      File('$_out/${name}_$step.png').writeAsBytesSync(b!.buffer.asUint8List());
    });
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  }

  bool get isOpen => find.byType(ConsultScreen).evaluate().isNotEmpty;
}

final _priya = f.fixturePatients.first;

void main() {
  testWidgets('a new patient is asked what is missing, then the session', (
    t,
  ) async {
    final w = _World(t, name: 'new');
    await w.open(
      patient: _priya.copyWith(phone: '', gender: ''),
    );
    await w.start(frames: true);
    expect(w.token.value.status, QueueStatus.inConsultation);
    expect(find.text('A few details first'), findsOneWidget);
    await w.shot('2_details');
    await t.enterText(find.byType(TextField).first, '9876543210');
    await w.tap('Female');
    await w.shot('2_details_filled');
    await w.tap('Next');
    expect(w.patients.saved.single, {
      'phone': '9876543210',
      'gender': 'Female',
    });
    await w.shot('3_story');
    expect(find.text('A few details first'), findsNothing);
    await w.tap('Ask the rest later');
    await w.shot('4_health');
    expect(w.records.of(RecKind.physioIntake), isEmpty);
    expect(find.text('Any health problems?'), findsOneWidget);
    await w.tap('Skip for now');
    expect(w.records.of(RecKind.physioHealth), isEmpty);
    await w.shot('5_safety');
    expect(find.text('Is it safe to treat?'), findsOneWidget);
    await w.tap('None of these');
    await w.shot('5_safety_2');
    await w.tap('None of these');
    final flags = PhysioScreening.fromRecord(
      w.records.of(RecKind.physioScreening).single,
    );
    expect(flags.answers.values.toSet(), {FlagAnswer.absent});
    await w.shot('6_papers');
    await w.tap('None with them');
    expect(find.text('Today’s session'), findsOneWidget);
    expect(find.text('What brings them in'), findsOneWidget);
    double top(String s) => t.getTopLeft(find.text(s)).dy;
    expect(top('What brings them in'), lessThan(top('Today’s session')));
    expect(top('Reports and papers'), lessThan(top('Today’s session')));
    expect(top('Today’s session'), lessThan(top('Record with AI Scribe')));
    expect(top('Record with AI Scribe'), lessThan(top('Treatment')));
    await w.shot('7_session');
    await w.close();
  });

  for (final evening in [false, true]) {
    testWidgets('a returning patient opens on the plan, evening $evening', (
      t,
    ) async {
      final w = _World(
        t,
        name: evening ? 'plan_eve' : 'plan',
        evening: evening,
      );
      for (final r in [
        ..._asked(),
        _record('plan', RecKind.sessionPlan, {
          'session': '',
          'from': 'old',
          'treatment': 'IFT on the right knee, 15 min',
          'exercises': 'Straight leg raise 3 x 10\nHeel slides 3 x 10',
          'check': 'Knee bend, was 95°',
        }, 7),
      ]) {
        w.records.rows[r.id] = r;
      }
      await w.open(patient: _priya, returning: true);
      await w.start(frames: true);
      expect(find.text('Planned for today'), findsOneWidget);
      expect(find.text('IFT on the right knee, 15 min'), findsOneWidget);
      expect(find.text('Allergy: Latex'), findsOneWidget);
      await w.shot('2_session');
      await w.tap('Finish session');
      expect(find.text('Next session'), findsOneWidget);
      expect(find.text('IFT on the right knee, 15 min'), findsNothing);
      await t.enterText(find.byType(TextField).first, 'Ultrasound');
      t.view.viewInsets = const FakeViewPadding(bottom: 640);
      await w.settle(3);
      await w.shot('3_next_keys');
      expect(t.getBottomLeft(find.text('Done')).dy, lessThan(913 - 320));
      t.view.resetViewInsets();
      await w.settle(3);
      await w.shot('3_next');
      await t.tap(find.text('Done'));
      for (var i = 0; i < 5; i++) {
        for (var k = 0; k < 4; k++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        await w.shot('4_shrink_$i');
      }
      await w.settle();
      await w.shot('5_home');
      expect(w.isOpen, isFalse);
      expect(w.token.value.status, QueueStatus.completed);
      final plans = w.records.of(RecKind.sessionPlan);
      expect(plans, hasLength(2));
      expect(w.records.rows['plan']!.str('session'), 'v');
      final next = plans.firstWhere((r) => r.id != 'plan');
      expect(next.str('treatment'), 'Ultrasound');
      expect((next.str('session'), next.str('from')), ('', 'v'));
      await w.close();
    });
  }

  testWidgets('without a plan the same fields are empty, and are kept', (
    t,
  ) async {
    final w = _World(t, name: 'empty');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    await w.open(patient: _priya, returning: true);
    await w.start();
    await w.tap('Record with AI Scribe');
    expect(find.text('Patient agreed, start recording'), findsOneWidget);
    await w.shot('1_scribe');
    await w.tap('Patient declined, don’t record');
    expect(find.text('Patient agreed, start recording'), findsNothing);
    expect(find.text('Today’s session'), findsOneWidget);
    for (final label in ['Treatment', 'Exercises', 'Check again']) {
      expect(find.text(label), findsOneWidget);
    }
    await w.shot('2_session');
    await t.enterText(find.byType(TextField).first, 'TENS');
    // Closed halfway: kept, and reopened from Home.
    await t.binding.handlePopRoute();
    await w.settle();
    expect(w.isOpen, isFalse);
    expect(w.records.of(RecKind.sessionPlan).single.str('treatment'), 'TENS');
    await w.shot('3_home');
    await w.tap('Back to Priya');
    await w.settle();
    expect(find.text('TENS'), findsOneWidget);
    // Finished somewhere else: the screen goes by itself.
    w.token.value = w.token.value.copyWith(status: QueueStatus.completed);
    await w.settle();
    expect(w.isOpen, isFalse);
    expect(w.records.of(RecKind.sessionPlan), hasLength(1));
    await w.close();
  });

  testWidgets('Open visit in Schedule opens the session without starting it', (
    t,
  ) async {
    final w = _World(t, name: 'schedule');
    w.token.value = w.token.value.copyWith(linkedVisitId: 'other');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    // Recorded earlier and not checked yet: listed on its own appointment.
    w.drafts.add(
      ConsultationNote(
        id: 'n',
        doctorId: 'dr-deshpande',
        patientId: 'priya',
        visitId: 'v',
        chiefComplaint: 'Knee follow-up',
        status: ConsultationNoteStatus.draft,
        createdAt: _now,
      ),
    );
    await w.open(
      patient: _priya,
      returning: true,
      schedule: VisitStatus.scheduled,
    );
    await w.tap(_priya.fullName);
    await w.shot('0_row');
    await t.tap(find.text('Open visit'));
    await t.pump();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 40));
      await w.shot('1_grow_$i');
    }
    await w.settle(14);
    expect(w.isOpen, isTrue);
    expect(find.text('Finish session'), findsNothing);
    expect(find.byTooltip('Payment Pending'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Record with AI Scribe'), findsOneWidget);
    expect(find.text('Knee follow-up'), findsOneWidget);
    await w.tap('Record with AI Scribe');
    expect(find.text('Patient consent'), findsOneWidget);
    await w.shot('2_scribe');
    await t.tap(find.bySemanticsLabel('Close').last);
    await w.settle();
    expect(find.text('Patient consent'), findsNothing);
    await t.enterText(find.byType(TextField).first, 'TENS');
    await w.shot('2_session');
    await w.tap('Save');
    await w.settle();
    expect(w.isOpen, isFalse);
    expect(w.token.value.status, QueueStatus.waiting);
    final plan = w.records.of(RecKind.sessionPlan).single;
    expect((plan.str('treatment'), plan.str('session')), ('TENS', 'v'));
    await w.shot('3_back');
    await w.tap('Open visit');
    await w.settle();
    expect(find.text('TENS'), findsOneWidget);
    await w.close();
  });

  testWidgets('a finished visit shows its own session and the next plan', (
    t,
  ) async {
    final w = _World(t, name: 'done');
    w.token.value = w.token.value.copyWith(status: QueueStatus.completed);
    for (final r in [
      ..._asked(),
      _record('own', RecKind.sessionPlan, {
        'session': 'v',
        'from': 'old',
        'treatment': 'IFT',
      }, 0),
      _record('other', RecKind.sessionPlan, {
        'session': '',
        'from': 'old',
        'treatment': 'Not this one',
      }, 0),
      _record('after', RecKind.sessionPlan, {
        'session': '',
        'from': 'v',
        'treatment': 'Ultrasound',
      }, 0),
    ]) {
      w.records.rows[r.id] = r;
    }
    // A long name: the pill and the payment go under it.
    final patient = _priya.copyWith(lastName: 'Venkataraman Subramanian');
    await w.open(
      patient: patient,
      returning: true,
      schedule: VisitStatus.completed,
    );
    await w.tap(patient.fullName);
    await w.tap('Open visit');
    await w.settle();
    await w.shot('1_session');
    expect(find.byTooltip('Paid'), findsOneWidget);
    expect(find.text('IFT'), findsOneWidget);
    expect(find.text('Ultrasound'), findsOneWidget);
    expect(find.text('Not this one'), findsNothing);
    await t.enterText(find.byType(TextField).first, 'IFT, 10 min');
    await w.tap('Save');
    await w.settle();
    expect(w.isOpen, isFalse);
    expect(w.records.rows['own']!.str('treatment'), 'IFT, 10 min');
    expect(w.records.rows['own']!.str('session'), 'v');
    expect(w.records.rows['other']!.str('session'), '');
    expect(w.token.value.status, QueueStatus.completed);

    // Nothing written for it: the plan waiting is not taken for its own.
    w.records.rows.remove('own');
    DentalRecordsRepository.notifyRecordsChanged();
    await w.settle();
    await w.tap('Open visit');
    await w.settle();
    expect(find.text('Not this one'), findsNothing);
    await w.close();
  });

  testWidgets('it goes back when the token could not be called', (t) async {
    final w = _World(t, name: 'fails');
    w.queue.fails = true;
    await w.open(patient: _priya);
    await w.start();
    expect(w.isOpen, isFalse);
    expect(find.text('Start consultation'), findsOneWidget);
    await w.close();
  });

  testWidgets('safety answers survive going back to the health check', (
    t,
  ) async {
    final w = _World(t, name: 'flags');
    w.records.slow = const Duration(milliseconds: 150);
    await w.open(patient: _priya);
    await w.start();
    await w.tap('Ask the rest later');
    await w.tap('Skip for now');
    expect(find.text('Is it safe to treat?'), findsOneWidget);
    await t.tap(find.text('Yes').first);
    await w.settle(3);
    await w.back();
    expect(find.text('Is it safe to treat?'), findsNothing);
    for (
      var i = 0;
      i < 12 && find.text('Is it safe to treat?').evaluate().isEmpty;
      i++
    ) {
      await w.tap(
        find.text('Any health problems?').evaluate().isNotEmpty
            ? 'Yes, go through the list'
            : find.text('None of these').evaluate().isNotEmpty
            ? 'None of these'
            : 'Next',
      );
    }
    expect(find.text('Is it safe to treat?'), findsOneWidget);
    final flags = PhysioScreening.fromRecord(
      w.records.of(RecKind.physioScreening).single,
    );
    expect(flags.hasRed, isTrue);
    expect(flags.answers['cancer-history'], FlagAnswer.absent);
    await w.close();
  });

  testWidgets('looking at the health check does not confirm it', (t) async {
    final w = _World(t, name: 'looked');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    final before = w.records.rows['health']!.str('confirmedAt');
    await w.open(patient: _priya, returning: true);
    await w.start();
    await w.tap('Any change in their health?');
    await w.back();
    expect(find.text('Any change in their health?'), findsOneWidget);
    expect(w.records.rows['health']!.str('confirmedAt'), before);
    await w.close();
  });

  testWidgets('a red flag alone is kept, and taken back again', (t) async {
    final w = _World(t, name: 'fever');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    FlagAnswer? fever() => PhysioScreening.fromRecord(
      w.records.of(RecKind.physioScreening).single,
    ).answers['fever-infection'];
    Future<void> tick() async {
      await w.tap('Any change in their health?');
      for (
        var i = 0;
        i < 8 && find.text('Fever or infection now').evaluate().isEmpty;
        i++
      ) {
        await w.tap('Next');
      }
      await w.tap('Fever or infection now');
    }

    await w.open(patient: _priya, returning: true);
    await w.start();
    await tick();
    for (
      var i = 0;
      i < 8 && find.text('Any change in their health?').evaluate().isEmpty;
      i++
    ) {
      await w.back();
    }
    expect(fever(), FlagAnswer.present);
    expect(find.text('Red flag: refer before treating'), findsOneWidget);
    await tick();
    await t.binding.handlePopRoute();
    await w.settle();
    expect(fever(), FlagAnswer.absent);
    await w.close();
  });

  testWidgets('a goal written before the story is not added twice', (t) async {
    final w = _World(t, name: 'goal');
    await w.open(patient: _priya);
    await w.start();
    Future<void> toGoal() async {
      for (
        var i = 0;
        i < 9 &&
            find.text('What do they want to get back to?').evaluate().isEmpty;
        i++
      ) {
        await w.tap('Next');
      }
    }

    await toGoal();
    await t.enterText(find.byType(TextField).last, 'Walk to the temple');
    await w.tap('Next');
    await w.back();
    await toGoal();
    expect(find.text('Walk to the temple'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Walk to the market');
    await w.tap('Next');
    expect(
      w.records.of(RecKind.physioGoal).single.str('text'),
      'Walk to the market',
    );
    await w.close();
  });

  testWidgets('a plan that could not be saved is saved on the next try', (
    t,
  ) async {
    final w = _World(t, name: 'retry');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    await w.open(patient: _priya, returning: true);
    await w.start();
    await t.enterText(find.byType(TextField).first, 'TENS');
    w.records.failsOnce = true;
    await w.tap('Finish session');
    expect(find.text('Next session'), findsNothing);
    await w.tap('Finish session');
    expect(find.text('Next session'), findsOneWidget);
    expect(w.records.of(RecKind.sessionPlan).single.str('treatment'), 'TENS');
    await w.close();
  });

  testWidgets('what is open above it is not closed when the visit ends', (
    t,
  ) async {
    final w = _World(t, name: 'above');
    for (final r in _asked()) {
      w.records.rows[r.id] = r;
    }
    await w.open(patient: _priya, returning: true);
    await w.start();
    final nav = Navigator.of(t.element(find.byType(ConsultScreen)));
    showDialog<void>(context: nav.context, builder: (_) => const Text('Rec'));
    await w.settle(4);
    w.token.value = w.token.value.copyWith(status: QueueStatus.completed);
    await w.settle();
    expect(find.text('Rec'), findsOneWidget);
    nav.pop();
    await w.settle();
    expect(w.isOpen, isFalse);
    await w.close();
  });

  testWidgets('on a small phone the field stays in sight while typing', (
    t,
  ) async {
    final w = _World(t, name: 'small');
    await w.open(patient: _priya, size: const Size(360, 640));
    await w.start();
    await t.ensureVisible(find.byType(TextField).first);
    await w.settle(3);
    await t.tap(find.byType(TextField).first);
    t.view.viewInsets = const FakeViewPadding(bottom: 560);
    await w.settle(5);
    await w.shot('keys');
    final field = t.getRect(find.byType(TextField).first);
    final button = t.getRect(find.text('Next').last);
    expect(field.bottom, lessThan(button.top));
    expect(field.top, greaterThan(40));
    t.view.resetViewInsets();
    await w.close();
  });

  testWidgets('a new homeopathy patient is asked for the case sheet', (
    t,
  ) async {
    final w = _World(t, name: 'homeopath');
    await w.open(patient: _priya, physio: false, homeopath: true);
    await w.start();
    expect(find.text('What brings them in?'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Itchy rash on both arms');
    await w.settle(3);
    await w.shot('01_problem');
    await w.tap('Next');
    await w.tap('Slowly');
    await w.tap('A few months');
    await w.shot('02_began');
    await w.tap('Next');
    await w.tap('Worry or stress');
    await w.shot('03_cause');
    await w.tap('Next');
    await w.tap('Itching');
    await w.shot('04_like');
    await w.tap('Next');
    await w.tap('Heat');
    await w.shot('05_changes');
    await w.tap('Next');
    expect(w.sheets.sheet!.chiefComplaint.complaint, 'Itchy rash on both arms');
    final id = w.sheets.sheet!.id;
    expect(id, isNotEmpty);

    expect(find.text('Heat and cold'), findsOneWidget);
    await w.tap('Heat');
    await w.shot('06_heat');
    await w.tap('Next');
    await w.tap('Drinks a lot at a time');
    await w.shot('07_thirst');
    await w.tap('Next');
    await t.tap(find.text('Sweets').first);
    await w.settle(8);
    await w.shot('08_food');
    await w.tap('Next');
    await w.shot('09_sleep');
    await w.tap('Next');
    expect(find.text('How are their periods?'), findsOneWidget);
    await w.shot('10_periods');
    await w.tap('Next');
    await w.tap('Anxious');
    await w.shot('11_nature');
    await w.tap('Next');
    await w.tap('The dark');
    await w.shot('12_fears');
    await w.tap('Next');

    expect(find.text('Any allergies?'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Penicillin');
    await w.settle(3);
    await w.shot('13_allergies');
    await w.tap('Next');
    await w.tap('Typhoid');
    await w.shot('14_past');
    await w.tap('Next');
    await w.tap('Asthma');
    await w.shot('15_family');
    await w.tap('Next');
    expect(find.text('Any reports with them?'), findsOneWidget);
    await w.tap('None with them');
    await w.shot('16_session');

    expect(find.text('Allergy: Penicillin'), findsOneWidget);
    expect(find.text('Not asked yet'), findsNothing);
    expect(find.text('Not taken yet'), findsNothing);
    final s = w.sheets.sheet!;
    expect(s.id, id);
    expect(s.overview.chiefProblem, 'Itchy rash on both arms');
    expect(s.chiefComplaint.onset, 'Slowly');
    expect(s.chiefComplaint.duration, 'A few months');
    expect(s.chiefComplaint.triggeringCauses, 'Worry or stress');
    expect(s.chiefComplaint.sensationDescription, 'Itching');
    expect(s.modalities.aggravatingFactors, 'Heat');
    expect(s.medicalHistory.pastIllnesses, 'Typhoid');
    expect(s.mentalEmotional.disposition, 'Anxious');
    expect(s.generalSymptoms.thermalState, HomeopathyThermalState.hot);
    expect(s.generalSymptoms.thirst, 'Thirsty - large quantities');
    expect(s.generalSymptoms.cravingsDesires, ['Sweets / Sugar']);
    expect(s.mentalEmotional.fears, ['Fear of Dark']);
    expect(s.medicalHistory.familyHistory, 'Asthma');
    expect(s.isCompleted, isFalse);
    await w.close();
  });

  testWidgets('a case sheet is added to, and never written over', (t) async {
    final w = _World(t, name: 'homeopath_more');
    HomeopathyCaseSheet base() => HomeopathyCaseSheet.empty(
      id: 's',
      patientId: 'priya',
      doctorId: 'dr-deshpande',
    );
    w.sheets.sheet = HomeoWords.problem.write(base(), 'Headache');
    await w.open(
      patient: _priya,
      returning: true,
      physio: false,
      homeopath: true,
    );
    await w.start();
    expect(find.text('What brings them in'), findsNothing);
    expect(find.text('Past and family health'), findsOneWidget);
    await w.tap('Body and mind');
    await w.tap('Cold');
    // Meanwhile a recording fills in something else.
    w.sheets.sheet = w.sheets.sheet!.copyWith(additionalNotes: 'From Scribe');
    w.sheets.failsOnce = true;
    await w.tap('Ask the rest later');
    expect(find.text('Heat and cold'), findsOneWidget);
    await w.tap('Ask the rest later');
    final s = w.sheets.sheet!;
    expect(s.id, 's');
    expect(s.generalSymptoms.thermalState, HomeopathyThermalState.chilly);
    expect(s.additionalNotes, 'From Scribe');
    expect(s.chiefComplaint.complaint, 'Headache');
    await w.tap('Past and family health');
    await w.tap('No allergies');
    await w.back();
    expect(w.sheets.sheet!.medicalHistory.allergies, 'None');
    expect(find.textContaining('Allergy:'), findsNothing);
    await w.close();
  });

  testWidgets('without a signal the homeopath can still ask and save', (
    t,
  ) async {
    final w = _World(t, name: 'homeopath_offline');
    w.sheets.offline = true;
    await w.open(patient: _priya, physio: false, homeopath: true);
    await w.start();
    await w.settle(30);
    expect(find.text('What brings them in?'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Cough');
    await w.tap('Ask the rest later');
    await w.settle(30);
    expect(find.text('Heat and cold'), findsOneWidget);
    expect(w.sheets.sheet!.chiefComplaint.complaint, 'Cough');
    await w.close();
  });
}
