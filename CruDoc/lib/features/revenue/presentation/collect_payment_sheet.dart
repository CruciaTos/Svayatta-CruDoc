import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/revenue/presentation/online_payments_entries.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_collect_view.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_payment_guard.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/share_invoice_button.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

List<(String, String)> _bankRows(ClinicDocSettings s) => bankTransferRows(
  accountName: s.bankAccountName,
  accountNumber: s.bankAccountNumber,
  ifsc: s.bankIfsc,
  bankName: s.bankName,
);

/// True when the user may take payments and the clinic has Razorpay, a UPI ID
/// or bank details. Entry points to [showCollectPaymentSheet] hide otherwise.
final canCollectProvider = Provider<bool>((ref) {
  if (!ref.watch(clinicCanProvider(ClinicPermission.billing))) return false;
  if (ref.watch(razorpayConnectedProvider)) return true;
  final s = ref.watch(clinicDocSettingsProvider).value;
  return s != null && (s.upiId.trim().isNotEmpty || _bankRows(s).isNotEmpty);
});

/// Collect from a patient across the desk: a sheet on a phone, a dialog on a
/// PC. With a saved bill's [invoiceId] and Razorpay connected it raises a
/// payment for [amount]; otherwise the clinic's UPI QR and bank details.
///
/// Cash is offered when there is something to mark paid: the bill at
/// [invoiceId], or the pending rows in [pendingIds].
Future<void> showCollectPaymentSheet(
  BuildContext context, {
  double? amount,
  String? note,
  String? invoiceId,
  List<String> pendingIds = const [],
}) {
  final body = _CollectBody(
    amount: amount,
    note: note,
    invoiceId: invoiceId,
    pendingIds: pendingIds,
  );
  if (cruIsPhone(context)) {
    return showModalBottomSheet<void>(
      context: mobileRoot(context),
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      builder: (context) {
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
                Flexible(child: body),
              ],
            ),
          ),
        );
      },
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) {
      final c = context.cru;
      return Dialog(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface.withValues(alpha: 0),
        shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: CruSize.remindersDialog,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: body,
        ),
      );
    },
  );
}

/// How the patient is paying.
enum _Method { upi, bank, cash }

class _CollectBody extends ConsumerStatefulWidget {
  const _CollectBody({
    this.amount,
    this.note,
    this.invoiceId,
    this.pendingIds = const [],
  });

  final double? amount;
  final String? note;
  final String? invoiceId;
  final List<String> pendingIds;

  @override
  ConsumerState<_CollectBody> createState() => _CollectBodyState();
}

class _CollectBodyState extends ConsumerState<_CollectBody> {
  static const double _qrSize = 232;

  /// The clinic's own QR was asked for in place of Razorpay.
  bool _own = false;

  /// Null until the desk picks one.
  _Method? _picked;

  bool _savingCash = false;
  bool _cashTaken = false;
  String? _cashError;

  /// Pending rows already marked, so a retry only does the rest.
  final _settled = <String>{};

