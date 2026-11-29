/// What a read page says about who it belongs to: the patient's name where it
/// is labelled or titled, age, sex, phone and record numbers, and which lines
/// belong to doctors and clinics instead.
library;

import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:doctor_management_app/core/utils/search_normalisation.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart';
import 'package:doctor_management_app/features/scan/data/suggest/note_phrasing.dart'
    show hasClinicalSignal;

/// Where on the page a name was found, strongest first.
enum NameSource { field, patientLabel, nameLabel, titled }

/// A patient name as read from a labelled or titled place.
class NameRead {
  const NameRead({
    required this.name,
    required this.source,
    required this.line,
  });

  final ParsedName name;
  final NameSource source;

  /// The line it is on; -1 for a reader's own field.
  final int line;
}

/// A name cut out of a line.
class ParsedName {
  const ParsedName(this.text, this.words, this.titles, {required this.clean});

  /// As written, titles removed.
  final String text;

  /// Comparable words.
  final List<String> words;

  /// The titles that stood in front, comparable.
  final List<String> titles;

  /// Fit to show someone as the name: no digits or garbled words.
  final bool clean;

  bool get isDoctor =>
      titles.any((t) => t == 'dr' || t == 'डॉ' || t == 'डा' || t == 'डाॅ');
}

enum PageGender { male, female }

/// One line and what kind of line it is.
class FactLine {
  FactLine(this.index, this.line, this.readings, this.top);

  final int index;
  final OcrLine line;

  /// The line's text and its other readings, trimmed, colons made plain.
  final List<String> readings;

  /// The line's own text, likewise.
  String get text => plainColons(line.text.trim());

  /// How far down the page, 0–1.
  final double top;

  /// About a doctor: a name on it is not the patient's.
  bool doctor = false;

  /// A clinic, lab or hospital line.
  bool clinic = false;
}

// ───────────────────────── Words ─────────────────────────

/// Words that are never part of a person's name.
const _common = {
  'age', 'sex', 'gender', 'date', 'dt', 'time', 'uhid', 'mrn', 'reg', 'regd', //
  'registration', 'mob', 'mobile', 'ph', 'phone', 'tel', 'contact', 'email',
  'address', 'add', 'opd', 'ipd', 'id', 'no', 'number', 'yrs', 'yr', 'years',
  'year', 'old', 'male', 'female', 'ref', 'referred', 'by', 'dr', 'doctor',
  'consultant', 'physician', 'surgeon', 'collected', 'collection', 'sample',
  'received', 'reported', 'registered', 'printed', 'bill', 'invoice',
  'amount', 'rs', 'inr', 'total', 'paid', 'lab', 'laboratory', 'clinic',
  'hospital', 'centre', 'center', 'diagnostic', 'diagnostics', 'pathology',
  'pathlab', 'radiology', 'imaging', 'medical', 'medicals', 'pharmacy',
  'stores', 'trust', 'institute', 'care', 'dental', 'physiotherapy', 'health',
  'checkup', 'report', 'reports', 'test', 'tests', 'blood', 'urine', 'serum',
  'complete', 'count', 'profile', 'result', 'results', 'value', 'values',
  'range', 'unit', 'units', 'normal', 'reference', 'interval',
  'investigation', 'investigations', 'department', 'summary', 'discharge',
  'certificate', 'prescription', 'name', 'patient', 'patients', 'pt',
  'details', 'information', 'history', 'complaint', 'complaints', 'complains',
  'complaining', 'diagnosis', 'impression', 'findings', 'advice', 'advised',
  'treatment', 'plan', 'medicine', 'medicines', 'tablet', 'tab', 'capsule',
  'cap', 'syrup', 'syp', 'injection', 'inj', 'ointment', 'drops', 'dose',
  'daily', 'once', 'twice', 'morning', 'night', 'evening', 'food', 'before',
  'after', 'review', 'follow', 'followup', 'next', 'visit', 'day', 'days',
  'week', 'weeks', 'month', 'months', 'signature', 'sign', 'stamp', 'seal',
  'road', 'nagar', 'colony', 'near', 'opp', 'opposite', 'floor', 'shop',
  'building', 'society', 'chowk', 'lane', 'street', 'pune', 'mumbai', 'india',
  'maharashtra', 'timing', 'timings', 'sunday', 'monday', 'closed', 'open',
  'the', 'and', 'with', 'for', 'to', 'in', 'on', 'at', 'of', 'is', 'was',
  'are', 'were', 'has', 'had', 'have', 'been', 'this', 'that', 'not', 'nil',
  'from',
  'since',
  'came',
  'seen',
  'denies',
  'feels',
  'pain',
  'fever',
  'cough',
  'cold',
  'tooth',
  'teeth', 'swelling', 'father', 'mother', 'guardian', 'husband', 'wife',
  'relative', 'attendant', 'relation', 'self', 'doctors', 'dear', 'thank',
  'you', 'please', 'type', 'category', 'status', 'ward', 'bed', 'room',
  'mrs', 'mr', 'ms', 'shri', 'smt', 'miss', 'aptt', 'sec', 'control',
  'x', 'ray', 'xray', 'usg', 'mri', 'ct', 'scan', 'ecg', 'abdomen', 'chest',
  'वय', 'लिंग', 'दिनांक', 'तारीख', 'उम्र', 'आयु', 'पत्ता', 'पता', 'मो', //
  'मोबाईल', 'मोबाइल', 'फोन', 'पुरुष', 'महिला', 'स्त्री', 'नाव', 'नांव', 'नाम',
  'रुग्ण', 'रुग्णाचे', 'मरीज', 'रोगी', 'तपासणी', 'अहवाल', 'निदान', 'सल्ला',
  'सलाह', 'तक्रार', 'औषध', 'औषधे', 'दवा', 'डॉक्टर', 'दवाखाना', 'रुग्णालय',
  'अस्पताल', 'क्लिनिक', 'वर्ष', 'वर्षे', 'साल', 'क्रमांक', 'क्र', 'संख्या',
  'का', 'की', 'के', 'आहे', 'है', 'severe', 'mild', 'moderate', 'acute', //
  'chronic', 'stable', 'known', 'case', 'diabetic', 'hypertensive',
};

