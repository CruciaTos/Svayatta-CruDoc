import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/revenue/paid_samples_provider.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_aging.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Groups over 14 days old that can be reminded on WhatsApp.
List<PendingGroup> overdueRemindable(List<PendingGroup> groups) => [
  for (final g in groups)
    if (g.overdue && g.canRemind) g,
];

/// The WhatsApp text: first name, amount, clinic, a UPI pay link when the
/// clinic has a UPI ID, and bank details when those are set.
String pendingReminderMessage(
  PendingGroup g,
  String? clinic,
  ClinicDocSettings? s,
) {
  final buf = StringBuffer(
    'Hello ${g.name.split(' ').first}, a gentle reminder of the '
    '${DashFormat.rupees(g.total)} pending'
    '${clinic == null ? '' : ' at $clinic'}.',
  );
  final upiId = s?.upiId.trim() ?? '';
  if (upiId.isNotEmpty && g.total > 0) {
    final pn = (s!.upiName.trim().isNotEmpty ? s.upiName : s.name).trim();
    buf
      ..write(' Pay by UPI: ')
      ..write(
        buildUpiUri(
          upiId: upiId,
          payeeName: pn.isEmpty ? (clinic ?? '') : pn,
          amount: g.total,
          note: 'Pending dues',
        ),
      );
  }
  if (s != null && g.total > 0) {
    final bank = bankTransferRows(
      accountName: s.bankAccountName,
      accountNumber: s.bankAccountNumber,
      ifsc: s.bankIfsc,
      bankName: s.bankName,
    );
    if (bank.isNotEmpty) {
      buf.write(
        '${upiId.isEmpty ? ' Pay by' : ' Or by'} bank transfer: '
        '${bank.map((r) => '${r.$1} ${r.$2}').join(', ')}.',
      );
    }
  }
  buf.write(' Thank you.');
  return buf.toString();
}

Future<void> _send(
  BuildContext context,
  WidgetRef ref,
  PendingGroup g,
  String? clinic,
) {
  final s = ref.read(clinicDocSettingsProvider).value;
  return PatientActions.whatsApp(
    context,
    g.patient!,
    message: pendingReminderMessage(g, clinic, s),
  );
}

class _Capsule extends StatelessWidget {
  const _Capsule({
    required this.label,
    required this.onTap,
    this.icon,
    this.iconOnly = false,
  });

  final bool iconOnly;
  final String label;
  final CruIconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: c.inset,
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              CruIcon(icon!, size: 13, strokeWidth: 2, color: c.label),
              if (!iconOnly) const SizedBox(width: CruSpace.s4),
            ],
            if (!iconOnly)
              Text(label, style: MobileType.micro.w600.tint(c.label)),
          ],
        ),
      ),
    );
  }
}

/// "Remind" on a To-collect row: opens WhatsApp straight away.
class RemindCapsule extends ConsumerWidget {
  const RemindCapsule({
    super.key,
    required this.group,
    required this.clinic,
    this.iconOnly = false,
  });

  /// Only the WhatsApp mark.
  final bool iconOnly;
  final PendingGroup group;
  final String? clinic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!group.canRemind ||
        !ref.watch(clinicCanProvider(ClinicPermission.messaging))) {
      return const SizedBox.shrink();
    }
    return Semantics(
      button: true,
      label: iconOnly ? 'Remind on WhatsApp' : null,
      child: _Capsule(
        label: 'Remind',
        icon: CruIcons.whatsapp,
        iconOnly: iconOnly,
        onTap: () => _send(context, ref, group, clinic),
      ),
    );
  }
}

/// "Collect" on a To-collect row: the QR and bank details on screen.
class CollectCapsule extends StatelessWidget {
  const CollectCapsule({super.key, required this.group});

  final PendingGroup group;

  @override
  Widget build(BuildContext context) => _Capsule(
    label: 'Collect',
    onTap: () => showCollectPaymentSheet(
      context,
      amount: group.total,
      note: 'Pending dues',
      pendingIds: [for (final row in group.rows) row.id],
    ),
  );
}

