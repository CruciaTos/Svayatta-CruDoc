/// Suggests a short note for a scanned page: what kind of document it is, then
/// what it says clinically, in clear bullets. Nothing the page does not say.
library;

import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart';
import 'package:doctor_management_app/features/scan/data/suggest/note_phrasing.dart';
import 'package:doctor_management_app/features/scan/data/suggest/page_facts.dart';

/// A note for [page], or null when there is nothing worth saying.
///
/// A page read on the device is worded to fit [limit]. The paid reader's page
/// has room for all of it ([kSarvamNoteLimit]).
String? suggestNote(
  OcrPage page, {
  Iterable<String> staffNames = const [],
  int limit = kFileNoteLimit,
}) {
  final room = page.source == OcrSource.sarvam
      ? math.max(limit, kSarvamNoteLimit)
      : limit;
  final fields = page.fields;
  final header = _header(page);
  final facts = PageFacts.read(page, staffNames: staffNames);
  // A line naming the patient is never part of a note; what follows a
  // clinical marker on it still is.
  String? unnamed(String line) {
    if (!isNameLine(line) && !facts.isJustTheName(line)) return line;
    final text = plainColons(line);
    final at = clinicalStart(text);
    return at == null || at == 0 ? null : text.substring(at);
  }

  final written = fields?.rewrittenNote?.trim() ?? '';
  if (written.isNotEmpty) {
    final source = [page.text, ...?fields?.clinicalLines].join('\n');
    if (isFaithfulWriteUp(written, source)) {
      final bullets = bulletsOfWriteUp(
        [for (final l in written.split('\n')) ?unnamed(l)].join('\n'),
      );
      final note = fitNote(bullets, header: header, limit: room);
      if (note != null) return note;
    }
  }

  final clinical = [
    for (final c in fields?.clinicalLines ?? const <String>[]) ...c.split('\n'),
  ];
  var bullets = phraseLines([
    for (final line in clinical)
      if (line.trim().isNotEmpty) _usable(unnamed(line.trim())),
  ]);
  if (bullets.isEmpty) {
    bullets = phraseLines(_bodyLines(page, facts));
  }
  return fitNote(bullets, header: header, limit: room);
}

/// A reader's clinical line, or null when it is scrawl or carries a phone.
String? _usable(String? line) =>
    line == null ||
        isGibberish(line) ||
        mobileNumbers(asciiDigits(line)).isNotEmpty
    ? null
    : line;

// ───────────────────────── Scrawl ─────────────────────────

final _alnum = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);
final _punctuation = RegExp('[.,:;\\-–—/()\\[\\]+%&\'"’?!•·°#=<>*↑↓₹µ×।℞]');

const _units = {
  'mmhg',
  'mg',
  'ml',
  'mcg',
  'kg',
  'cm',
  'mm',
  'bpm',
  'cmm',
  'gm',
};

bool _sayable(String word) {
  if (_units.contains(word.toLowerCase())) return true;
  // Short capitals are abbreviations: WBC, TSH, BD, HBsAg.
  if (word.length <= 5 &&
      (word == word.toUpperCase() ||
          RegExp('[A-Z].*[A-Z]').matchAsPrefix(word) != null)) {
    return true;
  }
  if (!RegExp('[aeiouy]', caseSensitive: false).hasMatch(word)) return false;
  if (RegExp('[^aeiouy]{6}', caseSensitive: false).hasMatch(word)) return false;
  // "tRqe": capitals in odd places.
  return word == word.toUpperCase() ||
      word.substring(1) == word.substring(1).toLowerCase() ||
      RegExp(r'^(?:HbA|mIU|eGFR|SpO|[A-Z]?[a-z]+[A-Z][a-z]+$)').hasMatch(word);
}

/// Mostly symbols or unsayable letters: not worth repeating.
bool isGibberish(String text) {
  final compact = text.replaceAll(RegExp(r'\s'), '');
  if (compact.isEmpty) return true;
  final good = _alnum.allMatches(compact).length;
  final odd = compact.length - good - _punctuation.allMatches(compact).length;
  if (good == 0 ||
      odd > compact.length * 0.15 ||
      good < compact.length * 0.45) {
    return true;
  }
  final tokens = text.trim().split(RegExp(r'\s+'));
  final broken = tokens.where(
    (t) => RegExp(r'[~^`{}\\_|]|[A-Za-z][;!?][A-Za-z]').hasMatch(t),
  );
  if (broken.length > tokens.length * 0.3) return true;
  final words = [
    for (final m in RegExp('[A-Za-z]{3,}').allMatches(text)) m[0]!,
  ];
  if (words.isNotEmpty && words.where(_sayable).length * 2 < words.length) {
    return true;
  }
  return tokens.length >= 5 &&
      tokens.where((t) => t.length <= 2).length > tokens.length * 0.7;
}

