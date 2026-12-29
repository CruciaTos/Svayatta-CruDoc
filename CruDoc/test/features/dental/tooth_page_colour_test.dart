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

void main() {
  testWidgets('the tooth page colours teeth from the gum exam and root canal '
      'records, as the chart does', (tester) async {
    tester.view.physicalSize = const Size(1360, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 20);
    final crown = ToothChartEntryModel(
      id: 'e',
      doctorId: 'd',
      patientId: 'p',
      toothNumber: '26',
      treatment: 'crown',
      recordedAt: now,
      createdAt: now,
      updatedAt: now,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          patientToothChartProvider.overrideWith((_, _) async => [crown]),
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
            (_, _) => ChartTimeline(const [], [crown], now: now),
          ),
          patientRecordsProvider.overrideWith(
            (_, k) async => [
              if (k.kind == RecKind.perio)
                DentalRecord.create('p', RecKind.perio, {
                  'teeth': {
                    for (final t in ['26', '32'])
                      t: {
                        'pd': [5, 3, 3, 3, 3, 3],
                      },
                  },
                }, at: now),
              if (k.kind == RecKind.endo)
                DentalRecord.create('p', RecKind.endo, {
                  'tooth': '46',
                  'status': 'inProgress',
                }, at: now),
            ],
          ),
          patientFilesProvider.overrideWith((_, _) async => const []),
          radStudiesProvider.overrideWith((_) async => const []),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Material(
            child: ToothDetailView(patient: _patient, tooth: '32'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    Color? number(String t) => tester.widget<Text>(find.text(t)).style?.color;
    const c = CruColors.day;
    expect(number('26'), c.findingGum);
    expect(number('46'), c.findingRootCanal);
    expect(number('25'), c.label2);

    // The heading says why tooth 32 is pink, not "Healthy".
    expect(find.text('Pocket 5 mm'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
