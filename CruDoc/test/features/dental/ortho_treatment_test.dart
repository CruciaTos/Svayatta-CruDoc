import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/data/seed/dental_catalog_seed.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_dialogs.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

final _now = DateTime(2026, 1, 5, 10);

TreatmentPlanLineItemModel _item(
  String id,
  String name, {
  List<String> teeth = const [],
  String status = 'proposed',
  bool deleted = false,
}) => TreatmentPlanLineItemModel(
  id: id,
  doctorId: 'd',
  patientId: 'p',
  treatmentPlanId: 'plan',
  procedureName: name,
  toothNumbers: teeth,
  status: status,
  isDeleted: deleted,
  createdAt: _now,
  updatedAt: _now,
);

ToothChartEntryModel _row(String id, String tooth, String treatment) =>
    ToothChartEntryModel(
      id: id,
      doctorId: 'd',
      patientId: 'p',
      toothNumber: tooth,
      treatment: treatment,
      notes: '',
      recordedAt: _now,
      createdAt: _now,
      updatedAt: _now,
    );

List<Map<String, dynamic>> _treatments(Map<String, dynamic> s) =>
    (s['treatments'] as List).cast<Map<String, dynamic>>();

class _Repo implements DentalRepository {
  final saved = <TreatmentPlanLineItemModel>[];

  @override
  Future<List<DentalProcedureCatalogModel>> getProcedureCatalog(
    String doctorId, {
    bool includeArchived = false,
  }) async => [];

  @override
  Future<List<TreatmentPlanLineItemModel>> getTreatmentPlanLineItems(
    String patientId, {
    String? treatmentPlanId,
  }) async => saved;

  @override
  Future<void> saveTreatmentPlanLineItem(TreatmentPlanLineItemModel i) async =>
      saved.add(i);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  ToothTreatment? of(String name, [String code = '']) =>
      DentalChart.treatmentForProcedure(code, name);

  test('procedure names map to braces and aligners', () {
    for (final n in [
      'Braces',
      'Braces (Upper & Lower)',
      'Ceramic braces',
      'Fixed orthodontic appliance',
      'Orthodontic treatment',
    ]) {
      expect(of(n), ToothTreatment.braces, reason: n);
    }
    for (final n in [
      'Clear Aligners (Upper & Lower)',
      'Invisalign',
      'Aligner therapy',
    ]) {
      expect(of(n), ToothTreatment.aligners, reason: n);
    }
    expect(of('Ortho', 'BRACES'), ToothTreatment.braces);
    expect(of('Ortho', 'ALIGNERS'), ToothTreatment.aligners);
  });

  test('a visit about braces or aligners is not the treatment', () {
    for (final n in [
      'Braces adjustment',
      'Braces tightening',
      'Wire activation - braces',
      'Braces removal',
      'Remove braces',
      'Debonding braces',
      'Rebond braces bracket',
      'Braces repair',
      'Braces emergency',
      'Orthodontic consultation for braces',
      'Braces review',
      'Braces check-up',
      'Retainer after braces',
      'Aligner refinement',
      'Aligner impression',
      'Aligner scan',
      'Aligner delivery',
      'Braces follow-up',
      'Braces wire change',
    ]) {
      expect(of(n), isNull, reason: n);
    }
    expect(of('Braces adjustment', 'BRACES_ADJ'), isNull);
    expect(of('Knee brace'), isNull);
  });

  test('other mappings are unchanged', () {
    expect(of('Root canal treatment'), ToothTreatment.rct);
    expect(of('Tooth Extraction'), ToothTreatment.extraction);
    expect(of('Dental implant'), ToothTreatment.implant);
    expect(of('Bridge repair'), ToothTreatment.bridge);
    expect(of('Crown removal'), ToothTreatment.crown);
    expect(of('Composite filling'), ToothTreatment.filling);
    expect(of('Scaling & Polishing (Full Mouth)'), ToothTreatment.scaling);
    expect(of('Consultation'), isNull);
  });

