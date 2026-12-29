import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/data/seed/dental_catalog_seed.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';

final _now = DateTime(2026, 1, 5, 10);

TreatmentPlanLineItemModel _item(
  String id,
  String name, {
  List<String> teeth = const [],
  String status = 'proposed',
}) => TreatmentPlanLineItemModel(
  id: id,
  doctorId: 'd',
  patientId: 'p',
  treatmentPlanId: 'plan',
  procedureName: name,
  toothNumbers: teeth,
  status: status,
  createdAt: _now,
  updatedAt: _now,
);

ToothChartEntryModel _row(String id, String tooth, String condition) =>
    ToothChartEntryModel(
      id: id,
      doctorId: 'd',
      patientId: 'p',
      toothNumber: tooth,
      condition: condition,
      notes: '',
      recordedAt: _now,
      createdAt: _now,
      updatedAt: _now,
    );

DentalRecord _exam(Map<String, dynamic> teeth) => DentalRecord(
  id: 'x',
  patientId: 'p',
  kind: RecKind.perio,
  recordedAt: DateTime(2026, 1, 3, 18),
  data: {'teeth': teeth},
  createdAt: _now,
  updatedAt: _now,
);

List<Map<String, dynamic>> _treatments(Map<String, dynamic> s) =>
    (s['treatments'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _tooth(Map<String, dynamic> s, String fdi) =>
    (s['teeth'] as Map)[fdi] as Map<String, dynamic>;

void main() {
  test('procedure names map to gum treatments', () {
    for (final (type, names) in const [
      (
        'deepClean',
        [
          'Deep Cleaning (Scaling & Root Planing)',
          'Root planing',
          'SRP - lower',
          'Curettage',
        ],
      ),
      (
        'gumGraft',
        [
          'Gum Graft',
          'Gingival graft',
          'Connective tissue graft',
          'Root coverage surgery',
        ],
      ),
      (
        'flapSurgery',
        [
          'Gum Flap Surgery',
          'Open flap debridement',
          'Periodontal surgery',
          'Gum surgery',
        ],
      ),
    ]) {
      for (final n in names) {
        expect(DentalChart.gumTreatmentFor('', n), type, reason: n);
      }
    }
    for (final (code, type) in const [
      ('SRP', 'deepClean'),
      ('SRP_Q1', 'deepClean'),
      ('GUM_GRAFT', 'gumGraft'),
      ('FLAP', 'flapSurgery'),
    ]) {
      expect(DentalChart.gumTreatmentFor(code, 'Perio'), type, reason: code);
    }
    for (final n in [
      'Bone graft',
      'Flap surgery review',
      'Gum graft check-up',
      'Consultation for gum surgery',
      'Deep cleaning follow-up',
      'Suture removal after flap surgery',
      'Scaling & Polishing (Full Mouth)',
      'Composite filling',
    ]) {
      expect(DentalChart.gumTreatmentFor('', n), isNull, reason: n);
    }
  });

  test('a gum plan item with teeth', () {
    final s = buildDental3dSnapshot(
      const [],
      plan: [
        _item('1', 'Gum Graft', teeth: ['31', '41'], status: 'accepted'),
      ],
    );
    expect(_treatments(s).single, {
      'id': 'plan_1',
      'origin': 'chart',
      'type': 'gumGraft',
      'teeth': [31, 41],
      'surfaces': <String>[],
      'status': 'planned',
      'visit': 1,
      'name': 'Gum Graft',
    });
    expect(_tooth(s, '31')['status'], 'planned');
  });

  test('a gum plan item without teeth goes on the jaws', () {
    final s = buildDental3dSnapshot(
      const [],
      plan: [
        _item('1', 'Deep Cleaning (Scaling & Root Planing)'),
        _item('2', 'Gum Flap Surgery (Lower)'),
        _item('3', 'Bone graft'),
        _item('4', 'Gum Graft', status: 'declined'),
        _item('5', 'Gum Graft', status: 'invoiced'),
      ],
    );
    expect(_treatments(s).map((t) => t['type']), ['deepClean', 'flapSurgery']);
    expect(_treatments(s).map((t) => t['arches']), [
      ['upper', 'lower'],
      ['lower'],
    ]);
    expect(_treatments(s).first['teeth'], isEmpty);
    expect(_treatments(s).first.containsKey('material'), isFalse);
    expect(s['teeth'], isEmpty);
  });

  test('perio readings go on the teeth', () {
    final s = buildDental3dSnapshot(
      [_row('a', '16', 'caries')],
      perioExam: _exam({
        '16': {
          'pd': [3, 6, 2, null, 4, 1],
          'rec': [-2, 1, 3, null, 0, -1],
          'bop': [true, false, true, true, false, false],
          'sup': [false, true],
          'mob': 2,
          'furc': 3,
        },
        '26': {
          'pd': [2, 2, 2, 2, 2, 2],
          'rec': [-1, -1, -1, -1, -1, -1],
        },
        '36': {
          'missing': true,
          'pd': [5],
        },
        '46': <String, dynamic>{},
        '55': {
          'pd': [5],
        },
      }),
    );
    expect(s['gumExam'], '2026-01-03');
    expect((s['teeth'] as Map).keys, unorderedEquals(['16', '26']));
    expect(_tooth(s, '16'), containsPair('recession', 3));
    expect(_tooth(s, '16'), containsPair('pocket', 6));
    // Each site in the charted order; an unmeasured one stays empty.
    expect(_tooth(s, '16')['pd'], [3, 6, 2, null, 4, 1]);
    expect(_tooth(s, '16'), containsPair('bleeding', 0.5));
    expect(_tooth(s, '16'), containsPair('pus', true));
    expect(_tooth(s, '16'), containsPair('loose', 2));
    expect(_tooth(s, '16'), containsPair('furcation', 3));
    expect(_tooth(s, '16')['conditions'], hasLength(1));
    // Only in the exam: the readings and a status, nothing else.
    expect(_tooth(s, '26'), {
      'recession': 0,
      'pocket': 2,
      'pd': [2, 2, 2, 2, 2, 2],
      'bleeding': 0.0,
      'pus': false,
      'loose': 0,
      'furcation': 0,
      'status': 'normal',
    });
  });

  test('no depths charted, no depth field', () {
    final s = buildDental3dSnapshot(
      const [],
      perioExam: _exam({
        '11': {
          'rec': [3],
        },
      }),
    );
    expect(_tooth(s, '11').containsKey('pd'), isFalse);
  });

  test('a gum finding flags a tooth with no treatment', () {
    for (final reading in const [
      {
        'pd': [4],
      },
      {
        'bop': [true],
      },
      {
        'rec': [1],
      },
      {
        'sup': [true],
      },
      {'mob': 1},
    ]) {
      final s = buildDental3dSnapshot(
        const [],
        perioExam: _exam({'11': reading}),
      );
      expect(_tooth(s, '11')['status'], 'flagged', reason: '$reading');
    }
    final planned = buildDental3dSnapshot(
      const [],
      plan: [
        _item('1', 'Gum Graft', teeth: ['11']),
      ],
      perioExam: _exam({
        '11': {
          'rec': [3],
        },
      }),
    );
    expect(_tooth(planned, '11')['status'], 'planned');
  });

  test('without readings the output is unchanged', () {
    final rows = [_row('a', '16', 'caries')];
    final plan = [
      _item('1', 'Composite filling', teeth: ['26']),
    ];
    final plain = buildDental3dSnapshot(rows, plan: plan);
    expect(plain.containsKey('gumExam'), isFalse);
    expect(_tooth(plain, '16').keys, [
      'present',
      'status',
      'chip',
      'conditions',
      'chart',
    ]);
    for (final exam in [
      _exam(const {}),
      _exam({'16': <String, dynamic>{}}),
    ]) {
      expect(buildDental3dSnapshot(rows, plan: plan, perioExam: exam), plain);
    }
  });

  test('exam readings stay off a gap or an implant', () {
    const reading = {
      'pd': [5],
    };
    ToothChartEntryModel work(String tooth, String treatment, DateTime at) =>
        ToothChartEntryModel(
          id: '$tooth$treatment',
          doctorId: 'd',
          patientId: 'p',
          toothNumber: tooth,
          treatment: treatment,
          notes: '',
          recordedAt: at,
          createdAt: _now,
          updatedAt: _now,
        );
    final before = DateTime(2026, 1, 1);
    final s = buildDental3dSnapshot(
      [
        _row('a', '11', 'missing'),
        work('12', 'extraction', _now),
        work('13', 'implant', _now),
        // The implant was already there when it was read.
        work('14', 'implant', before),
        // Replaced after the exam, then crowned: the crown is the latest row.
        work('15', 'implant', DateTime(2026, 1, 4)),
        work('15', 'crown', _now),
      ],
      perioExam: _exam({
        for (final t in ['11', '12', '13', '14', '15']) t: reading,
      }),
    );
    final read = [
      for (final MapEntry(:key, :value) in (s['teeth'] as Map).entries)
        if ((value as Map).containsKey('pocket')) key,
    ];
    expect(read, ['14']);
  });

  test('a badly formed reading loses only its own tooth', () {
    final s = buildDental3dSnapshot(
      const [],
      perioExam: _exam({
        '11': {
          'pd': ['deep'],
        },
        '12': {'mob': 'two'},
        '13': {
          'pd': [4],
        },
      }),
    );
    expect((s['teeth'] as Map).keys, ['13']);
    expect(s['gumExam'], '2026-01-03');
  });

  test('the seed has the gum treatments', () {
    final seed = {
      for (final t in DentalCatalogSeed.defaultTemplates) t['code']: t,
    };
    for (final (code, type, price, minutes, teeth) in const [
      ('SRP', 'deepClean', 4000.0, 45, false),
      ('GUM_GRAFT', 'gumGraft', 12000.0, 60, true),
      ('FLAP', 'flapSurgery', 10000.0, 60, false),
    ]) {
      final t = seed[code]!;
      expect(DentalChart.gumTreatmentFor('', t['name'] as String), type);
      expect(t['category'], 'periodontics');
      expect(t['defaultPrice'], price);
      expect(t['defaultDurationMinutes'], minutes);
      expect(t['requiresToothSelection'], teeth);
    }
  });

  test('cosmetic and preventive plan items', () {
    for (final (name, type) in const [
      ('Veneer', 'veneer'),
      ('E-max veneer', 'veneer'),
      ('Fissure sealant', 'sealant'),
      ('Composite bonding', 'bonding'),
      ('Teeth whitening', 'whitening'),
      ('Bleaching (Upper)', 'whitening'),
      ('Composite filling with bonding agent', 'filling'),
      ('PFM crown with porcelain veneer', 'crown'),
      ('Core build-up', null),
      ('Bonding of brackets', null),
      ('Internal bleaching', null),
      ('Veneer repair', null),
    ]) {
      expect(DentalChart.viewerTreatmentFor(name), type, reason: name);
    }
    final s = buildDental3dSnapshot(
      [_row('a', '16', 'caries')],
      plan: [
        _item('1', 'Gold crown', teeth: ['16']),
        _item('2', 'Teeth whitening (Upper)'),
        _item('3', 'Veneer'),
      ],
    );
    expect(_treatments(s).map((t) => [t['type'], t['material'], t['arches']]), [
      ['crown', 'gold', null],
      [
        'whitening',
        null,
        ['upper'],
      ],
    ]);
    expect(_tooth(s, '16')['chart'], {'condition': 'caries', 'surfaces': []});
  });
}
