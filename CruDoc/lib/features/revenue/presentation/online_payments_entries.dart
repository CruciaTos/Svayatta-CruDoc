/// The ways to online payments from around the app, on phone and PC: collect
/// on a saved bill, the recent payment requests, and the owner's setup.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/presentation/medical_pdf_preview_screen.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_pdf_mapper.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_scaffold.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/features/settings/presentation/online_payments_section.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Online payments on its own page, over whatever is open, so a
/// half-filled bill or the collect sheet is still there on the way back.
void openOnlinePaymentsSettings(BuildContext context) => pushAccountsPage(
  context,
  const AccountsScaffold(
    title: 'Online payments',
    slivers: [SliverToBoxAdapter(child: OnlinePaymentsSection())],
  ),
);

/// The owner of a cloud clinic that has not connected Razorpay.
final needsOnlinePaymentsSetupProvider = Provider.autoDispose<bool>((ref) {
  if (!autoMoneyTracking) return false;
  final access = ref.watch(clinicAccessProvider).value;
  if (access != null && !access.isOwner) return false;
  if (OnlinePaymentsRepository.instance.tenantOrNull == null) return false;
  final status = ref.watch(razorpayStatusProvider);
  return status.hasValue && !(status.value?.connected ?? false);
});

/// The quiet "Set up online payments" capsule; show it only when
/// [needsOnlinePaymentsSetupProvider] is true.
class OnlinePaymentsSetupCapsule extends StatelessWidget {
  const OnlinePaymentsSetupCapsule({super.key});

  @override
  Widget build(BuildContext context) => CruCapsuleButton(
    label: 'Set up online payments',
    onPressed: () => openOnlinePaymentsSettings(context),
  );
}

/// "Waiting for online payment", in amber.
class WaitingOnlinePill extends StatelessWidget {
  const WaitingOnlinePill({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPill(
      text: 'Waiting for online payment',
      background: c.amberTint,
      foreground: c.amberText,
    );
  }
}

/// Collect on a saved unpaid bill (its PDF preview): "Collect online" with
/// Razorpay, the clinic's own QR without. Takes no room otherwise.
class CollectBillButton extends ConsumerWidget {
  const CollectBillButton({
    super.key,
    required this.invoice,
    this.padding = EdgeInsets.zero,
  });

  final InvoiceModel invoice;

  /// Applied only when the button shows.
  final EdgeInsetsGeometry padding;

  /// The bill may have been paid since this screen opened, so read it again.
  Future<void> _collect(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var bill = invoice;
    try {
      bill = await InvoiceRepository().getInvoice(invoice.id) ?? invoice;
    } catch (_) {}
    if (!context.mounted) return;
    final due = balancePaise(bill);
    if (bill.isPaid || bill.isCancelled || due <= 0) {
      messenger?.showIsland(
        const SnackBar(content: Text('Nothing is due on this bill.')),
      );
      return;
    }
    final number = bill.invoiceNumber.isNotEmpty ? bill.invoiceNumber : bill.id;
    await showCollectPaymentSheet(
      context,
      amount: due / 100.0,
      note: 'Invoice $number',
      invoiceId: bill.id,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (invoice.isPaid ||
        invoice.isCancelled ||
        balancePaise(invoice) <= 0 ||
        !ref.watch(canCollectProvider)) {
      return const SizedBox.shrink();
    }
    final online = ref.watch(razorpayConnectedProvider);
    final waiting = ref
        .watch(waitingPaymentInvoicesProvider)
        .contains(invoice.id);
    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waiting) ...[
            const Center(child: WaitingOnlinePill()),
            const SizedBox(height: CruSpace.s8),
          ],
          CruButton(
            label: online ? 'Collect online' : 'Collect payment',
            kind: CruButtonKind.inset,
            icon: CruIcons.rupee,
            expand: true,
            onPressed: () => _collect(context),
          ),
        ],
      ),
    );
  }
}

String paymentTime(DateTime t) => DateFormat('d MMM, h:mm a').format(t);

/// The latest payment requests, one row each; a row opens its bill.
class PaymentRequestRows extends StatelessWidget {
  const PaymentRequestRows({super.key, required this.requests});

