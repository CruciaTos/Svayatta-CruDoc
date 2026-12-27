import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_front_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_pdf.dart';

/// The most pictures the patient's page takes.
const orthoPatientPictures = 4;

/// One measurement the dentist may put on the patient's page.
typedef OrthoPatientLine = ({String label, String sentence});

/// Plain sentences that only restate numbers already measured: no advice, no
/// diagnosis, no norm. What was not measured has no line.
List<OrthoPatientLine> orthoPatientLines({
  List<RadCephTable> lateral = const [],
  PennJawWidthResult? penn,
}) {
  double? measured(String name) {
    for (final table in lateral) {
      for (final row in table.rows) {
        if (row.name != name || !row.value.endsWith(' mm')) continue;
        final v = double.tryParse(row.value.substring(0, row.value.length - 3));
        if (v != null && v.isFinite) return v;
      }
    }
    return null;
  }

  String mm(double v) {
    final s = v.abs().toStringAsFixed(1);
    return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s} mm';
  }

  // the sign as it reads at one decimal, so -0.04 is level and not a reverse bite
  int sign(double v) => double.parse(v.toStringAsFixed(1)).sign.toInt();

  final jet = measured('Overjet');
  final bite = measured('Overbite');
  final upper = penn?.upperMm;
  final lower = penn?.lowerMm;
  final gap = penn?.differenceMm;
  return [
    if (jet != null)
      (
        label: 'Overjet',
        sentence: switch (sign(jet)) {
          1 =>
            'Your upper front teeth are ${mm(jet)} in front of the lower ones.',
          -1 =>
            'Your lower front teeth are ${mm(jet)} in front of the upper ones.',
          _ => 'Your upper and lower front teeth are level from front to back.',
        },
      ),
    if (bite != null)
      (
        label: 'Overbite',
        sentence: switch (sign(bite)) {
          1 =>
            'Your upper front teeth overlap the lower ones by ${mm(bite)} from top to bottom.',
          -1 =>
            'There is a ${mm(bite)} gap from top to bottom between your upper and lower front teeth.',
          _ => 'Your upper and lower front teeth meet edge to edge.',
        },
      ),
    if (upper != null)
      (
        label: 'Upper jaw width',
        sentence: 'Your upper jaw is ${mm(upper)} wide at the first molars.',
      ),
    if (lower != null)
      (
        label: 'Lower jaw width',
        sentence: 'Your lower jaw is ${mm(lower)} wide at the first molars.',
      ),
    if (gap != null)
      (
        label: 'Jaw width difference',
        sentence: switch (sign(gap)) {
          1 =>
            'At the first molars your upper jaw is ${mm(gap)} wider than your lower jaw.',
          -1 =>
            'At the first molars your upper jaw is ${mm(gap)} narrower than your lower jaw.',
          _ =>
            'At the first molars your upper and lower jaws are the same width.',
        },
      ),
  ];
}

/// One A4 page for the patient: the clinic's header, up to four pictures, the
/// dentist's chosen sentences and their signature. [data] gives the header,
/// pictures, check state and signer; its tables and remarks are not printed.
Future<Uint8List> buildOrthoPatientPdf(
  OrthoPdfData data,
  List<String> sentences,
) async {
  final t = orthoPdfTheme(data.blackWhite);
  final s = data.study;
  final pictures = data.pictures.take(orthoPatientPictures).toList();
  final lines = [
    for (final line in sentences)
      if (line.trim().isNotEmpty) line.trim(),
  ];
  final perRow = pictures.length > 2 ? 2 : 1;

  pw.Widget picture(({String caption, Uint8List png}) p) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Expanded(
        child: pw.Container(
          color: PdfColors.black,
          alignment: pw.Alignment.center,
          child: pw.Image(pw.MemoryImage(p.png), fit: pw.BoxFit.contain),
        ),
      ),
      pw.SizedBox(height: 3),
      pw.Text(p.caption, style: t.mutedStyle, maxLines: 1),
    ],
  );

  final doc = pw.Document(
    title: 'For the patient',
    author: data.letterhead.doctorName,
    creator: 'CruDoc',
  );
  doc.addPage(
    pw.Page(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 34),
        theme: await orthoPdfFonts(),
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          orthoPdfLetterhead(
            data,
            t,
            label: 'FOR THE PATIENT',
            accession: false,
          ),
          pw.Text('Your orthodontic pictures', style: t.titleStyle),
          pw.SizedBox(height: 4),
          pw.Text(
            [
              s.patientName,
              'Scan date ${RadFormat.date(s.studyDate)}',
            ].where((v) => v.isNotEmpty).join('  ·  '),
            style: t.bodyStyle,
          ),
          if (!data.checked) ...[
            pw.SizedBox(height: 6),
            pw.Text(
              'DRAFT: not checked by the dentist yet.',
              style: t.bodyStyle.copyWith(fontWeight: pw.FontWeight.bold),
            ),
          ],
          pw.SizedBox(height: 12),
          if (pictures.isEmpty)
            pw.Spacer()
          else
            pw.Expanded(
              child: pw.Column(
                children: [
                  for (var i = 0; i < pictures.length; i += perRow)
                    pw.Expanded(
                      child: pw.Padding(
                        padding: const pw.EdgeInsets.only(bottom: 10),
                        child: pw.Row(
                          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                          children: [
                            for (var j = i; j < i + perRow; j++) ...[
                              if (j > i) pw.SizedBox(width: 12),
                              pw.Expanded(
                                child: j < pictures.length
                                    ? picture(pictures[j])
                                    : pw.SizedBox(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (lines.isNotEmpty) ...[
            orthoPdfHeading(t, 'Your measurements'),
            for (final line in lines)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 4),
                child: pw.Text(line, style: t.bodyStyle.copyWith(fontSize: 11)),
              ),
          ],
          pw.SizedBox(height: 14),
          orthoPdfSignature(data, t),
          pw.SizedBox(height: 8),
          pw.Text('Made with CruDoc.', style: t.mutedStyle),
        ],
      ),
    ),
  );
  return doc.save();
}