  test('the jaw is read from and written into the name', () {
    const jaw = DentalChart.orthoJawIn;
    expect(jaw('Braces'), isNull);
    expect(jaw('Braces (Ceramic)'), isNull);
    expect(jaw('Upper braces'), OrthoJaw.upper);
    expect(jaw('Mandibular braces'), OrthoJaw.lower);
    expect(jaw('Braces, upper and lower'), OrthoJaw.both);
    expect(jaw('Braces both arches'), OrthoJaw.both);
    expect(jaw('Aligners full mouth'), OrthoJaw.both);
    expect(jaw('Braces (Upper & Lower)'), OrthoJaw.both);

    var name = 'Braces (Ceramic)';
    for (final j in [
      OrthoJaw.upper,
      OrthoJaw.both,
      OrthoJaw.lower,
      OrthoJaw.upper,
    ]) {
      name = DentalChart.withOrthoJaw(name, j);
      expect(jaw(name), j);
    }
    expect(name, 'Braces (Ceramic) (Upper)');
    expect(
      DentalChart.withOrthoJaw('Ceramic braces', OrthoJaw.both),
      'Ceramic braces (Upper & Lower)',
    );
    // Words that named another jaw go, so the bill never contradicts itself.
    for (final (from, to) in [
      ('Upper braces', 'Braces (Lower)'),
      ('Braces, upper and lower', 'Braces (Lower)'),
      ('Metal braces - upper arch', 'Metal braces (Lower)'),
      ('Both jaws ceramic braces', 'Ceramic braces (Lower)'),
      ('Full mouth aligners', 'Aligners (Lower)'),
      ('Clear Aligners (Upper & Lower)', 'Clear Aligners (Lower)'),
    ]) {
      expect(DentalChart.withOrthoJaw(from, OrthoJaw.lower), to);
    }
  });

  test('the kind of braces is read from and written into the name', () {
    const kind = DentalChart.bracesKindIn;
    for (final n in [
      'Ceramic braces',
      'Porcelain braces',
      'Sapphire braces',
      'Clear braces',
      'Tooth-coloured braces',
      'Braces (tooth colored)',
    ]) {
      expect(kind(n), BracesKind.ceramic, reason: n);
    }
    for (final n in [
      'Coloured braces',
      'Colorful braces',
      'Braces with colour ties',
      'Braces, color ties',
    ]) {
      expect(kind(n), BracesKind.coloured, reason: n);
    }
    for (final n in ['Metal braces', 'Stainless steel braces']) {
      expect(kind(n), BracesKind.metal, reason: n);
    }
    expect(kind('Braces (Upper)'), isNull);

    const set = DentalChart.withBracesKind;
    expect(set('Braces (Upper)', BracesKind.ceramic), 'Ceramic Braces (Upper)');
    expect(
      set('Metal braces (Lower)', BracesKind.coloured),
      'Coloured Braces (Lower)',
    );
    expect(
      set('Braces (Ceramic) (Upper)', BracesKind.metal),
      'Metal Braces (Upper)',
    );
    for (final from in [
      'Tooth-coloured braces (Upper)',
      'Braces with colour ties (Upper)',
      'Stainless steel braces (Upper)',
      'Braces (Upper, Ceramic)',
    ]) {
      expect(set(from, BracesKind.metal), 'Metal Braces (Upper)', reason: from);
    }
    expect(
      set('Orthodontic treatment', BracesKind.ceramic),
      'Ceramic Orthodontic treatment',
    );
  });

  test('kind and jaw keep each other through repeated switching', () {
    for (final jawFirst in [true, false]) {
      var name = 'Braces (Upper & Lower)';
      for (final (k, j) in const [
        (BracesKind.ceramic, OrthoJaw.upper),
        (BracesKind.coloured, OrthoJaw.lower),
        (BracesKind.metal, OrthoJaw.both),
        (BracesKind.ceramic, OrthoJaw.lower),
        (BracesKind.coloured, OrthoJaw.upper),
      ]) {
        name = jawFirst
            ? DentalChart.withBracesKind(DentalChart.withOrthoJaw(name, j), k)
            : DentalChart.withOrthoJaw(DentalChart.withBracesKind(name, k), j);
        expect(DentalChart.bracesKindIn(name), k);
        expect(DentalChart.orthoJawIn(name), j);
        expect(of(name), ToothTreatment.braces);
      }
      expect(name, 'Coloured Braces (Upper)');
    }
  });

