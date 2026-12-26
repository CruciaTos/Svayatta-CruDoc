import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_questions.dart';
import 'package:doctor_management_app/features/dental/presentation/procedure_health.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/treatment_safety.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import '../patients/patients_fixtures.dart';

class _Repo extends Fake implements DentalRecordsRepository {
  final rows = <String, DentalRecord>{};

  DentalRecord? one(String kind) =>
      rows.values.where((r) => r.kind == kind).firstOrNull;

  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async => [
    for (final r in rows.values)
      if (r.patientId == p && r.kind == k) r,
  ];
  @override
  Future<DentalRecord?> byId(String id) async => rows[id];
  @override
  Future<void> save(String d, DentalRecord r) async {
    rows[r.id] = r;
    DentalRecordsRepository.notifyRecordsChanged();
  }

  @override
  Future<void> saveMany(String d, List<DentalRecord> l) async {
    for (final r in l) {
      rows[r.id] = r;
    }
  }
}

class _Server extends CallableClient {
  Map<String, dynamic> patient = {};
  @override
  Future<dynamic> call(
    String name,
    Map<String, dynamic> data, {
    Duration? timeout,
  }) async => {
    'now': 1,
    'patients': [patient],
  };
}

final _p = sohamBoridkar;
final _now = DateTime(2026, 12, 26, 12);
DateTime _ago(int days) => _now.subtract(Duration(days: days));

DentalRecord _rec(String kind, Map<String, dynamic> data, [int ago = 1]) =>
    DentalRecord(
      id: '$kind$ago',
      patientId: _p.id,
      kind: kind,
      data: data,
      recordedAt: _ago(ago),
      createdAt: _ago(ago),
      updatedAt: _ago(ago),
    );

HealthCheck _known(List<DentalRecord> l, {bool dentist = false}) {
  final h = HealthCheck.of(
    _p,
    (kind) => l.where((r) => r.kind == kind),
    dentist: dentist,
  );
  return HealthCheck(
    record: h.record,
    other: h.other,
    dental: h.dental,
    form: h.form,
    screening: h.screening,
    dentist: dentist,
    now: _now,
  );
}

DentalRecord _form(Map<String, bool> answers, {String allergies = ''}) =>
    _rec(RecKind.healthForm, {
      'askedAt': _ago(3).toIso8601String(),
      'at': _ago(2).toIso8601String(),
      'answers': answers,
      'medicines': 'Ecosprin 75',
      'allergies': allergies,
    }, 2);

const _yes = FlagAnswer.present, _no = FlagAnswer.absent;
const _never = FlagAnswer.notAsked;

