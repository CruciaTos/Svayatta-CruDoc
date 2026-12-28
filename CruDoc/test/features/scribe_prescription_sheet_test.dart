import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scribe/data/saved_medicines.dart';
import 'package:doctor_management_app/features/scribe/presentation/prescription_generation_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../golden_fonts.dart';

class _Medicines extends SavedMedicinesRepository {
  _Medicines([this.list = const []]);

  final List<SavedMedicine> list;
  final remembered = <(SavedMedicine, bool)>[];

  @override
  Stream<List<SavedMedicine>> watch() => Stream.value(list);

  @override
  void remember(SavedMedicine m, {required bool countUse}) =>
      remembered.add((m, countUse));
}

class _Services extends PrescriptionServices {
  final calls = <String>[];
  PdfMedicalDocumentData? sent;
  var _numbers = 0;

  @override
  ({String? issuer, String? signer}) doctor(Visit? visit) =>
      (issuer: null, signer: null);

  @override
  Future<String> nextNumber(DateTime date) async => 'RX-${++_numbers}';

  @override
  Future<Uint8List> render(PdfMedicalDocumentData data) async => Uint8List(1);

  @override
  Future<void> store(PdfMedicalDocumentData data, Uint8List bytes) async =>
      calls.add('store ${data.documentNumber} ${data.patient.patientId}');

  @override
  Future<String?> sendWhatsApp(
    PdfMedicalDocumentData data,
    Uint8List bytes,
    String summary,
  ) async {
    calls.add('send ${data.documentNumber}');
    sent = data;
    return null;
  }
}

final _patient = Patient(
  id: 'p1',
  firstName: 'Asha',
  lastName: 'Rao',
  phone: '9876543210',
  gender: 'Female',
  dateOfBirth: DateTime(1990, 3, 3),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2025),
  updatedAt: DateTime(2025),
);

Future<void> _pump(
  WidgetTester tester, {
  required _Medicines medicines,
  _Services? services,
}) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PrescriptionGenerationSheet(
          letterheadConfig: DoctorLetterheadConfig.empty,
          initialPatient: _patient,
          medicines: medicines,
          services: services ?? _Services(),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);
Finder get _names => _field('Drug name (Tab / Cap / Syp)');

String _textOf(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .controller
    .text;

void main() {
  // Without the real font every letter is a square and the rows overflow.
  setUpAll(loadGeist);

  test('numbers get one country code', () {
    expect(
      WhatsAppTemplateService.normalizePhone('9876543210'),
      '919876543210',
    );
    expect(
      WhatsAppTemplateService.normalizePhone('+91 98765 43210'),
      '919876543210',
    );
    expect(
      WhatsAppTemplateService.normalizePhone('+65 9123 4567'),
      '6591234567',
    );
  });

  testWidgets('a saved medicine fills the blank row with every box', (
    tester,
  ) async {
    await _pump(
      tester,
      medicines: _Medicines(const [
        SavedMedicine(
          name: 'Dolo 650',
          dosage: '650 mg',
          frequency: '1-0-1',
          duration: '3 days',
          instructions: 'After food',
        ),
      ]),
    );
    await tester.tap(find.text('Dolo 650'));
    await tester.pump();
    expect(_names, findsOneWidget);
    expect(_textOf(tester, _names), 'Dolo 650');
    expect(_textOf(tester, _field('Dosage')), '650 mg');
    expect(_textOf(tester, _field('Frequency (e.g. 1-0-1)')), '1-0-1');
  });

  testWidgets('reordering moves each drug with its own text', (tester) async {
    await _pump(tester, medicines: _Medicines());
    await tester.enterText(_names.first, 'First');
    await tester.tap(find.text('Add drug'));
    await tester.pump();
    await tester.enterText(_names.last, 'Second');
    await tester.pump();
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(1, 0);
    await tester.pump();
    expect(_textOf(tester, _names.first), 'Second');
    expect(_textOf(tester, _names.last), 'First');
  });

  testWidgets('WhatsApp saves first and each medicine counts once', (
    tester,
  ) async {
    final medicines = _Medicines();
    final services = _Services();
    await _pump(tester, medicines: medicines, services: services);
    await tester.enterText(_names, 'Dolo 650');
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.widgetWithText(CruButton, 'WhatsApp Rx'));
      await tester.pumpAndSettle();
    }
    expect(services.calls, [
      'store RX-1 p1',
      'send RX-1',
      'store RX-1 p1',
      'send RX-1',
    ]);
    expect([for (final r in medicines.remembered) r.$2], [true, false]);
  });

  testWidgets('back asks before throwing away what was written', (
    tester,
  ) async {
    await _pump(tester, medicines: _Medicines());
    await tester.enterText(_names, 'Dolo');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
  });
}
