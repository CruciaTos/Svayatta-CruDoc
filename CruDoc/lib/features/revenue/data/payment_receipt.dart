/// The receipt for money just collected, built from the payment itself.
///
/// The session collect flow records a revenue entry and marks visits paid;
/// it never writes an invoice document. So there is no invoice to hand the
/// patient. This builds the same "Medical Invoice / Receipt" PDF straight
/// from what was collected, and shares it.
library;

import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';

import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/pdf/services/medical_pdf_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

/// One line on the receipt: what was paid for, and how much.
class PaymentReceiptLine {
  const PaymentReceiptLine({required this.description, required this.amount});

  final String description;
  final double amount;
}

/// Everything needed to put a receipt in the patient's hands.
class PaymentReceipt {
  const PaymentReceipt({
    required this.reference,
    required this.patientName,
    required this.amount,
    required this.mode,
    required this.collectedAt,
    required this.lines,
    this.patient,
    this.note,
    this.bankReference,
  });

  /// The id of the record this money was written to, so the paper and the
  /// ledger point at each other. Never invented.
  final String reference;
  final String patientName;
  final double amount;
  final PaymentMode mode;
  final DateTime collectedAt;
  final List<PaymentReceiptLine> lines;
  final Patient? patient;
  final String? note;
  final String? bankReference;
}

/// The message that travels with the file.
String paymentReceiptMessage(PaymentReceipt r, {String? clinic}) {
  final rupees = r.amount.toStringAsFixed(2);
  return [
    if (clinic != null && clinic.trim().isNotEmpty) clinic.trim(),
    'Receipt for \u20B9$rupees received with thanks.',
    'Paid by ${r.mode.label}.',
    if (r.bankReference case final ref? when ref.trim().isNotEmpty)
      'Ref $ref.',
  ].join('\n');
}

/// Builds the receipt PDF data. Kept apart from sharing so it can be
/// previewed or printed by the same route later.
PdfInvoiceDocumentData paymentReceiptPdfData(PaymentReceipt r) {
  final patient = r.patient;
  String? ageGender;
  if (patient != null) {
    final g = patient.gender.trim();
    ageGender = [
      if (patient.age != null) '${patient.age} Y',
      if (g.isNotEmpty) g,
    ].join(' / ');
  }

  final items = [
    for (final line in r.lines)
      PdfInvoiceLineItem(
        description: line.description,
        quantity: 1,
        unitPrice: line.amount,
        taxPercent: 0,
        taxPaise: 0,
      ),
  ];

  // The money is already in hand, so the receipt is settled in full.
  final totals = PdfMoneyTotals(
    subtotal: r.amount,
    discountAmount: 0,
    taxPercent: 0,
    taxAmount: 0,
    grandTotal: r.amount,
    paidAmount: r.amount,
    balanceDue: 0,
    paymentMode: r.mode.value,
    roundOff: 0,
  );

  return PdfInvoiceDocumentData(
    patient: PdfPatientSnapshot(
      fullName: r.patientName.isNotEmpty
          ? r.patientName
          : (patient?.fullName ?? 'Patient'),
      phone: patient?.phone,
      email: patient?.email,
      ageGender: ageGender,
      patientId: patient?.id,
    ),
    documentNumber: r.reference,
    documentDate: r.collectedAt,
    items: items,
    totals: totals,
    notes: [
      if (r.note case final n? when n.trim().isNotEmpty) n.trim(),
      if (r.bankReference case final ref? when ref.trim().isNotEmpty)
        'Bank reference $ref',
    ].join('\n'),
  );
}

/// Why a receipt did not reach the patient, when nothing went wrong.
/// Why one channel did not carry the receipt.
enum ReceiptSkip {
  /// Nothing on file to send to: no number, or no address.
  noContact,

  /// The patient replied STOP to the shared number.
  optedOut,

  /// The clinic has not connected this channel yet.
  notConnected,

  /// It was tried and refused.
  failed,
}

ReceiptSkip? _skipFrom(Object? reason) => switch (reason) {
  'no_contact' || 'no_phone' => ReceiptSkip.noContact,
  'opted_out' => ReceiptSkip.optedOut,
  'not_connected' => ReceiptSkip.notConnected,
  'failed' => ReceiptSkip.failed,
  _ => null,
};

/// What happened on one channel.
class ReceiptChannelResult {
  const ReceiptChannelResult({this.sent = false, this.skip});

