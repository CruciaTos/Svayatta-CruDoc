import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show Color, FontWeight;
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/core/pdf/render/script_image.dart';
import 'package:doctor_management_app/core/pdf/templates/doc_template.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_page.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_pictures.dart';

/// Who the report is from.
class ReportSender {
  const ReportSender({
    this.clinic = '',
    this.address = '',
    this.phone = '',
    this.doctor = '',
    this.logo,
    this.style = const DocStyle(),
  });

  final String clinic;
  final String address;
  final String phone;
  final String doctor;
  final Uint8List? logo;

  /// The colours of the clinic's own documents.
  final DocStyle style;
}

const _margin = 36.0;
final _width = PdfPageFormat.a4.width - _margin * 2;
const _pad = 12.0;
const _picture = 74.0;
const _radius = 16.0;

/// The patient's copy, one A4 page or as many as it takes.
///
/// Hindi and Marathi are drawn as pictures of text: the PDF library cannot
/// join their letters correctly.
Future<Uint8List> buildPatientReportPdf({
  required ReportPage page,
  required String patientName,
  required DateTime date,
  ReportSender sender = const ReportSender(),
}) async {
  final fonts = await PdfFonts.load();
  final w = page.words;
  final ink = Color(sender.style.resolve('text'));
  final grey = Color(sender.style.resolve('muted'));
  final line = PdfColor.fromInt(sender.style.resolve('border'));

  Future<pw.Widget> text(
    String raw, {
    double size = 10,
    bool bold = false,
    Color? color,
    required double width,
  }) async {
    final s = pdfSafe(raw);
    final tint = color ?? ink;
    if (needsScriptFallback(s)) {
      final img = await rasterizeScript(
        s,
        maxWidthPt: width,
        fontSize: size,
        weight: bold ? FontWeight.w700 : null,
        color: tint,
        lineHeight: 1.35,
        // The page's own font for the figures and Latin words in between.
        fontFamily: 'Geist',
      );
      if (img != null) {
        return pw.Image(
          pw.MemoryImage(img.png),
          width: img.widthPt,
          height: img.heightPt,
          alignment: pw.Alignment.topLeft,
        );
      }
    }
    return tabularText(
      s,
      pw.TextStyle(
        fontSize: size,
        font: bold ? fonts.bold : fonts.regular,
        color: PdfColor.fromInt(tint.toARGB32()),
        lineSpacing: 2,
      ),
    );
  }

  Future<pw.Widget> card(ReportCard c) async {
    final picture = await _toothPicture(c);
    final inner = _width - _pad * 2 - (picture == null ? 0 : _picture + _pad);
    final parts = <pw.Widget>[
      await text(c.title, size: 12.5, bold: true, width: inner),
    ];
    Future<void> part(String label, String body) async {
      if (body.trim().isEmpty) return;
      parts
        ..add(pw.SizedBox(height: 7))
        ..add(await text(label, size: 8.5, color: grey, width: inner))
        ..add(pw.SizedBox(height: 1))
        ..add(await text(body, width: inner));
    }

    await part(w.found, c.text.found);
    await part(w.suggest, c.text.suggest);
    await part(w.wait, c.text.wait);
    if (c.costs.isNotEmpty) {
      parts
        ..add(pw.SizedBox(height: 7))
        ..add(await text(w.cost, size: 8.5, color: grey, width: inner));
      for (final cost in c.costs) {
        final amount = cost.amount;
        parts.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 1),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(child: await text(cost.name, width: inner - 110)),
                pw.SizedBox(width: 10),
                await text(
                  amount ?? w.countedAbove,
                  bold: amount != null,
                  color: amount == null ? grey : ink,
                  width: 100,
                ),
              ],
            ),
          ),
        );
      }
    }
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      padding: const pw.EdgeInsets.all(_pad),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: line, width: 0.8),
        borderRadius: pw.BorderRadius.circular(_radius),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (picture != null) ...[
            pw.SizedBox(
              width: _picture,
              height: _picture,
              child: pw.ClipRRect(
                horizontalRadius: _radius - _pad,
                verticalRadius: _radius - _pad,
                child: pw.Image(pw.MemoryImage(picture)),
              ),
            ),
            pw.SizedBox(width: _pad),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: parts,
            ),
          ),
        ],
      ),
    );
  }

  final headWidth = _width - (sender.logo == null ? 0 : 60);
  final contact = [
    sender.address.replaceAll('\n', ', '),
    sender.phone,
  ].where((s) => s.trim().isNotEmpty).join('  ·  ');
  final by = [
    patientName,
    DateFormat('dd/MM/yyyy').format(date),
    sender.doctor,
  ].where((s) => s.trim().isNotEmpty).join('  ·  ');

  final body = <pw.Widget>[
    if (sender.clinic.trim().isNotEmpty || sender.logo != null) ...[
      pw.Row(
        children: [
          if (sender.logo != null) ...[
            pw.SizedBox(
              width: 48,
              height: 48,
              child: pw.Image(pw.MemoryImage(sender.logo!)),
            ),
            pw.SizedBox(width: 12),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (sender.clinic.trim().isNotEmpty)
                  await text(
                    sender.clinic,
                    size: 13,
                    bold: true,
                    width: headWidth,
                  ),
                if (contact.isNotEmpty)
                  await text(contact, size: 9, color: grey, width: headWidth),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Divider(color: line, height: 1),
      pw.SizedBox(height: 14),
    ],
    await text(w.heading, size: 20, bold: true, width: _width),
    pw.SizedBox(height: 3),
    await text(by, color: grey, width: _width),
    pw.SizedBox(height: 14),
    for (final c in page.cards) await card(c),
    if (page.total != null)
      pw.Padding(
        padding: const pw.EdgeInsets.fromLTRB(_pad, 4, _pad, 4),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            await text(w.total, size: 12, bold: true, width: _width - 140),
            await text(page.total!, size: 12, bold: true, width: 120),
          ],
        ),
      ),
    if (page.unpriced)
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: _pad),
        child: await text(
          w.unpriced,
          size: 9,
          color: grey,
          width: _width - _pad * 2,
        ),
      ),
    if (page.note.isNotEmpty) ...[
      pw.SizedBox(height: 10),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: _pad),
        child: await text(
          w.note,
          size: 8.5,
          color: grey,
          width: _width - _pad * 2,
        ),
      ),
      pw.SizedBox(height: 1),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: _pad),
        child: await text(page.note, width: _width - _pad * 2),
      ),
    ],
    pw.SizedBox(height: 14),
    await text(w.footer, size: 8.5, color: grey, width: _width),
  ];

  final doc = pw.Document(theme: fonts.theme());
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(_margin),
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      footer: (context) => context.pagesCount < 2
          ? pw.SizedBox()
          : pw.Align(
              alignment: pw.Alignment.centerRight,
              child: tabularText(
                '${context.pageNumber} / ${context.pagesCount}',
                pw.TextStyle(
                  fontSize: 8,
                  color: PdfColor.fromInt(grey.toARGB32()),
                ),
              ),
            ),
      build: (_) => body,
    ),
  );
  return doc.save();
}

/// The chart's own picture of the tooth as a PNG, the right way round for its
/// side; null when there is none.
Future<Uint8List?> _toothPicture(ReportCard c) async {
  final tooth = c.tooth;
  if (tooth == null) return null;
  try {
    final spec = ToothSpec.of(tooth);
    final data = await rootBundle.load(
      ToothPictures.card(spec, condition: c.condition, treatment: c.treatment),
    );
    final codec = await ui.instantiateImageCodec(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      targetWidth: 300,
    );
    final img = (await codec.getNextFrame()).image;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    if (ToothPictures.source(spec).$2) {
      canvas
        ..translate(img.width.toDouble(), 0)
        ..scale(-1, 1);
    }
    canvas.drawImage(img, ui.Offset.zero, ui.Paint());
    final out = await recorder.endRecording().toImage(img.width, img.height);
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}
