import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/features/scan/data/ocr/mlkit_ocr_engine.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/windows_ocr_engine.dart';

/// The page reader built for this device, or null where there is none. The
/// caller closes it.
OcrEngine? createOcrEngine() {
  if (kIsWeb) return null;
  if (Platform.isAndroid || Platform.isIOS) return MlKitOcrEngine();
  if (Platform.isWindows) return WindowsOcrEngine();
  return null;
}
