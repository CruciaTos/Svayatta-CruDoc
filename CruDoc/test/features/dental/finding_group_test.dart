import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/chart_legend.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/finding_group.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/perio_chart_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _day = DateTime(2026, 12, 1);

ToothVisual _tooth({
  ToothCondition? condition,
  ToothTreatment? treatment,
  int? pocket,
  EndoState? endo,
}) => ToothVisual(
  number: '16',
  state: DentalChart.stateOf(
    ToothChartEntryModel(
      id: '',
      doctorId: '',
      patientId: '',
      toothNumber: '16',
      condition: condition?.name,
      treatment: treatment?.name,
      recordedAt: _day,
      createdAt: _day,
      updatedAt: _day,
    ),
  ),
  condition: condition,
  treatment: treatment,
  endo: endo,
  perio: pocket == null
      ? null
      : PerioTooth.fromJson({
          'pd': [pocket, 2, 2, 2, 2, 2],
        }),
);

EndoState _endo({required bool done}) => EndoState(
  record: DentalRecord(
    id: 'e',
    patientId: '',
    kind: RecKind.endo,
    data: const {},
    recordedAt: _day,
    createdAt: _day,
    updatedAt: _day,
  ),
  obturated: done,
  canals: 3,
  pulpal: 'Pulp necrosis',
  periapical: '',
);

void main() {
  group('each finding goes to its own kind', () {
    const kinds = {
      ToothCondition.caries: FindingGroup.decay,
      ToothCondition.fractured: FindingGroup.decay,
      ToothCondition.periapicalLesion: FindingGroup.rootCanal,
      ToothCondition.boneLoss: FindingGroup.gum,
      ToothCondition.impacted: FindingGroup.impacted,
      ToothCondition.restored: FindingGroup.treated,
      ToothCondition.rootCanal: FindingGroup.treated,
      ToothCondition.missing: null,
      ToothCondition.unerupted: null,
    };
    for (final c in ToothCondition.values) {
      test(c.name, () {
        expect(kinds.containsKey(c), isTrue, reason: 'new condition: $c');
        expect(_tooth(condition: c).group(), kinds[c]);
      });
    }

    test('nothing found: no colour', () => expect(_tooth().group(), isNull));
  });

  test('a problem that was treated turns green', () {
    for (final (c, t) in const [
      (ToothCondition.caries, ToothTreatment.filling),
      (ToothCondition.fractured, ToothTreatment.crown),
      (ToothCondition.periapicalLesion, ToothTreatment.rct),
      (ToothCondition.boneLoss, ToothTreatment.scaling),
    ]) {
      expect(_tooth(condition: c, treatment: t).groups(ChartLayer.dental), [
        FindingGroup.treated,
      ]);
    }
  });

  test('a root canal under way is a problem, a filled one is done', () {
    expect(_tooth(endo: _endo(done: false)).group(), FindingGroup.rootCanal);
    expect(_tooth(endo: _endo(done: true)).group(), FindingGroup.treated);
  });

  test('pockets count from 4 mm', () {
    expect(_tooth(pocket: 3).group(), isNull);
    expect(_tooth(pocket: 4).group(), FindingGroup.gum);
  });

  test('an open problem comes before finished work, and both show', () {
    final t = _tooth(treatment: ToothTreatment.filling, pocket: 6);
    expect(t.groups(ChartLayer.dental), [
      FindingGroup.gum,
      FindingGroup.treated,
    ]);
  });

  test('the words under a coloured tooth say why it is coloured', () {
    expect(_tooth(pocket: 5).detail(ChartLayer.dental), 'Pocket 5 mm');
    expect(
      _tooth(endo: _endo(done: false)).detail(ChartLayer.dental),
      'Root canal in progress',
    );
    expect(_tooth(pocket: 3).detail(ChartLayer.dental), isNull);
    expect(
      _tooth(
        treatment: ToothTreatment.extraction,
        pocket: 5,
      ).detail(ChartLayer.dental),
      'Extraction',
    );
  });

  test('perio and endo show their own kind, the plan none', () {
    final t = _tooth(
      condition: ToothCondition.caries,
      pocket: 5,
      endo: _endo(done: false),
    );
    expect(t.groups(ChartLayer.perio), [FindingGroup.gum]);
    expect(t.groups(ChartLayer.endo), [FindingGroup.rootCanal]);
    expect(t.groups(ChartLayer.plan), isEmpty);
    expect(t.groups(ChartLayer.all), [
      FindingGroup.decay,
      FindingGroup.rootCanal,
      FindingGroup.gum,
    ]);
  });

  test('a pulled tooth keeps no colour from its last gum exam', () {
    expect(
      _tooth(treatment: ToothTreatment.extraction, pocket: 6).group(),
      isNull,
    );
  });

  test('every open problem is named in the legend, on each layer', () {
    for (final layer in ChartLayer.values) {
      final named = {for (final m in ChartMark.of(layer)) ?m.group};
      final t = _tooth(
        condition: ToothCondition.caries,
        pocket: 5,
        endo: _endo(done: false),
      );
      expect(named, containsAll(t.groups(layer)), reason: layer.name);
    }
  });

  test('numbers are readable on their badge, day and evening', () {
    for (final c in [CruColors.day, CruColors.evening]) {
      for (final g in FindingGroup.values) {
        // Finished work is a green number without a badge.
        if (g == FindingGroup.treated) continue;
        final a = g.color(c).computeLuminance();
        final b = g.onColor(c).computeLuminance();
        final ratio = a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: '${g.name} $c');
      }
    }
  });

  testWidgets('the phone legend lists only what this patient has', (
    tester,
  ) async {
    final data = ToothChartData({
      '16': _tooth(condition: ToothCondition.boneLoss),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChartLegend(layer: ChartLayer.dental, data: data),
        ),
      ),
    );
    expect(find.text('Gum or bone problem'), findsOneWidget);
    expect(find.text('Decay or broken'), findsNothing);
  });
}
