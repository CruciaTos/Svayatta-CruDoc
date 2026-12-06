/// Which form fields the doctor has mentioned so far, read from the live
/// transcript (`VoiceFill.rawText`).
///
/// A field that was mentioned but has no value yet waits in fog (aiPending)
/// until its value arrives. The PC dialogs and the phone sheets all ask
/// the same questions here, so the two never drift apart.
abstract final class VoiceFieldMentions {
  static bool _any(String raw, List<String> words) => words.any(raw.contains);

  // ---- Patient ----

  static bool name(String raw) =>
      _any(raw, const ['name', 'called', 'patient', 'mr ', 'mrs ']);

  static bool dob(String raw) => _any(raw, const ['birth', 'born', 'dob']);

  static bool age(String raw) =>
      _any(raw, const ['age', 'years old', 'year old']);

  static bool phone(String raw) =>
      _any(raw, const ['phone', 'mobile', 'contact', 'number']);

  static bool email(String raw) => _any(raw, const ['email', 'mail', '@']);

  static bool conditions(String raw) =>
      _any(raw, const ['suffer', 'condition', 'diagnos', 'pain', 'complains']);

  static bool patientNotes(String raw) =>
      _any(raw, const ['note', 'allerg', 'medicine', 'surger']);

  /// The doctor has moved on from the name to something else, so the name
  /// heard so far is complete (no flicker on half-heard syllables).
  static bool movedPastName(String raw) => _any(raw, const [
    'years',
    'year old',
    'age',
    'born',
    'dob',
    'male',
    'female',
    'phone',
    'contact',
    'email',
    'note',
    'allerg',
    'diagnos',
    'suffer',
  ]);

  // ---- Appointment ----

  static bool date(String raw) => _any(raw, const [
    'date',
    'tomorrow',
    'today',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
    'next week',
    'this week',
  ]);

  static bool time(String raw) => _any(raw, const [
    'time',
    'at ',
    'pm',
    'am',
    'morning',
    'afternoon',
    'evening',
    "o'clock",
  ]);

  static bool reason(String raw) => _any(raw, const [
    'reason',
    'because',
    'for ',
    'pain',
    'complaint',
    'checkup',
    'consultation',
  ]);

  static bool visitNotes(String raw) =>
      _any(raw, const ['note', 'notes', 'allerg', 'remark']);

  static bool address(String raw) =>
      _any(raw, const ['address', 'street', 'road', 'flat', 'sector', 'nagar']);
}
