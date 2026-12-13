/// The confidence layer between the quick local recognizer and the app:
/// decides whether what has been heard so far is sure enough to move the
/// doctor to a screen (or open an empty form) before the accurate words
/// arrive. Pure Dart, no Flutter imports, well under a millisecond a call.
///
/// Two stages:
///  1. What does the doctor want to do? Go somewhere, open an empty form, do
///     something to a patient or with values, ask a question, or just talk?
///     Decided from the name of the place, the verbs around it (before or
///     after: Hindi and Marathi put the verb last), whether a name, number,
///     day or time came with it, and what screen is showing (the same word
///     means different things on different screens).
///  2. Only for "go somewhere" and "open a form": which place, and how sure.
///     score = intent confidence x match x context x stability.
///
/// The name of the place is the anchor: it carries 0.7 of the intent
/// confidence, a command shape (the name at the start or end of a short
/// utterance) 0.2 more, and a known verb in any language 0.1. A word the
/// gate doesn't know next to the name never lowers it.
library;

import 'dart:math' as math;

import 'package:doctor_management_app/features/voice/domain/voice_lexicon.dart';

enum GateAction {
  /// Sure enough: go there now.
  act,

  /// A guess: show it on the island ("Schedule?") and let the accurate final
  /// words decide.
  suggest,

  /// Not a command, or too unsure: do nothing.
  ignore,
}

/// What the doctor wants to do.
enum GateIntent {
  /// Move to a screen or a place inside one.
  navigate,

  /// Open an empty form ("add item", "new invoice").
  openForm,

  /// Do something that needs a patient or values ("schedule Rahul
  /// tomorrow", "mark done"): waits for the accurate words.
  act,

  /// "How many appointments today?"
  question,

  /// A keyword in the middle of other talk.
  notCommand,
}

/// The screen id for "a patient's page is open", which is not a tab.
const kGatePatientPage = -1;

/// One thing a doctor can say to reach a [target].
class GatePhrase {
  const GatePhrase(
    this.phrase,
    this.target, {
    this.tab,
    this.screen = false,
    this.form = false,
    this.needsVerb = false,
  });

  /// Plain lower-case words, as the doctor says them.
  final String phrase;

  /// An id for the place: `tab:4`, `spot:inventory.low`, ...
  final String target;

  /// The screen the target lives on (null: reachable from anywhere, like the
  /// theme).
  final int? tab;

  /// The target is a whole screen, which the sidebar reaches from anywhere,
  /// rather than a spot or form inside one.
  final bool screen;

  /// The target opens a form.
  final bool form;

  /// A very common short word ("line", "main"): counts only next to a
  /// "go there" verb.
  final bool needsVerb;
}

/// What the rest of the app knows about the words, from `VoiceCommand.parse`
/// and the patient matcher (which need Flutter, so the caller reads them).
/// Numbers and day / time words are also found in the text here.
class GateFacts {
  const GateFacts({
    this.name = false,
    this.dateOrTime = false,
    this.number = false,
    this.commandIntent = false,
  });

  static const none = GateFacts();

  /// A patient the clinic knows is named in the words.
  final bool name;
  final bool dateOrTime;
  final bool number;

  /// `VoiceCommand.parse` found an intent that needs a patient or values.
  final bool commandIntent;
}

class GateDecision {
  const GateDecision(
    this.action, {
    this.intent = GateIntent.notCommand,
    this.target,
    this.phrase,
    this.score = 0,
  });

  static const none = GateDecision(GateAction.ignore);

  final GateAction action;
  final GateIntent intent;

  /// The matched place's [GatePhrase.target]: for navigate / openForm only
  /// (also when [action] is ignore but something nearly matched).
  final String? target;

  /// The words that matched.
  final String? phrase;
  final double score;

  @override
  String toString() =>
      'GateDecision($action, $intent, $target, "$phrase", '
      '${score.toStringAsFixed(2)})';
}

class FastIntentGate {
  /// [usage]: how often each target was opened by this doctor; a tie-breaker
  /// only (at most [maxUsageBonus] when choosing between near matches).
  FastIntentGate(List<GatePhrase> phrases, {this.usage = const {}})
    : _phrases = [
        for (final p in phrases)
          if (_words(p.phrase).isNotEmpty) _Known(p, _words(p.phrase)),
      ] {
    // A phrase that opens another phrase ("check in" / "check in desk")
    // must wait: the next word may still change what is meant.
    for (final a in _phrases) {
      a.opensLonger = _phrases.any(
        (b) =>
            b.p.target != a.p.target &&
            b.words.length > a.words.length &&
            _sameWords(b.words.sublist(0, a.words.length), a.words),
      );
    }
  }