  Future<void> _takeCash() async {
    if (_savingCash) return;
    setState(() {
      _savingCash = true;
      _cashError = null;
    });
    // The sheet can be closed while this runs, so ask from the root.
    final root = Navigator.of(context, rootNavigator: true).context;
    final visits = ref.read(visitRepositoryProvider);
    var taken = false;
    String? error;
    try {
      final invoiceId = widget.invoiceId;
      if (invoiceId != null) {
        final repo = InvoiceRepository();
        final bill = await repo.getInvoice(invoiceId);
        if (bill == null) {
          error = "Couldn't open the bill.";
        } else if (bill.isPaid || bill.isCancelled || balancePaise(bill) <= 0) {
          error = 'Nothing is due on this bill.';
        } else if (root.mounted) {
          final owed = await billStillOwed(root, bill);
          if (owed != null) {
            await markInvoicePaid(owed, PaymentMode.cash, repo);
            taken = true;
          }
        }
      } else {
        for (final id in widget.pendingIds) {
          if (_settled.contains(id)) continue;
          await visits.markVisitationPaymentPaid(id, mode: PaymentMode.cash);
          _settled.add(id);
        }
        taken = true;
      }
      if (taken) await PaymentModeMemory.save(PaymentMode.cash);
    } catch (e) {
      debugPrint('cash payment failed: $e');
      error = "Couldn't record the payment. Check Revenue.";
    }
    if (!mounted) return;
    setState(() {
      _savingCash = false;
      _cashTaken = taken;
      _cashError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s =
        ref.watch(clinicDocSettingsProvider).value ?? const ClinicDocSettings();
    final upiId = s.upiId.trim();
    final bank = _bankRows(s);
    final amount = widget.amount;
    final due = amount != null && amount > 0 ? amount : null;
    final invoiceId = widget.invoiceId;
    final status = invoiceId == null ? null : ref.watch(razorpayStatusProvider);
    final loading =
        status != null &&
        status.isLoading &&
        !status.hasValue &&
        !status.hasError;
    final razorpay = status?.value;
    // Razorpay takes nothing under ₹1.
    final online =
        invoiceId != null &&
        (razorpay?.connected ?? false) &&
        due != null &&
        toPaise(due) >= 100;
    final showOwn = !loading && (!online || _own);
    final hasOwn = upiId.isNotEmpty || bank.isNotEmpty;
    final needsSetup = ref.watch(needsOnlinePaymentsSetupProvider);
    // A clinic with bank details only starts on them, not on an empty UPI tab.
    final method =
        _picked ??
        (!loading && !online && upiId.isEmpty && bank.isNotEmpty
            ? _Method.bank
            : _Method.upi);
    final upi = method == _Method.upi;
    final canCash =
        due != null && (invoiceId != null || widget.pendingIds.isNotEmpty);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Collect payment',
                    style: CruType.title2.tint(c.label),
                  ),
                ),
              ),
              CruSquareButton(
                icon: CruIcons.close,
                iconSize: 16,
                strokeWidth: 2.2,
                semanticLabel: 'Close',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          if (due != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              DashFormat.rupees(due),
              textAlign: TextAlign.center,
              style: CruType.largeTitle.tabular.tint(c.label),
            ),
          ],
          if (!_cashTaken) ...[
            const SizedBox(height: CruSpace.s16),
            CruSegmentedControl<_Method>(
              expand: true,
              semanticLabel: 'Payment method',
              segments: [
                const CruSegment(_Method.upi, 'UPI'),
                const CruSegment(_Method.bank, 'Bank'),
                if (canCash) const CruSegment(_Method.cash, 'Cash'),
              ],
              selected: method,
              onChanged: (value) => setState(() => _picked = value),
            ),
          ],
          if (upi && loading) ...[
            const SizedBox(height: CruSpace.s16),
            const Center(child: CircularProgressIndicator()),
          ],
          if (upi && online && !_own)
            OnlineCollectView(
              invoiceId: invoiceId,
              amountPaise: toPaise(due),
              note: widget.note,
              testMode: razorpay!.isTest,
              onOwnQr: hasOwn ? () => setState(() => _own = true) : null,
            ),
          if (upi && online && _own) ...[
            const SizedBox(height: CruSpace.s12),
            Center(
              child: CruCapsuleButton(
                label: 'Back to online payment',
                onPressed: () => setState(() => _own = false),
              ),
            ),
          ],
          if (upi && showOwn && upiId.isEmpty)
            _note(c, 'Add your UPI ID in Settings to show a QR here.'),
          if (upi && showOwn && upiId.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            Center(
              child: PaymentQr(
                data: buildUpiUri(
                  upiId: upiId,
                  payeeName: s.upiName.trim().isNotEmpty ? s.upiName : s.name,
                  amount: due,
                  note: widget.note ?? 'Payment',
                ),
                size: _qrSize,
                label: 'UPI payment QR code',
              ),
            ),
            const SizedBox(height: CruSpace.s12),
            Text(
              'Scan with GPay, PhonePe, Paytm or any UPI app',
              textAlign: TextAlign.center,
              style: CruType.subhead.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s16),
            _CopyRow(label: 'UPI ID', value: upiId),
          ],
          if (method == _Method.bank && bank.isEmpty)
            _note(c, 'Add your bank details in Settings to show them here.'),
          if (method == _Method.bank && bank.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            for (final (label, value) in bank)
              _CopyRow(label: label, value: value),
          ],
          if (method == _Method.cash && !_cashTaken) ...[
            if (_cashError case final error?) _note(c, error),
            const SizedBox(height: CruSpace.s16),
            CruButton(
              label: _savingCash
                  ? 'Saving…'
                  : 'Mark ${DashFormat.rupees(due ?? 0)} received',
              expand: true,
              large: true,
              onPressed: _savingCash ? null : _takeCash,
            ),
          ],
          if (_cashTaken) ...[
            const SizedBox(height: CruSpace.s16),
            Center(
              child: CruPill(
                text: 'Paid in cash',
                background: c.greenTint,
                foreground: c.greenText,
              ),
            ),
            const SizedBox(height: CruSpace.s24),
            // Only a saved bill has a receipt to give; loose pending rows
            // have none.
            if (invoiceId != null) ...[
              ShareInvoiceButton(invoiceId: invoiceId),
              const SizedBox(height: CruSpace.s8),
            ],
            CruButton(
              label: 'Done',
              kind: invoiceId != null
                  ? CruButtonKind.inset
                  : CruButtonKind.primary,
              expand: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          if (needsSetup && method != _Method.cash) ...[
            const SizedBox(height: CruSpace.s16),
            const Center(child: OnlinePaymentsSetupCapsule()),
          ],
        ],
      ),
    );
  }

  Widget _note(CruColors c, String text) => Padding(
    padding: const EdgeInsets.only(top: CruSpace.s16),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: CruType.subhead.tint(c.label2),
    ),
  );
}

