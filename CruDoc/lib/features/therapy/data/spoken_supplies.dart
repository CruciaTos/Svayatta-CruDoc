// "3 needles and 2 wipes used for Smit": what was used, how many, and on
// whom, read from the words alone. Runs on the device; nothing is sent.

import 'dart:math' as math;

import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';

/// One thing said to be used.
class SpokenItem {
  const SpokenItem({
    required this.said,
    required this.qty,
    required this.matches,
    this.more = false,
    this.pack = '',
  });

  /// As it was said, for something the clinic has no name for.
  final String said;

  /// Null when no number was said.
  final int? qty;

  /// "3 more needles": on top of what is there already.
  final bool more;

  /// "a box of gloves": counted in packs, so the pieces are not known.
  final String pack;

  /// What it can be: one is certain, several have to be asked about, none is
  /// something new.
  final List<Supply> matches;

  Supply get supply => matches.length == 1 ? matches.single : Supply(said, 0);

  /// Has to be asked before it can be written down.
  bool get needsNumber =>
      pack.isNotEmpty || (qty == null && !(matches.firstOrNull?.open ?? false));

  SpokenItem as(Supply s) =>
      SpokenItem(said: said, qty: qty, matches: [s], more: more, pack: pack);
}

class SpokenSupplies {
  const SpokenSupplies(
    this.items,
    this.who, {
    this.yesterday = false,
    this.said = true,
  });

  final List<SpokenItem> items;

  /// The words that name the patient; empty when nobody was named.
  final String who;
  final bool yesterday;

  /// "Used", or a word like it, was said.
  final bool said;
}

/// Everything a clinic can use up, by the names it is called.
class SupplyCatalog {
  SupplyCatalog(this.kits, this.stock);

  final SupplyKits kits;
  final List<MedicineModel> stock;

  late final List<(Supply, Set<String>)> _known = [
    for (final s in kits.linked(kits.known)) (s, _key(s.name)),
  ];
  late final List<(MedicineModel, Set<String>)> _stock = [
    for (final m in stock) (m, _key(m.name)),
  ];

  /// Names worth telling the speech recogniser to expect.
  Iterable<String> get names => {
    for (final (s, _) in _known) s.name,
    for (final m in stock) m.name,
  };

  /// What [words] can mean. [exact]: no allowance for a misheard word.
  List<Supply> find(List<String> words, {bool exact = false}) {
    final said = {for (final w in words) _word(w)}..remove('');
    if (said.isEmpty) return const [];
    bool fits(Set<String> name) =>
        said.every((w) => name.any((n) => n == w || (!exact && _alike(n, w))));
    List<T> best<T>(List<(T, Set<String>)> all) {
      final hits = [
        for (final e in all)
          if (fits(e.$2)) e,
      ];
      // "Tape" is the tape, not the tape cutter, when there is a plain one.
      final plain = hits.where((e) => e.$2.length == said.length).toList();
      return [for (final e in plain.isEmpty ? hits : plain) e.$1];
    }

    final known = best(_known), items = best(_stock);
    if (known.length == 1) {
      final s = known.single;
      if (s.itemId.isNotEmpty) return [s];
      // Not counted yet: it is, when the stock has just the one.
      if (items.isEmpty) return [s];
      return [for (final m in items) s.copyWith(itemId: m.id)];
    }
    if (items.length == 1) {
      // "Alcohol swabs" are the kit's swabs, when those are the ones it
      // takes from the stock.
      final m = items.single, name = _key(m.name);
      for (final (k, key) in _known) {
        if (!name.containsAll(key)) continue;
        final own = k.itemId.isNotEmpty
            ? k.itemId == m.id
            : _stock.where((e) => e.$2.containsAll(key)).length == 1;
        if (own) return [k.copyWith(itemId: m.id)];
      }
    }
    if (items.isNotEmpty) {
      return [for (final m in items) Supply(m.name, 0, itemId: m.id)];
    }
    return known;
  }

  String stockName(String itemId) =>
      stock.where((m) => m.id == itemId).firstOrNull?.name ?? '';
}

/// Other words for the same thing.
const _same = {
  'wipe': 'swab',
  'electrode': 'pad',
  'kinesio': 'kinesiology',
  'kinesiotape': 'kinesiology',
  'kt': 'kinesiology',
  'lotion': 'oil',
};

