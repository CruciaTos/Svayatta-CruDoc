import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_front_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_report.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_patient_page.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Set to write the two PDFs, with the sheet-*.png pictures found there:
///   flutter test test/features/radiology/ceph_patient_page_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

List<RadCephTable> _bite(String overjet, String overbite) => [
  RadCephTable(
    imageId: 'i',
    analysis: 'Steiner',
    rows: [
      RadCephRow(name: 'Overjet', value: overjet, norm: '', deviates: false),
      RadCephRow(name: 'Overbite', value: overbite, norm: '', deviates: false),
      const RadCephRow(
        name: 'SNA',
        value: '82.1°',
        norm: '82 ± 2',
        deviates: false,
      ),
    ],
  ),
];

PennJawWidthResult _penn(double? up, double? low) => PennJawWidthResult(
  upperMm: up,
  lowerMm: low,
  missingUpper: const [],
  missingLower: const [],
  needsScale: false,
);

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.list);

  final Directory dir;
  final List<RadStudy> list;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => list;

  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));

  @override
  Future<bool?> isSynced(String id) async => true;

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

RadStudy _study(
  String id, {
  String modality = 'cbct',
  String patient = 'pat_1',
  DateTime? day,
  List<String> keys = const [],
  String? from,
}) => RadStudy.fromJson({
  'id': id,
  'patientId': patient,
  'patientName': 'Test Patient',
  'modality': modality,
  'images': const [],
  'studyDate': (day ?? DateTime(2026, 12, 20)).millisecondsSinceEpoch,
  'keyImages': [
    for (final (i, view) in keys.indexed)
      {'id': '${id}_$i', 'imageId': view, 'pngPath': 'k.png', 'createdAt': 0},
  ],
  'extras': {'fromCbctStudyId': ?from},
});

Future<Uint8List> _png(int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec)
    ..drawColor(const Color(0xFF202020), ui.BlendMode.src)
    ..drawCircle(
      Offset(w / 4, h / 2),
      h / 5,
      Paint()..color = const Color(0xFFD0D0D0),
    );
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

