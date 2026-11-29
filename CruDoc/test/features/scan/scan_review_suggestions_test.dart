import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/data/scan_read_queue.dart';
import 'package:doctor_management_app/features/scan/data/suggest/note_suggester.dart';
import 'package:doctor_management_app/features/scan/presentation/document_camera_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_review_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_suggestion_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// ───────────────────────── Fixtures ─────────────────────────

final _created = DateTime(2024, 1, 5);

Patient _patient(
  String id,
  String first,
  String last, {
  String gender = 'Female',
  int born = 1990,
  String phone = '',
}) => Patient(
  id: id,
  firstName: first,
  lastName: last,
  phone: phone,
  gender: gender,
  dateOfBirth: DateTime(born, 3, 2),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: _created,
  updatedAt: _created,
);

final _asha = _patient('asha', 'Asha', 'Patil', phone: '9811112222');
final _ravi = _patient('ravi', 'Ravi', 'Kumar', gender: 'Male', born: 1975);

OcrPage _page(List<String> lines) =>
    OcrPage(lines: [for (final l in lines) OcrLine(l)]);

OcrPage _slip(String name) => _page([
  'Patient Name: $name',
  'C/O pain in lower right molar since 3 days',
  'Advice: Root canal treatment of 46',
  'Tab Amoxicillin 500 mg 1-0-1 for 5 days',
]);

final _ashaSlip = _slip('Asha Patil');
final _blank = _page(const []);

ScannedPage _photo([int width = 600, int height = 800]) {
  final picture = img.Image(width: width, height: height)
    ..clear(img.ColorRgb8(240, 240, 236));
  final jpeg = img.encodeJpg(picture, quality: 60);
  return ScannedPage(jpeg: jpeg, thumb: jpeg, width: width, height: height);
}

class _Engine implements OcrEngine {
  _Engine(this.answer);

  FutureOr<OcrPage> Function(Uint8List jpeg) answer;
  final reads = <Uint8List>[];
  int running = 0;
  int most = 0;
  bool closed = false;

  @override
  Future<OcrPage> read(Uint8List jpeg) async {
    reads.add(jpeg);
    running++;
    if (running > most) most = running;
    try {
      return await answer(jpeg);
    } finally {
      running--;
    }
  }

  @override
  Future<void> close() async => closed = true;
}

/// Sarvam through a stand-in for the Cloud Function.
class _Sarvam {
  int calls = 0;
  Object? failure;
  Completer<void>? hold;
  Map<String, dynamic> reply = _longReply;

  late final reader = SarvamScanReader(
    call: (name, data) async {
      calls++;
      await hold?.future;
      if (failure case final f?) throw f;
      return reply;
    },
  );
}

final _clinicalLines = [
  for (var i = 1; i <= 12; i++)
    'Tooth $i: composite filling advised, review after $i weeks',
];

final _longReply = <String, dynamic>{
  'page_text': ['Patient Name: Asha Patil', ..._clinicalLines].join('\n'),
  'patient_name': 'Asha Patil',
  'clinical_lines': _clinicalLines,
};

class _Repo extends Fake implements PatientRepository {
  Patient? made;

  @override
  Future<String> createPatient(Patient patient) async {
    made = _patient('new', patient.firstName, patient.lastName);
    return 'new';
  }

  @override
  Future<Patient?> getPatient(String id) async => made;
}

