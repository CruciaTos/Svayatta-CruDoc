import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';
import 'package:doctor_management_app/features/voice/domain/name_matcher.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';
import 'package:doctor_management_app/features/voice/domain/voice_lexicon.dart';
import 'package:doctor_management_app/features/voice/domain/voice_navigation.dart';

/// What voice should do right now, while the doctor is still talking.
enum EarlyKind {
  /// Nothing yet (or the controller's own flow handles it: answers, back…).
  none,

  /// The words may be a place ("Schedule?"): show the suggestion only.
  suggest,

  /// Open a screen.
  navigate,

  /// Open a form: a screen's action form, or a patient's booking / edit /
  /// reschedule / new-patient form.
  openForm,

  /// The form opened earlier in this utterance takes more of what was said.
  fillForm,

  /// Open a patient's page.
  openPatient,

  /// A later partial or the final resolved to somewhere else than what was
  /// opened early: switch in place. The final words always win.
  switchPatient,

  /// An irreversible step (save, cancel, delete, mark, pay, start): wait for
  /// the final words and the usual confirm flow.
  waitForFinal,
}

/// The decision for one transcript.
class EarlyDecision {
  const EarlyDecision(
    this.kind, {
    this.intent,
    this.patient,
    this.target,
    this.nav,
    this.spot,
    this.why = '',
  });

  final EarlyKind kind;

  /// The patient-bound intent (openForm / openPatient / switchPatient /
  /// waitForFinal on a patient).
  final VoiceIntent? intent;

  /// The patient to open, or to pass to the form a screen opens.
  final Patient? patient;

  /// The place's id ([navTargetId]) for navigate / openForm / suggest.
  final String? target;
  final NavTarget? nav;

  /// The action spot ("action.recordPayment") when the place is a form.
  final String? spot;

  /// Why, for logs and tests.
  final String why;

  /// The words so far are a whole "go there" command, whether it has been
  /// carried out already or waits for the speaker to finish. A form isn't:
  /// "record payment" may go on "…of 500 from Rahul".
  bool get wholeCommand =>
      kind == EarlyKind.navigate ||
      (kind == EarlyKind.none &&
          (why == 'bare' || why == 'same') &&
          target != null &&
          !target!.startsWith('spot:action.'));

  /// Something happens now (rather than nothing or waiting).
  bool get acts => switch (kind) {
    EarlyKind.navigate ||
    EarlyKind.openForm ||
    EarlyKind.fillForm ||
    EarlyKind.openPatient ||
    EarlyKind.switchPatient => true,
    _ => false,
  };

  @override
  String toString() =>
      'EarlyDecision($kind, ${intent?.name}, ${patient?.id}, $target, "$why")';
}

/// Says the same thing on two partials in a row (or, for the quick model, the
/// accurate lane agreeing) before an early action fires.
class PartialStability {
  String? _fast;
  String? _accurate;

  /// Records [key] seen on the [fast] or accurate lane and returns whether
  /// it is confirmed: the same key on the previous partial of that lane, or
  /// (quick lane only) the accurate lane's latest partial, or [settled]: it
  /// has held for 250 ms with nothing newer (partials only come when the
  /// text changes, so a key said last never gets a second partial).
  bool confirm(String key, {required bool fast, bool settled = false}) {
    if (fast) {
      final seen = settled || _fast == key || _accurate == key;
      _fast = key;
      return seen;
    }
    final seen = settled || _accurate == key;
    _accurate = key;
    return seen;
  }

  /// This partial didn't qualify: the streak starts over.
  void miss({required bool fast}) {
    if (fast) {
      _fast = null;
    } else {
      _accurate = null;
    }
  }

  void reset() {
    _fast = null;
    _accurate = null;
  }
}

