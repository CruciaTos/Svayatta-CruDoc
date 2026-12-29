import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_payments_entries.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_entry.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/presentation/transaction_details.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/collections_by_day_card.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/doctor_work_card.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/pending_actions.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/pending_payments_card.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/revenue_by_doctor_card.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/revenue_glance.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/transactions_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Glance strip, then Collections by day and Transactions on the left
/// with Pending payments in the 384 px right column. "By service" is a
/// GAP (entries carry no service or category), so Pending payments
/// sits at the top of the right column. Below 1200 px the right column
/// stacks under the left. When a clinic has more than one doctor, a
/// "By doctor" breakdown card is displayed.
class RevenueOverviewBody extends ConsumerWidget {
  const RevenueOverviewBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(revenueOverviewProvider);
    final pending = ref.watch(revenuePendingProvider);
    final view = ref.watch(revenueViewControllerProvider);
    final controller = ref.read(revenueViewControllerProvider.notifier);
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
    final showByDoctor = doctors.length > 1;
    final canCollect = ref.watch(canCollectProvider);

    void openEntry(RevenueEntry entry) {
      Navigator.of(context).push(
        CruPageRoute<void>(
          builder: (_) => TransactionDetailsPage(entry: entry),
        ),
      );
    }

    final collections = overview == null
        ? const CollectionsByDaySkeleton()
        : CollectionsByDayCard(chart: overview.chart);

    final transactions = overview == null
        ? const TransactionsSkeleton()
        : TransactionsCard(
            rows: overview.transactions,
            filter: view.filter,
            expanded: view.expanded,
            todayIn: overview.todayIn,
            todayOut: overview.todayOut,
            onFilter: controller.setFilter,
            onToggleExpanded: controller.toggleExpanded,
            onOpen: openEntry,
          );

    final pendingCard = pending == null
        ? const PendingPaymentsSkeleton()
        : PendingPaymentsCard(
            groups: pending,
            onMarkPaid: (g) => PendingActions.markPaid(context, ref, g),
            onSendReminders: () =>
                PendingActions.sendReminders(context, pending),
            onCollect: canCollect
                ? (g) => showCollectPaymentSheet(
                    context,
                    amount: g.total,
                    note: 'Pending dues',
                    pendingIds: [for (final row in g.rows) row.id],
                  )
                : null,
          );

    final wide = MediaQuery.sizeOf(context).width >= CruBreakpoint.splitPane;

    final Widget columns = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    collections,
                    const SizedBox(height: CruSpace.cardGap),
                    transactions,
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.cardGap),
              SizedBox(
                width: CruSize.rightColumn,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showByDoctor) ...[
                      const RevenueByDoctorCard(),
                      const DoctorWorkCard(gap: CruSpace.cardGap),
                      const SizedBox(height: CruSpace.cardGap),
                    ],
                    pendingCard,
                  ],
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              collections,
              const SizedBox(height: CruSpace.cardGap),
              transactions,
              if (showByDoctor) ...[
                const SizedBox(height: CruSpace.cardGap),
                const RevenueByDoctorCard(),
                const DoctorWorkCard(gap: CruSpace.cardGap),
              ],
              const SizedBox(height: CruSpace.cardGap),
              pendingCard,
            ],
          );

    return SingleChildScrollView(
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RevenueGlance(overview: overview, pending: pending),
          const SizedBox(height: CruSpace.cardGap),
          const AccountsEntry(
            padding: EdgeInsets.only(bottom: CruSpace.cardGap),
          ),
          const PaymentRequestsEntry(
            padding: EdgeInsets.only(bottom: CruSpace.cardGap),
          ),
          columns,
        ],
      ),
    );
  }
}
