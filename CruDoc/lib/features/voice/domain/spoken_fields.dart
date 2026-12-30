/// Reads the inventory item and payment forms' fields out of plain speech, on
/// the device and in well under a millisecond, so they fill while the doctor
/// is still talking. Pure Dart.
///
/// It takes only what is said with its own cue ("100 tablets", "price 2
/// rupees", "batch B12") and leaves out anything that could be read two ways:
/// the AI model reads the finished sentence afterwards and corrects or adds to it.
/// Keys and formats are those of `VoiceFormAi`'s schemas.
library;

/// One word, a comma, or a number (digits or spelled out).
class _T {
  const _T(this.word, [this.number]);

  final String word;
  final double? number;

  bool get isStop => word == ',';
}

const _ones = {
  'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, //
  'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11,
  'twelve': 12, 'thirteen': 13, 'fourteen': 14, 'fifteen': 15,
  'sixteen': 16, 'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
};
const _tens = {
  'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, //
  'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90,
};
const _scales = {
  'hundred': 100, 'thousand': 1000, 'lakh': 100000, 'lakhs': 100000, //
};

/// How each unit is said, and how the form writes it.
const _units = {
  'tablet': 'Tablets', 'tablets': 'Tablets', 'tabs': 'Tablets', //
  'capsule': 'Capsules', 'capsules': 'Capsules',
  'injection': 'Injections', 'injections': 'Injections',
  'vial': 'Vials', 'vials': 'Vials',
  'strip': 'Strips', 'strips': 'Strips',
  'bottle': 'Bottles', 'bottles': 'Bottles',
  'sachet': 'Sachets', 'sachets': 'Sachets',
  'piece': 'Pcs', 'pieces': 'Pcs', 'pcs': 'Pcs',
  'cartridge': 'Cartridges', 'cartridges': 'Cartridges',
  'burs': 'Burs', 'pouch': 'Pouches', 'pouches': 'Pouches',
  'syringe': 'Syringes', 'syringes': 'Syringes',
  'box': 'Boxes', 'boxes': 'Boxes', 'tubes': 'Tubes',
  'packet': 'Packets', 'packets': 'Packets',
};
const _strengths = {
  'mg': 'mg', 'milligram': 'mg', 'milligrams': 'mg', 'mcg': 'mcg', //
  'g': 'g', 'gm': 'gm', 'gram': 'g', 'grams': 'g', 'ml': 'ml', 'iu': 'IU',
  'percent': '%',
};
const _rupees = {'rupees', 'rupee', 'rs', 'inr'};
const _months = {
  'january': 1, 'jan': 1, 'february': 2, 'feb': 2, 'march': 3, 'mar': 3, //
  'april': 4, 'apr': 4, 'may': 5, 'june': 6, 'jun': 6, 'july': 7, 'jul': 7,
  'august': 8, 'aug': 8, 'september': 9, 'sep': 9, 'sept': 9,
  'october': 10, 'oct': 10, 'november': 11, 'nov': 11, 'december': 12,
  'dec': 12,
};
const _corrections = {'no', 'sorry', 'actually', 'instead', 'wait'};

/// Words between a cue and its value.
const _link = {
  'is', 'of', 'at', 'the', 'a', 'to', 'on', 'in', 'by', 'level', 'date', //
  'number', 'no', 'code', 'name', 'when', 'below', 'point', 'per', 'each',
  'unit', 'now', 'quantity', 'stock', 'price',
};

