import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/subscription/data/doctor_subscription_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The ways to pay the checkout lists. Only UPI is connected to the gateway;
/// the others are shown, and can't be paid with yet.
enum _PayMethod {
  upi('UPI', 'Google Pay, PhonePe, Paytm, BHIM', CruIcons.rupee),
  card('Debit or credit card', 'Visa, Mastercard, RuPay', CruIcons.wallet),
  netBanking('Net banking', 'Pay from your bank account', CruIcons.bank);

  const _PayMethod(this.title, this.subtitle, this.icon);

  final String title;
  final String subtitle;
  final CruIconData icon;

  bool get connected => this == upi;
}

/// Checkout for a month of paid modules or a pack of page credits.
///
/// The doctor picks how to pay. For UPI it opens the gateway's payment page (QR code and UPI app links) and follows
/// `plan_payments/{orderId}`, which only the server writes. Features unlock
/// when the bank confirms the payment, not when this sheet says so; closing
/// the sheet early loses nothing.
///
/// Pops `true` once the plan is active.
class PaymentCheckoutSheet extends StatefulWidget {
  final List<String> selectedModules;

  /// What the upgrade screen showed. The server's price is the one charged
  /// and replaces this once the checkout opens.
  final double totalAmount;

  /// Set to buy Sarvam page credits instead of modules.
  final int? pages;

  /// Set to buy the clinic's AI receptionist number instead of modules.
  final VoiceNumberOrder? voiceNumber;

  const PaymentCheckoutSheet({
    super.key,
    required this.selectedModules,
    required this.totalAmount,
    this.pages,
    this.voiceNumber,
  });

  static Future<bool?> show(
    BuildContext context, {
    required List<String> selectedModules,
    required double totalAmount,
    int? pages,
    VoiceNumberOrder? voiceNumber,
  }) {
    return showCruSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PaymentCheckoutSheet(
        selectedModules: selectedModules,
        totalAmount: totalAmount,
        pages: pages,
        voiceNumber: voiceNumber,
      ),
    );
  }

  @override
  State<PaymentCheckoutSheet> createState() => _PaymentCheckoutSheetState();
}

class _PaymentCheckoutSheetState extends State<PaymentCheckoutSheet> {
  final DoctorSubscriptionService _subscriptionService =
      DoctorSubscriptionService();

  _PayMethod _method = _PayMethod.upi;
  bool _opening = false;
  bool _cancelling = false;
  bool _mockPaying = false;
  String? _error;
  PlanCheckout? _checkout;
  PlanPayment? _payment;
  StreamSubscription<PlanPayment>? _watch;

  final _currency = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  bool get _forPages => widget.pages != null;

  bool get _forNumber => widget.voiceNumber != null;

  /// Picks the words for what this checkout buys.
  String _say({
    required String number,
    required String pages,
    required String modules,
  }) => _forNumber
      ? number
      : _forPages
      ? pages
      : modules;

  /// What happens once the bank confirms.
  String get _switchOn => _say(
    number: 'Your AI number is set up',
    pages: 'Your credits are added',
    modules: 'Your features switch on',
  );

  double get _amountInr =>
      _checkout != null ? _checkout!.amountPaise / 100 : widget.totalAmount;

