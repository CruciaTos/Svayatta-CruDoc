import 'package:doctor_management_app/features/dental/domain/procedure_safety.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart';
import 'package:flutter_test/flutter_test.dart';

DentalRecord _record(Map<String, dynamic> data) =>
    DentalRecord.create('p', RecKind.omHistory, data);

void main() {
  test('every choice a rule needs is on the form', () {
    expect(omConditions, containsAll(kConditionChoices.keys));
    expect(omConditions.toSet(), hasLength(omConditions.length));
  });

  test('choices saved before stay on the form', () {
    expect(
      omConditions,
      containsAll([
        'Diabetes',
        'Hypertension',
        'Thyroid',
        'Asthma',
        'Epilepsy',
        'Bleeding disorder',
        'Hepatitis',
        'HIV',
        'Pregnancy',
        'Cancer / radiotherapy',
        'Other',
      ]),
    );
  });

  test('the phone note says the same as the form', () {
    final data = <String, dynamic>{
      'systemic': ['Diabetes', 'Stroke'],
      'medications': [
        {'name': 'Warf 5', 'dose': '5 mg', 'frequency': 'at night'},
        {'name': 'Metformin', 'dose': '', 'frequency': ''},
      ],
      'allergies': [
        {'to': 'Penicillin', 'reaction': 'Rash'},
      ],
    };
    final form = SafetyHistory.of(data);
    final note = SafetyHistory.of({'notesText': omNoteText(_record(data))});
    for (final h in [form, note]) {
      expect(
        [for (final m in h.medicines) m.medicine.name],
        ['warfarin', 'metformin'],
      );
      expect(h.allergies.single.medicine.name, 'penicillin');
      expect(
        h.conditions.keys,
        containsAll([Condition.diabetes, Condition.stroke]),
      );
      expect(h.medicinesAsked, isTrue);
      expect(h.allergiesAsked, isTrue);
      expect(h.unreadMedicines, isEmpty);
    }
  });

  test('no regular medicines is kept as an answer', () {
    final data = <String, dynamic>{'medications': [], 'noMedicines': true};
    expect(omNoteText(_record(data)), contains('Medicines: None'));
    expect(SafetyHistory.of(data).medicinesAsked, isTrue);
    expect(SafetyHistory.of(const {'medications': []}).medicinesAsked, isFalse);
  });
}