List<_T> _tokens(String text) {
  final s = text
      .toLowerCase()
      .replaceAll('₹', ' rs ')
      .replaceAll('%', ' percent ')
      .replaceAllMapped(RegExp(r'(\d),(?=\d)'), (m) => m[1]!)
      .replaceAll("'s", '');
  final words = [
    for (final m in RegExp(
      r'\d+(?:\.\d+)?|[a-z][a-z0-9]*|,|;|\.(?=\s)',
    ).allMatches(s))
      m[0]!,
  ];
  final out = <_T>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (w == ',' || w == ';' || w == '.') {
      out.add(const _T(','));
      continue;
    }
    double? n = double.tryParse(w);
    var said = w;
    if (n == null && _ones.containsKey(w)) n = _ones[w]!.toDouble();
    if (n == null && _tens.containsKey(w)) {
      n = _tens[w]!.toDouble();
      final next = i + 1 < words.length ? _ones[words[i + 1]] : null;
      if (next != null && next > 0 && next < 10) {
        n += next;
        i++;
      }
    }
    if (n == null) {
      out.add(_T(w));
      continue;
    }
    // "2 thousand 5 hundred", "five hundred and fifty".
    var total = 0.0;
    var part = n;
    var scaled = false;
    while (i + 1 < words.length) {
      final scale = _scales[words[i + 1]];
      if (scale != null) {
        i++;
        scaled = true;
        part *= scale;
        if (scale >= 1000) {
          total += part;
          part = 0;
        }
        continue;
      }
      if (!scaled) break;
      final skip = words[i + 1] == 'and' ? 2 : 1;
      if (i + skip >= words.length) break;
      final w2 = words[i + skip];
      final more = _tens[w2] ?? _ones[w2] ?? int.tryParse(w2);
      if (more == null || more >= 1000) break;
      // "five hundred 20 tablets" said in digits is two numbers, unless a
      // scale follows ("2 thousand 5 hundred").
      final after = i + skip + 1 < words.length ? words[i + skip + 1] : '';
      if (!_scales.containsKey(after) &&
          (int.tryParse(w2) != null || part % 100 != 0)) {
        break;
      }
      i += skip;
      if (_scales.containsKey(after)) {
        total += part;
        part = more.toDouble();
      } else {
        part += more;
        final one = _tens.containsKey(w2) ? _ones[after] : null;
        if (one != null && one > 0 && one < 10) {
          part += one;
          i++;
        }
        break;
      }
    }
    n = total + part;
    if (scaled) said = _plain(n);
    out.add(_T(said, n));
  }
  return out;
}

String _plain(double n) => n % 1 == 0 ? '${n.toInt()}' : '$n';

String _title(Iterable<String> words) => [
  for (final w in words)
    w.isEmpty ? w : w[0].toUpperCase() + w.substring(1),
].join(' ');

class _Reader {
  _Reader(String text, {required this.live}) : t = _tokens(text) {
    corrected = t.any((x) => _corrections.contains(x.word));
  }

  final List<_T> t;

  /// Still being said: the last word may be cut off.
  final bool live;
  late final bool corrected;

  String word(int i) => i >= 0 && i < t.length ? t[i].word : '';
  double? number(int i) => i >= 0 && i < t.length ? t[i].number : null;

  /// Where the value after a cue at [i] starts, past "is", "of", "level".
  int value(int i) {
    var j = i;
    while (j < t.length && j < i + 4 && _link.contains(t[j].word)) {
      j++;
    }
    return j;
  }

  /// Words from [i] up to a comma, a number or one of [stop]; at most [most].
  List<String> words(int i, bool Function(int) stop, {int most = 4}) {
    final out = <String>[];
    for (
      var j = i;
      j < t.length && out.length < most && !t[j].isStop && !stop(j);
      j++
    ) {
      if (t[j].number != null) break;
      out.add(t[j].word);
    }
    return out;
  }

  /// A date at [i] as (YYYY-MM-DD, words used): "march 2027" is that month's
  /// last day. Null without a year: the AI model works those out.
  (String, int)? date(int i) {
    var j = i;
    int? day, month;
    final first = number(j)?.toInt();
    if (first != null && first >= 1 && first <= 31) {
      j++;
      if (const {'st', 'nd', 'rd', 'th'}.contains(word(j))) j++;
      if (_months.containsKey(word(j))) {
        day = first;
      } else if (first <= 12 && (number(j) ?? 0) >= 2000) {
        month = first; // "03/2027"
      } else {
        return null;
      }
    }
    if (month == null) {
      month = _months[word(j)];
      if (month == null) return null;
      j++;
      if (word(j) == ',') j++;
    }
    var year = number(j)?.toInt();
    if (year == 20 && (number(j + 1) ?? 0) >= 10 && number(j + 1)! < 100) {
      year = 2000 + number(j + 1)!.toInt(); // "twenty twenty seven"
      j++;
    }
    if (year == null || year < 2000 || year > 2099) return null;
    final last = DateTime(year, month + 1, 0).day;
    if (day != null && day > last) return null;
    return (_iso(DateTime(year, month, day ?? last)), j + 1 - i);
  }
}

