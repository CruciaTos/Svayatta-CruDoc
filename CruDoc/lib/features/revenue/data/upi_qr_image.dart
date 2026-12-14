import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:barcode/barcode.dart';

/// A square PNG of [data] as a QR code: black modules on white, with a quiet
/// zone around it, so it scans from a chat picture.
Future<Uint8List> upiQrPng(String data, {int size = 900}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final pad = size * 0.08;
  final side = size - pad * 2;
  final paint = ui.Paint()
    ..color = const ui.Color(0xFF000000)
    ..isAntiAlias = false;
  final elements = Barcode.qrCode(
    errorCorrectLevel: BarcodeQRCorrectionLevel.medium,
  ).make(data, width: side, height: side);
  for (final e in elements) {
    if (e is BarcodeBar && e.black) {
      canvas.drawRect(
        ui.Rect.fromLTWH(pad + e.left, pad + e.top, e.width, e.height),
        paint,
      );
    }
  }
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}
