import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_sheet_kit.dart';
import 'package:doctor_management_app/features/patients/data/patient_export.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/revenue_export.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Pick a month and a format, then hand the CA's file to the share sheet.
Future<void> showRevenueExportSheet(BuildContext context) => showRevenueSheet(
  context,
  title: 'Export for your CA',
  builder: (_) => const _ExportBody(),
);

class _ExportBody extends ConsumerStatefulWidget {
  const _ExportBody();

  @override
  ConsumerState<_ExportBody> createState() => _ExportBodyState();
}

class _ExportBodyState extends ConsumerState<_ExportBody> {
  late DateTime _month;
  ExportFormat _format = ExportFormat.excel;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = ref.read(dashboardNowProvider);
    _month = DateTime(now.year, now.month);
  }

  Future<void> _export() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final entries = await ref.read(recentRevenueEntriesProvider.future);
      final List<InvoiceModel> invoices =
          ref.read(invoicesStreamProvider).value ??
          (await ref.read(invoicesStreamProvider.future)) ??
          const <InvoiceModel>[];
      final data = buildRevenueExport(
        entries: entries,
        invoices: invoices,
        month: _month,
        clinicName: ref.read(doctorIdentityProvider).clinicName ?? '',
      );
      await deliverFile(
        revenueExportFileName(_month, _format),
        encodeRevenueExport(data.sheets, _format),
      );
    } catch (_) {
      _error = "Couldn't make the file. Try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final now = ref.watch(dashboardNowProvider);
    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s8),
      child: Text(t, style: MobileType.caption.tint(c.label3)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        label('Month'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final m in exportMonths(now))
                Padding(
                  padding: const EdgeInsets.only(right: CruSpace.s8),
                  child: MobileChip(
                    label: monthLabel(m),
                    selected: m == _month,
                    onTap: () => setState(() => _month = m),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        label('Format'),
        Row(
          children: [
            for (final f in ExportFormat.values)
              Padding(
                padding: const EdgeInsets.only(right: CruSpace.s8),
                child: MobileChip(
                  label: f.label,
                  selected: f == _format,
                  onTap: () => setState(() => _format = f),
                ),
              ),
          ],
        ),
        const SizedBox(height: CruSpace.s8),
        Text(
          'Transactions, invoices with GST, and the month\'s totals.',
          style: MobileType.caption.tint(c.label3),
        ),
        if (_error != null) ...[
          const SizedBox(height: CruSpace.s8),
          Text(
            _error!,
            style: MobileType.caption.tint(mobileTone(c, MobileTone.amber).$2),
          ),
        ],
        const SizedBox(height: CruSpace.s16),
        MobilePrimaryButton(
          label: _busy ? 'Preparing…' : 'Export',
          icon: CruIcons.fileText,
          onPressed: _busy ? null : _export,
        ),
      ],
    );
  }
}
