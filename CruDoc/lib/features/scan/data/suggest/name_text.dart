/// Comparing names read off a scanned page: Devanagari to Latin, Indian
/// spelling variants, the letters an OCR mixes up, and lining a read name up
/// against a patient's. Pure Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';

final _devanagariDigit = RegExp(r'[०-९]');
final _devanagari = RegExp(r'[ऀ-ॿ]');

/// [value] with Devanagari digits as 0-9. The length does not change, so
/// positions in the result are positions in [value].
String asciiDigits(String value) => value.replaceAllMapped(
  _devanagariDigit,
  (m) => '${m[0]!.codeUnitAt(0) - 0x0966}',
);

bool hasDevanagari(String value) => _devanagari.hasMatch(value);

/// Marks that look like a colon and are never anything else on a form.
final _colonLike = RegExp(
  '[\uFF1A\uFE55\uFE13\uA789\u02D0\u02F8\u2236\u205A\u05C3\u0589]',
);

/// A visarga (or its Bengali and Gujarati twins) where only a colon can be
/// meant: after no Devanagari letter at all, or after a form's own label.
/// Words such as दुःख keep theirs.
final _strayVisarga = RegExp('(?<![\u0900-\u097F])[\u0903\u0983\u0A83]');

final _visargaAfterLabel = RegExp(
  r'(नां?व|नाम|रुग्ण|मरीज\u093C?|रोगी|वय|उम्र|आयु|लिंग|दिनांक|तारीख|तक्रार|'
  r'शिकायत|निदान|सल्ला|सलाह|औषधे|औषध|दवा|पत्ता|पता|क्रमांक|क्र|नंबर|मो|'
  r'मोबाईल|मोबाइल|फोन)\s*[\u0903\u0983\u0A83]',
);

/// [line] with whatever an OCR read for a colon made a colon.
String plainColons(String line) => line
    .replaceAll(_colonLike, ':')
    .replaceAll(_strayVisarga, ':')
    .replaceAllMapped(_visargaAfterLabel, (m) => '${m[1]}:');

// ───────────────────────── Transliteration ─────────────────────────

const _consonants = {
  'क': 'k', 'ख': 'kh', 'ग': 'g', 'घ': 'gh', 'ङ': 'n', //
  'च': 'ch', 'छ': 'chh', 'ज': 'j', 'झ': 'jh', 'ञ': 'n',
  'ट': 't', 'ठ': 'th', 'ड': 'd', 'ढ': 'dh', 'ण': 'n',
  'त': 't', 'थ': 'th', 'द': 'd', 'ध': 'dh', 'न': 'n', 'ऩ': 'n',
  'प': 'p', 'फ': 'ph', 'ब': 'b', 'भ': 'bh', 'म': 'm',
  'य': 'y', 'र': 'r', 'ऱ': 'r', 'ल': 'l', 'ळ': 'l', 'ऴ': 'l', 'व': 'v',
  'श': 'sh', 'ष': 'sh', 'स': 's', 'ह': 'h',
  // Letters with the dot already built in.
  'क़': 'q', 'ख़': 'kh', 'ग़': 'g', 'ज़': 'z',
  'ड़': 'd', 'ढ़': 'dh', 'फ़': 'f', 'य़': 'y',
};

/// What the dot under a letter turns it into.
const _dotted = {'k': 'q', 'j': 'z', 'ph': 'f'};

const _vowelLetters = {
  'अ': 'a', 'आ': 'a', 'इ': 'i', 'ई': 'i', 'उ': 'u', 'ऊ': 'u', 'ऋ': 'ri', //
  'ए': 'e', 'ऐ': 'ai', 'ओ': 'o', 'औ': 'au', 'ऑ': 'o', 'ऍ': 'e', 'ऎ': 'e',
  'ऒ': 'o',
};

const _vowelSigns = {
  'ा': 'a', 'ि': 'i', 'ी': 'i', 'ु': 'u', 'ू': 'u', 'ृ': 'ri', //
  'े': 'e', 'ै': 'ai', 'ो': 'o', 'ौ': 'au', 'ॉ': 'o', 'ॅ': 'e', 'ॆ': 'e',
  'ॊ': 'o',
};

class _Syllable {
  _Syllable(this.onset, this.vowel, {this.inherent = false});

  final String onset;
  String vowel;

  /// The vowel is the unwritten "a", which speech often drops.
  bool inherent;
  String coda = '';
}

