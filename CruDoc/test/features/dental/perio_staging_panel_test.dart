import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/perio_staging.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

final _day = DateTime(2026, 12, 21);
const _said = 'Measured on X-ray: 32%, tooth 36, ';

Map<String, dynamic> _tooth(int pd) => {
  'pd': List.filled(6, pd),
  'rec': List.filled(6, 0),
  'bop': List.filled(6, false),
};

DentalRecord _exam({bool healthy = false}) =>
    DentalRecord.create('p', RecKind.perio, {
      'teeth': {
        for (final t in ['16', '26', '36']) t: _tooth(healthy ? 1 : 3),
      },
    }, at: _day);

DentalRecord _saved(DentalRecord exam, {int? pct}) => DentalRecord.create(
  'p',
  RecKind.perioDx,
  {'examId': exam.id, 'inputs': PerioDxInputs(boneLossPct: pct).toJson()},
  at: _day,
);

void main() {
  Future<void> show(
    WidgetTester t, {
    DentalRecord? exam,
    DentalRecord? existing,
    int pct = 32,
    Size size = const Size(1000, 1600),
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: PerioStagingPanel(
            exam: exam ?? _exam(),
            existing: existing,
            patient: Patient(
              id: 'p',
              firstName: 'Test',
              lastName: 'Patient',
              phone: '',
              gender: '',
              dateOfBirth: DateTime(1981),
              diagnosis: const [],
              packageBalance: 0,
              isArchived: false,
              createdAt: _day,
              updatedAt: _day,
            ),
            measured: (pct: pct, tooth: '36', date: _day),
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  String field(WidgetTester t) =>
      t.widget<EditableText>(find.byType(EditableText).first).controller.text;

  testWidgets('a new staging starts with the measured bone loss', (t) async {
    await show(t);
    expect(field(t), '32');
    expect(find.textContaining(_said), findsOneWidget);
    expect(find.textContaining('radiographic bone loss 32%'), findsOneWidget);
    expect(find.text('Use 32%'), findsNothing);
    // The dentist's own number wins; the measured one stays one tap away.
    await t.enterText(find.byType(EditableText).first, '40');
    await t.pumpAndSettle();
    expect(find.textContaining('radiographic bone loss 40%'), findsOneWidget);
    await t.tap(find.text('Use 32%'));
    await t.pumpAndSettle();
    expect(field(t), '32');
    expect(find.textContaining('radiographic bone loss 32%'), findsOneWidget);
  });

  testWidgets('what was saved is not changed, only offered', (t) async {
    final exam = _exam();
    await show(t, exam: exam, existing: _saved(exam, pct: 20));
    expect(field(t), '20');
    expect(find.text('Use 32%'), findsOneWidget);
  });

  testWidgets('left empty before stays empty', (t) async {
    final exam = _exam();
    await show(t, exam: exam, existing: _saved(exam));
    expect(field(t), '');
    expect(find.text('Use 32%'), findsOneWidget);
  });

  testWidgets('healthy gums or a normal level are not staged by it', (t) async {
    await show(t, exam: _exam(healthy: true));
    expect(field(t), '');
    expect(find.text('Use 32%'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await show(t, pct: 9);
    expect(field(t), '');
    expect(find.text('Use 9%'), findsOneWidget);
  });

  testWidgets('it fits a small phone', (t) async {
    final exam = _exam();
    await show(
      t,
      exam: exam,
      existing: _saved(exam),
      size: const Size(360, 740),
    );
  });
}
