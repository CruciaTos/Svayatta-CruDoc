/// What reading a scanned page gives, whoever read it: the phone or computer
/// itself, or the paid Sarvam reader. Pure data, so the matching and note
/// code can be tested without a device.
library;

import 'dart:typed_data';
import 'dart:ui' show Rect;

/// Who read the page.
enum OcrSource { onDevice, sarvam }

/// One line of text on a page.
class OcrLine {
  const OcrLine(
    this.text, {
    this.box = Rect.zero,
    this.alternates = const [],
    this.confidence,
  });

  final String text;

  /// Where on the upright page, as fractions (0–1) of its width and height.
  /// [Rect.zero] when the reader gives no positions.
  final Rect box;

  /// Other readings of the same line (the other script's recogniser).
  final List<String> alternates;

  /// 0–1 when the engine says (ML Kit on Android); null otherwise.
  final double? confidence;
}

/// Fields a reader picked out itself (Sarvam). Every value is as written on
/// the page; null or empty when the page does not say.
class ReadFields {
  const ReadFields({
    this.patientName,
    this.age,
    this.gender,
    this.phone,
    this.patientId,
    this.documentType,
    this.documentDate,
    this.clinicalLines = const [],
    this.rewrittenNote,
  });

  final String? patientName;
  final String? age;
  final String? gender;
  final String? phone;
  final String? patientId;
  final String? documentType;
  final String? documentDate;

  /// Diagnosis, medicine, result and advice lines, copied as written.
  final List<String> clinicalLines;

  /// The reader's own write-up of the page: clear sentences, one bullet per
  /// line, stating only what the page states.
  final String? rewrittenNote;
}

/// One page, read.
class OcrPage {
  const OcrPage({
    required this.lines,
    this.source = OcrSource.onDevice,
    this.turns = 0,
    this.fields,
  });

  static const empty = OcrPage(lines: []);

  /// In reading order: top to bottom, then left to right.
  final List<OcrLine> lines;
  final OcrSource source;

  /// Quarter turns clockwise the picture needed before it could be read.
  final int turns;
  final ReadFields? fields;

  String get text => lines.map((l) => l.text).join('\n');

  bool get isEmpty => lines.every((l) => l.text.trim().isEmpty);
}

/// This device cannot read pages. [message] is fit to show.
class OcrUnavailableException implements Exception {
  const OcrUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads a page on this device. Nothing leaves it.
abstract interface class OcrEngine {
  Future<OcrPage> read(Uint8List jpeg);

  Future<void> close();
}
