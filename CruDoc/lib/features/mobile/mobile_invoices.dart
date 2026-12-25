import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/revenue/presentation/online_payments_entries.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/pdf/presentation/medical_pdf_preview_screen.dart';
import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_pdf_mapper.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_payment_guard.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/lazy_rows.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';

/// Invoices on the phone: what is still owed, then every invoice with
/// its state. Tap one to view PDF, edit, mark it paid, or cancel it.
class MobileInvoicesScreen extends StatefulWidget {
  const MobileInvoicesScreen({super.key});

  @override
  State<MobileInvoicesScreen> createState() => _MobileInvoicesScreenState();
}

class _MobileInvoicesScreenState extends State<MobileInvoicesScreen> {
  final _repo = InvoiceRepository();
  final _search = TextEditingController();
  late final Stream<List<InvoiceModel>> _stream = _repo.watchInvoices();

  static const _filters = ['All', 'Pending', 'Overdue', 'Paid'];
  String _filter = 'All';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _new() => showDesktopCreateInvoiceDialog(mobileRoot(context));

  bool _matches(InvoiceModel i, String filter) {
    if (filter != 'All' && i.status.toLowerCase() != filter.toLowerCase()) {
      return false;
    }
    final q = _search.text.trim().toLowerCase();
    return q.isEmpty ||
        i.patientName.toLowerCase().contains(q) ||
        i.service.toLowerCase().contains(q) ||
        i.id.toLowerCase().contains(q) ||
        i.invoiceNumber.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<InvoiceModel>>(
      stream: _stream,
      builder: (context, snap) {
        final all = snap.data;
        // One pass for the totals and the filter counts.
        var owed = 0.0, paid = 0.0, pending = 0.0, overdue = 0.0;
        final counts = <String, int>{};
        for (final i in all ?? const <InvoiceModel>[]) {
          if (i.isCancelled) continue;
          if (!i.isPaid) owed += i.amount;
          if (i.isPaid) paid += i.amount;
          if (i.isPending) pending += i.amount;
          if (i.isOverdue) overdue += i.amount;
          final status = i.status.toLowerCase();
          counts[status] = (counts[status] ?? 0) + 1;
        }

        int count(String f) => f == 'All'
            ? all?.length ?? 0
            : counts[f.toLowerCase()] ?? 0;

        return ListView(
          padding: EdgeInsets.only(bottom: MobileMetrics.bottom(context)),
          children: [
            MobileHeader(
              pushed: true,
              title: 'Invoices',
              subtitle: all == null
                  ? null
                  : all.isEmpty
                  ? 'Bills you raise show here'
                  : owed > 0
                  ? '${DashFormat.rupees(owed)} still to collect'
                  : 'Everything is paid',
              trailing: MobileCircleButton(
                primary: true,
                icon: CruIcons.plus,
                semanticLabel: 'New invoice',
                onPressed: _new,
              ),
            ),
            const SizedBox(height: CruSpace.s16),
            const PaymentRequestsEntry(
              onlyWithoutRevenue: true,
              padding: EdgeInsets.fromLTRB(
                MobileMetrics.gutter,
                0,
                MobileMetrics.gutter,
                CruSpace.s16,
              ),
            ),
            if (all == null)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
                child: MobileCard(child: MobileLoading('Loading invoices…')),
              )
            else if (all.isEmpty)
              MobileEmpty(
                icon: CruIcons.fileText,
                title: 'No invoices yet',
                body:
                    'Raise one after a visit and it waits here until it '
                    'is paid.',
                action: 'New invoice',
                onAction: _new,
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MobileMetrics.gutter,
                ),
                child: _Totals(
                  paid: paid,
                  pending: pending,
                  overdue: overdue,
                ),
              ),
              const SizedBox(height: CruSpace.s16),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MobileMetrics.gutter,
                ),
                child: MobileSearchField(
                  controller: _search,
                  hint: 'Search invoices',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MobileMetrics.gutter,
                ),
                child: MobileSegmented<String>(
                  values: _filters,
                  label: (f) => f == 'All' ? f : '$f (${count(f)})',
                  selected: _filter,
                  onChanged: (f) => setState(() => _filter = f),
                ),
              ),
              const SizedBox(height: CruSpace.s16),
              // Each filter's list side by side: drag sideways to switch.
              SwipePages<String>(
                values: _filters,
                value: _filter,
                onChanged: (f) => setState(() => _filter = f),
                builder: (context, filter) {
                  final shown = all.where((i) => _matches(i, filter)).toList();
                  if (shown.isEmpty) {
                    return MobileEmpty(
                      icon: CruIcons.search,
                      title: 'No invoices match',
                      body: _search.text.trim().isEmpty
                          ? 'No invoices fit this filter right now.'
                          : 'Try a different filter or search term.',
                      action: _search.text.trim().isEmpty
                          ? null
                          : 'Clear search',
                      actionIcon: null,
                      onAction: () => setState(_search.clear),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: MobileMetrics.gutter,
                    ),
                    child: MobileCard(
                      padding: EdgeInsets.zero,
                      // Rows and dividers take turns, so only the rows near
                      // the screen are built.
                      child: LazyRows(
                        count: math.max(0, shown.length * 2 - 1),
                        first: 23,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        builder: (_, i) => i.isOdd
                            ? const Divider(height: 1, thickness: 0.5)
                            : _InvoiceRow(invoice: shown[i ~/ 2], repo: _repo),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({
    required this.paid,
    required this.pending,
    required this.overdue,
  });

  final double paid;
  final double pending;
  final double overdue;

  @override
  Widget build(BuildContext context) {
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Row(
        children: [
          Expanded(
            child: _TotalTile(
              label: 'Paid',
              value: paid,
              tone: MobileTone.green,
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: _TotalTile(
              label: 'Pending',
              value: pending,
              tone: MobileTone.blue,
            ),
          ),
          if (overdue > 0) ...[
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: _TotalTile(
                label: 'Overdue',
                value: overdue,
                tone: MobileTone.amber,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({
    required this.label,
    required this.value,
    required this.tone,
  });

  final String label;
  final double value;
  final MobileTone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final color = switch (tone) {
      MobileTone.green => c.greenText,
      MobileTone.amber => c.amberText,
      MobileTone.blue => c.accent,
      _ => c.label,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: MobileType.caption.tint(c.label3)),
        const SizedBox(height: CruSpace.s2),
        Text(
          DashFormat.rupees(value),
          style: MobileType.headline.tabular.tint(color),
        ),
      ],
    );
  }
}

class _InvoiceRow extends ConsumerWidget {
  const _InvoiceRow({required this.invoice, required this.repo});

  final InvoiceModel invoice;
  final InvoiceRepository repo;

  MobileTone get _tone => invoice.isCancelled
      ? MobileTone.slate
      : (invoice.isPaid
            ? MobileTone.green
            : invoice.isOverdue
            ? MobileTone.amber
            : MobileTone.blue);

  bool get _sample => invoice.doctorId == 'sample';

  Future<void> _set(String status) async {
    if (_sample) return;
    await repo.updateInvoiceStatus(invoice.id, status);
  }

  /// Asks how the rest was paid, so it reaches Revenue too.
  Future<void> _markPaid(BuildContext context) async {
    if (_sample) return;
    final due = toPaise(invoice.amount) - receivedPaise(invoice);
    if (due <= 0) return _set('Paid');
    final messenger = ScaffoldMessenger.maybeOf(context);
    final last = await PaymentModeMemory.load();
    if (!context.mounted) return;
    final mode = await showPaymentModeSheet(
      context,
      title: 'Mark paid',
      subtitle: '${DashFormat.rupees(due / 100.0)} received',
      selected: last,
    );
    if (mode == null || !context.mounted) return;
    // The row can leave the list while we check, so ask from the root.
    final root = mobileRoot(context);
    try {
      final owed = await billStillOwed(root, invoice);
      if (owed == null) return;
      await markInvoicePaid(owed, mode, repo);
      await PaymentModeMemory.save(mode);
    } catch (_) {
      messenger?.showIsland(
        const SnackBar(
          content: Text("Couldn't record the payment. Check Revenue."),
        ),
      );
    }
  }

  Future<void> _viewPdf(BuildContext context) async {
    Patient? patient;
    if (invoice.patientId != null && invoice.patientId!.isNotEmpty) {
      Patient? find(List<Patient>? all) =>
          all?.where((p) => p.id == invoice.patientId).firstOrNull;
      try {
        // The list already loaded, else ask for it.
        patient =
            find(
              ProviderScope.containerOf(
                context,
                listen: false,
              ).read(patientsStreamProvider).value,
            ) ??
            find(await PatientRepository().watchPatients().first);
      } catch (_) {}
    }

    if (!context.mounted) return;
    await MedicalPdfPreviewScreen.open(
      context,
      documentData: invoicePdfData(invoice, patient: patient),
      invoice: invoice,
    );
  }

  void _sheet(
    BuildContext context, {
    required bool online,
    required bool waiting,
  }) {
    final i = invoice;
    final due = online && !i.isPaid && !i.isCancelled ? balancePaise(i) : 0;
    final displayNo = i.invoiceNumber.isNotEmpty ? i.invoiceNumber : i.id;

    showMobileActionSheet(
      context,
      title: i.patientName.isEmpty ? displayNo : i.patientName,
      subtitle: '$displayNo · ${DashFormat.rupees(i.amount)} · ${i.service}',
      leading: MobileIconTile(
        icon: CruIcons.fileText,
        // Paid or overdue; otherwise a document like any other.
        tone: invoice.isPaid || invoice.isOverdue ? _tone : null,
      ),
      actions: [
        MobileSheetAction(
          label: 'View PDF',
          icon: CruIcons.fileText,
          onTap: () => _viewPdf(context),
        ),
        if (!i.isCancelled) ...[
          MobileSheetAction(
            label: 'Edit',
            icon: CruIcons.pen,
            onTap: () {
              showDesktopCreateInvoiceDialog(context, initialInvoice: i);
            },
          ),
          if (due >= 100)
            MobileSheetAction(
              label: waiting ? 'Waiting for online payment' : 'Collect online',
              icon: waiting ? CruIcons.clock : CruIcons.rupee,
              tone: waiting ? MobileTone.amber : null,
              onTap: () => showCollectPaymentSheet(
                context,
                amount: due / 100.0,
                note: 'Invoice $displayNo',
                invoiceId: i.id,
              ),
            ),
          if (!i.isPaid)
            MobileSheetAction(
              label: 'Mark paid',
              icon: CruIcons.check,
              onTap: () => _markPaid(context),
            ),
          if (!i.isPending)
            MobileSheetAction(
              label: i.isPaid ? 'Mark not paid' : 'Mark pending',
              icon: CruIcons.clock,
              onTap: () => _set('Pending'),
            ),
          if (!i.isOverdue && !i.isPaid)
            MobileSheetAction(
              label: 'Mark overdue',
              icon: CruIcons.warning,
              onTap: () => _set('Overdue'),
            ),
          MobileSheetAction(
            label: 'Cancel invoice',
            icon: CruIcons.close,
            destructive: true,
            onTap: () => _confirmCancel(context),
          ),
        ],
      ],
    );
  }

  void _confirmCancel(BuildContext context) {
    final displayNo = invoice.invoiceNumber.isNotEmpty
        ? invoice.invoiceNumber
        : invoice.id;
    showMobileActionSheet(
      context,
      title: 'Cancel invoice $displayNo?',
      subtitle:
          'It stays in your records with its number, marked cancelled, and leaves your revenue.',
      actions: [
        MobileSheetAction(
          label: 'Cancel invoice',
          icon: CruIcons.close,
          destructive: true,
          onTap: () async {
            if (!_sample) await repo.cancelInvoice(invoice.id);
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final i = invoice;
    final displayNo = i.invoiceNumber.isNotEmpty ? i.invoiceNumber : i.id;
    final online = ref.watch(razorpayConnectedProvider);
    final waiting =
        !i.isPaid &&
        !i.isCancelled &&
        ref.watch(waitingPaymentInvoicesProvider).contains(i.id);

    return MobileRow(
      leading: MobileIconTile(
        icon: CruIcons.fileText,
        // Paid or overdue; otherwise a document like any other.
        tone: invoice.isPaid || invoice.isOverdue ? _tone : null,
      ),
      title: i.patientName.isEmpty ? 'Unnamed patient' : i.patientName,
      subtitle: [
        displayNo,
        if (i.service.trim().isNotEmpty) i.service.trim(),
        DashFormat.shortDate(i.date),
      ].join(' · '),
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            DashFormat.rupees(i.amount),
            style: MobileType.callout.tabular.tint(c.label),
          ),
          const SizedBox(height: CruSpace.s4),
          if (waiting)
            const MobilePill('Waiting online', tone: MobileTone.amber)
          else
            MobilePill(i.status, tone: _tone),
        ],
      ),
      onTap: () => _sheet(context, online: online, waiting: waiting),
      onLongPress: () => _sheet(context, online: online, waiting: waiting),
    );
  }
}
