import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/templates/pdf_template_theme.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai/finding_kinds.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';

/// Who the report comes from, as the letterhead prints it. Only what the
/// profile and the radiology signature actually say: a line the doctor
/// hasn't filled in is left out, never replaced with a stand-in.
class RadLetterhead {
  const RadLetterhead({
    this.clinicName = '',
    this.doctorName = '',
    this.qualification = '',
    this.regNo = '',
    this.address = '',
    this.phone = '',
    this.email = '',
  });

  factory RadLetterhead.from({
    required String? clinicName,
    required String? doctorName,
    required RadSettings settings,
    Map<String, dynamic>? profile,
  }) {
    String p(String key) {
      final v = profile?[key];
      return v is String ? v.trim() : '';
    }

    return RadLetterhead(
      clinicName: (clinicName ?? '').trim(),
      doctorName: settings.signatureName.trim().isNotEmpty
          ? settings.signatureName.trim()
          : (doctorName ?? '').trim(),
      qualification: settings.qualification.trim(),
      regNo: settings.regNo.trim(),
      address: p('clinicAddress'),
      phone: p('clinicPhone'),
      email: p('clinicEmail'),
    );
  }

  final String clinicName;
  final String doctorName;
  final String qualification;
  final String regNo;
  final String address;
  final String phone;
  final String email;
}

/// Everything the PDF prints, gathered by the share helpers.
class RadReportPdfData {
  const RadReportPdfData({
    required this.study,
    required this.report,
    required this.letterhead,
    this.referrer,
    this.measurements = const [],
    this.keyImages = const [],
    this.ceph = const [],
    this.closeUps = const {},
    this.numbering = ToothNumbering.fdi,
    this.included = const [],
    this.moreCloseUps = const {},
    this.blackWhite = false,
  });

  final RadStudy study;
  final RadReport report;
  final RadLetterhead letterhead;
  final RadReferrer? referrer;

  /// The measurements chosen for the report.
  final List<({String label, String value})> measurements;

  /// The key images chosen for the report, as PNG bytes.
  final List<({String caption, Uint8List png})> keyImages;
  final List<RadCephTable> ceph;

  /// A close-up of the X-ray for a tooth, by FDI number, as PNG bytes.
  final Map<String, Uint8List> closeUps;

  /// How the clinic numbers teeth; findings are kept by FDI number.
  final ToothNumbering numbering;

  /// The visit's other X-rays in this report, each as "IOPA: date, time".
  final List<String> included;

  /// Close-ups from those X-rays, by tooth, each with the X-ray's tag.
  final Map<String, List<({String from, Uint8List png})>> moreCloseUps;

  /// No colour: teeth are told apart by fill and outline.
  final bool blackWhite;
}

/// The report's look, in greys when it is to be printed without colour.
PdfTemplateTheme _theme(RadReportPdfData d) => d.blackWhite
    ? const PdfTemplateTheme(
        name: 'Clean Letterhead - Black and white',
        accentColor: PdfColor.fromInt(0xFF000000),
        secondaryAccentColor: PdfColor.fromInt(0xFF666666),
        darkTextColor: PdfColor.fromInt(0xFF000000),
        bodyTextColor: PdfColor.fromInt(0xFF222222),
        mutedTextColor: PdfColor.fromInt(0xFF555555),
        borderColor: PdfColor.fromInt(0xFFDDDDDD),
        softBackgroundColor: PdfColor.fromInt(0xFFF5F5F5),
      )
    : const CleanLetterheadPdfTheme().forDocument(
        PdfMedicalDocumentType.report,
      );

// Status colours on paper: amber for "not final yet", red for a critical
// finding (patient safety), as on screen.
const _amberText = PdfColor.fromInt(0xFF92400E);
const _amberFill = PdfColor.fromInt(0xFFFEF3C7);
const _redText = PdfColor.fromInt(0xFF991B1B);
const _redFill = PdfColor.fromInt(0xFFFEE2E2);
const _black = PdfColor.fromInt(0xFF000000);

