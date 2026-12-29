import 'dart:io';
import 'dart:ui' as ui;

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
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Render test for ortho ceph screens (Side, Front, Light/Dark, PC/Phone, and
/// Ortho PDF dialog). Saves screenshots when run with:
///   flutter test test/tool/ortho_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.studiesList);

  final Directory dir;
  final List<RadStudy> studiesList;
  final audits = <String>[];

  @override
  Future<List<RadStudy>> studies(String doctorId) async => studiesList;

  @override
  Future<RadStudy?> study(String id) async {
    for (final s in studiesList) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async {
    final i = studiesList.indexWhere((e) => e.id == s.id);
    if (i >= 0) {
      studiesList[i] = s;
    } else {
      studiesList.add(s);
    }
  }

  @override
  Future<Directory> studyDir(String doctorId, String studyId) async => dir;

  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));

  @override
  Future<List<RadReport>> reports(String doctorId) async => const [];

  @override
  Future<void> saveReport(String doctorId, RadReport r) async {}

  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];

  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];

  @override
  Future<List<RadReferrer>> referrers(String doctorId) async => const [];

  @override
  Future<RadSettings> settings(String doctorId) async => const RadSettings(
    signatureName: 'Dr. Asha Iyer',
    qualification: 'MDS Orthodontics',
    regNo: 'KA-4210',
  );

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

Future<Uint8List> _mockCephPng(bool front) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFF101318), ui.BlendMode.src);
  final bone = Paint()..color = const Color(0xFFCFD6E0);
  final soft = Paint()..color = const Color(0xFF474E5B);
  if (front) {
    c.drawOval(const Rect.fromLTWH(200, 120, 400, 560), soft);
    c.drawOval(const Rect.fromLTWH(230, 150, 340, 480), bone);
    c.drawRect(const Rect.fromLTWH(290, 360, 220, 120), Paint()..color = const Color(0xFF232830));
  } else {
    c.drawOval(const Rect.fromLTWH(160, 110, 460, 560), soft);
    c.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(190, 150, 370, 470), const Radius.circular(80)),
      bone,
    );
  }
  final img = await rec.endRecording().toImage(800, 800);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bytes!.buffer.asUint8List();
}

