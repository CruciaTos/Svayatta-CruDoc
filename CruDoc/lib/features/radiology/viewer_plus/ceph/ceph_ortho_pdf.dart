import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/templates/pdf_template_theme.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_front_analysis.dart';

/// Everything printed in the orthodontic PDF report. Empty lists/strings
/// are omitted automatically so undone work never leaves blank placeholders.
class OrthoPdfData {
  const OrthoPdfData({
    required this.study,
    required this.letterhead,
    this.pictures = const [],
    this.lateralTables = const [],
    this.frontSymmetry = const [],
    this.pennWidth,
    this.remarks = '',
    this.coverageNote = '',
    this.checked = false,
    this.checkedBy = '',
    this.checkedAt,
    this.blackWhite = false,
  });

  final RadStudy study;
  final RadLetterhead letterhead;

  /// Ceph / ortho / TMJ pictures with tracing burnt in where present.
  final List<({String caption, Uint8List png})> pictures;

  /// Lateral ceph analyses (including overjet & overbite when measured).
  final List<RadCephTable> lateralTables;

  /// Front ceph symmetry rows (only ready rows are printed).
  final List<FrontSymmetryRow> frontSymmetry;

  /// Penn CBCT jaw width measurements (numbers only).
  final PennJawWidthResult? pennWidth;

  /// The dentist's own remarks.
  final String remarks;

  /// Plain notice if made from a partial 3D scan.
  final String coverageNote;

  /// Must be true (dentist checked the report) before sending.
  final bool checked;
  final String checkedBy;
  final DateTime? checkedAt;
  final bool blackWhite;
}

const _amberText = PdfColor.fromInt(0xFF92400E);
const _amberFill = PdfColor.fromInt(0xFFFEF3C7);
const _black = PdfColor.fromInt(0xFF000000);

PdfTemplateTheme orthoPdfTheme(bool blackWhite) => blackWhite
    ? const PdfTemplateTheme(
        name: 'Clean Letterhead - Black and white',
        accentColor: _black,
        secondaryAccentColor: PdfColor.fromInt(0xFF666666),
        darkTextColor: _black,
        bodyTextColor: PdfColor.fromInt(0xFF222222),
        mutedTextColor: PdfColor.fromInt(0xFF555555),
        borderColor: PdfColor.fromInt(0xFFDDDDDD),
        softBackgroundColor: PdfColor.fromInt(0xFFF5F5F5),
      )
    : const CleanLetterheadPdfTheme().forDocument(
        PdfMedicalDocumentType.report,
      );

Future<pw.ThemeData> orthoPdfFonts() async {
  try {
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Geist/Geist-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Geist/Geist-SemiBold.ttf'),
    );
    return pw.ThemeData.withFont(base: regular, bold: bold);
  } catch (_) {
    return pw.ThemeData.withFont(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
    );
  }
}

/// Builds the orthodontic PDF report in A4 letterhead style, omitting
/// whatever was not done.
Future<Uint8List> buildOrthoReportPdf(OrthoPdfData d) async {
  final theme = orthoPdfTheme(d.blackWhite);
  final doc = pw.Document(
    title: 'Orthodontic report',
    author: d.letterhead.doctorName,
    creator: 'CruDoc',
    subject: 'Orthodontic report - ${d.study.patientName}',
  );
  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 34),
        theme: await orthoPdfFonts(),
      ),
      header: (ctx) => ctx.pageNumber == 1
          ? orthoPdfLetterhead(d, theme)
          : _slimHeader(d, theme),
      footer: (ctx) => _footer(ctx, theme),
      build: (_) => _body(d, theme),
    ),
  );
  return doc.save();
}

