// The homeopathy case scribe never replaces what the doctor wrote: it only
// fills empty fields, and lists where the recording said something else.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_voice_scribe_modal.dart';
import 'package:doctor_management_app/features/homeopathy/services/homeopathy_voice_scribe_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

HomeopathyCaseSheet _sheetWithDoctorText() {
  final base = HomeopathyCaseSheet.empty(
    id: 'case-1',
    patientId: 'p1',
    doctorId: 'doc-1',
  );
  return base.copyWith(
    caseSheetCategory: HomeopathyCaseSheetCategory.children,
    overview: base.overview.copyWith(
      chiefProblem: 'Recurrent tonsillitis',
      caseType: HomeopathyCaseType.acute,
    ),
    generalSymptoms: base.generalSymptoms.copyWith(
      thermalState: HomeopathyThermalState.hot,
      cravingsDesires: const ['Sweets'],
    ),
  );
}

const _heard = '''
{
  "unclear": "Remedy name sounded like Pulsatilla or Phosphorus.",
  "caseSheetCategory": "general",
  "overview": {
    "caseType": "chronic",
    "chiefProblem": "Throat pain for a week",
    "referralSource": "Neighbour"
  },
  "chiefComplaint": {"onset": "After ice cream"},
  "generalSymptoms": {
    "thermalState": "chilly",
    "cravingsDesires": ["sweets", "Salt"]
  }
}
''';

void main() {
  final service = HomeopathyVoiceScribeService.instance;

  group('Case scribe proposal', () {
    final result = service.parseCaseSheetProposal(
      _heard,
      existingSheet: _sheetWithDoctorText(),
    );
    final sheet = result.sheet;

    test("keeps everything the doctor wrote or chose", () {
      expect(sheet.overview.chiefProblem, 'Recurrent tonsillitis');
      expect(sheet.overview.caseType, HomeopathyCaseType.acute);
      expect(sheet.generalSymptoms.thermalState, HomeopathyThermalState.hot);
      expect(sheet.caseSheetCategory, HomeopathyCaseSheetCategory.children);
    });

    test('fills only empty fields, and adds only new list items', () {
      expect(sheet.overview.referralSource, 'Neighbour');
      expect(sheet.chiefComplaint.onset, 'After ice cream');
      expect(sheet.generalSymptoms.cravingsDesires, ['Sweets', 'Salt']);
      expect(
        result.filled.map((f) => f.label),
        containsAll([
          'Overview · Referral source',
          'Chief complaint · Onset',
          'Generals · Cravings desires',
        ]),
      );
    });

    test('lists what the recording said differently, with both versions', () {
      final byLabel = {for (final d in result.differs) d.label: d};
      expect(byLabel['Overview · Chief problem']?.current, 'Recurrent tonsillitis');
      expect(byLabel['Overview · Chief problem']?.heard, 'Throat pain for a week');
      expect(byLabel['Overview · Case type']?.heard, 'Chronic');
      expect(byLabel['Generals · Thermal state']?.current, 'Hot');
      expect(byLabel['Case sheet type']?.current, 'Children');
    });

    test('passes on what the AI was unsure of', () {
      expect(result.unclear, 'Remedy name sounded like Pulsatilla or Phosphorus.');
    });

    test('an unset choice is filled, and counted as filled', () {
      final blank = HomeopathyCaseSheet.empty(
        id: 'case-2',
        patientId: 'p1',
        doctorId: 'doc-1',
      );
      final r = service.parseCaseSheetProposal(
        '{"overview": {"caseType": "acute"}, '
        '"generalSymptoms": {"thermalState": "chilly"}}',
        existingSheet: blank,
      );
      expect(r.sheet.overview.caseType, HomeopathyCaseType.acute);
      expect(r.sheet.generalSymptoms.thermalState, HomeopathyThermalState.chilly);
      expect(r.differs, isEmpty);
      expect(r.filled, hasLength(2));
    });

    test('unusable JSON is an error, never a silent "filled"', () {
      expect(
        () => service.parseCaseSheetProposal(
          'not json',
          existingSheet: _sheetWithDoctorText(),
        ),
        throwsA(isA<CaseScribeException>()),
      );
      final unchanged = service.parseJsonIntoSheet(
        'not json',
        existingSheet: _sheetWithDoctorText(),
      );
      expect(unchanged.overview.chiefProblem, 'Recurrent tonsillitis');
    });
  });

  testWidgets('the case scribe asks for consent before recording', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: HomeopathyVoiceScribeModal(
            existingSheet: _sheetWithDoctorText(),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Patient agreed, start recording'), findsOneWidget);
    expect(find.text('Patient declined, don’t record'), findsOneWidget);
    expect(find.textContaining('Recording ·'), findsNothing);
  });
}
