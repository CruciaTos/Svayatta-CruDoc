import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/voice/domain/early_action.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';

const _visible = <({int tab, String label})>[
  (tab: DesktopTab.dashboard, label: 'Dashboard'),
  (tab: DesktopTab.appointments, label: 'Schedule'),
  (tab: DesktopTab.patients, label: 'Patients'),
  (tab: DesktopTab.files, label: 'Files'),
  (tab: DesktopTab.inventory, label: 'Inventory'),
  (tab: DesktopTab.revenue, label: 'Revenue'),
  (tab: DesktopTab.settings, label: 'Settings'),
];

Patient _p(String id, String first, String last, {int day = 1}) => Patient(
  id: id,
  firstName: first,
  lastName: last,
  phone: '9800000000',
  gender: 'F',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, day),
);

final _riya = _p('riya', 'Riya', 'Shah');
final _priya = _p('priya', 'Priya', 'Desai', day: 2);
final _rahulP = _p('rahulp', 'Rahul', 'Patel', day: 3);
final _rahulS = _p('rahuls', 'Rahul', 'Shah', day: 4);
final _soham = _p('soham', 'Soham', 'Boridkar', day: 5);

EarlyActionPolicy _policy({required bool onPhone}) => EarlyActionPolicy(
  [_riya, _priya, _rahulP, _rahulS, _soham],
  onPhone: onPhone,
  visible: _visible,
  clock: () => DateTime(2026, 10, 15, 10),
);

/// Replays [stream] ('fast' / 'accurate' / 'final' for the accurate final)
/// through [p] and returns every decision.
List<EarlyDecision> _replay(
  EarlyActionPolicy p,
  List<(String source, String text)> stream,
) => [
  for (final (source, text) in stream)
    p.onTranscript(
      text,
      source: source == 'fast' ? 'fast' : 'accurate',
      isFinal: source == 'final',
    ),
];