  final List<PaymentRequest> requests;

  Future<void> _openBill(BuildContext context, PaymentRequest r) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final invoice = await InvoiceRepository().getInvoice(r.invoiceId);
      if (invoice != null && context.mounted) {
        await MedicalPdfPreviewScreen.open(
          context,
          documentData: invoicePdfData(invoice),
          invoice: invoice,
        );
        return;
      }
    } catch (_) {}
    messenger?.showIsland(
      const SnackBar(content: Text("Couldn't open the bill.")),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final now = DateTime.now();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < requests.length; i++) ...[
          if (i > 0) const CruSeparator(),
          _row(context, c, requests[i], requests[i].statusAt(now)),
        ],
      ],
    );
  }

  Widget _row(
    BuildContext context,
    CruColors c,
    PaymentRequest r,
    String status,
  ) {
    final (label, background, foreground) = switch (status) {
      'paid' => ('Paid', c.greenTint, c.greenText),
      'waiting' => ('Waiting', c.amberTint, c.amberText),
      'cancelled' => ('Cancelled', c.track, c.label2),
      _ => ('Expired', c.track, c.label2),
    };
    final amount = DashFormat.rupees(r.amountPaise / 100.0);
    final detail = [
      if (r.createdAt != null) paymentTime(r.createdAt!),
      if (r.note.isNotEmpty) r.note,
    ].join(' · ');

    return CruPressable(
      onTap: () => _openBill(context, r),
      scaleOnPress: false,
      semanticLabel: '$amount, $label, open the bill',
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(amount, style: CruType.callout.tabular.tint(c.label)),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: CruSpace.s4),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.caption.tabular.tint(c.label2),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            CruPill(
              text: label,
              background: background,
              foreground: foreground,
            ),
          ],
        ),
      ),
    );
  }
}

/// The way into the payment requests, with how many are waiting. Takes no
/// room until Razorpay is connected, or for people who can't take payments.
class PaymentRequestsEntry extends ConsumerWidget {
  const PaymentRequestsEntry({
    super.key,
    this.padding = EdgeInsets.zero,
    this.onlyWithoutRevenue = false,
  });

  /// Applied only when the card shows.
  final EdgeInsetsGeometry padding;

  /// On Invoices: only for those whose Revenue overview doesn't carry it.
  final bool onlyWithoutRevenue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (onlyWithoutRevenue &&
        ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
      return const SizedBox.shrink();
    }
    if (!ref.watch(razorpayConnectedProvider)) return const SizedBox.shrink();
    final c = context.cru;
    final waiting = ref.watch(waitingPaymentInvoicesProvider).length;

    return Padding(
      padding: padding,
      child: CruPressable(
        semanticLabel: [
          'Payment requests',
          if (waiting > 0) '$waiting waiting',
        ].join(', '),
        onTap: () => pushAccountsPage(context, const PaymentRequestsPage()),
        builder: (context, hovered) => CruCard(
          padding: const EdgeInsets.all(CruSpace.s16),
          child: Row(
            children: [
              const CruIconTile(
                icon: CruIcons.rupee,
                tone: CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Text(
                  'Payment requests',
                  style: CruType.headline.tint(c.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (waiting > 0)
                CruPill(
                  text: '$waiting waiting',
                  background: c.amberTint,
                  foreground: c.amberText,
                ),
              const SizedBox(width: CruSpace.s8),
              CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
            ],
          ),
        ),
      ),
    );
  }
}

class PaymentRequestsPage extends ConsumerWidget {
  const PaymentRequestsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final list = ref.watch(recentPaymentRequestsProvider);
    final requests = list.value ?? const <PaymentRequest>[];
    return AccountsScaffold(
      title: 'Payment requests',
      slivers: [
        SliverToBoxAdapter(
          child: CruCard(
            child: requests.isNotEmpty
                ? PaymentRequestRows(requests: requests)
                : Text(
                    list.hasError
                        ? "Couldn't load payment requests."
                        : list.hasValue
                        ? 'No payment requests yet.'
                        : 'Loading…',
                    style: CruType.text.tint(c.label2),
                  ),
          ),
        ),
      ],
    );
  }
}
