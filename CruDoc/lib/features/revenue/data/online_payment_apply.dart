/// Puts a paid online request on its bill and into Revenue, once. Safe to run
/// twice, on two devices, or again after a crash part way.
library;

import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_bill.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';

PaymentMode modeFromRazorpay(String method) => switch (method) {
  'upi' => PaymentMode.upi,
  'card' => PaymentMode.card,
  'netbanking' => PaymentMode.bankTransfer,
  _ => PaymentMode.other,
};

/// Tells this run of the app apart from other devices claiming a payment.
final _run = const Uuid().v4();

/// One at a time, so the watcher and a manual payment never cross.
Future<void> _queue = Future.value();

/// The bill [request] was applied to, or null when there is nothing to do yet:
/// the invoice isn't loadable, or it is applied or being applied elsewhere.
Future<InvoiceModel?> applyOnlinePayment(
  PaymentRequest request, {
  required String tenant,
}) {
  final result = _queue.then((_) => _apply(request, tenant));
  _queue = result.then<void>((_) {}, onError: (_) {});
  return result;
}

Future<InvoiceModel?> _apply(PaymentRequest request, String tenant) async {
  final by = '${FirebaseAuth.instance.currentUser?.uid ?? ''}/$_run';
  final payments = OnlinePaymentsRepository.instance;
  final invoices = InvoiceRepository();
  final first = await invoices.getInvoice(request.invoiceId);
  if (first == null) return null;

  final before = await payments.claim(
    tenant,
    request.id,
    by: by,
    received: receivedPaise(first),
  );
  if (before == null) return null;

  // Read again: another device may have written between the read and claim.
  var invoice = await invoices.getInvoice(request.invoiceId);
  if (invoice == null) return null;

  final mode = modeFromRazorpay(request.method);
  final bill = billOf(invoice);
  final current = receivedPaise(invoice);
  final paid = max(
    current,
    min(InvoiceTotals.of(bill).grand, before + request.amountPaise),
  );
  // A cancelled bill stays as it is, but the money still reached the clinic.
  if (!invoice.isCancelled && paid > current) {
    invoice = await invoices.setBillReceived(
      invoice,
      bill.copyWith(paidPaise: paid, paymentMode: mode.label),
    );
  }

  final paymentId = request.paymentId.isNotEmpty
      ? request.paymentId
      : request.id;
  await recordInvoiceIncome(
    invoice,
    paise: request.amountPaise,
    mode: mode,
    id: 'rzp_$paymentId',
    date: request.paidAt,
  );
  await recordGatewayFee(
    invoice,
    paise: request.feePaise,
    mode: mode,
    id: 'rzpfee_$paymentId',
    date: request.paidAt,
  );
  await payments.markApplied(tenant, request.id, by);
  return invoice;
}

/// [invoice] as it stands once its online requests are dealt with.
/// [unsure]: a request could still turn into money that isn't on the bill.
typedef OnlineSettlement = ({
  InvoiceModel invoice,
  bool hasRequests,
  bool paidOnline,
  bool unsure,
});

/// For money about to be entered by hand on a saved bill: closes its open
/// requests (the server looks for the money first) and applies the paid ones.
/// A bill with no requests comes back as it was, after one query.
Future<OnlineSettlement> settleOnlinePayments(
  InvoiceModel invoice, {
  VoidCallback? onChecking,
}) async {
  final payments = OnlinePaymentsRepository.instance;
  final tenant = payments.tenantOrNull;
  final untouched = (
    invoice: invoice,
    hasRequests: false,
    paidOnline: false,
    unsure: false,
  );
  if (tenant == null) return untouched;

  Future<({List<PaymentRequest> list, bool cached})?> look() async {
    try {
      return await payments.forInvoice(tenant, invoice.id);
    } catch (e) {
      debugPrint('[OnlinePayments] ${invoice.id}: $e');
      return null;
    }
  }

  bool open(PaymentRequest r) =>
      r.status == 'waiting' || (r.status == 'paid' && !r.applied);

  var found = await look();
  if (found == null || found.list.isEmpty) return untouched;

  const limit = Duration(seconds: 20);
  final pending = found.list.any(open);
  var unsure = false;
  if (pending) {
    onChecking?.call();
    for (final r in found.list.where((r) => r.status == 'waiting')) {
      try {
        await payments.cancelRequest(r.id).timeout(limit);
      } catch (e) {
        debugPrint('[OnlinePayments] ${r.id}: $e');
      }
    }
    final paid =
        [
          for (final r in (await look())?.list ?? const <PaymentRequest>[])
            if (r.status == 'paid' && !r.applied) r,
        ]..sort(
          (a, b) =>
              (a.paidAt ?? DateTime(0)).compareTo(b.paidAt ?? DateTime(0)),
        );
    for (final r in paid) {
      try {
        await applyOnlinePayment(r, tenant: tenant).timeout(limit);
      } catch (e) {
        debugPrint('[OnlinePayments] ${r.id}: $e');
      }
    }
    final after = await look();
    unsure = after == null || after.cached || after.list.any(open);
    found = after ?? found;
  }

  InvoiceModel? fresh;
  try {
    fresh = await InvoiceRepository()
        .getInvoice(invoice.id)
        .timeout(const Duration(seconds: 4));
  } catch (e) {
    debugPrint('[OnlinePayments] ${invoice.id}: $e');
  }
  return (
    invoice: fresh ?? invoice,
    hasRequests: true,
    paidOnline: found.list.any((r) => r.status == 'paid'),
    unsure: unsure || (pending && fresh == null),
  );
}
