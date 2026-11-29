// Renders the scan review page's suggestions to PNGs, to be looked at:
//   RENDER_OUT=<folder> flutter test test/tool/scan_review_suggestions_render_test.dart
// Without RENDER_OUT it does nothing.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/data/scan_read_queue.dart';
import 'package:doctor_management_app/features/scan/presentation/document_camera_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_review_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_suggestion_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

final _out = Platform.environment['RENDER_OUT'];

const _dpr = 2.0;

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
  createdAt: DateTime(2024, 1, 5),
  updatedAt: DateTime(2024, 1, 5),
);

final _asha = _patient('asha', 'Asha', 'Patil', phone: '9811112222');
final _twin = _patient(
  'asha2',
  'Asha',
  'Patil',
  born: 1962,
  phone: '9822223333',
);
final _ravi = _patient(
  'ravi',
  'Venkatraman',
  'Subramaniam',
  gender: 'Male',
  born: 1975,
);

OcrPage _slip(String name) => OcrPage(
  lines: [
    for (final l in [
      'Patient Name: $name',
      'C/O pain in lower right molar since 3 days',
      'Advice: Root canal treatment of 46',
      'Tab Amoxicillin 500 mg 1-0-1 for 5 days',
    ])
      OcrLine(l),
  ],
);

const _blank = OcrPage(lines: []);

final _clinical = [
  for (var i = 1; i <= 14; i++)
    'Tooth ${i + 30}: composite filling advised, review after $i weeks',
];

ScannedPage _photo([int width = 620, int height = 877]) {
  final picture = img.Image(width: width, height: height)
    ..clear(img.ColorRgb8(246, 244, 238));
  final ink = img.ColorRgb8(120, 118, 112);
  for (var y = 50, i = 0; y < height - 30; y += 34, i++) {
    img.fillRect(
      picture,
      x1: 40,
      y1: y,
      x2: 40 + (width - 80) * (55 + (i * 37) % 45) ~/ 100,
      y2: y + (i == 0 ? 14 : 7),
      color: ink,
    );
  }
  final jpeg = img.encodeJpg(picture, quality: 85);
  return ScannedPage(jpeg: jpeg, thumb: jpeg, width: width, height: height);
}

class _Engine implements OcrEngine {
  _Engine(this.answer);
  final FutureOr<OcrPage> Function(Uint8List) answer;

  @override
  Future<OcrPage> read(Uint8List jpeg) async => answer(jpeg);

  @override
  Future<void> close() async {}
}

final _boundary = GlobalKey();

final _omkars = [
  _patient('pashte', 'Omkar', 'Pashte', born: 1996),
  _patient('bhojne', 'Omkar', 'Bhojne', gender: 'Male', born: 1996),
];

final _twentyOmkars = [
  for (var i = 1; i <= 20; i++)
    _patient('o$i', 'Omkar', 'Kale ${i.toString().padLeft(2, '0')}'),
];

const _lone = OcrPage(lines: [OcrLine('OMKAR')]);

/// The camera's Done button, as it reads and once it has, on its dark bar.
Widget _doneButtons(Uint8List thumb) => RepaintBoundary(
  key: _boundary,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: CruTheme.day(),
    home: Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: CruSpace.s16,
          children: [
            for (final reading in [
              null,
              ScanReadStatus.reading,
              ScanReadStatus.read,
            ])
              ScanDoneButton(
                thumb: thumb,
                count: 3,
                reading: reading,
                onTap: () {},
              ),
          ],
        ),
      ),
    ),
  ),
);

