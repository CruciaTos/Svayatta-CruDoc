/// A doctor's short session note (vitals, symptoms, findings, medicines),
/// photographed and read by Sarvam Document AI through the `scanExtract`
/// Cloud Function (kind "session_note", functions/src/scan-extract.ts) into
/// a structured record and a plain-English explanation. The Sarvam key stays
/// on the server; nothing here is printed.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';

/// One vital sign as written: "Blood pressure", "138/88".
class SessionVital {
  const SessionVital(this.name, this.value);

  final String name;
  final String value;
}

/// What Sarvam read off a session note.
class SessionNoteScan {
  const SessionNoteScan({
    this.visitDate = '',
    this.vitals = const [],
    this.complaints = const [],
    this.examination = const [],
    this.diagnosis = const [],
    this.medicines = const [],
    this.tests = const [],
    this.advice = const [],
    this.followUp = '',
    this.writeUp = const [],
    this.explanation = '',
    this.transcript = '',
    this.translatedFrom = const [],
    this.translationIncomplete = false,
  });

  /// The date written on the note, as written.
  final String visitDate;
  final List<SessionVital> vitals;
  final List<String> complaints;
  final List<String> examination;

  /// The doctor's own impression as written; never one the AI suggested.
  final List<String> diagnosis;
  final List<String> medicines;
  final List<String> tests;
  final List<String> advice;
  final String followUp;

  /// The note in full sentences, one per item.
  final List<String> writeUp;

  /// Plain-English explanation; empty when Sarvam didn't write one.
  final String explanation;

  /// The page as written.
  final String transcript;

  /// Languages Sarvam Translate turned into English (codes like "mr-IN").
  final List<String> translatedFrom;

  /// Some lines couldn't be translated and are shown as written.
  final bool translationIncomplete;

  /// "Marathi", "Hindi and Marathi"; empty when nothing was translated.
  String get translatedFromNames {
    final names = [for (final c in translatedFrom) languageName(c)];
    if (names.length <= 1) return names.join();
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  /// Sarvam's language codes, as people say them.
  static String languageName(String code) => switch (code.split('-').first) {
    'hi' => 'Hindi',
    'mr' => 'Marathi',
    'bn' => 'Bengali',
    'gu' => 'Gujarati',
    'kn' => 'Kannada',
    'ml' => 'Malayalam',
    'od' || 'or' => 'Odia',
    'pa' => 'Punjabi',
    'ta' => 'Tamil',
    'te' => 'Telugu',
    'ur' => 'Urdu',
    'as' => 'Assamese',
    'kok' => 'Konkani',
    'ne' => 'Nepali',
    'sa' => 'Sanskrit',
    'sd' => 'Sindhi',
    'mai' => 'Maithili',
    _ => code,
  };

  /// The structured sections that have something in them, in reading order.
  List<(String, List<String>)> get sections => [
    if (complaints.isNotEmpty) ('Symptoms', complaints),
    if (examination.isNotEmpty) ('Examination', examination),
    if (diagnosis.isNotEmpty) ("Doctor's impression", diagnosis),
    if (medicines.isNotEmpty) ('Medicines', medicines),
    if (tests.isNotEmpty) ('Tests advised', tests),
    if (advice.isNotEmpty) ('Advice', advice),
    if (followUp.isNotEmpty) ('Follow-up', [followUp]),
  ];

  bool get isEmpty => vitals.isEmpty && sections.isEmpty;

  /// The structured output as the session note's text: headings on their
  /// own lines and "- " items, the way session notes are written.
  String toNoteText() {
    final out = <String>[];
    if (vitals.isNotEmpty) {
      out.add(
        [
          'Vitals',
          for (final v in vitals) '- ${v.name}: ${v.value}',
        ].join('\n'),
      );
    }
    for (final (title, lines) in sections) {
      out.add([title, for (final l in lines) '- $l'].join('\n'));
    }
    return out.join('\n\n');
  }

  /// A short title for the note: the first symptom, or what was found.
  String get title {
    final first = complaints.isNotEmpty
        ? complaints.first
        : diagnosis.isNotEmpty
        ? diagnosis.first
        : 'Scanned session note';
    return first.length <= 60 ? first : '${first.substring(0, 57)}…';
  }

  /// Several pages as one note, in page order.
  static SessionNoteScan merge(List<SessionNoteScan> pages) {
    if (pages.length == 1) return pages.first;
    List<String> all(List<String> Function(SessionNoteScan p) of) => [
      for (final p in pages) ...of(p),
    ];
    final seen = <String>{};
    final vitals = [
      for (final p in pages)
        for (final v in p.vitals)
          if (seen.add('${v.name}|${v.value}')) v,
    ];
    String first(String Function(SessionNoteScan p) of) =>
        pages.map(of).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    return SessionNoteScan(
      visitDate: first((p) => p.visitDate),
      vitals: vitals,
      complaints: all((p) => p.complaints),
      examination: all((p) => p.examination),
      diagnosis: all((p) => p.diagnosis),
      medicines: all((p) => p.medicines),
      tests: all((p) => p.tests),
      advice: all((p) => p.advice),
      followUp: first((p) => p.followUp),
      writeUp: all((p) => p.writeUp),
      explanation: pages
          .map((p) => p.explanation)
          .where((e) => e.isNotEmpty)
          .join('\n\n'),
      transcript: pages
          .map((p) => p.transcript)
          .where((t) => t.isNotEmpty)
          .join('\n\n'),
      translatedFrom: {for (final p in pages) ...p.translatedFrom}.toList(),
      translationIncomplete: pages.any((p) => p.translationIncomplete),
    );
  }

  /// The function's answer; anything unexpected reads as nothing.
  factory SessionNoteScan.fromMap(Object? raw) {
    if (raw is! Map) return const SessionNoteScan();
    String str(Object? v) => v is String ? v.trim() : '';
    List<String> lines(Object? v) => [
      if (v is List)
        for (final l in v)
          if (str(l).isNotEmpty) str(l),
    ];
    final vitals = raw['vitals'];
    return SessionNoteScan(
      visitDate: str(raw['visit_date']),
      vitals: [
        if (vitals is List)
          for (final v in vitals)
            if (v is Map && str(v['value']).isNotEmpty)
              SessionVital(
                str(v['name']).isEmpty ? 'Other' : str(v['name']),
                str(v['value']),
              ),
      ],
      complaints: lines(raw['complaints']),
      examination: lines(raw['examination']),
      diagnosis: lines(raw['diagnosis']),
      medicines: lines(raw['medicines']),
      tests: lines(raw['tests']),
      advice: lines(raw['advice']),
      followUp: str(raw['follow_up']),
      writeUp: bullets(str(raw['note'])),
      explanation: str(raw['explanation']),
      transcript: str(raw['page_text']),
      translatedFrom: {...lines(raw['translated_from'])}.toList(),
      translationIncomplete: raw['translation_incomplete'] == true,
    );
  }

  /// "• one. • two." or one per line, as separate sentences.
  static List<String> bullets(String note) => [
    for (final part in note.split(RegExp(r'\n|•')))
      if (part.trim().replaceFirst(RegExp(r'^[-*]\s*'), '').isNotEmpty)
        part.trim().replaceFirst(RegExp(r'^[-*]\s*'), ''),
  ];
}

class SarvamSessionNoteReader {
  SarvamSessionNoteReader({
    Future<dynamic> Function(String name, Map<String, dynamic> data)? call,
  }) : _call = call ?? CallableClient().call;