  factory ReceiptChannelResult.fromMap(Object? raw) {
    if (raw is! Map) return const ReceiptChannelResult();
    return ReceiptChannelResult(
      sent: raw['sent'] == true,
      skip: _skipFrom(raw['reason']),
    );
  }

  final bool sent;
  final ReceiptSkip? skip;
}

/// What came of trying to send the receipt to the patient.
/// What happened across both channels.
///
/// The receipt goes to WhatsApp and email together, so one of these can
/// report a send and a refusal at the same time: a patient with an address
/// but no number gets it by email alone, and that counts as sent.
class ReceiptSendResult {
  const ReceiptSendResult({
    this.whatsapp = const ReceiptChannelResult(),
    this.email = const ReceiptChannelResult(),
  });

  factory ReceiptSendResult.fromMap(Object? raw) {
    if (raw is! Map) return const ReceiptSendResult();
    // Older builds of the function answered with a single `skipped`. Read
    // it so an app newer than the deployed function still tells the truth.
    if (raw['whatsapp'] == null && raw['email'] == null) {
      final skip = _skipFrom(raw['skipped']);
      final ok = skip == null;
      return ReceiptSendResult(
        whatsapp: ReceiptChannelResult(sent: ok, skip: skip),
      );
    }
    return ReceiptSendResult(
      whatsapp: ReceiptChannelResult.fromMap(raw['whatsapp']),
      email: ReceiptChannelResult.fromMap(raw['email']),
    );
  }

  final ReceiptChannelResult whatsapp;
  final ReceiptChannelResult email;

  /// True when the receipt reached the patient at least one way.
  bool get sent => whatsapp.sent || email.sent;

  /// "WhatsApp and email", "WhatsApp", "email" — or null when nothing went.
  String? get channels {
    if (whatsapp.sent && email.sent) return 'WhatsApp and email';
    if (whatsapp.sent) return 'WhatsApp';
    if (email.sent) return 'email';
    return null;
  }

  /// The single reason to show when nothing went at all.
  ReceiptSkip? get skip {
    if (sent) return null;
    if (whatsapp.skip == ReceiptSkip.optedOut) return ReceiptSkip.optedOut;
    return whatsapp.skip ?? email.skip ?? ReceiptSkip.noContact;
  }
}

/// Sends the receipt to the patient's own WhatsApp.
///
/// The PDF is rendered here, from the clinic's letterhead and template, and
/// handed to the server base64 encoded. Rendering it again on the server
/// would be a second implementation of the same document, free to drift
/// from the one the doctor just looked at.
///
/// Throws [CallableException] when WhatsApp refuses; the caller decides
/// whether to fall back to the share sheet.
Future<ReceiptSendResult> sendPaymentReceiptToPatient(
  PaymentReceipt receipt, {
  required String clinicName,
}) async {
  final patientId = receipt.patient?.id;
  if (patientId == null || patientId.isEmpty) {
    return const ReceiptSendResult();
  }

  final data = paymentReceiptPdfData(receipt);
  final rendered = await MedicalPdfService().render(data);

  final result = await CallableClient().call(
    'sendPaymentReceipt',
    {
      'patientId': patientId,
      'fileName': data.fileName,
      'amount': '\u20B9${receipt.amount.toStringAsFixed(2)}',
      'clinicName': clinicName,
      'invoice': receipt.reference,
      'pdfBase64': base64Encode(rendered.bytes),
    },
    // Two sends, one of which uploads the PDF to Meta before it can start.
    timeout: const Duration(seconds: 120),
  );

  return ReceiptSendResult.fromMap(result);
}

/// Renders the receipt and opens the share sheet. Throws if the PDF cannot
/// be built, so the caller can say so rather than fail silently.
Future<void> sharePaymentReceipt(
  PaymentReceipt receipt, {
  String? clinic,
}) async {
  final data = paymentReceiptPdfData(receipt);
  final rendered = await MedicalPdfService().render(data);
  final text = paymentReceiptMessage(receipt, clinic: clinic);

  if (!kIsWeb && (io.Platform.isAndroid || io.Platform.isIOS)) {
    // XFile.fromData ignores its `name` off the web, which would hand the
    // patient a temp file with a generated name. Write it out ourselves so
    // the receipt's reference stays on the file they receive.
    final dir = await getTemporaryDirectory();
    final file = io.File('${dir.path}/${data.fileName}');
    await file.writeAsBytes(rendered.bytes);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        text: text,
        subject: text.split('\n').first,
      ),
    );
    return;
  }
  await Printing.sharePdf(bytes: rendered.bytes, filename: data.fileName);
}