  final List<_Known> _phrases;
  final Map<String, int> usage;

  static const actAt = 0.85;
  static const suggestAt = 0.6;
  static const maxUsageBonus = 0.05;

  /// The noun alone, a command shape, a known verb.
  static const _nounShare = 0.7;
  static const _shapeShare = 0.2;
  static const _verbShare = 0.1;

  // ── Stability tracked across partials ──────────────────────────────

  String? _last;
  int _stable = 0;

  /// Forget the partials seen so far; call when a new utterance starts.
  void reset() {
    _last = null;
    _stable = 0;
  }

  /// Looks at the next partial of the same utterance, counting how many
  /// partials in a row have pointed at the same target. [screen]: the tab
  /// showing, or [kGatePatientPage]. [endpoint]: the speaker has finished.
  GateDecision observe(
    String text, {
    int? screen,
    GateFacts facts = GateFacts.none,
    bool endpoint = false,
  }) {
    final read = _read(text, screen, facts);
    final target = read.hit?.known.p.target;
    final counted = read.goes && target != null;
    if (counted && target == _last) {
      _stable++;
    } else {
      _stable = counted ? 1 : 0;
    }
    _last = counted ? target : null;
    return _decide(read, _stable, endpoint);
  }

  /// The decision for [text] given that [stableCount] partials in a row
  /// (this one included) showed the same target.
  GateDecision evaluate(
    String text, {
    required int stableCount,
    int? screen,
    GateFacts facts = GateFacts.none,
    bool endpoint = false,
  }) => _decide(_read(text, screen, facts), stableCount, endpoint);

  // ── Words, merged from the lexicon once ────────────────────────────

  static List<List<String>> _lists(Iterable<String> phrases) => [
    for (final p in phrases)
      if (_words(p).isNotEmpty) _words(p),
  ];

  static final _navVerbs = _lists(VoiceLexicon.navVerbs);
  static final _actionWords = _lists(VoiceLexicon.actionWords);
  static final _doVerbs = _lists(VoiceLexicon.doVerbs);
  static final _dayWords = _lists(VoiceLexicon.dayWords);
  static final _questions = _lists(VoiceLexicon.questionWords);

  /// Glue around a place's name that says nothing either way.
  static const _glue = {
    'to',
    'the',
    'my',
    'me',
    'a',
    'an',
    'please',
    'now',
    'up',
    'screen',
    'page',
    'tab',
    'section',
    'can',
    'you',
    'i',
    'want',
    'need',
    'let',
    'lets',
    'us',
  };

  /// What a place means on a screen where it means something else: on a
  /// patient's page "payment" is "record a payment for this patient", on
  /// Home it is the revenue screen. Keyed by screen, then the phrase's words.
  static const _priors = <int, Map<String, GateIntent>>{
    kGatePatientPage: {
      'payment': GateIntent.act,
      'invoice': GateIntent.act,
      'bill': GateIntent.act,
      'schedule': GateIntent.act,
      'appointment': GateIntent.act,
      'file': GateIntent.act,
      'upload': GateIntent.act,
      'note': GateIntent.act,
    },
  };

  /// The first word of a form's phrase when it is the doing of it ("add
  /// item"): the rest is what Hindi and Marathi speakers say with their own
  /// "naya", "banao".
  static const _formVerbs = {
    'add',
    'new',
    'create',
    'make',
    'record',
    'log',
    'enter',
    'generate',
    'raise',
    'take',
    'receive',
    'start',
    'post',
    'launch',
    'upload',
  };

  // ── Stage 1: what does the doctor want? ────────────────────────────