  test('what comes with the package does not make it a visit', () {
    for (final (n, t) in const [
      ('Braces with retainers', ToothTreatment.braces),
      ('Metal braces incl. retainer', ToothTreatment.braces),
      ('Braces including consultation and review', ToothTreatment.braces),
      ('Braces + retainer', ToothTreatment.braces),
      ('Braces (Upper & Lower) + retainer', ToothTreatment.braces),
      ('Braces (retainer included)', ToothTreatment.braces),
      ('Clear aligners (scan included)', ToothTreatment.aligners),
      ('Aligners & retainer', ToothTreatment.aligners),
      ('Fixed appliance', ToothTreatment.braces),
      ('Fixed appliance therapy', ToothTreatment.braces),
    ]) {
      expect(of(n), t, reason: n);
    }
    for (final n in [
      'Aligner scan',
      'Retainer after braces',
      'Braces adjustment',
      'Braces removal',
      'Braces removal with retainer',
      'Upper & lower braces adjustment',
      'Consultation with braces',
      'Visit with braces adjustment',
      'Fixed appliance removal',
    ]) {
      expect(of(n), isNull, reason: n);
    }
  });

  test('aligner buttons are read from and written into the name', () {
    const has = DentalChart.alignerButtonsIn;
    const set = DentalChart.withAlignerButtons;
    expect(has('Aligners with attachments'), isTrue);
    expect(has('Aligners without attachments'), isFalse);
    expect(
      set('Clear Aligners (Upper)', true),
      'Clear Aligners with buttons (Upper)',
    );
    expect(
      set('Clear Aligners with buttons (Upper)', false),
      'Clear Aligners (Upper)',
    );
    for (final from in [
      'Clear Aligners (Upper & Lower)',
      'Clear aligners with retainer (Upper & Lower)',
      'Clear aligners (scan included) (Upper)',
      'Invisalign',
    ]) {
      var name = from;
      for (final (buttons, j) in const [
        (true, OrthoJaw.upper),
        (true, OrthoJaw.lower),
        (false, OrthoJaw.both),
        (true, OrthoJaw.both),
        (false, OrthoJaw.upper),
      ]) {
        name = DentalChart.withOrthoJaw(set(name, buttons), j);
        name = set(name, buttons);
        expect(has(name), buttons, reason: '$from: $name');
        expect(DentalChart.orthoJawIn(name), j, reason: name);
        expect(of(name), ToothTreatment.aligners, reason: name);
        expect('buttons'.allMatches(name), hasLength(buttons ? 1 : 0));
      }
      // Only the jaw note differs from where it began.
      expect(
        DentalChart.withOrthoJaw(name, OrthoJaw.both),
        DentalChart.withOrthoJaw(from, OrthoJaw.both),
      );
    }
  });

  test('the jaw of teeth, in either numbering', () {
    const jaw = DentalChart.orthoJawOfTeeth;
    expect(jaw(['11', '55']), OrthoJaw.upper);
    expect(jaw(['36', '75']), OrthoJaw.lower);
    expect(jaw(['16', '46']), OrthoJaw.both);
    expect(jaw(['8', 'A'], 'universal'), OrthoJaw.upper);
    expect(jaw(['24', 'K'], 'universal'), OrthoJaw.lower);
    expect(jaw(const []), isNull);
  });