/// Decides, from the partial transcripts of one utterance, what happens
/// early. Pure: no widgets, no providers; the controller performs the
/// decisions' side effects. Feed every transcript of an utterance in order,
/// call [reset] when the next utterance starts.
///
/// REVERSIBLE (acts on a confident partial): navigate, open a patient's
/// page, open or refill a form, pick the patient for a form, switch patient
/// on a correction, show an answer.
/// IRREVERSIBLE (waits for the final words + the confirm flow): save,
/// confirm, delete, cancel an appointment, mark done / missed, record a
/// payment, send a message, start a consultation.
///
/// On the phone the quick model is weaker: a patient-bound action from its
/// partials needs `matchPatient(...).isSure` and the same intent + patient on
/// two partials in a row (or the accurate lane agreeing).
class EarlyActionPolicy {
  EarlyActionPolicy(
    List<Patient> patients, {
    required this.onPhone,
    List<({int tab, String label})> visible = const [],
    this.screen,
    Map<String, int> usage = const {},
    DateTime Function()? clock,
  }) : _patients = patients,
       _clock = clock ?? DateTime.now {
    configure(visible: visible, usage: usage);
  }

  final bool onPhone;
  final DateTime Function() _clock;

  /// The tab showing, or [kGatePatientPage]; for the gate.
  final int? Function()? screen;

  List<Patient> _patients;
  List<({int tab, String label})> _visible = const [];
  FastIntentGate? _gate;

  /// The patient the doctor was last dealing with ("book him").
  Patient? focus;

  // This utterance so far.
  final _stability = PartialStability();
  NavTarget? _navTarget;
  bool _navForm = false;
  ({VoiceIntent intent, String id})? _opened;

  /// Intents that only open, show or fill: safe to do from a partial.
  static const reversible = {
    VoiceIntent.openPatient,
    VoiceIntent.addPatient,
    VoiceIntent.addAppointment,
    VoiceIntent.reschedule,
    VoiceIntent.editPatient,
  };

  /// Intents that write, send or delete: final words only.
  static const irreversible = {
    VoiceIntent.cancelAppointment,
    VoiceIntent.markDone,
    VoiceIntent.markMissed,
    VoiceIntent.recordPayment,
    VoiceIntent.addNote,
    VoiceIntent.deletePatient,
    VoiceIntent.deleteFile,
    VoiceIntent.startConsultation,
  };

  /// Action spots whose form takes the patient said.
  static const patientActions = {
    'action.recordPayment',
    'action.newInvoice',
    'action.addFiles',
  };

  static const _forms = {
    VoiceIntent.addPatient,
    VoiceIntent.reschedule,
    VoiceIntent.confirm,
    VoiceIntent.editPatient,
    VoiceIntent.cancelAppointment,
    VoiceIntent.deletePatient,
    VoiceIntent.deleteFile,
    // "Start scribe" starts a consultation, not the Scribe screen.
    VoiceIntent.startConsultation,
  };

  set patients(List<Patient> v) => _patients = v;

  /// Rebuilds the gate for the screens this login has.
  void configure({
    required List<({int tab, String label})> visible,
    Map<String, int> usage = const {},
  }) {
    _visible = visible;
    final phrases = fastGatePhrases(visible);
    _gate = FastIntentGate(phrases, usage: usage);
    _byTarget.clear();
    _byTab.clear();
    _placeWords.clear();
    _screenWords.clear();
    for (final g in phrases) {
      final words = {
        for (final m in RegExp(r'[a-z0-9]+').allMatches(g.phrase.toLowerCase()))
          m[0]!,
      };
      _byTarget.putIfAbsent(g.target, () => {}).addAll(words);
      _placeWords.addAll(words);
      if (g.screen && words.length == 1) {
        _screenWords.addAll(words);
      }
      if (g.tab != null) _byTab.putIfAbsent(g.tab!, () => {}).addAll(words);
    }
  }

  /// The words that name each place, by place id and by screen.
  final _byTarget = <String, Set<String>>{};
  final _byTab = <int, Set<String>>{};

  /// Every word in any place's name, and the words that name a screen alone.
  final _placeWords = <String>{};
  final _screenWords = <String>{};

  /// A new utterance starts.
  void reset() {
    _gate?.reset();
    _stability.reset();
    _navTarget = null;
    _navForm = false;
    _opened = null;
  }

