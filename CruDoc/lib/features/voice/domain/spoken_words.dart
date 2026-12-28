/// Puts a sentence said in an Indian language, or in a mix, into the plain
/// English words the voice parsers know, before any of them reads it:
///
///   "रिया को कल शाम 5 बजे book करो" → "riya tomorrow evening 5 o clock book"
///   "Riya chi appointment udya sakali 10 vajta" →
///       "riya appointment tomorrow morning 10 o clock"
///
/// Sarvam already writes English words in English letters ("dashboard"); what
/// is left in the speaker's own script is names, days, times and small words.
/// Days, parts of the day, clock words and a few verbs are translated here;
/// anything else, names above all, is spelled in English letters and never
/// guessed at. A sentence with no Indian words in it comes back untouched.
///
/// Covers Hindi, Marathi, Gujarati, Punjabi, Bengali, Assamese, Odia, Tamil,
/// Telugu, Kannada and Malayalam. Pure Dart.
library;

import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart'
    show transliterate;

/// The clinic's patients by how each word of their names sounds. Built once
/// for many sentences: a clinic can have thousands.
Map<String, String> nameSounds(Iterable<String> names) => {
  for (final n in names)
    for (final w in n.toLowerCase().split(_notLatin))
      if (w.length > 1) ...{
        _soundKey(w): w,
        if (_bones(w).length > 3) _bones(w): w,
      },
};

/// The consonants alone, marked so they never pass for a sound: vowels are
/// what changes most from script to script (প্যাটেল, पटेल, Patel).
String _bones(String s) {
  final k = _soundKey(s);
  return k.isEmpty
      ? ''
      : '~${k[0]}${k.substring(1).replaceAll(RegExp('[aeiou]'), '')}';
}

/// [text] in words the parsers know. [names] (from [nameSounds]) decide where
/// a name ends and its case ending begins ("रियाची" → "riya"); it is only
/// called for a sentence that needs it.
String plainSpeech(String text, {Map<String, String> Function()? names}) {
  if (!_indic.hasMatch(text) && !_romanCue.hasMatch(text.toLowerCase())) {
    return text;
  }
  final known = names?.call() ?? const <String, String>{};
  final whole = _answers[_plainScript(text).replaceAll(_edges, '')];
  if (whole != null) return whole;

  // Each script run is a word of its own: "5টায়" is "5" and "টায়".
  final words = [
    for (final m in _word.allMatches(_plainScript(text).toLowerCase()))
      if (m[0]!.replaceAll(_edges, '') case final w when w.isNotEmpty) w,
  ];
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    final next = i + 1 < words.length ? words[i + 1] : '';
    final said = _indic.hasMatch(w)
        ? _native(w, next, out, known)
        : _roman(w, next, out, known);
    if (said == _not) {
      // The "don't" comes after the verb: "cancel मत करो".
      out.insert(out.isEmpty ? 0 : out.length - 1, 'dont');
    } else if (said == _th) {
      if (out.isNotEmpty && _number.hasMatch(out.last)) {
        out
          ..insert(out.length - 1, 'on')
          ..add('th');
      }
    } else if (said == _later) {
      // "2 दिन बाद": "in 2 days".
      final n = out.length;
      if (n > 1 &&
          _units.contains(out[n - 1]) &&
          _number.hasMatch(out[n - 2])) {
        out.insert(n - 2, 'in');
      } else {
        out.add('after');
      }
    } else if (said.isNotEmpty) {
      out.add(said);
    }
  }
  var s = out.join(' ');
  // நாளை மறுநாள், "tomorrow's next day": one day, not two.
  s = s.replaceAll('tomorrow day after tomorrow', 'day after tomorrow');
  // The verb comes last in these languages and first in English.
  for (final verb in const ['show', 'open', 'go to']) {
    if (s.endsWith(' $verb')) {
      s = '$verb ${s.substring(0, s.length - verb.length - 1)}';
    }
  }
  return s.trim();
}

// ── One word ────────────────────────────────────────────────────────────

const _not = '\u0001not';
const _th = '\u0001th';
const _later = '\u0001later';
const _units = {'days', 'weeks', 'hours', 'minutes'};
const _clock = 'o clock';

String _native(
  String w,
  String next,
  List<String> out,
  Map<String, String> known,
) {
  final afterNumber = out.isNotEmpty && _number.hasMatch(out.last);
  if (_clockWords.contains(w)) {
    // மணி is also a name (Mani); after a number it is the clock.
    return afterNumber ? _clock : _spell(w, known);
  }
  if (_dateWords.contains(w)) return afterNumber ? _th : 'date';
  final unit = _unitWords[w];
  if (unit != null && afterNumber) return unit;
  final hour = _hours[w];
  if (hour != null) {
    // "पाच वाजता", "साडे पाच": an hour. On its own the word may be anything
    // ("दो" is also "give").
    final cued =
        _clockWords.contains(next) ||
        (out.isNotEmpty &&
            (out.last.endsWith(' past') || out.last.endsWith(' to')));
    if (cued) return '$hour';
  }
  // "साडेपाच" in one word.
  for (final e in _parts.entries) {
    if (w == e.key) return e.value;
    if (w.startsWith(e.key)) {
      final h = _hours[w.substring(e.key.length)];
      if (h != null) return '${e.value} $h';
    }
  }
  final half = _halfHours[w];
  if (half != null) return 'half past $half';
  // সন্ধ্যা is the evening and also Sandhya, नवीन is "new" and also Naveen.
  if (_eveningOrName.contains(w)) {
    return _digits.hasMatch(next) ? 'evening' : _spell(w, known);
  }
  if (_newOrName.contains(w)) {
    return _patientWords.hasMatch(next) ? 'new' : _spell(w, known);
  }
  final word = _words[w];
  if (word != null) return word;
  final day = _weekday(w);
  if (day != null) return day;
  final spelled = _spell(w, known);
  // English said in the middle of Hindi, as the live words write it before
  // the final ones put it in English letters: "डैशबोर्ड".
  final borrowed = _borrowed[_bones(spelled)];
  if (borrowed != null) return borrowed;
  // A patient's name is never a screen's.
  if (known[_soundKey(spelled)] == spelled) return spelled;
  for (final (sound, one, many) in _screenWords) {
    final m = sound.firstMatch(spelled);
    if (m != null) {
      return m.groupCount > 0 && m[1] != null ? many : one;
    }
  }
  return spelled;
}

