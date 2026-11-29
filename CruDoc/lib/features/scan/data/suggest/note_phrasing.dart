/// Turns the clinical lines of a page into a clear write-up by fixed rules:
/// no network, no model, and nothing the page does not say. What the rules do
/// not understand stays in the page's own words, and a "no" stays a "no".
library;

import 'package:flutter/widgets.dart' show StringCharacters;

import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart';

/// What a line of a note is about, in the order a note reads.
enum NoteTopic {
  complaint,
  history,
  allergy,
  finding,
  result,
  diagnosis,
  treatment,
  medicine,
  advice,
  other,
}

/// One idea of a note.
class NoteBullet {
  const NoteBullet(
    this.topic,
    this.body, {
    this.lead = '',
    this.negated = false,
    this.abnormal = false,
    this.asWritten = false,
  });

  final NoteTopic topic;

  /// Words put in front of the page's own: "Patient has ", "Diagnosis: ".
  final String lead;
  final String body;

  /// It says something is not so. Never joined with what is so.
  final bool negated;

  /// A result marked, or measured, outside its range.
  final bool abnormal;

  /// Copied whole (Hindi, Marathi): no full stop, no shortening.
  final bool asWritten;

  /// Lower is kept longer when a note is short of room.
  int get priority => switch (topic) {
    NoteTopic.allergy => 0,
    NoteTopic.diagnosis => 1,
    NoteTopic.complaint => 2,
    NoteTopic.medicine => 3,
    NoteTopic.result => abnormal ? 4 : 9,
    NoteTopic.finding => 5,
    NoteTopic.treatment => 6,
    NoteTopic.advice => 7,
    NoteTopic.history => 8,
    NoteTopic.other => 10,
  };
}

// ───────────────────────── Words ─────────────────────────

RegExp _words(String pattern) =>
    RegExp('(?<![A-Za-z])(?:$pattern)(?![A-Za-z])', caseSensitive: false);

const _symptoms = {
  'pain', 'pains', 'ache', 'aches', 'toothache', 'headache', 'backache', //
  'stomachache', 'earache', 'bodyache', 'fever', 'cough', 'cold', 'swelling',
  'bleeding', 'sensitivity', 'nausea', 'vomiting', 'itching', 'rash',
  'breathlessness', 'dizziness', 'giddiness', 'weakness', 'fatigue',
  'burning', 'stiffness', 'discomfort', 'loose', 'motions', 'diarrhoea',
  'diarrhea', 'constipation', 'numbness', 'tingling', 'acidity', 'insomnia',
  'palpitations', 'sneezing', 'wheezing',
};

const _findings = {
  'cavity', 'cavities', 'caries', 'carious', 'fracture', 'fractured', //
  'calculus', 'stains', 'mobility', 'mobile', 'tenderness', 'tender', 'ulcer',
  'abscess', 'inflammation', 'recession', 'impacted', 'impaction', 'decay',
  'decayed', 'pocket', 'pockets', 'crepitus', 'spasm', 'pallor', 'oedema',
  'edema', 'congestion', 'deposits', 'attrition', 'swelling', 'bleeding',
};

/// Words that may sit beside a symptom or finding without changing it.
const _around = {
  'severe', 'mild', 'moderate', 'acute', 'chronic', 'dull', 'sharp', //
  'throbbing', 'continuous', 'intermittent', 'occasional', 'left', 'right',
  'upper', 'lower', 'back', 'front', 'deep', 'large', 'small', 'proximal',
  'occlusal', 'mesial', 'distal', 'buccal', 'lingual', 'side', 'region', 'lt',
  'rt', 'since', 'for', 'from', 'days', 'day', 'week', 'weeks', 'month',
  'months', 'year', 'years', 'in', 'on', 'of', 'and', 'the', 'a', 'an', 'with',
  'tooth', 'teeth', 'jaw', 'gum', 'gums', 'knee', 'shoulder', 'neck', 'head',
  'chest', 'abdomen', 'abdominal', 'stomach', 'ear', 'eye', 'throat', 'leg',
  'arm', 'hand', 'foot', 'joint', 'body', 'sore', 'morning', 'night',
  'chewing', 'eating', 'while',
};

const _verbs = {
  'avoid', 'take', 'rest', 'apply', 'drink', 'use', 'do', 'continue', //
  'stop', 'rinse', 'brush', 'floss', 'eat', 'come', 'visit', 'review',
  'follow', 'return', 'repeat', 'maintain', 'keep', 'start', 'complete',
  'consult', 'monitor', 'check', 'wear', 'elevate', 'gargle', 'exercise',
};

const _procedures = {
  'extraction', 'scaling', 'filling', 'restoration', 'crown', 'dressing', //
  'suture', 'sutures', 'denture', 'bridge', 'implant', 'polishing',
  'physiotherapy', 'surgery',
};

/// Ordinary words, put in lower case when a note's own words come first.
const _plain = {
  'plenty', 'warm', 'soft', 'hot', 'fluids', 'food', 'saline', 'rinses', //
  'gargles', 'diet', 'viral', 'irreversible', 'reversible', 'bed', 'water',
  'steam', 'inhalation', 'regular', 'no', 'done', 'advised', 'possible',
};

final _wordRun = RegExp(r'[A-Za-z]+');

List<String> _lowerWords(String s) => [
  for (final m in _wordRun.allMatches(s)) m[0]!.toLowerCase(),
];

/// Every word is understood, and at least one is in [core].
bool _isPhraseOf(String s, Set<String> core) {
  final words = _lowerWords(s);
  return words.any(core.contains) &&
      words.every((w) => core.contains(w) || _around.contains(w));
}

// ───────────────────────── Negation and doubt ─────────────────────────

final _negation = RegExp(
  r"(?<![A-Za-z])(?:no(?![\s.:#\-]*\d)|n0|not|nil|none|nor|without|denies|"
  r'denied|deny|never|negative|absent|neg|non|free|nahi|excluded|ruled\s+out)(?![A-Za-z])'
  r"|n['’]t(?![A-Za-z])"
  r'|(?<![A-Za-z0-9])-\s?ve(?![A-Za-z])'
  r'|\(\s*-\s*\)'
  r'|(?<![ऀ-ॿ])(?:नहीं|नही|नाहीत|नाही|नको|मत|बिना)(?![ऀ-ॿ])',
  caseSensitive: false,
);

/// A "no" that comes after what it denies.
final _negationAfter = RegExp(
  r'(?:(?<![A-Za-z])(?:nil|no|not|absent|negative|not seen|not present|none)|'
  r'-\s?ve|\(\s*-\s*\))\s*[.)]?\s*$',
  caseSensitive: false,
);

/// Words that may speak for everything listed before them.
final _reachesBack = RegExp(
  r'(?<![A-Za-z])(?:ruled\s+out|excluded|resolved|subsided|relieved|stopped|'
  r'gone|cleared|settled)(?![A-Za-z])',
  caseSensitive: false,
);

/// Words that may speak for everything listed after them.
final _qualifier = RegExp(
  r'(?<![A-Za-z])(?:previous|previously|past|earlier|prior|old|family|father|'
  r'mother|brother|sister|sibling|f\s*/\s*h|r\s*/\s*o|rule\s+out|last\s+year|'
  r'childhood|if)(?![A-Za-z])',
  caseSensitive: false,
);

bool isNegated(String text) => _negation.hasMatch(text);

final _doubt = RegExp(
  r'\?|(?<![A-Za-z])(?:possible|possibly|probable|probably|suspected|'
  r'suspicious|likely|query)(?![A-Za-z])',
  caseSensitive: false,
);

// ───────────────────────── Lines that run on ─────────────────────────