List<RadStudy> _studies() {
  final now = DateTime(2026, 12, 20).millisecondsSinceEpoch;
  final side = RadStudy.fromJson({
    'id': 's_side',
    'patientId': 'p1',
    'patientName': 'Asha Rao',
    'modality': 'ceph',
    'description': 'Made from a 3D scan · Side',
    'images': [
      {
        'id': 'img_side',
        'path': 'side.png',
        'kind': 'raster',
        'width': 800,
        'height': 800,
        'seriesDescription': 'Side ceph · Made from a 3D scan',
        'pixelSpacingMm': 0.3,
      },
    ],
    'studyDate': now,
    'extras': {
      'madeFrom3dScan': true,
      'orthoView': 'side',
      'orthoCoverageNote': 'Scan (90 × 90 × 90 mm) does not reach top of cranium. Missing parts are left blank.',
      'ceph': {
        'img_side': {
          'mode': 'side',
          'analysis': 'steiner',
          'landmarks': {
            'S': [500.0, 220.0],
            'N': [220.0, 220.0],
            'A': [230.0, 360.0],
            'B': [245.0, 460.0],
            'Mo': [420.0, 415.0],
            'U1T': [225.0, 420.0],
            'L1T': [236.0, 410.0],
          },
          'remarks': 'Overjet 3.3 mm, Overbite 3.0 mm.',
        },
      },
    },
  });

  final front = RadStudy.fromJson({
    'id': 's_front',
    'patientId': 'p1',
    'patientName': 'Asha Rao',
    'modality': 'ceph',
    'description': 'Made from a 3D scan · Front',
    'images': [
      {
        'id': 'img_front',
        'path': 'front.png',
        'kind': 'raster',
        'width': 800,
        'height': 800,
        'seriesDescription': 'Front ceph · Made from a 3D scan',
        'pixelSpacingMm': 0.3,
      },
    ],
    'studyDate': now,
    'extras': {
      'madeFrom3dScan': true,
      'orthoView': 'front',
      'ceph': {
        'img_front': {
          'mode': 'front',
          'landmarks': {
            'ML1': [400.0, 140.0],
            'ML2': [400.0, 620.0],
            'ZyR': [240.0, 290.0],
            'ZyL': [564.0, 292.0],
            'MxR': [290.0, 410.0],
            'MxL': [514.0, 410.0],
            'MdR': [302.0, 460.0],
            'MdL': [498.0, 460.0],
          },
          'remarks': 'Transverse maxillary width adequate.',
        },
      },
    },
  });
  return [side, front];
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ortho_render'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> ready(WidgetTester t) async {
    if (_out.isNotEmpty) Directory(_out).createSync(recursive: true);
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
      await File(p.join(dir.path, 'side.png')).writeAsBytes(await _mockCephPng(false));
      await File(p.join(dir.path, 'front.png')).writeAsBytes(await _mockCephPng(true));
    });
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  final key = GlobalKey();
  Future<void> snap(WidgetTester t, String name, double ratio) async {
    expect(t.takeException(), isNull, reason: name);
    if (_out.isEmpty) return;
    await t.runAsync(() async {
      final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await box.toImage(pixelRatio: ratio);
      final b = await img.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(b!.buffer.asUint8List());
      img.dispose();
    });
  }

  Widget app(_Repo repo, Widget home, {required bool dark, ClinicAccess? access}) =>
      ProviderScope(
        overrides: [
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(access ?? ClinicAccess.owner('d')),
          ),
          xrayAiStatusProvider.overrideWith((_) async => null),
          radiologyRepositoryProvider.overrideWithValue(repo),
          radDoctorIdProvider.overrideWithValue('d'),
          radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
          radReferrersProvider.overrideWith((_) async => const []),
          doctorProfileProvider.overrideWith((_) => Stream.value(null)),
          doctorIdentityProvider.overrideWithValue(
            const DoctorIdentity(fullName: 'Dr. Asha Iyer', clinicName: 'Smile Care Dental'),
          ),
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

  testWidgets('renders side & front ortho screens, phone layout, read-only, and PDF dialog', (t) async {
    await ready(t);
    final repo = _Repo(dir, _studies());

    Future<void> renderView({
      required String name,
      required Size size,
      required double ratio,
      required bool dark,
      required String studyId,
      required String imageId,
      ClinicAccess? access,
    }) async {
      t.view.physicalSize = size * ratio;
      t.view.devicePixelRatio = ratio;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      await t.pumpWidget(
        app(
          repo,
          RadCephScreen(key: UniqueKey(), studyId: studyId, imageId: imageId),
          dark: dark,
          access: access,
        ),
      );
      await settle(t);
      await snap(t, name, ratio);
    }

    await renderView(
      name: 'ortho-side-pc-light',
      size: const Size(1440, 913),
      ratio: 1,
      dark: false,
      studyId: 's_side',
      imageId: 'img_side',
    );
    expect(find.textContaining('Made from a 3D scan'), findsOneWidget);
    expect(find.text('Partial 3D scan'), findsOneWidget);
    expect(find.text('Overjet'), findsOneWidget);
    expect(find.text('Overbite'), findsOneWidget);

    await renderView(
      name: 'ortho-side-pc-dark',
      size: const Size(1440, 913),
      ratio: 1,
      dark: true,
      studyId: 's_side',
      imageId: 'img_side',
    );

    await renderView(
      name: 'ortho-front-pc-light',
      size: const Size(1440, 913),
      ratio: 1,
      dark: false,
      studyId: 's_front',
      imageId: 'img_front',
    );
    expect(find.text('Zygoma'), findsOneWidget);
    expect(find.text('Upper jaw width'), findsOneWidget);
    expect(find.text('Lower jaw width'), findsOneWidget);

    await renderView(
      name: 'ortho-front-pc-dark',
      size: const Size(1440, 913),
      ratio: 1,
      dark: true,
      studyId: 's_front',
      imageId: 'img_front',
    );

    // Phone layout (390 x 844) + Analysis tab check (Front)
    await renderView(
      name: 'ortho-side-phone-light',
      size: const Size(390, 844),
      ratio: 3,
      dark: false,
      studyId: 's_side',
      imageId: 'img_side',
    );
    await renderView(
      name: 'ortho-front-phone-light',
      size: const Size(390, 844),
      ratio: 3,
      dark: false,
      studyId: 's_front',
      imageId: 'img_front',
    );
    await t.tap(find.text('Analysis'));
    await settle(t);
    await snap(t, 'ortho-front-phone-analysis', 3);

    // Read-only PC check
    await renderView(
      name: 'ortho-side-readonly-pc',
      size: const Size(1440, 913),
      ratio: 1,
      dark: false,
      studyId: 's_side',
      imageId: 'img_side',
      access: const ClinicAccess(
        clinicId: 'c',
        uid: 'd',
        roleId: 'viewer',
        roleName: 'Viewer',
        kind: MemberKind.staff,
        perms: {ClinicPermission.clinicalView},
      ),
    );
    expect(find.text('Clear all landmarks'), findsNothing);

    // Ortho PDF dialog check
    await renderView(
      name: 'ortho-side-for-pdf',
      size: const Size(1440, 913),
      ratio: 1,
      dark: false,
      studyId: 's_side',
      imageId: 'img_side',
    );
    await t.tap(find.text('Ortho PDF'));
    await settle(t);
    expect(
      find.text('I have checked the pictures, measurements, and remarks.'),
      findsOneWidget,
    );
    await snap(t, 'ortho-pdf-dialog-light', 1);
  });
}