/// Whether a word, as written, is ordinary page text rather than a name.
bool isCommonWord(String raw) => _common.contains(
  raw.toLowerCase().replaceAll(RegExp(r'^[^a-zऀ-ॿ]+|[^a-zऀ-ॿ]+$'), ''),
);

final _letters = RegExp(r"^[\p{L}\p{M}0-9'’|\-]+$", unicode: true);
final _digit = RegExp(r'[0-9]');
final _edges = RegExp(
  r'^[^\p{L}\p{M}\p{N}|]+|[^\p{L}\p{M}\p{N}|]+$',
  unicode: true,
);

/// Whether a Latin word could be said aloud: a rough test against scrawl.
bool _sayable(String w) =>
    hasDevanagari(w) ||
    w.length < 3 ||
    RegExp('[aeiouy]', caseSensitive: false).hasMatch(w) &&
        !RegExp(r'[^aeiouyAEIOUY]{6}').hasMatch(w);

/// Reads a name from the start of [text], stopping at the next field.
ParsedName? parseName(String text, {double? confidence}) {
  final spaced = text
      .replaceAllMapped(
        RegExp(r'([\p{L}\p{M}]{1,4})\.', unicode: true),
        (m) => '${m[1]}. ',
      )
      .replaceAll(':', ' : ');
  final kept = <String>[];
  final titles = <String>[];
  for (final token in spaced.split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    var raw = token;
    final cut = raw.indexOf(RegExp(r'[(\[{<,;]'));
    final ends = cut >= 0;
    if (cut >= 0) raw = raw.substring(0, cut);
    final word = raw.replaceAll(_edges, '');
    if (word.isEmpty) {
      if (kept.isEmpty && !ends) continue;
      break;
    }
    final low = word.toLowerCase();
    if (kept.isEmpty &&
        (latinTitles.contains(low) || devanagariTitles.contains(word))) {
      titles.add(low);
      continue;
    }
    // "Anil Mehta MDS": the degree is not part of the name.
    if (kept.isNotEmpty && _qualifications.matchAsPrefix(word) != null) break;
    final digits = _digit.allMatches(asciiDigits(word)).length;
    if (raw.contains('/') ||
        digits * 2 >= word.length ||
        isCommonWord(word) ||
        !_letters.hasMatch(word)) {
      break;
    }
    // Keep an initial's full stop.
    kept.add(word.length == 1 && raw.contains('$word.') ? '$word.' : word);
    if (ends || raw.endsWith(',') || kept.length == 5) break;
  }
  // "Soham Boridkar M": the last letter is the sex, not an initial.
  if (kept.length >= 3 && (kept.last == 'M' || kept.last == 'F')) {
    kept.removeLast();
  }
  if (!kept.any((w) => w.replaceAll('.', '').length >= 2)) return null;
  final words = [
    for (final w in kept)
      if (comparableWord(w).isNotEmpty) comparableWord(w),
  ];
  if (words.isEmpty) return null;
  final clean =
      (confidence == null || confidence >= 0.5) &&
      kept.any((w) => w.length >= 3) &&
      kept.every((w) => !_digit.hasMatch(w) && !w.contains('|') && _sayable(w));
  return ParsedName(kept.join(' '), words, titles, clean: clean);
}

// ───────────────────────── Patterns ─────────────────────────

RegExp _re(String pattern) => RegExp(pattern, caseSensitive: false);

/// "Patient", "Patient's Name", "Pt. Name", "Name of Patient".
final _patientLabel = _re(
  r'(?<![A-Za-z])(?:n[a@](?:m|rn)e\s+of\s+(?:the\s+)?p[a@]t[il1|]e[nm]t|'
  r'(?:p[a@]t[il1|]e[nm]t|pt\.?)(?:\s*[’`'
  "'"
  r']\s*s|s)?'
  r'(?:\s*(?:full\s+)?n[a@](?:m|rn)e)?)(?![A-Za-z])',
);

final _patientLabelDevanagari = RegExp(
  r'(?<![ऀ-ॿ])(?:(?:रुग्णा(?:चे|चा|ची)|रोगी\s*(?:का|चे)?|'
  r'मरी(?:ज़?|ज़)\s*(?:का|चे)?|पेश(?:ं|न्)ट(?:चे)?)\s*'
  r'(?:(?:सं)?पूर्ण\s*)?(?:नां?व|नाम)|रुग्ण|रोगी|मरी(?:ज़?|ज़)|पेश(?:ं|न्)ट)'
  r'(?![ऀ-ॿ])',
);

final _bareLabel = _re(r'(?<![A-Za-z])(?:full\s+)?n[a@](?:m|rn)e(?![A-Za-z])');

final _bareLabelDevanagari = RegExp(
  r'(?<![ऀ-ॿ])(?:(?:सं)?पूर्ण\s*)?(?:नां?व|नाम)(?![ऀ-ॿ])',
);