final _runsOn = RegExp(
  r'(?:,|&|(?<![A-Za-z/])(?:and|or|nor|of|with|for)|'
  r'(?<![:=\-–]\s*)(?<![A-Za-z])(?:no|n0|not|without|denies|denied|never|'
  r'h/o|c/o|k/c/o)|^\s*\?+)\s*$',
  caseSensitive: false,
);

final _carriesOn = RegExp(r'^\s*(?:and|or|nor)(?![A-Za-z])');

final _loneAnswer = RegExp(
  r'^\s*(?:negative|positive|nil|none|absent|present|-\s?ve|\+\s?ve)\s*\.?\s*$',
  caseSensitive: false,
);

final _endsBare = RegExp(
  r'(?<![:=\-–]\s*)(?<![A-Za-z])(?:no|n0|not|without|denies|denied|never|of)'
  r'\s*$',
  caseSensitive: false,
);

/// The next line finishes what this one says.
bool runsOn(String line) =>
    _runsOn.hasMatch(line) ||
    // "Ruled out:" / "fracture".
    line.trimRight().endsWith(':') &&
        (isNegated(line) || _qualifier.hasMatch(line)) &&
        !isHeading(line);

/// Whether leaving [line] out would leave the next one meaning something else.
bool takesNextWithIt(String line) =>
    runsOn(line) && (isNegated(line) || _endsBare.hasMatch(line));

/// Joins lines that are one sentence. A null is a line left out.
List<String?> _joinLines(List<String?> lines) {
  final out = <String?>[];
  for (final line in lines) {
    final before = out.isEmpty ? null : out.last;
    if (line == null) {
      // "No" with its object lost says nothing.
      if (before != null && _endsBare.hasMatch(before)) out.removeLast();
      out.add(null);
    } else if (before != null &&
        (runsOn(before) ||
            _carriesOn.hasMatch(line) ||
            _loneAnswer.hasMatch(line))) {
      out.last = '$before ${line.trim()}';
    } else {
      out.add(line);
    }
  }
  if (out.isNotEmpty && out.last != null && _endsBare.hasMatch(out.last!)) {
    out.removeLast();
  }
  return out;
}

// ───────────────────────── Markers ─────────────────────────

enum _Mark {
  complaint,
  history,
  known,
  exam,
  diagnosis,
  advice,
  plan,
  treatment,
  rx,
  allergy,
  family,
  tests,
}

const _markPatterns = {
  _Mark.family: r'family\s+history(?:\s+of)?|f\s*/\s*h(?:\s*/\s*o)?',
  _Mark.allergy: r'(?:known\s+|drug\s+)?allerg(?:y|ies)(?=\s*(?::|-|$))',
  _Mark.tests: r'(?:investigations?(?:\s+advised)?|ix)(?=\s*(?::|-|$))',
  _Mark.known: r'k\s*/\s*c\s*/\s*o',
  _Mark.complaint:
      r'c\s*/\s*o|(?:chief\s+|presenting\s+)?complaints?(?:\s+of)?|'
      r'complains?\s+of|complaining\s+of|तक्रार|शिकायत',
  _Mark.history: r'h\s*/\s*o|(?:past\s+)?history(?:\s+of)?',
  _Mark.exam: r'o\s*/\s*e|on\s+examination|examination|findings?',
  _Mark.diagnosis:
      r'(?:(?:provisional|final|clinical|working|differential)\s+)?'
      r'(?:diagnosis|dx|impression|conclusion)|निदान',
  _Mark.advice: r'advice|advised|adv|सल्ला|सलाह',
  _Mark.plan: r'(?:treatment\s+)?plan(?=\s*(?::|-|$))',
  _Mark.treatment:
      r'(?:treatment|procedure)(?:\s+(?:done|given))?(?=\s*(?::|-|$))|'
      r'done\s+today(?=\s*(?::|-|$))',
  _Mark.rx: r'rx|℞|medicines?(?=\s*(?::|-|$))|medications?(?=\s*(?::|-|$))',
};

final _markers = {
  for (final e in _markPatterns.entries)
    e.key: RegExp(
      '^(?:${e.value})(?![A-Za-zऀ-ॿ])\\s*(?:[:.=]|-(?!\\s?ve)|–)*\\s*',
      caseSensitive: false,
    ),
};

/// "Adv periodontitis" means advanced, not advice.
final _advanced = RegExp(
  r'^adv\.?\s+(?:periodontitis|caries|carcinoma|disease|stage|osteo\w*|'
  r'glaucoma|cancer|dementia|decay)',
  caseSensitive: false,
);

class _Marked {
  const _Marked(this.mark, this.label, this.rest);

  final _Mark mark;

  /// The marker as written, without its punctuation.
  final String label;
  final String rest;
}

_Marked? _markOf(String s) {
  if (_advanced.hasMatch(s)) return null;
  for (final e in _markers.entries) {
    final m = e.value.firstMatch(s);
    if (m == null) continue;
    final label = m[0]!.replaceAll(RegExp(r'[\s:.=\-–]+$'), '');
    return _Marked(e.key, label, s.substring(m.end).trim());
  }
  return null;
}

final _medicineStart = RegExp(
  r'^(?:tabs?|tablets?|caps?|capsules?|syp|syr|syrup|inj|injection|oint|'
  r'ointment|drops?|gel|cream|susp|lotion|mouth\s?wash)(?![A-Za-z])\.?',
  caseSensitive: false,
);

final _doseAndHowOften = RegExp(
  r'\d\s?(?:mg|ml|mcg|gm|iu)(?![A-Za-z]).*(?<![A-Za-z])'
  r'(?:od|bd|bid|tds|tid|qid|hs|sos|\d\s*-\s*\d\s*-\s*\d)(?![A-Za-z])',
  caseSensitive: false,
);

/// Conditions and body parts that mark a line as about the patient's health.
final _condition = _words(
  r'[a-z]{3,}(?:itis|algia|aemia|emia|pathy|osis|ectomy)|diabetes|'
  r'hypertension|asthma|infection|injury|sprain|diet|exercises?|tooth|teeth|'
  r'gums?|jaw|knee|shoulder|neck|spine|skin',
);

/// "500 mg", or "T. Metformin 500".
final _dose = RegExp(
  r'\d\s?(?:mg|ml|mcg)(?![A-Za-z])|^[TtCc]\.\s*[A-Za-z]{3,}.*\d',
);

final _howOften = RegExp(
  r'(?<![A-Za-z])(?:od|bd|bid|tds|tid|qid|hs|sos|once|twice|daily)(?![A-Za-z])|'
  r'\d\s*-\s*\d\s*-\s*\d|\d\s?(?:mg|ml|mcg)(?![A-Za-z])',
  caseSensitive: false,
);

final _done = _words(
  'done|completed|performed|given|extracted|removed|placed|restored|filled',
);
final _planned = _words(
  r'advised|planned|required|needed|suggested|recommended|to\s+be\s+done',
);
final _answer = _words(r'negative|positive|non[\s\-]?reactive|reactive');

final _followUp = RegExp(
  r'^(?:follow[\s\-]*up|f/u|next\s+visit|review)(?![A-Za-z])',
  caseSensitive: false,
);
final _allergy = _words('allergy|allergies|allergic');

final _measure = RegExp(
  r'\d\s*(?:g/dl|mg/dl|gm/dl|g%|mm/hr|%|iu/l|u/l|miu/l|[uµ]iu/ml|mmol/l|'
  r'/\s?cu\.?mm|cells|lakhs?|ng/ml|pg|fl|mmhg|bpm|°\s?[fc])(?![A-Za-z])|'
  r'^(?:bp|pulse|spo2|temp|weight|wt|hb|rbs|fbs|ppbs|hba1c|tsh|esr)'
  r'(?![A-Za-z]).*\d',
  caseSensitive: false,
);