  _Read _read(String text, int? screen, GateFacts facts) {
    final raw = _words(text);
    if (raw.isEmpty) return const _Read(GateIntent.notCommand, 0);

    // An English question word at the start ("how many appointments").
    final lead = _skipGlue(raw);
    if (_startsWithAny(raw, lead, _questions)) {
      return const _Read(GateIntent.question, 0.9);
    }

    final nav = _covered(raw, _navVerbs);
    final action = _covered(raw, _actionWords);
    final values =
        facts.name ||
        facts.dateOrTime ||
        facts.number ||
        _covered(raw, _dayWords).isNotEmpty ||
        raw.any((w) => RegExp(r'^\d+$').hasMatch(w));
    final doing = facts.commandIntent || _covered(raw, _doVerbs).isNotEmpty;

    final hit = _best(raw, screen, action);
    if (hit == null) {
      return _Read(
        values || doing ? GateIntent.act : GateIntent.notCommand,
        0.9,
      );
    }
    final span = hit.start;
    final end = hit.start + hit.length;
    final around = raw.length - hit.length;
    final outside = [
      for (var i = 0; i < raw.length; i++)
        if (i < span || i >= end) i,
    ];

    // Only the start of the phrase said so far ("new" of "new visit").
    if (hit.match < 0.8) {
      return _Read(GateIntent.navigate, 1.0, hit: hit);
    }

    final verbs = {...nav, ...action};
    final unknown = [
      for (final i in outside)
        if (!_glue.contains(raw[i]) && !verbs.contains(i)) i,
    ];
    if (values || doing) return _Read(GateIntent.act, 0.9);

    // The name buried in a long sentence is just talk.
    if (around > 5) return const _Read(GateIntent.notCommand, 0.9);

    final verb = outside.any(verbs.contains);
    if (hit.known.p.needsVerb && !verb) {
      return const _Read(GateIntent.notCommand, 0.9);
    }

    if (around == 0) {
      final prior = _priors[screen]?[hit.known.words.join(' ')];
      if (prior != null) return _Read(prior, 0.9);
    }

    // At the start or end of a short utterance, with at most two words the
    // gate can't place, it is a command; a word it doesn't know is not held
    // against it.
    final atEdge = span == 0 || end == raw.length || around <= 3;
    final shaped = unknown.length <= 2 && atEdge;
    final confidence = math.min(
      1.0,
      _nounShare + (shaped ? _shapeShare : 0) + (verb ? _verbShare : 0),
    );
    return _Read(
      hit.known.p.form ? GateIntent.openForm : GateIntent.navigate,
      confidence,
      hit: hit,
    );
  }

  // ── Stage 2: which place ───────────────────────────────────────────

  _Hit? _best(List<String> raw, int? screen, Set<int> action) {
    _Hit? best;
    var bestRank = 0.0;
    for (final k in _phrases) {
      var found = _locate(raw, k.words);
      // "naya invoice", "invoice banao": a form's name with an action word
      // of any language next to it.
      if (k.object != null && action.isNotEmpty) {
        final alt = _locate(raw, k.object!);
        if (alt != null &&
            (found == null || alt.match > found.match) &&
            action.any((i) => i < alt.start || i >= alt.start + alt.length)) {
          found = alt;
        }
      }
      if (found == null) continue;
      final reachable = k.p.screen || k.p.tab == null || k.p.tab == screen;
      final hit = _Hit(
        k,
        found.match,
        reachable ? 1.0 : 0.7,
        found.start,
        found.length,
      );
      final bonus =
          maxUsageBonus * math.min(1.0, (usage[k.p.target] ?? 0) / 10.0);
      final rank = hit.match * hit.context + bonus;
      if (best == null ||
          rank > bestRank ||
          (rank == bestRank && hit.length > best.length)) {
        best = hit;
        bestRank = rank;
      }
    }
    return best;
  }

  GateDecision _decide(_Read read, int stableCount, bool endpoint) {
    final hit = read.hit;
    if (!read.goes || hit == null) {
      return GateDecision(GateAction.ignore, intent: read.intent);
    }
    final k = hit.known;
    final stable = endpoint || stableCount >= 2;
    final stability = stable ? 1.0 : 0.8;
    final score = read.confidence * hit.match * hit.context * stability;
    var action = score >= actAt
        ? GateAction.act
        : score >= suggestAt
        ? GateAction.suggest
        : GateAction.ignore;
    if (action == GateAction.act) {
      // One short word is too easy to hear by accident: exact, and seen
      // again (or the end of the utterance).
      if (hit.length == 1 && !(hit.match == 1.0 && stable)) {
        action = GateAction.suggest;
      }
      // "check in" may be the start of "check in desk".
      if (k.opensLonger && !(endpoint || stableCount >= 3)) {
        action = GateAction.suggest;
      }
    }
    return GateDecision(
      action,
      intent: read.intent,
      target: k.p.target,
      phrase: k.p.phrase,
      score: score,
    );
  }

