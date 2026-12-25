import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';

/// How Sarvam writes down what was said in an Indian language. Stored per
/// signed-in user on this device.
enum SpeechStyle {
  /// The same words in English letters: "do din se dard hai".
  translit('Transliteration'),

  /// The meaning in English: "There has been pain for two days".
  translate('Translation');

  const SpeechStyle(this.label);

  final String label;

  static const _base = 'speech.style.v1';

  static Future<SpeechStyle> read() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(consentKeyFor(_base)) == translate.name
        ? translate
        : translit;
  }

  static Future<void> save(SpeechStyle style) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(consentKeyFor(_base), style.name);
  }

  /// What the speech servers are asked for ('' leaves it to them).
  ///
  /// A command isn't asked to be transliterated: Sarvam's mixed writing
  /// ("dashboard दिखाओ") is what the command parsers read best, and
  /// `plainSpeech` puts what is left into English letters.
  String wire({required bool dictation}) =>
      dictation || this == translate ? name : '';
}