void main() {
  group('a clear command opens, however it is worded', () {
    for (final (said, tab) in [
      ('show unpaid bills', DesktopTab.revenue),
      ('show overdue invoices', DesktopTab.revenue),
      ('show cash payments', DesktopTab.revenue),
      ('show me the revenue report for last month', DesktopTab.revenue),
      ('i want to see pending bills', DesktopTab.revenue),
      ('can you show me how much stock we have left', DesktopTab.inventory),
      ('open archived patients', DesktopTab.patients),
      ('take me back home', DesktopTab.dashboard),
      ('go back home', DesktopTab.dashboard),
    ]) {
      test('"$said"', () {
        final d = _replay(_policy(onPhone: false), [('final', said)]).single;
        expect(d.nav?.tab, tab, reason: '$d');
      });
    }
  });

  group('words that only hold a screen name open nothing', () {
    for (final onPhone in [true, false]) {
      for (final said in [
        'open patient ramesh',
        'take the medicine after food',
        'use the stick',
        'open the stick',
        'check if the patient is okay',
        'go and call the patient',
        'see you tomorrow patient',
        'take the patient to the room',
        'list the medicines he takes',
        'the patient',
        'medicine',
        'money',
        'show her how to take the medicine',
      ]) {
        test('"$said" ${onPhone ? 'on the phone' : 'on Windows'}', () {
          final p = _policy(onPhone: onPhone);
          // Word by word, as it is said.
          final w = said.split(' ');
          final live = [
            for (var i = 1; i <= w.length; i++)
              ('accurate', w.take(i).join(' ')),
          ];
          for (final d in _replay(p, [...live, ('final', said)])) {
            expect(d.nav, isNull, reason: '$d');
          }
        });
      }
    }

    test('the real commands still do', () {
      for (final (said, tab) in [
        ('open patients', DesktopTab.patients),
        ('open patient', DesktopTab.patients),
        ('open the inventory please', DesktopTab.inventory),
        ('show me the stock of gloves', DesktopTab.inventory),
        ('inventory kholo', DesktopTab.inventory),
        ('I want to see patients', DesktopTab.patients),
        ('go to the patients list right now', DesktopTab.patients),
      ]) {
        final d = _replay(_policy(onPhone: true), [('final', said)]).single;
        expect(d.nav?.tab, tab, reason: said);
      }
    });
  });

  group('the phone quick lane needs a stable, sure patient', () {
    test('one sighting is not enough, the second opens', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya'),
        ('fast', 'open riya shah'),
      ]);
      expect(d[0].kind, EarlyKind.none);
      expect(d[0].why, 'unstable');
      expect(d[1].kind, EarlyKind.openPatient);
      expect(d[1].patient?.id, 'riya');
    });

    test('a mishearing in between starts the count over', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open soham boridkar'),
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah please'),
      ]);
      expect(d.map((e) => e.kind), [
        EarlyKind.none,
        EarlyKind.none,
        EarlyKind.none,
        EarlyKind.openPatient,
      ]);
      expect(d[3].patient?.id, 'riya');
    });

    test('a name that fits two patients never opens', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open rahul'),
        ('fast', 'open rahul'),
        ('fast', 'open rahul'),
      ]);
      expect(d.every((e) => !e.acts), isTrue);
      expect(d.last.why, 'not-sure');
    });

    test('an unknown name never opens', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open zebediah quark'),
        ('fast', 'open zebediah quark'),
      ]);
      expect(d.every((e) => !e.acts), isTrue);
    });

    test('the accurate lane agreeing counts as the second sighting', () {
      final p = _policy(onPhone: true);
      // The accurate lane saw it first and opened it; a quick partial that
      // follows only repeats it.
      final first = p.onTranscript(
        'open riya shah',
        source: 'accurate',
        isFinal: false,
      );
      expect(first.kind, EarlyKind.openPatient);
      final fast = p.onTranscript(
        'open riya shah',
        source: 'fast',
        isFinal: false,
      );
      expect(fast.kind, EarlyKind.none);
      expect(fast.why, 'same');
    });

    test('a booking opens its form once the name and verb are stable', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'book riya shah tomorrow'),
        ('fast', 'book riya shah tomorrow at 5'),
      ]);
      expect(d[0].acts, isFalse);
      expect(d[1].kind, EarlyKind.openForm);
      expect(d[1].intent, VoiceIntent.addAppointment);
      expect(d[1].patient?.id, 'riya');
    });

    test('a first name that grows into a full name waits for the full one', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open rahul'),
        ('fast', 'open rahul'),
        ('fast', 'open rahul shah'),
        ('fast', 'open rahul shah'),
      ]);
      expect(d.take(3).every((e) => !e.acts), isTrue);
      expect(d[3].kind, EarlyKind.openPatient);
      expect(d[3].patient?.id, 'rahuls');
    });

    test('a name inside a sentence that is not a command does nothing', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'i saw riya shah yesterday'),
        ('fast', 'i saw riya shah yesterday'),
        ('fast', 'i saw riya shah yesterday evening'),
      ]);
      expect(d.every((e) => !e.acts), isTrue);
    });

    test('desktop opens from the first sure partial', () {
      final d = _replay(_policy(onPhone: false), [('fast', 'open riya shah')]);
      expect(d.single.kind, EarlyKind.openPatient);
    });
  });

  group('irreversible steps wait for the final words', () {
    for (final onPhone in [true, false]) {
      test(
        '${onPhone ? 'phone' : 'desktop'}: marking done never fires early',
        () {
          final d = _replay(_policy(onPhone: onPhone), [
            ('fast', 'mark rahul patel as done'),
            ('fast', 'mark rahul patel as done'),
            ('accurate', 'mark rahul patel as done'),
            ('final', 'mark rahul patel as done'),
          ]);
          expect(d[0].kind, EarlyKind.waitForFinal);
          expect(d[1].kind, EarlyKind.waitForFinal);
          expect(d[2].kind, EarlyKind.waitForFinal);
          expect(d[2].patient?.id, 'rahulp');
          // At the end the controller's own confirm flow takes over.
          expect(d[3].kind, EarlyKind.none);
          expect(d[3].why, 'final-flow');
        },
      );
    }

    test('cancel, delete, payment and consultation all wait', () {
      for (final text in [
        'cancel riya shah appointment',
        'delete patient riya shah',
        'riya shah paid 500',
        'start consultation with riya shah',
      ]) {
        final d = _replay(_policy(onPhone: true), [
          ('fast', text),
          ('fast', text),
          ('accurate', text),
        ]);
        expect(
          d.every((e) => !e.acts),
          isTrue,
          reason: '$text → ${d.map((e) => e.kind)}',
        );
      }
    });
  });

  group('the later words win', () {
    test('phone: another patient heard twice on accurate partials', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah'),
        ('accurate', 'open priya desai'),
        ('accurate', 'open priya desai'),
      ]);
      expect(d[1].kind, EarlyKind.openPatient);
      expect(d[2].kind, EarlyKind.none);
      expect(d[2].why, 'unconfirmed-switch');
      expect(d[3].kind, EarlyKind.switchPatient);
      expect(d[3].patient?.id, 'priya');
    });

    test('phone: the accurate final switches at once', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah'),
        ('final', 'open priya desai'),
      ]);
      expect(d[2].kind, EarlyKind.switchPatient);
      expect(d[2].patient?.id, 'priya');
    });

    test('the same patient again changes nothing', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah'),
        ('final', 'open riya shah'),
      ]);
      expect(d[2].acts, isFalse);
    });

    test('desktop: only the final switches', () {
      final d = _replay(_policy(onPhone: false), [
        ('fast', 'open riya shah'),
        ('accurate', 'open priya desai'),
        ('accurate', 'open priya desai'),
        ('final', 'open priya desai'),
      ]);
      expect(d[0].kind, EarlyKind.openPatient);
      expect(d[1].acts, isFalse);
      expect(d[2].acts, isFalse);
      expect(d[3].kind, EarlyKind.switchPatient);
    });

    test('a ambiguous later partial does not switch', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah'),
        ('accurate', 'open rahul'),
        ('accurate', 'open rahul'),
        ('final', 'open rahul'),
      ]);
      expect(d.skip(2).every((e) => !e.acts), isTrue);
    });

    test('a form already on screen is left to the controller', () {
      final p = _policy(onPhone: true);
      final d = p.onTranscript(
        'book riya shah',
        source: 'accurate',
        isFinal: false,
        formOpen: true,
      );
      expect(d.kind, EarlyKind.none);
      expect(d.why, 'form-open');
    });

    test('reset forgets what the last utterance opened', () {
      final p = _policy(onPhone: false);
      p.onTranscript('open riya shah', source: 'fast', isFinal: false);
      p.reset();
      final d = p.onTranscript(
        'open priya desai',
        source: 'fast',
        isFinal: false,
      );
      expect(d.kind, EarlyKind.openPatient);
    });
  });

  group('screens', () {
    test('the quick lane opens a sure screen on the second sighting', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'go to schedule'),
        ('fast', 'go to schedule'),
      ]);
      expect(d[0].kind, EarlyKind.suggest);
      expect(d[1].kind, EarlyKind.navigate);
      expect(d[1].target, 'tab:${DesktopTab.appointments}');
    });

    test('the final words redirect to a different screen', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'go to schedule'),
        ('fast', 'go to schedule'),
        ('final', 'go to patients'),
      ]);
      expect(d[1].kind, EarlyKind.navigate);
      expect(d[2].kind, EarlyKind.navigate);
      expect(d[2].target, 'tab:${DesktopTab.patients}');
      expect(d[2].why, 'redirect');
    });

    test('the same screen in the final is not opened twice', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'go to schedule'),
        ('fast', 'go to schedule'),
        ('final', 'go to schedule'),
      ]);
      expect(d[2].acts, isFalse);
    });

    test('a form waits for the last word on the accurate lane', () {
      final d = _replay(_policy(onPhone: true), [
        ('accurate', 'record payment'),
        ('final', 'record payment for riya shah'),
      ]);
      expect(d[0].kind, EarlyKind.waitForFinal);
      expect(d[1].kind, EarlyKind.openForm);
      expect(d[1].patient?.id, 'riya');
    });

    test('a patient named wins over a screen word', () {
      final d = _replay(_policy(onPhone: true), [
        ('fast', 'open riya shah'),
        ('fast', 'open riya shah'),
      ]);
      expect(d[1].kind, EarlyKind.openPatient);
    });
  });

  group('settled: a key said last has no second partial', () {
    EarlyDecision settled(EarlyActionPolicy p, String text) =>
        p.onTranscript(text, source: 'fast', isFinal: false, settled: true);

    test('a verb-led screen opens once the words have settled', () {
      final p = _policy(onPhone: true);
      final first = p.onTranscript(
        'go to revenue',
        source: 'fast',
        isFinal: false,
      );
      expect(first.acts, isFalse);
      expect(settled(p, 'go to revenue').kind, EarlyKind.navigate);
    });

    test('a patient opens once the words have settled', () {
      final p = _policy(onPhone: true);
      expect(
        p.onTranscript('open riya shah', source: 'fast', isFinal: false).acts,
        isFalse,
      );
      final d = settled(p, 'open riya shah');
      expect(d.kind, EarlyKind.openPatient);
      expect(d.patient?.id, 'riya');
    });

    test('settled on a name that is not sure still does nothing', () {
      expect(settled(_policy(onPhone: true), 'open rahul').acts, isFalse);
    });
  });

  group('a bare screen word is a command only when said alone', () {
    for (final talk in [
      'patients keep calling me about the reports',
      'the schedule was really busy today',
      'we should order more gloves for inventory sometime',
      'the revenue this year is looking good',
    ]) {
      test(talk, () {
        final words = talk.split(' ');
        final p = _policy(onPhone: false);
        final d = [
          for (var i = 1; i <= words.length; i++)
            p.onTranscript(
              words.take(i).join(' '),
              source: 'accurate',
              isFinal: i == words.length,
            ),
        ];
        expect(d.any((e) => e.acts), isFalse, reason: '$talk → $d');
      });
    }

    test('alone, it acts once settled or at the final, not before', () {
      final p = _policy(onPhone: true);
      final live = p.onTranscript('revenue', source: 'fast', isFinal: false);
      expect(live.acts, isFalse);
      final done = p.onTranscript(
        'revenue',
        source: 'fast',
        isFinal: false,
        settled: true,
      );
      expect(done.kind, EarlyKind.navigate);
      final q = _policy(onPhone: false);
      expect(
        q.onTranscript('revenue', source: 'accurate', isFinal: true).kind,
        EarlyKind.navigate,
      );
    });

    test('a bare keyword with a day or period is still a command', () {
      final p = _policy(onPhone: false);
      expect(
        p
            .onTranscript(
              'revenue this month',
              source: 'accurate',
              isFinal: true,
            )
            .kind,
        EarlyKind.navigate,
      );
    });

    test('a booking sentence never opens the Schedule screen first', () {
      final words = 'schedule Anil Kumar next Monday at 4 pm'.split(' ');
      final p = _policy(onPhone: false);
      final d = [
        for (var i = 1; i <= words.length; i++)
          p.onTranscript(
            words.take(i).join(' '),
            source: 'accurate',
            isFinal: false,
          ),
      ];
      expect(d.where((e) => e.kind == EarlyKind.navigate), isEmpty);
    });
  });

  group('a booking without a verb needs the name first', () {
    test('"Aditi Rao tomorrow at 5" books', () {
      final p = EarlyActionPolicy(
        [_p('aditi', 'Aditi', 'Rao')],
        onPhone: false,
        visible: _visible,
        clock: () => DateTime(2026, 10, 15, 10),
      );
      final d = p.onTranscript(
        'aditi rao tomorrow at 5',
        source: 'accurate',
        isFinal: false,
      );
      expect(d.kind, EarlyKind.openForm);
      expect(d.intent, VoiceIntent.addAppointment);
    });

    test('"I told Riya Shah to come back tomorrow" does not', () {
      final p = _policy(onPhone: false);
      final words = 'i told riya shah to come back tomorrow'.split(' ');
      for (var i = 1; i <= words.length; i++) {
        final d = p.onTranscript(
          words.take(i).join(' '),
          source: 'accurate',
          isFinal: i == words.length,
        );
        expect(d.acts, isFalse, reason: words.take(i).join(' '));
      }
    });
  });

  group('a correction switches early', () {
    test('accurate lane: at once', () {
      final d = _replay(_policy(onPhone: true), [
        ('accurate', 'open rahul patel'),
        ('accurate', 'open rahul patel no'),
        ('accurate', 'open rahul patel no rahul shah'),
      ]);
      expect(d[0].kind, EarlyKind.openPatient);
      expect(d[2].kind, EarlyKind.switchPatient);
      expect(d[2].patient?.id, 'rahuls');
    });

    test('quick lane: once it has settled', () {
      final p = _policy(onPhone: true);
      p.onTranscript('open riya shah', source: 'fast', isFinal: false);
      p.onTranscript('open riya shah', source: 'fast', isFinal: false);
      final first = p.onTranscript(
        'open riya shah sorry priya desai',
        source: 'fast',
        isFinal: false,
      );
      expect(first.acts, isFalse);
      final d = p.onTranscript(
        'open riya shah sorry priya desai',
        source: 'fast',
        isFinal: false,
        settled: true,
      );
      expect(d.kind, EarlyKind.switchPatient);
      expect(d.patient?.id, 'priya');
    });

    test('a booking for someone else after "no wait"', () {
      final d = _replay(_policy(onPhone: true), [
        ('accurate', 'book riya shah tomorrow at 5'),
        ('accurate', 'book riya shah no wait priya desai tomorrow at 5'),
      ]);
      expect(d[0].kind, EarlyKind.openForm);
      expect(d[1].kind, EarlyKind.switchPatient);
      expect(d[1].patient?.id, 'priya');
    });

    test('"go to schedule no patients" ends on Patients', () {
      final d = _replay(_policy(onPhone: false), [
        ('accurate', 'go to schedule'),
        ('accurate', 'go to schedule no'),
        ('accurate', 'go to schedule no patients'),
      ]);
      expect(d[0].target, 'tab:${DesktopTab.appointments}');
      expect(d[2].kind, EarlyKind.navigate);
      expect(d[2].target, 'tab:${DesktopTab.patients}');
    });
  });

  group('the quick model\'s habitual mishearings', () {
    EarlyDecision quick(String text, {bool settled = false}) => _policy(
      onPhone: true,
    ).onTranscript(text, source: 'fast', isFinal: false, settled: settled);

    test('"go to patience" is Patients', () {
      expect(
        quick('go to patience', settled: true).target,
        'tab:${DesktopTab.patients}',
      );
    });
    test('"patience" alone is Patients once settled', () {
      expect(quick('patience').acts, isFalse);
      expect(quick('patience', settled: true).kind, EarlyKind.navigate);
    });
    test(
      '"should you" alone is Schedule once settled, never in a sentence',
      () {
        expect(
          quick('should you', settled: true).target,
          'tab:${DesktopTab.appointments}',
        );
        expect(quick('what should you do', settled: true).acts, isFalse);
        expect(quick('i think should you', settled: true).acts, isFalse);
      },
    );
    test('"shed you" and "shadow" after a verb are Schedule', () {
      for (final t in ['open shed you', 'show me the shadow']) {
        expect(
          quick(t, settled: true).target,
          'tab:${DesktopTab.appointments}',
          reason: t,
        );
      }
    });
    test('"opened" / "the open" / "sure me" read as the verb', () {
      for (final t in [
        'opened revenue',
        'the open revenue',
        'sure me the revenue',
      ]) {
        expect(
          quick(t, settled: true).target,
          'tab:${DesktopTab.revenue}',
          reason: t,
        );
      }
    });
    test('the aliases are for the phone\'s quick lane only', () {
      final d = _policy(
        onPhone: true,
      ).onTranscript('go to patience', source: 'accurate', isFinal: true);
      expect(d.acts, isFalse);
    });
    test('"patience" in an ordinary sentence is left alone', () {
      expect(quick('have some patience with me', settled: true).acts, isFalse);
    });
  });

  // Partials as Sarvam's live stream really writes them (measured).
  group('phone: Sarvam\'s live words', () {
    EarlyDecision live(String text, {bool phone = true}) => _policy(
      onPhone: phone,
    ).onTranscript(text, source: 'accurate', isFinal: false);

    test('a cut-off screen name after a verb opens at once', () {
      for (final (text, tab) in [
        ('Open inven', DesktopTab.inventory),
        ('Go to sched', DesktopTab.appointments),
        ('Open revenu', DesktopTab.revenue),
        ('Take me to setti', DesktopTab.settings),
      ]) {
        final d = live(text);
        expect(d.kind, EarlyKind.navigate, reason: text);
        expect(d.target, 'tab:$tab', reason: text);
      }
    });

    test('too short, not after a verb, or not only a screen: waits', () {
      for (final t in [
        'Open in',
        'Open pa',
        'Inven',
        'the inven',
        'Open abcde',
      ]) {
        expect(live(t).acts, isFalse, reason: t);
      }
      expect(live('Open inven', phone: false).acts, isFalse);
    });

    test('a patient whose name starts the same way blocks the guess', () {
      final p = EarlyActionPolicy(
        [_p('s', 'Schedler', 'Roy')],
        onPhone: true,
        visible: _visible,
        clock: () => DateTime(2026, 10, 15, 10),
      );
      final d = p.onTranscript(
        'open sched',
        source: 'accurate',
        isFinal: false,
      );
      expect(d.kind, isNot(EarlyKind.navigate));
    });

    test('"patience" is Patients as a command, not in a sentence', () {
      expect(live('Open patience').target, 'tab:${DesktopTab.patients}');
      expect(live('Patience').wholeCommand, isTrue);
      expect(live('have some patience').wholeCommand, isFalse);
    });

    test('a whole command may end at a short pause; a form may not', () {
      expect(live('Schedule').acts, isFalse);
      expect(live('Schedule').wholeCommand, isTrue);
      expect(live('Go to schedule').wholeCommand, isTrue);
      for (final t in [
        'Record payment',
        'Add item',
        'Book Riya Shah',
        'Open Riya Shah',
        'the schedule was really busy today',
      ]) {
        expect(live(t).wholeCommand, isFalse, reason: t);
      }
    });

    // Live words, then what must open, and at which of them.
    for (final (heard, target, at) in [
      (['Go to', 'Go to inven', 'Go to inventory'], DesktopTab.inventory, 1),
      (['Open', 'Open inven', 'Open inventory'], DesktopTab.inventory, 1),
      (['Open', 'Open appointment'], DesktopTab.appointments, 1),
      (['Go to', 'Go to appoint'], DesktopTab.appointments, 1),
      (['Show', 'Show appointments'], DesktopTab.appointments, 1),
      (['Open sched', 'Open schedule'], DesktopTab.appointments, 0),
      (['Open', 'Open pa', 'Open patience'], DesktopTab.patients, 2),
      (['Open re', 'Open revenue'], DesktopTab.revenue, 1),
      (['Open', 'Open setting'], DesktopTab.settings, 1),
      (['Go to', 'Go to home'], DesktopTab.dashboard, 1),
      (['Open', 'Open Q'], DesktopTab.queue, 1),
    ]) {
      test('"${heard.last}" opens on live word ${at + 1}, and only once', () {
        final d = _replay(_policy(onPhone: true), [
          for (final h in heard) ('accurate', h),
          ('final', '${heard.last}.'),
        ]);
        expect(d.indexWhere((e) => e.acts), at);
        expect(d[at].target, 'tab:$target');
        // The final "patience" really comes as "patients": not checked here.
        expect(d.where((e) => e.acts).length, 1);
      });
    }

    test('"add item" opens at once on the phone; a payment still waits', () {
      final p = _policy(onPhone: true);
      final d = _replay(p, [
        ('accurate', 'Add'),
        ('accurate', 'Add item'),
        ('accurate', 'Add item paracetamol'),
      ]);
      expect(d.map((e) => e.kind), [
        EarlyKind.none,
        EarlyKind.openForm,
        EarlyKind.none,
      ]);
      expect(d[1].spot, 'action.addItem');
      expect(live('Record payment').kind, EarlyKind.waitForFinal);
      expect(live('Add item', phone: false).kind, EarlyKind.waitForFinal);
    });

    test('"add patient" opens its form from the live words', () {
      for (final heard in [
        ['Add pa', 'Add patient'],
        ['Add', 'Add new', 'Add new patient'],
        ['New pa', 'New patient'],
      ]) {
        final d = _replay(_policy(onPhone: true), [
          for (final h in heard) ('accurate', h),
        ]);
        expect(d.where((e) => e.acts).length, 1, reason: '$heard');
        expect(d.last.kind, EarlyKind.openForm, reason: '$heard');
        expect(d.last.intent, VoiceIntent.addPatient, reason: '$heard');
      }
    });

    test('"Q." is the queue', () {
      final d = _policy(
        onPhone: true,
      ).onTranscript('Q.', source: 'accurate', isFinal: true);
      expect(d.target, 'tab:${DesktopTab.queue}');
    });
  });

  test('a lookalike name on the list blocks the quick lane', () {
    final people = [_p('neha', 'Neha', 'Gupta'), _p('sneha', 'Sneha', 'Gupta')];
    EarlyActionPolicy mk() => EarlyActionPolicy(
      people,
      onPhone: true,
      visible: _visible,
      clock: () => DateTime(2026, 10, 15, 10),
    );
    final quick = mk();
    final d = [
      for (var i = 0; i < 3; i++)
        quick.onTranscript(
          'book niha gupta tomorrow at 3',
          source: 'fast',
          isFinal: false,
          settled: i == 2,
        ),
    ];
    expect(d.every((e) => !e.acts), isTrue, reason: '$d');
  });

  test('PartialStability counts per lane', () {
    final s = PartialStability();
    expect(s.confirm('a', fast: true), isFalse);
    expect(s.confirm('a', fast: true), isTrue);
    s.miss(fast: true);
    expect(s.confirm('a', fast: true), isFalse);
    // The accurate lane saw it: the quick lane is confirmed at once.
    expect(s.confirm('b', fast: false), isFalse);
    expect(s.confirm('b', fast: true), isTrue);
    // The quick lane never confirms the accurate one.
    expect(s.confirm('c', fast: true), isFalse);
    expect(s.confirm('c', fast: false), isFalse);
  });
}