  final Future<dynamic> Function(String name, Map<String, dynamic> data) _call;

  /// The server's limit on one picture.
  static const _maxBytes = 5 * 1024 * 1024;

  /// Reads the pages (each one is two paid Sarvam jobs) into one note.
  ///
  /// Throws [AiConsentRequired] when AI is off, [SarvamScanException]
  /// otherwise (including Sarvam reading not yet allowed on this device).
  Future<SessionNoteScan> read(
    List<Uint8List> pages, {
    required String clinicId,
    String? requestId,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    if (!await SarvamConsent.granted) {
      throw const SarvamScanException(
        'Sarvam reading is off. Allow it before sending a page to Sarvam.',
      );
    }
    final read = <SessionNoteScan>[];
    for (final (index, jpeg) in pages.indexed) {
      if (jpeg.length > _maxBytes) {
        throw const SarvamScanException(
          'This page is too large to send to Sarvam.',
        );
      }
      final Object? raw;
      try {
        raw = await _call('scanExtract', {
          'clinicId': clinicId,
          'imageBase64': base64Encode(jpeg),
          'kind': 'session_note',
          'requestId': ?(requestId == null ? null : '$requestId-$index'),
        });
      } on CallableException catch (e) {
        if (SarvamScanReader.isNoCredits(e)) {
          throw const SarvamNoCreditsException();
        }
        throw SarvamScanException(SarvamScanReader.messageFor(e));
      } catch (_) {
        throw const SarvamScanException("Couldn't reach CruDoc. Try again.");
      }
      read.add(SessionNoteScan.fromMap(raw));
    }
    final note = SessionNoteScan.merge(read);
    if (note.isEmpty) {
      throw const SarvamScanException(
        "Sarvam couldn't find a session note on this page. Scan it again, "
        'flat and in good light.',
      );
    }
    return note;
  }
}
