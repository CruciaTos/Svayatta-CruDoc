import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/scribe/domain/session_note_sections.dart';

/// Sends [data]'s PDF to its patient on WhatsApp: the share sheet with the
/// file on phones; elsewhere the file is saved and the patient's chat opened.
/// Returns what to tell the doctor, or null when nothing needs saying.
Future<String?> shareDocumentOnWhatsApp(
  PdfMedicalDocumentData data,
  Uint8List bytes,
  String summary,
) async {
  final phone = WhatsAppTemplateService.normalizePhone(data.patient.phone);
  if (phone == null) {
    return 'Add a mobile number for this patient to send on WhatsApp.';
  }
  try {
    if (!kIsWeb && (io.Platform.isAndroid || io.Platform.isIOS)) {
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              bytes,
              mimeType: 'application/pdf',
              name: data.fileName,
            ),
          ],
          text: summary,
        ),
      );
      return result.status == ShareResultStatus.unavailable
          ? "Couldn't open WhatsApp."
          : null;
    }
    if (kIsWeb) {
      // No folders on the web: the browser downloads the PDF instead.
      await Printing.sharePdf(bytes: bytes, filename: data.fileName);
    } else {
      final dir =
          await getDownloadsDirectory() ?? await getTemporaryDirectory();
      await io.File('${dir.path}/${data.fileName}').writeAsBytes(bytes);
    }
    final opened = await launchUrl(
      Uri.parse('https://wa.me/$phone?text=${Uri.encodeComponent(summary)}'),
      mode: LaunchMode.externalApplication,
    );
    return opened
        ? 'PDF saved to Downloads — attach it in WhatsApp'
        : "Couldn't open WhatsApp.";
  } catch (e) {
    debugPrint('[WhatsApp share] $e');
    return "Couldn't open WhatsApp.";
  }
}

/// The message sent along with a document's PDF.
String documentWhatsAppSummary(
  PdfMedicalDocumentData data, {
  String clinic = '',
  String docName = '',
  String clinicPhone = '',
}) {
  final title = data.type.title;
  final num = data.documentNumber;
  final date = formatDocDate(data.documentDate);
  final pName = data.patient.fullName;

  final b = StringBuffer();
  if (clinic.isNotEmpty) b.writeln('*$clinic*');
  b.writeln('*$title*');
  b.writeln();
  b.writeln('Patient: $pName');
  if (num.isNotEmpty) b.writeln('No: $num');
  b.writeln('Date: $date');
  if (docName.isNotEmpty) b.writeln('Doctor: $docName');

  if (data is PdfPrescriptionDocumentData) {
    final lines = <String>[
      for (final m in data.medications)
        if (m.drugName.trim().isNotEmpty)
          '• ${[
            for (final part in [m.drugName, m.dosage, m.frequency, m.duration, m.instructions])
              if (part.trim().isNotEmpty) part.trim(),
          ].join(', ')}',
    ];
    if (lines.isNotEmpty) {
      b.writeln();
      b.writeln('*Medicines*');
      lines.forEach(b.writeln);
    }
    final advice = data.advice.trim();
    if (advice.isNotEmpty) {
      b.writeln();
      b.writeln('*Advice*');
      b.writeln(advice);
    }
    final followUp = data.followUp.trim();
    if (followUp.isNotEmpty) {
      final when = FollowUpDate.parse(followUp, data.documentDate);
      b.writeln();
      b.writeln(
        'Next visit: ${when == null ? followUp : DateFormat('EEE d MMM').format(when)}',
      );
    }
  }
  if (data is PdfInvoiceDocumentData) {
    b.writeln();
    b.writeln('Total: ${formatPaise(toPaise(data.totals.grandTotal))}');
    b.writeln('Paid: ${formatPaise(toPaise(data.totals.paidAmount))}');
    if (data.totals.balanceDue > 0) {
      b.writeln('Balance due: ${formatPaise(toPaise(data.totals.balanceDue))}');
    }
  }

  if (clinicPhone.isNotEmpty) {
    b.writeln();
    b.writeln('Contact: $clinicPhone');
  }
  return b.toString().trim();
}