/// The app's own font (Geist, bundled) so symbols like ±, ×, ° and ² print;
/// Helvetica if the font can't be read.
Future<pw.ThemeData> _fonts() async {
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

/// The report as a letterhead-style A4 PDF, in the look of CruDoc's other
/// medical documents (lib/core/pdf).
Future<Uint8List> buildRadReportPdf(RadReportPdfData d) async {
  final theme = _theme(d);
  final r = d.report;
  final doc = pw.Document(
    title: r.title.trim().isEmpty ? 'Radiology report' : r.title.trim(),
    author: d.letterhead.doctorName,
    creator: 'CruDoc',
    subject: 'Radiology report — ${d.study.patientName}',
  );
  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 34),
        theme: await _fonts(),
      ),
      header: (ctx) =>
          ctx.pageNumber == 1 ? _letterhead(d, theme) : _slimHeader(d, theme),
      footer: (ctx) => _footer(ctx, d, theme),
      build: (_) => _body(d, theme),
    ),
  );
  return doc.save();
}

pw.Widget _letterhead(
  RadReportPdfData d,
  PdfTemplateTheme t, {
  String title = 'RADIOLOGY REPORT',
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
  final r = d.report;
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
                    'Oral & Maxillofacial Radiology',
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
                  title,
                  style: pw.TextStyle(
                    color: t.accentColor,
                    fontSize: 8,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 5),
                if (d.study.accession.isNotEmpty)
                  _meta(t, 'Accession', d.study.accession),
                _meta(t, 'Date', RadFormat.date(r.signedAt ?? r.updatedAt)),
                if (title == 'RADIOLOGY REPORT')
                  _meta(t, 'Status', r.status.label),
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

pw.Widget _slimHeader(RadReportPdfData d, PdfTemplateTheme t) => pw.Column(
  children: [
    pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(
            '${d.study.patientName} · ${d.study.modality.label} · ${RadFormat.date(d.study.studyDate)}',
            style: t.mutedStyle,
          ),
        ),
        pw.Text('Radiology report', style: t.mutedStyle),
      ],
    ),
    pw.Divider(color: t.borderColor, height: 14),
  ],
);