/// One Devanagari word in Latin letters, dropping the unwritten "a" where it
/// is not spoken: सोहम → soham, कुलकर्णी → kulkarni.
String transliterate(String word) {
  // ज्ञ is one sound of its own in names (Dnyaneshwar).
  final chars = word.replaceAll('ज्ञ', '\u0001').split('');
  final parts = <_Syllable>[];
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    final consonant = c == '\u0001' ? 'dny' : _consonants[c];
    if (consonant != null) {
      var onset = consonant;
      if (i + 1 < chars.length && chars[i + 1] == '़') {
        onset = _dotted[onset] ?? onset;
        i++;
      }
      parts.add(_Syllable(onset, 'a', inherent: true));
    } else if (_vowelLetters[c] != null) {
      parts.add(_Syllable('', _vowelLetters[c]!));
    } else if (_vowelSigns[c] != null) {
      if (parts.isNotEmpty) {
        parts.last
          ..vowel = _vowelSigns[c]!
          ..inherent = false;
      }
    } else if (c == '्') {
      if (parts.isNotEmpty) {
        parts.last
          ..vowel = ''
          ..inherent = false;
      }
    } else if (c == 'ं' || c == 'ँ') {
      if (parts.isNotEmpty) {
        final next = i + 1 < chars.length ? chars[i + 1] : '';
        parts.last.coda = 'पफबभम'.contains(next) && next.isNotEmpty ? 'm' : 'n';
      }
    } else if (c == 'ः') {
      if (parts.isNotEmpty) parts.last.coda = 'h';
    } else if (!_devanagari.hasMatch(c)) {
      parts.add(_Syllable(c, ''));
    }
  }
  final n = parts.length;
  // The last "a" is silent, except after a joined pair (चंद्र → chandra).
  if (n > 1 && parts[n - 1].inherent && parts[n - 1].coda.isEmpty) {
    final before = parts[n - 2];
    final joined = before.vowel.isEmpty && before.onset.isNotEmpty;
    if (!joined) parts[n - 1].vowel = '';
  }
  // So is one between two sounded syllables (बोरीडकर → boridkar).
  for (var i = n - 2; i > 0; i--) {
    final s = parts[i];
    if (s.inherent &&
        s.coda.isEmpty &&
        parts[i - 1].vowel.isNotEmpty &&
        parts[i - 1].coda.isEmpty &&
        parts[i + 1].onset.isNotEmpty &&
        parts[i + 1].vowel.isNotEmpty) {
      s.vowel = '';
    }
  }
  return parts.map((s) => '${s.onset}${s.vowel}${s.coda}').join();
}

// ───────────────────────── Tokens ─────────────────────────

final _notLetterOrDigit = RegExp(r'[^a-z0-9]');

/// One word of a name as it is compared: lower case Latin letters and digits.
String comparableWord(String raw) {
  var w = raw.toLowerCase().replaceAll('|', 'l');
  if (hasDevanagari(w)) w = transliterate(asciiDigits(w));
  return w.replaceAll(_notLetterOrDigit, '');
}

/// Titles written before a name, as [comparableWord] sees the Latin ones.
const latinTitles = {
  'mr', 'mrs', 'ms', 'miss', 'master', 'mast', 'baby', 'dr', 'shri', //
  'shree', 'sri', 'smt', 'kum', 'km',
};

const devanagariTitles = {
  'श्री', 'श्रीमती', 'श्रीमति', 'कु', 'कुं', 'सौ', 'चि', 'डॉ', 'डा', 'डाॅ', //
};

/// Titles never meant as a name, safe to drop from a stored patient name.
const _storedTitles = {'mr', 'mrs', 'ms', 'dr', 'smt', 'shri'};

/// The comparable words of a name, titles in front left out.
List<String> nameWords(String name) {
  final words = <String>[];
  for (final chunk in name.split(RegExp(r'[\s,_\-/]+'))) {
    final pieces = chunk.split('.');
    for (var i = 0; i < pieces.length; i++) {
      final raw = pieces[i].trim();
      if (raw.isEmpty) continue;
      if (words.isEmpty &&
          (devanagariTitles.contains(raw) ||
              _storedTitles.contains(raw.toLowerCase()))) {
        continue;
      }
      var w = comparableWord(raw);
      if (w.isEmpty) continue;
      // "स." and "एस." style initials.
      if (hasDevanagari(raw) && raw.length == 1 && i < pieces.length - 1) {
        w = w.substring(0, 1);
      }
      words.add(w);
    }
  }
  return words;
}