int _pages(Uint8List pdf) =>
    RegExp(r'/Type\s*/Page(?![a-zA-Z])').allMatches(latin1.decode(pdf)).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('patient sentences', () {
    test('restate overjet, overbite and jaw widths, with their direction', () {
      final lines = orthoPatientLines(
        lateral: _bite('6.0 mm', '3.2 mm'),
        penn: _penn(58, 66),
      );
      expect(lines.map((l) => l.sentence), [
        'Your upper front teeth are 6 mm in front of the lower ones.',
        'Your upper front teeth overlap the lower ones by 3.2 mm from top to bottom.',
        'Your upper jaw is 58 mm wide at the first molars.',
        'Your lower jaw is 66 mm wide at the first molars.',
        'At the first molars your upper jaw is 8 mm narrower than your lower jaw.',
      ]);
    });

    test('reverse, open and edge to edge bites', () {
      expect(
        orthoPatientLines(
          lateral: _bite('-2.5 mm', '-1.0 mm'),
        ).map((l) => l.sentence),
        [
          'Your lower front teeth are 2.5 mm in front of the upper ones.',
          'There is a 1 mm gap from top to bottom between your upper and lower front teeth.',
        ],
      );
      expect(
        orthoPatientLines(
          lateral: _bite('-0.0 mm', '0.0 mm'),
        ).map((l) => l.sentence),
        [
          'Your upper and lower front teeth are level from front to back.',
          'Your upper and lower front teeth meet edge to edge.',
        ],
      );
    });

    test('what was not measured has no line', () {
      expect(orthoPatientLines(), isEmpty);
      expect(orthoPatientLines(lateral: _bite('', 'no scale')), isEmpty);
      final one = orthoPatientLines(penn: _penn(null, 57.25));
      expect(one.map((l) => l.label), ['Lower jaw width']);
    });

    test('no advice or judgement words', () {
      final all = [
        for (final v in ['4.0 mm', '-4.0 mm', '0.0 mm'])
          ...orthoPatientLines(lateral: _bite(v, v), penn: _penn(60, 60)),
      ].map((l) => l.sentence.toLowerCase()).join(' ');
      for (final word in [
        'normal',
        'safe',
        'should',
        'need',
        'ideal',
        'problem',
        '\u2014',
      ]) {
        expect(all, isNot(contains(word)));
      }
    });
  });

  test('only the 3D viewer pictures made for ortho are captioned', () {
    expect(orthoKeyCaption('cbct.tmj-right'), 'Jaw joints (TMJ)');
    expect(orthoKeyCaption('cbct.tooth-46'), 'Tooth 46 slices');
    expect(orthoKeyCaption('cbct.ortho-front'), 'Front teeth, side-on slices');
    expect(orthoKeyCaption('cbct.ortho-molar'), 'Molar slices');
    expect(orthoKeyCaption('cbct.ortho-jaw'), 'Jaw cross-sections');
    for (final other in [
      'cbct.axial',
      'cbct.teeth',
      'cbct.threeD',
      'img_side',
    ]) {
      expect(orthoKeyCaption(other), isNull, reason: other);
    }
  });

  testWidgets(
    'collects the 3D pictures of the same exam, un-ticking them in a long list',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('patient_page');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'k.png')).writeAsBytesSync([1, 2, 3]);
      final current = _study(
        'side',
        modality: 'ceph',
        from: 'scan',
        keys: ['cbct.tooth-11'],
      );
      final studies = [
        current,
        // the source scan counts whatever its date
        _study(
          'scan',
          day: DateTime(2026, 12, 1),
          keys: [
            'cbct.tmj',
            'cbct.ortho-front',
            'cbct.ortho-molar',
            'cbct.ortho-jaw',
            'cbct.axial',
          ],
        ),
        _study('same_day', keys: ['cbct.tooth-46']),
        _study('old', day: DateTime(2024, 1, 5), keys: ['cbct.ortho-jaw']),
        _study('other', patient: 'pat_2', keys: ['cbct.ortho-jaw']),
      ];
      late WidgetRef ref;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            radiologyRepositoryProvider.overrideWithValue(_Repo(dir, studies)),
            radDoctorIdProvider.overrideWithValue('d'),
            radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
          ],
          child: Consumer(
            builder: (_, r, _) {
              ref = r..watch(radStudiesProvider);
              return const SizedBox();
            },
          ),
        ),
      );
      await t.pumpAndSettle();

      Future<List<OrthoPictureItem>> collect(Uint8List? tracing) async =>
          (await t.runAsync(
            () => collectOrthoPictures(
              ref: ref,
              currentStudy: current,
              currentImageId: 'i',
              currentTracingPng: tracing,
              currentCaption: 'Side ceph',
            ),
          ))!;

      // six pictures: everything stays ticked
      final six = await collect(null);
      expect(six.map((e) => e.caption), [
        'Tooth 11 slices',
        'Jaw joints (TMJ)',
        'Front teeth, side-on slices',
        'Molar slices',
        'Jaw cross-sections',
        'Tooth 46 slices',
      ]);
      expect(six.every((e) => e.included), isTrue);

      final seven = await collect(Uint8List(1));
      expect(seven.length, 7);
      expect(seven.where((e) => e.included).map((e) => e.caption), [
        'Side ceph',
        'Jaw joints (TMJ)',
      ]);
    },
  );

  testWidgets(
    'the dialog offers the patient page, nothing ticked for the patient',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('patient_dialog');
      addTearDown(() => dir.deleteSync(recursive: true));
      if (_out.isNotEmpty) {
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
      final study = _study('side', modality: 'ceph');
      final tracing = await t.runAsync(() => _png(300, 300));
      for (final (name, size) in const [
        ('pc', Size(1200, 900)),
        ('phone', Size(390, 844)),
      ]) {
        final key = GlobalKey();
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              radiologyRepositoryProvider.overrideWithValue(
                _Repo(dir, [study]),
              ),
              radDoctorIdProvider.overrideWithValue('d'),
              radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: CruTheme.day(),
                home: Consumer(
                  builder: (context, ref, _) {
                    ref.watch(radStudiesProvider);
                    return TextButton(
                      onPressed: () => showOrthoReportDialog(
                        context,
                        study: study,
                        imageId: 'i',
                        mode: 'side',
                        // overjet and overbite only: no jaw width on a side picture
                        points: const {
                          'Mo': Offset(300, 200),
                          'U1T': Offset(100, 210),
                          'L1T': Offset(112, 196),
                        },
                        mmPerPx: 0.5,
                        analysisKey: 'steiner',
                        currentTracingPng: tracing,
                        initialRemarks: '',
                        readOnly: false,
                        onSaveRemarks: (_) async {},
                      ),
                      child: const Text('open'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        expect(find.text('Remarks'), findsOneWidget);
        await t.tap(find.text('For the patient'));
        await t.pumpAndSettle();
        expect(find.text('Remarks'), findsNothing);
        expect(find.text('Overjet'), findsOneWidget);
        expect(find.text('Upper jaw width'), findsNothing);
        expect(
          find.text('I have checked this page for the patient.'),
          findsOneWidget,
        );
        final ticks = t.widgetList<RadCheck>(find.byType(RadCheck)).toList();
        // the picture, two measurements (both un-ticked) and the check box
        expect(ticks.map((c) => c.value), [true, false, false, false]);
        expect(t.takeException(), isNull);
        if (_out.isEmpty) continue;
        await t.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await box.toImage();
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$_out/dialog-$name.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          img.dispose();
        });
      }
    },
  );

  group('patient page PDF', () {
    const letterhead = RadLetterhead(
      clinicName: 'Smile Care Dental',
      doctorName: 'Dr. Test Doctor',
      qualification: 'MDS Orthodontics',
      regNo: 'KA-0000',
      phone: '+91 98000 00000',
    );

    test(
      'is one page with any number of pictures and long sentences',
      () async {
        final square = await _png(300, 300);
        for (final n in [0, 1, 2, 3, 4, 9]) {
          final pdf = await buildOrthoPatientPdf(
            OrthoPdfData(
              study: _study('side', modality: 'ceph'),
              letterhead: letterhead,
              pictures: [
                for (var i = 0; i < n; i++)
                  (caption: 'Picture $i', png: square),
              ],
              checked: n.isEven,
            ),
            [
              for (var i = 0; i < 5; i++) 'Sentence $i ${'long words ' * 13}',
              '   ',
            ],
          );
          expect(_pages(pdf), 1, reason: '$n pictures');
        }
      },
    );

    test('writes the pages to look at', () async {
      if (_out.isEmpty) return;
      final sheets = [
        for (final (view, caption) in const [
          ('ortho-front', 'Front teeth, side-on slices'),
          ('ortho-jaw', 'Jaw cross-sections'),
          ('ortho-molar', 'Molar slices'),
        ])
          (
            caption: caption,
            png: File('$_out/sheet-$view.png').readAsBytesSync(),
          ),
      ];
      final square = await _png(400, 400);
      final data = OrthoPdfData(
        study: _study('side', modality: 'ceph'),
        letterhead: letterhead,
        pictures: [(caption: 'Side ceph', png: square), ...sheets],
        checked: true,
        checkedBy: 'Dr. Test Doctor',
        checkedAt: DateTime(2026, 12, 20, 14, 30),
      );
      final sentences = orthoPatientLines(
        lateral: _bite('6.0 mm', '-1.5 mm'),
        penn: _penn(61.4, 58),
      ).map((l) => l.sentence).toList();
      File(
        '$_out/patient.pdf',
      ).writeAsBytesSync(await buildOrthoPatientPdf(data, sentences));
      File('$_out/patient-two.pdf').writeAsBytesSync(
        await buildOrthoPatientPdf(
          OrthoPdfData(
            study: data.study,
            letterhead: letterhead,
            pictures: sheets.take(2).toList(),
          ),
          sentences,
        ),
      );
      File('$_out/full.pdf').writeAsBytesSync(await buildOrthoReportPdf(data));
    });
  });
}