void main() {
  group('one history', () {
    test('each sees only the questions for their own work', () {
      final physio = {for (final h in _known([]).items) h.id};
      final dentist = {for (final h in _known([], dentist: true).items) h.id};
      expect(physio, containsAll(['metal', 'thinners', 'lungs']));
      expect(physio, isNot(contains('heart-valve')));
      expect(physio, isNot(contains('kidney')));
      expect(dentist, containsAll(['heart-valve', 'thinners']));
      expect(dentist, isNot(contains('metal')));
      expect(dentist, isNot(contains('lungs')));
    });

    test('every question a physio is asked changes some treatment', () {
      final used = {for (final r in kSafetyRules) r.cause};
      for (final h in _known([]).items) {
        expect(used, contains(h.id));
      }
    });

    test('an answer to the physio counts for the dentist, and back', () {
      final physio = _rec(RecKind.physioHealth, {
        'answers': {'thinners': 'present', 'bleeding': 'absent'},
      });
      final d = _known([physio], dentist: true);
      expect(d.answer('thinners'), _yes);
      expect(d.answer('bleeding'), _no);
      expect(d.started, isFalse);

      final dentist = _rec(RecKind.dentalHealth, {
        'answers': {'pacemaker': 'present', 'steroids': 'present'},
      });
      final p = _known([dentist]);
      expect(p.answer('pacemaker'), _yes);
      expect(p.answer('steroids'), _yes);
      expect(treatmentSafety(p, 'tens', null).level, SafetyLevel.avoid);
    });

    test('a tick on the dentist form counts, a blank does not', () {
      final h = _known([
        _rec(RecKind.omHistory, {
          'systemic': ['Epilepsy', 'Hypertension'],
        }),
      ]);
      expect(h.answer('epilepsy'), _yes);
      expect(h.answer('diabetes'), _never);
      // There it is any high blood pressure, here an uncontrolled one.
      expect(h.answer('bp'), _never);
    });

    test('the newest answer counts', () {
      final old = _rec(RecKind.physioHealth, {
        'answers': {'thinners': 'absent'},
      }, 30);
      final now = _rec(RecKind.dentalHealth, {
        'answers': {'thinners': 'present'},
      }, 1);
      expect(_known([old, now]).answer('thinners'), _yes);
      final after = _rec(RecKind.physioHealth, {
        'answers': {'thinners': 'absent'},
      }, 0);
      expect(_known([now, after]).answer('thinners'), _no);
    });

    test('an old pregnancy is asked about again', () {
      DentalRecord at(int ago) => _rec(RecKind.omHistory, {
        'systemic': ['Pregnancy'],
      }, ago);
      expect(_known([at(30)]).answer('pregnant'), _yes);
      expect(_known([at(400)]).answer('pregnant'), _never);
    });

    test('allergies from everyone; "None" never hides one', () {
      final none = _rec(RecKind.physioHealth, {'noAllergies': true});
      final dental = _rec(RecKind.omHistory, {
        'allergies': [
          {'to': 'Penicillin', 'reaction': 'rash'},
        ],
      });
      expect(_known([]).allergyText, isNull);
      expect(_known([none]).allergyText, 'None');
      expect(_known([none, dental]).allergyText, 'Penicillin (rash)');
      expect(_known([_form({}, allergies: 'no')]).allergyText, 'None');
      expect(
        _known([none, _form({}, allergies: 'Latex')]).allergyText,
        'Latex',
      );
    });
  });

  group('what the patient sent', () {
    test('a tick counts at once, a blank only after it was checked', () {
      final h = _known([
        _form({'pacemaker': true, 'epilepsy': false}),
      ]);
      expect(h.toReview, isTrue);
      expect(h.answer('pacemaker'), _yes);
      expect(h.answer('epilepsy'), _never);
      expect(h.medicines, 'Ecosprin 75');
    });

    test('comes in once, beside the exercises they marked', () async {
      final repo = _Repo(), server = _Server();
      final sync = HomeReportSync(repo: repo, clinicId: 'c', client: server);
      server.patient = {
        'patientId': _p.id,
        'stopAt': 7,
        'days': <String, dynamic>{},
        'health': {
          'at': _now.millisecondsSinceEpoch,
          'answers': {'pacemaker': true, 'bp': false},
          'medicines': '',
          'allergies': 'Latex',
        },
      };
      expect(await sync.pull(), 1);
      expect(await sync.pull(), 0);
      // No exercises marked, so no exercise report is made up.
      expect(repo.one(RecKind.physioHomeReport), isNull);
      final f = HealthForm(repo.one(RecKind.healthForm)!);
      expect(f.answers, {'pacemaker': _yes, 'bp': _no});
      expect(f.at, _now);
      expect(f.waiting, isFalse);
    });
  });

  test('bladder and saddle questions are for the back, neck and legs', () {
    Set<String> ask(List<String> at) => {
      for (final f in physioFlagsFor([for (final a in at) BodyPlace.parse(a)!]))
        f.id,
    };
    for (final at in [
      <String>[],
      ['lowback'],
      ['neck'],
      ['knee|R'],
      ['hand|L', 'hip|L'],
    ]) {
      expect(ask(at), contains('saddle-anaesthesia'), reason: '$at');
      expect(ask(at).length, kPhysioFlags.length);
    }
    final hand = ask(['hand|L', 'shoulder|L']);
    expect(hand, isNot(contains('saddle-anaesthesia')));
    expect(hand, isNot(contains('bladder-bowel')));
    expect(hand, containsAll(['trauma', 'progressive-weakness']));
  });

  group('a dental procedure asks its own questions', () {
    test('by name', () {
      expect(questionsFor('Extraction'), contains('thinners'));
      expect(questionsFor('Scaling and polishing'), {'heart-valve'});
      expect(questionsFor('Oral prophylaxis'), {'heart-valve'});
      expect(
        questionsFor('Surgical extraction of 38'),
        contains('bone-medicine'),
      );
      expect(questionsFor('Dental implant'), contains('bone-medicine'));
      expect(questionsFor('Implant crown'), isNot(contains('thinners')));
      expect(
        questionsFor('Root canal treatment'),
        contains('numbing-reaction'),
      );
      expect(questionsFor('Pulpectomy'), isNot(contains('thinners')));
      expect(questionsFor('Composite filling'), isNot(contains('thinners')));
      expect(questionsFor('Full mouth SRP'), contains('thinners'));
      expect(questionsFor('OPG'), {'pregnant'});
      for (final none in [
        '',
        'Consultation',
        'Implant review',
        'Review of extraction',
        'Teeth whitening',
        'Metal braces',
        'Complete denture',
        'Crown removal',
        'Something else',
      ]) {
        expect(questionsFor(none), isEmpty, reason: none);
      }
      expect(
        questionsFor('Extraction, crown (estimated ₹4500)'),
        contains('thinners'),
      );
    });

    test('every id is a question a dentist is asked', () {
      final ids = {
        for (final h in kHealthItems)
          if (h.isFor(dentist: true)) h.id,
      };
      for (final p in ['Extraction', 'Scaling', 'Root canal', 'X-ray', 'SRP']) {
        expect(ids.containsAll(questionsFor(p)), isTrue, reason: p);
      }
    });
  });

  group('on screen', () {
    late _Repo repo;

    Future<void> open(
      WidgetTester t,
      Widget Function(BuildContext, WidgetRef) child,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(411, 913);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dentalDoctorIdProvider.overrideWithValue('d'),
            dentalRecordsRepoProvider.overrideWithValue(repo),
            featureOnProvider.overrideWith((_, _) => true),
            clinicCanProvider.overrideWith((_, _) => true),
          ],
          child: MaterialApp(
            theme: CruTheme.day(),
            home: Scaffold(
              body: Consumer(builder: (c, ref, _) => child(c, ref)),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Widget opener(Future<Object?> Function() go) => Center(
      child: TextButton(onPressed: go, child: const Text('open')),
    );

    Future<void> tap(WidgetTester t, String s) async {
      await t.tap(find.text(s).last);
      await t.pumpAndSettle();
    }

    HealthCheck now({bool dentist = false}) => HealthCheck.of(
      _p,
      (k) => repo.rows.values.where((r) => r.kind == k),
      dentist: dentist,
    );

    setUp(() => repo = _Repo());

    testWidgets('"No problems" is one tap and no made-up answers', (t) async {
      await open(t, (c, ref) => opener(() => showHealthCheck(c, ref, _p)));
      await tap(t, 'open');
      expect(find.text('Any health problems?'), findsOneWidget);
      await tap(t, 'No problems');
      expect(find.text('Any health problems?'), findsNothing);
      final h = now();
      expect(h.started, isTrue);
      expect(h.problems, 'no');
      expect(h.answer('pacemaker'), _never);
      expect(treatmentSafety(h, 'tens', null).level, SafetyLevel.unknown);
    });

    testWidgets('"Yes" opens the list', (t) async {
      await open(t, (c, ref) => opener(() => showHealthCheck(c, ref, _p)));
      await tap(t, 'open');
      await tap(t, 'Yes, go through the list');
      expect(find.text('Heart and circulation'), findsOneWidget);
      await tap(t, 'Heart disease');
      await tap(t, 'Nothing else');
      await tap(t, 'Save now');
      expect(now().answer('heart'), _yes);
      expect(now().answer('clot'), _no);
      expect(now().answer('lungs'), _never);
    });

    testWidgets('a treatment asks only what it needs, once', (t) async {
      final need = {
        for (final h in treatmentSafety(
          now(),
          'tens',
          BodyPlace.parse('knee|R'),
        ).unasked)
          h.id,
      };
      expect(need.length, lessThan(20));
      await open(
        t,
        (c, ref) =>
            opener(() => askHealthFor(c, ref, _p, about: 'TENS', ids: need)),
      );
      await tap(t, 'open');
      expect(find.text('Before TENS'), findsOneWidget);
      expect(find.text('Osteoporosis'), findsNothing);
      await tap(t, 'Pacemaker or other electrical implant');
      await tap(t, 'Nothing else');
      final h = now(),
          s = treatmentSafety(h, 'tens', BodyPlace.parse('knee|R'));
      expect(s.level, SafetyLevel.avoid);
      expect(s.unasked, isEmpty);
      // The check itself was not gone through.
      expect(h.started, isFalse);
      expect(h.answer('osteoporosis'), _never);
    });

    testWidgets('what the patient sent is confirmed with one tap', (t) async {
      final f = _form({
        'pacemaker': true,
        'epilepsy': false,
      }, allergies: 'Latex');
      repo.rows[f.id] = f;
      await open(t, (c, ref) => opener(() => showHealthCheck(c, ref, _p)));
      await tap(t, 'open');
      expect(find.text('${_p.firstName} filled this in'), findsOneWidget);
      expect(
        find.text('Pacemaker or other electrical implant'),
        findsOneWidget,
      );
      await tap(t, 'Looks right');
      final h = now();
      expect(h.toReview, isFalse);
      expect(h.answer('epilepsy'), _no);
      expect(h.answer('pacemaker'), _yes);
      expect(h.record!.str('allergies'), 'Latex');
      expect(h.allergyText, 'Latex');
      // The dentist still checks their own part.
      expect(now(dentist: true).toReview, isTrue);
    });

    testWidgets('an extraction asks a dentist, without a physio record', (
      t,
    ) async {
      final physio = _rec(RecKind.physioHealth, {
        'answers': {'diabetes': 'present'},
      });
      repo.rows[physio.id] = physio;
      await open(
        t,
        (c, ref) => Column(
          children: [
            ProcedureHealth(patient: _p, procedure: 'Extraction'),
            ProcedureHealth(patient: _p, procedure: 'Teeth whitening'),
          ],
        ),
      );
      expect(find.text('Has diabetes'), findsOneWidget);
      await tap(t, 'Ask');
      expect(find.text('Before extraction'), findsOneWidget);
      expect(find.text('Diabetes'), findsNothing);
      await tap(t, 'Long-term steroids');
      await tap(t, 'Nothing else');
      expect(find.text('Has diabetes, long-term steroids'), findsOneWidget);
      expect(find.text('Ask'), findsNothing);
      expect(repo.one(RecKind.dentalHealth), isNotNull);
      expect(repo.one(RecKind.physioScreening), isNull);
      expect(now().answer('steroids'), _yes);
    });
  });
}
