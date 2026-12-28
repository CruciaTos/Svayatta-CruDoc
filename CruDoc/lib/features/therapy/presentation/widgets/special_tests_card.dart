import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/special_tests.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/special_tests_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';

/// The special tests done, and the way to all of them.
class SpecialTestsSheet extends ConsumerWidget {
  const SpecialTestsSheet({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = testResults(
      ref
              .watch(
                patientRecordsProvider((
                  patientId: patient.id,
                  kind: RecKind.physioTestResult,
                )),
              )
              .value ??
          const [],
    );
    return PhysioFormSheet(
      title: 'Special tests',
      action: 'Do another test',
      onAction: () => openSpecialTests(context, patient),
      children: physioRows([
        for (final r in results)
          if (specialTestById(r.testId) case final t?)
            PhysioLinkRow(
              label: t.name,
              line:
                  '${TestResult.resultLabel(r.result)}, '
                  '${TestResult.sideLabel(r.side).toLowerCase()}',
              value: DentalFormat.shortDate(r.date),
              onTap: () => openSpecialTest(context, patient, t),
            ),
      ]),
    );
  }
}

/// Every special test, with how it is done.
void openSpecialTests(BuildContext context, Patient patient) =>
    Navigator.of(context, rootNavigator: true).push(
      CruPageRoute<void>(
        builder: (_) => SpecialTestsScreen(patient: patient),
      ),
    );