pw.Widget orthoPdfLetterhead(
  OrthoPdfData d,
  PdfTemplateTheme t, {
  String label = 'ORTHO REPORT',
  bool accession = true,
}) {
  final l = d.letterhead;
  final contact = [
    l.address,
    l.phone,
    l.email,
  ].where((s) => s.isNotEmpty).join('  ·  ');
  final doctor = [
    l.doctorName,
    l.qualification,
  ].where((s) => s.isNotEmpty).join(', ');
  final reportDate = d.checkedAt ?? d.study.updatedAt;
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (l.clinicName.isNotEmpty)
                  pw.Text(
                    l.clinicName,
                    style: pw.TextStyle(
                      color: t.darkTextColor,
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                if (doctor.isNotEmpty) ...[
                  pw.SizedBox(height: 4),
                  pw.Text(
                    doctor,
                    style: pw.TextStyle(
                      color: t.bodyTextColor,
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
                pw.SizedBox(height: 2),
                pw.Text(
                  [
                    'Orthodontic Imaging',
                    if (l.regNo.isNotEmpty) 'Reg. No. ${l.regNo}',
                  ].join('  ·  '),
                  style: t.mutedStyle,
                ),
                if (contact.isNotEmpty) ...[
                  pw.SizedBox(height: 2),
                  pw.Text(contact, style: t.mutedStyle),
                ],
              ],
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Container(
            width: 150,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: t.softBackgroundColor,
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: t.borderColor),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  label,
                  style: pw.TextStyle(
                    color: t.accentColor,
                    fontSize: 8,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 5),
                if (accession && d.study.accession.isNotEmpty)
                  _meta(t, 'Accession', d.study.accession),
                _meta(t, 'Date', RadFormat.date(reportDate)),
                _meta(t, 'Status', d.checked ? 'Checked' : 'Draft'),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Container(
        height: 2.2,
        decoration: pw.BoxDecoration(
          gradient: pw.LinearGradient(
            colors: [t.accentColor, t.secondaryAccentColor],
          ),
        ),
      ),
      pw.SizedBox(height: 16),
    ],
  );
}

pw.Widget _meta(PdfTemplateTheme t, String label, String value) => pw.Padding(
  padding: const pw.EdgeInsets.only(bottom: 3),
  child: pw.Row(
    children: [
      pw.Text(label, style: t.mutedStyle),
      pw.SizedBox(width: 5),
      pw.Expanded(
        child: pw.Text(
          value,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            color: t.darkTextColor,
            fontSize: 8.5,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ),
    ],
  ),
);

pw.Widget _slimHeader(OrthoPdfData d, PdfTemplateTheme t) => pw.Column(
  children: [
    pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(
            '${d.study.patientName} · ${RadFormat.date(d.study.studyDate)}',
            style: t.mutedStyle,
          ),
        ),
        pw.Text('Orthodontic report', style: t.mutedStyle),
      ],
    ),
    pw.Divider(color: t.borderColor, height: 14),
  ],
);

pw.Widget _footer(pw.Context ctx, PdfTemplateTheme t) {
  final small = pw.TextStyle(color: t.mutedTextColor, fontSize: 7.5);
  return pw.Column(
    children: [
      pw.Divider(color: t.borderColor, height: 12),
      pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              'Orthodontic measurements should be read with the clinical examination. '
              'Made with CruDoc.',
              style: small,
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: small),
        ],
      ),
    ],
  );
}

pw.Widget orthoPdfHeading(PdfTemplateTheme t, String title) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      pw.Container(width: 3.5, height: 12, color: t.accentColor),
      pw.SizedBox(width: 7),
      pw.Text(title, style: t.sectionTitleStyle),
    ],
  ),
);

pw.Widget _banner(
  String text,
  PdfColor fg,
  PdfColor bg, {
  bool blackWhite = false,
}) => pw.Container(
  margin: const pw.EdgeInsets.only(top: 8),
  padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
  decoration: pw.BoxDecoration(
    color: blackWhite ? null : bg,
    border: blackWhite ? pw.Border.all(color: _black, width: 1.2) : null,
    borderRadius: pw.BorderRadius.circular(6),
  ),
  child: pw.Text(
    text,
    style: pw.TextStyle(
      color: blackWhite ? _black : fg,
      fontSize: 9,
      fontWeight: pw.FontWeight.bold,
    ),
  ),
);

