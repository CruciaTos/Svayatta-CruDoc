/// Which way up a page is, judged from which way its lines run and from how
/// readable each try is. Pure: the engines hand in the reading itself.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:doctor_management_app/features/scan/data/ocr/ocr_merge.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';

/// Which way one line runs (degrees clockwise from left-to-right) and how
/// much its word counts (its length).
typedef LineDirection = ({double degrees, double weight});

/// One try at reading a page. Line boxes are fractions of the picture as it
/// was read in that try.
class OcrPass {
  const OcrPass(this.lines, {this.directions = const []});

  final List<OcrLine> lines;
  final List<LineDirection> directions;
}

/// Reads the page turned [turns] quarter turns clockwise, from a contrast
/// enhanced copy when [enhanced].
typedef OcrPassReader = Future<OcrPass> Function(int turns, bool enhanced);

/// The direction from the start of a line to its end, in picture coordinates
/// (y downwards), so positive is clockwise.
double lineDirection(Offset from, Offset to) =>
    math.atan2(to.dy - from.dy, to.dx - from.dx) * 180 / math.pi;

/// The clockwise quarter turns that bring a line running at [degrees] level.
int quarterTurnsFor(double degrees) => -(degrees / 90).round() % 4;

/// The turns most of the writing asks for; null with no lines or no clear
/// majority.
int? turnsFromDirections(Iterable<LineDirection> directions) {
  final votes = [0.0, 0.0, 0.0, 0.0];
  for (final d in directions) {
    if (d.weight > 0 && d.degrees.isFinite) {
      votes[quarterTurnsFor(d.degrees)] += d.weight;
    }
  }
  final total = votes.fold(0.0, (a, b) => a + b);
  if (total == 0) return null;
  for (var turns = 0; turns < 4; turns++) {
    if (votes[turns] >= 0.6 * total) return turns;
  }
  return null;
}

/// [box] (pixels) as fractions of a [width]×[height] picture, kept inside it.
Rect fractionOfPage(Rect box, num width, num height) {
  if (width <= 0 || height <= 0) return Rect.zero;
  double inside(double v) => v.clamp(0.0, 1.0);
  return Rect.fromLTRB(
    inside(box.left / width),
    inside(box.top / height),
    inside(box.right / width),
    inside(box.bottom / height),
  );
}

/// Where a box (as fractions) lands when its picture is turned [turns]
/// quarter turns clockwise.
Rect turnBox(Rect box, int turns) {
  if (box == Rect.zero) return box;
  final Rect(:left, :top, :right, :bottom) = box;
  return switch (turns % 4) {
    1 => Rect.fromLTRB(1 - bottom, left, 1 - top, right),
    2 => Rect.fromLTRB(1 - right, 1 - bottom, 1 - left, 1 - top),
    3 => Rect.fromLTRB(top, 1 - right, bottom, 1 - left),
    _ => box,
  };
}

/// Windows gives boxes in the frame where the text is level. This is the
/// upright rectangle one covers on the picture itself, whose text runs at
/// [degrees] clockwise: the box turned about the picture's middle. In pixels.
Rect boxInPicture(Rect box, double degrees, Size picture) {
  final angle = degrees * math.pi / 180;
  final cos = math.cos(angle);
  final sin = math.sin(angle);
  final middle = Offset(picture.width / 2, picture.height / 2);
  final corners = [
    for (final p in [
      box.topLeft,
      box.topRight,
      box.bottomRight,
      box.bottomLeft,
    ])
      Offset(
        middle.dx + (p.dx - middle.dx) * cos - (p.dy - middle.dy) * sin,
        middle.dy + (p.dx - middle.dx) * sin + (p.dy - middle.dy) * cos,
      ),
  ];
  final xs = corners.map((c) => c.dx);
  final ys = corners.map((c) => c.dy);
  return Rect.fromLTRB(
    xs.reduce(math.min),
    ys.reduce(math.min),
    xs.reduce(math.max),
    ys.reduce(math.max),
  );
}