final _flag = RegExp(
  r'(?<![A-Za-z])(?:high|low|abnormal|positive|reactive|raised|elevated)'
  r'(?![A-Za-z])|[↑↓]|\d\s+[HL](?![A-Za-z0-9/])',
  caseSensitive: false,
);

final _range = RegExp(
  r'^[^\d]+?(\d+(?:\.\d+)?)\s*(?:[A-Za-z%µ][A-Za-z%µ/.]*\s*)?[\(\[]?\s*'
  r'(\d+(?:\.\d+)?)\s*(?:-|–|to)\s*(\d+(?:\.\d+)?)',
);

/// A result its report marks, or measures, as out of range.
bool _isAbnormal(String s) {
  if (isNegated(s)) return false;
  if (RegExp(r'\d').hasMatch(s) && _flag.hasMatch(s)) return true;
  final m = _range.firstMatch(s);
  if (m == null) return false;
  final value = double.parse(m[1]!);
  return value < double.parse(m[2]!) || value > double.parse(m[3]!);
}

const _devanagariClinical =
    'निदान|सल्ला|सलाह|तक्रार|शिकायत|औषध|दवा|गोळ|गोली|दुख|दर्द|ताप|बुखार|खोकला|'
    'खांसी|सूज|सूजन|तपासणी';

/// "Diagnosis:" alone: what it says is on the lines under it.
bool isHeading(String line) {
  final mark = _markOf(_clean(line));
  return mark != null && mark.rest.isEmpty;
}

/// Where a clinical marker ("C/O", "Dx:") begins in a line that opens with
/// something else; null when there is none.
int? clinicalStart(String line) {
  final m = RegExp(
    r'(?<![A-Za-z])(?:(?:no|n0|nil|not|denies)\s+)?'
    r'(?:(?:c\s*/\s*o|h\s*/\s*o|k\s*/\s*c\s*/\s*o|o\s*/\s*e)(?![A-Za-z])|'
    r'(?:dx|diagnosis|impression|adv|advice|rx|complaints?)\s*[:\-])|'
    r'(?:तक्रार|शिकायत|निदान|सल्ला|सलाह)\s*[:\-]',
    caseSensitive: false,
  ).firstMatch(line);
  return m?.start;
}

/// Whether a line carries something clinical the rules recognise.
bool hasClinicalSignal(String line) {
  final s = _clean(line);
  if (s.isEmpty) return false;
  if (_markOf(s) != null || _medicineStart.hasMatch(s)) return true;
  if (_doseAndHowOften.hasMatch(s) || _measure.hasMatch(s)) return true;
  if (_dose.hasMatch(s)) return true;
  if (_allergy.hasMatch(s) || _followUp.hasMatch(s)) return true;
  if (_answer.hasMatch(s)) return true;
  if (RegExp(_devanagariClinical).hasMatch(s)) return true;
  if (RegExp(
    r'(?<![A-Za-z])[chk]\s*/\s*o(?![A-Za-z])',
    caseSensitive: false,
  ).hasMatch(s)) {
    return true;
  }
  if (_condition.hasMatch(s)) return true;
  return _lowerWords(s).any(
    (w) =>
        _symptoms.contains(w) && w != 'loose' && w != 'motions' ||
        _findings.contains(w) && w != 'mobile' ||
        _procedures.contains(w) ||
        w == 'rct' ||
        w == 'diagnosis' ||
        w == 'impression',
  );
}

// ───────────────────────── Splitting ─────────────────────────

String _clean(String line) => plainColons(line)
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^(?:[•▪‣·*>◦○●]|-(?!\s?ve)|–|→)+\s*'), '')
    .replaceFirst(RegExp(r'^\d{1,2}[.)]\s+(?=\D)'), '')
    .trim();

const _abbreviations = {
  'tab', 'tabs', 'cap', 'caps', 'inj', 'syp', 'syr', 'oint', 'dr', 'no', //
  'adv', 'dx', 'approx', 'vs', 'mr', 'mrs', 'rt', 'lt', 'wrt', 'reg', 'st',
};

List<String> _sentences(String line) {
  final out = <String>[];
  var start = 0;
  for (final m in RegExp(r'[;|•]|\.\s+(?=[A-Z?])').allMatches(line)) {
    if (m[0]!.startsWith('.')) {
      final word = RegExp(
        r'[A-Za-z]*$',
      ).firstMatch(line.substring(0, m.start))![0]!.toLowerCase();
      if (word.length <= 1 || _abbreviations.contains(word)) continue;
    }
    out.add(line.substring(start, m.start));
    start = m.end;
  }
  out.add(line.substring(start));
  return [
    for (final s in out)
      if (s.trim().isNotEmpty) s.trim(),
  ];
}

/// A marker written mid-line starts a new thought: "pain O/E caries".
final _midMarker = RegExp(
  r'\s(?=(?:c\s*/\s*o|h\s*/\s*o|k\s*/\s*c\s*/\s*o|o\s*/\s*e)(?![A-Za-z])\W*\w|'
  r'(?:dx|adv|advice|rx)(?![A-Za-z])\.?\s*[:\-]?\s*[A-Za-z0-9?]|'
  r'(?:plan|advised)\s*[:\-])',
  caseSensitive: false,
);

/// Words after which a marker belongs to what came before.
final _holds = RegExp(
  r'(?:(?<![A-Za-z])(?:no|n0|not|without|nil|and|or|of|pt|patient|also|he|'
  r'she|the|a|an|to|for|provisional|final|clinical|working|differential|'
  r'treatment)\.?|[:\-–/&+])\s*$',
  caseSensitive: false,
);

List<String> _atMarkers(String sentence) {
  final out = <String>[];
  var start = 0;
  for (final m in _midMarker.allMatches(sentence)) {
    final before = sentence.substring(start, m.start).trim();
    if (before.isEmpty || _holds.hasMatch(before)) continue;
    if (_advanced.hasMatch(sentence.substring(m.end))) continue;
    out.add(before);
    start = m.end;
  }
  out.add(sentence.substring(start));
  return [for (final part in out) ..._atDoubt(part)];
}

/// "? caries" beside something certain is its own thought.
List<String> _atDoubt(String s) {
  if (isNegated(s)) return [s];
  final out = <String>[];
  var start = 0;
  for (final m in RegExp(r'(?<=[^\s?:\-–])\s+(?=\?\s*\S)').allMatches(s)) {
    final before = s.substring(start, m.start);
    // "Dx ? pulpitis": the doubt is the diagnosis itself.
    if (_markOf(before)?.rest.isEmpty ?? false) continue;
    out.add(before);
    start = m.end;
  }
  return out..add(s.substring(start));
}

/// Whether a listed piece says something complete by itself.
bool _standsAlone(String piece) =>
    isNegated(piece) ||
    piece.startsWith('?') ||
    _markOf(piece) != null ||
    _medicineStart.hasMatch(piece) ||
    _isPhraseOf(piece, _symptoms) ||
    _isPhraseOf(piece, _findings) ||
    _done.hasMatch(piece) ||
    _planned.hasMatch(piece) ||
    _followUp.hasMatch(piece) ||
    _measure.hasMatch(piece) ||
    _verbs.contains(_lowerWords(piece).firstOrNull ?? '');