/// A label, its value and a Copy capsule that reads "Copied" once tapped.
class _CopyRow extends StatefulWidget {
  const _CopyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  State<_CopyRow> createState() => _CopyRowState();
}

class _CopyRowState extends State<_CopyRow> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label, style: CruType.caption.tint(c.label2)),
                Text(
                  widget.value,
                  style: CruType.callout.tabular.tint(c.label),
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          CruCapsuleButton(
            label: _copied ? 'Copied' : 'Copy',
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

/// Scanners need dark on light, so the QR uses the day colours in both
/// themes, with the padding as its quiet zone.
class PaymentQr extends StatelessWidget {
  const PaymentQr({
    super.key,
    required this.data,
    required this.size,
    required this.label,
    this.center,
  });

  final String data;
  final double size;
  final String label;

  /// A small mark over the middle, as payment apps show their logo. The
  /// code is then made with high error correction so it still scans.
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      image: true,
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s20),
        decoration: ShapeDecoration(
          color: CruColors.day.surface,
          shape: cruShape(CruRadius.control),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: Size.square(size),
              painter: _QrPainter(
                data,
                CruColors.day.label,
                high: center != null,
              ),
            ),
            ?center,
          ],
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.data, this.color, {this.high = false});

  final String data;
  final Color color;
  final bool high;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = false;
    final elements = Barcode.qrCode(
      errorCorrectLevel: high
          ? BarcodeQRCorrectionLevel.high
          : BarcodeQRCorrectionLevel.low,
    ).make(data, width: size.width, height: size.height);
    for (final e in elements) {
      if (e is BarcodeBar && e.black) {
        canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) =>
      old.data != data || old.color != color || old.high != high;
}
