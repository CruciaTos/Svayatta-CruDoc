/// Personalisation in a campaign message, in two spellings.
///
/// A message is stored and sent with `{{patient_name}}`, which
/// [CampaignAudienceHelper.interpolateVariables] fills in for each patient.
/// The doctor never sees that: the composer shows `[Patient name]`, which
/// reads as English and needs no explaining.
///
/// Only these exact names convert, so square brackets a doctor types for
/// anything else ("[see map]") are left alone.
library;

class CampaignToken {
  const CampaignToken({
    required this.name,
    required this.stored,
    required this.chip,
  });

  /// What the message shows: "Patient name" inside square brackets.
  final String name;

  /// What is saved and sent: `{{patient_name}}`.
  final String stored;

  /// The insert button's label.
  final String chip;

  String get display => '[$name]';
}

/// The three a doctor can insert. Order is the order of the buttons.
const List<CampaignToken> kCampaignTokens = [
  CampaignToken(
    name: 'Patient name',
    stored: '{{patient_name}}',
    chip: 'Patient',
  ),
  CampaignToken(name: 'Clinic name', stored: '{{clinic_name}}', chip: 'Clinic'),
  CampaignToken(name: 'Your name', stored: '{{doctor_name}}', chip: 'You'),
];

/// Older spellings a stored message may hold. Read, never offered.
const List<CampaignToken> _alsoUnderstood = [
  CampaignToken(name: 'Patient name', stored: '{{name}}', chip: 'Patient'),
  CampaignToken(name: 'First name', stored: '{{first_name}}', chip: 'First'),
  CampaignToken(name: 'Phone', stored: '{{phone}}', chip: 'Phone'),
];

RegExp _displayPattern(String name) =>
    RegExp(r'\[\s*' + RegExp.escape(name) + r'\s*\]', caseSensitive: false);

RegExp _storedPattern(String stored) {
  final inner = stored.replaceAll('{{', '').replaceAll('}}', '');
  return RegExp(
    r'\{\{\s*' + RegExp.escape(inner) + r'\s*\}\}',
    caseSensitive: false,
  );
}

/// The composer's text as it is saved and sent.
///
/// `Dear [Patient name],` becomes `Dear {{patient_name}},`. A doctor who
/// types `{{patient_name}}` by hand still gets what they meant: that form
/// is already what is stored.
String campaignMessageForStorage(String composed) {
  var out = composed;
  for (final t in kCampaignTokens) {
    out = out.replaceAll(_displayPattern(t.name), t.stored);
  }
  for (final t in _alsoUnderstood) {
    out = out.replaceAll(_displayPattern(t.name), t.stored);
  }
  return out;
}

/// A stored message as the composer shows it.
String campaignMessageForComposer(String stored) {
  var out = stored;
  for (final t in [...kCampaignTokens, ..._alsoUnderstood]) {
    out = out.replaceAll(_storedPattern(t.stored), t.display);
  }
  return out;
}

/// Where the known `[tokens]` sit in [text], so the field can colour them.
List<Match> campaignTokenMatches(String text) {
  final names = [
    for (final t in [...kCampaignTokens, ..._alsoUnderstood]) t.name,
  ];
  final pattern = RegExp(
    r'\[\s*(' + names.map(RegExp.escape).join('|') + r')\s*\]',
    caseSensitive: false,
  );
  return pattern.allMatches(text).toList();
}
