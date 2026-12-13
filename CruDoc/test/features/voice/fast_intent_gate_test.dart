import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';

void main() {
  const schedule = 4;
  const inventory = 2;
  FastIntentGate gate() => FastIntentGate(const [
    GatePhrase('schedule', 'tab:4', tab: schedule, screen: true),
    GatePhrase('calendar', 'tab:4', tab: schedule, screen: true),
    GatePhrase('patients', 'tab:1', tab: 1, screen: true),
    GatePhrase('all patients', 'spot:patients.all', tab: 1),
    GatePhrase('inventory', 'tab:2', tab: inventory, screen: true),
    GatePhrase('low stock', 'spot:inventory.low', tab: inventory),
    GatePhrase('check in', 'spot:action.newVisit', tab: 0),
    GatePhrase('check in a patient', 'spot:action.newVisit', tab: 0),
    GatePhrase('check in desk', 'spot:action.other', tab: 0),
    GatePhrase('revenue overview', 'spot:revenue.overview', tab: 3),
    GatePhrase('payments', 'tab:3', tab: 3, screen: true),
    GatePhrase('add item', 'spot:action.addItem', tab: inventory, form: true),
    GatePhrase('settings', 'tab:8', tab: 8, screen: true),
    GatePhrase('queue', 'tab:7', tab: 7, screen: true),
    GatePhrase('line', 'tab:7', tab: 7, screen: true, needsVerb: true),
  ]);

  test('a screen name said alone acts once it has been seen twice', () {
    final g = gate();
    expect(g.observe('go to schedule').action, GateAction.suggest);
    final second = g.observe('go to schedule');
    expect(second.action, GateAction.act);
    expect(second.target, 'tab:4');
  });

  test('at the end of the utterance one sighting is enough', () {
    final d = gate().observe('open the schedule', endpoint: true);
    expect(d.action, GateAction.act);
  });

  test('"schedule" inside a sentence that is not a command is ignored', () {
    final g = gate();
    for (var i = 0; i < 3; i++) {
      final d = g.observe(
        'I moved the schedule for Rahul mother to next week',
        endpoint: i == 2,
      );
      expect(d.action, GateAction.ignore);
    }
  });

  test('"patients" is the screen; "patient Rahul" is not', () {
    expect(
      gate().evaluate('patients', stableCount: 2).action,
      GateAction.act,
    );
    expect(
      gate()
          .evaluate(
            'patient rahul',
            stableCount: 3,
            endpoint: true,
            facts: const GateFacts(name: true),
          )
          .action,
      GateAction.ignore,
    );
  });

  test('a near miss only suggests, however long it is held', () {
    final d = gate().evaluate('inventary', stableCount: 5, endpoint: true);
    expect(d.action, GateAction.suggest);
    expect(d.target, 'tab:2');
  });

  test('a short word one letter off is not close enough', () {
    expect(
      gate().evaluate('sched', stableCount: 5, endpoint: true).action,
      GateAction.ignore,
    );
  });

  test('a spot on another screen needs the sure words and cannot act early', () {
    final g = gate();
    // Not on Inventory: 0.7 of exact, so only a suggestion.
    expect(
      g.evaluate('low stock', stableCount: 3, screen: schedule).action,
      GateAction.suggest,
    );
    expect(
      g.evaluate('low stock', stableCount: 2, screen: inventory).action,
      GateAction.act,
    );
  });

  test('a phrase that opens a longer one waits one more partial', () {
    final g = gate();
    expect(
      g.evaluate('check in', stableCount: 2, screen: 0).action,
      GateAction.suggest,
    );
    expect(
      g.evaluate('check in', stableCount: 3, screen: 0).action,
      GateAction.act,
    );
    // The longer phrase goes to the same place: no reason to wait.
    expect(
      g.evaluate('check in a patient', stableCount: 2, screen: 0).action,
      GateAction.act,
    );
  });

  test('nothing named, nothing to do', () {
    final g = gate();
    expect(g.observe('').action, GateAction.ignore);
    expect(g.observe('go to').action, GateAction.ignore);
    expect(g.observe('hello doctor how are you').action, GateAction.ignore);
  });

  test('a changing guess starts counting again', () {
    final g = gate();
    g.observe('schedule');
    expect(g.observe('patients').action, GateAction.suggest);
    expect(g.observe('patients').action, GateAction.act);
    g.reset();
    expect(g.observe('patients').action, GateAction.suggest);
  });

  test('"schedule Rahul tomorrow" is a booking, never the Schedule screen', () {
    final g = gate();
    for (final said in ['schedule rahul tomorrow', 'schedule rahul']) {
      for (var i = 1; i <= 3; i++) {
        final d = g.evaluate(
          said,
          stableCount: i,
          endpoint: i == 3,
          facts: const GateFacts(name: true),
        );
        expect(d.action, GateAction.ignore, reason: said);
        expect(d.target, isNull, reason: said);
      }
    }
    // The day alone says it is a booking, even before the name is known.
    final d = gate().evaluate('schedule tomorrow', stableCount: 3);
    expect(d.intent, GateIntent.act);
    expect(d.action, GateAction.ignore);
    // The parsed command says so too.
    final e = gate().evaluate(
      'book schedule',
      stableCount: 3,
      facts: const GateFacts(commandIntent: true),
    );
    expect(e.action, GateAction.ignore);
  });

  test('"payment" means a payment on a patient page, the screen on Home', () {
    final onPatient = gate().evaluate(
      'payment',
      stableCount: 3,
      screen: kGatePatientPage,
      endpoint: true,
    );
    expect(onPatient.intent, GateIntent.act);
    expect(onPatient.action, GateAction.ignore);
    final onHome = gate().evaluate(
      'payments',
      stableCount: 2,
      screen: 0,
    );
    expect(onHome.intent, GateIntent.navigate);
    expect(onHome.action, GateAction.act);
    expect(onHome.target, 'tab:3');
  });

  test('a question is not navigation', () {
    final g = gate();
    for (final said in [
      'how many appointments today',
      'what is on the schedule',
      'show me how many patients',
      'who is next',
    ]) {
      final d = g.evaluate(said, stableCount: 3, endpoint: true);
      expect(d.intent, GateIntent.question, reason: said);
      expect(d.action, GateAction.ignore, reason: said);
      expect(d.target, isNull, reason: said);
    }
  });

  test('an empty form opens only on its own words, on its own screen', () {
    final d = gate().evaluate(
      'add item',
      stableCount: 2,
      screen: inventory,
    );
    expect(d.intent, GateIntent.openForm);
    expect(d.action, GateAction.act);
    // With a value said it is an entry to make, not an empty form.
    final v = gate().evaluate(
      'add item paracetamol 500',
      stableCount: 3,
      screen: inventory,
      endpoint: true,
    );
    expect(v.action, GateAction.ignore);
    expect(v.intent, GateIntent.act);
  });

  test('usage only breaks a tie between equal matches', () {
    final g = FastIntentGate(
      const [
        GatePhrase('reports', 'tab:a', screen: true),
        GatePhrase('reports', 'tab:b', screen: true),
      ],
      usage: const {'tab:b': 10},
    );
    expect(g.evaluate('reports', stableCount: 2).target, 'tab:b');
    // It never lifts a near miss to a sure thing.
    final near = FastIntentGate(
      const [GatePhrase('inventory', 'tab:2', screen: true)],
      usage: const {'tab:2': 100},
    );
    expect(
      near.evaluate('inventary', stableCount: 3, endpoint: true).action,
      GateAction.suggest,
    );
  });

  test('the place name alone decides: verbs of any language only add', () {
    final g = gate();
    for (final said in [
      'inventory dikhao',
      'schedule kholo',
      'patients ughad',
      'settings open karo',
      'dikhao inventory',
      'kholo schedule',
    ]) {
      final d = g.evaluate(said, stableCount: 2);
      expect(d.action, GateAction.act, reason: said);
      expect(d.intent, GateIntent.navigate, reason: said);
    }
    expect(
      gate().evaluate('inventory', stableCount: 2).score,
      lessThan(gate().evaluate('open inventory', stableCount: 2).score),
    );
  });

  test('a very common short word does nothing without a verb', () {
    final g = gate();
    expect(
      g.evaluate('line', stableCount: 3, endpoint: true).action,
      GateAction.ignore,
    );
    expect(
      g.evaluate('show line', stableCount: 2).action,
      GateAction.act,
    );
    expect(g.evaluate('queue', stableCount: 2).action, GateAction.act);
  });

  test('a booking in Hindi waits: a name or a day is present', () {
    final d = gate().evaluate(
      'rahul appointment schedule karo',
      stableCount: 3,
      endpoint: true,
      facts: const GateFacts(name: true),
    );
    expect(d.action, GateAction.ignore);
    expect(d.intent, GateIntent.act);
    final kal = gate().evaluate(
      'kal rahul ka appointment schedule karo',
      stableCount: 3,
      endpoint: true,
    );
    // Nothing in it the English gate can read as a name or a day: at most a
    // guess; Sarvam's final decides.
    expect(kal.action, isNot(GateAction.act));
  });
}