  /// "The last patient", "the next patient" on their own, said without a
  /// name: 'last', 'next', 'newest', or null.
  static String? patientRef(String text) {
    final s = text.toLowerCase();
    if (!RegExp(r'\b(patient|one|person)\b').hasMatch(s)) return null;
    if (RegExp(
      r'\b(newest|latest|recently added|last added|just added)\b',
    ).hasMatch(s)) {
      return 'newest';
    }
    // "last name" is a field, not a patient.
    if (RegExp(r'\b(last|previous|prev|earlier)\b(?! name)').hasMatch(s)) {
      return 'last';
    }
    if (RegExp(r'\bnext\b').hasMatch(s)) return 'next';
    return null;
  }

  /// Whether [text] says more than the command that opens [spot]'s form.
  static bool hasDetails(String text, String spot) {
    final command = {
      for (final s in voiceSpots)
        if (s.id == spot)
          for (final p in s.phrases) ...p.split(' '),
    };
    const glue = {
      'a',
      'an',
      'the',
      'new',
      'to',
      'in',
      'into',
      'for',
      'my',
      'please',
      'and',
      'now',
      'inventory',
      'stock',
      'open',
      'show',
      'can',
      'you',
      'i',
      'want',
      'need',
      'let',
      'us',
      'lets',
      'one',
      'some',
    };
    return tokenize(text).any(
      (w) =>
          !command.contains(w) &&
          !command.contains('${w}s') &&
          !glue.contains(w),
    );
  }

  /// The decision for the next transcript of this utterance. [source] is
  /// 'fast' (on-device partials) or 'accurate'. [formOpen]: a form is
  /// already on screen (the controller fills it itself). [settled]: the
  /// latest text has held for 250 ms with nothing newer (or the quick lane
  /// ended): evaluate it again as the doctor's words so far.
  EarlyDecision onTranscript(
    String text, {
    required String source,
    required bool isFinal,
    bool settled = false,
    bool formOpen = false,
  }) {
    final now = _clock();
    final fast = source == 'fast';
    final done = isFinal || settled;
    // The phone's English model mishears a few command words the same way
    // every time: read them as what they were meant to be.
    if (fast && onPhone) text = _aliased(text, done: done);
    if (!fast && onPhone && !isFinal) text = _livePatients(text);
    if (onPhone && !done) text = _completed(text);
    final cmd = VoiceCommand.parse(text, now);
    // The quick model's partials: only a sure place opens, after the gate
    // has seen it on enough partials in a row.
    final live = fast && !isFinal;
    // "go to schedule no patients": after a correction the new place counts,
    // as a command if the first one was.
    final fix = _correction(text);
    final navText = fix?.tail ?? text;
    final verbLed = fix?.verbLed ?? _verbLed(_words(text));
    final verdict = live ? _observe(navText, cmd, endpoint: done) : null;
    final result = resolveNavigation(navText, _visible, now);
    final nav = _nav(
      navText,
      cmd,
      result,
      verdict,
      live: live,
      isFinal: isFinal,
      done: done,
      verbLed: verbLed,
    );
    if (nav != null) return nav;
    return _patientPath(
      text,
      cmd,
      fast: fast,
      isFinal: isFinal,
      settled: settled,
      formOpen: formOpen,
    );
  }

  // ── Reading the words ───────────────────────────────────────────────

  static List<String> _words(String text) => [
    for (final m in RegExp(r"[a-z0-9']+").allMatches(text.toLowerCase())) m[0]!,
  ];

  static const _lead = {
    'please',
    'okay',
    'ok',
    'hey',
    'so',
    'now',
    'can',
    'could',
    'would',
    'you',
    'let',
    'lets',
    'us',
    'i',
    'want',
    'need',
    'to',
    'just',
  };

  static final _navVerbWords = {...VoiceLexicon.navVerbs, 'bring', 'pull'};

  /// "go to…", "open…", "show (me) (the)…", "take me to…": a command, not a
  /// sentence that happens to hold a screen's name.
  static bool _verbLed(List<String> w) {
    var i = 0;
    while (i < w.length && _lead.contains(w[i])) {
      i++;
    }
    return i < w.length && _navVerbWords.contains(w[i]);
  }

  static const _corrections = {
    'no',
    'nope',
    'nah',
    'sorry',
    'actually',
    'mean',
  };