  group('3D snapshot', () {
    test('braces and aligners say what they are made of', () {
      for (final (name, material) in const [
        ('Braces (Upper)', 'bracesMetal'),
        ('Metal braces', 'bracesMetal'),
        ('Ceramic Braces (Upper)', 'bracesCeramic'),
        ('Coloured Braces (Lower)', 'bracesColour'),
        ('Clear Aligners', 'alignClear'),
        ('Clear aligners with attachments', 'alignButtons'),
        ('Aligners with buttons', 'alignButtons'),
      ]) {
        final s = buildDental3dSnapshot(const [], plan: [_item('1', name)]);
        expect(_treatments(s).single['material'], material, reason: name);
      }
      final charted = buildDental3dSnapshot([
        _row('a', '11', 'braces'),
        _row('b', '41', 'aligners'),
        _row('c', '16', 'filling'),
      ]);
      expect(
        {for (final t in _treatments(charted)) t['type']: t['material']},
        {'filling': null, 'braces': 'bracesMetal', 'aligners': 'alignClear'},
      );
      expect(_treatments(charted).first.containsKey('material'), isFalse);
    });

    Map<String, dynamic> one(String name, {List<String> teeth = const []}) {
      final s = buildDental3dSnapshot(
        const [],
        plan: [_item('1', name, teeth: teeth)],
      );
      expect(s['teeth'], isEmpty);
      return _treatments(s).single;
    }

    test('arches come from the name, else the teeth, else both', () {
      expect(one('Braces (Upper)'), {
        'id': 'plan_1',
        'origin': 'chart',
        'type': 'braces',
        'material': 'bracesMetal',
        'teeth': <int>[],
        'arches': ['upper'],
        'surfaces': <String>[],
        'status': 'planned',
        'visit': 1,
        'name': 'Braces (Upper)',
      });
      expect(one('Braces (Lower)')['arches'], ['lower']);
      expect(one('Braces (Upper & Lower)')['arches'], ['upper', 'lower']);
      expect(one('Clear aligners')['arches'], ['upper', 'lower']);
      expect(one('Braces', teeth: ['11', '23'])['arches'], ['upper']);
      expect(one('Braces', teeth: ['36'])['arches'], ['lower']);
      expect(one('Braces', teeth: ['16', '46'])['arches'], ['upper', 'lower']);
      expect(one('Braces (Lower)', teeth: ['11'])['arches'], ['lower']);
    });

    test('declined and deleted items are left out', () {
      final s = buildDental3dSnapshot(
        const [],
        plan: [
          _item('1', 'Braces', status: 'declined'),
          _item('3', 'Braces', deleted: true),
        ],
      );
      expect(_treatments(s), isEmpty);
    });

    test('billed braces stay, other billed work is left to the chart', () {
      final s = buildDental3dSnapshot(
        const [],
        plan: [
          _item('1', 'Braces (Upper)', status: 'invoiced'),
          _item('2', 'Composite filling', teeth: ['16'], status: 'invoiced'),
        ],
      );
      expect(_treatments(s).single['id'], 'plan_1');
      expect(_treatments(s).single['status'], 'planned');
    });

    test('braces, aligners, filling and scaling together', () {
      final s = buildDental3dSnapshot(
        const [],
        plan: [
          _item('1', 'Braces (Upper)'),
          _item('2', 'Clear Aligners (Lower)', status: 'accepted'),
          _item('3', 'Composite filling', teeth: ['16']),
          _item('4', 'Scaling'),
        ],
      );
      expect(_treatments(s).map((t) => t['type']), [
        'braces',
        'aligners',
        'filling',
        'scaling',
      ]);
      expect((s['teeth'] as Map).keys, ['16']);
    });

    test('a plan item survives storage', () {
      final item = _item('1', 'Clear Aligners (Upper)');
      final expected = buildDental3dSnapshot(const [], plan: [item]);
      for (final copy in [
        TreatmentPlanLineItemModel.fromMap(item.toMap()),
        TreatmentPlanLineItemModel.fromJson(item.toJson()),
      ]) {
        expect(buildDental3dSnapshot(const [], plan: [copy]), expected);
      }
    });

    test('charted rows become one treatment for the jaw', () {
      final s = buildDental3dSnapshot([
        _row('a', '11', 'braces'),
        _row('b', '12', 'braces'),
      ]);
      final t = _treatments(s).single;
      expect(t['type'], 'braces');
      expect(t['teeth'], isEmpty);
      expect(t['arches'], ['upper']);
      expect(t['status'], 'completed');
      for (final tooth in (s['teeth'] as Map).values) {
        expect((tooth as Map)['status'], 'normal');
      }
    });

    test('a value this version does not know is ignored', () {
      expect(DentalChart.treatment('someFutureValue'), isNull);
      final s = buildDental3dSnapshot([_row('a', '11', 'someFutureValue')]);
      expect(_treatments(s), isEmpty);
    });
  });

