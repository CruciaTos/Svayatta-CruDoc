import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/rom_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';

/// The latest range and strength of each region, and the way to another.
class RomSheet extends ConsumerWidget {
  const RomSheet({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = latestRom(
      ref
              .watch(
                patientRecordsProvider((
                  patientId: patient.id,
                  kind: RecKind.physioRom,
                )),
              )
              .value ??
          const [],
    );
    return PhysioFormSheet(
      title: 'Range and strength',
      action: 'Measure another part',
      onAction: () => pickRomRegion(context, patient),
      children: physioRows([
        for (final r in kRomRegions)
          if (latest[r.id] case final a?)
            PhysioLinkRow(
              label: r.label,
              line:
                  '${a.rows.length} movement${a.rows.length == 1 ? '' : 's'} '
                  'on ${DentalFormat.date(a.date)}',
              onTap: () => openRomRegion(context, patient, r),
            ),
      ]),
    );
  }
}

/// The newest assessment of each region, by its id.
Map<String, RomAssessment> latestRom(Iterable<DentalRecord> records) {
  final latest = <String, RomAssessment>{};
  for (final a in romAssessments(records)) {
    latest.putIfAbsent(a.regionId, () => a);
  }
  return latest;
}