pw.Widget _footer(pw.Context ctx, RadReportPdfData d, PdfTemplateTheme t) {
  final small = pw.TextStyle(color: t.mutedTextColor, fontSize: 7.5);
  return pw.Column(
    children: [
      pw.Divider(color: t.borderColor, height: 12),
      pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              'Radiological findings should be read with the clinical picture. '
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

pw.Widget _heading(PdfTemplateTheme t, String title) => pw.Padding(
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

pw.Widget _para(PdfTemplateTheme t, String text) =>
    pw.Text(text.trim(), style: t.bodyStyle.copyWith(lineSpacing: 2.5));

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
    style: pw.TextStyle(color: blackWhite ? _black : fg, fontSize: 9, fontWeight: pw.FontWeight.bold),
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

// Teeth on paper: amber needs care, green was treated, as on screen.
const _greenText = PdfColor.fromInt(0xFF166534);
const _greenFill = PdfColor.fromInt(0xFFDCFCE7);

// Without colour, needs care is solid black and treated is outlined.
const _white = PdfColor.fromInt(0xFFFFFFFF);

({PdfColor fill, PdfColor text, pw.BoxBorder? border}) _toothInk(
  PdfTemplateTheme t,
  String? words,
  bool blackWhite,
) {
  if (words == null || words.trim().isEmpty) {
    return (
      fill: t.softBackgroundColor,
      text: t.mutedTextColor,
      border: null,
    );
  }
  return switch (radStateOfText(words)) {
    ToothState.needsCare =>
      blackWhite
          ? (fill: _black, text: _white, border: null)
          : (fill: _amberFill, text: _amberText, border: null),
    ToothState.treated =>
      blackWhite
          ? (
              fill: _white,
              text: _black,
              border: pw.Border.all(color: _black, width: 1.2),
            )
          : (fill: _greenFill, text: _greenText, border: null),
    _ => (fill: t.borderColor, text: t.bodyTextColor, border: null),
  };
}

/// Every tooth in two rows, those with a finding coloured.
pw.Widget _toothStrip(
  PdfTemplateTheme t,
  Map<String, String> findings,
  ToothNumbering numbering,
  bool blackWhite,
) {
  final known = findings.keys.where(DentalChart.isValid);
  // A mouth with both sets gets both.
  final milk = known.any(DentalChart.isPrimary);
  final adult = known.isEmpty || known.any((t) => !DentalChart.isPrimary(t));
  pw.Widget row(List<String> teeth) => pw.Row(
    children: [
      for (var i = 0; i < teeth.length; i++) ...[
        if (i == teeth.length ~/ 2) pw.SizedBox(width: 8),
        pw.Expanded(
          child: pw.Container(
            height: 18,
            margin: const pw.EdgeInsets.all(1),
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(
              color: _toothInk(t, findings[teeth[i]], blackWhite).fill,
              border: _toothInk(t, findings[teeth[i]], blackWhite).border,
              borderRadius: pw.BorderRadius.circular(3),
            ),
            child: pw.Text(
              toothLabel(teeth[i], numbering),
              style: pw.TextStyle(
                fontSize: 7.5,
                fontWeight: pw.FontWeight.bold,
                color: _toothInk(t, findings[teeth[i]], blackWhite).text,
              ),
            ),
          ),
        ),
      ],
    ],
  );
  return pw.Column(
    children: [
      if (adult) ...[
        row(DentalChart.adultUpper),
        pw.SizedBox(height: 2),
        row(DentalChart.adultLower),
      ],
      if (adult && milk) pw.SizedBox(height: 6),
      if (milk) ...[
        row(DentalChart.childUpper),
        pw.SizedBox(height: 2),
        row(DentalChart.childLower),
      ],
      if (blackWhite) ...[
        pw.SizedBox(height: 3),
        pw.Text('Black: needs care. Outlined: treated.', style: t.mutedStyle),
      ],
    ],
  );
}

/// One tooth: its number, what was found and a close-up when there is one.
pw.Widget _toothRow(
  PdfTemplateTheme t,
  String tooth,
  String text,
  Uint8List? closeUp,
  ToothNumbering numbering, {
  String? name,
  bool blackWhite = false,
  List<({String from, Uint8List png})> more = const [],
}) => pw.Container(
  padding: const pw.EdgeInsets.symmetric(vertical: 6),
  decoration: pw.BoxDecoration(
    border: pw.Border(bottom: pw.BorderSide(color: t.borderColor, width: 0.6)),
  ),
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Container(
        width: 28,
        height: 18,
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(
          color: _toothInk(t, text, blackWhite).fill,
          border: _toothInk(t, text, blackWhite).border,
          borderRadius: pw.BorderRadius.circular(3),
        ),
        child: pw.Text(
          toothLabel(tooth, numbering),
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
            color: _toothInk(t, text, blackWhite).text,
          ),
        ),
      ),
      pw.SizedBox(width: 10),
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (name != null) pw.Text(name, style: t.mutedStyle),
            pw.Text(text, style: t.bodyStyle.copyWith(lineSpacing: 2)),
          ],
        ),
      ),
      if (closeUp != null) ...[
        pw.SizedBox(width: 10),
        pw.ClipRRect(
          horizontalRadius: 6,
          verticalRadius: 6,
          child: pw.Image(pw.MemoryImage(closeUp), width: 64, height: 64),
        ),
      ],
      for (final m in more) ...[
        pw.SizedBox(width: 6),
        pw.Column(
          children: [
            pw.ClipRRect(
              horizontalRadius: 6,
              verticalRadius: 6,
              child: pw.Image(pw.MemoryImage(m.png), width: 64, height: 64),
            ),
            pw.Text(m.from, style: t.mutedStyle),
          ],
        ),
      ],
    ],
  ),
);

/// The findings as the patient reads them: plain words for each tooth, with
/// the picture. The dentist's own sentences stay in the full report; where
/// there is something the app has no plain words for, the page says the
/// dentist will explain.
Map<String, String> radPatientWords(RadReport r) => {
  for (final e in r.toothFindings.entries)
    if (e.value.trim().isNotEmpty) e.key: _plainWords(e.value),
};

String _plainWords(String text) {
  final kinds = RadAiKind.inText(text);
  return [
    for (final k in kinds) '${k.plain}.',
    ...radDetailPlain(text),
    if (radUnknownIn(text))
      kinds.isEmpty
          ? 'Your dentist will explain this tooth.'
          : 'Your dentist will explain the rest.',
  ].join(' ');
}