  /// What was said after the last correction word ("no", "sorry", "I
  /// mean"), when the first part was a nav command. Null otherwise.
  static ({String tail, bool verbLed})? _correction(String text) {
    final w = _words(text);
    var at = -1;
    for (var i = 1; i < w.length - 1; i++) {
      if (_corrections.contains(w[i])) at = i;
    }
    if (at < 0 || !_verbLed(w.sublist(0, at))) return null;
    var from = at + 1;
    while (from < w.length - 1 && (w[from] == 'wait' || w[from] == 'i')) {
      from++;
    }
    return (tail: w.sublist(from).join(' '), verbLed: true);
  }

  /// The quick English model's habitual mishearings of the command words
  /// (found by replaying its output): only in command shape, so ordinary
  /// words keep their meaning.
  static String _aliased(String text, {required bool done}) {
    final w = _words(text);
    if (w.isEmpty) return text;
    var out = [...w];
    if (out.length >= 2 && out[0] == 'the' && out[1] == 'open') {
      out = ['open', ...out.skip(2)];
    }
    if (out[0] == 'opened') out[0] = 'open';
    if (out.length >= 2 &&
        out[0] == 'sure' &&
        const {'me', 'my', 'the'}.contains(out[1])) {
      out[0] = 'show';
    }
    // A place's name misheard, as the whole utterance once it is settled
    // or right after a go-there verb.
    const places = <String, List<List<String>>>{
      'patients': [
        ['patience'],
      ],
      'schedule': [
        ['shed', 'you'],
        ['shadow'],
        ['should', 'you'],
      ],
    };
    for (final MapEntry(key: place, value: heard) in places.entries) {
      for (final h in heard) {
        if (out.length < h.length) continue;
        final from = out.length - h.length;
        if (!_sameTail(out, h)) continue;
        final whole = from == 0;
        final afterVerb =
            from > 0 &&
            !(h.length == 2 && h[0] == 'should') &&
            out
                .sublist(0, from)
                .every(
                  (x) =>
                      _navVerbWords.contains(x) ||
                      _lead.contains(x) ||
                      _glue.contains(x),
                ) &&
            _verbLed(out.sublist(0, from));
        if ((whole && done) || afterVerb) {
          out = [...out.sublist(0, from), place];
        }
      }
    }
    return out.join(' ');
  }

  /// Sarvam's live words write "patients" as "patience" and put it right only
  /// in the final ones: read as the screen when it is all that was said, or
  /// follows a go-there verb.
  static String _livePatients(String text) {
    final w = _words(text);
    if (w.isEmpty || w.last != 'patience') return text;
    final before = w.sublist(0, w.length - 1);
    final command = before.every(
      (x) =>
          _navVerbWords.contains(x) || _lead.contains(x) || _glue.contains(x),
    );
    return command && (before.isEmpty || _verbLed(before))
        ? [...before, 'patients'].join(' ')
        : text;
  }

  /// Live words arrive cut off ("open inven"), a third of a second before the
  /// rest. After a go-there verb, one that can only be a single screen's name
  /// is taken as that name; never when a patient's name starts like it.
  String _completed(String text) {
    final w = _words(text);
    if (w.length < 2 || w.last.length < 5) return text;
    final cut = w.last;
    if (_placeWords.contains(cut)) return text;
    final before = w.sublist(0, w.length - 1);
    if (!_verbLed(before) ||
        !before.every(
          (x) =>
              _navVerbWords.contains(x) ||
              _lead.contains(x) ||
              _glue.contains(x),
        )) {
      return text;
    }
    String one(String x) => x.endsWith('s') ? x.substring(0, x.length - 1) : x;
    final fits = [
      for (final p in _placeWords)
        if (p.startsWith(cut)) p,
    ];
    if (fits.map(one).toSet().length != 1) return text;
    final screen = fits.where(_screenWords.contains).firstOrNull;
    if (screen == null) return text;
    final named = _patients.any(
      (p) => p.fullName.toLowerCase().split(' ').any((n) => n.startsWith(cut)),
    );
    return named ? text : [...before, screen].join(' ');
  }

  static bool _sameTail(List<String> w, List<String> tail) {
    for (var i = 0; i < tail.length; i++) {
      if (w[w.length - tail.length + i] != tail[i]) return false;
    }
    return true;
  }

