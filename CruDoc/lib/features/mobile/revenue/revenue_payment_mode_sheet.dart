import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_sheet_kit.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_insights.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Rows shown at once; the next ones move up as these are filled in.
const int _shown = 30;

/// The period's payments with no payment method. Tapping one picks how it
/// was paid, and it leaves the list.
Future<void> showPaymentModeFixSheet(
  BuildContext context,
  RevenuePeriod period,
) => showRevenueSheet(
  context,
  title: 'Payment method not recorded',
  builder: (_) => _FixBody(period: period),
);

class _FixBody extends ConsumerWidget {
  const _FixBody({required this.period});

  final RevenuePeriod period;

  Future<void> _pick(BuildContext context, WidgetRef ref, TxnRow row) async {
    final repository = ref.read(revenueRepositoryProvider);
    final last = await PaymentModeMemory.load();
    if (!context.mounted) return;
    final mode = await showPaymentModeSheet(
      context,
      title: row.title,
      subtitle: '${DashFormat.rupees(row.entry.amount)} · ${row.dayLabel}',
      selected: last,
    );
    if (mode == null) return;
    try {
      await repository.updateRevenueEntry(row.entry.id, {
        'paymentMode': mode.value,
      });
    } catch (e, st) {
      debugPrint('set payment mode failed: $e\n$st');
      if (context.mounted) mobileSay(context, "Couldn't save it. Try again.");
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final entries =
        ref.watch(recentRevenueEntriesProvider).value ?? const <RevenueEntry>[];
    final w = RevenueBuilder.window(period, ref.watch(dashboardNowProvider));
    final open = RevenueInsights.withoutMode(entries, w.toDate);
    // Changing an entry is a billing write (firestore.rules).
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.billing));
    if (open.isEmpty) {
      return Text(
        'Every payment in this period has a payment method.',
        style: MobileType.subhead.tint(c.label2),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          canEdit
              ? 'Tap a payment to say how it was paid.'
              : 'Ask someone with billing access to fill these in.',
          style: MobileType.subhead.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s8),
        for (final (i, e) in open.take(_shown).indexed) ...[
          if (i > 0) const CruSeparator(),
          _row(context, ref, RevenueBuilder.row(e, w.today), canEdit),
        ],
        if (open.length > _shown) ...[
          const SizedBox(height: CruSpace.s8),
          Text(
            '${open.length - _shown} more',
            style: MobileType.caption.tabular.tint(c.label3),
          ),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, TxnRow t, bool canEdit) {
    final c = context.cru;
    return MobileRow(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
      title: t.title,
      subtitle: '${t.dayLabel} · ${t.subtitle}',
      trailing: Text(
        DashFormat.rupees(t.entry.amount),
        style: MobileType.callout.tabular.tint(c.label),
      ),
      chevron: canEdit,
      onTap: canEdit ? () => _pick(context, ref, t) : null,
    );
  }
}
