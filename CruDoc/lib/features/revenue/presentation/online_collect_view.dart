import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/share_invoice_button.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What to say when a payment callable fails: the server's own words when it
/// refused, [fallback] otherwise.
String paymentErrorText(Object error, String fallback) {
  if (error is! CallableException) return fallback;
  return switch (error.code) {
    'unavailable' || 'deadline-exceeded' => 'No internet connection.',
    'failed-precondition' ||
    'invalid-argument' ||
    'permission-denied' ||
    'resource-exhausted' when error.message.isNotEmpty => error.message,
    _ => fallback,
  };
}

String paymentMethodLabel(String method) => switch (method) {
  'upi' => 'UPI',
  'card' => 'Card',
  'netbanking' => 'Net banking',
  'wallet' => 'Wallet',
  _ => '',
};

/// A Razorpay payment for one saved bill: its QR, then "Paid" once it
/// arrives. Closing leaves the request open.
class OnlineCollectView extends ConsumerStatefulWidget {
  const OnlineCollectView({
    super.key,
    required this.invoiceId,
    required this.amountPaise,
    required this.testMode,
    this.note,
    this.onOwnQr,
  });

  final String invoiceId;
  final int amountPaise;
  final bool testMode;
  final String? note;

  /// Switches to the clinic's own UPI QR; null when it has none.
  final VoidCallback? onOwnQr;

  @override
  ConsumerState<OnlineCollectView> createState() => _OnlineCollectViewState();
}

class _OnlineCollectViewState extends ConsumerState<OnlineCollectView> {
  static const double _qrSize = 232;
  static const double _qrImageHeight = 360;
  static const double _tickSize = 48;

  final _payments = OnlinePaymentsRepository.instance;

  CreatedPaymentRequest? _request;
  String? _error;

  /// A status learnt from a call before the document caught up.
  String? _known;
  String? _message;
  bool _busy = false;
  bool _copied = false;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  /// The server hands back the open request for this bill and amount if there
  /// is one, so opening again never leaves two codes to pay.
  Future<void> _start() async {
    _expiry?.cancel();
    setState(() {
      _request = null;
      _error = null;
      _known = null;
      _message = null;
      _copied = false;
    });
    try {
      final request = await _payments.createRequest(
        invoiceId: widget.invoiceId,
        amountPaise: widget.amountPaise,
        note: widget.note,
      );
      if (!mounted) return;
      if (request.requestId.isEmpty || request.url.isEmpty) {
        throw StateError('Empty payment request');
      }
      setState(() => _request = request);
      final left = request.expiresAt?.difference(DateTime.now());
      if (left != null && left > Duration.zero) {
        _expiry = Timer(left, () {
          if (mounted) _check(quiet: true);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = paymentErrorText(e, "Couldn't create the QR."));
    }
  }

  Future<void> _check({bool quiet = false}) async {
    final id = _request?.requestId;
    if (id == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    String? status;
    try {
      status = await _payments.checkRequest(id);
      if (status == 'waiting') message = 'Not paid yet.';
    } catch (e) {
      message = paymentErrorText(e, "Couldn't check. Try again.");
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (status != null && status.isNotEmpty) _known = status;
      if (!quiet) _message = message;
    });
  }

  Future<void> _cancel() async {
    final id = _request?.requestId;
    if (id == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    var cancelled = false;
    try {
      await _payments.cancelRequest(id);
      cancelled = true;
    } catch (e) {
      message = paymentErrorText(e, "Couldn't cancel. Try again.");
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
      if (cancelled) _known = 'cancelled';
    });
  }

  Future<void> _share(String url) async {
    if (cruIsPhone(context)) {
      await SharePlus.instance.share(ShareParams(text: url));
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final ownQr = widget.onOwnQr == null
        ? null
        : Center(
            child: CruCapsuleButton(
              label: 'Show my UPI QR',
              onPressed: widget.onOwnQr,
            ),
          );

    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: CruSpace.s16),
        ...children,
      ],
    );

    if (_error != null) {
      return column([
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: CruType.text.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s16),
        CruButton(label: 'Try again', expand: true, onPressed: _start),
        if (ownQr != null) ...[const SizedBox(height: CruSpace.s12), ownQr],
      ]);
    }

    final request = _request;
    if (request == null) {
      return column([
        const Center(child: CircularProgressIndicator()),
        if (ownQr != null) ...[const SizedBox(height: CruSpace.s16), ownQr],
      ]);
    }

