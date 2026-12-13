import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart' hide showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/data/doc_settings_models.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

List<(String, String)> _bankRows(ClinicDocSettings s) => bankTransferRows(
  accountName: s.bankAccountName,
  accountNumber: s.bankAccountNumber,
  ifsc: s.bankIfsc,
  bankName: s.bankName,
);

/// True when the user may take payments and the clinic has a UPI ID or bank
/// details. Entry points to [showCollectPaymentSheet] hide otherwise.
final canCollectProvider = Provider<bool>((ref) {
  if (!ref.watch(clinicCanProvider(ClinicPermission.billing))) return false;
  final s = ref.watch(clinicDocSettingsProvider).value;
  return s != null && (s.upiId.trim().isNotEmpty || _bankRows(s).isNotEmpty);
});

/// The clinic's UPI QR and bank details, to show a patient across the desk:
/// a sheet on a phone, a dialog on a PC.
Future<void> showCollectPaymentSheet(
  BuildContext context, {
  double? amount,
  String? note,
}) {
  final body = _CollectBody(amount: amount, note: note);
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

class _CollectBody extends ConsumerWidget {
  const _CollectBody({this.amount, this.note});

  final double? amount;
  final String? note;

  static const double _qrSize = 232;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final s =
        ref.watch(clinicDocSettingsProvider).value ?? const ClinicDocSettings();
    final upiId = s.upiId.trim();
    final bank = _bankRows(s);
    final due = amount != null && amount! > 0 ? amount : null;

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
          if (upiId.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            Center(
              child: _UpiQr(
                data: buildUpiUri(
                  upiId: upiId,
                  payeeName: s.upiName.trim().isNotEmpty ? s.upiName : s.name,
                  amount: due,
                  note: note ?? 'Payment',
                ),
                size: _qrSize,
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
          if (bank.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            const CruSeparator(),
            const SizedBox(height: CruSpace.s16),
            Text('Bank transfer', style: CruType.headline.tint(c.label)),
            const SizedBox(height: CruSpace.s8),
            for (final (label, value) in bank)
              _CopyRow(label: label, value: value),
          ],
        ],
      ),
    );
  }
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
class _UpiQr extends StatelessWidget {
  const _UpiQr({required this.data, required this.size});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'UPI payment QR code',
      image: true,
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s20),
        decoration: ShapeDecoration(
          color: CruColors.day.surface,
          shape: cruShape(CruRadius.control),
        ),
        child: CustomPaint(
          size: Size.square(size),
          painter: _QrPainter(data, CruColors.day.label),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.data, this.color);

  final String data;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = false;
    final elements = Barcode.qrCode().make(
      data,
      width: size.width,
      height: size.height,
    );
    for (final e in elements) {
      if (e is BarcodeBar && e.black) {
        canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data || old.color != color;
}
