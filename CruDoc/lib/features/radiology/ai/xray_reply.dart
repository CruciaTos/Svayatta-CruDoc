// Reads what a model says it found on an X-ray. The app and
// tool/xray_accuracy.dart share it, so the test measures what dentists see.
// No Flutter.

import 'dart:convert';

/// The kinds the general model is asked for, and is measured on.
const kXrayKinds = ['caries', 'boneLoss', 'periapical', 'impacted'];

/// The findings in a model's answer: a JSON list, or `{"findings": [...]}`,
/// with or without words around it.
///
/// Empty only when the model itself said there is nothing. An answer that is
/// blank, cut off or not understood throws a [FormatException], because
/// "0 findings" would look like a healthy mouth.
List<Map<String, dynamic>> findingsInReply(
  String text, {
  Iterable<String> kinds = kXrayKinds,
}) {
  final start = text.indexOf(RegExp(r'[\[{]'));
  final end = text.lastIndexOf(RegExp(r'[\]}]'));
  if (start < 0 || end < start) {
    throw const FormatException('The AI gave no list.');
  }
  final decoded = jsonDecode(text.substring(start, end + 1));
  final list = decoded is Map ? decoded['findings'] : decoded;
  if (list is! List) throw const FormatException('The AI gave no list.');
  final known = [
    for (final f in list)
      if (f is Map && kinds.contains(f['kind'])) Map<String, dynamic>.from(f),
  ];
  if (list.isNotEmpty && known.isEmpty) {
    throw const FormatException('The AI gave findings that cannot be read.');
  }
  return known;
}