String _roman(
  String w,
  String next,
  List<String> out,
  Map<String, String> known,
) {
  if (_romanClock.contains(w)) {
    return out.isNotEmpty && _number.hasMatch(out.last) ? _clock : w;
  }
  final unit = _romanUnits[w];
  if (unit != null && out.isNotEmpty && _number.hasMatch(out.last)) return unit;
  final hour = _romanHours[w];
  if (hour != null &&
      (_romanClock.contains(next) ||
          next == 'baje' ||
          (out.isNotEmpty && _romanParts.contains(out.last)))) {
    return '$hour';
  }
  final word = _romanWords[w];
  if (word != null) return word;
  final day = _romanDay.firstMatch(w);
  if (day != null) return _romanDays[day[1]!]!;
  // A small word that is also a patient's name stays: "Kara", "La".
  final loose = _romanLoose[w];
  if (loose != null && !known.containsKey(_soundKey(w))) return loose;
  return _isEnglish(w) ? w : _unglue(w, w, _romanEndings, (s) => s, known);
}

/// Numbers and the words these sentences borrow are left alone by [_unglue]
/// anyway (they are no patient's name); this only saves the work.
bool _isEnglish(String w) => w.length < 5 || _digits.hasMatch(w);

String? _weekday(String w) {
  for (final e in _dayStems.entries) {
    if (w.startsWith(e.key)) return e.value;
  }
  return null;
}

/// [w] in English letters, without its case ending when that leaves the name
/// of a patient and the whole word doesn't.
String _spell(String w, Map<String, String> known) =>
    _unglue(w, _latin(w), _endings, _latin, known);

String _unglue(
  String w,
  String whole,
  List<String> endings,
  String Function(String) spell,
  Map<String, String> known,
) {
  if (known.isEmpty) return whole;
  final tamil = w.runes.any(_isTamil);
  String? named(String s) {
    for (final t in [s, if (tamil) ..._tamilReadings(s)]) {
      final name = known[_soundKey(t)];
      if (name != null) return name;
    }
    return null;
  }

  final same = named(whole);
  if (same != null) return same;
  for (final e in endings) {
    if (!w.endsWith(e) || w.length - e.length < 2) continue;
    final stem = spell(w.substring(0, w.length - e.length));
    // The south says the last unwritten "a" that the north drops.
    final name = named(stem) ?? named('${stem}a');
    if (name != null) return name;
    // Near enough to know where the ending starts, not whose name it is.
    if (known.containsKey(_bones(stem)) && !known.containsKey(_bones(whole))) {
      return stem;
    }
  }
  return whole;
}

bool _isTamil(int c) => c >= 0x0B80 && c < 0x0C00;

/// Other ways to read a Tamil spelling: ராகுல் is Ragul or Rahul, பாலா Pala
/// or Bala.
Iterable<String> _tamilReadings(String s) sync* {
  final h = s.replaceAll('g', 'h');
  yield h;
  const soft = {'p': 'b', 'k': 'g', 't': 'd', 's': 'j'};
  final first = s.isEmpty ? null : soft[s[0]];
  if (first != null) {
    yield first + s.substring(1);
    yield first + h.substring(1);
  }
}

// ── Scripts ─────────────────────────────────────────────────────────────

/// Devanagari to Malayalam: nine scripts laid out letter for letter alike,
/// 128 code points apart.
final _indic = RegExp('[\u0900-\u0D7F]');
final _word = RegExp('[\u0900-\u0D7F]+|[^\\s\u0900-\u0D7F]+');
final _notLatin = RegExp('[^a-z]+');
final _edges = RegExp(r'''^[\s.,;!?|"'()]+|[\s.,;!?|"'()]+$''');
final _digits = RegExp(r'^\d');
final _number = RegExp(r'\d$');
final _patientWords = RegExp(
  '^(patient|patients|appointment|entry|मरीज|रुग्ण|पेशंट|पेशेंट)',
);