pw.Widget _table(
  PdfTemplateTheme t,
  List<String> header,
  List<List<String>> rows, {
  Map<int, pw.TableColumnWidth>? widths,
  Set<int> amberRows = const {},
  int amberColumn = -1,
}) {
  final head = pw.TextStyle(
    color: t.mutedTextColor,
    fontSize: 8,
    fontWeight: pw.FontWeight.bold,
  );
  return pw.Table(
    columnWidths: widths,
    border: pw.TableBorder(
      horizontalInside: pw.BorderSide(color: t.borderColor, width: 0.6),
    ),
    children: [
      pw.TableRow(
        decoration: pw.BoxDecoration(color: t.softBackgroundColor),
        children: [
          for (final h in header)
            pw.Padding(
              padding: const pw.EdgeInsets.all(5),
              child: pw.Text(h, style: head),
            ),
        ],
      ),
      for (var i = 0; i < rows.length; i++)
        pw.TableRow(
          children: [
            for (var j = 0; j < rows[i].length; j++)
              pw.Padding(
                padding: const pw.EdgeInsets.all(5),
                child: pw.Text(
                  rows[i][j],
                  style: amberRows.contains(i) && j == amberColumn
                      ? t.bodyStyle.copyWith(
                          color: t.accentColor == _black ? _black : _amberText,
                          fontWeight: pw.FontWeight.bold,
                        )
                      : t.bodyStyle,
                ),
              ),
          ],
        ),
    ],
  );
}