/// Words in a name that say nothing about which thing it is.
const _idle = {'pair', 'pc', 'piece', 'of', 'the', 'and', 'for'};

String _word(String w) {
  var s = w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  if (s.length > 3 && s.endsWith('ies')) {
    s = '${s.substring(0, s.length - 3)}y';
  } else if (s.length > 4 && RegExp(r'(ss|x|ch|sh)es$').hasMatch(s)) {
    s = s.substring(0, s.length - 2);
  } else if (s.length > 2 && s.endsWith('s') && !s.endsWith('ss')) {
    s = s.substring(0, s.length - 1);
  }
  s = _same[s] ?? s;
  return _idle.contains(s) ? '' : s;
}

Set<String> _key(String name) => {
  for (final w in _join(name.toLowerCase()).split(RegExp(r'[^a-z0-9]+')))
    if (_word(w).isNotEmpty) _word(w),
};

/// "40 mm" is one word: a size, not an amount.
String _join(String s) => s.replaceAllMapped(
  RegExp(r'\b(\d+(?:\.\d+)?)\s*(mm|cm|mg|gm|gauge|inch|inches|%)(?![a-z])'),
  (m) => '${m[1]!.replaceAll('.', '')}${m[2] == 'inches' ? 'inch' : m[2]}',
);

/// One letter or two heard wrong ("nidle", "swap").
bool _alike(String a, String b) {
  if (math.min(a.length, b.length) < 4 || a[0] != b[0]) return false;
  if (RegExp(r'\d').hasMatch('$a$b')) return false;
  var row = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      next.add(
        math.min(
          math.min(next[j - 1], row[j]) + 1,
          row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
        ),
      );
    }
    row = next;
  }
  final long = math.min(a.length, b.length) >= 5 && a.length + b.length > 10;
  return row.last <= (long ? 2 : 1);
}

const _ones = {
  'zero': 0,
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
  'thirteen': 13,
  'fourteen': 14,
  'fifteen': 15,
  'sixteen': 16,
  'seventeen': 17,
  'eighteen': 18,
  'nineteen': 19,
};
const _tens = {
  'twenty': 20,
  'thirty': 30,
  'forty': 40,
  'fifty': 50,
  'sixty': 60,
  'seventy': 70,
  'eighty': 80,
  'ninety': 90,
};

/// A number only when something the clinic uses follows it.
const _maybe = {
  'a': 1,
  'an': 1,
  'another': 1,
  'no': 0,
  'to': 2,
  'too': 2,
  'ek': 1,
  'do': 2,
  'teen': 3,
  'tin': 3,
  'char': 4,
  'chaar': 4,
  'panch': 5,
  'paanch': 5,
  'che': 6,
  'chhe': 6,
  'saat': 7,
  'aath': 8,
  'nau': 9,
  'das': 10,
};

const _more = {'more', 'extra', 'another', 'additional'};
const _packs = {'box', 'boxes', 'pack', 'packs', 'packet', 'packets', 'strip'};
const _containers = {
  'bottle', 'bottles', 'tube', 'tubes', 'roll', 'rolls', //
};
const _pieces = {
  'piece', 'pieces', 'pcs', 'pc', 'number', 'numbers', 'nos', 'of', //
  'new', 'the', 'pair', 'pairs', 'ml',
};

/// Never the name of a patient or of a thing.
const _filler = {
  ..._pieces, ..._containers, ..._more, ..._packs, //
  'i', 'we', 'have', 'has', 'had', 'been', 'is', 'are', 'was', 'were', 'it',
  'used', 'use', 'using', 'utilised', 'utilized', 'consumed', 'took', 'taken',
  'opened', 'finished', 'went', 'gone', 'up', 'and', 'also', 'plus', 'then',
  'for', 'on', 'in', 'to', 'too', 'with', 'at', 'from', 'by', 'a', 'an', 'my',
  'today', 'yesterday', 'now', 'just', 'only', 'session', 'sessions', 'visit',
  'treatment', 'patient', 'patients', 'this', 'that', 'same', 'him', 'her',
  'his', 'their', 'them', 'mr', 'mrs', 'ms', 'mister', 'please', 'okay', 'ok',
  'so', 'hey', 'curo', 'log', 'record', 'add', 'put', 'write', 'down', 'mark',
  'total', 'about', 'actually', 'sorry', 'no', 'make', 'some', 'stock',
  'ke', 'liye', 'ko', 'ka', 'ki', 'ne', 'pe', 'par', 'kiya', 'kiye', 'kia',
  'hua', 'hue', 'lagi', 'lage', 'laga', 'istemal', 'aur', 'aaj', 'hai',
};