Widget _app({
  required List<ScannedPage> pages,
  required FutureOr<OcrPage> Function(Uint8List) read,
  List<Patient>? patients,
  Patient? patient,
}) => RepaintBoundary(
  key: _boundary,
  child: ProviderScope(
    key: UniqueKey(),
    overrides: [
      scanOcrEngineProvider.overrideWithValue(() => _Engine(read)),
      scanSarvamReaderProvider.overrideWithValue(
        SarvamScanReader(
          call: (_, _) async => {
            'page_text': ['Patient Name: Asha Patil', ..._clinical].join('\n'),
            'patient_name': 'Asha Patil',
            'clinical_lines': _clinical,
          },
        ),
      ),
      scanOwnDetailsProvider.overrideWithValue((
        names: const <String>[],
        phones: const <String>[],
      )),
      patientsStreamProvider.overrideWith(
        (ref) => Stream.value(patients ?? [_asha, _ravi]),
      ),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: CruTheme.day(),
      // A stand-in for the keyboard, where one is up.
      builder: (context, child) => Stack(
        children: [
          child!,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: MediaQuery.viewInsetsOf(context).bottom,
            child: const ColoredBox(color: Color(0xFF3A3A3C)),
          ),
        ],
      ),
      home: ScanReviewPage(
        pages: pages,
        patient: patient,
        inventory: true,
        revenue: false,
      ),
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  for (final element in find.byType(Image).evaluate().toList()) {
    final widget = element.widget as Image;
    await tester.runAsync(() => precacheImage(widget.image, element));
  }
  await _settle(tester);
  await _snap(tester, name);
}

/// The frame on screen now, mid-motion included.
Future<void> _snap(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  final box =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final picture = await box.toImage(pixelRatio: _dpr);
    final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
    await File('$_out/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    picture.dispose();
  });
}