List<pw.Widget> _body(OrthoPdfData d, PdfTemplateTheme t) {
  final s = d.study;
  final now = DateTime.now();
  final out = <pw.Widget>[];

  out.add(pw.Text('Orthodontic report', style: t.titleStyle));
  if (!d.checked) {
    out.add(
      _banner(
        'DRAFT: not checked by the dentist yet. Check before sending.',
        _amberText,
        _amberFill,
        blackWhite: d.blackWhite,
      ),
    );
  }
  if (d.coverageNote.trim().isNotEmpty) {
    out.add(
      _banner(
        d.coverageNote.trim(),
        _amberText,
        _amberFill,
        blackWhite: d.blackWhite,
      ),
    );
  }

  final facts = <(String, String)>[
    ('Patient', s.patientName),
    ('Age / sex', RadFormat.patientLine(s, now)),
    ('Patient ID', s.patientExternalId),
    ('Study date', RadFormat.date(s.studyDate)),
    (
      'Source',
      s.extras['madeFrom3dScan'] == true ? 'Made from a 3D scan' : s.modality.label,
    ),
  ].where((f) => f.$2.trim().isNotEmpty).toList();

  out.add(pw.SizedBox(height: 12));
  out.add(
    pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: t.softBackgroundColor,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: t.borderColor),
      ),
      child: pw.Wrap(
        spacing: 16,
        runSpacing: 8,
        children: [
          for (final (label, value) in facts)
            pw.SizedBox(
              width: 150,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(label, style: t.mutedStyle),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    value,
                    style: t.bodyStyle.copyWith(color: t.darkTextColor),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  // Pictures (2 per row, a wide sheet of slices on its own; omitted if empty).
  if (d.pictures.isNotEmpty) {
    out.add(orthoPdfHeading(t, 'Pictures'));
    const gap = 12.0;
    final full = PdfPageFormat.a4.width - 72;
    final half = (full - gap) / 2;
    pw.Widget cell(String caption, pw.ImageProvider image, double w, double h) =>
        pw.SizedBox(
          width: w,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                height: h,
                color: _black,
                alignment: pw.Alignment.center,
                child: pw.Image(image, fit: pw.BoxFit.contain),
              ),
              if (caption.trim().isNotEmpty) ...[
                pw.SizedBox(height: 3),
                pw.Text(caption.trim(), style: t.mutedStyle),
              ],
            ],
          ),
        );
    var row = <pw.Widget>[];
    void flush() {
      if (row.isEmpty) return;
      out.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: row,
          ),
        ),
      );
      row = <pw.Widget>[];
    }

    for (final picture in d.pictures) {
      final image = pw.MemoryImage(picture.png);
      final aspect = (image.width ?? 1) / (image.height ?? 1);
      if (aspect > 1.3) {
        flush();
        final h = full / aspect;
        row.add(cell(picture.caption, image, full, h > 270 ? 270 : h));
        flush();
      } else {
        if (row.isNotEmpty) row.add(pw.SizedBox(width: gap));
        row.add(cell(picture.caption, image, half, half * 0.85));
        if (row.length == 3) flush();
      }
    }
    flush();
  }

  // Lateral cephalometric tables (omitted if none traced).
  for (final table in d.lateralTables) {
    out
      ..add(
        orthoPdfHeading(
          t,
          table.analysis.isEmpty
              ? 'Cephalometric measurements'
              : 'Cephalometric measurements · ${table.analysis}',
        ),
      )
      ..add(
        _table(
          t,
          const ['Measure', 'Value', 'Norm'],
          [
            for (final row in table.rows)
              [row.name, row.value, row.norm.isEmpty ? '-' : row.norm],
          ],
          widths: const {
            0: pw.FlexColumnWidth(3),
            1: pw.FlexColumnWidth(1.4),
            2: pw.FlexColumnWidth(1.4),
          },
          amberRows: {
            for (var i = 0; i < table.rows.length; i++)
              if (table.rows[i].deviates) i,
          },
          amberColumn: 1,
        ),
      );
  }

  // Front symmetry table (omitted if no pairs completed).
  final readySym = d.frontSymmetry.where((r) => r.ready).toList();
  if (readySym.isNotEmpty) {
    out
      ..add(orthoPdfHeading(t, 'Front symmetry (distance to midline)'))
      ..add(
        _table(
          t,
          const ['Landmark pair', 'Right', 'Left', 'Difference'],
          [
            for (final r in readySym)
              [
                r.label,
                '${r.rightMm!.toStringAsFixed(1)} mm',
                '${r.leftMm!.toStringAsFixed(1)} mm',
                '${r.diffMm!.toStringAsFixed(1)} mm',
              ],
          ],
          widths: const {
            0: pw.FlexColumnWidth(2.6),
            1: pw.FlexColumnWidth(1.2),
            2: pw.FlexColumnWidth(1.2),
            3: pw.FlexColumnWidth(1.2),
          },
        ),
      );
  }

  // Penn CBCT jaw width table (omitted if no widths measured).
  final penn = d.pennWidth;
  if (penn != null && (penn.upperMm != null || penn.lowerMm != null)) {
    final pennRows = <List<String>>[
      if (penn.upperMm != null)
        ['Upper jaw width (Mx)', '${penn.upperMm!.toStringAsFixed(1)} mm'],
      if (penn.lowerMm != null)
        ['Lower jaw width (Md)', '${penn.lowerMm!.toStringAsFixed(1)} mm'],
      if (penn.differenceMm != null)
        ['Difference (Upper - Lower)', '${penn.differenceMm!.toStringAsFixed(1)} mm'],
    ];
    out
      ..add(orthoPdfHeading(t, 'Jaw width (Penn CBCT method)'))
      ..add(
        _table(
          t,
          const ['Measurement', 'Value'],
          pennRows,
          widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)},
        ),
      );
  }

  // Dentist's own remarks (omitted if blank).
  if (d.remarks.trim().isNotEmpty) {
    out
      ..add(orthoPdfHeading(t, 'Remarks'))
      ..add(
        pw.Text(
          d.remarks.trim(),
          style: t.bodyStyle.copyWith(lineSpacing: 2.5),
        ),
      );
  }

  // Verification / signature block.
  out.add(pw.SizedBox(height: 18));
  out.add(orthoPdfSignature(d, t));

  return out;
}

/// The signer's block once checked, else "Not checked yet."
pw.Widget orthoPdfSignature(OrthoPdfData d, PdfTemplateTheme t) {
  if (!d.checked) return pw.Text('Not checked yet.', style: t.mutedStyle);
  final l = d.letterhead;
  return pw.Align(
    alignment: pw.Alignment.centerRight,
    child: pw.SizedBox(
      width: 220,
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Divider(color: t.borderColor, thickness: 1),
          pw.Text(
            d.checkedBy.trim().isNotEmpty ? d.checkedBy.trim() : l.doctorName,
            style: pw.TextStyle(
              color: t.darkTextColor,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          if (l.qualification.isNotEmpty)
            pw.Text(l.qualification, style: t.mutedStyle),
          if (l.regNo.isNotEmpty)
            pw.Text('Reg. No. ${l.regNo}', style: t.mutedStyle),
          if (d.checkedAt != null)
            pw.Text(
              'Checked ${RadFormat.dateTime(d.checkedAt!)}',
              style: t.mutedStyle,
            ),
        ],
      ),
    ),
  );
}