  static const _glue = {
    'the',
    'a',
    'an',
    'my',
    'me',
    'screen',
    'page',
    'tab',
    'section',
    'up',
    'of',
    'for',
    'in',
    'on',
    'at',
    'by',
    'and',
    'all',
    'this',
    'last',
    'next',
    'week',
    'month',
    'year',
    'only',
    'list',
    'overview',
  };

  /// Said around a command without changing it, and "open" / "show" as the
  /// phone writes them in Hindi and Marathi.
  static const _politeness = {
    'right',
    'quickly',
    'again',
    'here',
    'there',
    'with',
    'from',
    'full',
    'complete',
    'one',
    'window',
    'module',
    'view',
    'details',
    'day',
    'daily',
    'weekly',
    'monthly',
    'yearly',
    'agenda',
    'live',
    'ka',
    'ki',
    'ke',
    'ko',
    'mein',
    'kholo',
    'khol',
    'kholna',
    'dikhao',
    'dikha',
    'dikhana',
    'do',
    'karo',
    'chalo',
    'ughda',
    'ughad',
    'dakhva',
    'dakhav',
    'bhai',
  };

  /// Verbs that only ever mean "go there". "Take", "see", "use" and "check"
  /// start plenty of other sentences.
  static const _clearVerbs = {
    'go',
    'open',
    'show',
    'navigate',
    'switch',
    'jump',
    'view',
    'display',
  };

  /// Names of places that are everyday words too: said alone they are not a
  /// command.
  static const _everyday = {'patient', 'medicine', 'store', 'money'};

  /// What the go-there verb of [w] is followed by, without "me", "the"…;
  /// null when it is not a clear one ([_clearVerbs], "take me to").
  static List<String>? _afterClearVerb(List<String> w) {
    var i = 0;
    while (i < w.length && _lead.contains(w[i])) {
      i++;
    }
    if (i >= w.length) return null;
    final next = i + 1 < w.length ? w[i + 1] : '';
    final clear =
        _clearVerbs.contains(w[i]) ||
        // "I want to see…", not "see you…".
        w[i] == 'see' && i > 0 && w[i - 1] == 'to' ||
        w[i] == 'take' && (next == 'me' || next == 'us') ||
        (w[i] == 'bring' || w[i] == 'pull') && next == 'up';
    if (!clear) return null;
    i++;
    while (i < w.length &&
        (_glue.contains(w[i]) || w[i] == 'to' || w[i] == 'us')) {
      i++;
    }
    return w.sublist(i);
  }

  static bool _clearlyLed(List<String> w) => _afterClearVerb(w) != null;

  /// Whether [w] asks for the place, rather than only holding its name.
  bool _asksForPlace(
    List<String> w,
    VoiceCommand cmd,
    NavTarget target,
    String? id, {
    required bool verbLed,
  }) {
    // "I want to see…", "can you open…"; but "see you…" is no such thing.
    final rest = w.skipWhile(_lead.contains).toList();
    // The verb comes last in Hindi and Marathi: "inventory kholo".
    if (_onlyPlaceWords(rest, target, id, verbs: true)) {
      final said = [
        for (final x in rest)
          if (!const {'the', 'a', 'an', 'my', 'please', 'now'}.contains(x)) x,
      ];
      return !(said.length == 1 && _everyday.contains(said.single));
    }
    // "Show unpaid bills", "show me the revenue report for last month", "take
    // me back home": after a clear verb, whatever the resolver found in a
    // short command. It is only loose verbs that need the words to be all
    // about the place.
    final after = verbLed ? _afterClearVerb(w) : null;
    if (after == null ||
        after.isEmpty ||
        after.length > 8 ||
        // "Open patients Ramesh": a name we don't know, not the list. A word
        // before it describes the list: "open archived patients".
        cmd.name.isNotEmpty &&
            target.tab == DesktopTab.patients &&
            (after.first == 'patient' || after.first == 'patients')) {
      return false;
    }
    // "Show her how to take the medicine", "go and call the patient": only an
    // everyday word, and said in passing.
    final names = {...?_byTarget[id], ...?_byTab[target.tab]};
    bool named(String said) =>
        names.any((p) => p.length > 3 && samePlaceWord(said, p));
    final held = after.where(named);
    return !_everyday.contains(after.first) &&
        (held.isEmpty || held.any((x) => !_everyday.contains(x)));
  }

