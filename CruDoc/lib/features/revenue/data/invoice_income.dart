/// Money received on an invoice reaches Revenue once: only the part not
/// already counted on the bill is added.
library;

import 'package:firebase_auth/firebase_auth.dart';

import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_bill.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/features/revenue/repo/revenue_repo.dart';

/// Paise already received on [invoice]. Invoices from before bills had a paid
/// figure count as fully received once Paid.
int receivedPaise(InvoiceModel invoice) {
  if (invoice.billJson.isNotEmpty && invoice.bill.paidPaise > 0) {
    return invoice.bill.paidPaise;
  }
  return invoice.isPaid ? toPaise(invoice.amount) : 0;
}

/// The bill stores the mode's label; older bills hold other free text.
PaymentMode? modeFromBillLabel(String label) {
  for (final m in PaymentMode.values) {
    if (m.label == label) return m;
  }
  return label == 'Net banking' ? PaymentMode.bankTransfer : null;
}

Future<void> recordInvoiceIncome(
  InvoiceModel invoice, {
  required int paise,
  PaymentMode? mode,
}) async {
  if (paise <= 0) return;
  final now = DateTime.now();
  final number = invoice.invoiceNumber.isNotEmpty
      ? invoice.invoiceNumber
      : invoice.id;
  await RevenueRepository().createRevenueEntry(
    RevenueEntry(
      id: '',
      date: now,
      description:
          'Invoice $number · ${invoice.service.isNotEmpty ? invoice.service : 'Payment'}',
      amount: paise / 100.0,
      type: RevenueType.visit,
      payer: invoice.patientName.isNotEmpty ? invoice.patientName : null,
      patientId: invoice.patientId,
      attendingDoctorUid: invoice.attendingDoctorUid,
      createdByUid: FirebaseAuth.instance.currentUser?.uid ?? '',
      createdAt: now,
      updatedAt: now,
      kind: TransactionKind.income,
      paymentMode: mode?.value,
    ),
  );
}

/// Settles whatever is left on [invoice], paid by [mode].
Future<void> markInvoicePaid(
  InvoiceModel invoice,
  PaymentMode mode,
  InvoiceRepository repo,
) async {
  final hasItems = invoice.bill.items.isNotEmpty;
  final bill = hasItems
      ? invoice.bill
      : InvoiceBill(
          items: [
            InvoiceBillItem(
              name: invoice.service.isNotEmpty
                  ? invoice.service
                  : 'Medical Consultation',
              ratePaise: toPaise(invoice.amount),
            ),
          ],
          templateId: invoice.bill.templateId,
          signedByUid: invoice.bill.signedByUid,
        );
  final total = InvoiceTotals.of(bill).grand;
  final due = total - receivedPaise(invoice);
  final saved = await repo.updateBilledInvoice(
    invoice,
    patientName: invoice.patientName,
    patientId: invoice.patientId,
    bill: bill.copyWith(paidPaise: total, paymentMode: mode.label),
    date: invoice.date,
    dueDate: invoice.dueDate,
    notes: invoice.notes,
    attendingDoctorUid: invoice.attendingDoctorUid,
    invoiceNumber: invoice.invoiceNumber,
  );
  await recordInvoiceIncome(saved, paise: due, mode: mode);
}