void main() {
  testWidgets('render scan review suggestions', (tester) async {
    Directory(_out!).createSync(recursive: true);
    final geist = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      geist.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await geist.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();

    debugDisableShadows = false;
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    await SarvamConsent.set(true);
    ClinicSession.instance.setAccessForTesting(ClinicAccess.owner('doc'));
    addTearDown(() {
      tester.view.reset();
      ClinicSession.instance.setAccessForTesting(null);
    });

    for (final size in const [Size(360, 800), Size(412, 915)]) {
      final tag = '${size.width.toInt()}x${size.height.toInt()}';
      tester.view.devicePixelRatio = _dpr;
      tester.view.physicalSize = size * _dpr;
      tester.view.padding = const FakeViewPadding(top: 32 * _dpr);
      tester.view.viewPadding = const FakeViewPadding(top: 32 * _dpr);
      tester.view.viewInsets = FakeViewPadding.zero;

      Future<void> open(Widget app) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app);
        await _settle(tester);
      }

      Future<void> tap(Finder what) async {
        await tester.tap(what);
        await _settle(tester);
      }

      // A confident suggestion, then the open note with its two buttons.
      await open(
        _app(pages: [_photo(), _photo()], read: (_) => _slip('Asha Patil')),
      );
      await _shoot(tester, '${tag}_01_confident');
      // The note button on its way into the card, and on its way back.
      await tester.tap(find.text('Suggested note').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await _snap(tester, '${tag}_01a_opening');
      await _settle(tester);
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      await _snap(tester, '${tag}_01b_closing');
      await _settle(tester);
      await tap(find.text('Suggested note').first);
      await _shoot(tester, '${tag}_02_note_suggested');
      await tap(find.byTooltip('Accept suggestion'));
      await _shoot(tester, '${tag}_03_note_accepted');
      await tap(find.text('Done'));
      await _shoot(tester, '${tag}_04_note_written');

      // Choices, and their sheet.
      await open(
        _app(
          pages: [_photo()],
          read: (_) => _slip('Asha Patil'),
          patients: [_asha, _twin],
        ),
      );
      await _shoot(tester, '${tag}_05_choices');
      await tap(find.text('2 possible patients'));
      await _shoot(tester, '${tag}_06_choices_sheet');

      // No match.
      await open(_app(pages: [_photo()], read: (_) => _slip('Zoya Fernandes')));
      await _shoot(tester, '${tag}_07_no_match');

      // Sarvam's long note: offered, accepted, done.
      await open(_app(pages: [_photo()], read: (_) => _blank));
      await _shoot(tester, '${tag}_08_nothing');
      await tap(find.text('Add note'));
      tester.testTextInput.hide();
      FocusManager.instance.primaryFocus?.unfocus();
      await _settle(tester);
      await _shoot(tester, '${tag}_09_note_empty');
      await tap(find.byTooltip('Read with Sarvam'));
      await _shoot(tester, '${tag}_10_sarvam_offered');
      await tap(find.byTooltip('Accept suggestion'));
      await _shoot(tester, '${tag}_11_sarvam_accepted');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * _dpr);
      await _settle(tester);
      await _shoot(tester, '${tag}_12_keyboard_long');

      // Keyboard up with a suggestion waiting.
      tester.view.viewInsets = FakeViewPadding.zero;
      await open(_app(pages: [_photo()], read: (_) => _slip('Asha Patil')));
      await tap(find.text('Suggested note'));
      await tap(find.text('Suggested'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * _dpr);
      await _settle(tester);
      await _shoot(tester, '${tag}_13_keyboard_suggested');
      await tester.enterText(
        find.byType(TextField),
        'Patient to return Monday',
      );
      await _settle(tester);
      await _shoot(tester, '${tag}_14_keyboard_typed');
      tester.view.viewInsets = FakeViewPadding.zero;
      await tap(find.text('Done'));
      await _shoot(tester, '${tag}_15_written_pending');

      // Another patient on the page, with a long name; a wide, short page.
      await open(
        _app(
          pages: [_photo(1200, 420)],
          read: (_) => _slip('Asha Patil'),
          patient: _ravi,
        ),
      );
      await _shoot(tester, '${tag}_16_differs_wide');
      await tap(find.text('Page says Asha Patil'));
      await _shoot(tester, '${tag}_17_differs_sheet');

      // A tall narrow page, and a photo borrowing from the batch.
      final first = _photo();
      await open(
        _app(
          pages: [first, _photo(300, 1100)],
          read: (j) => j == first.jpeg ? _slip('Asha Patil') : _blank,
        ),
      );
      await tester.drag(find.byType(PageView), Offset(-size.width * 0.9, 0));
      await _settle(tester);
      await _shoot(tester, '${tag}_18_from_photo_narrow');

      // Reading status: reading, nothing found, failed, and with large text.
      await open(
        _app(
          pages: [_photo(), _photo()],
          read: (_) => Completer<OcrPage>().future,
        ),
      );
      await _shoot(tester, '${tag}_19_status_reading');
      await open(_app(pages: [_photo()], read: (_) => _blank));
      await _shoot(tester, '${tag}_20_status_no_text');
      await open(
        _app(
          pages: [_photo()],
          read: (_) => throw const OcrUnavailableException('no'),
        ),
      );
      await _shoot(tester, '${tag}_21_status_failed');
      await open(_app(pages: [_photo()], read: (_) => _slip('Asha Patil')));
      await _shoot(tester, '${tag}_22_status_read');
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await open(
        _app(
          pages: [for (var i = 0; i < 10; i++) _photo()],
          read: (_) => Completer<OcrPage>().future,
        ),
      );
      await _shoot(tester, '${tag}_23_status_reading_large_text');
      await open(
        _app(pages: [_photo()], read: (_) => _lone, patients: _omkars),
      );
      await _shoot(tester, '${tag}_24_large_text_omkars');
      tester.platformDispatcher.clearTextScaleFactorTestValue();

      // A first name alone: one, several, and a long list.
      await open(
        _app(pages: [_photo()], read: (_) => _lone, patients: [_omkars.first]),
      );
      await _shoot(tester, '${tag}_25_one_omkar');
      await open(
        _app(pages: [_photo()], read: (_) => _lone, patients: _omkars),
      );
      await _shoot(tester, '${tag}_26_omkars_chip');
      await tap(find.text('2 possible patients'));
      await _shoot(tester, '${tag}_27_omkars_sheet');
      await open(
        _app(pages: [_photo()], read: (_) => _lone, patients: _twentyOmkars),
      );
      await tap(find.text('20 possible patients'));
      await _shoot(tester, '${tag}_28_twenty_sheet');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_doneButtons(_photo(60, 80).thumb));
      await _shoot(tester, '${tag}_29_camera_done');
    }
    await tester.pumpWidget(const SizedBox());
    debugDisableShadows = true;
  }, skip: _out == null);
}