  /// Whether every word of a bare screen name's utterance belongs to that
  /// place (or is glue, a day or a number): nothing else was said after it.
  bool _onlyPlaceWords(
    List<String> w,
    NavTarget target,
    String? id, {
    bool verbs = false,
  }) {
    final names = {...?_byTarget[id], ...?_byTab[target.tab]};
    final place = <String>{
      ...names,
      if (verbs) ..._navVerbWords,
      if (verbs) ..._politeness,
      ...VoiceLexicon.dayWords,
      ..._glue,
      'please',
      'okay',
      'ok',
      'now',
      'hey',
      'to',
    };
    return w.every((said) {
      final x = said.endsWith("'s") ? said.substring(0, said.length - 2) : said;
      return place.contains(x) ||
          names.any((n) => samePlaceWord(x, n)) ||
          (x.length > 3 &&
              x.endsWith('s') &&
              place.contains(x.substring(0, x.length - 1))) ||
          RegExp(r'^\d+(st|nd|rd|th)?$').hasMatch(x) ||
          RegExp(
            r'^(january|february|march|april|may|june|july|august|september|october|november|december)$',
          ).hasMatch(x);
    });
  }

  /// "Rahul Patel tomorrow at 5" is a booking only when the name starts the
  /// utterance (after a "please"): "I told Riya Shah to come back tomorrow"
  /// is not.
  static bool nameStartsUtterance(String text, String name) {
    final w = _words(text);
    var i = 0;
    while (i < w.length &&
        const {
          'please',
          'okay',
          'ok',
          'hey',
          'hi',
          'so',
          'now',
          'and',
          'then',
          'also',
          'just',
        }.contains(w[i])) {
      i++;
    }
    if (i >= w.length) return false;
    return name.toLowerCase().split(' ').contains(w[i]);
  }

  GateDecision _observe(
    String text,
    VoiceCommand cmd, {
    bool endpoint = false,
  }) {
    final gate = _gate;
    if (gate == null) return GateDecision.none;
    final named = cmd.name.isNotEmpty
        ? matchPatient(cmd.name, _patients).score >= 0.6
        : false;
    return gate.observe(
      text,
      endpoint: endpoint,
      screen: screen?.call(),
      facts: GateFacts(
        name: named,
        dateOrTime: cmd.date != null || cmd.time != null,
        number: cmd.payment != null || cmd.phone != null || cmd.age != null,
      ),
    );
  }

  // ── Screens and their forms ─────────────────────────────────────────