/// After "Patient": these make it another field, not the name.
final _notTheName = _re(
  r'^[\s.:\-–’'
  "'"
  r']*(?:s\s+)?(?:(?:id|no|number|num|reg\w*|type|category|'
  r'address|history|mobile|mob|phone|ph|contact|age|sex|gender|details?|'
  r'info\w*|sign\w*|code|uhid|mrn|source|class|ref\w*|relative|father|'
  r'mother|guardian|attendant|relation|consent|copy|of)(?![A-Za-z])|'
  r'क्र|नंबर|आयडी|संख्या|पंजीकरण|नोंदणी)',
);

final _separator = RegExp(r'^[\s.]*[:\-–—=;]');
final _leading = RegExp(r'^[\s.:\-–—=;|_*]+');

/// Where a line starts talking about a doctor.
final _doctorWords = _re(
  r'(?<![A-Za-z])(?:dr|doctor|consultant|consulting|physician|pathologist|'
  r'radiologist|surgeon|dentist|physiotherapist|ref\.?\s*(?:by|dr)|'
  r'ref\s*[:\-]|referred\s*(?:by|dr|to)?|referring|reported\s+by|'
  r'checked\s+by|verified\s+by|signature|signatory)(?![A-Za-z])|'
  r'(?<![ऀ-ॿ])(?:डॉक्टर|डाक्टर|डॉ|डाॅ|चिकित्सक)',
);

final _qualifications = RegExp(
  r'(?<![A-Za-z])(?:M\.?\s?B\.?\s?B\.?\s?S|[Bb]\.?D\.?S|M\.?D\.?S|B\.?P\.?T(?:h)?|'
  r'M\.?P\.?T(?:h)?|B\.?H\.?M\.?S|B\.?A\.?M\.?S|D\.?N\.?B|M\.D|M\.S|MD|DGO|'
  r'DCH|FRCS|F\.R\.C\.S|MCh)\.?(?![A-Za-z])',
);

final _clinicWords = _re(
  r'(?<![A-Za-z])(?:clinic|hospital|centre|center|labs?|laboratory|'
  r'diagnostics?|path\s?labs?|pathology|polyclinic|nursing\s+home|medicals?|'
  r'pharmacy|stores|imaging|institute|trust|healthcare)(?![A-Za-z])|'
  r'दवाखाना|रुग्णालय|अस्पताल|क्लिनिक|हॉस्पिटल|लॅब|लैब',
);

final _relation = _re(
  r'(?<![A-Za-z])(?:[sdwch]\s*/\s*o|father|mother|guardian|husband|relative|'
  r'attendant|nominee|care\s+of)(?![A-Za-z])|वडिल|पित|आई|माता|पती|पति',
);

/// A "referred by" with the name left for the next line.
final _danglingDoctor = _re(
  r'(?<![A-Za-z])(?:by|doctor|consultant|physician|surgeon|dr\.?|'
  r'ref\.?\s*dr\.?)\s*[:\-–]*\s*$',
);

final _latinTitle = RegExp(
  r'(?<![A-Za-z/])(?:Mr|MR|Mrs|MRS|Ms|MS|Miss|MISS|Master|MASTER|Baby|BABY|'
  r'Shri|SHRI|Shree|Sri|SRI|Smt|SMT|Kum|KUM|Km|mr|mrs|smt|shri)'
  r'(?![A-Za-z/])\.?',
);

final _devanagariTitle = RegExp(
  r'(?<![ऀ-ॿ])(?:श्रीमती|श्रीमति|श्री|कु|कुं|सौ|चि)(?![ऀ-ॿ])\.?',
);

final _drTitle = _re(
  r'(?<![A-Za-z])dr(?![A-Za-z])\.?|(?<![ऀ-ॿ])(?:डॉ|डाॅ|डा)(?![ऀ-ॿ])\.?',
);

final _ageLabelled = _re(
  r'(?:(?<![A-Za-z])age|(?<![ऀ-ॿ])(?:वय|उम्र|आयु))(?![A-Za-zऀ-ॿ])'
  r'\s*(?:[/&|,]\s*(?:sex|gender|लिंग))?\s*(?:\([^)\d]*\))?\s*[:\-–=.]*\s*'
  r'(?:(?:male|female|m|f)\s*[/|,]\s*)?(\d{1,3})(?![\d])'
  r'\s*(months?|mths?|mon|महिने|महीने|माह|days?|दिवस|दिन)?',
);

final _ageThenSex = _re(
  r'(?<![\d/.\-])(\d{1,3})\s*(?:y(?:rs?|ears?)?\.?|वर्षे|वर्ष|साल)?\s*'
  r'[/\\|,]\s*(male|female|m|f|पुरुष|महिला|स्त्री)(?![A-Za-z])',
);

final _sexThenAge = _re(
  r'(?<![A-Za-z])(male|female|m|f)\s*[/\\|,]\s*(\d{1,3})\s*'
  r'(?:y(?:rs?|ears?)?)?(?![\d/.\-])',
);

final _ageInYears = _re(
  r'(?<![\d.])(\d{1,3})\s*(?:yrs?\.?|years?\s+old|वर्षे|वर्ष|साल)(?![A-Za-z])',
);

final _duration = _re(
  r'(?:since|for|last|past|from|of|h\s*/\s*o|[x×]|after|every)\s*$',
);