// ───────────────────────── Similarity ─────────────────────────

/// Evens out spellings that sound the same: aa/a, ee/i, oo/u, w/v, ph/f and
/// doubled letters.
String soundFold(String word) {
  final s = word
      .replaceAll('ph', 'f')
      .replaceAll('ck', 'k')
      .replaceAll('q', 'k')
      .replaceAll('x', 'ks')
      .replaceAll('w', 'v')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u');
  final out = StringBuffer();
  var last = -1;
  for (final unit in s.codeUnits) {
    if (unit != last) out.writeCharCode(unit);
    last = unit;
  }
  return out.toString();
}

String _withoutTrailingA(String w) =>
    w.length > 3 && w.endsWith('a') ? w.substring(0, w.length - 1) : w;

/// Two letters as one number, either way round.
int _pairKey(int x, int y) => x < y ? (x << 16) | y : (y << 16) | x;

/// Letters an OCR takes for one another, and what swapping them costs.
final _closeLetters = {
  for (final pair in ['0o', '1l', '1i', 'il', '5s', '8b', 'uv', 'ce', 'bh'])
    _pairKey(pair.codeUnitAt(0), pair.codeUnitAt(1)): 0.3,
  _pairKey(0x69, 0x79): 0.4, // i, y
  _pairKey(0x6A, 0x7A): 0.5, // j, z
};

bool _isVowel(int c) =>
    c == 0x61 || c == 0x65 || c == 0x69 || c == 0x6F || c == 0x75;

double _swapCost(int x, int y) {
  if (x == y) return 0;
  final close = _closeLetters[_pairKey(x, y)];
  if (close != null) return close;
  final a = _isVowel(x), b = _isVowel(y);
  if (a && b) return 0.6;
  if (a || b) return 1;
  return 1.2; // Two different consonants: more likely another name.
}

double _addCost(String s, int i) {
  final c = s.codeUnitAt(i);
  final base = c == 0x68 ? 0.6 : (_isVowel(c) ? 0.8 : 1.0);
  // A different first letter usually means a different name (Neha, Sneha).
  return i == 0 ? base + 0.3 : base;
}

/// Whether the two letters ending at [i] of [two] look like the one before
/// [j] of [one]: rn as m, cl as d, vv as w.
bool _isMerge(String two, int i, String one, int j) {
  final first = two.codeUnitAt(i - 2), second = two.codeUnitAt(i - 1);
  return switch (one.codeUnitAt(j - 1)) {
    0x6D => first == 0x72 && second == 0x6E,
    0x64 => first == 0x63 && second == 0x6C,
    0x77 => first == 0x76 && second == 0x76,
    _ => false,
  };
}

/// Working rows, kept to save making them for every comparison.
var _rows = [for (var i = 0; i < 3; i++) Float64List(64)];

/// Weighted edit distance with swapped neighbours. Gives up above [limit].
double editCost(String a, String b, [double limit = 99]) {
  final n = a.length, m = b.length;
  if ((n - m).abs() * 0.6 > limit) return limit + 1;
  if (_rows.first.length <= m) {
    _rows = [for (var i = 0; i < 3; i++) Float64List(m * 2 + 1)];
  }
  var two = _rows[0];
  var one = _rows[1];
  var row = _rows[2];
  one[0] = 0;
  for (var j = 1; j <= m; j++) {
    one[j] = one[j - 1] + _addCost(b, j - 1);
  }
  var lastLow = 0.0;
  for (var i = 1; i <= n; i++) {
    row[0] = one[0] + _addCost(a, i - 1);
    var low = row[0];
    for (var j = 1; j <= m; j++) {
      var best =
          one[j - 1] + _swapCost(a.codeUnitAt(i - 1), b.codeUnitAt(j - 1));
      final dropped = one[j] + _addCost(a, i - 1);
      if (dropped < best) best = dropped;
      final added = row[j - 1] + _addCost(b, j - 1);
      if (added < best) best = added;
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        best = math.min(best, two[j - 2] + 0.6);
      }
      if (i > 1 && _isMerge(a, i, b, j)) {
        best = math.min(best, two[j - 1] + 0.3);
      }
      if (j > 1 && _isMerge(b, j, a, i)) {
        best = math.min(best, one[j - 2] + 0.3);
      }
      row[j] = best;
      if (best < low) low = best;
    }
    if (low > limit && lastLow > limit) return limit + 1;
    lastLow = low;
    final spare = two;
    two = one;
    one = row;
    row = spare;
  }
  return one[m];
}

