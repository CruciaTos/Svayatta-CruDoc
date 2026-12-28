import 'package:doctor_management_app/features/patients/data/models/patient.dart';

const dobMissingNote = 'Date of birth not in the imported file';
const quickAddNote = 'Added quickly';
const radiologyNote = 'Added from a radiology referral';

/// True when [p]'s date of birth only stands in for an unknown one. The one
/// rule for it, without a database field:
/// - on or after the registration day (what is saved when none is given);
/// - rows from older quick-add and radiology imports: 1 January, thirty years
///   before registration, with the note those wrote;
/// - imported rows: the import day, as their note says.
bool dobIsPlaceholder(Patient p) {
  final d = p.dateOfBirth;
  final c = p.createdAt;
  final born = DateTime(d.year, d.month, d.day);
  if (!born.isBefore(DateTime(c.year, c.month, c.day))) return true;
  if (born == DateTime(c.year - 30) &&
      (p.notes.contains(quickAddNote) || p.notes.contains(radiologyNote))) {
    return true;
  }
  if (!p.notes.contains(dobMissingNote)) return false;
  final m = RegExp(
    r'Imported from .* on (\d{2})/(\d{2})/(\d{4})',
  ).firstMatch(p.notes);
  return m != null &&
      born == DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
}

/// The date of birth to save for a typed age: today's date, [years] back.
/// Age 0 is saved as yesterday, so it isn't read as "not known".
DateTime dobForAge(int years, DateTime now) => years == 0
    ? DateTime(now.year, now.month, now.day - 1)
    : DateTime(now.year - years, now.month, now.day);

/// Human labels for the details a patient still lacks (empty when complete).
List<String> missingDetails(Patient p) {
  final digits = p.phone.replaceAll(RegExp(r'\D'), '');
  final g = p.gender.trim().toLowerCase();
  return [
    if (digits.length < 10) 'phone',
    if (g.isEmpty || g == 'unknown') 'gender',
    if (dobIsPlaceholder(p)) 'date of birth',
  ];
}

/// The record still needs filling in.
bool patientDetailsPending(Patient p) => missingDetails(p).isNotEmpty;