final _sexLabelled = _re(
  r'(?:(?<![A-Za-z])(?:sex|gender)|लिंग)\s*[:\-–=.]*\s*'
  r'(male|female|m|f|पुरुष|महिला|स्त्री)(?![A-Za-z])(?!\s*/\s*(?:m|f))',
);

final _sexAlone = _re(
  r'(?<![A-Za-z])(male|female)(?![A-Za-z])(?!\s*/)|'
  r'(?<![ऀ-ॿ])(पुरुष|महिला|स्त्री)(?![ऀ-ॿ])',
);

final _idLabel = _re(
  r'(?:(?<![A-Za-z])(?:patient\s*(?:id|no|number|code|reg(?:istration|n)?\.?'
  r'\s*(?:no|number|id)?)|pt\.?\s*(?:id|no)|uhid(?:\s*(?:no|number|id))?|'
  r'u\.h\.i\.d\.?|mrn(?:\s*no)?|m\.?r\.?\s*(?:no|number|#)|pid|'
  r'reg(?:d|n|istration)?\.?\s*(?:no|number|id)|opd\s*(?:reg\.?\s*)?(?:no|id)|'
  r'ipd\s*(?:no|id)|case\s*(?:paper\s*)?(?:no|id)|file\s*no)(?![A-Za-z])|'
  r'(?:रुग्ण|नोंदणी|पंजीकरण|केस)\s*(?:क्रमांक|क्र|संख्या|नंबर))'
  r'\s*\.?\s*[:\-–#=.]*\s*',
);

final _idValue = RegExp(r'^[A-Za-z0-9][A-Za-z0-9\-/_.]*');

final _abha = RegExp(
  r'(?<!\d)\d{2}[\s\-]?\d{4}[\s\-]?\d{4}[\s\-]?\d{4}(?![\s\-]?\d)',
);

/// A record number as compared: letters an OCR takes for digits evened out.
String recordKey(String id) => id
    .toLowerCase()
    .replaceAll(RegExp('[^a-z0-9]'), '')
    .replaceAll('o', '0')
    .replaceAll(RegExp('[il]'), '1');

/// The Indian mobile numbers written in [text].
Set<String> mobileNumbers(String text) {
  final out = <String>{};
  for (final run in RegExp(r'\+?\d[\d \-]{8,}\d').allMatches(text)) {
    final groups = run[0]!
        .split(RegExp(r'[^0-9]+'))
        .where((g) => g.isNotEmpty)
        .toList();
    var start = 0;
    while (start < groups.length) {
      var digits = '';
      var next = start + 1;
      for (var end = start; end < groups.length; end++) {
        digits += groups[end];
        if (digits.length > 12) break;
        // "+91 9876 5432 10": still short of the whole number.
        if (groups[start] == '91' && digits.length < 12) continue;
        var number = digits;
        if (number.length == 12 && number.startsWith('91')) {
          number = number.substring(2);
        } else if (number.length == 11 && number.startsWith('0')) {
          number = number.substring(1);
        }
        if (number.length == 10 && RegExp('^[6-9]').hasMatch(number)) {
          out.add(number);
          next = end + 1;
          break;
        }
      }
      start = next;
    }
  }
  return out;
}

PageGender? genderOf(String? value) {
  final v = (value ?? '').trim().toLowerCase();
  if (v.startsWith('m') || v == 'पुरुष') return PageGender.male;
  if (v.startsWith('f') || v == 'महिला' || v == 'स्त्री') {
    return PageGender.female;
  }
  return null;
}

/// A caption that can only be asking for the patient's name.
final _nameCaption = RegExp(
  r'(?<![A-Za-z])(?:p[a@]t[il1|]e[nm]t|pt\.?)(?:\s*[’'
  "'"
  r']?s)?\s*'
  r'(?:full\s+)?n[a@](?:m|rn)e(?![A-Za-z])|'
  r'(?<![A-Za-z])n[a@](?:m|rn)e\s+of\s+(?:the\s+)?patient|'
  r'^\W*(?:full\s+)?n[a@](?:m|rn)e\s*[:\-–=]|'
  r'(?:रुग्णा(?:चे|चा|ची)|रोगी\s*(?:का|चे)?|मरी(?:ज\u093C?|\u095B)\s*(?:का|चे)?|'
  r'पेश(?:ं|न्)ट(?:चे)?)\s*(?:(?:सं)?पूर्ण\s*)?(?:नां?व|नाम)|'
  r'^[^\u0900-\u097FA-Za-z]*(?:(?:सं)?पूर्ण\s*)?(?:नां?व|नाम)\s*[:\-–=]',
  caseSensitive: false,
);

/// A line that gives the patient's name: never part of a note.
bool isNameLine(String line) {
  final text = plainColons(line);
  if (_nameCaption.hasMatch(text)) return true;
  // "Patient: Soham Boridkar", but not "Patient: c/o fever" or
  // "Patient: Severe pain".
  for (final pattern in [_patientLabel, _patientLabelDevanagari]) {
    for (final m in pattern.allMatches(text)) {
      final after = text.substring(m.end);
      if (!_separator.hasMatch(after) || _notTheName.hasMatch(after)) continue;
      final value = after.replaceFirst(_leading, '');
      final name = parseName(value);
      if (name != null &&
          !hasClinicalSignal(name.text) &&
          (name.titles.isNotEmpty ||
              name.text
                  .split(' ')
                  .any(
                    (w) => hasDevanagari(w) || w[0] != w[0].toLowerCase(),
                  ))) {
        return true;
      }
    }
  }
  return false;
}