/// The most editing two words of this length may need and still be the same.
double _allowed(int length) {
  if (length <= 2) return 0;
  if (length == 3) return 0.5;
  if (length == 4) return 1.2;
  if (length <= 6) return 1.3;
  if (length <= 9) return 2.0;
  return 2.8;
}

/// How alike two comparable words are: 1 is identical, 0 is unrelated.
/// [foldA] and [foldB] save folding them again.
double wordSimilarity(String a, String b, {String? foldA, String? foldB}) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  final fa = foldA ?? soundFold(a);
  final fb = foldB ?? soundFold(b);
  if (fa == fb) return 0.96;
  if (_withoutTrailingA(fa) == _withoutTrailingA(fb)) return 0.94;
  double score(String x, String y) {
    final length = math.max(x.length, y.length);
    final limit = _allowed(length);
    if (limit == 0) return 0;
    final cost = editCost(x, y, limit);
    return cost > limit + 1e-9 ? 0 : 1 - cost / length;
  }

  final asRead = score(a, b);
  if (fa == a && fb == b) return asRead;
  return math.max(asRead, 0.99 * score(fa, fb));
}

/// Words less alike than this are not the same word.
const kWordFloor = 0.69;

// ───────────────────────── Lining names up ─────────────────────────

enum NameShape {
  /// First name and surname both read.
  full,

  /// One of them in full, the other only as its initial.
  initials,

  firstOnly,
  surnameOnly,

  /// A patient with one name only, read alone.
  single,
  none,
}

/// One read word and the patient's word it was taken for.
class WordPair {
  const WordPair(this.read, this.known, this.similarity);

  final String read;
  final String known;
  final double similarity;
}

class NameAlignment {
  const NameAlignment(this.shape, this.value, this.pairs);

  static const none = NameAlignment(NameShape.none, 0, []);

  final NameShape shape;

  /// 0–1: how well the read words stand for this name.
  final double value;
  final List<WordPair> pairs;

  /// The weakest word that was matched.
  double get weakest => pairs.isEmpty
      ? 0
      : pairs.map((p) => p.similarity).reduce((a, b) => math.min(a, b));
}

class _Option {
  _Option(this.target, this.start, this.length, this.word, this.similarity);

  final int target;
  final int start;
  final int length;
  final String word;
  final double similarity;
}

/// Lines up the words [read] off a page with a person's name [known] (first
/// name first). Order, joined and split words, initials and extra middle
/// names are all allowed for. [tryJoined] false skips comparing the names run
/// together, for a caller that knows they cannot be.
NameAlignment alignName(
  List<String> read,
  List<String> known, {
  double Function(String read, String known)? similarity,
  bool tryJoined = true,
}) {
  if (read.isEmpty || known.isEmpty) return NameAlignment.none;
  final same = similarity ?? wordSimilarity;

  final options = <_Option>[];
  for (var i = 0; i < read.length; i++) {
    for (var length = 1; length <= 2 && i + length <= read.length; length++) {
      if (length == 2 && (read[i].length < 2 || read[i + 1].length < 2)) {
        continue;
      }
      final word = length == 1 ? read[i] : '${read[i]}${read[i + 1]}';
      if (word.length < 2) continue;
      for (var t = 0; t < known.length; t++) {
        if (known[t].length < 2) continue;
        final s = same(word, known[t]);
        if (s >= kWordFloor) options.add(_Option(t, i, length, word, s));
      }
    }
  }
  options.sort((a, b) {
    final bySimilarity = b.similarity.compareTo(a.similarity);
    if (bySimilarity != 0) return bySimilarity;
    final byLength = a.length.compareTo(b.length);
    return byLength != 0 ? byLength : a.start.compareTo(b.start);
  });

  final matched = <int, _Option>{};
  final used = <int>{};
  for (final o in options) {
    if (matched.containsKey(o.target)) continue;
    var free = true;
    for (var i = o.start; i < o.start + o.length; i++) {
      if (used.contains(i)) free = false;
    }
    if (!free) continue;
    matched[o.target] = o;
    for (var i = o.start; i < o.start + o.length; i++) {
      used.add(i);
    }
  }

  final result = _shapeOf(read, known, matched, used);
  if (!tryJoined || result.shape == NameShape.full || known.length < 2) {
    return result;
  }
  final joined = _joined(read, known);
  return joined != null && joined.value > result.value ? joined : result;
}

