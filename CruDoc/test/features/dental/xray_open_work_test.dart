import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/domain/xray_open_work.dart';
import 'package:doctor_management_app/features/radiology/ai/finding_kinds.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';

final _day = DateTime(2026, 11, 1);

Map<String, dynamic> _mark(
  String tooth, {
  RadAiKind kind = RadAiKind.caries,
  String status = 'accepted',
}) => {
  'id': '$tooth-${kind.name}-$status',
  'kind': kind.name,
  'tooth': tooth,
  'status': status,
};

RadStudy _study({
  List<Map<String, dynamic>> ai = const [],
  List<Map<String, dynamic>> hand = const [],
  String patient = 'p',
  RadModality modality = RadModality.opg,
  Map<String, List<RadAnnotation>> annotations = const {},
}) => RadStudy(
  id: 's',
  patientId: patient,
  patientName: '',
  modality: modality,
  studyDate: _day,
  receivedAt: _day,
  createdAt: _day,
  updatedAt: _day,
  annotations: annotations,
  extras: {kHandMarksKey: hand},
  aiReads: [
    {'imageId': 'i', 'findings': ai},
  ],
);

List<String> _found(RadStudy s) => [
  for (final f in xrayOpenWork([s])) '${f.tooth} ${f.condition.name}',
];

void main() {
  test('accepted and hand-drawn count; waiting and rejected never do', () {
    expect(
      _found(
        _study(
          ai: [
            _mark('36'),
            _mark('37', status: 'pending'),
            _mark('38', status: 'edited'),
            _mark('46', status: 'rejected'),
          ],
          hand: [
            _mark('26', status: 'pending'),
            _mark('27', status: 'rejected'),
          ],
        ),
      ),
      unorderedEquals(['36 caries', '26 caries']),
    );
  });

  test('only what the chart counts as needing care, on a real adult tooth', () {
    expect(
      _found(
        _study(
          ai: [
            _mark('11', kind: RadAiKind.secondaryCaries),
            _mark('12', kind: RadAiKind.periapical),
            _mark('13', kind: RadAiKind.crown),
            _mark('14', kind: RadAiKind.filling),
            _mark('15', kind: RadAiKind.calculus),
            _mark('38', kind: RadAiKind.impacted),
            _mark('16', kind: RadAiKind.missing),
            _mark(''),
            _mark('99'),
            _mark('75'),
          ],
        ),
      ),
      ['11 caries', '12 periapicalLesion'],
    );
  });

  test('no patient, a photo, or only a measured bone level is nothing', () {
    expect(_found(_study(ai: [_mark('36')], patient: '')), isEmpty);
    expect(
      _found(_study(ai: [_mark('36')], modality: RadModality.photo)),
      isEmpty,
    );
    expect(
      _found(
        _study(
          annotations: const {
            'i': [
              RadAnnotation(
                id: 'a',
                kind: RadAnnoKind.boneLevel,
                points: [RadPoint(0, 0), RadPoint(0, 50), RadPoint(0, 100)],
                text: '36',
              ),
            ],
          },
        ),
      ),
      isEmpty,
    );
    expect(
      xrayOpenWork([
        _study(ai: [_mark('36')]),
      ]).single.at,
      _day,
    );
  });
}