List<String> _atCommas(String s, {required bool advising}) {
  if (_medicineStart.hasMatch(s)) {
    return s.split(
      RegExp(
        r',\s*(?=(?:tabs?|caps?|syp|syr|inj|oint)(?![A-Za-z]))',
        caseSensitive: false,
      ),
    );
  }
  final mark = _markOf(s)?.mark;
  // These lists are one statement: splitting could change what a word covers.
  if (mark == _Mark.diagnosis ||
      mark == _Mark.history ||
      mark == _Mark.known ||
      mark == _Mark.exam ||
      mark == _Mark.allergy ||
      mark == _Mark.family ||
      _measure.hasMatch(s)) {
    return [s];
  }
  final pieces = <String>[];
  var depth = 0;
  var start = 0;
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '(') depth++;
    if (s[i] == ')') depth--;
    if (s[i] == ',' && depth <= 0) {
      pieces.add(s.substring(start, i).trim());
      start = i + 1;
    }
  }
  pieces.add(s.substring(start).trim());
  pieces.removeWhere((p) => p.isEmpty);
  // "fever, cough absent", "family history: diabetes, asthma": no telling
  // how far such a word reaches.
  if (pieces.length > 1 &&
      (pieces.any(_negationAfter.hasMatch) ||
          _reachesBack.hasMatch(s) ||
          _qualifier.hasMatch(s))) {
    return [s];
  }

  final out = <String>[];
  var closed = false;
  final advice = advising || mark == _Mark.advice;
  for (final piece in pieces) {
    final duration = RegExp(
      r'^(?:since|for|from|x\s?\d|×)(?![A-Za-z])',
      caseSensitive: false,
    ).hasMatch(piece);
    final belongs =
        duration ||
        RegExp(
          r'^(?:\d|(?:and|or|nor|on|in|with|which|but|near|at|during|after|'
          r'before|while|more|especially)(?![A-Za-z]))',
          caseSensitive: false,
        ).hasMatch(piece);
    final marked = _markOf(piece) != null;
    final leans = belongs || !advice && !_standsAlone(piece);
    if (out.isNotEmpty && !marked && (closed || leans)) {
      out.last = duration ? '${out.last} $piece' : '${out.last}, $piece';
    } else {
      out.add(piece);
      if (marked) closed = false;
    }
    // Everything listed after a "no" or a "?" may fall under it.
    if (isNegated(piece) || piece.contains('?')) closed = true;
  }
  return out;
}

// ───────────────────────── Wording ─────────────────────────

String _expand(String s) {
  var out = s;
  void swap(Pattern p, String to) => out = out.replaceAll(p, to);
  swap(_words(r'k\s*/\s*c\s*/\s*o'), 'known case of');
  swap(
    RegExp(r'(?<![A-Za-z/])c\s*/\s*o(?![A-Za-z])', caseSensitive: false),
    'complaint of',
  );
  swap(
    RegExp(r'(?<![A-Za-z/])h\s*/\s*o(?![A-Za-z])', caseSensitive: false),
    'history of',
  );
  swap(
    RegExp(r'(?<![A-Za-z/])o\s*/\s*e(?![A-Za-z])', caseSensitive: false),
    'on examination',
  );
  swap(_words('rct'), 'root canal treatment');
  swap(_words('dx'), 'diagnosis');
  return _durations(out);
}

/// "x 5 days" → "for 5 days". Sizes ("3 x 4 cm") are left alone.
String _durations(String s) => s.replaceAllMapped(
  RegExp(
    r'(?<![A-Za-wyz])[x×]\s*(\d+)\s*'
    r'(days?|d|weeks?|wks?|months?)(?![A-Za-z])',
    caseSensitive: false,
  ),
  (m) {
    final one = m[1] == '1';
    final unit = switch (m[2]!.toLowerCase()) {
      'd' => one ? 'day' : 'days',
      'wk' => 'week',
      'wks' => 'weeks',
      final u => u,
    };
    return 'for ${m[1]} $unit';
  },
);

const _forms = {
  'tab': 'Tablet', 'tabs': 'Tablets', 'cap': 'Capsule', 'caps': 'Capsules', //
  'syp': 'Syrup', 'syr': 'Syrup', 'inj': 'Injection', 'oint': 'Ointment',
};

const _frequencies = {
  'od': 'once daily', 'bd': 'twice daily', 'bid': 'twice daily', //
  'tds': 'three times daily', 'tid': 'three times daily',
  'qid': 'four times daily', 'hs': 'at bedtime', 'sos': 'when needed',
};

/// Spells out a medicine line's shorthand. Names and doses are not touched.
String _medicine(String s) {
  var out = s.replaceFirstMapped(
    RegExp(
      r'^(tabs?|caps?|syp|syr|inj|oint)(?![A-Za-z])\.?\s*',
      caseSensitive: false,
    ),
    (m) => '${_forms[m[1]!.toLowerCase()]} ',
  );
  // In an eye prescription "OD" is the right eye.
  final eye = RegExp(
    r'(?<![A-Za-z])(?:eye|eyes|drops?|ophth\w*|OS|OU)(?![A-Za-z])',
    caseSensitive: false,
  ).hasMatch(s);
  out = out.replaceAllMapped(
    RegExp(
      r'(?<![A-Za-z0-9\-])(o\.?d|b\.?d|b\.?i\.?d|t\.?d\.?s|t\.?i\.?d|'
      r'q\.?i\.?d|h\.?s|s\.?o\.?s)(?:\.(?=\s|$))?(?![A-Za-z0-9\-])',
      caseSensitive: false,
    ),
    (m) {
      final key = m[1]!.toLowerCase().replaceAll('.', '');
      return eye && key == 'od' ? m[0]! : _frequencies[key]!;
    },
  );
  // "twice daily 5 days" reads as "twice daily for 5 days".
  return _durations(out)
      .replaceAllMapped(
        RegExp(
          r'(daily|at bedtime|when needed) (?=\d+ (?:days?|weeks?|months?)'
          r'(?![A-Za-z]))',
        ),
        (m) => '${m[1]} for ',
      )
      .trim();
}

/// Lower case for the clinical words the rules know; names stay as written.
String _soften(String s) => s.replaceAllMapped(_wordRun, (m) {
  final word = m[0]!;
  final low = word.toLowerCase();
  final known =
      _symptoms.contains(low) ||
      _findings.contains(low) ||
      _around.contains(low) ||
      _verbs.contains(low) ||
      _procedures.contains(low) ||
      _plain.contains(low);
  return known ? low : word;
});

String _placed(String s) => s
    .replaceAllMapped(
      RegExp(
        r'(?<![A-Za-z])(pain|cavity|cavities|caries|sensitivity|fracture|'
        r'mobility|tenderness|decay) (?=(?:tooth|teeth)(?![A-Za-z]))',
      ),
      (m) => '${m[1]} in ',
    )
    .replaceAllMapped(
      RegExp(
        r'(?<![A-Za-z])((?:root canal treatment|filling|scaling|crown|'
        r'restoration)(?: (?:done|advised|planned|required))?) '
        r'(?=(?:tooth|teeth)(?![A-Za-z]))',
      ),
      (m) => '${m[1]} on ',
    )
    .replaceAllMapped(
      RegExp(r'(?<![A-Za-z])extraction (?=(?:tooth|teeth)(?![A-Za-z]))'),
      (m) => 'extraction of ',
    );

String _capital(String s) {
  final first = RegExp(r'^[a-z]+(?![A-Za-z])').firstMatch(s);
  return first == null ? s : s[0].toUpperCase() + s.substring(1);
}

String _titleLabel(String label) {
  final l = label.toLowerCase().replaceAll(RegExp(r'\bdx\b'), 'diagnosis');
  return l[0].toUpperCase() + l.substring(1);
}

class _Part {
  _Part(
    this.line,
    this.bullet, {
    this.symptom = false,
    this.finding = false,
    this.marked = false,
  });

  final int line;
  NoteBullet bullet;

  /// A plain, certain, positive symptom phrase.
  final bool symptom;

  /// A plain, certain, positive finding with no heading of its own.
  final bool finding;
  final bool marked;

  /// A finding already hangs on this complaint.
  bool hasFinding = false;
}

final _subject = RegExp(
  r'^(?:pt\.?|patient|he|she)\s+(?=(?:c\s*/\s*o|h\s*/\s*o|k\s*/\s*c\s*/\s*o|'
  r'has|have|had|is|was|complains|reports|denies|came|feels|having|with)'
  r'(?![A-Za-z]))',
  caseSensitive: false,
);

