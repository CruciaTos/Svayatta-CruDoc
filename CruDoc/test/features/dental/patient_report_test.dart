import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_page.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_words.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';

final _now = DateTime(2026, 12, 28, 11);
DateTime _ago(int days) => _now.subtract(Duration(days: days));
var _n = 0;

ToothChartEntryModel _chart(
  String tooth, {
  ToothCondition? condition,
  ToothTreatment? treatment,
  int ago = 0,
}) => ToothChartEntryModel(
  id: 'c${_n++}',
  doctorId: 'd',
  patientId: 'p',
  toothNumber: tooth,
  condition: condition?.name,
  treatment: treatment?.name,
  recordedAt: _ago(ago),
  createdAt: _ago(ago),
  updatedAt: _ago(ago),
);

TreatmentPlanLineItemModel _plan(
  String id,
  String name, {
  List<String> teeth = const [],
  double price = 0,
  String status = 'proposed',
  int ago = 0,
}) => TreatmentPlanLineItemModel(
  id: id,
  doctorId: 'd',
  patientId: 'p',
  treatmentPlanId: 't',
  procedureName: name,
  toothNumbers: teeth,
  estimatedPrice: price,
  status: status,
  createdAt: _ago(ago),
  updatedAt: _ago(ago),
);

DentalProcedureLogModel _done(String name, List<String> teeth) =>
    DentalProcedureLogModel(
      id: 'l${_n++}',
      doctorId: 'd',
      patientId: 'p',
      procedureName: name,
      toothNumbers: teeth,
      status: 'completed',
      performedAt: _now,
      createdAt: _now,
      updatedAt: _now,
    );

List<ReportItem> _report(
  List<ToothChartEntryModel> chart, [
  List<TreatmentPlanLineItemModel> plans = const [],
  List<DentalProcedureLogModel> logs = const [],
  List<UntreatedClosing> closings = const [],
]) => buildPatientReport(
  patientId: 'p',
  chart: chart,
  plans: plans,
  logs: logs,
  visits: const [],
  now: _now,
  closings: closings,
);