/// Enough real words to be a sentence of some sort. On a page already known
/// to be clinical ([clinicalPage]), one proper word will do.
bool _meaningful(String text, {required bool clinicalPage}) {
  if (hasDevanagari(text)) {
    return RegExp(r'[ऀ-ॿ]{2,}').allMatches(text).length >= 2;
  }
  final words = [
    for (final m in RegExp('[A-Za-z]{3,}').allMatches(text)) m[0]!,
  ];
  final real = words.where(_sayable).length;
  final needed = clinicalPage && words.any((w) => w.length >= 5) ? 1 : 2;
  return real >= needed && real >= words.length * 0.7;
}

// ───────────────────────── Body ─────────────────────────

RegExp _re(String pattern) => RegExp(pattern, caseSensitive: false);

final _contact = _re(
  r'@|www\.|https?:|(?<![A-Za-z])(?:mob|mobile|phone|tel|ph|fax)(?![A-Za-z])'
  r'.*\d{5}',
);

final _address = _re(
  r'(?<![A-Za-z])(?:address|road|nagar|colony|chowk|lane|street|society|'
  r'apartments?|plot\s*no|taluka|dist)(?![A-Za-z])|पत्ता|(?<![ऀ-ॿ])पता(?![ऀ-ॿ])|'
  r'[A-Za-z]\s*[-–]?\s*[1-9]\d{2}\s?\d{3}\s*\.?$',
);

final _doctorLine = _re(
  r'^\W*(?:dr(?![A-Za-z])|डॉ|डाॅ)|(?<![A-Za-z])(?:ref\.?\s*(?:by|dr)|'
  r'referred\s+by|consultant|signature|signatory|reported\s+by|checked\s+by|'
  r'verified\s+by|reg\.?\s*no)(?![A-Za-z])',
);

final _degrees = RegExp(
  r'(?<![A-Za-z])(?:M\.?B\.?B\.?S|BDS|B\.D\.S|MDS|M\.D\.S|BPTh?|MPTh?|BHMS|'
  r'BAMS|DNB|M\.D|M\.S)(?![A-Za-z])',
);

final _boilerplate = _re(
  r'medico.?legal|not\s+valid|bring\s+this|end\s+of\s+(?:the\s+)?report|'
  r'computer\s+generated|thank\s+you|get\s+well|page\s+\d|timings?|'
  r'(?:opd|clinic)\s+hours|by\s+appointment|closed\s+on|sunday\s+closed',
);

final _dateLine = _re(
  r'^\W*(?:(?:date|dt|time|दिनांक|तारीख)(?![A-Za-z]).*|'
  r'\d{1,2}\s*[/.\-]\s*\d{1,2}\s*[/.\-]\s*\d{2,4}\W*)$',
);

const _columnHeads = {
  'test', 'tests', 'name', 'investigation', 'investigations', 'result', //
  'results', 'value', 'values', 'observed', 'unit', 'units', 'range',
  'reference', 'interval', 'biological', 'bio', 'ref', 'method', 'specimen',
  'sample', 'normal', 'parameter', 'of', 'the',
};

/// A short value that belongs to the label on its left.
final _value = _re(
  r'^\s*(?:[<>]?\d|negative|positive|nil|absent|present|reactive|'
  r'non.?reactive|normal|-\s?ve|\+\s?ve|[HL]$|(?:g|mg|gm)/dl|%)',
);

class _Row {
  _Row(this.index, this.text, this.box);

  final int index;
  String text;
  Rect box;
}

/// Each line's best reading, table cells put back beside their labels.
List<_Row?> _rows(PageFacts facts) {
  final out = <_Row?>[];
  for (final line in facts.lines) {
    final confidence = line.line.confidence;
    final readable = line.readings.where((r) => !isGibberish(r));
    // Lone values ("9.2", "13 - 17") are not scrawl.
    final text = confidence != null && confidence < 0.5
        ? null
        : readable.firstOrNull ??
              line.readings
                  .where((r) => RegExp(r'^[\d\s.,<>%/\-–]+$').hasMatch(r))
                  .firstOrNull;
    final box = line.line.box;
    final before = out.isEmpty ? null : out.last;
    if (text != null &&
        before != null &&
        box != Rect.zero &&
        _value.hasMatch(text) &&
        box.left >= before.box.right - 0.02 &&
        math.min(box.bottom, before.box.bottom) -
                math.max(box.top, before.box.top) >
            0.6 * math.min(box.height, before.box.height)) {
      before
        ..text = '${before.text} $text'
        ..box = before.box.expandToInclude(box);
      continue;
    }
    if (text != null) {
      out.add(_Row(line.index, text, box));
    } else {
      // Keep its words, to know whether the next line leans on them.
      out
        ..add(_Row(-1, line.line.text.trim(), box))
        ..add(null);
    }
  }
  return out;
}

