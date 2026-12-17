/// The paid second reading of one scanned page, by Sarvam through the
/// `scanExtract` Cloud Function (functions/src/scan-extract.ts). The Sarvam
/// key stays on the server. Page content is never printed.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';

/// Sarvam could not read the page. [message] is fit to show.
class SarvamScanException implements Exception {
  const SarvamScanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The clinic has no page credits left. Callers offer "Buy pages".
class SarvamNoCreditsException extends SarvamScanException {
  const SarvamNoCreditsException() : super('No page credits left.');
}

/// Separate opt-in, because pages go to a second company and cost money.
/// Stored per signed-in user on this device; off until the doctor says yes.
abstract final class SarvamConsent {
  static const _base = 'ai.sarvam.consent.v1';

  static Future<bool> get granted async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(consentKeyFor(_base)) ?? false;
  }

  static Future<void> set(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(consentKeyFor(_base), value);
  }
}

/// A fresh id for one user-started Sarvam read. The server charges once per
/// id and image, so the same id is sent again when that read is retried
/// after a network failure, and a new one for every new tap.
String newSarvamRequestId() => const Uuid().v4();

class SarvamScanReader {
  SarvamScanReader({
    Future<dynamic> Function(String name, Map<String, dynamic> data)? call,
  }) : _call = call ?? CallableClient().call;

  final Future<dynamic> Function(String name, Map<String, dynamic> data) _call;

  /// The server's limit on one picture.
  static const _maxBytes = 5 * 1024 * 1024;

  /// Reads one page. Each call may be charged.
  ///
  /// Throws [AiConsentRequired] when AI is off, [SarvamScanException]
  /// otherwise.
  Future<OcrPage> read(
    Uint8List jpeg, {
    required String clinicId,
    String? requestId,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    if (!await SarvamConsent.granted) {
      throw const SarvamScanException(
        'Sarvam reading is off. Allow it before sending a page to Sarvam.',
      );
    }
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
        'requestId': ?requestId,
      });
    } on CallableException catch (e) {
      if (isNoCredits(e)) throw const SarvamNoCreditsException();
      throw SarvamScanException(messageFor(e));
    } catch (_) {
      throw const SarvamScanException("Couldn't reach CruDoc. Try again.");
    }
    return _page(raw);
  }

  static OcrPage _page(Object? raw) {
    const nothing = SarvamScanException(
      "Sarvam couldn't find anything readable on this page.",
    );
    if (raw is! Map) throw nothing;

    String? text(Object? value) {
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final transcript = text(raw['page_text']) ?? '';
    final lines = [
      for (final line in const LineSplitter().convert(transcript))
        if (line.trim().isNotEmpty) OcrLine(line.trim()),
    ];
    final clinical = raw['clinical_lines'];
    final fields = ReadFields(
      patientName: text(raw['patient_name']),
      age: text(raw['age']),
      gender: text(raw['gender']),
      phone: text(raw['phone']),
      patientId: text(raw['patient_id']),
      documentType: text(raw['document_type']),
      documentDate: text(raw['document_date']),
      clinicalLines: [
        if (clinical is List)
          for (final line in clinical) ?text(line),
      ],
      rewrittenNote: text(raw['note']),
    );
    // The note doesn't count: with nothing read off the page, there is
    // nothing it could be a write-up of.
    final found = [
      fields.patientName,
      fields.age,
      fields.gender,
      fields.phone,
      fields.patientId,
      fields.documentType,
      fields.documentDate,
    ].any((v) => v != null);
    if (lines.isEmpty && fields.clinicalLines.isEmpty && !found) throw nothing;

    return OcrPage(source: OcrSource.sarvam, lines: lines, fields: fields);
  }

  /// The server's refusal for an empty balance: `resource-exhausted` with
  /// details `{code: 'no-credits'}`.
  static bool isNoCredits(CallableException e) =>
      e.code == 'resource-exhausted' &&
      (e.details is Map && (e.details as Map)['code'] == 'no-credits');

  /// The server's sentence where it explains a refusal; our own otherwise.
  static String messageFor(CallableException e) {
    // The plugin and the platforms fill in bare codes ("DEADLINE_EXCEEDED")
    // when the server said nothing; those are not for showing.
    String server(String otherwise) =>
        e.message.trim().contains(' ') ? e.message.trim() : otherwise;

    return switch (e.code) {
      'not-found' || 'unimplemented' => "Sarvam reading isn't set up yet.",
      'unavailable' => 'No internet connection. Try again once you are online.',
      'unauthenticated' => 'Sign in again to continue.',
      'permission-denied' => server(
        "You don't have permission to read pages with Sarvam.",
      ),
      'failed-precondition' => server("Sarvam reading isn't set up yet."),
      'resource-exhausted' => server(
        'Sarvam reading has reached its limit. Try again later.',
      ),
      'deadline-exceeded' => server(
        'Sarvam took too long to read this page. Try again.',
      ),
      'invalid-argument' => server(
        "Sarvam couldn't read this picture. Scan the page again.",
      ),
      _ => "Sarvam couldn't read this page. Try again.",
    };
  }
}
