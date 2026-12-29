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
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opened the way the chart opens it: the pop-up decides how much width the
/// page gets, so drawing the page alone would miss a page that is cut off.
void main() {
  for (final (name, size, platform, columns) in [
    ('small laptop', const Size(1266, 682), TargetPlatform.windows, 3),
    ('computer', const Size(1360, 860), TargetPlatform.windows, 3),
    ('large screen', const Size(1920, 1040), TargetPlatform.windows, 3),
    ('narrow window', const Size(1000, 700), TargetPlatform.windows, 2),
    ('smallest wide window', const Size(700, 700), TargetPlatform.windows, 1),
    ('tablet', const Size(1280, 800), TargetPlatform.android, 3),
    ('upright tablet', const Size(800, 1280), TargetPlatform.android, 2),
    ('phone', const Size(412, 915), TargetPlatform.android, 0),
  ]) {
    testWidgets(
      'the tooth page fits on a $name',
      variant: TargetPlatformVariant.only(platform),
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _open(tester);
        expect(tester.takeException(), isNull);

        final screen = Offset.zero & size;
        void fits(Finder f) {
          final box = tester.getRect(f);
          expect(box.width, greaterThan(40));
          expect(box.left, greaterThanOrEqualTo(screen.left));
          expect(box.right, lessThanOrEqualTo(screen.right));
          final sheet = tester.getRect(find.byType(ToothDetailView));
          expect(box.right, lessThanOrEqualTo(sheet.right));
        }

        if (columns == 0) {
          await tester.tap(find.text('Finding'));
          await _settle(tester);
        }
        fits(find.text('What you see'));
        fits(find.text('Fractured'));
        fits(find.text('Save finding'));

        final see = tester.getRect(find.text('What you see'));
        final save = tester.getRect(find.text('Save finding'));
        // Three columns: the record sits beside the tiles, not under them.
        if (columns == 3) expect(save.left, greaterThan(see.right));
        if (columns == 2 || columns == 1) {
          expect(save.top, greaterThan(see.bottom));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _open(WidgetTester tester) async {
  final now = DateTime(2026, 12, 20);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        patientToothChartProvider.overrideWith(
          (_, _) async => <ToothChartEntryModel>[],
        ),
        patientTreatmentPlanProvider.overrideWith(
          (_, _) async => <TreatmentPlanLineItemModel>[],
        ),
        patientProcedureLogProvider.overrideWith(
          (_, _) async => <DentalProcedureLogModel>[],
        ),
        toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
        dentalDoctorIdProvider.overrideWithValue('d'),
        patientSummaryProvider.overrideWith((_, _) => const AsyncData(null)),
        chartTimelineProvider.overrideWith(
          (_, _) => ChartTimeline(const [], const [], now: now),
        ),
        patientRecordsProvider.overrideWith(
          (_, _) async => const <DentalRecord>[],
        ),
        patientFilesProvider.overrideWith((_, _) async => const []),
        radStudiesProvider.overrideWith((_) async => const []),
      ],
      child: MaterialApp(
        theme: CruTheme.day(),
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () =>
                  showToothDetail(context, patient: _patient, tooth: '16'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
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