/// One spelling for each letter: own digits as 0-9, the dot below left out
/// (ढ़ and ढ), joiners dropped, Malayalam's closing letters opened up.
String _plainScript(String text) {
  final b = StringBuffer();
  for (final c in text.runes) {
    if (c == 0x200C || c == 0x200D) continue;
    // The danda, and its double.
    if (c == 0x0964 || c == 0x0965) {
      b.write(' ');
      continue;
    }
    if (c < 0x0900 || c > 0x0D7F) {
      b.writeCharCode(c);
      continue;
    }
    final at = c & 0x7F;
    final dotted = _undotted[c];
    if (dotted != null) {
      b.write(dotted);
    } else if (at >= 0x66 && at <= 0x6F) {
      b.write(at - 0x66);
    } else if (at == 0x3C && c < 0x0B80) {
      continue;
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}

const _undotted = {
  0x0958: 'क', 0x0959: 'ख', 0x095A: 'ग', 0x095B: 'ज', 0x095C: 'ड', //
  0x095D: 'ढ', 0x095E: 'फ', 0x095F: 'य', 0x0929: 'न', 0x0931: 'र',
  0x09DC: 'ড', 0x09DD: 'ঢ', 0x09DF: 'য',
  0x0A33: 'ਲ', 0x0A36: 'ਸ', 0x0A59: 'ਖ', 0x0A5A: 'ਗ', 0x0A5B: 'ਜ', 0x0A5E: 'ਫ',
  0x0B5C: 'ଡ', 0x0B5D: 'ଢ',
  0x0D7A: 'ണ്', 0x0D7B: 'ന്', 0x0D7C: 'ര്', 0x0D7D: 'ല്', 0x0D7E: 'ള്',
};

/// [w] in English letters, by way of the Devanagari letter in the same place.
String _latin(String w) {
  final b = StringBuffer();
  for (final c in w.runes) {
    final own = _ownLetters[c];
    if (own != null) {
      b.write(own);
      continue;
    }
    final d = c < 0x0900 || c > 0x0D7F ? c : 0x0900 + (c & 0x7F);
    b.write(_shared[d] ?? String.fromCharCode(d));
  }
  final s = transliterate(b.toString()).replaceAll(RegExp('[^a-z0-9]'), '');
  return w.runes.any(_isTamil) ? _voiced(s) : s;
}

/// Letters whose place in the chart holds something else in Devanagari.
const _ownLetters = {
  0x09F0: 'र', 0x09F1: 'व', // Assamese
  0x0A70: 'ं', 0x0A71: '', // Gurmukhi tippi, addak
  0x0B5F: 'य', 0x0B71: 'व', // Odia
  0x0BB4: 'ल', 0x0D34: 'ल', // zh
  0x0D57: 'ौ', 0x0BD7: 'ौ', 0x09D7: 'ौ',
};

/// The southern scripts' short e and o, and rarer letters.
const _shared = {0x090E: 'ए', 0x0912: 'ओ', 0x0946: 'े', 0x094A: 'ो'};

/// Tamil writes one letter for k and g, t and d, p and b: between vowels and
/// after n or m it is the soft one ("ராகவன்" → "ragavan").
String _voiced(String s) => s
    .replaceAllMapped(
      RegExp('(?<=[aeiounm])(ch|k|t|p)(?=[aeiou])'),
      (m) => const {'k': 'g', 't': 'd', 'p': 'b', 'ch': 's'}[m[1]]!,
    )
    .replaceFirst(RegExp('^ch(?=[aeiou])'), 's');

/// Spellings of one name that sound the same: Riya and Ria, Pooja and Puja.
String _soundKey(String s) {
  var k = s.toLowerCase().replaceAll(_notLatin, '');
  const pairs = [
    ('ee', 'i'), ('oo', 'u'), ('aa', 'a'), ('ph', 'f'), ('w', 'v'), //
    ('z', 'j'), ('q', 'k'), ('ck', 'k'), ('iy', 'i'), ('y', 'i'),
  ];
  for (final (from, to) in pairs) {
    k = k.replaceAll(from, to);
  }
  if (k.length > 1) k = k[0] + k.substring(1).replaceAll('h', '');
  k = k.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  // The last "a" comes and goes between scripts: Ashok, Ashoka.
  return k.length > 4 && k.endsWith('a') ? k.substring(0, k.length - 1) : k;
}

// ── Vocabulary, native scripts ──────────────────────────────────────────
//
// Spelled as [_plainScript] leaves them: no dot below, no joiners.

Map<String, T> _table<T>(Map<T, String> rows) => {
  for (final e in rows.entries)
    for (final w in _plainScript(e.value).split(RegExp(r'\s+')))
      if (w.isNotEmpty) w: e.key,
};

Set<String> _set(String words) =>
    _plainScript(words).split(RegExp(r'\s+')).toSet()..remove('');

final _words = _table(const {
  'today':
      'आज आजच आजचा आजची આજે આજ আজ আজকে আজি ਅੱਜ ଆଜି இன்று இன்னைக்கு இன்னிக்கு '
      'ఈరోజు ఇవాళ నేడు ಇಂದು ಇವತ್ತು ഇന്ന് ഇന്നു',
  // Hindi's कल is either side of today; a booking looks ahead.
  'tomorrow':
      'कल उद्या उद्याची उद्याचा उद्याला કાલે કાલ આવતીકાલે আগামীকাল কাল কালকে '
      'কাইলৈ অহাকালি ਕੱਲ੍ਹ ਕੱਲ ਭਲਕੇ କାଲି ଆସନ୍ତାକାଲି நாளை நாளைக்கு நாளைய '
      'రేపు రేపటి రేపటికి ನಾಳೆ ನಾಳೆಗೆ ನಾಳೆಯ നാളെ നാളത്തെ',
  'yesterday':
      'काल कालचा कालची ગઈકાલે ગઇકાલે গতকাল কালি যোৱাকালি ଗତକାଲି நேற்று நேத்து '
      'నిన్న ನಿನ್ನೆ ഇന്നലെ',
  'day after tomorrow':
      'परसों परसो परवा પરમદિવસે પરમદિવસ পরশু পৰহি পৰশু ਪਰਸੋਂ ପଅରଦିନ '
      'நாளன்னைக்கு நாளன்னிக்கு மறுநாள் நாளைமறுநாள் ఎల్లుండి ಎಲ್ಲುಂಡಿ '
      'ನಾಡಿದ್ದು ನಾಳಿದ್ದು മറ്റന്നാള് മറ്റന്നാൾ',
  'morning':
      'सुबह सवेरे सकाळी सकाळ सकाळचा सकाळची સવારે સવાર সকাল সকালে ৰাতিপুৱা '
      'পুৱা ਸਵੇਰੇ ਸਵੇਰ ସକାଳ ସକାଳେ காலை காலையில் காலைல ఉదయం పొద్దున '
      'పొద్దున్న ಬೆಳಿಗ್ಗೆ ಬೆಳಗ್ಗೆ ಬೆಳಗಿನ രാവിലെ',
  'afternoon':
      'दोपहर दुपारी दुपार दुपारचा दुपारची બપોરે બપોર દુપોરે দুপুর দুপুরে '
      'দুপৰীয়া ਦੁਪਹਿਰ ਦੁਪਹਿਰੇ ଦ୍ୱିପ୍ରହର ଦୁଇପହର ଖରାବେଳେ மதியம் மத்தியானம் '
      'మధ్యాహ్నం ಮಧ್ಯಾಹ್ನ ഉച്ചയ്ക്ക് ഉച്ചക്ക് ഉച്ച',
  'evening':
      'शाम सायंकाळी संध्याकाळी संध्याकाळ संध्याकाळचा સાંજે સાંજ সন্ধ্যায় '
      'সন্ধ্যাবেলা বিকেল বিকেলে বিকাল বিকালে গধূলি আবেলি ਸ਼ਾਮ ਸ਼ਾਮੀਂ '
      'ସନ୍ଧ୍ୟାରେ ସଞ୍ଜବେଳେ மாலை மாலையில் சாயங்காலம் సాయంత్రం సాయంకాలం ಸಂಜೆ '
      'ಸಾಯಂಕಾಲ വൈകിട്ട് വൈകുന്നേരം വൈകീട്ട്',
  'night':
      'रात रात्री રાત્રે રાતે রাত রাতে ৰাতি ਰਾਤ ਰਾਤੀਂ ରାତି ରାତିରେ இரவு ராத்திரி '
      'రాత్రి ರಾತ್ರಿ രാത്രി',
  'next':
      'अगले अगला अगली पुढच्या पुढील આવતા આવતી আগামী পরের অহা ਅਗਲੇ ਅਗਲੀ ଆସନ୍ତା '
      'அடுத்த వచ్చే తదుపరి ಮುಂದಿನ അടുത്ത',
  'week':
      'हफ्ते हफ्ता सप्ताह आठवड्यात आठवडा અઠવાડિયે અઠવાડિયામાં সপ্তাহে সপ্তাহ '
      'ਹਫਤੇ ਹਫ਼ਤੇ ସପ୍ତାହରେ ସପ୍ତାହ வாரம் వారం ವಾರ ആഴ്ച',
  'show':
      'दिखाओ दिखाएं दिखाएँ दिखाये दिखाइए दिखा दिखाना दाखव दाखवा બતાવો બતાવ દેખાડો দেখাও দেখান '
      'দেখাওক দেখুৱাওক ਦਿਖਾਓ ਵਿਖਾਓ ਦਿਖਾ ଦେଖାଅ ଦେଖାନ୍ତୁ காட்டு காட்டுங்கள் '
      'காட்டுங்க காமி చూపించు చూపించండి చూపు ತೋರಿಸಿ ತೋರಿಸು കാണിക്കൂ കാണിക്കുക '
      'കാണിക്ക്',
  'open':
      'खोलो खोलें खोलिये खोल खोलिए खोलना उघड उघडा ખોલો ખોલ খোলো খুলুন খোল খোলক ਖੋਲ੍ਹੋ ਖੋਲੋ '
      'ଖୋଲ ଖୋଲନ୍ତୁ திற திறக்கவும் திறங்க తెరువు తెరవండి ತೆರೆ ತೆರೆಯಿರಿ '
      'തുറക്കൂ തുറക്കുക',
  // "Schedule पर जाओ", "schedule ಗೆ ಹೋಗಿ".
  'go to':
      'जाओ जाइए जाइये चलो चलिए जा जाऊ चला જાઓ જાવ ચાલો যাও যান চলো চলুন যাওক '
      'ਜਾਓ ਚਲੋ ਚੱਲੋ ଯାଅ ଯାଆନ୍ତୁ ଚାଲ போ போங்க போங்கள் செல் செல்லவும் '
      'వెళ్ళు వెళ్లు వెళ్ళండి వెళ్లండి ಹೋಗು ಹೋಗಿ ಹೋಗೋಣ പോകൂ പോകുക പോ',
  'patients':
      'मरीजों मरीजो रुग्णांची रुग्णांचे रुग्णांना દર્દીઓ દર્દીઓની রোগীদের রোগীরা '
      'ৰোগীসকলৰ ਮਰੀਜਾਂ ਮਰੀਜ਼ਾਂ ରୋଗୀମାନେ ରୋଗୀମାନଙ୍କ நோயாளிகள் நோயாளிகளை రోగులు '
      'రోగుల ರೋಗಿಗಳು ರೋಗಿಗಳ രോഗികൾ രോഗികളെ',
  'list': 'सूची यादी યાદી তালিকা ਸੂਚੀ ତାଲିକା பட்டியல் జాబితా ಪಟ್ಟಿ പട്ടിക',
  'medicines':
      'दवाई दवाइयाँ दवाइयां दवाएं औषध औषधे औषधं દવા દવાઓ ওষুধ ঔষধ ਦਵਾਈ ਦਵਾਈਆਂ '
      'ଔଷଧ மருந்து மருந்துகள் మందులు ಔಷಧಿ ಔಷಧಿಗಳು മരുന്ന് മരുന്നുകൾ',
  'earnings': 'कमाई आमदनी उत्पन्न આવક আয় ਕਮਾਈ ଆୟ வருமானம் ఆదాయం ಆದಾಯ വരുമാനം',
  'cancel':
      'कैंसल कैंसिल कॅन्सल કેન્સલ ক্যান্সেল ਕੈਂਸਲ କ୍ୟାନ୍ସଲ கேன்சல் '
      'క్యాన్సిల్ ಕ್ಯಾನ್ಸಲ್ ക്യാൻസൽ रद्द રદ বাতিল ਰੱਦ ବାତିଲ ரத்து రద్దు ರದ್ದು റദ്ദാക്കൂ റദ്ദാക്കുക',
  'patient':
      'मरीज मरीज़ रुग्ण पेशंट पेशेंट દર્દી রোগী ৰোগী ਮਰੀਜ਼ ରୋଗୀ நோயாளி రోగి '
      'ರೋಗಿ രോഗി',
  'new':
      'नया नई नवा નવો નવી નવું নতুন নতুন ਨਵਾਂ ਨਵੀਂ ନୂଆ புதிய కొత్త ಹೊಸ പുതിയ',
  // Tamil's own spelling hides which consonants these are.
  'dashboard': 'டாஷ்போர்டு டாஷ்போர்ட்',
  'appointment': 'அப்பாயின்மென்ட் அப்பாயிண்ட்மெண்ட் அப்பாயிண்ட்மென்ட்',
  'report':
      'रिपोर्ट રિપોર્ટ রিপোর্ট ৰিপৰ্ট ਰਿਪੋਰਟ ରିପୋର୍ଟ ரிப்போர்ட் రిపోర్ట్ ರಿಪೋರ್ಟ್ '
      'റിപ്പോർട്ട്',
  'who': 'कौन कोण કોણ ਕੌਣ କିଏ யார் ఎవరు ಯಾರು ആര്',
  'what': 'क्या काय શું কি কী ਕੀ କଣ என்ன ఏమిటి ಏನು എന്ത്',
  'when':
      'कब कधी ક્યારે কখন কেতিয়া ਕਦੋਂ କେବେ எப்போது எப்போ ఎప్పుడు ಯಾವಾಗ എപ്പോള്',
  'how many':
      'कितने कितनी कितना किती કેટલા કેટલી কত কতজন কিমান ਕਿੰਨੇ କେତେ எத்தனை '
      'ఎంతమంది ఎన్ని ಎಷ್ಟು എത്ര',
  'name': 'नाम नाव નામ নাম ਨਾਮ ନାମ பெயர் పేరు ಹೆಸರು പേര്',
  'age': 'उम्र उमर वय ઉંમર বয়স ਉਮਰ ବୟସ வயது వయసు వయస్సు ವಯಸ್ಸು വയസ്സ്',
  'book': 'बुक બુક বুক ਬੁੱਕ ਬੁਕ ବୁକ୍ ବୁକ புக் பதிவு బుక్ ಬುಕ್ ബുക്ക്',
  'schedule': 'शेड्यूल शेड्युल શેડ્યૂલ શિડ્યુલ শিডিউল',
  _later:
      'बाद नंतर નંતર પછી পরে পাছত ਬਾਅਦ ପରେ கழித்து பிறகு తర్వాత ನಂತರ ಬಳಿಕ '
      'കഴിഞ്ഞ് ശേഷം',
  'rupees':
      'रुपये रुपए रुपया રૂપિયા টাকা টকা ਰੁਪਏ ଟଙ୍କା ரூபாய் రూపాయలు ರೂಪಾಯಿ രൂപ',
  'and': 'और आणि अन અને এবং আর আৰু ਅਤੇ ଏବଂ மற்றும் మరియు ಮತ್ತು ഒപ്പം',
  _not:
      'मत नहीं नही नको नका નહીં નહિ না নালাগে ਨਹੀਂ ਨਾ ନାହିଁ வேண்டாம் வேணாம் '
      'వద్దు ಬೇಡ വേണ്ട',
  // Small words English does without, and "do it".
  '':
      'वर ले এ তে வுக்கு को का की के से में पर ने है हैं जी मुझे मेरा मेरे मेरी लिए वाला करो कर '
      'करिए कीजिए बुलाओ बोलव बोलवा करें करना दो दीजिए दें देना लो लीजिए लेना चाहिए ला चा ची चे च्या ना आहे मला '
      'साठी करू करु करा करावी कराल द्या दे घ्या घे આપો લો પર માં ને નો ની નું ના માટે છે મને કરો કરી દો '
      'কে র এর জন্য আমাকে করো করুন করে দাও দিন ৰ ক বাবে মোক কৰা কৰক দিয়া '
      'ਨੂੰ ਦਾ ਦੀ ਦੇ ਲਈ ਵਿੱਚ ਮੈਨੂੰ ਕਰੋ ਕਰ ਦਿਓ ਹੈ କୁ ର ଙ୍କ ଙ୍କୁ ପାଇଁ ମୋତେ କର '
      'କରନ୍ତୁ ଦିଅ க்கு எனக்கு ஒரு செய் செய்யவும் செய்யுங்கள் பண்ணு பண்ணுங்க '
      'பண்ணுங்கள் கி కి కు కోసం నాకు ఒక చేయి చేయండి చెయ్యి చెయ్యండి ಗೆ ಕ್ಕೆ ನನಗೆ '
      'ಒಂದು ಮಾಡಿ ಮಾಡು ന് ക്ക് എനിക്ക് ഒരു ചെയ്യൂ ചെയ്യുക ചെയ്യ്',
});

final _dayStems = _table(const {
  'monday':
      'सोमवार સોમવાર সোমবার সোমবাৰ ਸੋਮਵਾਰ ସୋମବାର திங்கள் திங்கட் సోమవార '
      'ಸೋಮವಾರ തിങ്കളാ',
  'tuesday':
      'मंगलवार मंगळवार મંગળવાર মঙ্গলবার মঙলবাৰ মঙ্গলবাৰ ਮੰਗਲਵਾਰ ମଙ୍ଗଳବାର '
      'செவ்வாய் మంగళవార ಮಂಗಳವಾರ ചൊവ്വാ',
  'wednesday':
      'बुधवार બુધવાર বুধবার বুধবাৰ ਬੁੱਧਵਾਰ ਬੁਧਵਾਰ ବୁଧବାର புதன் బుధవార '
      'ಬುಧವಾರ ബുധനാ',
  'thursday':
      'गुरुवार गुरूवार बृहस्पतिवार ગુરુવાર ગુરૂવાર বৃহস্পতিবার '
      'বৃহস্পতিবাৰ ਵੀਰਵਾਰ ଗୁରୁବାର வியாழன் வியாழக் గురువార బృహస్పతివార '
      'ಗುರುವಾರ വ്യാഴാ',
  'friday':
      'शुक्रवार શુક્રવાર শুক্রবার শুক্ৰবাৰ শুকুৰবাৰ ਸ਼ੁੱਕਰਵਾਰ ਸ਼ੁਕਰਵਾਰ '
      'ଶୁକ୍ରବାର வெள்ளி శుక్రవార ಶುಕ್ರವಾರ വെള്ളിയാ',
  'saturday':
      'शनिवार શનિવાર শনিবার শনিবাৰ ਸ਼ਨੀਵਾਰ ਸ਼ਨਿੱਚਰਵਾਰ ଶନିବାର சனிக்கிழமை '
      'శనివార ಶನಿವಾರ ശനിയാ',
  'sunday':
      'रविवार इतवार રવિવાર রবিবার ৰবিবাৰ দেওবাৰ ਐਤਵਾਰ ରବିବାର ஞாயிறு '
      'ஞாயிற்று ఆదివార ಭಾನುವಾರ ഞായറാ',
});

/// After a number: "o'clock", "at".
final _clockWords = _set(
  'बजे बजेका वाजता वाजले વાગે વાગ્યે વાગ્યા টায় টার টা বাজে বজাত বজা ਵਜੇ '
  'ଟାରେ ଟା ଟାବେଳେ மணிக்கு மணி గంటలకు గంటలకి గంటకు గంటకి ಗಂಟೆಗೆ ಘಂಟೆಗೆ ಗಂಟೆ '
  'മണിക്ക് മണി',
);

final _dateWords = _set(
  'तारीख तारखेला तारीख તારીખ તારીખે তারিখ তারিখে ਤਰੀਕ ਤਾਰੀਖ ତାରିଖ ତାରିଖରେ '
  'தேதி தேதிக்கு తేదీ తేదీన తారీఖు ತಾರೀಖು ದಿನಾಂಕ തീയതി',
);

/// After a number: "2 दिन", "1 घंटा".
final _unitWords = _table(const {
  'days':
      'दिन दिनों दिवस दिवसांनी દિવસ দিন দিনের ਦਿਨ ਦਿਨਾਂ ଦିନ நாள் நாட்கள் '
      'రోజులు రోజుల ದಿನ ದಿನಗಳ ദിവസം',
  'weeks':
      'हफ्ते हफ्तों सप्ताह आठवडे आठवड्यांनी અઠવાડિયા সপ্তাহ ਹਫਤੇ ସପ୍ତାହ வாரம் '
      'வாரங்கள் వారాలు వారాల ವಾರ ವಾರಗಳ ആഴ്ച',
  'hours':
      'घंटे घंटा घंटों तास तासांनी तासाने કલાક ঘণ্টা ঘন্টা ਘੰਟੇ ਘੰਟਾ ଘଣ୍ଟା '
      'மணிநேரம் గంటల గంటలు ಗಂಟೆಗಳ മണിക്കൂര്',
  'minutes':
      'मिनट मिनिट मिनिटे मिनिटांनी મિનિટ মিনিট ਮਿੰਟ ମିନିଟ நிமிடம் நிமிடங்கள் '
      'నిమిషాలు నిమిషాల ನಿಮಿಷ ನಿಮಿಷಗಳ മിനിറ്റ്',
});

/// Long enough that no name has the same consonants in the same order.
final _borrowed = {
  for (final w in const [
    'dashboard', 'appointment', 'inventory', 'reschedule', 'settings', //
    'prescription', 'analytics',
  ])
    _bones(w): w,
  _bones('rishedyul'): 'reschedule',
  _bones('priskripshan'): 'prescription',
  _bones('analitiks'): 'analytics',
};

/// The other screens' English names as the nine scripts spell them, once in
/// English letters ("पेशेंट्स" is "peshentsa", "ഷെഡ്യൂൾ" "shedyul"): how each
/// sounds, one, and many (the plural "s" is the group). Written tightly, so
/// that no common name fits.
final _screenWords = [
  (RegExp(r'^s[a-z]{0,3}[dt][yi]u+l'), 'schedule', 'schedule'),
  (
    RegExp(r'^[aey]+p+[aeioy]+[nr][tr]?a?me?[nr][tr]?a?(sa?)?$'),
    'appointment',
    'appointments',
  ),
  (RegExp(r'^pe[iy]?sh?y?[ae]n[tr]a?(sa?)?$'), 'patient', 'patients'),
  (RegExp(r'^pe+[iy]*me?n[tr]a?(sa?)?$'), 'payment', 'payments'),
  (RegExp(r'^(?:ph|f)ail(?:e?sa?|en|on)?$'), 'files', 'files'),
  (RegExp(r'^stok(?:sa?)?$'), 'stock', 'stock'),
  (RegExp(r'^in[bv]h?e?n[dt][aeou]?ri$'), 'inventory', 'inventory'),
  (RegExp(r'^re[bv]h?[aei]?n[iy]u+$'), 'revenue', 'revenue'),
  (RegExp(r'^in[bv]h?[oa][iy]+sa?(es)?$'), 'invoice', 'invoices'),
  (RegExp(r'^k[ae]i?len[dt]ar$'), 'calendar', 'calendar'),
  (RegExp(r'^sett?in[gk]?(?:sa?)?$'), 'settings', 'settings'),
  (RegExp(r'^k[iy]u+$'), 'queue', 'queue'),
  (RegExp(r'^ho+m$'), 'home', 'home'),
  (RegExp(r'^lista?$'), 'list', 'list'),
  (RegExp(r'^skraib$'), 'scribe', 'scribe'),
  (RegExp(r'^r[ie]m[ai]+n[dt]ara?(sa?)?$'), 'reminder', 'reminders'),
];

final _eveningOrName = _set('সন্ধ্যা संध्या સંધ્યા ସନ୍ଧ୍ୟା');
final _newOrName = _set('नवीन નવીન');

/// Before an hour. Longest first where one begins another.
final _parts = _table(const {
  'half past': 'साढ़े साडे સાડા સાડે সাড়ে চাৰে ਸਾਢੇ ସାଢ଼େ',
  'quarter past': 'सवा सव्वा સવા সওয়া সোৱা ਸਵਾ ସୱା',
  'quarter to': 'पौने पावणे પોણા পৌনে ਪੌਣੇ ପୌଣେ',
});

final _hours = _table(const {
  1: 'एक એક এক ਇੱਕ ଏକ ஒரு ஒன்று ఒకటి ಒಂದು ഒന്ന് ഒരു',
  2: 'दो दोन બે দুই দু ਦੋ ଦୁଇ இரண்டு ரெண்டு రెండు ಎರಡು രണ്ട്',
  3: 'तीन ત્રણ তিন তিনি ਤਿੰਨ ତିନି மூன்று மூணு మూడు ಮೂರು മൂന്ന്',
  4: 'चार ચાર চার চাৰি ਚਾਰ ଚାରି நான்கு நாலு నాలుగు ನಾಲ್ಕು നാല്',
  5: 'पांच पाँच पाच પાંચ পাঁচ ਪੰਜ ପାଞ୍ଚ ஐந்து அஞ்சு ఐదు ಐದು അഞ്ച്',
  6: 'छह छः छे सहा છ છે ছয় ছটা ਛੇ ଛଅ ஆறு ఆరు ಆರು ആറ്',
  7: 'सात સાત সাত ਸੱਤ ସାତ ஏழு ఏడు ಏಳು ഏഴ്',
  8: 'आठ આઠ আট আঠ ਅੱਠ ଆଠ எட்டு ఎనిమిది ಎಂಟು എട്ട്',
  9: 'नौ नऊ નવ নয় ন ਨੌਂ ନଅ ஒன்பது తొమ్మిది ಒಂಬತ್ತು ഒമ്പത് ഒൻപത്',
  10: 'दस दहा દસ দশ দহ ਦਸ ଦଶ பத்து పది ಹತ್ತು പത്ത്',
  11:
      'ग्यारह अकरा અગિયાર এগারো এঘাৰ ਗਿਆਰਾਂ ଏଗାର பதினொன்று பதினோரு పదకొండు '
      'ಹನ್ನೊಂದು പതിനൊന്ന്',
  12:
      'बारह बारा બાર বারো বাৰ ਬਾਰਾਂ ବାର பன்னிரண்டு பன்னெண்டு పన్నెండు '
      'ಹನ್ನೆರಡು പന്ത്രണ്ട്',
});

/// The southern languages say "five and a half" in one word.
final _halfHours = _table(const {
  1: 'ஒன்றரை ఒకటిన్నర ಒಂದೂವರೆ ഒന്നര डेढ़ दीड દોઢ দেড় ਡੇਢ',
  2: 'இரண்டரை ரெண்டரை రెండున్నర ಎರಡೂವರೆ രണ്ടര ढाई अडीच અઢી আড়াই ਢਾਈ',
  3: 'மூன்றரை மூணரை మూడున్నర ಮೂರೂವರೆ മൂന്നര',
  4: 'நான்கரை நாலரை నాలుగున్నర ನಾಲ್ಕೂವರೆ നാലര',
  5: 'ஐந்தரை அஞ்சரை ఐదున్నర ಐದೂವರೆ അഞ്ചര',
  6: 'ஆறரை ఆరున్నర ಆರೂವರೆ ആറര',
  7: 'ஏழரை ఏడున్నర ಏಳೂವರೆ ഏഴര',
  8: 'எட்டரை ఎనిమిదిన్నర ಎಂಟೂವರೆ എട്ടര',
  9: 'ஒன்பதரை తొమ్మిదిన్నర ಒಂಬತ್ತೂವರೆ ഒമ്പതര',
  10: 'பத்தரை పదిన్నర ಹತ್ತೂವರೆ പത്തര',
  11: 'பதினொன்றரை పదకొండున్నర ಹನ್ನೊಂದೂವರೆ പതിനൊന്നര',
  12: 'பன்னிரண்டரை పన్నెండున్నర ಹನ್ನೆರಡೂವರೆ പന്ത്രണ്ടര',
});

/// "To", "of", "for" written onto the end of a name. Longest first.
final _endings = _set(
  'साठी च्या ला चा ची चे ने ને નો ની નું ના માટે য়ের ের র কে এর ৰ ক লৈ '
  'ଙ୍କୁ ଙ୍କ କୁ ର வுக்கு யுக்கு ுக்கு க்கு வின் யின் ின் வை யை ை கு '
  'కోసం గారికి గారి కి కు ని ಯವರಿಗೆ ವಿಗೆ ನಿಗೆ ರಿಗೆ ಗೆ ಯ ನ ിന് യ്ക്ക് ക്ക് '
  'ന് വിന് യുടെ ുടെ ിന്റെ ന്റെ',
).toList()..sort((a, b) => b.length.compareTo(a.length));

/// The whole utterance, answering a question on the pill.
final _answers = _table(const {
  'yes': 'हाँ हां होय हो હા হ্যাঁ হাঁ হয় ਹਾਂ ହଁ ஆம் ஆமா அவுனு అవును ಹೌದು അതെ',
  'no':
      'नहीं नही नको नाही ના না নহয় ਨਹੀਂ ନା இல்லை வேண்டாம் కాదు వద్దు ಇಲ್ಲ ಬೇಡ '
      'അല്ല വേണ്ട',
});

// ── Vocabulary, English letters ─────────────────────────────────────────
//
// Hindi's own day and time words ("kal shaam paanch baje") are the
// parser's: see `_hinglish` in voice_command.dart.

/// Not English and not a name: one of these makes it an Indian sentence.
const _romanWords = {
  'udya': 'tomorrow', 'udyaa': 'tomorrow', 'uddya': 'tomorrow', //
  'udyachi': 'tomorrow', 'udyala': 'tomorrow',
  'aavtikale': 'tomorrow', 'avtikale': 'tomorrow', 'kaale': 'tomorrow',
  'agamikal': 'tomorrow', 'aagamikal': 'tomorrow', 'kalke': 'tomorrow',
  'kailoi': 'tomorrow', 'bhalke': 'tomorrow', 'asantakali': 'tomorrow',
  'naalai': 'tomorrow', 'nalai': 'tomorrow', 'naalaikku': 'tomorrow',
  'nalaikku': 'tomorrow', 'naalaiku': 'tomorrow', 'repu': 'tomorrow',
  'naale': 'tomorrow', 'naalege': 'tomorrow', 'naaley': 'tomorrow',
  'parvaa': 'day after tomorrow', 'parsun': 'day after tomorrow',
  'parshu': 'day after tomorrow', 'poroshu': 'day after tomorrow',
  'ellundi': 'day after tomorrow', 'naadiddu': 'day after tomorrow',
  'mattannal': 'day after tomorrow', 'mattannaal': 'day after tomorrow',
  'aajcha': 'today', 'aajchi': 'today', 'aaje': 'today', 'ajke': 'today',
  'aajke': 'today', 'innaikku': 'today', 'ivala': 'today',
  'eeroju': 'today', 'ivattu': 'today',
  'sakali': 'morning', 'sakaali': 'morning', 'sakal': 'morning',
  'savare': 'morning', 'savaare': 'morning', 'sawere': 'morning',
  'savere': 'morning', 'shokale': 'morning', 'sokale': 'morning',
  'kaalaiyil': 'morning', 'kaalaila': 'morning', 'udayam': 'morning',
  'belagge': 'morning', 'beligge': 'morning', 'ravile': 'morning',
  'raavile': 'morning',
  'dupari': 'afternoon', 'duparchi': 'afternoon', 'bapore': 'afternoon',
  'dupure': 'afternoon', 'dupur': 'afternoon', 'dupahar': 'afternoon',
  'madhiyam': 'afternoon', 'mathiyam': 'afternoon',
  'madhyahnam': 'afternoon', 'madhyahna': 'afternoon',
  'uchakku': 'afternoon', 'uchaykku': 'afternoon',
  'sandhyakali': 'evening', 'sandhyakaali': 'evening',
  'sandhyakal': 'evening', 'sanjhe': 'evening', 'saanje': 'evening',
  'bikele': 'evening', 'bikale': 'evening', 'shondhyay': 'evening',
  'maalaiyil': 'evening', 'saayangaalam': 'evening',
  'saayantram': 'evening', 'sayantram': 'evening',
  'vaikunneram': 'evening', 'vaikittu': 'evening',
  'ratri': 'night', 'raatri': 'night', 'raate': 'night', 'iravu': 'night',
  'dikhao': 'show', 'dikhaiye': 'show', 'dakhav': 'show', 'dakhva': 'show',
  'dakhava': 'show', 'batavo': 'show', 'bataavo': 'show', 'dekhao': 'show',
  'dekhan': 'show', 'vikhao': 'show', 'kaattu': 'show',
  'kaattunga': 'show', 'chupinchu': 'show', 'choopinchu': 'show',
  'chupinchandi': 'show', 'torisi': 'show', 'torisu': 'show',
  'thorisi': 'show', 'kaanikku': 'show',
  'kholo': 'open', 'kholiye': 'open', 'ughad': 'open', 'ughada': 'open',
  'khulun': 'open', 'thirakkavum': 'open', 'teruvu': 'open',
  'tereyiri': 'open', 'thurakku': 'open',
  'jao': 'go to', 'jaao': 'go to', 'jaiye': 'go to', 'chalo': 'go to',
  'hogu': 'go to', 'hogi': 'go to', 'vellandi': 'go to',
  'karo': '', 'karna': '', 'kijiye': '', 'kariye': '', 'korun': '',
  'koro': '', 'pannunga': '', 'cheyyandi': '', 'cheyandi': '',
  'maadi': '', 'cheyyuka': '', 'cheyyu': '', 'aahe': '', 'chahiye': '',
  'nako': _not, 'baad': _later, 'nantar': _later, 'bulao': '',
  'nahin': _not, 'nahi': _not, 'vendam': _not, 'vendaam': _not,
  'vaddu': _not,
};

/// Dropped or read only in a sentence already known to be Indian: each is
/// also an English word, or somebody's name.
const _romanLoose = {
  'par': '',
  'pe': '',
  'ka': '',
  'ki': '',
  'ke': '',
  'ko': '',
  'mein': '',
  'hai': '', //
  'la': '', 'cha': '', 'chi': '', 'che': '', 'na': '', 'ne': '', 'no': '',
  'nu': '', 'ni': '', 'te': '', 'kar': '', 'kara': '', 'kare': '',
  'karun': '', 'sathi': '', 'saathi': '', 'liye': '', 'maate': '',
  'mate': '', 'mala': '', 'mujhe': '', 'jonno': '', 'de': '', 'dya': '',
  'ku': '', 'kku': '', 'ge': '', 'kosam': '', 'oru': '', 'nuu': '',
  'mat': _not,
  'beda': _not,
  'karu': '',
  'naam': 'name',
  'lo': '',
  'kaun': 'who',
  'kon': 'who',
  'kitne': 'how many',
  'kiti': 'how many',
  // Pannu, Indru and Kattu are names too.
  'pannu': '', 'kattu': 'show', 'indru': 'today', 'innu': 'today',
  'parva': 'day after tomorrow', 'kale': 'tomorrow', 'nale': 'tomorrow',
  'kaal': 'yesterday', 'sanje': 'evening', 'maalai': 'evening',
  'malai': 'evening', 'kaalai': 'morning', 'kalai': 'morning',
  'naveen': 'naveen', 'navin': 'navin', 'aani': 'and', 'ane': 'and',
};

const _romanClock = {
  'vajta', 'vaajta', 'wajta', 'waajta', 'vajata', 'vaajata', 'vajtaa', //
  'vage', 'vaage', 'wage', 'waage', 'vagye', 'vaagye', 'vagyaa',
  'vagya', 'tay', 'taay', 'tar', 'ta', 'baaje', 'bajat', 'tare',
  'manikku', 'manikk', 'mani', 'maniku', 'gantalaku', 'gantalaki',
  'gantege', 'ghantege', 'gante',
};

const _romanUnits = {
  'din': 'days', 'divas': 'days', 'hafte': 'weeks', 'ghante': 'hours', //
  'ghanta': 'hours', 'taas': 'hours',
};

const _romanParts = {
  'saade', 'sade', 'sadhe', 'saadhe', 'sava', 'savva', //
  'paune', 'pavne', 'paavne', 'sada', 'saada', 'pona',
};

const _romanHours = {
  'ek': 1, 'don': 2, 'do': 2, 'be': 2, 'dui': 2, 'rendu': 2, 'teen': 3, //
  'tin': 3, 'tran': 3, 'char': 4, 'chaar': 4, 'paach': 5, 'pach': 5,
  'paanch': 5, 'panch': 5, 'anju': 5, 'aidu': 5, 'saha': 6, 'chha': 6,
  'chhe': 6, 'choy': 6, 'aaru': 6, 'saat': 7, 'sat': 7, 'aath': 8,
  'aat': 8, 'nau': 9, 'nav': 9, 'daha': 10, 'das': 10, 'dosh': 10,
  'dus': 10, 'pathu': 10, 'akra': 11, 'gyarah': 11, 'agiyar': 11,
  'bara': 12, 'baara': 12, 'barah': 12, 'baar': 12,
};

const _romanDays = {
  'som': 'monday', 'soma': 'monday', 'mangal': 'tuesday', //
  'mangala': 'tuesday', 'budh': 'wednesday', 'budha': 'wednesday',
  'guru': 'thursday', 'veer': 'thursday', 'brihaspati': 'thursday',
  'shukra': 'friday', 'sukra': 'friday', 'shukkar': 'friday',
  'shukr': 'friday', 'shani': 'saturday', 'sani': 'saturday',
  'shoni': 'saturday', 'ravi': 'sunday', 'robi': 'sunday', 'rabi': 'sunday',
  'it': 'sunday', 'aadi': 'sunday', 'adi': 'sunday', 'bhanu': 'sunday',
};

/// "Somvar", "shukrawari", "budhavaram", "robibar".
final _romanDay = RegExp(
  '^(${_romanDays.keys.join('|')})(?:v|w|b)a{1,2}r(?:i|am|la)?\$',
);

const _romanEndings = [
  'sathi', 'kosam', 'kku', 'chya', 'chi', 'cha', 'che', 'nni', 'la', //
  'ne', 'nu', 'ni', 'no', 'na', 'ku', 'ki', 'ko', 'ge', 'er', 'ke', 'r',
];

/// Any of the words that settle it, so an English sentence is passed over
/// without being taken apart.
final _romanCue = RegExp(
  '\\b(?:${[
    ..._romanWords.keys,
    'aaj', 'kal', 'parso', 'parson', 'baje', 'subah', 'shaam', 'dopahar', //
    'dopehar', 'raat', 'vajta', 'vaajta', 'wajta', 'vajata', 'vagye', 'vaage',
    'manikku', 'gantalaku', 'gantege',
  ].join('|')}|'
  '(?:${_romanDays.keys.join('|')})(?:v|w|b)a{1,2}r(?:i|am|la)?)\\b',
);