  /// Where [want] is in [said]: 1.0 the words are there, 0.8 each word
  /// within one letter, 0.5 only the start of it was said so far (at the
  /// end of what was said). Null: not there.
  static _Found? _locate(List<String> said, List<String> want) {
    _Found? near;
    for (var i = 0; i + want.length <= said.length; i++) {
      var exact = true;
      var close = true;
      for (var k = 0; k < want.length; k++) {
        final a = said[i + k], b = want[k];
        if (a != b) exact = false;
        if (a != b && !_oneOff(a, b)) {
          close = false;
          break;
        }
      }
      if (exact) return _Found(1.0, i, want.length);
      if (close) near ??= _Found(0.8, i, want.length);
    }
    if (near != null) return near;
    // Heard so far: "new" of "new visit", said at the end.
    for (var m = math.min(want.length - 1, said.length); m >= 1; m--) {
      if (_sameWords(said.sublist(said.length - m), want.sublist(0, m))) {
        return _Found(0.5, said.length - m, m);
      }
    }
    return null;
  }

  /// Indexes of [said] covered by any of [phrases].
  static Set<int> _covered(List<String> said, List<List<String>> phrases) {
    final out = <int>{};
    for (final p in phrases) {
      for (var i = 0; i + p.length <= said.length; i++) {
        if (_sameWords(said.sublist(i, i + p.length), p)) {
          for (var k = 0; k < p.length; k++) {
            out.add(i + k);
          }
        }
      }
    }
    return out;
  }

  /// The first index of [said] that is not glue or a "go there" verb.
  static int _skipGlue(List<String> said) {
    final nav = _covered(said, _navVerbs);
    var i = 0;
    while (i < said.length && (_glue.contains(said[i]) || nav.contains(i))) {
      i++;
    }
    return i;
  }

  static bool _startsWithAny(
    List<String> said,
    int from,
    List<List<String>> phrases,
  ) {
    for (final p in phrases) {
      if (from + p.length <= said.length &&
          _sameWords(said.sublist(from, from + p.length), p)) {
        return true;
      }
    }
    return false;
  }

  /// Within one edit, only for words long enough that one stray letter can't
  /// turn a real word into another ("go" and "to" never count).
  static bool _oneOff(String a, String b) =>
      a.length >= 5 && b.length >= 5 && _withinOne(a, b);

  static bool _withinOne(String a, String b) {
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0, j = 0, edits = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) {
        i++;
        j++;
        continue;
      }
      if (++edits > 1) return false;
      if (a.length > b.length) {
        i++;
      } else if (a.length < b.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
    return edits + (a.length - i) + (b.length - j) <= 1;
  }

  static bool _sameWords(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Lower-case words, letters and digits only, plurals folded
  /// ("patients" = "patient") the way navigation reads them.
  static List<String> _words(String text) => [
    for (final w
        in text.toLowerCase().replaceAll("'s", '').split(RegExp(r'[^a-z0-9]+')))
      if (w.isNotEmpty)
        w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
            ? w.substring(0, w.length - 1)
            : w,
  ];
}

class _Known {
  _Known(this.p, this.words)
    : object = p.form && _formVerbs.contains(words.first) && words.length > 1
          ? words.sublist(1)
          : null;

  static const _formVerbs = FastIntentGate._formVerbs;

  final GatePhrase p;
  final List<String> words;

  /// A form's name without its "add" / "new" / "create".
  final List<String>? object;
  bool opensLonger = false;
}

class _Found {
  const _Found(this.match, this.start, this.length);

  final double match;
  final int start;
  final int length;
}

class _Hit {
  _Hit(this.known, this.match, this.context, this.start, this.length);

  final _Known known;
  final double match;
  final double context;

  /// Where in the words, and how many of them.
  final int start;
  final int length;
}

/// Stage 1's reading of an utterance.
class _Read {
  const _Read(this.intent, this.confidence, {this.hit});

  final GateIntent intent;
  final double confidence;
  final _Hit? hit;

  /// Stage 2 applies: the doctor wants to go somewhere or open a form.
  bool get goes =>
      intent == GateIntent.navigate || intent == GateIntent.openForm;
}