  PlanPaymentStatus? get _status =>
      _payment?.status ??
      (_checkout != null ? PlanPaymentStatus.pending : null);

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _startCheckout() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final pages = widget.pages;
      final number = widget.voiceNumber;
      final checkout = number != null
          ? await _subscriptionService.startVoiceNumberCheckout(number)
          : pages != null
          ? await _subscriptionService.startPageCheckout(pages)
          : await _subscriptionService.startPlanCheckout(
              widget.selectedModules,
            );
      if (!mounted) return;
      _watch?.cancel();
      _watch = _subscriptionService
          .watchPlanPayment(checkout.orderId)
          .listen(_onPayment);
      setState(() {
        _checkout = checkout;
        _payment = null;
        _opening = false;
      });
      if (!checkout.mock) await _openPaymentPage();
    } catch (e) {
      if (!mounted) return;
      setState(() => _opening = false);
      debugPrint('checkout failed: $e');
      _showError(
        e is StateError ? e.message : "Couldn't start the payment. Try again.",
      );
    }
  }

  void _onPayment(PlanPayment payment) {
    if (!mounted) return;
    final wasPaid = _payment?.status == PlanPaymentStatus.paid;
    setState(() => _payment = payment);
    if (payment.status == PlanPaymentStatus.paid &&
        !wasPaid &&
        widget.pages == null &&
        widget.voiceNumber == null) {
      _subscriptionService.stampPaidMonth();
    }
  }

  Future<void> _openPaymentPage() async {
    final url = _checkout?.checkoutUrl;
    if (url == null) return;
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      _showError('Could not open the payment page. Check your browser.');
    }
  }

  /// Test mode only: the server unlocks the plan and the watch shows the
  /// receipt, the same as a real payment.
  Future<void> _completeMockPayment() async {
    final orderId = _checkout?.orderId;
    if (orderId == null) return;
    setState(() {
      _mockPaying = true;
      _error = null;
    });
    try {
      await _subscriptionService.completeMockPayment(orderId);
    } catch (e) {
      debugPrint('payment failed: $e');
      if (mounted) {
        _showError(
          e is StateError
              ? e.message
              : "Couldn't complete the payment. Try again.",
        );
      }
    } finally {
      if (mounted) setState(() => _mockPaying = false);
    }
  }

  Future<void> _cancel() async {
    final orderId = _checkout?.orderId;
    if (orderId == null) return;
    setState(() => _cancelling = true);
    try {
      await _subscriptionService.cancelPlanCheckout(orderId);
    } catch (e) {
      debugPrint('cancel checkout failed: $e');
      if (mounted) {
        _showError(
          e is StateError
              ? e.message
              : "Couldn't cancel the payment. Try again.",
        );
      }
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  void _tryAgain() {
    _watch?.cancel();
    setState(() {
      _checkout = null;
      _payment = null;
      _error = null;
    });
  }

  /// Shown inside the sheet: a snackbar would sit behind it, unseen.
  void _showError(String message) {
    setState(() => _error = message);
  }

  Widget _errorPanel(CruColors c, String message) {
    return Container(
      padding: const EdgeInsets.all(CruSpace.s14),
      decoration: BoxDecoration(
        color: c.redTint,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CruIcon(CruIcons.warning, color: c.redText),
          const SizedBox(width: CruSpace.s10),
          Expanded(
            child: Text(message, style: CruType.caption.tint(c.redText)),
          ),
        ],
      ),
    );
  }

  String _getModuleTitle(String moduleKey) {
    for (final item in DoctorSubscriptionService.availableFeatures) {
      if (item.moduleKey == moduleKey) return item.title;
    }
    return moduleKey;
  }

  double? _getModulePrice(String moduleKey) {
    for (final item in DoctorSubscriptionService.availableFeatures) {
      if (item.moduleKey == moduleKey) return item.monthlyPriceInr;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final status = _status;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(CruRadius.card),
        ),
      ),
      child: status == PlanPaymentStatus.paid
          ? _receipt(c)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _handle(c),
                _header(c),
                Divider(height: 1, color: c.separator),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s20,
                      CruSpace.s16,
                      CruSpace.s20,
                      CruSpace.s24,
                    ),
                    children: [
                      _orderSummary(c),
                      const SizedBox(height: CruSpace.s16),
                      if (status == null)
                        _methodPicker(c)
                      else
                        _statusPanel(c, status),
                      if (_error case final error?) ...[
                        const SizedBox(height: CruSpace.s12),
                        _errorPanel(c, error),
                      ],
                    ],
                  ),
                ),
                _actionBar(c, status),
              ],
            ),
    );
  }

  Widget _handle(CruColors c) => Center(
    child: Container(
      width: CruSpace.s32 + CruSpace.s12,
      height: CruSpace.s4,
      margin: const EdgeInsets.only(top: CruSpace.s12, bottom: CruSpace.s8),
      decoration: BoxDecoration(
        color: c.track,
        borderRadius: BorderRadius.circular(CruRadius.full),
      ),
    ),
  );

  Widget _header(CruColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s8,
        CruSpace.s20,
        CruSpace.s12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Payment', style: CruType.title2.tint(c.label)),
                const SizedBox(height: CruSpace.s2),
                Text(
                  _status == null ? 'Choose how to pay' : 'Paying by UPI',
                  style: CruType.caption.tint(c.label2),
                ),
              ],
            ),
          ),
          CruIconButton(
            icon: CruIcons.close,
            onPressed: _opening ? null : () => Navigator.pop(context),
            semanticLabel: 'Close',
          ),
        ],
      ),
    );
  }

  Widget _orderSummary(CruColors c) {
    return Container(
      padding: const EdgeInsets.all(CruSpace.s16),
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Your order',
                  style: CruType.callout.w600.tint(c.label),
                ),
              ),
              if (widget.pages == null && widget.voiceNumber == null)
                CruPill(
                  text: '30 days',
                  background: c.track,
                  foreground: c.label2,
                ),
            ],
          ),
          const SizedBox(height: CruSpace.s10),
          if (_forNumber)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s2),
              child: Text(
                'AI receptionist phone number (one time)',
                style: CruType.text.tint(c.label),
              ),
            ),
          if (widget.pages case final pages?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s2),
              child: Text(
                '$pages page credits',
                style: CruType.text.tabular.tint(c.label),
              ),
            ),
          for (final key in widget.selectedModules)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _getModuleTitle(key),
                      style: CruType.text.tint(c.label),
                    ),
                  ),
                  if (_getModulePrice(key) case final price?)
                    Text(
                      _currency.format(price),
                      style: CruType.caption.tabular.tint(c.label2),
                    ),
                ],
              ),
            ),
          const SizedBox(height: CruSpace.s12),
          Divider(height: 1, color: c.separator),
          const SizedBox(height: CruSpace.s10),
          Row(
            children: [
              Expanded(
                child: Text('Total', style: CruType.callout.w600.tint(c.label)),
              ),
              Text(
                _currency.format(_amountInr),
                style: CruType.amount.tabular.tint(c.label),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _methodPicker(CruColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pay with', style: CruType.callout.w600.tint(c.label)),
        const SizedBox(height: CruSpace.s8),
        for (final method in _PayMethod.values) ...[
          _methodRow(c, method),
          const SizedBox(height: CruSpace.s8),
        ],
        Text(
          _method.connected
              ? "We open CruDoc's secure payment page. Scan the QR code or "
                    'pick your UPI app there. $_switchOn as soon as your bank '
                    'confirms, usually within a minute.'
              : '${_method.title} is not available yet. Please pay by UPI '
                    'for now.',
          style: CruType.caption.tint(c.label2),
        ),
      ],
    );
  }

  Widget _methodRow(CruColors c, _PayMethod method) {
    final selected = _method == method;
    final radius = BorderRadius.circular(CruRadius.control);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: radius,
        onTap: _opening
            ? null
            : () => setState(() {
                _method = method;
                _error = null;
              }),
        child: Container(
          padding: const EdgeInsets.all(CruSpace.s14),
          decoration: BoxDecoration(
            color: selected ? c.accentTint : null,
            borderRadius: radius,
            border: Border.all(color: selected ? c.accent : c.separator),
          ),
          child: Row(
            children: [
              ToneTile(icon: method.icon, tone: TileTone.treat),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(method.title, style: CruType.text.w600.tint(c.label)),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      method.subtitle,
                      style: CruType.caption.tint(c.label2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              if (!method.connected) ...[
                CruPill(
                  text: 'Soon',
                  background: c.track,
                  foreground: c.label2,
                ),
                const SizedBox(width: CruSpace.s8),
              ],
              Container(
                width: CruSpace.s20,
                height: CruSpace.s20,
                padding: const EdgeInsets.all(CruSpace.s4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? c.accent : c.label3,
                    width: CruSpace.s2,
                  ),
                ),
                child: selected
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.accent,
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What is happening now, in a sentence or two. Amber while we wait on
  /// the bank or a manual check; everything else stays neutral.
  Widget _statusPanel(CruColors c, PlanPaymentStatus status) {
    final (
      CruIconData icon,
      bool waiting,
      String title,
      String body,
    ) = switch (status) {
      PlanPaymentStatus.starting ||
      PlanPaymentStatus.pending when _checkout?.mock == true => (
        CruIcons.wallet,
        true,
        'Test payment',
        'Test mode: no money moves. Tap "Complete test payment" to act '
            'as if your bank confirmed it. $_switchOn '
            'right after.',
      ),
      PlanPaymentStatus.starting || PlanPaymentStatus.pending => (
        CruIcons.clock,
        true,
        'Waiting for your payment',
        [
          if ((_checkout?.queuePosition ?? 0) > 0)
            "Someone else is paying right now. You're number "
                '${_checkout!.queuePosition} in line on the payment page.',
          'Finish paying on the payment page. This updates by itself once '
              'your bank confirms. You can close it; ${_say(number: 'your number is still set up', pages: 'your credits are still added', modules: 'your features still switch on')}.',
        ].join('\n\n'),
      ),
      PlanPaymentStatus.expired => (
        CruIcons.clock,
        false,
        'The payment page timed out',
        'Nothing was charged. If money did leave your account, it will be '
            'matched and ${_say(number: 'your number set up', pages: 'your credits added', modules: 'your features switched on')}; otherwise try again.',
      ),
      PlanPaymentStatus.failed => (
        CruIcons.warning,
        false,
        "We couldn't confirm a payment",
        'If money left your account, contact CruDoc support with your UPI '
            "reference number and we'll sort it out.",
      ),
      PlanPaymentStatus.cancelled => (
        CruIcons.close,
        false,
        'Payment cancelled',
        'If you had already paid, ${_say(number: 'your number will still be set up', pages: 'your credits will still be added', modules: 'your features will still switch on')}.',
      ),
      PlanPaymentStatus.review => (
        CruIcons.search,
        true,
        "We're checking your payment",
        'A payment arrived that we need to check by hand before '
            '${_say(number: 'setting up your number', pages: 'adding your credits', modules: 'switching your features on')}. This usually takes under a working day. '
            'Your reference: '
            '${_checkout?.orderId ?? _payment?.orderId ?? ''}',
      ),
      PlanPaymentStatus.paid => (CruIcons.check, false, '', ''),
    };

    return Container(
      padding: const EdgeInsets.all(CruSpace.s14),
      decoration: BoxDecoration(
        color: waiting ? c.amberTint : c.inset,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CruIcon(icon, color: waiting ? c.amberText : c.label2),
          const SizedBox(width: CruSpace.s10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: CruType.callout.w600.tint(
                    waiting ? c.amberText : c.label,
                  ),
                ),
                const SizedBox(height: CruSpace.s4),
                Text(body, style: CruType.caption.tint(c.label2)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionBar(CruColors c, PlanPaymentStatus? status) {
    final List<Widget> buttons = switch (status) {
      null => [
        CruButton(
          label: _opening
              ? 'Opening the payment page…'
              : _method.connected
              ? 'Pay ${_currency.format(_amountInr)} by UPI'
              : 'Not available yet',
          expand: true,
          large: true,
          onPressed: _opening || !_method.connected ? null : _startCheckout,
        ),
      ],
      PlanPaymentStatus.starting ||
      PlanPaymentStatus.pending when _checkout?.mock == true => [
        CruButton(
          label: _mockPaying
              ? 'Completing…'
              : 'Complete test payment of ${_currency.format(_amountInr)}',
          expand: true,
          large: true,
          onPressed: _mockPaying || _cancelling ? null : _completeMockPayment,
        ),
        const SizedBox(height: CruSpace.s8),
        CruLink(
          label: _cancelling ? 'Cancelling…' : 'Cancel payment',
          onPressed: _cancelling || _mockPaying ? null : _cancel,
        ),
      ],
      PlanPaymentStatus.starting || PlanPaymentStatus.pending => [
        CruButton(
          label: 'Open the payment page again',
          icon: CruIcons.arrowUpRight,
          expand: true,
          large: true,
          onPressed: _openPaymentPage,
        ),
        const SizedBox(height: CruSpace.s8),
        CruLink(
          label: _cancelling ? 'Cancelling…' : 'Cancel payment',
          onPressed: _cancelling ? null : _cancel,
        ),
      ],
      PlanPaymentStatus.expired ||
      PlanPaymentStatus.failed ||
      PlanPaymentStatus.cancelled => [
        CruButton(
          label: 'Try again',
          expand: true,
          large: true,
          onPressed: _tryAgain,
        ),
      ],
      PlanPaymentStatus.review || PlanPaymentStatus.paid => [
        CruButton(
          label: 'Close',
          expand: true,
          large: true,
          onPressed: () => Navigator.pop(context, false),
        ),
      ],
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s14,
        CruSpace.s20,
        CruSpace.s24,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: buttons),
      ),
    );
  }

  Widget _receipt(CruColors c) {
    final payment = _payment;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(CruSpace.s24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: CruSpace.s32 * 2,
            height: CruSpace.s32 * 2,
            decoration: BoxDecoration(
              color: c.greenTint,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: CruIcon(
                CruIcons.check,
                size: CruSpace.s32,
                color: c.greenText,
              ),
            ),
          ),
          const SizedBox(height: CruSpace.s20),
          Text('Payment received', style: CruType.title2.tint(c.label)),
          const SizedBox(height: CruSpace.s6),
          Text(
            _forNumber
                ? "Your bank confirmed the payment. We're setting up your AI "
                      'number now; it shows here in a minute.'
                : _forPages
                ? 'Your bank confirmed the payment. ${widget.pages} page credits are added.'
                : _checkout?.mock == true
                ? 'Test payment complete. Your modules are on now.'
                : 'Your bank confirmed the payment. Your modules are on now.',
            textAlign: TextAlign.center,
            style: CruType.text.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(CruSpace.s16),
            decoration: BoxDecoration(
              color: c.inset,
              borderRadius: BorderRadius.circular(CruRadius.control),
            ),
            child: Column(
              children: [
                _receiptRow(
                  c,
                  'Amount paid',
                  _currency.format((payment?.amountPaise ?? 0) / 100),
                  strong: true,
                ),
                const SizedBox(height: CruSpace.s6),
                _receiptRow(c, 'UPI reference (UTR)', payment?.utr ?? '—'),
                const SizedBox(height: CruSpace.s6),
                _receiptRow(c, 'Transaction ID', payment?.transactionId ?? '—'),
                if (_forNumber) ...[
                  const SizedBox(height: CruSpace.s6),
                  _receiptRow(c, 'For', 'AI phone number', strong: true),
                ] else if (_forPages) ...[
                  const SizedBox(height: CruSpace.s6),
                  _receiptRow(
                    c,
                    'Page credits',
                    '${widget.pages}',
                    strong: true,
                  ),
                ] else ...[
                  const SizedBox(height: CruSpace.s6),
                  _receiptRow(c, 'Modules', '${widget.selectedModules.length}'),
                  const SizedBox(height: CruSpace.s6),
                  _receiptRow(
                    c,
                    'Valid until',
                    payment?.validUntil != null
                        ? DateFormat('d MMM yyyy').format(payment!.validUntil!)
                        : '30 days',
                    strong: true,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: CruSpace.s24),
          CruButton(
            label: _forPages || _forNumber ? 'Done' : 'Start using them',
            expand: true,
            large: true,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
  }

  Widget _receiptRow(
    CruColors c,
    String label,
    String value, {
    bool strong = false,
  }) {
    return Row(
      children: [
        Text(label, style: CruType.caption.tint(c.label2)),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: (strong ? CruType.callout.w600 : CruType.caption).tabular
                .tint(strong ? c.label : c.label2),
          ),
        ),
      ],
    );
  }
}
