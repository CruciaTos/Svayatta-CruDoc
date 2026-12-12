import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_unbilled.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Work done or accepted but not billed yet. Hidden when there is none.
final _unbilledProvider = Provider<List<(UnbilledPatient, Patient)>>((ref) {
  final plans = ref.watch(clinicTreatmentPlansProvider).value;
  final visits = ref.watch(allVisitsProvider).value;
  final invoices = ref.watch(invoicesStreamProvider).value;
  final entries = ref.watch(recentRevenueEntriesProvider).value;
  final patients = ref.watch(patientsStreamProvider).value;
  // Wait for the bill and payment records so nothing billed shows up.
  if (invoices == null || entries == null || patients == null) return const [];
  final byId = {for (final p in patients) p.id: p};
  final rows = RevenueUnbilled.compute(
    plans: plans ?? const [],
    visits: visits ?? const [],
    invoices: invoices,
    entries: entries,
    now: ref.watch(dashboardNowProvider),
  );
  return [
    for (final r in rows)
      if (byId[r.patientId] != null) (r, byId[r.patientId]!),
  ];
});

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]}';

class MobileUnbilledSection extends ConsumerWidget {
  const MobileUnbilledSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(_unbilledProvider);
    if (rows.isEmpty) return const SizedBox.shrink();
    final c = context.cru;
    final total = rows.fold(0.0, (s, r) => s + r.$1.planTotal);
    final amber = mobileTone(c, MobileTone.amber).$2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: CruSpace.s16),
        MobileRowGroup(
          title: total > 0
              ? 'Not billed yet · ${DashFormat.rupeesCompact(total)}'
              : 'Not billed yet',
          children: [
            for (final (u, p) in rows.take(5))
              MobileRow(
                leading: MobileAvatar(name: p.fullName, size: 32),
                title: p.fullName,
                subtitle: _subtitle(u),
                trailing: u.planTotal > 0
                    ? Text(
                        DashFormat.rupees(u.planTotal),
                        style: MobileType.callout.tabular.tint(amber),
                      )
                    : null,
                onTap: () => u.planTotal > 0
                    ? showDesktopCreateInvoiceDialog(
                        mobileRoot(context),
                        initialPatient: p,
                        initialTreatmentName: u.planNames.join(', '),
                        initialTreatmentPrice: u.planTotal,
                      )
                    : openMobilePatient(context, p),
              ),
          ],
        ),
      ],
    );
  }

  static String _subtitle(UnbilledPatient u) {
    final parts = <String>[
      if (u.planNames.isNotEmpty)
        u.planNames.length == 1
            ? u.planNames.first
            : '${u.planNames.length} accepted treatments',
      if (u.visitDates.isNotEmpty)
        u.visitDates.length == 1
            ? 'Visit on ${_day(u.visitDates.first)}'
            : '${u.visitDates.length} visits, last ${_day(u.visitDates.first)}',
    ];
    return parts.join(' · ');
  }
}
