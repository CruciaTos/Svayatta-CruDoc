/// Handing a bill to the patient as a PDF receipt, the moment the money
/// lands — the way a payment app offers its receipt once a payment is done.
library;

import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/core/pdf/services/generated_document_sync.dart';
import 'package:doctor_management_app/core/pdf/services/medical_pdf_service.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_income.dart';
import 'package:doctor_management_app/features/revenue/data/invoice_pdf_mapper.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';

/// The few lines that travel beside the PDF, so the message reads as a
/// receipt even where the attachment is not shown.
String invoiceReceiptMessage(InvoiceModel invoice, {String clinic = ''}) {
  final number = invoice.invoiceNumber.trim().isNotEmpty
      ? invoice.invoiceNumber.trim()
      : invoice.id;
  final received = receivedPaise(invoice);
  final due = balancePaise(invoice);
  final from = clinic.trim().isNotEmpty ? ' from ${clinic.trim()}' : '';
  return [
    'Receipt$from',
    'Invoice $number · ${formatDocDate(invoice.date)}',
    if (received > 0) '${DashFormat.rupees(received / 100.0)} received',
    if (due > 0) '${DashFormat.rupees(due / 100.0)} still due',
  ].join('\n');
}

/// Renders the bill at [invoiceId] and opens the phone's share sheet with it
/// (on a PC, the system's PDF share). Returns null once handed over, or what
/// to tell the desk when it could not be.
///
/// The bill is read again first, so a payment taken a moment ago is already
/// on the receipt the patient gets.
Future<String?> shareInvoiceReceipt(
  String invoiceId, {
  String clinic = '',
}) async {
  try {
    final invoice = await InvoiceRepository().getInvoice(invoiceId);
    if (invoice == null) return "Couldn't open the bill.";

    // The patient's own details only fill the header; a bill without them
    // is still worth sharing.
    Patient? patient;
    final patientId = invoice.patientId;
    if (patientId != null && patientId.isNotEmpty) {
      try {
        patient = await PatientRepository().getPatient(patientId);
      } catch (e) {
        debugPrint('receipt patient lookup failed: $e');
      }
    }

    final data = invoicePdfData(invoice, patient: patient);
    final rendered = await const MedicalPdfService().render(data);
    final text = invoiceReceiptMessage(invoice, clinic: clinic);

    if (!kIsWeb && (io.Platform.isAndroid || io.Platform.isIOS)) {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              rendered.bytes,
              mimeType: 'application/pdf',
              name: data.fileName,
            ),
          ],
          text: text,
          subject: text.split('\n').take(2).join(' · '),
        ),
      );
    } else {
      await Printing.sharePdf(bytes: rendered.bytes, filename: data.fileName);
    }

    unawaited(GeneratedDocumentSync.enqueue(data: data, bytes: rendered.bytes));
    return null;
  } catch (e) {
    debugPrint('invoice receipt share failed: $e');
    return "Couldn't share the receipt.";
  }
}