/// A line that is about people, places or paperwork whatever else it says.
bool _details(_Row row, PageFacts facts) {
  final text = row.text;
  final plain = asciiDigits(text);
  return isNameLine(text) ||
      _contact.hasMatch(plain) ||
      mobileNumbers(plain).isNotEmpty ||
      _doctorLine.hasMatch(text) ||
      _degrees.hasMatch(text) ||
      _boilerplate.hasMatch(text) ||
      _dateLine.hasMatch(plain) ||
      facts.identityLines.contains(row.index);
}

bool _letterhead(
  _Row row,
  PageFacts facts, {
  required bool underHeading,
  required bool clinicalPage,
}) {
  final text = row.text;
  final line = facts.lines[row.index];
  final clinical = hasClinicalSignal(text);
  final words = [
    for (final m in RegExp('[A-Za-z]+').allMatches(text)) m[0]!.toLowerCase(),
  ];
  if (words.length > 1 && words.every(_columnHeads.contains)) return true;
  if (_kindIn(text) != null && words.length <= 5 && !text.contains(':')) {
    return true;
  }
  final name = parseName(text);
  if (name != null && facts.isDoctorName(name.words) && words.length <= 4) {
    return true;
  }
  if (clinical) return false;
  if (line.clinic || line.doctor || _address.hasMatch(text)) return true;
  if (facts.names.any(
    (n) => text.toLowerCase().contains(n.name.text.toLowerCase()),
  )) {
    return true;
  }
  // A name or title standing alone near the top.
  if (!underHeading &&
      line.top < 0.3 &&
      words.length <= 4 &&
      RegExp(r"^(?:[A-Z][A-Za-z.'’]*\s*)+$").hasMatch(text)) {
    return true;
  }
  // "Smoking - No" is short, and matters.
  if (isNegated(text) && RegExp('[A-Za-z]{3,}').hasMatch(text)) return false;
  return !underHeading && !_meaningful(text, clinicalPage: clinicalPage);
}

/// The page's clinical lines; null where one was left out.
List<String?> _bodyLines(OcrPage page, PageFacts facts) {
  final out = <String?>[];
  var under = 0;
  var leaning = false;
  final rows = _rows(facts);
  final clinicalPage = rows.any(
    (r) => r != null && r.index >= 0 && hasClinicalSignal(r.text),
  );
  for (final row in rows) {
    if (row == null) {
      out.add(null);
      continue;
    }
    if (row.index < 0) {
      // Unreadable: if it said "no", what follows cannot be trusted alone.
      leaning = takesNextWithIt(row.text);
      continue;
    }
    if (leaning) {
      leaning = takesNextWithIt(row.text);
      out.add(null);
      continue;
    }
    var text = row.text;
    if (isHeading(text)) {
      under = 6;
      out.add(text);
      continue;
    }
    // Part of a sentence ("No history of" / "diabetes") is not judged alone.
    final part =
        out.isNotEmpty && out.last != null && runsOn(out.last!) ||
        _isShortAnswer(text) ||
        takesNextWithIt(text);
    if (_details(row, facts) ||
        !part &&
            _letterhead(
              row,
              facts,
              underHeading: under > 0,
              clinicalPage: clinicalPage,
            )) {
      // "Mr Soham 45/M C/O toothache": keep from the clinical part.
      final at = clinicalStart(text);
      if (at != null && at > 0) {
        text = text.substring(at);
      } else {
        leaning = takesNextWithIt(text);
        under = 0;
        out.add(null);
        continue;
      }
    }
    under--;
    out.add(text);
  }
  return out;
}

bool _isShortAnswer(String text) => RegExp(
  r'^\W*(?:no|not|without|negative|positive|nil|none|absent|present|-\s?ve|'
  r'\+\s?ve|\?+)\W*$',
  caseSensitive: false,
).hasMatch(text);

// ───────────────────────── Kind and date ─────────────────────────