String _iso(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// Whether [text] ends on a word that may be cut off, dropped while [live].
String _settledPart(String text, bool live) {
  if (!live) return text;
  final s = text.trimRight();
  final cut = s.lastIndexOf(RegExp(r'\s'));
  return cut < 0 ? '' : s.substring(0, cut);
}

// ── Inventory item ──────────────────────────────────────────────────────

const _itemLead = {
  'please', 'ok', 'okay', 'add', 'new', 'create', 'put', 'enter', 'a', //
  'an', 'the', 'item', 'items', 'medicine', 'product', 'inventory', 'called',
  'named', 'name', 'is', 'to', 'in', 'into', 'of', 'and', 'my',
};
const _itemTail = {
  'and', 'confirm', 'save', 'it', 'please', 'to', 'in', 'into', 'the', //
  'my', 'inventory', 'stock', 'with', 'of', 'for', 'is', 'at',
};

/// Never part of an item's name: the sentence changes the form instead.
const _notName = {
  'make', 'change', 'set', 'update', 'it', 'its', 'that', 'this', 'i', //
  'we', 'should', 'remove', 'cancel', 'delete', 'undo', 'price', 'expiry',
  'batch', 'supplier', 'quantity', 'reorder', 'category', 'unit', 'close',
  ..._corrections,
};

/// The item form's fields said in [text]. [current]: the form's values before
/// this sentence; a name already there is changed only by "name is…".
/// [live]: more is still being said.
Map<String, dynamic> readItemFields(
  String text, {
  Map<String, Object?> current = const {},
  bool live = false,
}) {
  final r = _Reader(_settledPart(text, live), live: live);
  final t = r.t;
  final out = <String, dynamic>{};
  final counts = <(int, String?)>[];
  final totalSaid = t.any((x) => x.word == 'total');

  bool cue(int i) => const {
    'price', 'rate', 'cost', 'costs', 'costing', 'mrp', 'expiry', //
    'expires', 'expiring', 'expire', 'batch', 'lot', 'supplier', 'vendor',
    'distributor', 'from', 'supplied', 'reorder', 'category', 'quantity',
    'qty', 'and', 'confirm', 'save', 'with',
  }.contains(r.word(i));

  /// Reads the cue at [i]; how many words it took, 0 for none.
  int read(int i) {
    final w = r.word(i);
    switch (w) {
      case 'price' || 'rate' || 'cost' || 'costs' || 'costing' || 'mrp':
        var j = r.value(i + 1);
        while (_units.containsKey(r.word(j)) || _rupees.contains(r.word(j))) {
          j++;
        }
        j = r.value(j);
        final n = r.number(j);
        if (n == null) return 1;
        out['unitPrice'] = n;
        j++;
        if (_rupees.contains(r.word(j))) j++;
        return j - i;
      case 'expiry' || 'expires' || 'expiring' || 'expire':
        final j = r.value(i + 1);
        final d = r.date(j);
        if (d == null) {
          // Not understood here: its numbers are still not a quantity.
          var k = j;
          while (r.number(k) != null || _months.containsKey(r.word(k))) {
            k++;
          }
          return k - i;
        }
        out['expiryDate'] = d.$1;
        return j + d.$2 - i;
      case 'batch' || 'lot':
        final j = r.value(i + 1);
        var k = j;
        final code = StringBuffer();
        // "B 12", "B12", "A B 1 2 3".
        while (k < t.length &&
            (r.number(k) != null || t[k].word.length <= 2 || k == j) &&
            !t[k].isStop &&
            !(k > j && (cue(k) || _units.containsKey(r.word(k + 1))))) {
          code.write(t[k].word);
          k++;
        }
        if (code.toString().contains(RegExp(r'\d'))) {
          out['batch'] = code.toString().toUpperCase();
        }
        return (k > i ? k : i + 1) - i;
      case 'supplier' || 'vendor' || 'distributor' || 'from' || 'supplied':
        final j = r.value(i + 1);
        final name = r.words(j, cue);
        if (name.isNotEmpty) out['supplier'] = _title(name);
        return j + name.length - i;
      case 'reorder':
        final j = r.value(i + 1);
        final n = r.number(j);
        if (n == null) return 1;
        out['reorderLevel'] = n.toInt();
        return j + 1 - i;
      case 'category':
        final j = r.value(i + 1);
        final name = r.words(j, cue, most: 3);
        if (name.isNotEmpty) out['category'] = _title(name);
        return j + name.length - i;
      case 'quantity' || 'qty' || 'stock':
        final j = r.value(i + 1);
        final n = r.number(j);
        if (n == null) return w == 'stock' ? 0 : 1;
        final unit = _units[r.word(j + 1)];
        counts.add((n.toInt(), unit));
        return j + (unit == null ? 1 : 2) - i;
    }
    if (_rupees.contains(w) && r.number(i + 1) != null) {
      if (!totalSaid) out['unitPrice'] = r.number(i + 1)!;
      return 2;
    }
    final n = t[i].number;
    if (n == null) return 0;
    if (_rupees.contains(r.word(i + 1))) {
      if (!totalSaid) out['unitPrice'] = n;
      var j = i + 2;
      if (r.word(j) == 'per' || r.word(j) == 'a') {
        j += _units.containsKey(r.word(j + 1)) ? 2 : 1;
      } else if (r.word(j) == 'each') {
        j++;
      }
      return j - i;
    }
    final unit = _units[r.word(i + 1)];
    if (unit != null) {
      counts.add((n.toInt(), unit));
      return 2;
    }
    return 0;
  }

  final name = <String>[];
  var naming = true;
  final explicit = RegExp(r'\bname\s+(is\b|should be\b)').hasMatch(
    text.toLowerCase(),
  );
  var i = 0;
  while (i < t.length) {
    final used = read(i);
    if (used > 0) {
      if (name.isNotEmpty) naming = false;
      i += used;
      continue;
    }
    final x = t[i];
    final strength = x.number == null ? null : _strengths[r.word(i + 1)];
    if (x.isStop) {
      // "Paracetamol, 500 mg" is still the name.
      if (name.isNotEmpty &&
          !(r.number(i + 1) != null &&
              _strengths.containsKey(r.word(i + 2)))) {
        naming = false;
      }
    } else if (naming) {
      if (strength != null) {
        if (name.isNotEmpty) name.add('${x.word}$strength');
        i++;
      } else if (name.isNotEmpty || !_itemLead.contains(x.word)) {
        name.add(x.word);
      }
    }
    i++;
  }
  bool numeric(String w) => double.tryParse(w) != null;
  while (name.isNotEmpty &&
      (_itemTail.contains(name.last) || live && numeric(name.last))) {
    name.removeLast();
  }
  final had = '${current['name'] ?? ''}'.trim().isNotEmpty;
  if (name.isNotEmpty &&
      name.length <= 6 &&
      !numeric(name.first) &&
      (explicit || !had) &&
      !name.any(_notName.contains)) {
    out['name'] = _title(name);
  }
  // "1 strip of 10 tablets": which is the stock? Not guessed.
  if (counts.isNotEmpty && (counts.length == 1 || r.corrected)) {
    out['stock'] = counts.last.$1;
    if (counts.last.$2 case final unit?) out['unit'] = unit;
  }
  return out;
}

// ── Payment or expense ──────────────────────────────────────────────────

const _modes = {
  'cash': 'Cash', 'upi': 'UPI', 'gpay': 'Google Pay', 'phonepe': 'PhonePe', //
  'paytm': 'Paytm', 'card': 'Card', 'cheque': 'Cheque', 'neft': 'NEFT',
};

/// The payment form's fields said in [text]. [choices]: the form's category
/// lists, keyed "payment categories", "expense categories"...
Map<String, dynamic> readPaymentFields(
  String text, {
  required DateTime now,
  Map<String, Object?> current = const {},
  Map<String, List<String>> choices = const {},
  bool live = false,
}) {
  final r = _Reader(_settledPart(text, live), live: live);
  final t = r.t;
  final out = <String, dynamic>{};
  bool said(Set<String> any) => t.any((x) => any.contains(x.word));

  if (said(const {'expense', 'spent'})) {
    out['kind'] = 'expense';
  } else if (said(const {'pending', 'due'})) {
    out['kind'] = 'pending';
  } else if (said(const {'received', 'collected'})) {
    out['kind'] = 'payment';
  }
  final kind = out['kind'] ?? current['kind'];

  // The amount: with "rupees", else the only number that isn't a date's.
  final sure = <double>[], bare = <double>[];
  for (var i = 0; i < t.length; i++) {
    final n = t[i].number;
    if (n == null || n <= 0) continue;
    if (_rupees.contains(r.word(i + 1)) ||
        _rupees.contains(r.word(i - 1)) ||
        r.word(i - 1) == 'amount') {
      sure.add(n);
    } else if (!_months.containsKey(r.word(i + 1)) &&
        !_months.containsKey(r.word(i - 1)) &&
        !const {'st', 'nd', 'rd', 'th', 'percent'}.contains(r.word(i + 1)) &&
        !_units.containsKey(r.word(i + 1)) &&
        !_strengths.containsKey(r.word(i + 1))) {
      bare.add(n);
    }
  }
  final amounts = sure.isNotEmpty ? sure : bare;
  if (amounts.isNotEmpty && (amounts.length == 1 || r.corrected)) {
    out['amount'] = amounts.last;
  }

  for (final x in t) {
    if (_modes[x.word] case final mode?) out['notes'] = mode;
  }

  bool stop(int j) =>
      _modes.containsKey(r.word(j)) ||
      _rupees.contains(r.word(j)) ||
      _corrections.contains(r.word(j)) ||
      const {
        'for', 'from', 'by', 'to', 'on', 'in', 'via', 'through', 'and', //
        'today', 'yesterday', 'confirm', 'save', 'of', 'paid', 'using',
        'received', 'payment', 'expense', 'the', 'google', 'bank', 'amount',
        'mode', 'is', 'with', 'online',
      }.contains(r.word(j));
  for (var i = 0; i < t.length; i++) {
    final w = r.word(i);
    if (w == 'from' ||
        w == 'by' ||
        (w == 'to' && kind == 'expense' && r.word(i - 1) != 'add')) {
      final name = r.words(i + 1, stop, most: 3);
      if (name.isNotEmpty) out['payer'] = _title(name);
    } else if (w == 'for') {
      final what = r.words(i + 1, stop);
      if (what.isNotEmpty) {
        final s = what.join(' ');
        out['description'] = s[0].toUpperCase() + s.substring(1);
      }
    }
  }

  final list =
      choices['${kind == 'expense' || kind == 'pending' ? kind : 'payment'}'
          ' categories'] ??
      const <String>[];
  final fits = [
    for (final c in list)
      if (_tokens(c).firstOrNull?.word case final first?
          when first.length >= 4 &&
              !const {'pending', 'other'}.contains(first) &&
              said({first}))
        c,
  ];
  if (fits.length == 1) out['category'] = fits.single;

  if (said(const {'yesterday'})) {
    out['date'] = _iso(DateTime(now.year, now.month, now.day - 1));
  }
  return out;
}