/// How much of a reading looks like writing.
class Readability {
  const Readability({required this.score, required this.share, this.known = 0});

  /// Plausible words, weighted by the reader's confidence; known words count
  /// for more and bare numbers for less.
  final double score;

  /// The share of all tokens that look like a word or a number.
  final double share;

  /// How many tokens are words found on clinic papers.
  final int known;

  /// Good enough not to try the page another way: nearly all of it looks like
  /// writing, or most of it does and some words are familiar. Upside-down text
  /// can manage the shapes of words, but not familiar ones.
  bool get isGood =>
      score >= 3 && (share >= 0.85 || (share >= 0.6 && known >= 2));
}

Readability readabilityOf(Iterable<OcrLine> lines) {
  var score = 0.0;
  var plausible = 0;
  var tokens = 0;
  var known = 0;
  for (final line in lines) {
    final confidence = line.confidence ?? 1.0;
    for (final raw in line.text.split(RegExp(r'\s+'))) {
      final token = raw.replaceAll(_edges, '');
      if (token.isEmpty) continue;
      tokens++;
      final worth = _worth(token);
      if (worth == null) continue;
      plausible++;
      score += worth * confidence;
      if (_known.contains(token.toLowerCase())) known++;
    }
  }
  return Readability(
    score: score,
    share: tokens == 0 ? 0 : plausible / tokens,
    known: known,
  );
}

/// Punctuation around a token.
final _edges = RegExp(
  r'^[^0-9A-Za-z\u00C0-\u024F\u0900-\u097F]+|'
  r'[^0-9A-Za-z\u00C0-\u024F\u0900-\u097F]+$',
);
final _number = RegExp(
  r'^[0-9\u0966-\u096F]+(?:[.,:/\-][0-9\u0966-\u096F]+)*'
  r'(?:[/\-]?[A-Za-z]{1,4})?$',
);
final _joined = RegExp(r"^[A-Za-z]+(?:['\-./&][A-Za-z]+)*$");
final _cased = RegExp(r'^(?:[A-Z]?[a-z]+|[A-Z]+)$');
final _vowel = RegExp(r'[aeiouy]', caseSensitive: false);
final _consonantRun = RegExp(r'[b-df-hj-np-tv-xz]{5}', caseSensitive: false);

/// Devanagari only, not starting with a vowel sign or other mark.
final _devanagariWord = RegExp(
  r'^(?![\u0900-\u0903\u093A-\u094F\u0951-\u0957\u0962\u0963])'
  r'[\u0900-\u097F\u200C\u200D]{2,}$',
);

/// Words found on clinic papers. Text read upside down looks like words
/// surprisingly often, but almost never like these.
const _known = {
  'address', 'advice', 'after', 'age', 'amount', 'and', 'are', 'at', //
  'batch', 'bds', 'before', 'bill', 'blood', 'bp', 'by', 'cap', 'capsule',
  'care', 'center', 'centre', 'city', 'clinic', 'cold', 'complaint',
  'complaints', 'cough', 'daily', 'date', 'day', 'days', 'diagnosis',
  'doctor', 'dose', 'dr', 'evening', 'exp', 'female', 'fever', 'follow',
  'food', 'for', 'from', 'gm', 'gst', 'height', 'history', 'hospital', 'id',
  'in', 'inj', 'injection', 'invoice', 'is', 'kg', 'lab', 'laboratory',
  'ltd', 'male', 'mbbs', 'md', 'mds', 'medicine', 'mg', 'ml', 'mmhg',
  'mobile', 'month', 'months', 'morning', 'mr', 'mrp', 'mrs', 'ms', 'name',
  'night', 'no', 'normal', 'not', 'of', 'on', 'pain', 'patient', 'phone',
  'prescription', 'pulse', 'pvt', 'qty', 'range', 'rate', 'ref', 'report',
  'result', 'results', 'review', 'rx', 'sex', 'signature', 'sugar', 'syp',
  'syrup', 'tab', 'tablet', 'temp', 'test', 'the', 'times', 'to', 'total',
  'up', 'value', 'water', 'week', 'weeks', 'weight', 'with', 'year', 'years',
};

