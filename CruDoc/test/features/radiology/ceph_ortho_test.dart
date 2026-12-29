import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_front_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_report.dart';

Future<Uint8List> _samplePng() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFF202020), ui.BlendMode.src);
  c.drawCircle(
    const Offset(60, 60),
    24,
    Paint()..color = const Color(0xFFD0D0D0),
  );
  final img = await rec.endRecording().toImage(120, 120);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

RadStudy _baseStudy() => RadStudy.fromJson({
  'id': 'study_ortho_1',
  'patientId': 'pat_1',
  'patientName': 'Asha Rao',
  'modality': 'ceph',
  'description': 'Made from a 3D scan · Side',
  'images': [
    {'id': 'img_side', 'path': 'side.png', 'kind': 'raster', 'width': 400, 'height': 400},
  ],
  'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
  'extras': {
    'madeFrom3dScan': true,
    'orthoView': 'side',
  },
});

void main() {
  group('Lateral ceph overjet & overbite (mm)', () {
    test('measures normal positive overjet and overbite on left- and right-facing profiles', () {
      // Left-facing: Mo is at x=300, U1T at x=100 (left of Mo, more anterior),
      // L1T 12 px behind U1T (x=112) and 10 px superior (y=190 vs y=200).
      // Occlusal vector goes from Mo=(300, 195) to incisal=(106, 195) -> pure -x (left).
      final leftPts = <String, Offset>{
        'S': const Offset(280, 100),
        'N': const Offset(100, 100),
        'Mo': const Offset(300, 195),
        'U1T': const Offset(100, 200),
        'L1T': const Offset(112, 190),
      };
      final valsLeft = cephBiteValues(leftPts, 0.25);
      expect(valsLeft[0].measure.key, 'Overjet');
      expect(valsLeft[1].measure.key, 'Overbite');
      expect(valsLeft[0].measure.mean, isNull);
      expect(valsLeft[1].measure.mean, isNull);
      expect(valsLeft[0].value, closeTo(3.0, 0.01)); // 12 px * 0.25
      expect(valsLeft[1].value, closeTo(2.5, 0.01)); // 10 px * 0.25

      // Mirror X around x=200 -> right-facing profile: must give identical signed values.
      final rightPts = {
        for (final e in leftPts.entries) e.key: Offset(400 - e.value.dx, e.value.dy),
      };
      final valsRight = cephBiteValues(rightPts, 0.25);
      expect(valsRight[0].value, closeTo(3.0, 0.01));
      expect(valsRight[1].value, closeTo(2.5, 0.01));
    });

    test('reverse bite gives negative overjet and open bite gives negative overbite', () {
      // Right-facing (detected via Mo -> L1T/U1T without SN!).
      // Occlusal midpoint is at (200, 200), Mo at (100, 200) -> pure +x anterior.
      // U1T behind L1T by 8 px (-x), U1T superior to L1T by 12 px (gap / open bite).
      final pts = <String, Offset>{
        'Mo': const Offset(100, 200),
        'U1T': const Offset(196, 194),
        'L1T': const Offset(204, 206),
      };
      final vals = cephBiteValues(pts, 0.5);
      expect(vals[0].value, closeTo(-4.0, 0.01)); // reverse bite = negative overjet
      expect(vals[1].value, closeTo(-6.0, 0.01)); // open bite = negative overbite
    });

    test('rotates cleanly with a tilted occlusal plane', () {
      const ang = 0.25; // ~14.3 deg down toward anterior
      final ux = math.cos(ang), uy = math.sin(ang);
      final vx = -uy, vy = ux; // inferior perpendicular
      const mid = Offset(200, 200);
      final mo = mid - Offset(ux, uy) * 120;
      // Want overjet = +6 px along u, overbite = +8 px along v
      final u1t = mid + Offset(ux, uy) * 3 + Offset(vx, vy) * 4;
      final l1t = mid - Offset(ux, uy) * 3 - Offset(vx, vy) * 4;
      final vals = cephBiteValues({'Mo': mo, 'U1T': u1t, 'L1T': l1t}, 0.5);
      expect(vals[0].value, closeTo(3.0, 0.05));
      expect(vals[1].value, closeTo(4.0, 0.05));
    });

    test('requires scale (mmPerPx) and reports missing landmarks', () {
      final pts = <String, Offset>{
        'Mo': const Offset(100, 200),
        'U1T': const Offset(200, 200),
        'L1T': const Offset(190, 195),
      };
      final noScale = cephBiteValues(pts, null);
      expect(noScale[0].value, isNull);
      expect(noScale[0].needsScale, isTrue);

      final missingMo = cephBiteValues({'U1T': const Offset(200, 200)}, 0.5);
      expect(missingMo[0].value, isNull);
      expect(missingMo[0].missing, containsAll(['L1T', 'Mo']));
    });
  });

  group('Front ceph symmetry & Penn CBCT jaw width', () {
    test('computes perpendicular midline distances (R/L) and Penn jaw widths', () {
      // Midline vertical through x = 200; Right patient side at x < 200, Left at x > 200.
      final pts = <String, Offset>{
        'ML1': const Offset(200, 40),
        'ML2': const Offset(200, 320),
        'ZyR': const Offset(110, 110), // 90 px from midline
        'ZyL': const Offset(295, 112), // 95 px from midline
        'JR': const Offset(140, 175),
        'JL': const Offset(260, 175),
        'AgR': const Offset(125, 250),
        'AgL': const Offset(270, 252),
        'MxR': const Offset(136, 200), // Mx width = 132 px -> 66.0 mm at 0.5 mm/px
        'MxL': const Offset(268, 200),
        'MdR': const Offset(142, 225), // Md width = 116 px -> 58.0 mm at 0.5 mm/px
        'MdL': const Offset(258, 225),
      };
      final sym = computeFrontSymmetry(pts, 0.5);
      expect(sym.length, 5);
      expect(sym[0].label, 'Zygoma');
      expect(sym[0].rightMm, closeTo(45.0, 0.01));
      expect(sym[0].leftMm, closeTo(47.5, 0.01));
      expect(sym[0].diffMm, closeTo(2.5, 0.01));

      final penn = computePennWidth(pts, 0.5);
      expect(penn.upperMm, closeTo(66.0, 0.01));
      expect(penn.lowerMm, closeTo(58.0, 0.01));
      expect(penn.differenceMm, closeTo(8.0, 0.01));

      final saved = frontSavedValues(pts, 0.5);
      expect(saved.any((e) => e['key'] == 'Penn_Mx' && e['value'] == 66.0), isTrue);
      expect(saved.any((e) => e['key'] == 'Penn_Diff' && e['value'] == 8.0), isTrue);
    });

    test('right and left points swapped or on one side give no numbers', () {
      const mid = {'ML1': Offset(210, 40), 'ML2': Offset(190, 320)};
      FrontSymmetryRow zygoma(Offset r, Offset l) =>
          computeFrontSymmetry({...mid, 'ZyR': r, 'ZyL': l}, 0.5).first;
      expect(zygoma(const Offset(110, 110), const Offset(295, 112)).ready, isTrue);
      final swapped = zygoma(const Offset(295, 112), const Offset(110, 110));
      expect(swapped.swapped, isTrue);
      expect(swapped.rightMm, isNull);
      expect(zygoma(const Offset(230, 110), const Offset(295, 112)).swapped, isTrue);
    });

    test('front measurements stay gated without scale', () {
      final pts = <String, Offset>{
        'ML1': const Offset(200, 40),
        'ML2': const Offset(200, 320),
        'MxR': const Offset(140, 200),
        'MxL': const Offset(260, 200),
      };
      final sym = computeFrontSymmetry(pts, null);
      expect(sym[3].needsScale, isTrue);
      expect(sym[3].rightMm, isNull);
      final penn = computePennWidth(pts, null);
      expect(penn.needsScale, isTrue);
      expect(penn.upperMm, isNull);
      expect(frontSavedValues(pts, null), isEmpty);
    });
  });

  test('a report only takes pictures of the same exam', () {
    RadStudy study(String id, DateTime day, {String modality = 'ceph', String? from, String patient = 'pat_1'}) =>
        RadStudy.fromJson({
          'id': id,
          'patientId': patient,
          'patientName': 'A',
          'modality': modality,
          'images': const [],
          'studyDate': day.millisecondsSinceEpoch,
          'extras': {'fromCbctStudyId': ?from},
        });
    final day = DateTime(2026, 12, 20);
    final side = study('side', day, from: 'scan');
    expect(orthoSameExam(side, study('front', day, from: 'scan')), isTrue);
    expect(orthoSameExam(side, study('scan', DateTime(2026, 12, 1), modality: 'cbct')), isTrue);
    expect(orthoSameExam(side, study('old', DateTime(2024, 1, 5))), isFalse);
    expect(orthoSameExam(side, study('film', day)), isTrue);
    expect(orthoSameExam(side, study('other', day, patient: 'pat_2')), isFalse);
  });

  group('Orthodontic PDF builder', () {
    test('builds valid PDF and omits undone sections cleanly', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final png = await _samplePng();
      final study = _baseStudy();
      const letterhead = RadLetterhead(
        clinicName: 'Smile Care Dental',
        doctorName: 'Dr. Asha Iyer',
        qualification: 'MDS Orthodontics',
        phone: '+91 98000 00000',
      );

      final fullPdf = await buildOrthoReportPdf(
        OrthoPdfData(
          study: study,
          letterhead: letterhead,
          pictures: [(caption: 'Side ceph', png: png)],
          lateralTables: const [
            RadCephTable(
              imageId: 'img_side',
              analysis: 'Steiner',
              rows: [
                RadCephRow(name: 'Overjet', value: '3.2 mm', norm: '', deviates: false),
                RadCephRow(name: 'SNA', value: '82.1°', norm: '82 ± 2', deviates: false),
              ],
            ),
          ],
          frontSymmetry: const [
            FrontSymmetryRow(
              label: 'Zygoma',
              rightId: 'ZyR',
              leftId: 'ZyL',
              rightMm: 45.0,
              leftMm: 46.0,
              missing: [],
            ),
          ],
          pennWidth: const PennJawWidthResult(
            upperMm: 64.0,
            lowerMm: 59.0,
            missingUpper: [],
            missingLower: [],
            needsScale: false,
          ),
          remarks: 'Mild Class II skeletal tendency; transverse width adequate.',
          coverageNote: 'Scan (80 × 80 × 80 mm) does not reach top of cranium.',
          checked: true,
          checkedBy: 'Dr. Asha Iyer',
          checkedAt: DateTime(2026, 12, 20, 14, 30),
        ),
      );
      expect(ascii.decode(fullPdf.sublist(0, 5)), '%PDF-');

      // Minimal / partial: no pictures, no front measurements, no remarks, draft mode, B&W.
      final minimalPdf = await buildOrthoReportPdf(
        OrthoPdfData(
          study: study,
          letterhead: letterhead,
          checked: false,
          blackWhite: true,
        ),
      );
      expect(ascii.decode(minimalPdf.sublist(0, 5)), '%PDF-');
      expect(minimalPdf.length, lessThan(fullPdf.length));
    });

    test('older saved ceph studies without mode/remarks decode without breaking', () {
      final legacy = RadStudy.fromJson({
        'id': 'legacy_ceph',
        'patientId': 'pat_1',
        'patientName': 'Legacy Patient',
        'modality': 'ceph',
        'images': [
          {'id': 'i1', 'path': 'c.png', 'kind': 'raster'},
        ],
        'studyDate': DateTime(2025, 6, 1).millisecondsSinceEpoch,
        'extras': {
          'ceph': {
            'i1': {
              'analysis': 'steiner',
              'landmarks': {
                'S': [100.0, 120.0],
                'N': [220.0, 120.0],
              },
              'customFutureKey': {'nested': true},
            },
          },
        },
      });
      final mine = (legacy.extras['ceph'] as Map)['i1'] as Map;
      expect(mine['analysis'], 'steiner');
      expect(mine['mode'], isNull);
      expect((mine['customFutureKey'] as Map)['nested'], isTrue);
    });
  });
}
