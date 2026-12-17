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

/// The bill of [invoice]; one from before itemised bills becomes one line.
InvoiceBill billOf(InvoiceModel invoice) {
  final bill = invoice.bill;
  if (bill.items.isNotEmpty) return bill;
  return InvoiceBill(
    items: [
      InvoiceBillItem(
        name: invoice.service.isNotEmpty
            ? invoice.service
            : 'Medical Consultation',
        ratePaise: toPaise(invoice.amount),
      ),
    ],
    templateId: bill.templateId,
    signedByUid: bill.signedByUid,
  );
}

/// What is still owed on [invoice].
int balancePaise(InvoiceModel invoice) {
  final due = InvoiceTotals.of(billOf(invoice)).grand - receivedPaise(invoice);
  return due > 0 ? due : 0;
}

/// Pass [id] for money that may be recorded more than once (an online
/// payment): the entry is written only if that id is new.
Future<void> recordInvoiceIncome(
  InvoiceModel invoice, {
  required int paise,
  PaymentMode? mode,
  String? id,
  DateTime? date,
}) async {
  if (paise <= 0) return;
  final revenue = RevenueRepository();
  if (id != null && await revenue.hasRevenueEntry(id)) return;
  final now = DateTime.now();
  final number = invoice.invoiceNumber.isNotEmpty
      ? invoice.invoiceNumber
      : invoice.id;
  await revenue.createRevenueEntry(
    RevenueEntry(
      id: id ?? '',
      date: date ?? now,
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

/// What the payment gateway kept from money paid on [invoice]: an expense from
/// the same account the income went to. Written once per [id].
Future<void> recordGatewayFee(
  InvoiceModel invoice, {
  required int paise,
  required PaymentMode mode,
  required String id,
  DateTime? date,
}) async {
  if (paise <= 0) return;
  final revenue = RevenueRepository();
  if (await revenue.hasRevenueEntry(id)) return;
  final now = DateTime.now();
  final number = invoice.invoiceNumber.isNotEmpty
      ? invoice.invoiceNumber
      : invoice.id;
  await revenue.createRevenueEntry(
    RevenueEntry(
      id: id,
      date: date ?? now,
      description: 'Razorpay fee · Invoice $number',
      amount: paise / 100.0,
      type: RevenueType.miscellaneous,
      kind: TransactionKind.expense,
      category: ExpenseCategory.other.value,
      payer: 'Razorpay',
      paymentMode: mode.value,
      attendingDoctorUid: invoice.attendingDoctorUid,
      createdByUid: FirebaseAuth.instance.currentUser?.uid ?? '',
      createdAt: now,
      updatedAt: now,
    ),
  );
}

/// Settles whatever is left on [invoice], paid by [mode]. The income goes in
/// first, under an id fixed by what is being settled: if marking the bill paid
/// then fails, the bill stays unpaid and trying again adds no second entry.
Future<void> markInvoicePaid(
  InvoiceModel invoice,
  PaymentMode mode,
  InvoiceRepository repo,
) async {
  final bill = billOf(invoice);
  final total = InvoiceTotals.of(bill).grand;
  final due = total - receivedPaise(invoice);
  await recordInvoiceIncome(
    invoice,
    paise: due,
    mode: mode,
    id: 'inv_${invoice.id}_${total}_$due',
  );
  await repo.updateBilledInvoice(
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
}
