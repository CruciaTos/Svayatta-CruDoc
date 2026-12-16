import 'dart:convert';

import 'package:flutter/foundation.dart';

Object? _decodeJsonSync(String source) => jsonDecode(source);

/// Decodes [source] on a background isolate when the payload exceeds [threshold].
///
/// Small payloads stay on the caller isolate to avoid isolate spawn overhead
/// while large AI responses, bundled assets, and OCR/API payloads decode off
/// the UI thread.
Future<Object?> decodeJsonInBackground(
  String source, {
  int threshold = 8192,
}) async {
  if (source.length <= threshold) {
    return jsonDecode(source);
  }
  return compute(_decodeJsonSync, source, debugLabel: 'json-decode');
}
