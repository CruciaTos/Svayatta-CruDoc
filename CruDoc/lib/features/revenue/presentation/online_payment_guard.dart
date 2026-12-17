/// Stops a payment taken online from being typed in a second time.
library;

import 'package:flutter/material.dart' hide Dialog, showDialog;

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/online_payment_apply.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Bills being checked, so a second tap doesn't record alongside the first.
final _checking = <String>{};

void _say(ScaffoldMessengerState? messenger, String text) =>
    messenger?.showIsland(SnackBar(content: Text(text)));

/// Deals with [invoice]'s online requests before money is entered by hand,
/// asking when that couldn't be done. Null means record nothing.
/// [context] must outlive the wait.
Future<OnlineSettlement?> settleBeforeManual(
  BuildContext context,
  InvoiceModel invoice,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!_checking.add(invoice.id)) {
    _say(messenger, 'Still checking the online payment.');
    return null;
  }
  try {
    final settled = await settleOnlinePayments(
      invoice,
      onChecking: () => _say(messenger, 'Checking online payment…'),
    );
    if (!settled.unsure) return settled;
    if (!context.mounted) return null;
    return await _recordAnyway(context) ? settled : null;
  } finally {
    _checking.remove(invoice.id);
  }
}

/// [settleBeforeManual] for "the rest has been paid": the bill as it now
/// stands, or null when there is nothing to record.
Future<InvoiceModel?> billStillOwed(
  BuildContext context,
  InvoiceModel invoice,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final settled = await settleBeforeManual(context, invoice);
  if (settled == null) return null;
  if (settled.hasRequests && balancePaise(settled.invoice) <= 0) {
    _say(
      messenger,
      settled.paidOnline
          ? 'Already paid online. Nothing recorded.'
          : 'Already paid. Nothing recorded.',
    );
    return null;
  }
  return settled.invoice;
}

Future<bool> _recordAnyway(BuildContext context) async {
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
                Text('Record anyway?', style: CruType.headline.tint(c.label)),
                const SizedBox(height: CruSpace.s8),
                Text(
                  "Couldn't check the online payment. If it was paid, this "
                  'counts the money twice.',
                  style: CruType.text.tint(c.label2),
                ),
                const SizedBox(height: CruSpace.s24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: CruSpace.s8,
                  runSpacing: CruSpace.s8,
                  children: [
                    CruButton(
                      label: "Don't record",
                      kind: CruButtonKind.inset,
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                    CruButton(
                      label: 'Record anyway',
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
  return sure == true;
}