  test('the seed has braces and aligners, on no particular tooth', () {
    final seed = {
      for (final t in DentalCatalogSeed.defaultTemplates) t['code']: t,
    };
    for (final (code, type) in [
      ('BRACES', ToothTreatment.braces),
      ('ALIGNERS', ToothTreatment.aligners),
    ]) {
      final t = seed[code]!;
      expect(of(t['name'] as String, code), type);
      expect(t['category'], 'orthodontics');
      expect(t['requiresToothSelection'], isFalse);
    }
  });

  Future<_Repo> open(
    WidgetTester t,
    Size size, {
    TreatmentPlanLineItemModel? existing,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final repo = _Repo();
    final patient = Patient(
      id: 'p',
      firstName: 'Test',
      lastName: 'Patient',
      phone: '9000000000',
      gender: 'Female',
      dateOfBirth: DateTime(2000),
      diagnosis: const [],
      packageBalance: 0,
      isArchived: false,
      createdAt: _now,
      updatedAt: _now,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dentalRepositoryProvider.overrideWithValue(repo),
          dentalDoctorIdProvider.overrideWithValue('d'),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPlanItemDialog(
                  context,
                  patient: patient,
                  existing: existing,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    return repo;
  }

  Future<void> tapText(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.pumpAndSettle();
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  for (final (title, name, teeth, picks, saved, kept) in const [
    (
      'keeps the teeth and takes their jaw',
      'Braces',
      ['11', '21'],
      <String>[],
      'Braces (Upper)',
      ['11', '21'],
    ),
    (
      'keeps the teeth when only the type changes',
      'Clear Aligners',
      ['36'],
      ['With buttons'],
      'Clear Aligners with buttons (Lower)',
      ['36'],
    ),
    (
      'keeps the teeth when the jaw is switched back',
      'Braces (Upper)',
      ['11'],
      ['Lower', 'Upper'],
      'Braces (Upper)',
      ['11'],
    ),
    (
      'drops the teeth when the jaw is changed',
      'Braces',
      ['11'],
      ['Lower'],
      'Braces (Lower)',
      <String>[],
    ),
  ]) {
    testWidgets('saving an existing item $title', (t) async {
      final repo = await open(
        t,
        const Size(1200, 1000),
        existing: _item('1', name, teeth: teeth),
      );
      for (final pick in picks) {
        await tapText(t, pick);
      }
      await tapText(t, 'Save changes');
      expect(repo.saved.single.procedureName, saved);
      expect(repo.saved.single.toothNumbers, kept);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('picking aligners with buttons on a phone', (t) async {
    final repo = await open(t, const Size(390, 844));
    await tapText(t, 'Clear aligners');
    await tapText(t, 'With buttons');
    await tapText(t, 'Add to plan');
    expect(
      repo.saved.single.procedureName,
      'Clear Aligners with buttons (Upper & Lower)',
    );
    expect(repo.saved.single.toothNumbers, isEmpty);
    expect(t.takeException(), isNull);
  });

  Future<void> addBraces(
    WidgetTester t,
    Size size, {
    required String pick,
    required String saved,
  }) async {
    final repo = await open(t, size);
    await t.tap(find.text('Braces'));
    await t.pumpAndSettle();
    expect(find.text('Teeth'), findsNothing);
    await t.ensureVisible(find.text(pick));
    await t.pumpAndSettle();
    await t.tap(find.text(pick));
    await t.pumpAndSettle();
    await t.tap(find.text('Add to plan'));
    await t.pumpAndSettle();

    final item = repo.saved.single;
    expect(item.procedureName, saved);
    expect(item.toothNumbers, isEmpty);
    expect(item.estimatedPrice, 0);
    expect(item.procedureCatalogId, isNull);
    expect(t.takeException(), isNull);
  }

  for (final (where, size) in const [
    ('a computer', Size(1200, 1000)),
    ('a phone', Size(390, 844)),
  ]) {
    testWidgets('adding upper braces from the plan dialog on $where', (
      t,
    ) async {
      await addBraces(t, size, pick: 'Upper', saved: 'Braces (Upper)');
    });
    testWidgets('picking ceramic braces in the plan dialog on $where', (
      t,
    ) async {
      await addBraces(
        t,
        size,
        pick: 'Ceramic',
        saved: 'Ceramic Braces (Upper & Lower)',
      );
    });
  }
}