/// A name written as one word, or broken into pieces.
NameAlignment? _joined(List<String> read, List<String> known) {
  final forms = <String>{
    known.join(),
    '${known.first}${known.last}',
    '${known.last}${known.first}',
  };
  final words = <String>{
    for (final w in read)
      if (w.length >= 6) w,
    if (read.length > 1 && read.join().length >= 6) read.join(),
  };
  var best = 0.0;
  var bestWord = '';
  var bestForm = '';
  for (final word in words) {
    for (final form in forms) {
      if ((word.length - form.length).abs() > 3) continue;
      final s = wordSimilarity(word, form);
      if (s > best) {
        best = s;
        bestWord = word;
        bestForm = form;
      }
    }
  }
  if (best < 0.8) return null;
  return NameAlignment(NameShape.full, best * 0.98, [
    WordPair(bestWord, bestForm, best),
  ]);
}

NameAlignment _shapeOf(
  List<String> read,
  List<String> known,
  Map<int, _Option> matched,
  Set<int> used,
) {
  if (matched.isEmpty) return NameAlignment.none;
  final pairs = [
    for (final e in matched.entries)
      WordPair(e.value.word, known[e.key], e.value.similarity),
  ];
  var total = 0.0;
  var weight = 0;
  for (final p in pairs) {
    total += p.similarity * p.known.length;
    weight += p.known.length;
  }
  final mean = total / weight;
  final spare = [
    for (var i = 0; i < read.length; i++)
      if (!used.contains(i)) read[i],
  ];

  if (known.length == 1) {
    final extra = spare.any((w) => w.length >= 3);
    return extra
        ? NameAlignment(NameShape.firstOnly, 0.6 * mean, pairs)
        : NameAlignment(NameShape.single, 0.75 * mean, pairs);
  }

  final last = known.length - 1;
  final first = matched[0];
  final surname = matched[last];
  if (first != null && surname != null) {
    var value = mean;
    if (matched.length < known.length) value *= 0.97;
    // A first name found in the middle is usually a father's name:
    // "Soham Anil Boridkar" is not Anil Boridkar.
    final inPlace =
        read.length < 3 ||
        first.start == 0 ||
        first.start == surname.start + surname.length;
    if (!inPlace) value *= 0.75;
    return NameAlignment(NameShape.full, value, pairs);
  }
  if (first == null && surname == null) return NameAlignment.none;

  final missing = known[first == null ? 0 : last];
  final initialled = spare.any(
    (w) =>
        (w.length == 1 && missing.startsWith(w)) ||
        (missing.length == 1 && w.startsWith(missing)),
  );
  if (initialled) return NameAlignment(NameShape.initials, 0.72 * mean, pairs);
  // Another word or initial where this patient's other name should be.
  if (spare.isNotEmpty) return NameAlignment.none;
  return first != null
      ? NameAlignment(NameShape.firstOnly, 0.55 * mean, pairs)
      : NameAlignment(NameShape.surnameOnly, 0.45 * mean, pairs);
}

// ───────────────────────── Real names ─────────────────────────

/// How a name sounds, for telling a respelling from another name.
String nameSound(String word) {
  final s = soundFold(word);
  return s.endsWith('y') ? '${s.substring(0, s.length - 1)}i' : s;
}