/// Words that make a line a running sentence, or about someone else: a name
/// beside one is not a name on its own.
const _sentenceWords = {
  'the', 'and', 'with', 'for', 'to', 'in', 'on', 'at', 'of', 'is', 'was', //
  'are', 'were', 'has', 'had', 'have', 'been', 'this', 'that', 'not', 'from',
  'since', 'came', 'come', 'comes', 'seen', 'see', 'denies', 'feels', 'by',
  'ref', 'referred', 'call', 'called', 'tell', 'told', 'ask', 'asked', 'send',
  'sent', 'give', 'given', 'meet', 'met', 'bring', 'brought', 'take', 'taken',
  'will', 'shall', 'can', 'may', 'should', 'would', 'his', 'her', 'him', 'my',
  'our', 'your', 'their', 'he', 'she', 'they', 'we', 'you', 'it', 'an', 'if',
  'or', 'but', 'as', 'be', 'so', 'do', 'did', 'does', 'please', 'dear',
  'thank', 'thanks', 'regards', 'sincerely', 'said', 'says', 'who', 'whom',
  'brother', 'sister', 'son', 'daughter', 'wife', 'uncle', 'aunt', 'friend',
  'father', 'mother', 'guardian', 'husband', 'relative', 'attendant',
  'का', 'की', 'के', 'को', 'ने', 'से', 'में', 'और', 'है', 'आहे', 'आणि', 'ला',
  // An address: "Gandhi Road" is nobody.
  'road', 'rd', 'nagar', 'colony', 'chowk', 'lane', 'street', 'marg', 'peth',
  'floor', 'shop', 'building', 'society', 'complex', 'plaza', 'apartment',
  'flat', 'wing', 'sector', 'near', 'opp', 'opposite',
};

/// Words that sit beside a name on a label or a file: "OPG Omkar".
const _besideNames = {
  'xray', 'opg', 'iopa', 'rvg', 'cbct', 'ct', 'mri', 'usg', 'ecg', 'scan', //
  'report', 'reports', 'photo', 'photos', 'file', 'rx', 'lab', 'case', 'new',
  'old', 'pre', 'post', 'op', 'upper', 'lower', 'left', 'right', 'front',
  'back', 'side', 'jaw', 'arch', 'model', 'notes', 'note', 'record', 'records',
  'sir', 'madam', 'ji', 'jan', 'feb', 'mar', 'apr', 'jun', 'jul', 'aug', 'sep',
  'oct', 'nov', 'dec', 'molar', 'molars', 'premolar', 'incisor', 'canine',
  'crown', 'bridge', 'denture', 'implant', 'gum', 'gums', 'tongue', 'lip',
  'palate', 'cheek', 'mandible', 'maxilla', 'knee', 'shoulder', 'hip',
  'spine', 'neck', 'ankle', 'elbow', 'wrist', 'remarks', 'vitals', 'consent',
  'receipt', 'estimate', 'copy', 'examination', 'chief', 'referral',
};

final _writtenDate = RegExp(r'\d{1,4}\s*[./\-]\s*\d{1,2}\s*[./\-]\s*\d{1,4}');
final _xRay = RegExp(r'(?<![A-Za-z])x\s*-?\s*ray', caseSensitive: false);
final _betweenWords = RegExp(
  r'''[\s.,;:()\[\]{}<>|/\\+&–—\-_=*#•·~!?"'‘’“”`^]+''',
);
final _valueFollows = RegExp(r'[:=\-–]\s*$');

// ───────────────────────── Reading the page ─────────────────────────

/// Everything about identity a page says.
class PageFacts {
  PageFacts._(this.lines, this._staff, this._oneWordStaff);

  final List<FactLine> lines;

  /// Names from labelled or titled places, strongest first.
  final names = <NameRead>[];
  int? age;
  PageGender? gender;
  final phones = <String>{};

  /// As [recordKey] gives them.
  final patientIds = <String>{};
  final abhaNumbers = <String>{};

  /// Lines that give the patient's details rather than anything clinical.
  final identityLines = <int>{};

  final List<List<String>> _staff;

  /// Members of staff known by a single word, which is then their whole name.
  final Set<String> _oneWordStaff;

  /// Staff, and anyone the page calls a doctor.
  final _doctors = <List<String>>[];

  /// Whether these words name a member of staff or a doctor on the page.
  bool isDoctorName(List<String> words) =>
      _matchesAny(words, _staff) || _matchesAny(words, _doctors);

  static bool _matchesAny(List<String> words, List<List<String>> people) {
    for (final person in people) {
      if (person.length == 1 || words.length == 1) {
        if (words.join(' ') == person.join(' ')) return true;
        continue;
      }
      final a = alignName(words, person);
      if ((a.shape == NameShape.full && a.value >= 0.85) ||
          (a.shape == NameShape.initials && a.value >= 0.65)) {
        return true;
      }
    }
    return false;
  }

  /// Whether [line] is little more than a name read as the patient's.
  bool isJustTheName(String line) {
    final text = plainColons(line).toLowerCase();
    final length = text.trim().split(RegExp(r'\s+')).length;
    return names.any(
      (n) =>
          text.contains(n.name.text.toLowerCase()) &&
          length <= n.name.words.length + 3,
    );
  }