/// Ends the name of a thing.
const _stops = {
  ',', 'and', 'aur', 'for', 'on', 'used', 'use', 'using', 'were', 'was', //
  'to', 'with', 'in', 'ke', 'plus', 'today', 'yesterday', 'consumed', 'from',
  'went', 'opened', 'is', 'are', 'have', 'has', 'also', 'then', 'at', 'ko',
};

/// Counted, but never something used up.
const _notThings = {
  'session', 'minute', 'min', 'hour', 'day', 'week', 'month', 'year', 'time',
  'set', 'rep', 'exercise', 'visit', 'appointment', 'rupee', 'rs', 'degree',
  'percent', 'patient', 'people', 'am', 'pm', 'clock', 'file', 'photo', //
};

final _used = RegExp(
  r'\b(used|use|using|utili[sz]ed|consumed|took|opened|finished|went|gone|'
  r'istemal|lagi|lage|laga)\b',
);

/// Something else is being asked for: stock coming in, a question, a bill.
final _other = RegExp(
  r'\b(bought|buy|received|purchased?|restock\w*|order(ed)?|deliver(ed|y)|'
  r'how (many|much)|what|which|when|who|left|do we|book|appointment|'
  r'open|show|search|find|go to|schedule|reschedule|call|message|send|remind|'
  r'reminder|task|to-?do|delete|price|sell|sold|bill|invoice|charge|paid|pay|'
  r'note|prescribe|prescription|dose|daily|need)\b|'
  r'\b(to|in|into) (the |my |our )?(stock|inventory)\b|\?',
);