void main() {
  test('a problem found today is there with its plan and price', () {
    final items = _report(
      [_chart('36', condition: ToothCondition.periapicalLesion)],
      [
        _plan('a', 'Root canal', teeth: ['36'], price: 6000),
        _plan('b', 'Crown (zirconia)', teeth: ['36'], price: 8000),
      ],
    );
    expect(items, hasLength(1));
    final page = layoutReport(items, language: ReportLanguage.english);
    final card = page.cards.single;
    expect(card.title, 'Lower left back tooth (36)');
    expect(card.text.found, contains('Most often this is an infection'));
    expect(card.text.suggest, contains('A root canal:'));
    expect(card.text.suggest, contains('A cap (crown):'));
    expect(card.costs.map((c) => c.name), ['Root canal', 'Crown (zirconia)']);
    expect(page.total, '₹14,000');
    expect(page.unpriced, isFalse);
  });

  test('treatments read in the order they are done', () {
    final items = _report(
      [_chart('36', condition: ToothCondition.periapicalLesion)],
      [
        _plan('a', 'Crown', teeth: ['36']),
        _plan('b', 'Root canal', teeth: ['36']),
      ],
    );
    expect(items.single.work.map((w) => w.name), ['Root canal', 'Crown']);
  });

  test('no plan: no price, and the patient is told to ask', () {
    final page = layoutReport(
      _report([_chart('16', condition: ToothCondition.caries)]),
      language: ReportLanguage.english,
    );
    expect(page.cards.single.costs, isEmpty);
    expect(page.total, isNull);
    expect(page.cards.single.text.suggest, contains('Talk to your dentist'));
  });

  test('finished work is not suggested again', () {
    expect(
      _report(
        [_chart('16', condition: ToothCondition.caries)],
        [
          _plan('a', 'Filling', teeth: ['16'], price: 900),
        ],
        [
          _done('Filling', ['16']),
        ],
      ),
      isEmpty,
    );
    expect(_report([_chart('16', treatment: ToothTreatment.filling)]), isEmpty);
  });

  test('part of an item done: what is left shows without a price', () {
    final items = _report(
      [
        _chart('16', treatment: ToothTreatment.filling),
        _chart('17', condition: ToothCondition.caries),
      ],
      [
        _plan('a', 'Filling', teeth: ['16', '17'], price: 1800),
      ],
    );
    expect(items.single.teeth, ['17']);
    expect(items.single.work.single.price, 0);
  });

  test(
    'a treatment the patient said no to is left out, the problem is not',
    () {
      final items = _report(
        [_chart('36', condition: ToothCondition.caries, ago: 5)],
        [
          _plan('a', 'Filling', teeth: ['36'], price: 900, status: 'declined'),
        ],
      );
      expect(items.single.condition, ToothCondition.caries);
      expect(items.single.work, isEmpty);
    },
  );

  test('closed as done elsewhere is out; closed as watching is not', () {
    List<ReportItem> closed(UntreatedOutcome outcome) => _report(
      [_chart('36', condition: ToothCondition.caries, ago: 5)],
      const [],
      const [],
      [
        UntreatedClosing(
          patientId: 'p',
          keys: const {'tooth:36:caries'},
          outcome: outcome,
          at: _now,
          until: _now.add(const Duration(days: 90)),
        ),
      ],
    );
    expect(closed(UntreatedOutcome.elsewhere), isEmpty);
    expect(closed(UntreatedOutcome.watching), hasLength(1));
  });

  test('impacted and milk teeth are in the report', () {
    final items = _report([
      _chart('48', condition: ToothCondition.impacted),
      _chart('75', condition: ToothCondition.caries),
    ]);
    expect(items, hasLength(2));
    final w = ReportLanguage.english.words;
    expect(w.nameOf('48'), 'Lower right wisdom tooth');
    expect(w.nameOf('75'), 'Lower left back milk tooth');
  });

  test('teeth that read the same share a block, others do not', () {
    final items = _report(
      [
        _chart('16', condition: ToothCondition.caries),
        _chart('17', condition: ToothCondition.caries),
        _chart('26', condition: ToothCondition.caries),
      ],
      [
        _plan('a', 'Filling', teeth: ['16'], price: 900),
        _plan('b', 'Filling', teeth: ['17'], price: 1100),
      ],
    );
    expect(items.map((i) => i.teeth.toSet()), [
      {'16', '17'},
      {'26'},
    ]);
    final page = layoutReport(items, language: ReportLanguage.english);
    expect(page.total, '₹2,000');
    expect(page.cards.first.title, startsWith('Upper right back teeth ('));
  });

  test('one bridge answering two findings is paid for once', () {
    final items = _report(
      [
        _chart('35', condition: ToothCondition.caries),
        _chart('36', condition: ToothCondition.missing),
        _chart('37', condition: ToothCondition.fractured),
      ],
      [
        _plan('a', 'Bridge', teeth: ['35', '36', '37'], price: 24000),
      ],
    );
    expect(items.map((i) => i.condition), {
      ToothCondition.fractured,
      ToothCondition.caries,
      ToothCondition.missing,
    });
    final page = layoutReport(items, language: ReportLanguage.english);
    expect(page.total, '₹24,000');
    expect(page.cards.expand((c) => c.costs).where((c) => c.amount != null), [
      (name: 'Bridge', amount: '₹24,000'),
    ]);
    // With the block that carried the price taken out, the next one does.
    final less = layoutReport(
      items,
      language: ReportLanguage.english,
      hidden: {items.first.id},
    );
    expect(less.total, '₹24,000');
  });

  test('a gap with no plan is not raised', () {
    expect(_report([_chart('36', condition: ToothCondition.missing)]), isEmpty);
  });

  test('gum work goes with the bone loss; other work stands alone', () {
    final items = _report(
      [
        _chart('41', condition: ToothCondition.boneLoss),
        _chart('42', condition: ToothCondition.boneLoss),
      ],
      [
        _plan('a', 'Scaling', price: 1500),
        _plan('b', 'Teeth whitening', price: 5000),
      ],
    );
    expect(items.first.condition, ToothCondition.boneLoss);
    expect(items.first.work.single.id, 'a');
    expect(items.last.condition, isNull);
    final page = layoutReport(items, language: ReportLanguage.english);
    expect(page.cards.last.title, 'Other treatment');
    expect(page.cards.last.tooth, isNull);
  });

  test('work we have no words for keeps the dentist\'s own name', () {
    final page = layoutReport(
      _report(const [], [
        _plan('a', 'Night guard', price: 3000),
        _plan('b', 'Something special'),
      ]),
      language: ReportLanguage.marathi,
    );
    expect(page.cards.map((c) => c.text.suggest), [
      'Night guard.',
      'Something special.',
    ]);
    expect(page.unpriced, isTrue);
  });

  test('edits, hidden blocks and hidden costs are followed', () {
    final items = _report(
      [
        _chart('36', condition: ToothCondition.caries),
        _chart('11', condition: ToothCondition.fractured),
      ],
      [
        _plan('a', 'Filling', teeth: ['36'], price: 900),
      ],
    );
    final caries = items.firstWhere(
      (i) => i.condition == ToothCondition.caries,
    );
    final broken = items.firstWhere((i) => i != caries);
    final page = layoutReport(
      items,
      language: ReportLanguage.hindi,
      hidden: {broken.id},
      edits: {caries.id: (found: 'x', suggest: 'y', wait: '')},
      costs: false,
      note: ' hello ',
    );
    expect(page.cards.single.text, (found: 'x', suggest: 'y', wait: ''));
    expect(page.cards.single.costs, isEmpty);
    expect(page.total, isNull);
    expect(page.note, 'hello');
  });

  test('every language says everything the others do', () {
    final en = ReportLanguage.english.words;
    final deva = RegExp(r'[\u0900-\u097F]');
    final latin = RegExp('[A-Za-z]');
    for (final l in ReportLanguage.values) {
      final w = l.words;
      expect(w.conditions.keys.toSet(), en.conditions.keys.toSet());
      expect(w.treatments.keys.toSet(), en.treatments.keys.toSet());
      if (l == ReportLanguage.english) continue;
      final all = [
        w.heading, w.found, w.suggest, w.wait, w.cost, w.total, //
        w.unpriced, w.countedAbove, w.note, w.askDentist, w.footer,
        w.generalCare, w.message('', ''),
        ...w.treatments.values,
        for (final c in w.conditions.values) ...[c.one, c.many, c.wait],
        for (final q in [1, 2, 3, 4, 5, 6, 7, 8])
          for (var n = 1; n <= (q > 4 ? 5 : 8); n++) w.nameOf('$q$n'),
      ];
      for (final s in all) {
        expect(s, matches(deva));
        expect(s, isNot(matches(latin)), reason: s);
      }
    }
  });

  test('the message sent with it never says what is wrong', () {
    for (final l in ReportLanguage.values) {
      final m = l.words.message('Asha', 'Smile Clinic');
      expect(m, contains('Asha'));
      expect(m, contains('Smile Clinic'));
    }
  });
}