  /// The words that stand as a name with no label: a line, or a short phrase,
  /// with one word that could be a name and nothing that makes it a sentence.
  /// Never from a doctor's, referrer's or clinic's line. Comparable.
  Set<String> loneNames() {
    final found = <String>{};
    for (final l in lines) {
      if (l.doctor || l.clinic) continue;
      final confidence = l.line.confidence;
      if (confidence != null && confidence < 0.5) continue;
      final above = l.index > 0 ? lines[l.index - 1].text : '';
      // A value left for the next line: "Father's name" / "Omkar".
      if (_valueFollows.hasMatch(above) || _relation.hasMatch(above)) continue;
      final wordsAbove = [
        for (final w in above.split(_betweenWords))
          if (w.isNotEmpty) w.toLowerCase(),
      ];
      if (wordsAbove.isNotEmpty && _sentenceWords.contains(wordsAbove.last)) {
        continue;
      }
      for (final reading in l.readings) {
        final name = _loneName(reading);
        if (name == null) continue;
        final (raw, word) = name;
        // The last word of a sentence that ran on.
        if (wordsAbove.length >= 4 &&
            raw[0] == raw[0].toLowerCase() &&
            raw[0] != raw[0].toUpperCase()) {
          continue;
        }
        if (!_oneWordStaff.contains(word)) found.add(word);
      }
    }
    return found;
  }

  /// The one possible name in [reading], as written and comparable.
  static (String, String)? _loneName(String reading) {
    if (_relation.hasMatch(reading) ||
        _bareLabel.hasMatch(reading) ||
        _bareLabelDevanagari.hasMatch(reading)) {
      return null;
    }
    var text = asciiDigits(reading).replaceAll(_writtenDate, ' ');
    for (final detail in [
      _ageLabelled,
      _ageThenSex,
      _sexThenAge,
      _ageInYears,
      _sexLabelled,
      _sexAlone,
    ]) {
      text = text.replaceAll(detail, ' ');
    }
    text = text.replaceAll(_xRay, ' xray ');
    (String, String)? name;
    var words = 0;
    for (final token in text.split(_betweenWords)) {
      final word = comparableWord(token);
      if (word.isEmpty ||
          _digit.allMatches(word).length * 2 >= word.length ||
          latinTitles.contains(word) ||
          devanagariTitles.contains(token)) {
        continue;
      }
      final low = token.toLowerCase();
      if (_sentenceWords.contains(low)) return null;
      // A phrase longer than this is writing, not a name.
      if (++words > 4) return null;
      if (_besideNames.contains(low) ||
          isCommonWord(token) ||
          hasClinicalSignal(token)) {
        continue;
      }
      // An initial or a second name: not one name on its own.
      if (word.length < 2 || name != null) return null;
      name = (token, word);
    }
    return name;
  }

  /// The patient's name to offer for "Add patient"; null when unsure.
  String? get readName {
    for (final source in NameSource.values) {
      for (final n in names) {
        if (n.source == source && n.name.clean) return n.name.text;
      }
    }
    return null;
  }

  factory PageFacts.read(
    OcrPage page, {
    Iterable<String> staffNames = const [],
    Iterable<String> ownPhones = const [],
  }) {
    final count = page.lines.length;
    final lines = <FactLine>[
      for (var i = 0; i < count; i++)
        FactLine(
          i,
          page.lines[i],
          [
            for (final r in [page.lines[i].text, ...page.lines[i].alternates])
              if (r.trim().isNotEmpty) plainColons(r.trim()),
          ],
          page.lines[i].box == Rect.zero
              ? (count < 2 ? 0 : i / (count - 1))
              : page.lines[i].box.top,
        ),
    ];
    final facts = PageFacts._(
      lines,
      [
        for (final s in staffNames)
          if (nameWords(s).isNotEmpty) nameWords(s),
      ],
      {
        for (final s in staffNames)
          if (!s.trim().contains(RegExp(r'[\s.]'))) comparableWord(s.trim()),
      },
    );
    facts
      .._markLines()
      .._findLabelledNames()
      .._findTitledNames()
      .._findFieldName(page.fields)
      .._findAgeAndSex(page.fields)
      .._findNumbers(page.fields, {
        for (final p in ownPhones) normalizePhoneDigits(p),
      });
    return facts;
  }

