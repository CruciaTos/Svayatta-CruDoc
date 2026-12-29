import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/doctor_work.dart';
import 'package:doctor_management_app/features/team/data/team_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Beside the money by doctor: patients seen, their X-rays and reports
/// signed, for the same period. Shown only for a clinic of more than one doctor.
class DoctorWorkCard extends ConsumerWidget {
  const DoctorWorkCard({super.key, this.padding = CruSpace.s24, this.gap = 0});

  final double padding;

  /// Room above the card, taken only when it shows.
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
      return const SizedBox.shrink();
    }
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
    if (doctors.length <= 1) return const SizedBox.shrink();
    final overview = ref.watch(revenueOverviewProvider);
    final visits = ref.watch(allVisitsProvider).value;
    if (overview == null || visits == null) return const SizedBox.shrink();
    // X-rays and reports are clinical records.
    final clinical = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalView),
    );
    final work = clinicWork(
      doctors: [for (final d in doctors) (uid: d.uid, name: d.name)],
      visits: visits,
      studies: clinical
          ? ref.watch(radStudiesProvider).value ?? const <RadStudy>[]
          : const <RadStudy>[],
      reports: clinical
          ? ref.watch(radReportsProvider).value ?? const <RadReport>[]
          : const <RadReport>[],
      span: overview.window.toDate,
      left: {
        for (final m
            in ref.watch(clinicMembersProvider).value ?? const <ClinicMember>[])
          if (m.kind == MemberKind.doctor && !m.active) m.uid,
      },
    );
    if (work.isEmpty) return const SizedBox.shrink();

    final c = context.cru;
    final xrays = work.hasXrays;
    final reports = work.hasReports;
    Widget row(
      String name,
      String patients,
      String taken,
      String signed,
      TextStyle style,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          for (final text in [patients, if (xrays) taken, if (reports) signed])
            SizedBox(
              width: 64,
              child: Text(text, textAlign: TextAlign.end, style: style),
            ),
        ],
      ),
    );
    final head = CruType.caption.tint(c.label2);
    final body = CruType.callout.tabular.tint(c.label);
    final rest = [
      ('Doctors who left', work.patientsLeft, work.xraysLeft, work.reportsLeft),
      (
        'Not in doctor list',
        work.patientsOther,
        work.xraysOther,
        work.reportsOther,
      ),
      (
        'Not recorded',
        work.patientsNotRecorded,
        work.xraysNotRecorded,
        work.reportsNotRecorded,
      ),
    ];

    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: CruCard(
        semanticLabel: 'Work by doctor',
        padding: EdgeInsets.all(padding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Work by doctor',
                style: CruType.headline.tint(c.label),
              ),
            ),
            const SizedBox(height: CruSpace.s8),
            row('', 'Patients', 'X-rays', 'Reports', head),
            for (final d in work.doctors) ...[
              const CruSeparator(),
              row(
                d.name,
                '${d.patients}',
                '${d.xrays}',
                '${d.reportsSigned}',
                body,
              ),
            ],
            for (final (name, patients, taken, signed) in rest)
              if (patients > 0 || taken > 0 || signed > 0) ...[
                const CruSeparator(),
                row(name, '$patients', '$taken', '$signed', body),
              ],
            if (xrays) ...[
              const SizedBox(height: CruSpace.s8),
              Text(
                'An X-ray is counted for the doctor who saw the patient that '
                'day.',
                style: CruType.subhead.tabular.tint(c.label2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