/// What a token adds to the score; null when it does not look like writing.
double? _worth(String token) {
  if (_known.contains(token.toLowerCase())) return 1.5;
  if (_number.hasMatch(token)) return 0.5;
  if (_devanagariWord.hasMatch(token)) return 1;
  // "x" in "x 5 days", "M" in "45 M": real, but no evidence either way.
  if (token.length == 1) return 'aAiIxXmMfF'.contains(token) ? 0 : null;
  if (token.length > 24 || !_joined.hasMatch(token)) return null;
  if (!_vowel.hasMatch(token) || _consonantRun.hasMatch(token)) return null;
  final parts = token.split(RegExp(r"['\-./&]"));
  return parts.every(_cased.hasMatch) ? 1 : null;
}

/// Too little or too doubtful to be satisfied with.
bool _isFaint(OcrPass pass, Readability read) {
  if (read.score < 3 || read.share < 0.5) return true;
  final sure = [for (final l in pass.lines) ?l.confidence];
  return sure.isNotEmpty && sure.reduce((a, b) => a + b) / sure.length < 0.55;
}

/// Reads a page whichever way up it was scanned.
///
/// The page is read as it is first. It is turned only when its lines clearly
/// run another way, or when that first reading is poor, and the search stops
/// at the first good one. A faint result gets one more try on an enhanced
/// copy, and the better of the two is kept. [read] is never called twice at
/// once.
Future<OcrPage> readUpright(OcrPassReader read) async {
  var best = await read(0, false);
  var bestRead = readabilityOf(best.lines);
  var turns = 0;

  // Next to nothing read: the picture may be too faint to read any way up,
  // so the enhanced copy is tried before turning, not after.
  var enhanced = false;
  var enhanceTried = false;
  if (bestRead.score < 1) {
    enhanceTried = true;
    final pass = await read(0, true);
    final now = readabilityOf(pass.lines);
    if (now.score >= bestRead.score + 1 ||
        pass.lines.length > best.lines.length + 2) {
      best = pass;
      bestRead = now;
      enhanced = true;
    }
  }

  final seen = turnsFromDirections(best.directions);
  final sideways = seen != null && seen != 0;
  final firstGood = bestRead.isGood;
  // A short, clean, level page (a label, a slip) needs no turning.
  final cleanAndLevel =
      seen == 0 && bestRead.share >= 0.8 && bestRead.score >= 1;
  final others = [
    if (sideways) seen,
    if (!firstGood && !cleanAndLevel)
      for (final t in const [1, 3, 2])
        if (t != seen) t,
  ];
  for (final t in others) {
    final pass = await read(t, enhanced);
    final now = readabilityOf(pass.lines);
    // The turn the lines asked for may read a little worse and still be
    // right; a guessed turn has to be clearly better.
    final better = sideways && t == seen
        ? now.score > 0 && now.score >= bestRead.score * 0.8
        : now.score > bestRead.score * 1.25 + 0.5;
    if (!better) continue;
    best = pass;
    bestRead = now;
    turns = t;
    if (now.isGood) break;
  }

  var lines = best.lines;
  if (turns == 0 && sideways && firstGood) {
    // It read well lying on its side but not turned: keep that reading and
    // move its boxes to where they are on the upright page.
    turns = seen;
    lines = [
      for (final l in lines)
        OcrLine(
          l.text,
          box: turnBox(l.box, seen),
          alternates: l.alternates,
          confidence: l.confidence,
        ),
    ];
  } else if (!enhanceTried && _isFaint(best, bestRead)) {
    final pass = await read(turns, true);
    final now = readabilityOf(pass.lines);
    if (now.score > bestRead.score * 1.1 + 0.5) lines = pass.lines;
  }

  final kept = [
    for (final l in lines)
      if (l.text.trim().isNotEmpty) l,
  ];
  return OcrPage(lines: inReadingOrder(kept), turns: kept.isEmpty ? 0 : turns);
}
