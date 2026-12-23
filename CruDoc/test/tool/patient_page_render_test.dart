import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../patients/patients_fixtures.dart';

/// Photographs the patient page, and the physio chart opened from it, as each kind of login sees it. Run alone:
///   flutter test test/tool/patient_page_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

void main() {
  testWidgets('photographs the patient page', skip: _out.isEmpty, (t) async {
    Directory(_out).createSync(recursive: true);
    await loadGoldenFonts();
    final patient = fixturePatients.firstWhere((p) => p.id == 'p_soham');
    Widget page() => PatientDetailsView(patientId: 'p_soham', onBack: () {});
    Widget chart(PhysioTab tab) =>
        PhysioScreen(patient: patient, initialTab: tab);
    final shots = [
      ('phone_physio', DoctorSpecialtyType.physiotherapy, true, true, page()),
      (
        'phone_physio_manager',
        DoctorSpecialtyType.physiotherapy,
        false,
        true,
        page(),
      ),
      ('phone_dentist', DoctorSpecialtyType.dentist, true, true, page()),
      ('phone_gp', DoctorSpecialtyType.generalPhysician, true, true, page()),
      ('pc_physio', DoctorSpecialtyType.physiotherapy, true, false, page()),
      ('pc_dentist', DoctorSpecialtyType.dentist, true, false, page()),
      ('pc_gp', DoctorSpecialtyType.generalPhysician, true, false, page()),
      for (final phone in [true, false])
        for (final tab in [PhysioTab.records, PhysioTab.wrapUp])
          (
            '${phone ? 'phone' : 'pc'}_physio_${tab.name}',
            DoctorSpecialtyType.physiotherapy,
            true,
            phone,
            chart(tab),
          ),
      // The sidebar page at its narrowest, with a long name.
      (
        'pc_physio_narrow',
        DoctorSpecialtyType.physiotherapy,
        true,
        false,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 860,
            child: PhysioScreen(
              patient: patient.copyWith(
                firstName: 'Venkatanarasimharajuvaripeta',
                lastName: 'Subrahmanyam Chandrasekhar',
              ),
              initialTab: PhysioTab.wrapUp,
              embedded: true,
              picker: const TextField(),
            ),
          ),
        ),
      ),
      (
        'pc_gp_wrapUp',
        DoctorSpecialtyType.generalPhysician,
        true,
        false,
        chart(PhysioTab.wrapUp),
      ),
    ];
    for (final (name, specialty, clinical, phone, child) in shots) {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view.physicalSize = phone
          ? const Size(393, 852)
          : const Size(1360, 860);
      t.view.devicePixelRatio = 1;
      final key = GlobalKey();
      await t.pumpWidget(
        ProviderScope(
          key: ValueKey(name),
          overrides: [
            ...patientsOverrides(
              patients: name == 'pc_physio_narrow'
                  ? const []
                  : fixturePatients,
              visits: const [],
              specialty: specialty,
            ),
            clinicAccessProvider.overrideWith(
              (_) => Stream.value(ClinicAccess.owner('d', clinical: clinical)),
            ),
            activeClinicProvider.overrideWith((_) => Stream.value(null)),
            patientRecordsProvider.overrideWith((_, _) async => const []),
            patientFilesProvider.overrideWith((_, _) async => const []),
            radStudiesProvider.overrideWith((_) async => const []),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: CruTheme.day(),
              home: Scaffold(body: child),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      final problem = t.takeException();
      final words = [
        for (final w in t.widgetList<Text>(find.byType(Text))) ?w.data,
      ];
      debugPrint('$name | ${problem ?? 'ok'} | ${words.join(' / ')}');
      await t.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: phone ? 1.5 : 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$_out/$name.png').writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
    }
    debugDefaultTargetPlatformOverride = null;
    t.view.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
