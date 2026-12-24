import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_share.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "Share invoice" for the moment a payment is done: renders the bill and
/// opens the share sheet, so the receipt can go straight to the patient on
/// WhatsApp or anywhere else.
class ShareInvoiceButton extends ConsumerStatefulWidget {
  const ShareInvoiceButton({
    super.key,
    required this.invoiceId,
    this.kind = CruButtonKind.primary,
    this.large = false,
  });

  final String invoiceId;
  final CruButtonKind kind;
  final bool large;

  @override
  ConsumerState<ShareInvoiceButton> createState() => _ShareInvoiceButtonState();
}

class _ShareInvoiceButtonState extends ConsumerState<ShareInvoiceButton> {
  bool _sharing = false;
  String? _error;

  Future<void> _share() async {
    if (_sharing) return;
    setState(() {
      _sharing = true;
      _error = null;
    });
    final clinic = ref.read(clinicDocSettingsProvider).value?.name ?? '';
    final error = await shareInvoiceReceipt(widget.invoiceId, clinic: clinic);
    if (!mounted) return;
    setState(() {
      _sharing = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        CruButton(
          label: _sharing ? 'Preparing…' : 'Share invoice',
          icon: CruIcons.share,
          kind: widget.kind,
          large: widget.large,
          expand: true,
          onPressed: _sharing ? null : _share,
        ),
        if (_error case final error?) ...[
          const SizedBox(height: CruSpace.s8),
          Text(
            error,
            textAlign: TextAlign.center,
            style: CruType.subhead.tint(c.label2),
          ),
        ],
      ],
    );
  }
}
