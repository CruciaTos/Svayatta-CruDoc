import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_editor_screen.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/tooth_findings.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';

RadAiFinding mark(
  String id,
  RadAiKind kind,
  String tooth, {
  String depth = '',
  String grade = '',
  String shape = '',
}) => RadAiFinding(
  id: id,
  kind: kind,
  label: '',
  confidence: 1,
  tooth: tooth,
  status: 'accepted',
  decayDepth: depth,
  boneGrade: grade,
  boneShape: shape,
);

RadStudy study(
  String id, {
  String patient = 'p',
  RadModality modality = RadModality.iopa,
  DateTime? at,
  List<RadAiFinding> hand = const [],
  Map<String, List<RadAnnotation>> annotations = const {},
  Map<String, double> calibration = const {},
  List<Map<String, dynamic>> reads = const [],
}) => RadStudy(
  id: id,
  patientId: patient,
  patientName: 'x',
  modality: modality,
  studyDate: at ?? DateTime(2026, 12, 2, 10, 30),
  receivedAt: at ?? DateTime(2026, 12, 2, 10, 30),
  createdAt: DateTime(2026, 12, 2),
  updatedAt: DateTime(2026, 12, 2),
  annotations: annotations,
  calibration: calibration,
  aiReads: reads,
  extras: {
    if (hand.isNotEmpty)
      kHandMarksKey: [
        for (final f in hand) {...f.toJson(), 'imageId': 'i'},
      ],
  },
);

// CEJ at 0, root tip 100 px down, bone [down] px down.
RadAnnotation level(String id, double down, {String tooth = '36'}) =>
    RadAnnotation(
      id: id,
      kind: RadAnnoKind.boneLevel,
      text: tooth,
      points: [const RadPoint(0, 0), RadPoint(0, down), const RadPoint(0, 100)],
    );

class _Repo implements RadiologyRepository {
  _Repo(this.all, [this.report]);

  final List<RadStudy> all;
  RadReport? report;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => [...all];
  @override
  Future<RadStudy?> study(String id) async =>
      all.where((s) => s.id == id).firstOrNull;
  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async {}
  @override
  Future<List<RadReport>> reports(String doctorId) async => [?report];
  @override
  Future<void> saveReport(String doctorId, RadReport r) async => report = r;
  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];
  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];
  @override
  Future<RadSettings> settings(String doctorId) async => const RadSettings();
  @override
  Future<void> addAudit(String doctorId, RadAuditEvent e) async {}
  @override
  Future<bool?> isSynced(String id) async => true;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

Widget _app(
  _Repo repo,
  Widget home, {
  Stream<int>? changes,
  ClinicAccess? access,
}) => ProviderScope(
  overrides: [
    clinicAccessProvider.overrideWith(
      (_) => Stream.value(access ?? ClinicAccess.owner('d')),
    ),
    radiologyRepositoryProvider.overrideWithValue(repo),
    radDoctorIdProvider.overrideWithValue('d'),
    radDocsVersionProvider.overrideWith((_) => changes ?? Stream.value(1)),
    radReferrersProvider.overrideWith((_) async => const []),
    doctorProfileProvider.overrideWith((_) => Stream.value(null)),
    doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
    toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
  ],
  child: MaterialApp(theme: CruTheme.day(), home: home),
);

RadReport _report({
  Map<String, String> teeth = const {},
  List<RadIncludedXray> included = const [],
  List<String> measurements = const [],
  List<RadSignedRow>? signedRows,
  RadReportStatus status = RadReportStatus.draft,
  String impression = '',
  DateTime? updated,
}) => RadReport(
  id: 'r',
  studyId: 'm',
  patientId: 'p',
  sections: const [RadReportSection(title: 'Findings')],
  toothFindings: teeth,
  included: included,
  measurementIds: measurements,
  signedRows: signedRows,
  status: status,
  impression: impression,
  createdAt: DateTime(2026, 12, 2),
  updatedAt: updated ?? DateTime(2026, 12, 2),
);

Future<void> _open(WidgetTester t, Widget app) async {
  SharedPreferences.setMockInitialValues({});
  t.view
    ..physicalSize = const Size(1600, 2400)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(app);
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 9));
}

final _impressionField = find.widgetWithText(
  TextField,
  'The answer to the clinical question, in a sentence or two',
);

