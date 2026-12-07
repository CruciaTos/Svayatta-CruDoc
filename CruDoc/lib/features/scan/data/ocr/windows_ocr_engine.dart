/// Reads pages on Windows with the reader built into Windows
/// (Windows.Media.Ocr, through windows/runner/ocr_channel.cpp). Nothing
/// leaves the computer.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/scan/data/ocr/file_ocr_engine.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_merge.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_orientation.dart';

class WindowsOcrEngine extends FileOcrEngine {
  WindowsOcrEngine({super.temporaryFolder});

  static const _channel = MethodChannel('crudoc/windows_ocr');

  @override
  Future<OcrPass> recognise(String path, int width, int height) async {
    final Map<String, Object?>? reply;
    try {
      reply = await _channel.invokeMapMethod<String, Object?>('recognize', {
        'path': path,
      });
    } on MissingPluginException {
      throw const OcrUnavailableException(
        "Page reading isn't available in this copy of CruDoc.",
      );
    } on PlatformException catch (e) {
      debugPrint('[Ocr] Windows reader failed: ${e.code} ${e.message}');
      throw OcrUnavailableException(
        e.code == 'no_language'
            ? 'Windows has no language for reading pages. In Windows '
                  'Settings, open Time & language, then Language & region, '
                  'add English, and try again.'
            : "This computer couldn't read the page. Try again.",
      );
    }
    if (reply == null) return const OcrPass([]);
    return windowsPass(reply);
  }
}

/// The native reply `{width, height, angle, language, lines}`, with
/// `hindiLines` and `hindiAngle` too where Windows has a Hindi reader.
@visibleForTesting
OcrPass windowsPass(Map<String, Object?> reply) {
  final width = (reply['width'] as num?)?.toDouble() ?? 0;
  final height = (reply['height'] as num?)?.toDouble() ?? 0;
  final directions = <LineDirection>[];

  List<OcrLine> linesOf(Object? raw, Object? angle) {
    final degrees = (angle as num?)?.toDouble();
    final lines = <OcrLine>[];
    for (final item in raw as List<Object?>? ?? const []) {
      final line = item! as Map<Object?, Object?>;
      final text = (line['text'] as String? ?? '').trim();
      if (text.isEmpty) continue;
      double at(String key) => (line[key] as num?)?.toDouble() ?? 0;
      var box = Rect.fromLTWH(at('left'), at('top'), at('width'), at('height'));
      if (degrees != null) {
        directions.add((degrees: degrees, weight: text.length.toDouble()));
        // A small angle is skew, and the level boxes are the better ones. A
        // large one means the page lies on its side: place them on it.
        if (degrees.abs() > 45) {
          box = boxInPicture(box, degrees, Size(width, height));
        }
      }
      lines.add(OcrLine(text, box: fractionOfPage(box, width, height)));
    }
    return lines;
  }

  final main = linesOf(reply['lines'], reply['angle']);
  final hindi = linesOf(reply['hindiLines'], reply['hindiAngle']);
  return OcrPass(mergeReadings(main, hindi), directions: directions);
}
