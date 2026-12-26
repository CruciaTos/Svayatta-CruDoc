import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_textures.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_editor_screen.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/viewer/finding_dialog.dart';
import 'package:doctor_management_app/features/radiology/viewer/side_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewport.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ai/teeth_panel.dart';
import 'package:doctor_management_app/features/dental/records/perio_chart_screen.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Photographs the area filter, the finding details, the visit's report, the
/// print choices and the bone level row of the gum chart.
///   flutter test test/tool/xray_report_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.saved);

  final Directory dir;
  RadStudy saved;
  final others = <RadStudy>[];
  RadReport? report;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => [saved, ...others];
  @override
  Future<RadStudy?> study(String id) async => saved;

  /// Set to make writing the study fail.
  var fail = false;
  final audits = <String>[];

  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async {
    if (fail) throw const FileSystemException('disk full');
    saved = s;
  }

  @override
  Future<Directory> studyDir(String doctorId, String studyId) async => dir;
  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));
  @override
  Future<List<RadReport>> reports(String doctorId) async => [?report];
  @override
  Future<void> saveReport(String doctorId, RadReport r) async => report = r;
  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];
  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];
  @override
  Future<RadSettings> settings(String doctorId) async =>
      const RadSettings(aiEnabled: {'secondRead': true});
  @override
  Future<void> addAudit(String doctorId, RadAuditEvent e) async =>
      audits.add(e.action);
  @override
  Future<bool?> isSynced(String id) async => true;
  @override
  Future<void> saveSettings(String doctorId, RadSettings s) async {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

RadAiFinding _f(
  String id,
  RadAiKind kind,
  String tooth,
  Rect box, {
  double sure = 1,
  String status = 'pending',
  String label = '',
}) => RadAiFinding(
  id: id,
  kind: kind,
  label: label,
  confidence: sure,
  tooth: tooth,
  box: box,
  status: status,
);

RadStudy _study() {
  var s = RadStudy.fromJson({
    'id': 's',
    'patientId': 'p',
    'patientName': 'Test Patient',
    'modality': 'opg',
    'images': [
      {
        'id': 'i',
        'path': 'xray.png',
        'kind': 'raster',
        'width': 1400,
        'height': 700,
      },
    ],
    'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
    'aiReads': [
      {
        'id': 'r',
        'imageId': 'i',
        'model': 'sample',
        'findings': [
          _f('a', RadAiKind.caries, '46', _box(1, 2), sure: 0.82).toJson(),
          _f('b', RadAiKind.periapical, '36', _box(1, 13), sure: 0.44).toJson(),
        ],
      },
    ],
  });
  s = radWithHandMark(s, 'i', _f('c', RadAiKind.crown, '16', _box(0, 2)));
  s = radWithHandMark(
    s,
    'i',
    _f('d', RadAiKind.impacted, '48', _box(1, 0), label: 'Leaning forward'),
  );
  return s;
}

Rect _box(int row, int i) => Rect.fromLTWH(
  (108 + i * 75) / 1400,
  (row == 0 ? 130 : 360) / 700,
  70 / 1400,
  200 / 700,
);

/// Two rows of tooth shapes: enough to see where marks land.
Future<Uint8List> _xray() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFF1A1A1A), BlendMode.src);
  for (var row = 0; row < 2; row++) {
    for (var i = 0; i < 16; i++) {
      final r = _box(row, i);
      final px = Rect.fromLTRB(
        r.left * 1400,
        r.top * 700,
        r.right * 1400,
        r.bottom * 700,
      ).deflate(6);
      c.drawRRect(
        RRect.fromRectAndRadius(px, const Radius.circular(24)),
        Paint()..color = const Color(0xFFB0B0B0),
      );
    }
  }
  final image = await rec.endRecording().toImage(1400, 700);
  final b = await image.toByteData(format: ui.ImageByteFormat.png);
  return b!.buffer.asUint8List();
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('xray_render'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> ready(WidgetTester t) async {
    Directory(_out).createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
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
    await t.runAsync(() async {
      await ToothTextures.instance.ensureLoaded();
      await ToothTextures.instance.settled;
    });
    await t.runAsync(() async {
      await File(p.join(dir.path, 'xray.png')).writeAsBytes(await _xray());
    });
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  final key = GlobalKey();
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

  Widget app(
    _Repo repo,
    Widget home, {
    required bool dark,
    RadAiProvider? ai,
    XrayAiStatus? server,
    ClinicAccess? access,
  }) => ProviderScope(
    overrides: [
      clinicAccessProvider.overrideWith(
        (_) => Stream.value(access ?? ClinicAccess.owner('d')),
      ),
      if (server != null)
        xrayAiStatusProvider.overrideWith((_) async => server),
      if (ai != null) ...[
        radAiProviderProvider.overrideWithValue(ai),
        patientRecordsProvider((
          patientId: 'p',
          kind: RecKind.aiConsent,
        )).overrideWith(
          (_) async => [
            DentalRecord.create('p', RecKind.aiConsent, {
              'use': 'xray',
              'agreed': true,
              'version': kXrayAiConsentVersion,
            }),
          ],
        ),
      ],
      radiologyRepositoryProvider.overrideWithValue(repo),
      radDoctorIdProvider.overrideWithValue('d'),
      radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
      radReferrersProvider.overrideWith((_) async => const []),
      doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
      toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
      dentalDoctorIdProvider.overrideWithValue('d'),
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


  RadStudy visit() {
    var s = radChangeFinding(
      _study(),
      'a',
      (f) => f.copyWith(status: 'accepted', decayDepth: 'dentin'),
    );
    s = radChangeFinding(s, 'b', (f) => f.copyWith(status: 'accepted'));
    return radWithHandMark(
      s,
      'i',
      _f(
        'g',
        RadAiKind.boneLoss,
        '26',
        _box(0, 13),
        status: 'accepted',
      ).copyWith(boneGrade: 'moderate', boneShape: 'horizontal'),
    );
  }

  // A small X-ray of the same visit: one finding and a measured bone level.
  RadStudy small() => radWithHandMark(
    RadStudy.fromJson({
      'id': 'x',
      'patientId': 'p',
      'patientName': 'Test Patient',
      'modality': 'iopa',
      'studyDate': DateTime(2026, 12, 20, 10, 42).millisecondsSinceEpoch,
      'images': [
        {
          'id': 'i',
          'path': 'xray.png',
          'kind': 'raster',
          'width': 1400,
          'height': 700,
        },
      ],
      'calibration': {'i': 0.05},
      'annotations': {
        'i': [
          {
            'id': 'lv',
            'kind': 'boneLevel',
            'text': '36',
            'points': [
              [1150, 360],
              [1150, 430],
              [1150, 560],
            ],
          },
        ],
      },
    }),
    'i',
    _f('z', RadAiKind.caries, '46', _box(1, 2), status: 'accepted'),
  );

  _Repo both() => _Repo(dir, visit())..others.add(small());

  Future<void> leave(WidgetTester t) async {
    debugDefaultTargetPlatformOverride = null;
    t.view.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 9));
  }

  for (final (name, phone, dark) in const [
    ('pc', false, false),
    ('pc_dark', false, true),
    ('phone', true, false),
    ('phone_dark', true, true),
  ]) {
    void screen(WidgetTester t) {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view
        ..physicalSize = phone ? const Size(412, 915) : const Size(1440, 900)
        ..devicePixelRatio = 1;
    }

    final ratio = phone ? 2.0 : 1.0;

    testWidgets('areas and details $name', skip: _out.isEmpty, (t) async {
      screen(t);
      await ready(t);
      final repo = both();
      await t.pumpWidget(
        app(
          repo,
          RadViewerScreen(studyId: 's', initialStudy: repo.saved),
          dark: dark,
        ),
      );
      await settle(t);
      if (phone) {
        await t.tap(find.text('Tooth').last);
        await settle(t);
        await t.tap(find.text('Findings'));
      } else {
        await t.tap(find.text('Teeth').last);
      }
      await settle(t);
      await photo(t, 'teeth_all_$name', ratio);
      await t.ensureVisible(find.text('Perio').last);
      await t.tap(find.text('Perio').last);
      await settle(t);
      await photo(t, 'teeth_perio_$name', ratio);
      final picked = ProviderScope.containerOf(
        t.element(find.byType(RadTeethPanel)),
      ).read(radAreaProvider);
      expect(picked, RadArea.perio);
      // The edit window of the bone loss finding.
      await t.ensureVisible(find.byTooltip('Edit').last);
      await settle(t);
      await t.tap(find.byTooltip('Edit').last);
      await settle(t);
      await t.ensureVisible(find.text('Horizontal'));
      await settle(t);
      await photo(t, 'dialog_bone_$name', ratio);
      // Turned into decay: it leaves Perio, so the filter lets go of it.
      await t.ensureVisible(find.text('Caries').first);
      await t.tap(find.text('Caries').first);
      await settle(t);
      await t.ensureVisible(find.text('Near the pulp'));
      await settle(t);
      await photo(t, 'dialog_decay_$name', ratio);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(
        ProviderScope.containerOf(
          t.element(find.byType(RadTeethPanel)),
        ).read(radAreaProvider),
        isNull,
      );
      await leave(t);
    });

    testWidgets('visit report and print $name', skip: _out.isEmpty, (t) async {
      screen(t);
      await ready(t);
      final repo = both();
      await t.pumpWidget(
        app(repo, const RadReportEditorScreen(studyId: 's'), dark: dark),
      );
      await settle(t);
      await t.ensureVisible(find.text('Include'));
      await settle(t);
      await photo(t, 'report_offer_$name', ratio);
      await t.tap(find.text('Include'));
      await settle(t);
      await t.ensureVisible(find.text('Take out'));
      await settle(t);
      await photo(t, 'report_included_$name', ratio);
      await t.pump(const Duration(seconds: 3));
      await settle(t);
      expect(repo.report!.included.single.studyId, 'x');
      expect(repo.report!.toothFindings['46'], contains('(from IOPA)'));
      // Reopened, it is still there.
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        app(repo, const RadReportEditorScreen(studyId: 's'), dark: dark),
      );
      await settle(t);
      expect(find.text('Take out'), findsOneWidget);
      await t.tap(find.byTooltip('Share').evaluate().isEmpty
          ? find.text('Share')
          : find.byTooltip('Share'));
      await settle(t);
      await photo(t, 'share_$name', ratio);
      await t.tap(find.text('Black and white'));
      await settle(t);
      expect(
        (await SharedPreferences.getInstance()).getBool(kRadPrintBlackWhite),
        isTrue,
      );
      await t.tapAt(const Offset(5, 5));
      await settle(t);
      await t.ensureVisible(find.text('Take out'));
      await settle(t);
      await t.tap(find.text('Take out'));
      await settle(t);
      await t.tap(find.text('Take out').last);
      await settle(t);
      await t.pump(const Duration(seconds: 3));
      await settle(t);
      expect(repo.report!.included, isEmpty);
      expect(repo.report!.toothFindings.values.join(), isNot(contains('from')));
      await leave(t);
    });

    testWidgets('gum chart $name', skip: _out.isEmpty, (t) async {
      screen(t);
      await ready(t);
      final exam = DentalRecord.create('p', RecKind.perio, {
        'teeth': {
          '36': {
            'pd': [3, 2, 3, 3, 2, 3],
          },
        },
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            radiologyRepositoryProvider.overrideWithValue(both()),
            radDoctorIdProvider.overrideWithValue('d'),
            radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
            doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
            toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
            for (final kind in [RecKind.perio, RecKind.perioDx])
              patientRecordsProvider((patientId: 'p', kind: kind)).overrideWith(
                (_) async => kind == RecKind.perio ? [exam] : [],
              ),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? CruTheme.evening() : CruTheme.day(),
              home: Scaffold(
                body: SafeArea(
                  child: PerioChartScreen(
                    // Phones show it inside Charting's Perio tab.
                    embedded: phone,
                    patient: Patient(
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
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(t);
      await photo(t, 'perio_top_$name', ratio);
      expect(find.text('X-ray bone\n(mm)'), findsOneWidget);
      await t.ensureVisible(find.text('X-ray bone\n(mm)'));
      await settle(t);
      if (phone) {
        // Tooth 36 is at the far right of the lower arch.
        await t.drag(find.text('36'), const Offset(-700, 0));
        await settle(t);
      }
      await photo(t, 'perio_$name', ratio);
      await leave(t);
    });
  }

  testWidgets('PDFs of a visit, colour and black and white', skip: _out.isEmpty, (
    t,
  ) async {
    await ready(t);
    final s = visit();
    final other = small();
    final own = radReportText(s);
    final more = radIncludeXray(other, 'IOPA', own.teeth);
    final report = RadReport(
      id: 'r',
      studyId: 's',
      patientId: 'p',
      title: 'OPG report',
      toothFindings: more.teeth,
      impression: 'Decay on 46.',
      status: RadReportStatus.preliminary,
      included: const [(studyId: 'x', label: 'IOPA')],
      createdAt: DateTime(2026, 12, 20),
      updatedAt: DateTime(2026, 12, 20),
    );
    await t.runAsync(() async {
      final image = await decodeImageFromList(await _xray());
      final pic = await radCloseUpPng(image, _box(1, 2));
      for (final bw in [false, true]) {
        final data = RadReportPdfData(
          study: s,
          report: report,
          letterhead: const RadLetterhead(doctorName: 'Test Dentist'),
          closeUps: {'46': bw ? radGreyPng(pic) : pic},
          moreCloseUps: {
            '46': [(from: 'IOPA', png: bw ? radGreyPng(pic) : pic)],
          },
          measurements: [
            for (final r in radBoneRows(other, 'IOPA'))
              (label: r.label, value: r.value),
          ],
          included: const ['IOPA: 20 Dec 2026, 10:42'],
          blackWhite: bw,
        );
        final tag = bw ? 'bw' : 'colour';
        await File(
          '$_out/report_$tag.pdf',
        ).writeAsBytes(await buildRadReportPdf(data));
        await File(
          '$_out/patient_$tag.pdf',
        ).writeAsBytes(await buildRadPatientPdf(data));
      }
    });
  });
}