/// A page for the patient, on the same letterhead.
Future<Uint8List> buildRadPatientPdf(RadReportPdfData d) async {
  final t = _theme(d);
  final words = radPatientWords(d.report);
  final teeth = words.keys.toList()
    ..sort(
      (a, b) => (int.tryParse(a) ?? 999).compareTo(int.tryParse(b) ?? 999),
    );
  final doc = pw.Document(
    title: 'Your X-ray',
    author: d.letterhead.doctorName,
    creator: 'CruDoc',
  );
  final care = [
    for (final n in teeth)
      if (radStateOfText(d.report.toothFindings[n]!) == ToothState.needsCare)
        n,
  ];
  String name(String n) {
    final s = DentalChart.name(n);
    return '${s[0].toUpperCase()}${s.substring(1)}';
  }

  List<pw.Widget> part(String title, Iterable<String> list) => [
    if (list.isNotEmpty) ...[
      _heading(t, title),
      for (final n in list)
        _toothRow(
          t,
          n,
          words[n]!,
          // One picture each for the patient.
          d.closeUps[n] ?? d.moreCloseUps[n]?.firstOrNull?.png,
          d.numbering,
          name: name(n),
          blackWhite: d.blackWhite,
        ),
    ],
  ];
  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 34),
        theme: await _fonts(),
      ),
      header: (ctx) => ctx.pageNumber == 1
          ? _letterhead(d, t, title: 'YOUR X-RAY')
          : pw.SizedBox(),
      footer: (ctx) => pw.Text(
        'Your dentist explains this page. Ask them before you decide '
        'anything. Made with CruDoc.',
        style: pw.TextStyle(color: t.mutedTextColor, fontSize: 7.5),
      ),
      build: (_) => [
        pw.Text('Your X-ray', style: t.titleStyle),
        pw.SizedBox(height: 4),
        pw.Text(
          '${d.study.patientName}  ·  ${RadFormat.date(d.study.studyDate)}',
          style: t.mutedStyle,
        ),
        pw.SizedBox(height: 12),
        _toothStrip(t, d.report.toothFindings, d.numbering, d.blackWhite),
        ...part('Needs care', care),
        ...part('Other teeth', teeth.where((n) => !care.contains(n))),
      ],
    ),
  );
  return doc.save();
}

