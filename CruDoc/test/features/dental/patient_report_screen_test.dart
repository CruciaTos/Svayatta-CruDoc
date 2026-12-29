import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/patient_report_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/patient_report_provider.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../../golden_fonts.dart';

const _items = [
  ReportItem(
    id: 'a',
    condition: ToothCondition.periapicalLesion,
    teeth: ['36'],
    work: [ReportWork(id: '1', name: 'Root canal', type: 'rct', price: 6000)],
  ),
  ReportItem(
    id: 'b',
    condition: ToothCondition.caries,
    teeth: ['16'],
    work: [ReportWork(id: '2', name: 'Filling', type: 'filling', price: 900)],
  ),
];

final _patient = Patient(
  id: 'p',
  doctorId: 'd',
  firstName: 'Test',
  lastName: 'Patient',
  phone: '',
  gender: '',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Future<void> _open(
  WidgetTester tester, {
  List<ReportItem> items = _items,
  bool page = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = page
      ? const Size(400, 1900)
      : const Size(1200, 1500);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        patientReportProvider.overrideWith((ref, id) async => items),
        toothNumberingProvider.overrideWith((ref) async => ToothNumbering.fdi),
      ],
      child: MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: PatientReportView(patient: _patient, page: page),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens the report the way the app does, at [size]. Pictures of it are kept
/// when REPORT_SCREEN_OUT names a folder.
Future<void> _look(
  WidgetTester tester,
  String name,
  Size size, {
  required bool dark,
  bool loading = false,
}) async {
  final out = Platform.environment['REPORT_SCREEN_OUT'];
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await loadGoldenFonts();
    final nirmala = File('C:/Windows/Fonts/Nirmala.ttc');
    if (out != null && nirmala.existsSync()) {
      final bytes = await nirmala.readAsBytes();
      await (FontLoader(
        'Nirmala UI',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  final shot = GlobalKey();
  final never = Completer<List<ReportItem>>();
  await tester.pumpWidget(
    RepaintBoundary(
      key: shot,
      child: ProviderScope(
        overrides: <Override>[
          patientReportProvider.overrideWith(
            (ref, id) => loading ? never.future : Future.value(_items),
          ),
          toothNumberingProvider.overrideWith(
            (ref) async => ToothNumbering.fdi,
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? CruTheme.evening() : CruTheme.day(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showPatientReport(context, _patient),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pump(const Duration(seconds: 1));
  expect(find.text('Patient report'), findsOneWidget);
  expect(tester.takeException(), isNull);
  if (out == null) return;
  await tester.runAsync(() async {
    final box =
        shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await (await box.toImage()).toByteData(
      format: ui.ImageByteFormat.png,
    );
    await File('$out/$name.png').writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('shows what the patient will read, and changes language', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('Lower left back tooth (36)'), findsOneWidget);
    expect(find.text('₹6,900'), findsOneWidget);
    await tester.tap(find.text('मराठी'));
    await tester.pumpAndSettle();
    expect(find.text('खाली डाव्या बाजूची दाढ (36)'), findsOneWidget);
    expect(find.text('हा दात किडला आहे.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a block left out leaves the total, and can come back', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.byType(CruSwitch).at(1));
    await tester.pumpAndSettle();
    expect(find.text('₹6,900'), findsNothing);
    expect(find.text('₹6,000'), findsNWidgets(2));
    expect(find.text('Upper right back tooth (16)'), findsOneWidget);
    await tester.tap(find.byType(CruSwitch).at(1));
    await tester.pumpAndSettle();
    expect(find.text('₹6,900'), findsOneWidget);
  });

  testWidgets('costs can be hidden', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Show costs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('new wording is kept for its own language only', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Edit wording').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(CruFormDialog),
            matching: find.byType(EditableText),
          )
          .first,
      'My own words.',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('My own words.'), findsOneWidget);
    await tester.tap(find.text('हिन्दी'));
    await tester.pumpAndSettle();
    expect(find.text('My own words.'), findsNothing);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('My own words.'), findsOneWidget);
  });

  testWidgets('nothing charted: says what to do, offers nothing to send', (
    tester,
  ) async {
    await _open(tester, items: const []);
    expect(find.textContaining('Nothing to report yet'), findsOneWidget);
    expect(find.text('Send on WhatsApp'), findsNothing);
  });

  testWidgets('fits a phone', (tester) async {
    await _open(tester, page: true);
    expect(find.text('Patient report'), findsOneWidget);
    expect(find.text('Send on WhatsApp'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  const sizes = {
    'desktop-1280': Size(1280, 800),
    'desktop-1024': Size(1024, 768),
    'desktop-800': Size(800, 700),
    'phone': Size(400, 860),
  };
  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'day';
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      testWidgets('$name, $mode: fits, and the text is easy to read', (
        tester,
      ) async {
        await _look(tester, '$name-$mode', size, dark: dark);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        // The end of the report, with the total and the note.
        await tester.ensureVisible(find.text('Your note to the patient'));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      }, variant: _platform(name));
    }
    testWidgets('$mode: shapes of the blocks while the chart loads', (
      tester,
    ) async {
      await _look(
        tester,
        'loading-$mode',
        sizes['desktop-1280']!,
        dark: dark,
        loading: true,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(CruCard), findsNWidgets(2));
    }, variant: _platform('desktop'));
  }
}

TargetPlatformVariant _platform(String name) => TargetPlatformVariant.only(
  name == 'phone' ? TargetPlatform.android : TargetPlatform.windows,
);
