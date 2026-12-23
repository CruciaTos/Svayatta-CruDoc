import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/chart_timeline.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/tooth_detail_view.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/chart_session_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/perio_chart_screen.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Photographs the tooth page. Run alone:
///   flutter test test/tool/tooth_detail_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

void main() {
  testWidgets('photographs the tooth page', skip: _out.isEmpty, (tester) async {
    Directory(_out).createSync(recursive: true);
    final geist = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      geist.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await geist.load();

    // (name, tooth, condition, treatment, dark, phone, page)
    const shots = [
      ('phone_27_finding', '27', null, null, false, true, 'Finding'),
      ('phone_27_tooth', '27', null, null, false, true, 'Tooth'),
      ('phone_46_caries_tooth', '46', 'caries', null, false, true, 'Tooth'),
      ('phone_11_finding_dark', '11', 'fractured', null, true, true, 'Finding'),
      ('phone_36_implant_dark', '36', null, 'implant', true, true, 'Tooth'),
      ('phone_55_milk', '55', 'caries', null, false, true, 'Finding'),
      ('pc_17', '17', 'periapicalLesion', null, false, false, ''),
      ('pc_33_dark', '33', 'missing', null, true, false, ''),
    ];
    for (final (name, tooth, cond, treat, dark, phone, page) in shots) {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      final size = phone ? const Size(412, 915) : Size(1360, dark ? 1240 : 860);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final now = DateTime(2026, 12, 20);
      final entries = [
        if (cond != null || treat != null)
          ToothChartEntryModel(
            id: 'e',
            doctorId: 'd',
            patientId: 'p',
            toothNumber: tooth,
            condition: cond,
            treatment: treat,
            surface: cond == 'caries' ? 'occlusal' : null,
            recordedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
      ];
      final perio = PerioTooth();
      for (var i = 0; i < 6; i++) {
        perio.pd[i] = 3 + i % 3;
        perio.rec[i] = 1;
      }
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(name),
          overrides: [
            patientToothChartProvider.overrideWith((_, _) async => entries),
            patientTreatmentPlanProvider.overrideWith(
              (_, _) async => <TreatmentPlanLineItemModel>[],
            ),
            patientProcedureLogProvider.overrideWith(
              (_, _) async => <DentalProcedureLogModel>[],
            ),
            toothNumberingProvider.overrideWith(
              (_) async => ToothNumbering.fdi,
            ),
            dentalDoctorIdProvider.overrideWithValue('d'),
            patientSummaryProvider.overrideWith(
              (_, _) => const AsyncData(null),
            ),
            chartTimelineProvider.overrideWith(
              (_, _) => ChartTimeline(const [], entries, now: now),
            ),
            patientRecordsProvider.overrideWith(
              (_, k) async => [
                if (k.kind == RecKind.perio && cond == 'caries')
                  DentalRecord.create('p', RecKind.perio, {
                    'teeth': {tooth: perio.toJson()},
                  }, at: now),
              ],
            ),
            patientFilesProvider.overrideWith((_, _) async => const []),
            radStudiesProvider.overrideWith((_) async => const []),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? CruTheme.evening() : CruTheme.day(),
              home: Material(
                child: ToothDetailView(patient: _patient, tooth: tooth),
              ),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.runAsync(() async {
          for (final e in find.byType(Image).evaluate().toList()) {
            await precacheImage((e.widget as Image).image, e);
          }
        });
        await tester.pump(const Duration(milliseconds: 200));
      }

      await settle();
      if (phone && find.text(page).evaluate().isNotEmpty) {
        await tester.tap(find.text(page).first);
        await settle();
      }
      expect(tester.takeException(), isNull, reason: name);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final picture = await box.toImage(pixelRatio: phone ? 2 : 1.4);
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        await File('$_out/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        picture.dispose();
      });
    }
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
  });
}

final _patient = Patient(
  id: 'p',
  firstName: 'Asha',
  lastName: 'Patil',
  phone: '',
  gender: 'Female',
  dateOfBirth: DateTime(1990, 4, 2),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);