List<pw.Widget> _body(RadReportPdfData d, PdfTemplateTheme t) {
  final s = d.study;
  final r = d.report;
  final now = DateTime.now();
  final out = <pw.Widget>[];

  out.add(
    pw.Text(
      r.title.trim().isEmpty ? '${s.modality.label} report' : r.title.trim(),
      style: t.titleStyle,
    ),
  );
  switch (r.status) {
    case RadReportStatus.draft:
      out.add(
        _banner(
          'DRAFT: not signed, not for clinical decisions.',
          _amberText,
          _amberFill,
          blackWhite: d.blackWhite,
        ),
      );
    case RadReportStatus.preliminary:
      out.add(
        _banner(
          'PRELIMINARY REPORT: to be confirmed by the final signed report.',
          _amberText,
          _amberFill,
          blackWhite: d.blackWhite,
        ),
      );
    case RadReportStatus.finalised:
      break;
  }
  if (s.critical) {
    final told = s.criticalLog.isEmpty ? null : s.criticalLog.last;
    out.add(
      _banner(
        told == null
            ? 'CRITICAL FINDING: the referring clinician must be told.'
            : 'CRITICAL FINDING: referring clinician informed ${RadFormat.dateTime(told.at)}'
                  '${told.contacted.isEmpty ? '' : ' (${told.contacted})'}.',
        _redText,
        _redFill,
        blackWhite: d.blackWhite,
      ),
    );
  }

  // Patient and study.
  final facts = <(String, String)>[
    ('Patient', s.patientName),
    ('Age / sex', RadFormat.patientLine(s, now)),
    ('Patient ID', s.patientExternalId),
    (
      'Study',
      [
        s.modality.label,
        s.description.trim(),
      ].where((e) => e.isNotEmpty).join(' · '),
    ),
    ('Study date', RadFormat.date(s.studyDate)),
    ('Also from', d.included.join('; ')),
    ('Referred by', d.referrer?.display ?? ''),
    ('Clinical question', s.clinicalQuestion.trim()),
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
              width: const {
                'Clinical question',
                'Study',
                'Also from',
              }.contains(label)
                  ? 490
                  : 150,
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

  if (r.technique.trim().isNotEmpty) {
    out
      ..add(_heading(t, 'Technique'))
      ..add(_para(t, r.technique));
  }
  for (final sec in r.sections) {
    if (sec.body.trim().isEmpty) continue;
    out
      ..add(
        _heading(t, sec.title.trim().isEmpty ? 'Findings' : sec.title.trim()),
      )
      ..add(_para(t, sec.body));
  }

  if (r.toothFindings.isNotEmpty) {
    final teeth = r.toothFindings.keys.toList()
      ..sort(
        (a, b) => (int.tryParse(a) ?? 999).compareTo(int.tryParse(b) ?? 999),
      );
    out
      ..add(_heading(t, 'Teeth'))
      ..add(_toothStrip(t, r.toothFindings, d.numbering, d.blackWhite))
      ..add(pw.SizedBox(height: 8))
      ..addAll([
        for (final n in teeth)
          _toothRow(
            t,
            n,
            r.toothFindings[n]!,
            d.closeUps[n],
            d.numbering,
            blackWhite: d.blackWhite,
            more: d.moreCloseUps[n] ?? const [],
          ),
      ]);
  }

  for (var i = 0; i < r.lesions.length; i++) {
    final l = r.lesions[i];
    final lines = <(String, String)>[
      ('Location', l.location),
      ('Size (mm)', l.sizeMm),
      ('Shape', l.shape),
      ('Borders', l.borders),
      ('Internal structure', l.internal),
      ('Effects on surrounding structures', l.effects),
      ('Notes', l.notes),
    ].where((e) => e.$2.trim().isNotEmpty).toList();
    if (lines.isEmpty) continue;
    out.add(_heading(t, r.lesions.length == 1 ? 'Lesion' : 'Lesion ${i + 1}'));
    out.add(
      _table(
        t,
        const ['Descriptor', 'Finding'],
        [
          for (final (k, v) in lines) [k, v.trim()],
        ],
        widths: const {0: pw.FixedColumnWidth(150), 1: pw.FlexColumnWidth()},
      ),
    );
  }

  if (d.measurements.isNotEmpty) {
    out
      ..add(_heading(t, 'Measurements'))
      ..add(
        _table(
          t,
          const ['Measurement', 'Value'],
          [
            for (final m in d.measurements) [m.label, m.value],
          ],
          widths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(2)},
        ),
      );
  }

  for (final table in d.ceph) {
    out
      ..add(
        _heading(
          t,
          table.analysis.isEmpty
              ? 'Cephalometric analysis'
              : 'Cephalometric analysis — ${table.analysis}',
        ),
      )
      ..add(
        _table(
          t,
          const ['Measure', 'Value', 'Norm'],
          [
            for (final row in table.rows) [row.name, row.value, row.norm],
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

  if (d.keyImages.isNotEmpty) {
    out.add(_heading(t, 'Key images'));
    const gap = 12.0;
    final w = (PdfPageFormat.a4.width - 72 - gap) / 2;
    for (var i = 0; i < d.keyImages.length; i += 2) {
      final pair = d.keyImages.sublist(
        i,
        i + 2 > d.keyImages.length ? d.keyImages.length : i + 2,
      );
      out.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (var j = 0; j < pair.length; j++) ...[
                if (j > 0) pw.SizedBox(width: gap),
                pw.SizedBox(
                  width: w,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Container(
                        height: w * 0.72,
                        color: _black,
                        alignment: pw.Alignment.center,
                        child: pw.Image(
                          pw.MemoryImage(pair[j].png),
                          fit: pw.BoxFit.contain,
                        ),
                      ),
                      if (pair[j].caption.trim().isNotEmpty) ...[
                        pw.SizedBox(height: 3),
                        pw.Text(pair[j].caption.trim(), style: t.mutedStyle),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
  }

  if (r.impression.trim().isNotEmpty) {
    out
      ..add(_heading(t, 'Impression'))
      ..add(
        pw.Text(
          r.impression.trim(),
          style: t.bodyStyle.copyWith(
            color: t.darkTextColor,
            fontWeight: pw.FontWeight.bold,
            lineSpacing: 2.5,
          ),
        ),
      );
  }
  if (r.recommendations.trim().isNotEmpty) {
    out
      ..add(_heading(t, 'Recommendations'))
      ..add(_para(t, r.recommendations));
  }

  // Signature.
  out.add(pw.SizedBox(height: 18));
  if (r.isSigned) {
    final l = d.letterhead;
    out.add(
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.SizedBox(
          width: 220,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Divider(color: t.borderColor, thickness: 1),
              pw.Text(
                r.signedBy.isNotEmpty ? r.signedBy : l.doctorName,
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
              if (r.signedAt != null)
                pw.Text(
                  'Signed electronically ${RadFormat.dateTime(r.signedAt!)}',
                  style: t.mutedStyle,
                ),
            ],
          ),
        ),
      ),
    );
  } else {
    out.add(pw.Text('Not signed yet.', style: t.mutedStyle));
  }

  for (final a in r.addenda) {
    out
      ..add(
        _heading(
          t,
          'Addendum · ${RadFormat.dateTime(a.at)}${a.by.isEmpty ? '' : ' · ${a.by}'}',
        ),
      )
      ..add(_para(t, a.text));
  }
  return out;
}