void main() {
  test('a detail taken back is gone, and an unknown kind keeps its name', () {
    final s = study(
      's',
      hand: [mark('a', RadAiKind.boneLoss, '36', grade: 'severe')],
    );
    final cleared = radChangeFinding(s, 'a', (f) => f.copyWith(boneGrade: ''));
    expect(radReportText(cleared).teeth['36'], 'Bone loss');

    final newer = study(
      's',
      reads: [
        {
          'imageId': 'i',
          'findings': [
            {'id': 'f', 'kind': 'cyst', 'status': 'pending'},
          ],
        },
      ],
    );
    final accepted = radChangeFinding(
      newer,
      'f',
      (f) => f.copyWith(status: 'accepted'),
    );
    expect(
      (accepted.aiReads.single['findings'] as List).single['kind'],
      'cyst',
    );
  });

  test('an accepted AI guess of mm never reaches the gum chart', () {
    final s = study(
      's',
      calibration: {'i': 0.1},
      reads: [
        {
          'imageId': 'i',
          'findings': [
            {
              'id': 'f',
              'kind': 'boneLoss',
              'tooth': '36',
              'boneLossMm': 5,
              'status': 'accepted',
            },
          ],
        },
      ],
    );
    expect(radBoneLevels([s]), isEmpty);
  });

  test('treatment only advised or planned is not read as done', () {
    for (final said in [
      'Tender, needs RCT',
      'Root canal advised',
      'Crown advised',
      'Implant planned',
    ]) {
      expect(radStateOfText(said), ToothState.needsCare, reason: said);
      final words = radPatientWords(_report(teeth: {'36': said}))['36']!;
      expect(words, isNot(contains('has had')), reason: said);
      expect(words, isNot(contains('crown (cap)')), reason: said);
      expect(words, isNot(contains('implant is here')), reason: said);
    }
    expect(radStateOfText('Root canal treated'), ToothState.treated);
    expect(
      radStateOfText('Root canal treated; dark area at the root tip'),
      ToothState.needsCare,
    );
    expect(RadAiKind.inText('Short root filling'), [
      RadAiKind.shortRootFilling,
    ]);
    expect(radDetailPlain('Bone loss, grade: mild; Bone loss, grade: severe'), [
      RadBoneGrade.severe.plain,
    ]);
  });

  test('a line follows its finding, and the dentist\'s words stay', () {
    RadStudy with_(List<RadAiFinding> hand) => study('m', hand: hand);
    ({
      Map<String, String> teeth,
      List<String> bodies,
      Map<String, RadWritten> w,
    })
    run(
      RadStudy s,
      Map<String, String> teeth,
      Map<String, RadWritten> written, [
      List<String> bodies = const [''],
    ]) {
      final u = radUpdateReport(
        [(study: s, label: '')],
        teeth: teeth,
        bodies: bodies,
        written: written,
      );
      return (
        teeth: u.teeth,
        bodies: [
          [u.bodies.first, ...u.general].where((e) => e.isNotEmpty).join('\n'),
        ],
        w: u.written,
      );
    }

    final first = run(
      with_([
        mark('a', RadAiKind.caries, '36'),
        mark('c', RadAiKind.calculus, ''),
      ]),
      {'36': 'Watch it'},
      {},
    );
    expect(first.teeth, {'36': 'Watch it; Caries'});
    expect(first.bodies, ['Calculus']);

    // Moved to another tooth, and the other one removed.
    final moved = run(
      with_([mark('a', RadAiKind.caries, '37')]),
      first.teeth,
      first.w,
      first.bodies,
    );
    expect(moved.teeth, {'36': 'Watch it', '37': 'Caries'});
    expect(moved.bodies, ['']);

    // A line the dentist added to is not touched, nor written again.
    final edited = {'37': 'Caries, tender'};
    final same = run(
      with_([mark('a', RadAiKind.caries, '37')]),
      edited,
      moved.w,
    );
    expect(same.teeth, edited);
    final gone = run(with_([]), edited, moved.w);
    expect(gone.teeth, edited);
    expect(gone.w, isEmpty);

    // A bone level measured again replaces its own line.
    RadStudy bone(double down) => study(
      'm',
      annotations: {
        'i': [level('b', down)],
      },
    );
    final one = run(bone(32), {}, {});
    final two = run(bone(41), one.teeth, one.w);
    expect(two.teeth['36'], 'Bone loss, 41% of the root');

    final saved = _report().copyWith(written: two.w, signedByUid: 'u');
    final back = RadReport.fromJson(saved.toJson());
    expect(back.written, two.w);
    expect(back.signedByUid, 'u');
    expect(back.signedRows, isNull);
  });

  test('taking an X-ray out keeps the words the dentist added', () {
    expect(
      radWithoutXray({'36': 'Caries (from IOPA), Retained root'}, 'IOPA'),
      {'36': 'Retained root'},
    );
    expect(
      radWithoutXray(
        {'36': 'Tender, Caries (from IOPA), needs RCT'},
        'IOPA',
        wrote: ['Caries (from IOPA)'],
      ),
      {'36': 'Tender, needs RCT'},
    );
    expect(
      radWithoutXrayLines('Calculus (from IOPA), scaling advised', 'IOPA'),
      'scaling advised',
    );
  });

  testWidgets('on Windows the report can go to another screen', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    ScreenWindows.supported = true;
    try {
      await _open(
        t,
        _app(_Repo([study('m')]), const RadReportEditorScreen(studyId: 'm')),
      );
      expect(find.bySemanticsLabel('Open on another screen'), findsOneWidget);
      await _close(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      ScreenWindows.supported = false;
    }
  });

  testWidgets('the open tooth box follows a change made under it', (t) async {
    var findings = {'36': 'Restored'};
    late StateSetter rebuild;
    await _open(
      t,
      _app(
        _Repo([]),
        Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (_, set) {
                rebuild = set;
                return RadToothFindings(
                  findings: findings,
                  onChanged: (m) => set(() => findings = m),
                  readOnly: false,
                  childDefault: false,
                  phrases: const [],
                );
              },
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Restored').last);
    await t.pump(const Duration(milliseconds: 300));
    rebuild(() => findings = {'36': 'Restored; Periapical lesion'});
    await t.pump();
    await t.tap(find.text('Calculus'));
    await t.pump();
    expect(findings['36'], 'Restored; Periapical lesion, Calculus');
    await _close(t);
  });

  testWidgets('an X-ray moved to another patient is not printed', (t) async {
    final main = study('m', modality: RadModality.opg);
    final moved = study(
      'x',
      patient: 'someone else',
      annotations: {
        'i': [level('b', 40)],
      },
    );
    final report = _report(
      included: [(studyId: 'x', label: 'IOPA')],
      measurements: ['b'],
    );
    late WidgetRef ref;
    await _open(
      t,
      _app(
        _Repo([main, moved], report),
        Consumer(
          builder: (_, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    final data = await radCollectPdf(ref, main, report, closeUps: false);
    expect(data.measurements, isEmpty);
    expect(data.included, ['IOPA']);
    // A signed report prints what was signed.
    final signed = await radCollectPdf(
      ref,
      main,
      _report(
        status: RadReportStatus.finalised,
        signedRows: [(label: 'Bone level, tooth 36', value: '32%')],
      ),
      closeUps: false,
    );
    expect(signed.measurements.single.value, '32%');

    await t.pumpWidget(const SizedBox());
    await _open(
      t,
      _app(
        _Repo([main, moved], report),
        const RadReportEditorScreen(studyId: 'm'),
      ),
    );
    expect(
      find.text('This X-ray now belongs to another patient'),
      findsOneWidget,
    );
    expect(find.textContaining('(from IOPA)'), findsNothing);
    await _close(t);
  });

  testWidgets('a newer copy is loaded, never written over', (t) async {
    final changes = StreamController<int>();
    addTearDown(changes.close);
    final repo = _Repo([study('m', modality: RadModality.opg)], _report());
    changes.add(1);
    await _open(
      t,
      _app(
        repo,
        const RadReportEditorScreen(studyId: 'm'),
        changes: changes.stream,
      ),
    );
    Future<void> elsewhere(int n, RadReport r) async {
      repo.report = r;
      changes.add(n);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    // Nothing typed here: the whole newer report is shown.
    await elsewhere(
      2,
      _report(teeth: {'36': 'Caries'}, updated: DateTime(2030)),
    );
    expect(find.text('Caries'), findsWidgets);
    await t.enterText(_impressionField, 'Mine');
    await t.pump(const Duration(seconds: 2));
    expect(repo.report!.toothFindings, {'36': 'Caries'});
    expect(repo.report!.impression, 'Mine');

    // Typing here while it is signed elsewhere: nothing is saved over it.
    await t.enterText(_impressionField, 'Mine, more');
    await elsewhere(
      3,
      _report(
        status: RadReportStatus.finalised,
        impression: 'Signed words',
        updated: DateTime(2031),
      ),
    );
    await t.pump(const Duration(seconds: 3));
    expect(repo.report!.status, RadReportStatus.finalised);
    expect(repo.report!.impression, 'Signed words');
    expect(find.textContaining('Signed on another device'), findsWidgets);
    await _close(t);
    expect(repo.report!.impression, 'Signed words');
  });

  testWidgets('who may only view cannot change or sign', (t) async {
    final repo = _Repo([study('m', modality: RadModality.opg)], _report());
    await _open(
      t,
      _app(
        repo,
        const RadReportEditorScreen(studyId: 'm'),
        access: const ClinicAccess(
          clinicId: 'c',
          uid: 'n',
          roleId: 'assistant',
          roleName: 'Assistant',
          kind: MemberKind.staff,
          perms: {ClinicPermission.clinicalView},
        ),
      ),
    );
    expect(find.text('Sign & finalise'), findsNothing);
    expect(
      find.text('You can look at this report, but not change it.'),
      findsOneWidget,
    );
    await _close(t);
  });

  test('the area filter needs two areas and never empties the list', () {
    final both = radToothMarks(
      study(
        's',
        hand: [
          mark('a', RadAiKind.caries, '36'),
          mark('b', RadAiKind.boneLoss, '46'),
        ],
      ),
    );
    expect(radInArea(both, RadArea.perio).map((m) => m.id), ['b']);
    expect(radInArea(both, RadArea.endo), both, reason: 'nothing there');
    expect(radActiveArea(both.take(1), RadArea.restorative), isNull);
  });

  test('a new or moved finding outside the area is noticed', () {
    final before = study('s', hand: [mark('a', RadAiKind.caries, '36')]);
    final added = study(
      's',
      hand: [
        mark('a', RadAiKind.caries, '36'),
        mark('b', RadAiKind.boneLoss, '46'),
      ],
    );
    final moved = study('s', hand: [mark('a', RadAiKind.periapical, '36')]);
    expect(radHidesNew(before, added, RadArea.restorative), isTrue);
    expect(radHidesNew(before, added, RadArea.perio), isFalse);
    expect(radHidesNew(before, moved, RadArea.restorative), isTrue);
    expect(radHidesNew(before, before, RadArea.perio), isFalse);
  });

  test('details are optional, kept when unknown, and reach the words', () {
    final old = RadAiFinding.fromJson({'id': 'a', 'kind': 'caries'});
    expect(old.decayDepth, '');
    expect(old.toJson().containsKey('decayDepth'), isFalse);
    final newer = RadAiFinding.fromJson({
      'id': 'a',
      'kind': 'caries',
      'decayDepth': 'cementum',
    });
    expect(newer.toJson()['decayDepth'], 'cementum');

    final s = study(
      's',
      hand: [
        mark('a', RadAiKind.caries, '36', depth: 'nearPulp'),
        mark('b', RadAiKind.boneLoss, '46', grade: 'severe', shape: 'vertical'),
      ],
    );
    final text = radReportText(s).teeth;
    expect(text['36'], 'Caries, depth: near the pulp');
    expect(text['46'], 'Bone loss, grade: severe, shape: vertical');
    final plain = radPatientWords(
      RadReport(
        id: 'r',
        studyId: 's',
        patientId: 'p',
        toothFindings: text,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(plain['36'], contains('close to the nerve'));
    expect(plain['46'], contains('A lot of bone is lost.'));
    expect(plain['46'], contains('more on one side'));
  });

  test('a detail picked later rewrites the line, not a second one', () {
    final s = study(
      's',
      hand: [mark('a', RadAiKind.caries, '36', depth: 'dentin')],
    );
    expect(
      radReportText(s, into: {'36': 'Caries; watch it'}).teeth['36'],
      'Caries, depth: dentin; watch it',
    );
  });

  test('only the same patient, same day, dental X-rays are one visit', () {
    final main = study('m', modality: RadModality.opg);
    final found = radSameVisit(main, [
      main,
      study('ok'),
      study('other-patient', patient: 'q'),
      study('next-day', at: DateTime(2026, 12, 3)),
      study('cbct', modality: RadModality.cbct),
    ]);
    expect(found.map((s) => s.id), ['ok']);
    expect(
      radSameVisit(study('m', patient: ''), [study('a', patient: '')]),
      isEmpty,
    );
  });

  test('two X-rays that differ are both kept, and one can be taken out', () {
    final main = study(
      'm',
      modality: RadModality.opg,
      hand: [mark('a', RadAiKind.caries, '36')],
    );
    final one = study(
      'one',
      at: DateTime(2026, 12, 2, 10),
      hand: [
        mark('b', RadAiKind.periapical, '36'),
        mark('c', RadAiKind.calculus, ''),
      ],
    );
    final two = study('two', hand: [mark('d', RadAiKind.caries, '36')]);
    final a = radXrayLabel(one, [main, one, two]);
    final b = radXrayLabel(two, [main, one, two], taken: {a});
    expect([a, b], ['IOPA 1', 'IOPA 2']);

    var teeth = radReportText(main).teeth;
    final first = radIncludeXray(one, a, teeth);
    expect(first.general, ['Calculus (from IOPA 1)']);
    teeth = radIncludeXray(two, b, first.teeth).teeth;
    expect(
      teeth['36'],
      'Caries; Periapical lesion (from IOPA 1); Caries (from IOPA 2)',
    );
    // Run again: nothing twice. This study's own finding is not swallowed.
    expect(radIncludeXray(two, b, teeth).teeth, teeth);
    expect(radReportText(main, into: teeth).teeth, teeth);
    expect(
      radReportText(main, into: {'36': 'Caries (from IOPA 2)'}).teeth['36'],
      'Caries (from IOPA 2); Caries',
    );

    expect(radWithoutXray(teeth, a)['36'], 'Caries; Caries (from IOPA 2)');
    expect(radWithoutXray(first.teeth, a)['36'], 'Caries');
    expect(radWithoutXrayLines('Kept\nCalculus (from IOPA 1)', a), 'Kept');
  });

  test('an old report opens; included X-rays round-trip', () {
    final old = RadReport.fromJson({'id': 'r', 'studyId': 's'});
    expect(old.included, isEmpty);
    expect(old.toJson().containsKey('included'), isFalse);
    final r = old.copyWith(included: [(studyId: 'x', label: 'IOPA')]);
    expect(RadReport.fromJson(r.toJson()).included, r.included);
  });

  test('gum chart bone levels: newest scaled X-ray, confirmed only', () {
    final older = study(
      'old',
      at: DateTime(2026, 1, 1),
      annotations: {
        'i': [level('a', 50), level('z', 30, tooth: '46')],
      },
      calibration: {'i': 0.1},
    );
    final newest = study(
      'new',
      annotations: {
        'i': [level('b', 8), level('c', 30)],
      },
      calibration: {'i': 0.1},
    );
    final photo = study(
      'ph',
      modality: RadModality.photo,
      at: DateTime(2027),
      annotations: {
        'i': [level('p', 70)],
      },
      calibration: {'i': 0.1},
    );
    final unscaled = study(
      'px',
      at: DateTime(2027),
      annotations: {
        'i': [level('d', 60)],
      },
    );
    final waiting = study(
      'ai',
      at: DateTime(2027),
      reads: [
        {
          'imageId': 'i',
          'findings': [
            {
              'id': 'f',
              'kind': 'boneLoss',
              'tooth': '36',
              'boneLossMm': 9,
              'status': 'pending',
            },
          ],
        },
      ],
    );
    final out = radBoneLevels([older, newest, photo, unscaled, waiting]);
    expect(out['36']!.date, newest.studyDate);
    // Two on one X-ray, both kept; a normal level still counts.
    expect(out['36']!.mm.map((v) => v.toStringAsFixed(1)), ['3.0', '0.8']);
    expect(out['46']!.date, older.studyDate);
  });

  test('every kind has one area, and FMX keeps its own label beside IOPA', () {
    for (final k in RadAiKind.values) {
      expect(RadArea.values, contains(k.area));
    }
    final iopa = study('i');
    final fmx = study('f').copyWith(extras: const {'fmx': <String, dynamic>{}});
    expect(radXrayLabel(fmx, [iopa, fmx]), 'Full mouth');
    expect(radXrayLabel(iopa, [iopa, fmx]), 'IOPA');
  });
}