  void _markLines() {
    for (final l in lines) {
      for (final r in l.readings) {
        if (_doctorWords.hasMatch(r) || _qualifications.hasMatch(r)) {
          l.doctor = true;
        }
        if (_clinicWords.hasMatch(r)) l.clinic = true;
        for (final m in _drTitle.allMatches(r)) {
          // "Patient: Dr. Anil Joshi" is a patient who is a doctor.
          if (_patientLabel.hasMatch(r.substring(0, m.start)) ||
              _patientLabelDevanagari.hasMatch(r.substring(0, m.start))) {
            continue;
          }
          final name = parseName(r.substring(m.start));
          if (name != null) _doctors.add(name.words);
        }
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final text = lines[i].text;
      // "Referred by" / "Anil Mehta".
      if (i + 1 < lines.length && _danglingDoctor.hasMatch(text)) {
        lines[i + 1].doctor = true;
        final name = parseName(lines[i + 1].text);
        if (name != null) _doctors.add(name.words);
      }
      // "Anil Mehta" / "M.B.B.S., M.D.".
      if (i > 0 &&
          _qualifications.matchAsPrefix(text) != null &&
          lines[i - 1].text.split(RegExp(r'\s+')).length <= 5) {
        lines[i - 1].doctor = true;
        final name = parseName(lines[i - 1].text);
        if (name != null) _doctors.add(name.words);
      }
    }
  }

  /// The line beside [i] on the right, then the one under it.
  List<FactLine> _neighbours(int i) {
    final box = lines[i].line.box;
    if (box == Rect.zero) {
      return [if (i + 1 < lines.length) lines[i + 1]];
    }
    FactLine? right;
    FactLine? below;
    for (final other in lines) {
      final b = other.line.box;
      if (other.index == i || b == Rect.zero) continue;
      final overlap = math.min(box.bottom, b.bottom) - math.max(box.top, b.top);
      if (overlap > 0.5 * math.min(box.height, b.height)) {
        if (b.left >= box.right - 0.02 &&
            (right == null || b.left < right.line.box.left)) {
          right = other;
        }
      } else if (b.top >= box.top + box.height * 0.5 &&
          b.top - box.bottom <= box.height * 2.5 &&
          (b.left < box.right && b.right > box.left ||
              (b.left - box.left).abs() < 0.15) &&
          (below == null || b.top < below.line.box.top)) {
        below = other;
      }
    }
    return [?right, ?below];
  }

  void _findLabelledNames() {
    for (final l in lines) {
      for (final text in l.readings) {
        final taken = <(int, int)>[];
        for (final pattern in [_patientLabel, _patientLabelDevanagari]) {
          for (final m in pattern.allMatches(text)) {
            taken.add((m.start, m.end));
            _readLabel(l, text, m, patient: true);
          }
        }
        for (final pattern in [_bareLabel, _bareLabelDevanagari]) {
          for (final m in pattern.allMatches(text)) {
            if (taken.any((t) => m.start < t.$2 && m.end > t.$1)) continue;
            _readLabel(l, text, m, patient: false);
          }
        }
      }
    }
    names.sort((a, b) => a.source.index.compareTo(b.source.index));
  }

  void _readLabel(FactLine l, String text, Match m, {required bool patient}) {
    final before = text.substring(0, m.start).trimRight();
    final after = text.substring(m.end);
    if (_notTheName.hasMatch(after)) return;
    final separated = _separator.hasMatch(after);
    if (!patient) {
      // "Test Name", "Father's name", "Drug name" are someone else's.
      if (before.isNotEmpty) {
        if (RegExp(r'[A-Za-zऀ-ॿ]$').hasMatch(before)) return;
        final last = RegExp(
          r'([A-Za-zऀ-ॿ]+)[^A-Za-zऀ-ॿ]*$',
        ).firstMatch(before)?[1];
        if (last != null &&
            (_relation.hasMatch(last) ||
                _doctorWords.hasMatch(last) ||
                _clinicWords.hasMatch(last) ||
                RegExp(
                  r'^(?:test|drug|medicine|brand|generic|product|company|'
                  r'investigation|s)$',
                  caseSensitive: false,
                ).hasMatch(last))) {
          return;
        }
        if (!separated) return;
      }
      if (_doctorWords.hasMatch(before) ||
          _clinicWords.hasMatch(before) ||
          _relation.hasMatch(before)) {
        return;
      }
      if (l.index > 0 && _danglingDoctor.hasMatch(lines[l.index - 1].text)) {
        return;
      }
    }

    var value = after.replaceFirst(_leading, '');
    var at = l;
    var name = parseName(value, confidence: l.line.confidence);
    if (value.trim().isEmpty) {
      for (final next in _neighbours(l.index)) {
        for (final reading in next.readings) {
          final candidate = parseName(
            reading.replaceFirst(_leading, ''),
            confidence: next.line.confidence,
          );
          if (candidate == null) continue;
          if (_relation.hasMatch(reading) ||
              _clinicWords.hasMatch(reading) ||
              _qualifications.hasMatch(reading)) {
            continue;
          }
          name = candidate;
          at = next;
          value = reading;
          break;
        }
        if (name != null) break;
      }
    }
    if (name == null) {
      if (separated && !hasClinicalSignal(value)) identityLines.add(l.index);
      return;
    }
    // "The patient was seen": a word after "Patient" needs to look like a name.
    if (patient && !separated && at == l && name.titles.isEmpty) {
      final looksLikeOne = name.text
          .split(' ')
          .every((w) => hasDevanagari(w) || w[0] == w[0].toUpperCase());
      if (!looksLikeOne) return;
    }
    // "Patient: toothache since Monday" is about the patient, not a name.
    if (patient && name.titles.isEmpty && hasClinicalSignal(name.text)) return;
    if (!patient && (name.isDoctor || isDoctorName(name.words))) return;
    identityLines
      ..add(l.index)
      ..add(at.index);
    _addName(
      NameRead(
        name: name,
        source: patient ? NameSource.patientLabel : NameSource.nameLabel,
        line: at.index,
      ),
    );
  }

  void _addName(NameRead read) {
    final key = read.name.words.join(' ');
    if (names.any((n) => n.name.words.join(' ') == key)) return;
    names.add(read);
  }

  void _findTitledNames() {
    for (final l in lines) {
      if (l.clinic) continue;
      for (final text in l.readings) {
        for (final pattern in [_latinTitle, _devanagariTitle]) {
          for (final m in pattern.allMatches(text)) {
            final before = text.substring(0, m.start);
            if (_relation.hasMatch(before) ||
                _doctorWords.hasMatch(before) ||
                (before.trim().isEmpty &&
                    l.index > 0 &&
                    _danglingDoctor.hasMatch(lines[l.index - 1].text))) {
              continue;
            }
            final name = parseName(
              text.substring(m.start),
              confidence: l.line.confidence,
            );
            if (name == null || name.isDoctor || isDoctorName(name.words)) {
              continue;
            }
            final first = name.text[0];
            if (!hasDevanagari(first) && first != first.toUpperCase()) {
              continue;
            }
            if (text.split(RegExp(r'\s+')).length <= 7) {
              identityLines.add(l.index);
            }
            _addName(
              NameRead(name: name, source: NameSource.titled, line: l.index),
            );
          }
        }
      }
    }
  }

  void _findFieldName(ReadFields? fields) {
    final value = fields?.patientName?.trim() ?? '';
    if (value.isEmpty) return;
    final name = parseName(value);
    if (name == null) return;
    final labelled = names.any(
      (n) =>
          n.source == NameSource.patientLabel &&
          alignName(name.words, n.name.words).shape == NameShape.full,
    );
    if (!labelled) {
      if (name.isDoctor || _matchesAny(name.words, _staff)) return;
      // Only ever written on a doctor's line.
      final on = lines.where(
        (l) => l.readings.any(
          (r) => r.toLowerCase().contains(name.text.toLowerCase()),
        ),
      );
      if (on.isNotEmpty && on.every((l) => l.doctor)) return;
    }
    names.insert(0, NameRead(name: name, source: NameSource.field, line: -1));
  }

  void _findAgeAndSex(ReadFields? fields) {
    int? labelled;
    int? paired;
    int? bare;
    PageGender? sexLabelled;
    PageGender? sexPaired;
    final sexAlone = <PageGender>{};
    for (final l in lines) {
      for (final reading in l.readings) {
        final text = asciiDigits(reading);
        var isDetail = false;
        final a = _ageLabelled.firstMatch(text);
        if (a != null) {
          // Months or days old: under a year.
          labelled ??= a[2] == null ? int.parse(a[1]!) : 0;
          isDetail = true;
        }
        final p = _ageThenSex.firstMatch(text);
        if (p != null) {
          paired ??= int.parse(p[1]!);
          sexPaired ??= genderOf(p[2]);
          isDetail = true;
        }
        final q = _sexThenAge.firstMatch(text);
        if (q != null) {
          paired ??= int.parse(q[2]!);
          sexPaired ??= genderOf(q[1]);
          isDetail = true;
        }
        for (final y in _ageInYears.allMatches(text)) {
          if (!_duration.hasMatch(text.substring(0, y.start))) {
            bare ??= int.parse(y[1]!);
          }
        }
        final s = _sexLabelled.firstMatch(text);
        if (s != null) {
          sexLabelled ??= genderOf(s[1]);
          isDetail = true;
        }
        if (!l.clinic && !l.doctor) {
          for (final g in _sexAlone.allMatches(text)) {
            final found = genderOf(g[1] ?? g[2]);
            if (found != null) sexAlone.add(found);
          }
        }
        if (isDetail && text.split(RegExp(r'\s+')).length <= 8) {
          identityLines.add(l.index);
        }
      }
    }
    final given = RegExp(
      r'\d{1,3}',
    ).firstMatch(asciiDigits(fields?.age ?? ''))?[0];
    final givenInMonths = RegExp(
      'month|day|महिन|महीन|दिन',
      caseSensitive: false,
    ).hasMatch(fields?.age ?? '');
    final found = given != null
        ? (givenInMonths ? 0 : int.parse(given))
        : labelled ?? paired ?? bare;
    age = found != null && found <= 120 ? found : null;
    gender =
        genderOf(fields?.gender) ??
        sexLabelled ??
        sexPaired ??
        (sexAlone.length == 1 ? sexAlone.single : null);
  }

  void _findNumbers(ReadFields? fields, Set<String> ownPhones) {
    for (final l in lines) {
      for (final reading in l.readings) {
        var text = asciiDigits(reading);
        for (final m in _abha.allMatches(text)) {
          abhaNumbers.add(m[0]!.replaceAll(RegExp(r'\D'), ''));
          identityLines.add(l.index);
        }
        text = text.replaceAll(_abha, ' ');

        for (final m in _idLabel.allMatches(text)) {
          // A doctor's own registration number.
          if (l.doctor && m[0]!.toLowerCase().startsWith('reg')) continue;
          var value = _idValue.firstMatch(text.substring(m.end))?[0];
          if (value == null && text.substring(m.end).trim().isEmpty) {
            for (final next in _neighbours(l.index)) {
              value = _idValue.firstMatch(
                asciiDigits(next.text).replaceFirst(_leading, ''),
              )?[0];
              if (value != null) break;
            }
          }
          identityLines.add(l.index);
          if (value != null && _digit.hasMatch(value)) {
            patientIds.add(recordKey(value));
          }
        }

        for (final phone in mobileNumbers(text)) {
          identityLines.add(l.index);
          // A number on a doctor's or clinic's line is theirs.
          final at = text.indexOf(phone.substring(6));
          final before = at < 0 ? text : text.substring(0, at);
          if (ownPhones.contains(phone) ||
              _doctorWords.hasMatch(before) ||
              _clinicWords.hasMatch(before)) {
            continue;
          }
          phones.add(phone);
        }
      }
    }
    final phone = asciiDigits(fields?.phone ?? '');
    for (final p in mobileNumbers(phone)) {
      if (!ownPhones.contains(p)) phones.add(p);
    }
    final id = asciiDigits(fields?.patientId ?? '').trim();
    if (id.isNotEmpty) {
      final digits = id.replaceAll(RegExp(r'\D'), '');
      if (digits.length == 14) abhaNumbers.add(digits);
      patientIds.add(recordKey(id));
    }
  }
}
