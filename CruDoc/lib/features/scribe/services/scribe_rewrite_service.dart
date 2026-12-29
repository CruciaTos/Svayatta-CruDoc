import 'package:firebase_ai/firebase_ai.dart';

import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';

/// Thrown when text is not sent because the patient's name may be in it in a
/// form that can't be taken out.
class AiKeptOnDevice implements Exception {
  const AiKeptOnDevice();
}

/// The two short jobs done on a note already written: plain words for the
/// patient's letter, and sorting lines under a visit type's headings. Both
/// take the patient's name, phone, e-mail and address out first (see
/// [PiiMask]) and go through [GeminiJsonClient], which checks the AI
/// consent. Both throw when the AI can't be used; the caller falls back to
/// doing it on the device.
class ScribeRewriteService {
  ScribeRewriteService({GeminiJsonClient? client})
    : _client = client ?? GeminiJsonClient();

  final GeminiJsonClient _client;

  static const _timeout = Duration(seconds: 40);

  static const _letterPrompt = '''
You rewrite parts of a clinician's visit note in plain, simple English for
the patient to read. Address the patient as "you". Short sentences.

RULES:
1. Say only what the given text says. Add no finding, treatment, advice,
   medicine, number, warning or reassurance.
2. Keep every number, tooth number, date and side exactly as written, digits
   as digits. Do not add a side or jaw that is not written.
3. Explain a medical term in everyday words only where the meaning is exact.
4. Return each part under its own key. A part that is empty stays empty.
5. No greeting, heading or signature. Plain text, no markdown.
6. Keep every token in square brackets, such as [name1] or [phone2], exactly
   as written, each one once.
''';

  /// The numbers, dates, counts and sides in [text], in no particular order.
  static List<String> _facts(String text) => [
    for (final m in RegExp(
      r'\p{Nd}+(?:[./:-]\p{Nd}+)*|(?<!\p{L})(?:left|right(?!\s+(?:away|after|now))|'
      r'upper|lower|two|three|four|five|six|seven|eight|nine|ten|once|twice|'
      r'thrice|half|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|june?|'
      r'july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|'
      r'dec(?:ember)?)(?!\p{L})',
      unicode: true,
      caseSensitive: false,
    ).allMatches(text))
      // "Nov" and "November" are the same month.
      m[0]!.toLowerCase().replaceFirstMapped(
        RegExp(r'^(jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec)[a-z]*$'),
        (month) => month[1]!,
      ),
  ]..sort();

  static List<String> _tokens(String text) => [
    for (final m in PiiMask.token.allMatches(text)) m[0]!,
  ]..sort();

  /// [parts] with what was found, done and advised in plain words.
  /// Medicines and the next visit are never sent: they go in as written. A
  /// part where the AI changed a number, side or removed word stays in the
  /// note's own words and is named in [LetterParts.keptAsWritten].
  ///
  /// [patientContacts] is what the patient record holds: phone, e-mail and
  /// address.
  Future<LetterParts> plainLetter(
    LetterParts parts, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async {
    final sources = [parts.found, parts.done, parts.home];
    if (sources.every((s) => s.isEmpty)) return parts;
    if (patientNames.isNotEmpty &&
        !canMaskNames(sources.expand((s) => s).join('\n'), patientNames)) {
      throw const AiKeptOnDevice();
    }
    final mask = PiiMask(names: patientNames, contacts: patientContacts);
    final sent = [for (final s in sources) mask.mask(s.join('\n'))];
    final reply = await _client.generateJson(
      systemPrompt: _letterPrompt,
      prompt: [
        'FOUND:',
        sent[0],
        '',
        'DONE:',
        sent[1],
        '',
        'HOME:',
        sent[2],
      ].join('\n'),
      schema: Schema.object(
        properties: {
          'found': Schema.string(),
          'done': Schema.string(),
          'home': Schema.string(),
        },
      ),
      timeout: _timeout,
      feature: 'patient_letter',
      maskNames: patientNames,
    );
    final kept = <String>[];
    // A part the note had nothing for is never taken from the model.
    List<String> take(String key, String title, int i) {
      final source = sources[i];
      final value = reply[key];
      if (source.isEmpty || value is! String || value.trim().isEmpty) {
        return source;
      }
      final back = mask.restore(value);
      if (_tokens(value).join() != _tokens(sent[i]).join() ||
          _facts(back).join(' ') != _facts(source.join('\n')).join(' ')) {
        kept.add(title);
        return source;
      }
      return [
        for (final l in back.split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ];
    }

    return parts.copyWith(
      found: take('found', 'What we found', 0),
      done: take('done', 'What was done', 1),
      home: take('home', 'What to do at home', 2),
      keptAsWritten: kept,
    );
  }

  /// [notes] under [template]'s headings. The model only says which heading
  /// each line belongs to; the lines themselves are moved on the device.
  Future<String> layOut(
    String notes,
    VisitTemplate template, {
    List<String> patientNames = const [],
    List<String> patientContacts = const [],
  }) async {
    final lines = noteLines(notes);
    if (lines.isEmpty) return notes;
    if (patientNames.isNotEmpty &&
        !canMaskNames(
          [for (final l in lines) '${l.heading} ${l.line}'].join('\n'),
          patientNames,
        )) {
      throw const AiKeptOnDevice();
    }
    final mask = PiiMask(names: patientNames, contacts: patientContacts);
    final reply = await _client.generateJson(
      systemPrompt:
          'You sort the lines of a clinical note under headings. For every '
          'numbered line, in order, give the number of the heading it belongs '
          'to, or -1 if none fits.',
      prompt: [
        'HEADINGS:',
        for (final (i, h) in template.headings.indexed) '$i. $h',
        '',
        'LINES:',
        for (final (i, l) in lines.indexed)
          '$i. [${mask.mask(l.heading)}] ${mask.mask(l.line)}',
      ].join('\n'),
      schema: Schema.object(
        properties: {'headings': Schema.array(items: Schema.integer())},
      ),
      timeout: _timeout,
      feature: 'note_layout',
      maskNames: patientNames,
    );
    final picked = reply['headings'];
    return layOutNote(
      notes,
      template,
      assigned: picked is List && picked.length == lines.length
          ? [for (final n in picked) n is num ? n.toInt() : -1]
          : null,
    );
  }
}
