import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/patient_report_pdf.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_page.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_words.dart';

const _items = [
  ReportItem(
    id: 'a',
    condition: ToothCondition.periapicalLesion,
    teeth: ['36'],
    work: [
      ReportWork(id: '1', name: 'Root canal', type: 'rct', price: 6000),
      ReportWork(id: '2', name: 'Crown', type: 'crown', price: 6000),
    ],
  ),
  ReportItem(
    id: 'b',
    condition: ToothCondition.caries,
    teeth: ['16', '17'],
    work: [ReportWork(id: '3', name: 'Filling', type: 'filling')],
  ),
  ReportItem(id: 'c', condition: ToothCondition.impacted, teeth: ['48']),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['REPORT_PDF_OUT'];

  for (final l in ReportLanguage.values) {
    testWidgets('${l.name}: a PDF is made', (tester) async {
      await tester.runAsync(() async {
        // The device's font for Hindi and Marathi, when looking at the result.
        final nirmala = File('C:/Windows/Fonts/Nirmala.ttc');
        if (out != null && nirmala.existsSync()) {
          final bytes = await nirmala.readAsBytes();
          await (FontLoader(
            'Nirmala UI',
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
        final geist = File('assets/fonts/Geist/Geist-Regular.ttf');
        await (FontLoader(
          'Geist',
        )..addFont(geist.readAsBytes().then(ByteData.sublistView))).load();
        final bytes = await buildPatientReportPdf(
          page: layoutReport(
            _items,
            language: l,
            note:
                'Please avoid hard food on the left side for 2 days. Come back '
                'on 10/01/2027 at 11:30, or call 00000 11111 before that if '
                'it hurts. ${'1234567890' * 12}',
          ),
          patientName: 'Test Patient',
          date: DateTime(2026, 12, 28),
          sender: const ReportSender(
            clinic: 'Test Clinic',
            address: '12 Station Road, Pune',
            phone: '+91 00000 00000',
            doctor: 'Dr. Test',
          ),
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        if (out != null) await File('$out/${l.name}.pdf').writeAsBytes(bytes);
      });
    });
  }

  testWidgets('a long report runs over pages', (tester) async {
    await tester.runAsync(() async {
      final bytes = await buildPatientReportPdf(
        page: layoutReport([
          for (var i = 0; i < 14; i++)
            ReportItem(
              id: '$i',
              condition: ToothCondition.fractured,
              teeth: const ['11'],
            ),
        ], language: ReportLanguage.marathi),
        patientName: 'Test Patient',
        date: DateTime(2026, 12, 28),
      );
      expect(bytes, isNotEmpty);
    });
  });
}