/// Null when [text] is not about supplies used.
SpokenSupplies? readSupplies(String text, SupplyCatalog catalog) {
  final low = _join(text.toLowerCase().replaceAll(RegExp("['’]s\\b"), ''));
  if (_other.hasMatch(low)) return null;
  final w = [
    for (final m in RegExp(r'[a-z0-9]+(?:-[a-z]+)?|,').allMatches(low))
      // "twenty-five" is two words, as it is without the hyphen.
      ...m[0]!.split('-'),
  ];
  final used = List.filled(w.length, false);
  final items = <SpokenItem>[];

  /// A number at [i], and how many words it takes.
  (int, int)? number(int i) {
    if (i >= w.length) return null;
    if (RegExp(r'^\d{1,3}$').hasMatch(w[i])) return (int.parse(w[i]), 1);
    if (w[i] == 'couple') return (2, 1);
    if (w[i] == 'dozen') return (12, 1);
    final ten = _tens[w[i]];
    if (ten != null) {
      final one = i + 1 < w.length ? _ones[w[i + 1]] ?? 0 : 0;
      return one > 0 && one < 10 ? (ten + one, 2) : (ten, 1);
    }
    final one = _ones[w[i]];
    return one == null ? null : (one, 1);
  }

  /// The thing named from [i] on: where it starts and ends, what it can be.
  ({int from, int to, List<Supply> matches})? thing(
    int i, {
    bool exact = false,
  }) {
    var end = i;
    while (end < w.length &&
        end < i + 6 &&
        !_stops.contains(w[end]) &&
        number(end) == null) {
      end++;
    }
    for (var from = i; from < math.min(end, exact ? i + 1 : i + 3); from++) {
      for (var to = end; to > from; to--) {
        final found = catalog.find(w.sublist(from, to), exact: exact);
        if (found.isNotEmpty) return (from: from, to: to, matches: found);
      }
    }
    return null;
  }

  /// "Needles 3 wipes 2", not "gel, 3 needles 2 wipes": from [i], after a
  /// number, the things go on having theirs behind them.
  bool numbersTrail(int i) {
    var at = i;
    while (true) {
      final t = thing(at);
      if (t == null) return true;
      final n = number(t.to);
      if (n == null) return false;
      at = t.to + n.$2;
    }
  }

  var i = 0;
  while (i < w.length) {
    var at = i, more = false, pack = '', sure = false, container = false;
    int? qty;
    final n = number(i);
    if (n != null) {
      qty = n.$1;
      at += n.$2;
      sure = true;
    } else if (_maybe[w[i]] case final maybe?) {
      qty = maybe;
      more = w[i] == 'another';
      at++;
    }
    if (qty != null) {
      // "3 more pieces of", "2 pairs of", "a box of", "a couple of".
      var pairs = false;
      while (at < w.length) {
        final inner = !sure ? number(at) : null;
        if (inner != null && const {'couple', 'dozen'}.contains(w[at])) {
          qty = inner.$1;
        } else if (_more.contains(w[at])) {
          more = true;
        } else if (_packs.contains(w[at])) {
          pack = w[at];
        } else if (_containers.contains(w[at])) {
          container = true;
        } else if (_pieces.contains(w[at])) {
          pairs |= w[at].startsWith('pair');
        } else {
          break;
        }
        at++;
      }
      // "To take" is not two tapes.
      final t = thing(at, exact: !sure);
      if (t != null) {
        var to = t.to;
        // "3 needles more".
        if (to < w.length && _more.contains(w[to])) {
          more = true;
          to++;
        }
        final one = t.matches.first;
        // Two gloves are one pair, where the clinic counts pairs.
        if (!pairs && _countsPairs(one, catalog)) qty = (qty! + 1) ~/ 2;
        final unit = catalog.stock
            .where((m) => m.id == one.itemId)
            .firstOrNull
            ?.unit
            .toLowerCase();
        final counted =
            one.open ||
            (unit != null && unit.isNotEmpty && _word(unit) == _word(pack));
        items.add(
          SpokenItem(
            said: _title(w.sublist(t.from, t.to)),
            qty: qty,
            more: more,
            pack: container || counted ? '' : pack,
            matches: t.matches,
          ),
        );
        used.fillRange(i, to, true);
        i = to;
        continue;
      }
      if (sure) {
        var end = at;
        while (end < w.length &&
            end < at + 3 &&
            !_filler.contains(w[end]) &&
            !_stops.contains(w[end]) &&
            number(end) == null) {
          end++;
        }
        if (end > at &&
            !w.sublist(at, end).map(_word).any(_notThings.contains)) {
          items.add(
            SpokenItem(
              said: _title(w.sublist(at, end)),
              qty: qty,
              more: more,
              pack: pack,
              matches: const [],
            ),
          );
          used.fillRange(i, end, true);
          i = end;
          continue;
        }
        used.fillRange(i, at, true);
        i = at;
        continue;
      }
    }
    // No number before it: "needles 3, wipes 2", or "used gel on Smit".
    if (!_filler.contains(w[i])) {
      final t = thing(i, exact: true);
      if (t != null) {
        final after = number(t.to);
        final end = after == null ? t.to : t.to + after.$2;
        final trails = after != null && numbersTrail(end);
        items.add(
          SpokenItem(
            said: _title(w.sublist(t.from, t.to)),
            qty: trails ? after.$1 : null,
            matches: t.matches,
          ),
        );
        final to = trails ? end : t.to;
        used.fillRange(i, to, true);
        i = to;
        continue;
      }
    }
    i++;
  }
  if (items.isEmpty) return null;

  final cue = _used.hasMatch(low);

  // Who: the words after "for" or "on", else whatever is left over.
  List<String> names(int from) => [
    for (var k = from; k < w.length; k++)
      if (!used[k] && w[k] != ',' && !_filler.contains(w[k])) w[k],
  ];
  var who = <String>[];
  for (var k = 0; k < w.length && who.isEmpty; k++) {
    if (!used[k] && const {'for', 'on'}.contains(w[k])) who = names(k);
  }
  if (who.isEmpty) who = names(0);
  // Not said to be used: only plain amounts of things the clinic knows, with
  // a name, or on their own. "Add Paracetamol 500 mg, 100 tablets" is not.
  if (!cue) {
    if (items.any((e) => e.matches.isEmpty || e.qty == null)) return null;
    if (who.isEmpty && number(0) == null) return null;
  }
  return SpokenSupplies(
    items,
    who.join(' '),
    said: cue,
    yesterday: w.contains('yesterday'),
  );
}

bool _countsPairs(
  Supply s,
  SupplyCatalog catalog,
) => RegExp(r'\bpairs?\b').hasMatch(
  '${s.name} ${catalog.stock.where((m) => m.id == s.itemId).firstOrNull?.unit ?? ''}'
      .toLowerCase(),
);

String _title(List<String> words) {
  final s = words.join(' ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
