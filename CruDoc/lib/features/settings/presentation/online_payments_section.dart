import 'package:flutter/material.dart' hide showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/pdf/presentation/medical_pdf_preview_screen.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_pdf_mapper.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_collect_view.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Online payments (owner only): connects the clinic's own
/// Razorpay account and lists the payments asked for.
class OnlinePaymentsSection extends ConsumerStatefulWidget {
  const OnlinePaymentsSection({super.key});

  @override
  ConsumerState<OnlinePaymentsSection> createState() =>
      _OnlinePaymentsSectionState();
}

class _OnlinePaymentsSectionState extends ConsumerState<OnlinePaymentsSection> {
  final _keyId = TextEditingController();
  final _keySecret = TextEditingController();

  /// Held only while this page is open: the server shows it once.
  RazorpayWebhook? _webhook;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _keyId.dispose();
    _keySecret.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    final keyId = _keyId.text.trim();
    final secret = _keySecret.text.trim();
    if (!keyId.startsWith('rzp_') || secret.isEmpty) {
      setState(() => _error = 'Enter the Key ID (rzp_…) and Key Secret.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final webhook = await OnlinePaymentsRepository.instance.connect(
        keyId,
        secret,
      );
      if (!mounted) return;
      _keyId.clear();
      _keySecret.clear();
      setState(() {
        _busy = false;
        _webhook = webhook;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = paymentErrorText(e, "Couldn't connect. Check the keys.");
      });
    }
  }

  Future<void> _disconnect() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) {
        final c = context.cru;
        return Dialog(
          backgroundColor: c.surface,
          surfaceTintColor: c.surface.withValues(alpha: 0),
          shape: cruShape(CruRadius.card),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: CruSize.dialog),
            child: Padding(
              padding: const EdgeInsets.all(CruSpace.s24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Disconnect Razorpay?',
                    style: CruType.headline.tint(c.label),
                  ),
                  const SizedBox(height: CruSpace.s8),
                  Text(
                    "Bills can't be collected online until you connect again.",
                    style: CruType.text.tint(c.label2),
                  ),
                  const SizedBox(height: CruSpace.s24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      CruButton(
                        label: 'Keep',
                        kind: CruButtonKind.inset,
                        onPressed: () => Navigator.of(context).pop(false),
                      ),
                      const SizedBox(width: CruSpace.s8),
                      CruButton(
                        label: 'Disconnect',
                        onPressed: () => Navigator.of(context).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await OnlinePaymentsRepository.instance.disconnect();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _webhook = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = paymentErrorText(e, "Couldn't disconnect. Try again.");
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final status = ref.watch(razorpayStatusProvider);
    final razorpay = status.value;
    final connected = razorpay?.connected ?? false;
    final webhook = _webhook;
    final error = _error == null
        ? null
        : Text(_error!, style: CruType.caption.w500.tint(c.amberText));

    if (status.isLoading && !status.hasValue && !status.hasError) {
      return _Card(
        title: 'Razorpay',
        child: Text('Loading…', style: CruType.text.tint(c.label2)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (webhook != null) ...[
          _Card(
            title: 'Add this webhook in Razorpay',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CopyBox(label: 'Webhook URL', value: webhook.url),
                const SizedBox(height: CruSpace.s8),
                _CopyBox(label: 'Secret (shown once)', value: webhook.secret),
                const SizedBox(height: CruSpace.s12),
                Text(
                  'Events: qr_code.credited, payment_link.paid',
                  style: CruType.text.tint(c.label),
                ),
                const SizedBox(height: CruSpace.s16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: CruButton(
                    label: 'Done',
                    onPressed: () => setState(() => _webhook = null),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: CruSpace.cardGap),
        ],
        if (!connected && webhook == null)
          _Card(
            title: 'Connect Razorpay',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CruTextField(
                  label: 'Key ID',
                  controller: _keyId,
                  hint: 'rzp_live_…',
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: CruSpace.s12),
                CruTextField(
                  label: 'Key Secret',
                  controller: _keySecret,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _connect(),
                ),
                if (error != null) ...[
                  const SizedBox(height: CruSpace.s8),
                  error,
                ],
                const SizedBox(height: CruSpace.s16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: CruButton(
                    label: _busy ? 'Connecting…' : 'Connect',
                    onPressed: _busy ? null : _connect,
                  ),
                ),
              ],
            ),
          ),
        if (connected)
          _Card(
            title: 'Razorpay',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        razorpay!.keyIdMasked,
                        style: CruType.callout.tabular.tint(c.label),
                      ),
                    ),
                    CruPill(
                      text: razorpay.isTest ? 'Test mode' : 'Live',
                      background: razorpay.isTest ? c.track : c.greenTint,
                      foreground: razorpay.isTest ? c.label : c.greenText,
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s8),
                Text(
                  razorpay.lastWebhookAt == null
                      ? 'No webhook received yet'
                      : 'Last webhook ${_when(razorpay.lastWebhookAt!)}',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
                if (error != null) ...[
                  const SizedBox(height: CruSpace.s8),
                  error,
                ],
                const SizedBox(height: CruSpace.s16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: CruButton(
                    label: _busy ? 'Disconnecting…' : 'Disconnect',
                    kind: CruButtonKind.inset,
                    onPressed: _busy ? null : _disconnect,
                  ),
                ),
              ],
            ),
          ),
        const _Requests(),
      ],
    );
  }
}

String _when(DateTime t) => DateFormat('d MMM, h:mm a').format(t);

/// The latest payment requests; hidden until there is one.
class _Requests extends ConsumerWidget {
  const _Requests();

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
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(recentPaymentRequestsProvider).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final c = context.cru;
    final now = DateTime.now();

    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.cardGap),
      child: _Card(
        title: 'Payment requests',
        child: Column(
          children: [
            for (var i = 0; i < list.length; i++) ...[
              if (i > 0) const CruSeparator(),
              _row(context, c, list[i], list[i].statusAt(now)),
            ],
          ],
        ),
      ),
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
      if (r.createdAt != null) _when(r.createdAt!),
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

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruCard(
      semanticLabel: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: CruType.headline.tint(c.label)),
          const SizedBox(height: CruSpace.s16),
          child,
        ],
      ),
    );
  }
}

class _CopyBox extends StatefulWidget {
  const _CopyBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  State<_CopyBox> createState() => _CopyBoxState();
}

class _CopyBoxState extends State<_CopyBox> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label, style: CruType.caption.tint(c.label2)),
                const SizedBox(height: CruSpace.s4),
                SelectableText(
                  widget.value,
                  style: CruType.callout.tabular.tint(c.label),
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          CruCapsuleButton(
            label: _copied ? 'Copied' : 'Copy',
            kind: CruCapsuleKind.surface,
            semanticLabel: 'Copy ${widget.label}',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.value));
              if (mounted) setState(() => _copied = true);
            },
          ),
        ],
      ),
    );
  }
}
