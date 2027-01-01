import 'package:doctor_management_app/features/patients/data/models/patient.dart';

final _separators = RegExp(r'[\s_\-.,\\/^]+');

List<String> _words(String s) =>
    s.toLowerCase().split(_separators).where((w) => w.isNotEmpty).toList();

/// The one patient whose first and last name are both in one of [texts] (file
/// paths, the name inside a scan), or null. Only ever a suggestion: the
/// dentist still confirms.
Patient? patientHint(Iterable<String> texts, List<Patient> patients) {
  final found = <String, Patient>{};
  for (final text in texts) {
    // Text by text, so two patients' names can't make up a third.
    final words = _words(text).toSet();
    for (final patient in patients) {
      if (patient.isArchived) continue;
      final first = _words(patient.firstName);
      final last = _words(patient.lastName);
      if (first.isEmpty || last.isEmpty) continue;
      if (words.containsAll(first) && words.containsAll(last)) {
        found[patient.id] = patient;
      }
    }
  }
  return found.length == 1 ? found.values.single : null;
}
