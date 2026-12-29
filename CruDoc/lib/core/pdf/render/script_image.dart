import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/core/pdf/render/doc_context.dart';

/// The Indian-script fonts that come with Windows, Android and Apple devices.
const _scriptFonts = [
  'Nirmala UI',
  'Noto Sans Devanagari',
  'Kohinoor Devanagari',
];

/// [s] drawn by the device's own fonts, for scripts the PDF font lacks and the
/// PDF library cannot shape (Devanagari and the like). Null when it cannot be
/// drawn.
Future<DocScriptImage?> rasterizeScript(
  String s, {
  required double maxWidthPt,
  double fontSize = 10,
  FontWeight? weight,
  Color color = const Color(0xFF000000),
  double? lineHeight,
  double scale = 3,
  String? fontFamily,
}) async {
  try {
    final painter = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontSize: fontSize * scale,
          fontWeight: weight,
          color: color,
          height: lineHeight,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamily == null ? null : _scriptFonts,
          fontFeatures: fontFamily == null
              ? null
              : const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    painter.layout(
      maxWidth: maxWidthPt.isFinite ? maxWidthPt * scale : double.infinity,
    );
    final widthPx = painter.width.ceil().clamp(1, 10000);
    final heightPx = painter.height.ceil().clamp(1, 10000);
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), Offset.zero);
    final pic = recorder.endRecording();
    final img = await pic.toImage(widthPx, heightPx);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    pic.dispose();
    img.dispose();
    if (byteData == null) return null;
    return DocScriptImage(
      png: byteData.buffer.asUint8List(),
      widthPt: painter.width / scale,
      heightPt: painter.height / scale,
    );
  } catch (_) {
    return null;
  }
}