    final doc = ref.watch(paymentRequestProvider(request.requestId)).value;
    final url = (doc?.url.isNotEmpty ?? false) ? doc!.url : request.url;
    final kind = (doc?.kind.isNotEmpty ?? false) ? doc!.kind : request.kind;
    final expiresAt = doc?.expiresAt ?? request.expiresAt;

    var status = doc?.status ?? 'waiting';
    if (status == 'waiting' && _known != null) status = _known!;
    if (status == 'waiting' &&
        expiresAt != null &&
        !expiresAt.isAfter(DateTime.now())) {
      status = 'expired';
    }

    if (status == 'paid') {
      final method = paymentMethodLabel(doc?.method ?? '');
      return column([
        Center(
          child: CruIcon(
            CruIcons.check,
            size: _tickSize,
            strokeWidth: 2.4,
            color: c.greenText,
          ),
        ),
        const SizedBox(height: CruSpace.s12),
        Center(
          child: CruPill(
            text: method.isEmpty ? 'Paid' : 'Paid by $method',
            background: c.greenTint,
            foreground: c.greenText,
          ),
        ),
        const SizedBox(height: CruSpace.s24),
        ShareInvoiceButton(invoiceId: widget.invoiceId),
        const SizedBox(height: CruSpace.s8),
        CruButton(
          label: 'Done',
          kind: CruButtonKind.inset,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ]);
    }

    if (status == 'expired' || status == 'cancelled') {
      return column([
        Center(
          child: CruPill(
            text: status == 'expired' ? 'Expired' : 'Cancelled',
            background: c.track,
            foreground: c.label2,
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        CruButton(label: 'New QR', expand: true, onPressed: _start),
        if (ownQr != null) ...[const SizedBox(height: CruSpace.s12), ownQr],
      ]);
    }

    return column([
      Center(
        child: kind == 'qr'
            ? _QrImage(url: url, height: _qrImageHeight)
            : PaymentQr(data: url, size: _qrSize, label: 'Payment QR code'),
      ),
      const SizedBox(height: CruSpace.s12),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: CruSpace.s8,
        runSpacing: CruSpace.s8,
        children: [
          CruPill(
            text: 'Waiting for payment',
            background: c.amberTint,
            foreground: c.amberText,
          ),
          if (widget.testMode)
            CruPill(
              text: 'Test mode',
              background: c.track,
              foreground: c.label,
            ),
        ],
      ),
      if (_message != null) ...[
        const SizedBox(height: CruSpace.s8),
        Text(
          _message!,
          textAlign: TextAlign.center,
          style: CruType.subhead.tint(c.label2),
        ),
      ],
      const SizedBox(height: CruSpace.s16),
      CruButton(
        label: _busy ? 'Checking…' : 'Check now',
        expand: true,
        onPressed: _busy ? null : _check,
      ),
      const SizedBox(height: CruSpace.s8),
      Row(
        children: [
          Expanded(
            child: CruButton(
              label: cruIsPhone(context)
                  ? 'Share link'
                  : (_copied ? 'Copied' : 'Copy link'),
              kind: CruButtonKind.inset,
              expand: true,
              onPressed: () => _share(url),
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          Expanded(
            child: CruButton(
              label: 'Cancel',
              kind: CruButtonKind.inset,
              expand: true,
              onPressed: _busy ? null : _cancel,
            ),
          ),
        ],
      ),
      if (ownQr != null) ...[const SizedBox(height: CruSpace.s12), ownQr],
    ]);
  }
}

/// Razorpay's own picture of a UPI QR; offers the link when it won't load.
class _QrImage extends StatelessWidget {
  const _QrImage({required this.url, required this.height});

  final String url;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Image.network(
      url,
      height: height,
      fit: BoxFit.contain,
      semanticLabel: 'Payment QR code',
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : SizedBox(
              height: height,
              child: const Center(child: CircularProgressIndicator()),
            ),
      errorBuilder: (context, _, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("Couldn't show the QR.", style: CruType.text.tint(c.label2)),
          const SizedBox(height: CruSpace.s8),
          CruCapsuleButton(
            label: 'Open QR',
            onPressed: () {
              final uri = Uri.tryParse(url);
              if (uri != null && (uri.isScheme('https'))) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ],
      ),
    );
  }
}