/// Common Indian first names and surnames. Many differ by one letter (Patil
/// and Patel, Seema and Reema), so reading one of these is not a misreading
/// of another.
final commonNameSounds = {
  for (final n
      in ('aakash abhay abhijit abhishek aditya ajay ajit akash akshay alok aman '
              'amar amit amol anand anant anil aniket ankit ankur anup arjun arun '
              'arvind ashish ashok atul avinash bharat bhavesh chetan chirag darshan '
              'deepak dilip dinesh gaurav girish gopal govind harish harsh hemant '
              'hitesh jatin jay jayesh jitendra kailas kamal kapil karan kartik '
              'kiran kishor krishna kunal lalit lokesh madhav mahendra mahesh manish '
              'manoj mayur milind mohan mohit mukesh nagesh naresh narendra naveen '
              'neeraj nikhil nilesh nitin omkar pankaj parag paresh pavan pradeep '
              'prakash pramod pranav prasad prashant pratik praveen rahul raj rajan '
              'rajat rajendra rajesh rajiv rakesh ram raman ramesh ravi ravindra '
              'rohan rohit sachin sagar sahil salim sameer samir sandeep sanjay '
              'santosh satish saurabh shailesh shankar sharad shashank shekhar '
              'shivam shubham shyam siddharth soham sohan somnath subhash sudhir '
              'suhas sumit sunil suraj suresh sushil swapnil tanmay tushar uday '
              'umesh vaibhav vasant vijay vikas vikram vilas vinay vinod vishal '
              'vishnu vivek yash yogesh mohammed imran irfan salman faisal asif arif '
              'javed iqbal farhan nadeem riyaz shahid wasim zaheer joseph john david '
              'thomas george harpreet gurpreet manpreet jaspreet hardeep kuldeep '
              'mandeep aarti aditi aishwarya alka amita amruta anagha ananya anita '
              'anjali ankita aparna archana asha ashwini bharti bhavana deepa '
              'deepali deepika devyani dipti divya gauri geeta harsha heena hema '
              'isha jaya jyoti kajal kalpana kamala kanchan kavita ketaki kirti '
              'komal lata laxmi leena madhuri mala mamta manasi manisha manju meena '
              'meera megha mohini monika mrunal namrata nanda neelam neema neeta '
              'neha nidhi nikita nisha pallavi payal pooja poonam prachi pragati '
              'pratibha preeti priya priyanka radha rajani rakhi rani rashmi reena '
              'reema rekha renu reshma ritu riya diya siya rohini rupali sadhana '
              'sakshi sandhya sangeeta sanika sapna sarika savita seema shalini '
              'sheetal shilpa shobha shraddha shruti shubhangi shweta smita sneha '
              'sonal sonali sonam sonia sudha sujata suman sunanda sunita supriya '
              'surekha sushma swapna swati tanuja tanvi tara trupti uma urmila usha '
              'vaishali vandana varsha vidya vinita yamini yogita fatima ayesha '
              'nasreen shabana shaheen farida zainab mary maria rutuja agarwal ahire '
              'apte arora bagul bajaj bakshi banerjee bansal bapat barve basu bhagat '
              'bhalerao bhandari bhat bhatt bhatia bhide bhosale bose chandra '
              'chatterjee chaudhari chavan chawla chitnis chopra das datta dave deo '
              'deodhar desai deshmukh deshpande dhawan dixit dubey dutta gadgil '
              'gadre gaikwad gandhi garg gawande ghate ghosh gill goel gokhale gore '
              'goswami goyal gupta inamdar iyengar iyer jadhav jagtap jain jani jha '
              'joshi kadam kale kamat kamble kapadia kapoor karnik kashyap kaur '
              'kelkar khan khanna kher kohli kolhe kulkarni kumar kumari lad lal '
              'lele limaye lokhande mahajan mali malik malhotra mane mathur mehta '
              'menon mishra mistry mittal modak modi mohite more mukherjee mulla '
              'nadkarni naidu naik nair nanda narang nayak nene nikam ojha oak pai '
              'pal palekar pandey pandit pant parab parekh parikh patel pathak '
              'pathan patil patki pawar phadke pillai powar prabhu prasad puri '
              'purohit qureshi rai rajput rana ranade rane rao rathi rathod raut '
              'rawat reddy roy sahni saini sane sapre sarkar sathe saxena sen sethi '
              'shah shaikh sharma shastri shetty shinde shirke shukla singh sinha '
              'solanki soman soni sood srivastava tambe tandon tendulkar thakkar '
              'thakur thorat tiwari trivedi tripathi upadhyay vaidya varma verma '
              'vora vyas wadkar wagh yadav ansari siddiqui sayyed syed momin '
              'fernandes dsouza pereira rodrigues pinto sandhu sidhu dhillon grewal '
              'bedi mann dandekar bokil ')
          .trim()
          .split(' '))
    nameSound(n),
};

// ───────────────────────── OCR look-alikes ─────────────────────────

/// A word with the letters an OCR confuses made the same: equal keys mean
/// the same word, perhaps misread.
String ocrKey(String word) => word
    .toLowerCase()
    .replaceAll('rn', 'm')
    .replaceAll('cl', 'd')
    .replaceAll('vv', 'w')
    .replaceAll('0', 'o')
    .replaceAll(RegExp(r'[1l|]'), 'i')
    .replaceAll('5', 's')
    .replaceAll('8', 'b')
    .replaceAll('u', 'v')
    .replaceAll('c', 'e')
    .replaceAll('h', 'b');
