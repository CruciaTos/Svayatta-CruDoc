import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';

final _now = DateTime(2026, 1, 5, 10);

RadAiFinding _f(
  String tooth,
  RadAiKind kind, {
  String status = 'accepted',
  String surface = '',
}) => RadAiFinding(
  id: '$tooth${kind.name}$status',
  kind: kind,
  label: '',
  confidence: 0.9,
  tooth: tooth,
  status: status,
  surface: surface,
);

RadStudy _study(
  String id,
  DateTime taken, {
  List<RadAiFinding> ai = const [],
  List<RadAiFinding> hand = const [],
  RadModality modality = RadModality.opg,
}) => RadStudy(
  id: id,
  patientId: 'p',
  patientName: 'x',
  modality: modality,
  studyDate: taken,
  receivedAt: taken,
  aiReads: [
    if (ai.isNotEmpty)
      {
        'imageId': 'i$id',
        'findings': [for (final f in ai) f.toJson()],
      },
  ],
  extras: {
    if (hand.isNotEmpty)
      kHandMarksKey: [
        for (final f in hand) {...f.toJson(), 'imageId': 'i$id'},
      ],
  },
  createdAt: _now,
  updatedAt: _now,
);

ToothChartEntryModel _row(
  String tooth,
  DateTime at, {
  String? condition,
  String? treatment,
}) => ToothChartEntryModel(
  id: '$tooth$condition$treatment',
  doctorId: 'd',
  patientId: 'p',
  toothNumber: tooth,
  condition: condition,
  treatment: treatment,
  notes: '',
  recordedAt: at,
  createdAt: _now,
  updatedAt: _now,
);

Map<String, dynamic>? _xray(Map<String, dynamic> s, String fdi) =>
    ((s['teeth'] as Map)[fdi] as Map?)?['xray'] as Map<String, dynamic>?;

void main() {
  test('only findings a dentist stands behind, and nothing charted', () {
    final s = buildDental3dSnapshot(
      const [],
      xrays: [
        _study(
          'a',
          DateTime(2026, 1, 3),
          ai: [
            _f('16', RadAiKind.caries, surface: 'M'),
            _f('26', RadAiKind.caries, status: 'pending'),
            // Corrected but not accepted still waits.
            _f('36', RadAiKind.caries, status: 'edited'),
            _f('46', RadAiKind.caries, status: 'rejected'),
            _f('', RadAiKind.caries),
            _f('55', RadAiKind.caries),
          ],
          hand: [_f('11', RadAiKind.rootCanal, status: 'pending')],
        ),
      ],
    );
    expect((s['teeth'] as Map).keys, unorderedEquals(['16', '11']));
    expect(_xray(s, '16'), {
      'state': 'needsCare',
      'films': [
        {
          'date': '3 Jan 2026',
          'found': ['Caries (M)'],
        },
      ],
    });
    expect(_xray(s, '11')!['state'], 'treated');
    // Shown only: no condition, treatment or status comes of it.
    expect((s['teeth'] as Map)['16'], {'xray': _xray(s, '16')});
    expect(s['treatments'], isEmpty);
    expect(s.containsKey('visits'), isFalse);
  });

  test('newest film first, and its day says how the tooth reads', () {
    final s = buildDental3dSnapshot(
      const [],
      xrays: [
        _study('old', DateTime(2025, 6, 1), ai: [_f('16', RadAiKind.caries)]),
        _study('new', DateTime(2026, 1, 3), ai: [_f('16', RadAiKind.filling)]),
      ],
    );
    final x = _xray(s, '16')!;
    expect(x['state'], 'treated');
    expect((x['films'] as List).map((f) => (f as Map)['date']), [
      '3 Jan 2026',
      '1 Jun 2025',
    ]);
    // Two films of the newest day: the problem on either one shows.
    final same = buildDental3dSnapshot(
      const [],
      xrays: [
        _study('a', DateTime(2026, 1, 3, 9), ai: [_f('16', RadAiKind.caries)]),
        _study(
          'b',
          DateTime(2026, 1, 3, 10),
          ai: [_f('16', RadAiKind.filling)],
        ),
      ],
    );
    expect(_xray(same, '16')!['state'], 'needsCare');
  });

  test('a tooth gone since the film shows nothing of it', () {
    final taken = DateTime(2026, 1, 3);
    final after = DateTime(2026, 1, 4), before = DateTime(2026, 1, 2);
    final s = buildDental3dSnapshot(
      [
        _row('16', after, condition: 'missing'),
        _row('26', after, treatment: 'extraction'),
        _row('36', after, treatment: 'implant'),
        // The implant was there when the film was taken.
        _row('46', before, treatment: 'implant'),
      ],
      xrays: [
        _study(
          'a',
          taken,
          ai: [
            for (final t in ['16', '26', '36', '46'])
              _f(t, RadAiKind.periapical),
          ],
        ),
      ],
    );
    expect(_xray(s, '16'), isNull);
    expect(_xray(s, '26'), isNull);
    expect(_xray(s, '36'), isNull);
    expect(_xray(s, '46'), isNotNull);
  });

  test('without findings the snapshot is byte for byte as before', () {
    final rows = [_row('16', _now, condition: 'caries')];
    final plain = jsonEncode(buildDental3dSnapshot(rows));
    for (final xrays in [
      <RadStudy>[],
      [_study('a', _now)],
      [
        _study('a', _now, ai: [_f('16', RadAiKind.caries, status: 'pending')]),
      ],
      // A clinical photo is not an X-ray.
      [
        _study(
          'a',
          _now,
          ai: [_f('16', RadAiKind.caries)],
          modality: RadModality.photo,
        ),
      ],
    ]) {
      expect(jsonEncode(buildDental3dSnapshot(rows, xrays: xrays)), plain);
    }
  });
}