  /// The decision when the words are about a place (or a question, back,
  /// help: those the controller answers itself), null when they are about a
  /// patient or a form.
  EarlyDecision? _nav(
    String text,
    VoiceCommand cmd,
    NavResult result,
    GateDecision? verdict, {
    required bool live,
    required bool isFinal,
    required bool done,
    required bool verbLed,
  }) {
    const handled = EarlyDecision(EarlyKind.none, why: 'controller');
    if (result is NavAsk) return handled;
    // "Open the last patient" is a patient, not the Patients screen.
    if (patientRef(text) != null) return null;
    if (_forms.contains(cmd.intent)) return null;
    // "Paid 500", "record payment of 500 from Rahul": the quick payment.
    if (cmd.intent == VoiceIntent.recordPayment &&
        (cmd.name.isNotEmpty || focus != null)) {
      return null;
    }
    final action = result is NavScreen
        ? result.target.spots.where(isActionSpot).firstOrNull
        : null;
    // A patient's name wins: "open Rahul Patel". The forms that take a
    // patient get them instead ("record payment for Rahul").
    Patient? who;
    if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (m.isSure) {
        if (!patientActions.contains(action)) return null;
        who = m.best;
      }
    }
    switch (result) {
      case NavNone():
        return isFinal && cmd.intent == VoiceIntent.cancel ? handled : null;
      case NavUnavailable():
      case NavBack():
      case NavHelp():
      case NavAsk():
        return handled;
      case NavScreen(:final target):
        final id = navTargetId(target);
        // A screen's name with no go-there verb is a command only when it
        // is all that was said: "the schedule was really busy today" and
        // "patients keep calling me" are talk. Forms have their own guard.
        // The same goes for a verb with more than the place after it: "take
        // the medicine after food", "open patient Ramesh" (nobody we know).
        if (action == null) {
          // Already there: the rest of the sentence changes nothing.
          final there = target.sameAs(_navTarget) && cmd.name.isEmpty;
          final w = _words(text);
          if (!there && !_asksForPlace(w, cmd, target, id, verbLed: verbLed)) {
            return EarlyDecision(EarlyKind.none, target: id, why: 'sentence');
          }
          // Said alone: wait until nothing more came.
          if (!done && !verbLed) {
            return EarlyDecision(EarlyKind.none, target: id, why: 'bare');
          }
          // "Open patient…" is mostly followed by a name, "take…" and
          // "see…" by something that is no place.
          if (!done &&
              !there &&
              (w.last == 'patient' || _verbLed(w) && !_clearlyLed(w))) {
            return EarlyDecision(EarlyKind.none, target: id, why: 'wait');
          }
        }
        if (live) {
          // The quick model: only a sure place, with no patient or amount
          // said, opens now (a form only if nothing but its name was said).
          final v = verdict!;
          EarlyDecision none(String why) =>
              EarlyDecision(EarlyKind.none, target: id, why: why);
          if (who != null || cmd.payment != null) return none('patient');
          if (v.target == null || v.target != id) return none('gate');
          if (v.action == GateAction.suggest) {
            return EarlyDecision(
              EarlyKind.suggest,
              target: id,
              nav: target,
              spot: action,
            );
          }
          if (v.action != GateAction.act) return none('gate');
          if (action != null && hasDetails(text, action)) {
            return none('details');
          }
          if (target.sameAs(_navTarget)) return none('same');
          _navTarget = target;
          _navForm = action != null;
          return EarlyDecision(
            action != null ? EarlyKind.openForm : EarlyKind.navigate,
            target: id,
            nav: target,
            spot: action,
            why: 'fast',
          );
        }
        // A form waits for the last word: "record payment" may still go on
        // "…for Rahul". An item takes no patient: on the phone its form opens
        // at once, and the rest of the sentence fills it as it is said.
        final item = onPhone && action == 'action.addItem';
        if (action != null && !isFinal && !item) {
          return EarlyDecision(
            EarlyKind.waitForFinal,
            target: id,
            nav: target,
            spot: action,
          );
        }
        // The accurate words add what the quick pass left out: the patient
        // or amount for a form it opened empty.
        final fill =
            _navForm &&
            isFinal &&
            target.sameAs(_navTarget) &&
            action != null &&
            (who != null || cmd.payment != null || hasDetails(text, action));
        if (fill) _navForm = false;
        if (!target.sameAs(_navTarget) || fill) {
          final redirect = _navTarget != null && !fill;
          _navTarget = target;
          // Opened mid-sentence: the final words may still bring details.
          if (!fill) _navForm = item && !isFinal;
          return EarlyDecision(
            fill
                ? EarlyKind.fillForm
                : action != null
                ? EarlyKind.openForm
                : EarlyKind.navigate,
            patient: who,
            target: id,
            nav: target,
            spot: action,
            why: redirect ? 'redirect' : '',
          );
        }
        return EarlyDecision(EarlyKind.none, target: id, why: 'same');
    }
  }

  // ── Patients ────────────────────────────────────────────────────────

  /// The best match beats every other patient by [margin].
  bool _clearlyAhead(String name, NameMatch m, {double margin = 0.2}) {
    final rest = [
      for (final p in _patients)
        if (p.id != m.best!.id) p,
    ];
    if (rest.isEmpty) return true;
    return m.score - matchPatient(name, rest).score >= margin;
  }

  EarlyDecision _patientPath(
    String text,
    VoiceCommand cmd, {
    required bool fast,
    required bool isFinal,
    required bool settled,
    required bool formOpen,
  }) {
    var intent = cmd.intent;
    // "Rahul Patel tomorrow at 5" with no verb is a booking, if the name
    // starts it.
    if (intent == VoiceIntent.none &&
        cmd.name.isNotEmpty &&
        (cmd.date != null || cmd.time != null) &&
        nameStartsUtterance(text, cmd.name)) {
      intent = VoiceIntent.addAppointment;
    }
    final ref = patientRef(text);
    if (intent == VoiceIntent.none && ref != null) {
      intent = (cmd.date != null || cmd.time != null)
          ? VoiceIntent.addAppointment
          : VoiceIntent.openPatient;
    }
    EarlyDecision none(String why) {
      _stability.miss(fast: fast);
      return EarlyDecision(EarlyKind.none, intent: intent, why: why);
    }

    if (intent == VoiceIntent.none ||
        intent == VoiceIntent.confirm ||
        intent == VoiceIntent.cancel) {
      return none('no-intent');
    }

    // Writes and sends: never from a partial.
    if (irreversible.contains(intent)) {
      if (isFinal) return none('final-flow');
      final m = cmd.name.isEmpty ? null : matchPatient(cmd.name, _patients);
      return EarlyDecision(
        EarlyKind.waitForFinal,
        intent: intent,
        patient: m != null && m.isSure ? m.best : null,
        why: 'irreversible',
      );
    }

    Patient? who;
    if (intent != VoiceIntent.addPatient) {
      // "The last patient", "book him": who needs the app's state, so the
      // controller resolves them from the accurate words.
      if (cmd.name.isEmpty) return none(ref != null ? 'relative' : 'no-name');
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) return none('not-sure');
      who = m.best;
      // The quick model mishears names into the nearest other name ("Neha"
      // for "Sneha"): with a lookalike on the list it must be clearly ahead.
      if (fast && onPhone && !_clearlyAhead(cmd.name, m)) {
        return none('lookalike');
      }
    }
    final id = who?.id ?? '';
    final key = '${intent.name}|$id';
    // The phone's quick model is weaker than Sarvam: its words must agree
    // with themselves twice (or with the accurate lane) before anything opens.
    final weak = fast && onPhone;
    final open = _opened;

    if (open == null) {
      if (formOpen) return none('form-open');
      if (weak) {
        if (!_stability.confirm(key, fast: true, settled: settled)) {
          return EarlyDecision(EarlyKind.none, intent: intent, why: 'unstable');
        }
      } else {
        _stability.confirm(key, fast: fast);
      }
      _opened = (intent: intent, id: id);
      return EarlyDecision(
        intent == VoiceIntent.openPatient
            ? EarlyKind.openPatient
            : EarlyKind.openForm,
        intent: intent,
        patient: who,
        why: weak ? 'stable' : 'sure',
      );
    }

    // Something is already open from earlier in this utterance.
    if (open.id == id) {
      _stability.confirm(key, fast: fast);
      final form = intent != VoiceIntent.openPatient;
      return EarlyDecision(
        form && open.intent != VoiceIntent.openPatient
            ? EarlyKind.fillForm
            : EarlyKind.none,
        intent: intent,
        patient: who,
        why: 'same',
      );
    }
    if (who == null) return none('no-name');
    // Somewhere else than what was opened early: the later words win. The
    // final of the accurate lane switches at once; a partial (phone only,
    // desktop keeps to the final) must say it twice, the quick one with the
    // same guard as opening.
    final lastWord = isFinal && !weak;
    final switchKey = 'switch|$id';
    // A correction ("no, Rahul Shah") switches at once on the accurate lane;
    // the quick one needs its guard.
    final ok = lastWord || (cmd.corrected && !weak)
        ? true
        : (onPhone || weak) &&
              _stability.confirm(switchKey, fast: fast, settled: settled);
    if (!ok) {
      return EarlyDecision(
        EarlyKind.none,
        intent: intent,
        patient: who,
        why: 'unconfirmed-switch',
      );
    }
    _opened = (intent: intent, id: id);
    return EarlyDecision(
      EarlyKind.switchPatient,
      intent: intent,
      patient: who,
      why: 'redirect',
    );
  }
}