/// Segmented aging bar, its legend, and the collection-speed line.
class AgingHeader extends ConsumerWidget {
  const AgingHeader({super.key, required this.groups});

  final List<PendingGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final now = ref.watch(dashboardNowProvider);
    final buckets = RevenueAging.buckets(groups, now);
    final avg = RevenueAging.averageDaysToPay(
      ref.watch(paidSamplesProvider).value ?? const [],
    );
    final alphas = [0.3, 0.55, 0.8, 1.0];
    final segments = <Widget>[
      for (var i = 0; i < buckets.length; i++)
        if (buckets[i].total > 0)
          Expanded(
            flex: (buckets[i].total).round().clamp(1, 1 << 30),
            child: Container(
              height: 6,
              margin: EdgeInsets.only(right: i == buckets.length - 1 ? 0 : 2),
              decoration: ShapeDecoration(
                color: c.amber.withValues(alpha: alphas[i]),
                shape: const StadiumBorder(),
              ),
            ),
          ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s16,
        CruSpace.s8,
        CruSpace.s16,
        CruSpace.s12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: segments),
          const SizedBox(height: CruSpace.s8),
          Row(
            children: [
              for (var i = 0; i < buckets.length; i++)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${buckets[i].label} d',
                        style: MobileType.micro.tabular.tint(c.label3),
                      ),
                      Text(
                        DashFormat.rupeesCompact(buckets[i].total),
                        style: MobileType.caption.tabular.w600.tint(
                          i == 3 && buckets[i].total > 0
                              ? c.amberText
                              : c.label2,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (avg != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              'Collection speed: avg $avg ${avg == 1 ? 'day' : 'days'} to pay',
              style: MobileType.caption.tabular.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }
}

/// Lists overdue patients with a Send button each. WhatsApp cannot be
/// bulk-sent, so every Send opens WhatsApp in turn and ticks the row.
Future<void> showRemindAllSheet(
  BuildContext context, {
  required List<PendingGroup> groups,
  required String? clinic,
}) {
  return showCruSheet<void>(
    context: mobileRoot(context),
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (_) => _RemindAllSheet(groups: groups, clinic: clinic),
  );
}

class _RemindAllSheet extends ConsumerStatefulWidget {
  const _RemindAllSheet({required this.groups, required this.clinic});

  final List<PendingGroup> groups;
  final String? clinic;

  @override
  ConsumerState<_RemindAllSheet> createState() => _RemindAllSheetState();
}

class _RemindAllSheetState extends ConsumerState<_RemindAllSheet> {
  final _sent = <String>{};

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(CruSpace.s8),
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(color: c.surface, shape: cruShape(28)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: CruSpace.s8),
            Center(
              child: Container(
                width: 36,
                height: 5,
                decoration: ShapeDecoration(
                  color: c.track,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                'Remind overdue · ${_sent.length} of ${widget.groups.length} sent',
                style: MobileType.groupLabel.tabular.tint(c.label),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: CruSpace.s12),
                itemCount: widget.groups.length,
                itemBuilder: (context, index) {
                  final g = widget.groups[index];
                  return MobileRow(
                    leading: MobileAvatar(name: g.name, size: 32),
                    title: g.name,
                    subtitle: g.detail,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          DashFormat.rupees(g.total),
                          style: MobileType.callout.tabular.tint(c.label),
                        ),
                        const SizedBox(width: CruSpace.s12),
                        if (_sent.contains(g.key))
                          CruIcon(
                            CruIcons.check,
                            size: 18,
                            strokeWidth: 2.4,
                            color: c.greenText,
                          )
                        else
                          _Capsule(
                            label: 'Send',
                            onTap: () async {
                              setState(() => _sent.add(g.key));
                              await _send(context, ref, g, widget.clinic);
                            },
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
