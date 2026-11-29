import 'dart:io';

import 'package:flutter/foundation.dart';

import 'mlkit_ocr_engine.dart';
import 'ocr_models.dart';
import 'windows_ocr_engine.dart';

/// The page reader built for this device, or null where there is none. The
/// caller closes it.
OcrEngine? createOcrEngine() {
  if (kIsWeb) return null;
  if (Platform.isAndroid || Platform.isIOS) return MlKitOcrEngine();
  if (Platform.isWindows) return WindowsOcrEngine();
  return null;
}
