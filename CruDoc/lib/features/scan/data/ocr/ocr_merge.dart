/// Joins two readings of one page (the Latin and the Devanagari reader) and
/// puts lines in reading order. Pure.
library;

import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';

/// A line is taken as Hindi or Marathi from this share of Devanagari.
const double kMeaningfulDevanagari = 0.3;

/// The share of the letters and digits in [text] that are Devanagari.
double devanagariShare(String text) {
  final (devanagari, other) = _countScripts(text);
  final all = devanagari + other;
  return all == 0 ? 0 : devanagari / all;
}

(int, int) _countScripts(String text) {
  var devanagari = 0;
  var other = 0;
  for (final c in text.runes) {
    // 0964 and 0965 are the danda full stops: punctuation.
    if (c >= 0x0900 && c <= 0x097F && c != 0x0964 && c != 0x0965) {
      devanagari++;
    } else if ((c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0xC0 && c <= 0x24F)) {
      other++;
    }
  }
  return (devanagari, other);
}

/// One stray glyph is a misreading, not Hindi.
bool _readsDevanagari(String text) {
  final (devanagari, other) = _countScripts(text);
  return devanagari >= 2 &&
      devanagari / (devanagari + other) >= kMeaningfulDevanagari;
}

/// One page from two readers. Where their lines lie on each other, the
/// Devanagari reading wins if it is meaningfully Devanagari, otherwise the
/// Latin one; the other reading stays in [OcrLine.alternates]. Lines only one
/// reader saw are kept.
List<OcrLine> mergeReadings(List<OcrLine> latin, List<OcrLine> devanagari) {
  final all = [...latin, ...devanagari];
  final split = latin.length;
  bool isLatin(int i) => i < split;

  // Best-matching pairs first, each line in at most one pair: on a skewed
  // page neighbouring lines overlap too, but never as much as the real pair.
  final candidates = <({int l, int d, double match})>[];
  for (var l = 0; l < split; l++) {
    for (var d = split; d < all.length; d++) {
      final shared = _area(all[l].box.intersect(all[d].box));
      if (shared <= 0) continue;
      final a = _area(all[l].box);
      final b = _area(all[d].box);
      final iou = shared / (a + b - shared);
      if (iou >= 0.4 || shared / math.min(a, b) >= 0.7) {
        candidates.add((l: l, d: d, match: iou));
      }
    }
  }
  candidates.sort((a, b) => b.match.compareTo(a.match));

  final paired = <int>{};
  final dropped = <int>{};
  final alternates = [
    for (final line in all) <String>[...line.alternates],
  ];
  void absorb(int keep, int drop) {
    dropped.add(drop);
    alternates[keep].addAll([all[drop].text, ...alternates[drop]]);
  }

  for (final pair in candidates) {
    if (paired.contains(pair.l) || paired.contains(pair.d)) continue;
    paired.addAll([pair.l, pair.d]);
    // A short Hindi fragment must not replace a whole line.
    var covered = 0.0;
    for (var d = split; d < all.length; d++) {
      covered += _area(all[pair.l].box.intersect(all[d].box));
    }
    final hindi =
        _readsDevanagari(all[pair.d].text) &&
        covered / _area(all[pair.l].box) >= 0.5;
    if (hindi) {
      absorb(pair.d, pair.l);
    } else {
      absorb(pair.l, pair.d);
    }
  }

  // Lines left over: a piece lying inside a kept line of the other reading
  // (one reader split what the other joined) becomes its alternate.
  for (var i = 0; i < all.length; i++) {
    if (paired.contains(i) || dropped.contains(i)) continue;
    int? home;
    var best = 0.0;
    for (var j = 0; j < all.length; j++) {
      if (isLatin(i) == isLatin(j) || dropped.contains(j)) continue;
      final own = _area(all[i].box);
      final inside = own <= 0
          ? 0.0
          : _area(all[i].box.intersect(all[j].box)) / own;
      final twin =
          _plain(all[i].text) == _plain(all[j].text) &&
          _near(all[i].box, all[j].box);
      final fit = twin ? 2.0 : (inside >= 0.7 ? inside : 0.0);
      if (fit > best) {
        best = fit;
        home = j;
      }
    }
    if (home != null) absorb(home, i);
  }

  return inReadingOrder([
    for (var i = 0; i < all.length; i++)
      if (!dropped.contains(i))
        OcrLine(
          all[i].text,
          box: all[i].box,
          confidence: all[i].confidence,
          alternates: _others(all[i].text, alternates[i]),
        ),
  ]);
}

List<String> _others(String text, List<String> readings) => [
  ...{
    for (final r in readings)
      if (r.trim().isNotEmpty && r != text) r,
  },
];

double _area(Rect r) => r.width <= 0 || r.height <= 0 ? 0 : r.width * r.height;

String _plain(String text) => text.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// Whether two lines with the same words are the same line on the page.
bool _near(Rect a, Rect b) {
  if (a.isEmpty || b.isEmpty) return true;
  return (a.center.dy - b.center.dy).abs() <= math.max(a.height, b.height) &&
      a.left < b.right &&
      b.left < a.right;
}

/// Top to bottom, then left to right. Lines whose middles are within half a
/// line height of each other count as one row. Lines without a position keep
/// their order, after the placed ones.
List<OcrLine> inReadingOrder(List<OcrLine> lines) {
  final placed = [
    for (final l in lines)
      if (!l.box.isEmpty) l,
  ]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));
  final rows = <List<OcrLine>>[];
  var middle = 0.0;
  var height = 0.0;
  for (final line in placed) {
    final box = line.box;
    if (rows.isNotEmpty &&
        (box.center.dy - middle).abs() <= 0.5 * math.min(height, box.height)) {
      final row = rows.last..add(line);
      middle += (box.center.dy - middle) / row.length;
      height += (box.height - height) / row.length;
    } else {
      rows.add([line]);
      middle = box.center.dy;
      height = box.height;
    }
  }
  return [
    for (final row in rows)
      ...row..sort((a, b) => a.box.left.compareTo(b.box.left)),
    for (final l in lines)
      if (l.box.isEmpty) l,
  ];
}