Widget _app({
  required _Engine? engine,
  required List<ScannedPage> pages,
  List<Patient>? patients,
  Stream<List<Patient>>? patientStream,
  _Sarvam? sarvam,
  Patient? patient,
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: [
    scanOcrEngineProvider.overrideWithValue(() => engine),
    scanSarvamReaderProvider.overrideWithValue((sarvam ?? _Sarvam()).reader),
    scanOwnDetailsProvider.overrideWithValue((
      names: const <String>[],
      phones: const <String>[],
    )),
    patientsStreamProvider.overrideWith(
      (ref) => patientStream ?? Stream.value(patients ?? [_asha, _ravi]),
    ),
    ...overrides,
  ],
  child: MaterialApp(
    theme: CruTheme.day(),
    home: ScanReviewPage(
      pages: pages,
      patient: patient,
      inventory: false,
      revenue: false,
    ),
  ),
);

void _phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

/// Long enough for readings and motion; a spinner never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A turned picture is made on another isolate, which needs real time.
Future<void> _settleTurned(WidgetTester tester, bool Function() until) async {
  for (var i = 0; i < 100 && !until(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _settle(tester);
}

Future<void> _openNote(WidgetTester tester) async {
  final suggested = find.text('Suggested note');
  // The neighbouring photo is built too; the first is the one in view.
  await tester.tap(
    (suggested.evaluate().isNotEmpty ? suggested : find.text('Add note')).first,
  );
  await _settle(tester);
}

TextField _field(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField));

String _note(WidgetTester tester) => _field(tester).controller!.text;

Future<void> _tapTooltip(WidgetTester tester, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip));
  await _settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    ClinicSession.instance.setAccessForTesting(ClinicAccess.owner('doc'));
  });
  tearDown(() => ClinicSession.instance.setAccessForTesting(null));

  group('patient', () {
    testWidgets('is only suggested until tapped', (tester) async {
      _phone(tester);
      final engine = _Engine((_) => _ashaSlip);
      await tester.pumpWidget(_app(engine: engine, pages: [_photo()]));
      await _settle(tester);

      expect(find.text('Asha Patil?'), findsOneWidget);
      expect(find.text('Assign patient'), findsOneWidget);
      expect(find.text('ASSIGN A PATIENT TO SAVE'), findsOneWidget);

      await tester.tap(find.text('Asha Patil?'));
      await _settle(tester);

      expect(find.text('Asha Patil?'), findsNothing);
      expect(find.text('Assign patient'), findsNothing);
      expect(find.text('Asha Patil'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(engine.closed, isTrue);
    });

    testWidgets('is matched when the patients arrive, and again when they '
        'change', (tester) async {
      _phone(tester);
      final patients = StreamController<List<Patient>>();
      addTearDown(patients.close);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo()],
          patientStream: patients.stream,
        ),
      );
      await _settle(tester);
      expect(find.textContaining('?'), findsNothing);
      expect(find.textContaining('Add "'), findsNothing);

      patients.add([_ravi]);
      await _settle(tester);
      expect(find.text('Add "Asha Patil"'), findsOneWidget);

      patients.add([_ravi, _asha]);
      await _settle(tester);
      expect(find.text('Asha Patil?'), findsOneWidget);
      expect(find.text('Add "Asha Patil"'), findsNothing);
    });

    testWidgets('chosen before the reading finishes is not overridden', (
      tester,
    ) async {
      _phone(tester);
      final reading = Completer<OcrPage>();
      await tester.pumpWidget(
        _app(engine: _Engine((_) => reading.future), pages: [_photo()]),
      );
      await _settle(tester);
      await tester.tap(find.text('Assign patient'));
      await _settle(tester);
      await tester.tap(find.text('Ravi Kumar'));
      await _settle(tester);

      reading.complete(_ashaSlip);
      await _settle(tester);

      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('Asha Patil?'), findsNothing);
      expect(find.text('Page says Asha Patil'), findsOneWidget);
    });

    testWidgets('choices open a sheet', (tester) async {
      _phone(tester);
      final twin = _patient(
        'asha2',
        'Asha',
        'Patil',
        born: 1960,
        phone: '9822223333',
      );
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo()],
          patients: [_asha, twin, _ravi],
        ),
      );
      await _settle(tester);

      await tester.tap(find.text('2 possible patients'));
      await _settle(tester);
      expect(find.textContaining('••••2222'), findsOneWidget);
      expect(find.textContaining('••••3333'), findsOneWidget);
      expect(find.textContaining('Name matches'), findsNWidgets(2));
      expect(find.textContaining('yrs · Female'), findsNWidgets(2));

      await tester.tap(find.textContaining('••••3333'));
      await _settle(tester);
      expect(find.text('2 possible patients'), findsNothing);
      expect(find.text('Asha Patil'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
    });

    testWidgets('a new name opens quick add, then is assigned', (tester) async {
      _phone(tester);
      final repo = _Repo();
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _slip('Zoya Fernandes')),
          pages: [_photo()],
          overrides: [patientRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _settle(tester);

      await tester.tap(find.text('Add "Zoya Fernandes"'));
      await _settle(tester);
      expect(find.text('New patient'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is EditableText && w.controller.text == 'Zoya Fernandes',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Add patient'));
      await _settle(tester);

      expect(repo.made, isNotNull);
      expect(find.text('Zoya Fernandes'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
    });

    testWidgets('is not offered for adding without permission', (tester) async {
      _phone(tester);
      ClinicSession.instance.setAccessForTesting(
        const ClinicAccess(
          clinicId: 'doc',
          uid: 'nurse',
          roleId: 'nurse',
          roleName: 'Nurse',
          kind: MemberKind.staff,
          perms: {ClinicPermission.patientsView},
        ),
      );
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _slip('Zoya Fernandes')),
          pages: [_photo()],
        ),
      );
      await _settle(tester);
      expect(find.textContaining('Add "'), findsNothing);
    });

    testWidgets('page naming someone else asks; Keep and Switch', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo()],
          patient: _ravi,
        ),
      );
      await _settle(tester);
      expect(find.text('Ravi Kumar'), findsOneWidget);

      await tester.tap(find.text('Page says Asha Patil'));
      await _settle(tester);
      await tester.tap(find.text('Keep Ravi Kumar'));
      await _settle(tester);
      expect(find.text('Page says Asha Patil'), findsNothing);
      expect(find.text('Ravi Kumar'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo()],
          patient: _ravi,
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('Page says Asha Patil'));
      await _settle(tester);
      await tester.tap(find.text('Switch to Asha Patil'));
      await _settle(tester);
      expect(find.text('Asha Patil'), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsNothing);
    });

    testWidgets('a written page naming no one borrows from the batch', (
      tester,
    ) async {
      _phone(tester);
      final first = _photo();
      final second = _photo(610, 800);
      const nameless = OcrPage(
        lines: [
          OcrLine('Advice: warm saline rinses'),
          OcrLine('Review after five days'),
        ],
      );
      await tester.pumpWidget(
        _app(
          engine: _Engine((j) => j == first.jpeg ? _ashaSlip : nameless),
          pages: [first, second],
        ),
      );
      await _settle(tester);
      await tester.drag(find.byType(PageView), const Offset(-360, 0));
      await _settle(tester);
      expect(find.text(' · from photo 1'), findsOneWidget);
    });

    testWidgets('a photo with no writing borrows nothing', (tester) async {
      _phone(tester);
      final first = _photo();
      final second = _photo(610, 800);
      await tester.pumpWidget(
        _app(
          engine: _Engine((j) => j == first.jpeg ? _ashaSlip : _blank),
          pages: [first, second],
        ),
      );
      await _settle(tester);
      await tester.drag(find.byType(PageView), const Offset(-360, 0));
      await _settle(tester);
      expect(find.text(' · from photo 1'), findsNothing);
    });
  });

  group('note', () {
    testWidgets('shows a preview, and accept puts it in an empty note', (
      tester,
    ) async {
      _phone(tester);
      final expected = suggestNote(_ashaSlip)!;
      await tester.pumpWidget(
        _app(engine: _Engine((_) => _ashaSlip), pages: [_photo()]),
      );
      await _settle(tester);
      expect(find.text('Suggested note'), findsOneWidget);
      expect(find.text('Add note'), findsNothing);

      await _openNote(tester);
      expect(find.text('Suggested'), findsOneWidget);
      expect(find.text(expected), findsOneWidget);
      expect(_note(tester), isEmpty);
      // Reading it first: no keyboard yet.
      expect(_field(tester).focusNode!.hasFocus, isFalse);

      await _tapTooltip(tester, 'Accept suggestion');
      expect(_note(tester), expected);
      expect(find.text('Suggested'), findsNothing);
    });

    testWidgets('typing hides the preview and accept keeps what was typed', (
      tester,
    ) async {
      _phone(tester);
      final expected = suggestNote(_ashaSlip)!;
      await tester.pumpWidget(
        _app(engine: _Engine((_) => _ashaSlip), pages: [_photo()]),
      );
      await _settle(tester);
      await _openNote(tester);
      await tester.tap(find.text('Suggested'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField), 'My own words');
      await _settle(tester);
      expect(find.text('Suggested'), findsNothing);

      await _tapTooltip(tester, 'Accept suggestion');
      expect(_note(tester), startsWith('My own words\n'));
      expect(_note(tester).length, lessThanOrEqualTo(kFileNoteLimit));
      expect(_note(tester), contains(expected.split('\n').first));
      // Nothing left to accept.
      final before = _note(tester);
      await _tapTooltip(tester, 'Accept suggestion');
      expect(_note(tester), before);
    });

    testWidgets('a read that fails leaves writing and saving alone', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => throw const OcrUnavailableException('No.')),
          pages: [_photo()],
          patient: _ravi,
        ),
      );
      await _settle(tester);
      expect(find.text('Add note'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
      await _openNote(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_field(tester).focusNode!.hasFocus, isTrue);
    });
  });

  group('turning', () {
    testWidgets('drops the reading and reads the turned picture', (
      tester,
    ) async {
      _phone(tester);
      final photo = _photo();
      final engine = _Engine(
        (j) => j == photo.jpeg ? _ashaSlip : _slip('Ravi Kumar'),
      );
      await tester.pumpWidget(_app(engine: engine, pages: [photo]));
      await _settle(tester);
      expect(find.text('Asha Patil?'), findsOneWidget);

      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Suggested note'), findsNothing);
      expect(engine.reads, hasLength(1));
      await _settleTurned(tester, () => engine.reads.length == 2);

      expect(engine.reads.last, isNot(same(photo.jpeg)));
      expect(find.text('Asha Patil?'), findsNothing);
      expect(find.text('Ravi Kumar?'), findsOneWidget);
    });

    testWidgets('discards a reading that was under way', (tester) async {
      _phone(tester);
      final photo = _photo();
      final first = Completer<OcrPage>();
      final engine = _Engine((j) => j == photo.jpeg ? first.future : _blank);
      await tester.pumpWidget(_app(engine: engine, pages: [photo]));
      await _settle(tester);
      await tester.tap(find.byTooltip('Mirror'));
      await tester.pump();
      first.complete(_ashaSlip);
      await tester.pump();
      expect(find.text('Asha Patil?'), findsNothing);
      await _settleTurned(tester, () => engine.reads.length == 2);
      expect(find.text('Asha Patil?'), findsNothing);
      expect(engine.most, 1);
    });
  });

  group('Sarvam', () {
    testWidgets('asks first, and never sends the same photo twice', (
      tester,
    ) async {
      _phone(tester);
      final sarvam = _Sarvam();
      await tester.pumpWidget(
        _app(engine: _Engine((_) => _blank), pages: [_photo()], sarvam: sarvam),
      );
      await _settle(tester);
      await _openNote(tester);

      await _tapTooltip(tester, 'Read with Sarvam');
      expect(find.text('Read this photo with Sarvam AI?'), findsOneWidget);
      expect(
        find.textContaining('a paid service (about ₹1 a page)'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(sarvam.calls, 0);

      sarvam.hold = Completer<void>();
      await _tapTooltip(tester, 'Read with Sarvam');
      await tester.tap(find.text('Send'));
      await _settle(tester);
      expect(sarvam.calls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await _tapTooltip(tester, 'Read with Sarvam');
      expect(sarvam.calls, 1);

      sarvam.hold!.complete();
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Suggested'), findsOneWidget);
      expect(find.text('Asha Patil?'), findsOneWidget);
      await _tapTooltip(tester, 'Already read with Sarvam');
      expect(sarvam.calls, 1);

      // Turned, it is still the photo Sarvam has read.
      await tester.tap(find.byTooltip('Rotate'));
      await _settle(tester);
      expect(find.byTooltip('Already read with Sarvam'), findsOneWidget);
      expect(find.text('Asha Patil?'), findsOneWidget);
      expect(sarvam.calls, 1);
    });

    testWidgets('allowed once, it is not asked again', (tester) async {
      _phone(tester);
      await SarvamConsent.set(true);
      final sarvam = _Sarvam();
      // No reader on this device: the button still works.
      await tester.pumpWidget(
        _app(engine: null, pages: [_photo()], sarvam: sarvam),
      );
      await _settle(tester);
      expect(find.text('Add note'), findsOneWidget);
      await _openNote(tester);
      await _tapTooltip(tester, 'Read with Sarvam');
      expect(find.text('Read this photo with Sarvam AI?'), findsNothing);
      expect(sarvam.calls, 1);
      expect(find.text('Suggested'), findsOneWidget);
    });

    testWidgets('says to turn AI on', (tester) async {
      _phone(tester);
      await AiConsent.set(false);
      final sarvam = _Sarvam();
      await tester.pumpWidget(
        _app(engine: null, pages: [_photo()], sarvam: sarvam),
      );
      await _settle(tester);
      await _openNote(tester);
      await _tapTooltip(tester, 'Read with Sarvam');
      expect(find.textContaining('Settings > AI assistance'), findsOneWidget);
      expect(find.text('Read this photo with Sarvam AI?'), findsNothing);
      expect(sarvam.calls, 0);
    });

    testWidgets('failing keeps the suggestion and can be tried again', (
      tester,
    ) async {
      _phone(tester);
      await SarvamConsent.set(true);
      final sarvam = _Sarvam()
        ..failure = const CallableException('unavailable', 'x');
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo()],
          sarvam: sarvam,
        ),
      );
      await _settle(tester);
      await _openNote(tester);
      await _tapTooltip(tester, 'Read with Sarvam');
      expect(find.textContaining('No internet connection'), findsOneWidget);
      expect(find.text(suggestNote(_ashaSlip)!), findsOneWidget);
      await _tapTooltip(tester, 'Read with Sarvam');
      expect(sarvam.calls, 2);
    });

    testWidgets('previews over typed text, and the limit grows to 2000 on '
        'accept', (tester) async {
      _phone(tester);
      await SarvamConsent.set(true);
      await tester.pumpWidget(
        _app(engine: _Engine((_) => _ashaSlip), pages: [_photo()]),
      );
      await _settle(tester);
      await _openNote(tester);
      await _tapTooltip(tester, 'Accept suggestion');
      final device = _note(tester);
      expect(_field(tester).maxLength, kFileNoteLimit);
      expect(find.textContaining('/ $kFileNoteLimit'), findsOneWidget);

      await _tapTooltip(tester, 'Read with Sarvam');
      // The note has text, yet the new suggestion shows.
      expect(find.text('Suggested'), findsOneWidget);
      expect(_note(tester), device);
      expect(_field(tester).maxLength, kFileNoteLimit);

      await _tapTooltip(tester, 'Accept suggestion');
      // Still exactly the accepted suggestion, so it was replaced.
      expect(_note(tester), isNot(startsWith(device)));
      expect(_note(tester).length, greaterThan(kFileNoteLimit));
      expect(_note(tester), contains('Tooth 12'));
      expect(_field(tester).maxLength, kSarvamNoteLimit);
      expect(find.textContaining('/ $kSarvamNoteLimit'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Bulleted list'));
      await _settle(tester);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a small phone with the keyboard up does not overflow', (
    tester,
  ) async {
    _phone(tester, const Size(320, 568));
    tester.view.padding = const FakeViewPadding(top: 24);
    await SarvamConsent.set(true);
    await tester.pumpWidget(
      _app(
        engine: _Engine((_) => _ashaSlip),
        pages: [_photo(), _photo(800, 300)],
      ),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _openNote(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _tapTooltip(tester, 'Read with Sarvam');
    expect(tester.takeException(), isNull);
    await _tapTooltip(tester, 'Accept suggestion');
    expect(tester.takeException(), isNull);
    // The buttons stay on screen, above the keyboard.
    expect(
      tester.getRect(find.byTooltip('Accept suggestion')).bottom,
      lessThanOrEqualTo(568 - 260),
    );
    // The writing stops short of them.
    expect(
      tester.getRect(find.byType(TextField)).right,
      lessThanOrEqualTo(
        tester.getRect(find.byTooltip('Accept suggestion')).left,
      ),
    );
    await tester.tap(find.text('Done'));
    tester.view.viewInsets = FakeViewPadding.zero;
    await _settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the patient chip keeps clear of remove and the note button', (
    tester,
  ) async {
    for (final shape in [
      const Size(600, 800),
      const Size(900, 420),
      const Size(300, 900),
    ]) {
      _phone(tester, const Size(360, 640));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _ashaSlip),
          pages: [_photo(shape.width.toInt(), shape.height.toInt())],
        ),
      );
      await _settle(tester);
      Rect of(Finder f) => tester.getRect(f);
      final chip = of(
        find.ancestor(
          of: find.text('Asha Patil?'),
          matching: find.byType(CruPressable),
        ),
      );
      final remove = of(
        find.byWidgetPredicate(
          (w) => w is CruPressable && w.semanticLabel == 'Remove photo 1',
        ),
      );
      final note = of(
        find.ancestor(
          of: find.text('Suggested note'),
          matching: find.byType(CruPressable),
        ),
      );
      final assign = of(find.text('Assign patient'));
      expect(chip.overlaps(remove), isFalse, reason: '$shape remove');
      expect(chip.overlaps(note), isFalse, reason: '$shape note');
      expect(chip.overlaps(assign), isFalse, reason: '$shape patient');
    }
  });

  group('controller', () {
    test('reads one at a time, the photo in view first', () async {
      final photos = [for (var i = 0; i < 4; i++) _Shot(_photo(60, 80))];
      final engine = _Engine((_) async => _blank);
      final controller = ScanSuggestionController(
        reader: ScanReadQueue(() => engine),
        sarvam: () => _Sarvam().reader,
      );
      photos.forEach(controller.add);
      controller.focus(photos[2]);
      controller.remove(photos[3]);
      await pumpEventQueue();
      expect(engine.reads, [
        photos[2].page.jpeg,
        photos[1].page.jpeg,
        photos[0].page.jpeg,
      ]);
      expect(engine.most, 1);
      controller.dispose();
      expect(engine.closed, isTrue);
    });

    test('does no more work once closed', () async {
      final first = Completer<OcrPage>();
      final engine = _Engine((_) => first.future);
      final controller = ScanSuggestionController(
        reader: ScanReadQueue(() => engine),
        sarvam: () => _Sarvam().reader,
      );
      controller
        ..add(_Shot(_photo(60, 80)))
        ..add(_Shot(_photo(60, 80)));
      await pumpEventQueue();
      controller.dispose();
      first.complete(_ashaSlip);
      await pumpEventQueue();
      expect(engine.reads, hasLength(1));
    });

    test(
      'a retake may go to Sarvam again; its old answer is dropped',
      () async {
        await SarvamConsent.set(true);
        final sarvam = _Sarvam()..hold = Completer<void>();
        final shot = _Shot(_photo(60, 80));
        final controller = ScanSuggestionController(
          reader: ScanReadQueue(() => null),
          sarvam: () => sarvam.reader,
        )..add(shot);
        final first = controller.readWithSarvam(shot, clinicId: 'doc');
        await pumpEventQueue();
        shot.page = _photo(60, 80);
        controller.changed(shot);
        sarvam.hold!.complete();
        await first;
        expect(controller.of(shot).sarvamRead, isFalse);
        await controller.readWithSarvam(shot, clinicId: 'doc');
        await controller.readWithSarvam(shot, clinicId: 'doc');
        expect(sarvam.calls, 2);
        expect(controller.of(shot).sarvamRead, isTrue);
        controller.dispose();
      },
    );

    test('matches a big list on another isolate', () async {
      final shot = _Shot(_photo(60, 80));
      final controller = ScanSuggestionController(
        reader: ScanReadQueue(() => _Engine((_) => _ashaSlip)),
        sarvam: () => _Sarvam().reader,
        apartAbove: 0,
      )..add(shot);
      final matched = Completer<ScanPatientHint>();
      controller.addListener(() {
        final hint = controller.patientHint(
          [(photo: shot, patient: null)],
          0,
          canAdd: true,
        );
        if (hint != null && !matched.isCompleted) matched.complete(hint);
      });
      controller.setPatients([_asha, _ravi]);
      final hint = await matched.future.timeout(const Duration(seconds: 20));
      expect(hint.kind, ScanHintKind.confident);
      // The patient in the list, not the isolate's copy.
      expect(hint.patient, same(_asha));
      controller.dispose();
    });
  });

  group('one name alone', () {
    final pashte = _patient('pashte', 'Omkar', 'Pashte', born: 1996);
    final bhojne = _patient(
      'bhojne',
      'Omkar',
      'Bhojne',
      gender: 'Male',
      born: 1996,
    );

    testWidgets('one patient shows by name and is only given when tapped', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _page(['OMKAR'])),
          pages: [_photo()],
          patients: [pashte, _ravi],
        ),
      );
      await _settle(tester);
      expect(find.text('Omkar Pashte?'), findsOneWidget);
      expect(find.text('Assign patient'), findsOneWidget);

      await tester.tap(find.text('Omkar Pashte?'));
      await _settle(tester);
      expect(find.text('Omkar Pashte'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
    });

    testWidgets('it never speaks for another photo or against a patient', (
      tester,
    ) async {
      _phone(tester);
      final first = _photo();
      await tester.pumpWidget(
        _app(
          engine: _Engine(
            (jpeg) => identical(jpeg, first.jpeg)
                ? _page(['OMKAR'])
                : _page(['Advice: review', 'Pain since two days']),
          ),
          pages: [first, _photo()],
          patients: [pashte, _ravi],
        ),
      );
      await _settle(tester);
      expect(find.textContaining('from photo'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _page(['OMKAR'])),
          pages: [_photo()],
          patients: [pashte, _ravi],
          patient: _ravi,
        ),
      );
      await _settle(tester);
      expect(find.textContaining('Page says'), findsNothing);
    });

    testWidgets('twenty open a sheet that scrolls', (tester) async {
      _phone(tester, const Size(360, 640));
      final many = [
        for (var i = 1; i <= 20; i++)
          _patient('o$i', 'Omkar', 'Kale${i.toString().padLeft(2, '0')}'),
      ];
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _page(['OMKAR'])),
          pages: [_photo()],
          patients: many,
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('20 possible patients'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final last = find.text('Omkar Kale20');
      await tester.scrollUntilVisible(
        last,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await _settle(tester);
      await tester.tap(last);
      await _settle(tester);
      expect(find.text('Omkar Kale20'), findsOneWidget);
      expect(find.text('SAVE 1 PHOTO'), findsOneWidget);
    });

    testWidgets('several show how many', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => _page(['OMKAR'])),
          pages: [_photo()],
          patients: [pashte, bhojne],
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('2 possible patients'));
      await _settle(tester);
      expect(find.text('Omkar Pashte'), findsOneWidget);
      expect(find.text('Omkar Bhojne'), findsOneWidget);
    });
  });

  group('reading status', () {
    Finder said(String label) => find.bySemanticsLabel(label);

    testWidgets('says reading, then read', (tester) async {
      _phone(tester);
      final reading = Completer<OcrPage>();
      await tester.pumpWidget(
        _app(engine: _Engine((_) => reading.future), pages: [_photo()]),
      );
      await _settle(tester);
      expect(find.text('Reading'), findsOneWidget);
      expect(said('Reading the text on this photo'), findsOneWidget);

      reading.complete(_ashaSlip);
      await _settle(tester);
      expect(find.text('Reading'), findsNothing);
      expect(find.text('Read'), findsOneWidget);
      expect(said('The text on this photo has been read'), findsOneWidget);
    });

    testWidgets('says when there is no text, and when it was not read', (
      tester,
    ) async {
      _phone(tester);
      final first = _photo();
      await tester.pumpWidget(
        _app(
          engine: _Engine(
            (jpeg) => identical(jpeg, first.jpeg)
                ? _blank
                : throw const OcrUnavailableException('no'),
          ),
          pages: [first, _photo()],
        ),
      );
      await _settle(tester);
      expect(find.text('No text'), findsOneWidget);

      await tester.drag(find.byType(PageView), const Offset(-350, 0));
      await _settle(tester);
      expect(find.text('Not read'), findsOneWidget);
      expect(said("This photo's text could not be read"), findsOneWidget);
    });

    testWidgets('is absent where nothing can read', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(engine: null, pages: [_photo()]));
      await _settle(tester);
      for (final label in ['Reading', 'Read', 'No text', 'Not read']) {
        expect(find.text(label), findsNothing);
      }
    });

    testWidgets('fits a narrow phone with large text', (tester) async {
      _phone(tester, const Size(360, 700));
      // The test font is far wider than Geist; larger scales are looked at
      // in the render harness.
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _app(
          engine: _Engine((_) => Completer<OcrPage>().future),
          pages: [for (var i = 0; i < 10; i++) _photo(60, 80)],
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.text('Reading')).right,
        lessThanOrEqualTo(tester.getRect(find.byTooltip('Retake')).left),
      );
      expect(
        tester.getRect(find.byTooltip('Mirror')).right,
        lessThanOrEqualTo(360),
      );
    });
  });

  group('reading from the camera on', () {
    Widget review(ProviderContainer container, List<ScannedPage> pages) =>
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: CruTheme.day(),
            home: ScanReviewPage(
              pages: pages,
              inventory: false,
              revenue: false,
            ),
          ),
        );

    ProviderContainer containerWith(_Engine engine) {
      final container = ProviderContainer(
        overrides: [
          scanOcrEngineProvider.overrideWithValue(() => engine),
          scanOwnDetailsProvider.overrideWithValue((
            names: const <String>[],
            phones: const <String>[],
          )),
          patientsStreamProvider.overrideWith(
            (ref) => Stream.value([_asha, _ravi]),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    testWidgets('pages read while the camera is open are not read again, and '
        'all is let go on leaving', (tester) async {
      _phone(tester);
      final engine = _Engine((_) => _ashaSlip);
      final container = containerWith(engine);
      final queue = container.read(scanReadQueueProvider);
      final reads = ScanCameraReads(queue, afterClosing: false);
      final pages = [_photo(), _photo()];
      reads.taken(pages[0].jpeg);
      await tester.pump();
      reads.taken(pages[1].jpeg);
      await _settle(tester);
      expect(engine.reads, hasLength(2));
      reads
        ..handOver([for (final p in pages) p.jpeg])
        ..close();
      expect(engine.closed, isFalse);

      await tester.pumpWidget(review(container, pages));
      await _settle(tester);
      expect(engine.reads, hasLength(2));
      expect(find.text('Asha Patil?'), findsWidgets);
      expect(find.text('Read'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(queue.statusOf(pages[0].jpeg), isNull);
      expect(queue.statusOf(pages[1].jpeg), isNull);
      expect(engine.closed, isTrue);
    });

    testWidgets('a removed photo is forgotten', (tester) async {
      _phone(tester);
      final engine = _Engine((_) => _ashaSlip);
      final container = containerWith(engine);
      final queue = container.read(scanReadQueueProvider);
      final pages = [_photo(), _photo()];
      await tester.pumpWidget(review(container, pages));
      await _settle(tester);
      await tester.tap(find.bySemanticsLabel('Remove photo 1'));
      await _settle(tester);
      await tester.tap(find.text('Remove'));
      await _settle(tester);
      expect(queue.statusOf(pages[0].jpeg), isNull);
      expect(queue.statusOf(pages[1].jpeg), ScanReadStatus.read);
      expect(engine.closed, isFalse);
    });

    test('one page at a time, the newest first', () async {
      final held = <Completer<OcrPage>>[];
      final engine = _Engine((_) {
        final c = Completer<OcrPage>();
        held.add(c);
        return c.future;
      });
      final queue = ScanReadQueue(() => engine);
      final camera = ScanCameraReads(queue, afterClosing: false);
      final pages = [for (var i = 0; i < 4; i++) _photo(60, 80).jpeg];
      camera.taken(pages[0]);
      await pumpEventQueue();
      pages.skip(1).forEach(camera.taken);
      await pumpEventQueue();
      expect(engine.reads, [pages[0]]);
      expect(queue.overall(pages), ScanReadStatus.reading);
      for (var i = 0; i < 4; i++) {
        held[i].complete(i == 0 ? _blank : _ashaSlip);
        await pumpEventQueue();
      }
      expect(engine.reads, [pages[0], pages[3], pages[2], pages[1]]);
      expect(engine.most, 1);
      expect(queue.statusOf(pages[0]), ScanReadStatus.noText);
      expect(queue.overall(pages), ScanReadStatus.read);
      expect(await queue.read(pages[1]), same(_ashaSlip));
      expect(engine.reads, hasLength(4));
      queue.dispose();
      expect(engine.closed, isTrue);
    });

    test('a retaken or cut page replaces the old one', () async {
      final first = Completer<OcrPage>();
      final engine = _Engine(
        (_) => first.isCompleted ? _ashaSlip : first.future,
      );
      final queue = ScanReadQueue(() => engine);
      final camera = ScanCameraReads(queue, afterClosing: false);
      final old = _photo(60, 80).jpeg;
      final next = _photo(60, 80).jpeg;
      camera.taken(old);
      await pumpEventQueue();
      camera.replaced(old, next);
      expect(queue.statusOf(old), isNull);
      // Still reading the old one: its answer is thrown away.
      expect(engine.reads, [old]);
      first.complete(_ashaSlip);
      await pumpEventQueue();
      expect(engine.reads, [old, next]);
      expect(queue.statusOf(old), isNull);
      expect(queue.statusOf(next), ScanReadStatus.read);
      queue.dispose();
    });

    test('a camera closed without Done leaves nothing behind', () async {
      final engine = _Engine((_) => _ashaSlip);
      final queue = ScanReadQueue(() => engine);
      final camera = ScanCameraReads(queue, afterClosing: false);
      final pages = [_photo(60, 80).jpeg, _photo(60, 80).jpeg];
      pages.forEach(camera.taken);
      await pumpEventQueue();
      camera.close();
      expect(queue.statusOf(pages[0]), isNull);
      expect(queue.statusOf(pages[1]), isNull);
      expect(engine.closed, isTrue);
    });

    test(
      'a second camera closed without Done keeps the pages under review',
      () {
        final queue = ScanReadQueue(() => _Engine((_) => _ashaSlip))..retain();
        final reviewed = _photo(60, 80).jpeg;
        final retake = _photo(60, 80).jpeg;
        queue.read(reviewed).ignore();
        ScanCameraReads(queue, afterClosing: false)
          ..taken(retake)
          ..close();
        expect(queue.statusOf(reviewed), isNotNull);
        expect(queue.statusOf(retake), isNull);
        queue.dispose();
      },
    );

    test('a struggling phone reads once the camera has closed', () async {
      final engine = _Engine((_) => _ashaSlip);
      final queue = ScanReadQueue(() => engine);
      final camera = ScanCameraReads(queue, afterClosing: true);
      final page = _photo(60, 80).jpeg;
      camera.taken(page);
      await pumpEventQueue();
      expect(engine.reads, isEmpty);
      // Nothing is being read, so the camera shows nothing.
      expect(queue.overall([page]), isNull);
      camera
        ..handOver([page])
        ..close();
      await pumpEventQueue();
      expect(engine.reads, [page]);
      queue.dispose();
    });

    test('a failure is that page only', () async {
      final bad = _photo(60, 80).jpeg;
      final good = _photo(60, 80).jpeg;
      final queue = ScanReadQueue(
        () => _Engine(
          (jpeg) => identical(jpeg, bad) ? throw StateError('x') : _ashaSlip,
        ),
      );
      final failed = expectLater(queue.read(bad), throwsStateError);
      expect(await queue.read(good), same(_ashaSlip));
      await failed;
      expect(queue.statusOf(bad), ScanReadStatus.failed);
      expect(queue.overall([bad, good]), isNull);
      queue.dispose();
    });

    test('where nothing can read, nothing is held', () async {
      final queue = ScanReadQueue(() => null);
      final camera = ScanCameraReads(queue, afterClosing: false);
      final page = _photo(60, 80).jpeg;
      camera.taken(page);
      await pumpEventQueue();
      expect(queue.statusOf(page), isNull);
      expect(queue.overall([page]), isNull);
      camera.close();
      queue.dispose();
    });

    testWidgets('the Done button shows reading, then read, without moving', (
      tester,
    ) async {
      final thumb = _photo(60, 80).thumb;
      Future<Size> show(ScanReadStatus? reading) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: CruTheme.day(),
            home: Center(
              child: ScanDoneButton(
                thumb: thumb,
                count: 2,
                reading: reading,
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        return tester.getSize(find.byType(ScanDoneButton));
      }

      final plain = await show(null);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(await show(ScanReadStatus.reading), plain);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Done, 2 pages, reading the text')),
        findsOneWidget,
      );
      expect(await show(ScanReadStatus.read), plain);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Done, 2 pages, text read')),
        findsOneWidget,
      );
    });
  });

  group('accepting', () {
    test('never loses typed text', () {
      expect(noteWithSuggestion('', 'a\nb', limit: 250), 'a\nb');
      expect(noteWithSuggestion('mine', 'a\nb', limit: 250), 'mine\na\nb');
      expect(noteWithSuggestion('a', 'c\nd', earlier: 'a', limit: 250), 'c\nd');
      expect(
        noteWithSuggestion('a, edited', 'c', earlier: 'a', limit: 250),
        'a, edited\nc',
      );
      // Whole lines only.
      expect(noteWithSuggestion('mine', 'abc\ndefgh', limit: 12), 'mine\nabc');
      expect(noteWithSuggestion('mine', 'abcdefgh', limit: 8), 'mine');
      // A line the note already has is not repeated.
      expect(noteWithSuggestion('a\nmine', 'a\nb', limit: 250), 'a\nmine\nb');
    });

    test('is pending only while there is something to add', () {
      expect(scanSuggestionPending('', 'a', null), isTrue);
      expect(scanSuggestionPending('', 'a', 'a'), isFalse);
      expect(scanSuggestionPending('a\nmine', 'a', null), isFalse);
      expect(scanSuggestionPending('', null, null), isFalse);
    });

    test('limits', () {
      expect(scanNoteLimit('', sarvam: false), kFileNoteLimit);
      expect(scanNoteLimit('', sarvam: true), kSarvamNoteLimit);
      expect(scanNoteLimit('x' * 300, sarvam: false), kSarvamNoteLimit);
      final full = TextEditingValue(text: 'x' * 260);
      expect(NoteListFormatter.toggle(full), full);
      expect(
        NoteListFormatter.toggle(full, limit: kSarvamNoteLimit).text,
        startsWith(kNoteBullet),
      );
    });
  });
}

class _Shot implements ScanPhoto {
  _Shot(this.page);

  @override
  ScannedPage page;

  @override
  Future<ScannedPage> finished() async => page;
}