_Part? _read(int line, String fragment, _Marked? heading) {
  var raw = fragment.trim().replaceFirst(RegExp(r'[,;:.\s]+$'), '').trim();
  if (!RegExp(r'[A-Za-z0-9ऀ-ॿ]').hasMatch(raw)) return null;
  final subject = _subject.firstMatch(raw);
  if (subject != null) raw = raw.substring(subject.end);

  final own = _markOf(raw);
  var mark = own?.mark;
  var label = own?.label ?? '';
  var rest = own?.rest ?? raw;
  if (own != null && rest.isEmpty) return null;
  final negated = isNegated(raw);

  // A reading or something already done is not advice, wherever it sits.
  final misplaced =
      heading?.mark == _Mark.advice &&
      (_measure.hasMatch(raw) || _done.hasMatch(raw));
  if (own == null && heading != null && !misplaced) {
    mark = heading.mark;
    label = heading.label;
  }

  // Medicines, whatever heading they are under.
  final medicine =
      _medicineStart.hasMatch(rest) ||
      _doseAndHowOften.hasMatch(rest) ||
      (mark == _Mark.rx && _howOften.hasMatch(rest));
  if (medicine) {
    final unsure = rest.contains('?');
    return _Part(
      line,
      NoteBullet(
        NoteTopic.medicine,
        _capital(unsure ? rest : _medicine(rest)),
        negated: negated,
      ),
    );
  }

  final unsure = rest.contains('?');
  var body = _expand(rest);
  if (unsure && !negated) {
    body = _soften(
      body.replaceAll('?', ' '),
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (body.isEmpty) return null;
    if (!_doubt.hasMatch(body)) body = 'possible $body';
  }
  if (!negated) body = _placed(_soften(body));

  _Part part(
    NoteTopic topic, {
    String lead = '',
    bool symptom = false,
    bool finding = false,
  }) {
    var text = body;
    var front = lead;
    // "Pt has fever": the page names the subject itself.
    if (subject != null && front.isEmpty) front = 'Patient ';
    if (front.isEmpty) text = _capital(text);
    return _Part(
      line,
      NoteBullet(topic, text, lead: front, negated: negated),
      symptom: symptom && !negated && !unsure,
      finding: finding && !negated && !unsure,
      marked: own != null,
    );
  }

  final symptom = _isPhraseOf(body, _symptoms);
  final finding = _isPhraseOf(body, _findings);
  final firstWord = _lowerWords(body).firstOrNull ?? '';
  final opensNegated = RegExp(
    r'^(?:no|nil|none|not|without|-)',
    caseSensitive: false,
  ).hasMatch(body);

  switch (mark) {
    case _Mark.complaint:
      // Under a "C/O", a finding is still a finding.
      if (own == null && finding && !symptom) {
        return part(NoteTopic.finding, finding: true);
      }
      if (own == null && negated) return part(NoteTopic.complaint);
      if (own == null && !symptom && heading != null) {
        return part(NoteTopic.other);
      }
      return part(
        NoteTopic.complaint,
        lead: negated || opensNegated
            ? 'Complaints: '
            : 'Patient complains of ',
        symptom: symptom,
      );
    case _Mark.history:
      return part(
        NoteTopic.history,
        lead: negated || opensNegated ? 'History: ' : 'History of ',
      );
    case _Mark.known:
      return part(
        NoteTopic.history,
        lead: negated || opensNegated ? 'History: ' : 'Known case of ',
      );
    case _Mark.exam:
      return part(
        NoteTopic.finding,
        lead: label.toLowerCase().startsWith('finding')
            ? 'Findings: '
            : 'On examination: ',
      );
    case _Mark.diagnosis:
      return part(NoteTopic.diagnosis, lead: '${_titleLabel(label)}: ');
    case _Mark.advice:
      if (negated || unsure) {
        return part(NoteTopic.advice, lead: 'Advice: ');
      }
      return part(
        NoteTopic.advice,
        lead: _verbs.contains(firstWord) ? 'Advised to ' : 'Advised ',
      );
    case _Mark.plan:
      return part(NoteTopic.advice, lead: 'Plan: ');
    case _Mark.treatment:
      return part(NoteTopic.treatment, lead: 'Treatment: ');
    case _Mark.rx:
      body = own == null ? body : 'Rx: $body';
      return part(NoteTopic.medicine);
    case _Mark.allergy:
      return part(NoteTopic.allergy, lead: 'Allergies: ');
    case _Mark.family:
      return part(NoteTopic.history, lead: 'Family history: ');
    case _Mark.tests:
      return part(NoteTopic.advice, lead: 'Investigations: ');
    case null:
      break;
  }

  if (_allergy.hasMatch(body)) return part(NoteTopic.allergy);
  if (_measure.hasMatch(raw)) {
    body = raw;
    return _Part(
      line,
      NoteBullet(
        NoteTopic.result,
        _capital(raw),
        negated: negated,
        abnormal: _isAbnormal(raw),
      ),
    );
  }
  if (_answer.hasMatch(raw) && !symptom && !finding) {
    return _Part(
      line,
      NoteBullet(
        NoteTopic.result,
        _capital(raw),
        negated: negated,
        abnormal: _isAbnormal(raw),
      ),
    );
  }
  if (_planned.hasMatch(body) || _followUp.hasMatch(body)) {
    return part(NoteTopic.advice);
  }
  if (_done.hasMatch(body)) return part(NoteTopic.treatment);
  if (_verbs.contains(firstWord)) return part(NoteTopic.advice);
  if (symptom) {
    return part(
      NoteTopic.complaint,
      lead: subject == null && !negated && !unsure ? 'Patient has ' : '',
      symptom: true,
    );
  }
  if (finding) return part(NoteTopic.finding, finding: true);
  final words = _lowerWords(body);
  if (words.any(_symptoms.contains)) return part(NoteTopic.complaint);
  if (words.any(_findings.contains)) return part(NoteTopic.finding);
  if (_flag.hasMatch(raw) && RegExp(r'\d').hasMatch(raw)) {
    return _Part(
      line,
      NoteBullet(
        NoteTopic.result,
        _capital(raw),
        negated: negated,
        abnormal: _isAbnormal(raw),
      ),
    );
  }
  return part(NoteTopic.other);
}

String _listed(List<String> items) => items.length == 1
    ? items.single
    : '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';

/// "a cavity in tooth 16".
String _withArticle(String finding) {
  final m = RegExp(
    r'^((?:(?:deep|large|small|proximal|occlusal|mesial|distal|buccal|lingual)'
    r' )*)(?:cavity|fracture|ulcer|abscess)(?![A-Za-z])',
    caseSensitive: false,
  ).firstMatch(finding);
  if (m == null || RegExp(r'\d\s*(?:,|and)\s*\d').hasMatch(finding)) {
    return finding;
  }
  final low = finding[0].toLowerCase() + finding.substring(1);
  return '${'aeiou'.contains(low[0]) ? 'an' : 'a'} $low';
}

/// Lists a line's symptoms together and hangs its finding on them with
/// "with" — never "due to": the page did not say so.
List<_Part> _combine(List<_Part> parts) {
  final out = <_Part>[];
  for (var i = 0; i < parts.length; i++) {
    final first = parts[i];
    if (!first.symptom || first.bullet.topic != NoteTopic.complaint) {
      out.add(first);
      continue;
    }
    final symptoms = [first.bullet.body];
    String? finding;
    while (i + 1 < parts.length && parts[i + 1].line == first.line) {
      final next = parts[i + 1];
      if (next.symptom && !next.marked) {
        symptoms.add(next.bullet.body.toLowerCase());
        i++;
      } else if (next.finding) {
        finding = next.bullet.body;
        i++;
        break;
      } else {
        break;
      }
    }
    final lead = first.bullet.lead;
    var body = _listed(symptoms);
    if (lead.isEmpty) body = _capital(body);
    final part = _Part(
      first.line,
      NoteBullet(NoteTopic.complaint, body, lead: lead),
      symptom: true,
    );
    if (finding != null) _hang(part, finding);
    out.add(part);
  }
  return out;
}

/// "toothache, with a cavity in tooth 16".
void _hang(_Part complaint, String finding) {
  final low = finding[0].toLowerCase() + finding.substring(1);
  complaint
    ..bullet = NoteBullet(
      NoteTopic.complaint,
      '${complaint.bullet.body}, with ${_withArticle(low)}',
      lead: complaint.bullet.lead,
    )
    ..hasFinding = true;
}

/// Parts of the body a complaint or finding may be about.
const _sites = {
  'tooth': 'tooth', 'teeth': 'tooth', 'toothache': 'tooth', 'jaw': 'jaw', //
  'gum': 'gum', 'gums': 'gum', 'knee': 'knee', 'shoulder': 'shoulder',
  'neck': 'neck', 'head': 'head', 'headache': 'head', 'chest': 'chest',
  'abdomen': 'abdomen', 'abdominal': 'abdomen', 'stomach': 'abdomen',
  'stomachache': 'abdomen', 'ear': 'ear', 'earache': 'ear', 'eye': 'eye',
  'throat': 'throat', 'leg': 'leg', 'arm': 'arm', 'hand': 'hand',
  'foot': 'foot', 'joint': 'joint', 'back': 'back', 'backache': 'back',
};

/// Complaints felt in one place, which a finding there can go with.
const _local = {
  'pain', 'pains', 'ache', 'aches', 'toothache', 'headache', 'backache', //
  'stomachache', 'earache', 'swelling', 'sensitivity', 'bleeding',
  'discomfort', 'burning', 'stiffness', 'numbness', 'tingling', 'itching',
};

Set<String> _sitesIn(String s) => {for (final w in _lowerWords(s)) ?_sites[w]};

/// Whether a finding on another line can be hung on this complaint: it says
/// where it is, and that is not somewhere other than the complaint.
bool _goTogether(_Part complaint, _Part finding) {
  final felt = complaint.bullet.body;
  final where = _sitesIn(finding.bullet.body);
  final at = _sitesIn(felt);
  return where.isNotEmpty &&
      _lowerWords(felt).any(_local.contains) &&
      (at.isEmpty || at.intersection(where).isNotEmpty);
}

/// Joins a complaint to a finding written on its own line, only where there
/// is no doubt which goes with which: one of each on the page, or the
/// finding on the very next line.
void _joinAcross(List<_Part> parts) {
  bool positive(_Part p, NoteTopic topic) =>
      p.bullet.topic == topic && !p.bullet.negated;
  final complaints = [
    for (final p in parts)
      if (positive(p, NoteTopic.complaint)) p,
  ];
  final findings = [
    for (final p in parts)
      if (positive(p, NoteTopic.finding)) p,
  ];
  final oneOfEach = complaints.length == 1 && findings.length == 1;
  for (final c in complaints) {
    if (!c.symptom || c.hasFinding) continue;
    for (final f in findings) {
      if (!f.finding || !parts.contains(f)) continue;
      if (!(oneOfEach || f.line == c.line + 1) || !_goTogether(c, f)) continue;
      _hang(c, f.bullet.body);
      parts.remove(f);
      break;
    }
  }
}

/// Where a bullet comes: by topic, with what is denied after what is so.
int _place(NoteBullet b) =>
    b.negated &&
        (b.topic == NoteTopic.complaint || b.topic == NoteTopic.finding)
    ? NoteTopic.finding.index * 2 + 1
    : b.topic.index * 2;

bool _mostlyDevanagari(String s) {
  final theirs = RegExp(r'[ऀ-ॿ]').allMatches(s).length;
  return theirs > RegExp(r'[A-Za-z]').allMatches(s).length;
}

NoteTopic _devanagariTopic(String s) {
  if (s.contains('निदान')) return NoteTopic.diagnosis;
  if (RegExp('तक्रार|शिकायत').hasMatch(s)) return NoteTopic.complaint;
  if (RegExp('सल्ला|सलाह').hasMatch(s)) return NoteTopic.advice;
  if (RegExp('औषध|दवा|गोळ|गोली').hasMatch(s)) return NoteTopic.medicine;
  return NoteTopic.other;
}

/// The ideas of a page's clinical lines, in the order a note reads. A null in
/// [lines] is a gap: something between was left out.
List<NoteBullet> phraseLines(List<String?> lines) {
  final pending = <_Part>[];
  _Marked? heading;
  var under = 0;
  final joined = _joinLines(lines);
  for (var index = 0; index < joined.length; index++) {
    final original = joined[index];
    if (original == null) {
      heading = null;
      continue;
    }
    final line = _clean(original);
    if (line.isEmpty) continue;
    final mark = _markOf(line);
    if (mark != null && mark.rest.isEmpty) {
      heading = mark;
      under = 0;
      continue;
    }
    if (mark != null || ++under > 6) heading = null;

    if (_mostlyDevanagari(line)) {
      final head = heading;
      final text = head != null && hasDevanagari(head.label)
          ? '${head.label}: $line'
          : line;
      pending.add(
        _Part(
          index,
          NoteBullet(
            _devanagariTopic(text),
            text,
            negated: isNegated(text),
            asWritten: true,
          ),
        ),
      );
      continue;
    }

    for (final sentence in _sentences(line)) {
      for (final thought in _atMarkers(sentence)) {
        _Marked? context = heading;
        final advising = heading?.mark == _Mark.advice;
        for (final fragment in _atCommas(thought, advising: advising)) {
          final own = _markOf(fragment.trim());
          final part = _read(index, fragment, context);
          // "Adv RCT, warm rinses": the rest of the list is advised too.
          if (own != null &&
              (own.mark == _Mark.advice ||
                  own.mark == _Mark.complaint ||
                  own.mark == _Mark.rx)) {
            context = own;
          }
          if (part != null) pending.add(part);
        }
      }
    }
  }
  final parts = _combine(pending);
  _joinAcross(parts);
  final out = [for (final p in parts) p.bullet];

  final seen = <String>{};
  out.removeWhere((b) => !seen.add('${b.lead}${b.body}'.toLowerCase()));
  final order = {for (var i = 0; i < out.length; i++) out[i]: i};
  out.sort((a, b) {
    final byTopic = _place(a).compareTo(_place(b));
    return byTopic != 0 ? byTopic : order[a]!.compareTo(order[b]!);
  });
  return out;
}

// ───────────────────────── Fitting ─────────────────────────

const _compactLeads = {
  'Patient has ': '',
  'Patient complains of ': 'Complains of ',
  'Patient ': '',
  'On examination: ': 'Exam: ',
};

const _shortLeads = {
  'Patient complains of ': 'C/o ',
  'History of ': 'H/o ',
  'Known case of ': 'K/c/o ',
  'On examination: ': 'O/e: ',
  'Diagnosis: ': 'Dx: ',
  'Provisional diagnosis: ': 'Prov. Dx: ',
  'Final diagnosis: ': 'Final Dx: ',
  'Advised ': 'Adv ',
  'Advised to ': 'Adv to ',
  'Advice: ': 'Adv: ',
  'Treatment: ': 'Rx: ',
};

const _compactWords = {
  'Tablets ': 'Tabs ',
  'Tablet ': 'Tab ',
  'Capsules ': 'Caps ',
  'Capsule ': 'Cap ',
  'Syrup ': 'Syp ',
  'Injection ': 'Inj ',
  'Ointment ': 'Oint ',
  'root canal treatment': 'RCT',
  'Root canal treatment': 'RCT',
  'with a ': 'with ',
  'with an ': 'with ',
};

const _shortWords = {
  'three times daily': 'TDS',
  'four times daily': 'QID',
  'twice daily': 'BD',
  'once daily': 'OD',
  'at bedtime': 'HS',
  'when needed': 'SOS',
};

/// How tightly a note is worded.
enum _Level { full, compact, merged, short }

(String, String) _worded(NoteBullet b, _Level level) {
  if (level == _Level.full || b.asWritten) return (b.lead, b.body);
  var lead = _compactLeads[b.lead] ?? b.lead;
  var body = b.body;
  _compactWords.forEach((from, to) => body = body.replaceAll(from, to));
  if (level == _Level.short) {
    lead = _shortLeads[b.lead] ?? lead;
    _shortWords.forEach((from, to) => body = body.replaceAll(from, to));
    body = body.replaceAllMapped(
      RegExp(r'(?<![A-Za-z])for (\d+ (?:days?|weeks?|months?))'),
      (m) => 'x ${m[1]}',
    );
  }
  if (lead.isEmpty) body = _capital(body);
  return (lead, body);
}

String _render(List<NoteBullet> bullets, _Level level, String? header) {
  final lines = <String>[?header];
  if (level.index < _Level.merged.index) {
    for (final b in bullets) {
      final (lead, body) = _worded(b, level);
      final stop =
          level == _Level.full &&
          !b.asWritten &&
          !RegExp(r'[.!?:;।]$').hasMatch(body);
      lines.add('$kNoteBullet$lead$body${stop ? '.' : ''}');
    }
  } else {
    // One bullet for each kind of thing; a "no" never joins a "yes".
    final groups = <(NoteTopic, bool, String, String), List<String>>{};
    for (final b in bullets) {
      final (lead, body) = _worded(b, level);
      final own = b.asWritten ? body : '';
      (groups[(b.topic, b.negated, lead, own)] ??= []).add(body);
    }
    groups.forEach((key, bodies) {
      lines.add('$kNoteBullet${key.$3}${bodies.join('; ')}');
    });
  }
  return lines.join('\n');
}

String? _tightest(List<NoteBullet> bullets, String? header, int limit) {
  for (final level in _Level.values) {
    final text = _render(bullets, level, header);
    if (text.characters.length <= limit) return text;
  }
  return null;
}

/// The note: everything if any wording of it fits in [limit], else the most
/// important whole ideas that do. Null when nothing fits.
String? fitNote(
  List<NoteBullet> bullets, {
  String? header,
  required int limit,
}) {
  if (bullets.isEmpty) return null;
  final all =
      _tightest(bullets, header, limit) ?? _tightest(bullets, null, limit);
  if (all != null) return all;

  final ranked = [for (var i = 0; i < bullets.length; i++) i]
    ..sort((a, b) {
      final p = bullets[a].priority.compareTo(bullets[b].priority);
      return p != 0 ? p : a.compareTo(b);
    });
  final kept = <int>{};
  List<NoteBullet> pick() => [
    for (var i = 0; i < bullets.length; i++)
      if (kept.contains(i)) bullets[i],
  ];
  for (final i in ranked) {
    kept.add(i);
    if (_tightest(pick(), null, limit) == null) kept.remove(i);
  }
  if (kept.isEmpty) return null;
  return _tightest(pick(), header, limit) ?? _tightest(pick(), null, limit);
}

// ───────────────────────── A reader's write-up ─────────────────────────

/// A write-up someone else made, as bullets with a rough topic for each.
List<NoteBullet> bulletsOfWriteUp(String note) {
  final out = <NoteBullet>[];
  for (final line in note.split('\n')) {
    final text = _clean(line.replaceAll('**', '').replaceFirst('#', ''));
    if (text.isEmpty) continue;
    final probe = text.replaceFirst(_subject, '');
    final mark = _markOf(probe)?.mark;
    final topic = _allergy.hasMatch(text)
        ? NoteTopic.allergy
        : _medicineStart.hasMatch(probe) || _howOften.hasMatch(probe)
        ? NoteTopic.medicine
        : switch (mark) {
            _Mark.diagnosis => NoteTopic.diagnosis,
            _Mark.complaint => NoteTopic.complaint,
            _Mark.history || _Mark.known => NoteTopic.history,
            _Mark.exam => NoteTopic.finding,
            _Mark.advice || _Mark.plan => NoteTopic.advice,
            _Mark.treatment => NoteTopic.treatment,
            _Mark.rx => NoteTopic.medicine,
            _Mark.allergy => NoteTopic.allergy,
            _Mark.family => NoteTopic.history,
            _Mark.tests => NoteTopic.advice,
            null =>
              _lowerWords(text).any(_symptoms.contains)
                  ? NoteTopic.complaint
                  : NoteTopic.other,
          };
    out.add(NoteBullet(topic, text, asWritten: true));
  }
  return out;
}

const _numberWords = [
  'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', //
  'ten', 'eleven', 'twelve',
];

/// How often, as a write-up may say it, and what on the page allows it.
final _saidHowOften = {
  RegExp('once (?:a )?da(?:il)?y', caseSensitive: false): _words(
    r'od|o\.d|once|hs|daily|1\s*-\s*0\s*-\s*0|0\s*-\s*0\s*-\s*1|0\s*-\s*1\s*-\s*0',
  ),
  RegExp('twice (?:a )?da(?:il)?y', caseSensitive: false): _words(
    r'bd|b\.d|bid|twice|2 times|1\s*-\s*0\s*-\s*1|1\s*-\s*1\s*-\s*0|0\s*-\s*1\s*-\s*1',
  ),
  RegExp('(?:thrice|three times) (?:a )?da(?:il)?y', caseSensitive: false):
      _words(r'tds|t\.d\.s|tid|thrice|three times|3 times|1\s*-\s*1\s*-\s*1'),
  RegExp('four times (?:a )?da(?:il)?y', caseSensitive: false): _words(
    r'qid|q\.i\.d|qds|four times|4 times|1\s*-\s*1\s*-\s*1\s*-\s*1',
  ),
};

final _cause = _words(
  r'due to|because|secondary to|caused by|owing to|as a result of',
);

List<String> _numbers(String s) => [
  for (final m in RegExp(r'\d+(?:\.\d+)?').allMatches(
    asciiDigits(s).replaceAll(RegExp(r'(?<=\d),(?=\d{3}(?!\d))'), ''),
  ))
    '${num.parse(m[0]!)}',
];

const _empty = {
  'the', 'and', 'any', 'for', 'are', 'was', 'has', 'have', 'had', 'with', //
  'history', 'complaint', 'complaints', 'complains', 'patient', 'not', 'nil',
  'none', 'nor', 'without', 'denies', 'denied', 'deny', 'never', 'negative',
  'absent', 'neg', 'non', 'free', 'seen', 'noted', 'present', 'known', 'case',
  'other', 'there', 'sign', 'signs', 'tooth', 'teeth', 'possible', 'possibly',
  'probable', 'suspected', 'likely', 'query', 'of', 'in', 'on', 'to', 'is',
  'no', 'at', 'or', 'an', 'but',
};

Set<String> _stems(String clause) => {
  for (final w in RegExp(r'[A-Za-zऀ-ॿ]+').allMatches(clause))
    if (w[0]!.length >= 3 && !_empty.contains(w[0]!.toLowerCase()))
      w[0]!.length >= 6
          ? w[0]!.toLowerCase().substring(0, 5)
          : w[0]!.toLowerCase().replaceFirst(RegExp(r's$'), ''),
};

/// A "no" that only reaches what follows it.
final _negationBefore = _words(r'no|n0|nor|without|denies|denied|deny|never');

/// The words said to be so, said not to be so, and doubted.
class _Claims {
  final yes = <String>{};
  final no = <String>{};
  final sure = <String>{};
  final unsure = <String>{};

  _Claims(String text) {
    final joined = _joinLines(text.split('\n')).whereType<String>();
    for (final line in joined) {
      final clauses = _expand(line).split(
        RegExp(
          r'[;|!]|\.(?!\d)|(?<![A-Za-z])(?:but|however|with|has|had|'
          r'complains|reports|shows|presents|advised|given)(?![A-Za-z])',
          caseSensitive: false,
        ),
      );
      for (final clause in clauses) {
        var denying = false;
        var doubting = false;
        for (final piece in clause.split(',')) {
          final stems = _stems(piece);
          // A short item listed after a "no" or "?" falls under it.
          final listed = denying && stems.length <= 2;
          denying = isNegated(piece) || listed;
          doubting = _doubt.hasMatch(piece) || (doubting && stems.length <= 1);
          var denied = denying ? stems : <String>{};
          // "toothache and no swelling": only the swelling is denied.
          final first = _negation.firstMatch(piece);
          if (!listed &&
              first != null &&
              _negationBefore.matchAsPrefix(piece, first.start) != null) {
            final after = _stems(piece.substring(first.end));
            if (after.isNotEmpty) denied = after;
          }
          no.addAll(denied);
          yes.addAll(stems.difference(denied));
          (doubting ? unsure : sure).addAll(stems);
        }
      }
    }
  }
}

/// Conditions a write-up must not name unless the page does, beyond those
/// ending like "-itis".
const _diagnoses = {
  'diabetes', 'diabetic', 'hypertension', 'hypertensive', 'asthma', 'copd', //
  'infection', 'injury', 'sprain', 'strain', 'migraine', 'pneumonia',
  'malaria', 'dengue', 'typhoid', 'tuberculosis', 'jaundice', 'cancer',
  'carcinoma', 'tumour', 'tumor', 'stroke', 'epilepsy', 'eczema', 'psoriasis',
  'obesity', 'depression', 'anxiety', 'hernia', 'sciatica', 'lumbago',
  'vertigo', 'cataract', 'glaucoma', 'covid', 'viral', 'thyroid',
  'hypothyroidism', 'hyperthyroidism', 'cholesterol', 'abscess', 'ulcer',
};

/// Allergies, and what people are most often allergic to.
const _allergens = {
  'allergy', 'allergies', 'allergic', 'penicillin', 'sulpha', 'sulfa', //
  'aspirin', 'latex', 'iodine', 'nsaid', 'nsaids',
};

final _conditionEnding = RegExp(
  r'^[a-z]{3,}(?:itis|algia|aemia|emia|pathy|osis|ectomy)$',
);

/// Forms of one clinical word.
const _families = [
  ['pain', 'pains', 'painful'],
  ['ache', 'aches'],
  ['tender', 'tenderness'],
  ['cavity', 'cavities'],
  ['caries', 'carious'],
  ['fracture', 'fractured'],
  ['decay', 'decayed'],
  ['mobile', 'mobility'],
  ['impacted', 'impaction'],
  ['pocket', 'pockets'],
  ['allergy', 'allergies', 'allergic'],
  ['diabetes', 'diabetic'],
  ['hypertension', 'hypertensive'],
  ['swelling', 'swollen'],
  ['bleeding', 'bleed'],
  ['vomiting', 'vomit'],
  ['itching', 'itch'],
  ['weakness', 'weak'],
  ['dizziness', 'dizzy'],
  ['giddiness', 'giddy'],
  ['breathlessness', 'breathless'],
  ['stiffness', 'stiff'],
  ['numbness', 'numb'],
  ['oedema', 'edema'],
  ['diarrhoea', 'diarrhea'],
  ['anaemia', 'anemia'],
  ['tumour', 'tumor'],
  ['sulpha', 'sulfa'],
  ['nsaid', 'nsaids'],
];

String _family(String word) =>
    _families.firstWhere((f) => f.contains(word), orElse: () => [word]).first;

bool _isClinicalWord(String w) =>
    _symptoms.contains(w) ||
    _findings.contains(w) && w != 'mobile' ||
    _diagnoses.contains(w) ||
    _allergens.contains(w) ||
    _conditionEnding.hasMatch(w) && w != 'diagnosis' && w != 'prognosis';

/// The words of a text as a misreading-proof set, whole and letters only.
Set<String> _wordKeys(String text) => {
  for (final pattern in [r'[A-Za-z0-9|]+', r'[A-Za-z]+'])
    for (final m in RegExp(pattern).allMatches(text))
      ocrKey(_family(m[0]!.toLowerCase())),
};

final _medicineNamed = RegExp(
  r'(?<![A-Za-z])(?:tab|tabs|tablet|tablets|cap|caps|capsule|capsules|syp|'
  r'syr|syrup|inj|injection)(?![A-Za-z])[ \t.:\-]*'
  r'((?:[A-Za-z][A-Za-z0-9]*(?:[ \t\-]+|(?![A-Za-z0-9])))+)',
  caseSensitive: false,
);

/// Words after a medicine's form that are not part of its name.
const _notAName = {
  'once', 'twice', 'thrice', 'one', 'two', 'three', 'four', 'daily', 'at', //
  'when', 'for', 'after', 'before', 'with', 'without', 'x', 'od', 'bd', 'bid',
  'tds', 'tid', 'qid', 'hs', 'sos', 'and', 'or', 'then', 'to', 'in', 'on',
  'the', 'a', 'an', 'of', 'as', 'per', 'if', 'is', 'was', 'are', 'be', 'been',
  'should', 'given', 'taken', 'take', 'done', 'placed', 'advised', 'stopped',
  'continued', 'every', 'day', 'days', 'week', 'weeks', 'month', 'months',
  'morning', 'night', 'noon', 'evening', 'bedtime', 'food', 'meals', 'needed',
  'required', 'form', 'mg', 'ml', 'mcg',
};

/// Whether every medicine and condition [note] names is on the page.
bool _namesOnlyThePage(String note, String source) {
  final page = _wordKeys('$source\n${_expand(source)}');
  bool onPage(String w) => page.contains(ocrKey(_family(w)));
  for (final m in _medicineNamed.allMatches(note)) {
    for (final w in _lowerWords(m[1]!)) {
      if (_notAName.contains(w)) break;
      if (!onPage(w)) return false;
    }
  }
  return _lowerWords(note).where(_isClinicalWord).every(onPage);
}

/// Whether a write-up says nothing the page does not: no new number, dose
/// timing, cause, medicine or condition, and no "no" lost, added or doubt
/// dropped.
bool isFaithfulWriteUp(String note, String source) {
  if (!_namesOnlyThePage(note, source)) return false;
  final onPage = _numbers(source).toSet();
  if (_numbers(note).any((n) => !onPage.contains(n))) return false;
  for (final word in _numberWords) {
    if (!_words(word).hasMatch(note)) continue;
    final digit = '${_numberWords.indexOf(word) + 1}';
    final timing = RegExp('$word times', caseSensitive: false).hasMatch(note);
    if (!timing && !onPage.contains(digit) && !_words(word).hasMatch(source)) {
      return false;
    }
  }
  for (final e in _saidHowOften.entries) {
    if (e.key.hasMatch(note) && !e.value.hasMatch(source)) return false;
  }
  if (_cause.hasMatch(note) && !_cause.hasMatch(source)) return false;

  final page = _Claims(source);
  final written = _Claims(note);
  final deniedOnly = page.no.difference(page.yes);
  if (deniedOnly.any(written.yes.contains)) return false;
  if (written.no.any((w) => !page.no.contains(w))) return false;
  final doubtedOnly = page.unsure.difference(page.sure);
  return !doubtedOnly.any(written.sure.contains);
}
