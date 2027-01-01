import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/devices/patient_hint.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

Patient _patient(
  String id,
  String first,
  String last, {
  bool archived = false,
}) => Patient(
  id: id,
  firstName: first,
  lastName: last,
  phone: '',
  gender: '',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  notes: '',
  packageBalance: 0,
  isArchived: archived,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  final asha = _patient('1', 'Asha', 'Rao');
  final imran = _patient('2', 'Imran', 'Shaikh');
  final list = [asha, imran, _patient('3', 'Meera', '')];

  String? hint(List<String> texts, [List<Patient>? patients]) =>
      patientHint(texts, patients ?? list)?.id;

  test('finds a name in a path or a DICOM name, either order', () {
    expect(hint([r'Asha_Rao\upper.stl']), '1');
    expect(hint(['export/rao-asha.2026.ply']), '1');
    expect(hint(['RAO^ASHA']), '1');
    expect(hint(['scan_1.stl', 'Shaikh, Imran']), '2');
  });

  test('suggests nobody when unsure', () {
    expect(hint(['Asha/upper.stl']), isNull);
    expect(hint(['Meera/upper.stl']), isNull);
    expect(hint(['Ashana Rao.stl']), isNull);
    expect(hint(['Asha Rao.stl', 'Imran Shaikh.stl']), isNull);
    // Half a name from each file is nobody's name.
    expect(hint(['Asha.stl', 'Rao.stl']), isNull);
    expect(
      hint(['Asha Rao.stl'], [asha, _patient('4', 'Asha', 'Rao')]),
      isNull,
    );
    expect(
      hint(['Asha Rao.stl'], [_patient('5', 'Asha', 'Rao', archived: true)]),
      isNull,
    );
  });
}
