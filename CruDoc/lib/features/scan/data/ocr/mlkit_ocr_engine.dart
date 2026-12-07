/// Reads pages on Android and iOS with Google ML Kit. The models are part of
/// the app; nothing is sent or downloaded.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'package:doctor_management_app/features/scan/data/ocr/file_ocr_engine.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_config.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_merge.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_orientation.dart';

class MlKitOcrEngine extends FileOcrEngine {
  MlKitOcrEngine({super.temporaryFolder});

  TextRecognizer? _latin;
  TextRecognizer? _devanagari;

  @override
  Future<OcrPass> recognise(String path, int width, int height) async {
    final image = InputImage.fromFilePath(path);
    final directions = <LineDirection>[];
    final latin = <OcrLine>[];
    var devanagari = <OcrLine>[];
    try {
      final recogniser = _latin ??= TextRecognizer(
        script: TextRecognitionScript.latin,
      );
      latin.addAll(
        _lines(await recogniser.processImage(image), width, height, directions),
      );
    } on PlatformException catch (e) {
      debugPrint('[Ocr] ML Kit failed: ${e.code}');
      throw const OcrUnavailableException(
        "This phone couldn't read the page. Try again.",
      );
    } on MissingPluginException {
      throw const OcrUnavailableException(
        "Page reading isn't available on this device.",
      );
    }
    if (kDevanagariOcrBundled) {
      try {
        // The plugin spells it this way.
        final recogniser = _devanagari ??= TextRecognizer(
          script: TextRecognitionScript.devanagiri,
        );
        devanagari = _lines(
          await recogniser.processImage(image),
          width,
          height,
          directions,
        );
      } on PlatformException catch (e) {
        // The Latin reading still stands.
        debugPrint('[Ocr] ML Kit Devanagari failed: ${e.code}');
      }
    }
    return OcrPass(mergeReadings(latin, devanagari), directions: directions);
  }

  /// The lines of [text] on a [width]×[height] picture, adding the way each
  /// one runs to [directions].
  List<OcrLine> _lines(
    RecognizedText text,
    int width,
    int height,
    List<LineDirection> directions,
  ) {
    final lines = <OcrLine>[];
    for (final block in text.blocks) {
      for (final line in block.lines) {
        final words = line.text.trim();
        if (words.isEmpty) continue;
        // The first two corners run along the top of the line, in the
        // direction it reads.
        final corners = line.cornerPoints;
        if (corners.length >= 2 && corners[0] != corners[1]) {
          directions.add((
            degrees: lineDirection(
              Offset(corners[0].x.toDouble(), corners[0].y.toDouble()),
              Offset(corners[1].x.toDouble(), corners[1].y.toDouble()),
            ),
            weight: words.length.toDouble(),
          ));
        }
        lines.add(
          OcrLine(
            words,
            box: fractionOfPage(line.boundingBox, width, height),
            confidence: line.confidence,
          ),
        );
      }
    }
    return lines;
  }

  @override
  Future<void> release() async {
    final open = [?_latin, ?_devanagari];
    _latin = null;
    _devanagari = null;
    for (final recogniser in open) {
      try {
        await recogniser.close();
      } on PlatformException catch (e) {
        debugPrint('[Ocr] ML Kit did not close: ${e.code}');
      } on MissingPluginException {
        // Nothing was ever opened.
      }
    }
  }
}