final _kinds = {
  'Discharge summary': _re(r'discharge\s+(?:summary|card)|डिस्चार्ज'),
  'Certificate': _re(
    r'(?:medical|fitness|sickness)\s+certificate|this\s+is\s+to\s+certify|'
    r'^\W*certificate\W*$|प्रमाणपत्र',
  ),
  'Referral letter': _re(
    r'referral\s+(?:letter|note|slip)|reference\s+letter|'
    r'thank\s+you\s+for\s+referring|kindly\s+(?:see\s+and|evaluate)',
  ),
  'Imaging report': _re(
    r'(?:x[\s\-]?ray|usg|ultrasound|ultrasonography|sonography|mri|ct\s?scan|'
    r'radiograph\w*|opg|cbct|mammograph\w*|doppler)\b.*\breport|'
    r'radiology\s+report|department\s+of\s+radiology',
  ),
  'Lab report': _re(
    r'(?:lab|laboratory|pathology|test)\s+report|^\W*(?:ha?ematology|'
    r'biochemistry|complete\s+blood\s+count|lipid\s+profile)\W*$|'
    r'(?:reference|ref\.?)\s+(?:range|interval)|department\s+of\s+pathology',
  ),
  'Prescription': _re(
    r'prescription(?!\s+(?:only|drug))|^\W*(?:rx(?![A-Za-z])|℞)',
  ),
};

final _asksFor = _re(
  r'^\W*(?:adv|advice|advised|plan|review|bring|repeat|get|investigations?|ix)'
  r'(?![A-Za-z])',
);

String? _kindIn(String line) {
  if (_asksFor.hasMatch(line)) return null;
  for (final e in _kinds.entries) {
    if (e.value.hasMatch(line)) return e.key;
  }
  return null;
}

String? _kindOf(OcrPage page, List<String> lines) {
  final said = page.fields?.documentType?.toLowerCase() ?? '';
  for (final (word, kind) in const [
    ('discharge', 'Discharge summary'),
    ('certificate', 'Certificate'),
    ('referral', 'Referral letter'),
    ('imaging', 'Imaging report'),
    ('radiology', 'Imaging report'),
    ('lab', 'Lab report'),
    ('pathology', 'Lab report'),
    ('prescription', 'Prescription'),
  ]) {
    if (said.contains(word)) return kind;
  }
  final found = {for (final l in lines) ?_kindIn(l)};
  // A scan named on one line and its impression on another.
  final scan = lines.any(
    (l) =>
        !_asksFor.hasMatch(l) &&
        _re(
          r'\b(?:x[\s\-]?ray|usg|ultrasound|sonography|mri|ct\s?scan|opg|cbct)\b',
        ).hasMatch(l),
  );
  if (scan && lines.any((l) => _re(r'^\W*impression\b').hasMatch(l))) {
    found.add('Imaging report');
  }
  for (final kind in _kinds.keys) {
    if (found.contains(kind)) return kind;
  }
  final medicines = lines.where(
    (l) => _re(
      r'^\W*(?:\d+[.)]\s*)?(?:tab|cap|syp|syr|inj)(?![A-Za-z])',
    ).hasMatch(l),
  );
  return medicines.length >= 2 ? 'Prescription' : null;
}

final _printedDate = _re(
  r'(?<![\d/.\-])(?:(\d{1,2})\s*[/.\-]\s*(\d{1,2})\s*[/.\-]\s*(?:\d{4}|\d{2})|'
  r'\d{4}-\d{2}-\d{2}|'
  r'\d{1,2}(?:st|nd|rd|th)?[\s\-]+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|'
  r'nov|dec)[a-z]*\.?[,\s\-]+(?:\d{4}|\d{2})|'
  r'(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2},?'
  r'\s+\d{4})(?![\d/\-]|\.\d)',
);

/// The document's date, as printed.
String? _dateOf(OcrPage page, List<String> lines) {
  String? first(String line) {
    for (final m in _printedDate.allMatches(asciiDigits(line))) {
      final day = int.tryParse(m[1] ?? '1')!;
      final month = int.tryParse(m[2] ?? '1')!;
      if (day < 1 || day > 31 || month < 1 || month > 12) continue;
      return line.substring(m.start, m.end);
    }
    return null;
  }

  final said = first(page.fields?.documentDate ?? '');
  if (said != null) return said;
  final other = _re(
    r'\b(?:dob|birth|expiry|exp|next|review|follow|lmp|edd|admission|doa)\b|जन्म',
  );
  final usable = [
    for (final l in lines)
      if (!other.hasMatch(l)) l,
  ];
  final labelled = _re(r'\b(?:date|dt|reported|collected)\b|दिनांक|तारीख');
  for (final line in [...usable.where(labelled.hasMatch), ...usable]) {
    final date = first(line);
    if (date != null) return date;
  }
  return null;
}

/// "Lab report, 12/05/2026", only when the kind is plain.
String? _header(OcrPage page) {
  final lines = [
    for (final l in page.lines)
      if ((l.confidence ?? 1) >= 0.5) plainColons(l.text.trim()),
  ];
  final kind = _kindOf(page, lines);
  if (kind == null) return null;
  final date = _dateOf(page, lines);
  return date == null ? kind : '$kind, $date';
}
