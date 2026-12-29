import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/viewer/side_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.saved);

  final Directory dir;
  RadStudy saved;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => [saved];
  @override
  Future<RadStudy?> study(String id) async => saved;
  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async => saved = s;
  @override
  Future<Directory> studyDir(String doctorId, String studyId) async => dir;
  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));
  @override
  Future<List<RadReport>> reports(String doctorId) async => const [];
  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];
  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];
  @override
  Future<RadSettings> settings(String doctorId) async => const RadSettings();
  @override
  Future<void> saveSettings(String doctorId, RadSettings s) async {}
  @override
  Future<void> addAudit(String doctorId, RadAuditEvent e) async {}
  @override
  Future<bool?> isSynced(String id) async => true;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

void main() {
  testWidgets('on a phone, picking a tool brings the image back', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('phone_panel');
    addTearDown(() => dir.deleteSync(recursive: true));
    await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
        const Rect.fromLTWH(0, 0, 90, 120),
        Paint()..color = const Color(0xFF808080),
      );
      final image = await rec.endRecording().toImage(90, 120);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        p.join(dir.path, 'x.png'),
      ).writeAsBytesSync(png!.buffer.asUint8List());
    });
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    final study = RadStudy.fromJson({
      'id': 's',
      'patientId': 'p',
      'patientName': 'Test Patient',
      'modality': 'iopa',
      'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
      'images': [
        {
          'id': 'i',
          'path': 'x.png',
          'kind': 'raster',
          'width': 90,
          'height': 120,
        },
      ],
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d')),
          ),
          radiologyRepositoryProvider.overrideWithValue(_Repo(dir, study)),
          radDoctorIdProvider.overrideWithValue('d'),
          radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
          radReferrersProvider.overrideWith((_) async => const []),
          doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
          toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
          dentalDoctorIdProvider.overrideWithValue('d'),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: RadViewerScreen(studyId: 's', initialStudy: study),
        ),
      ),
    );
    await settle();
    final panel = find.byType(RadViewerSidePanel);
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await settle();
    }

    await tap('Tooth');
    await tap('Findings');
    expect(panel, findsOneWidget);
    await tap('Bone level');
    expect(panel, findsNothing);
    const how = 'Drag from the enamel edge to the bone, then tap the root tip';
    expect(find.text(how), findsOneWidget);

    // Already the tool: the image comes back and the tool stays on.
    await tap('Findings');
    expect(panel, findsOneWidget);
    await tap('Bone level');
    expect(panel, findsNothing);
    expect(find.text(how), findsOneWidget);

    // With the image in view, tapping it again switches it off.
    await tap('Bone level');
    expect(find.text(how), findsNothing);

    await tap('Findings');
    await tap('Move');
    expect(panel, findsNothing);

    debugDefaultTargetPlatformOverride = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
