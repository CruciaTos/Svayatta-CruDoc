import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/domain/drug_groups.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_safety.dart';
import 'package:doctor_management_app/features/dental/presentation/safety_line.dart';
import 'package:doctor_management_app/features/dental/presentation/scan_medicines.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

DentalRecord _history(String medicine) =>
    DentalRecord.create('p', RecKind.omHistory, {
      'medications': [
        {'name': medicine, 'dose': '', 'frequency': ''},
      ],
    });

void main() {
  Future<void> show(
    WidgetTester t, {
    required bool signed,
    List<DentalRecord> history = const [],
    List<DentalRecord> reviews = const [],
    Widget line = const SafetyLine.procedure(
      patientId: 'p',
      procedures: [PlannedProcedure('Extraction')],
    ),
  }) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dentalRulesSignedProvider.overrideWithValue(signed),
          patientRecordsProvider.overrideWith(
            (_, k) async => switch (k.kind) {
              RecKind.omHistory => history,
              RecKind.safetyReview => reviews,
              _ => const [],
            },
          ),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(body: line),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('unsigned, nothing shows', (t) async {
    await show(t, signed: false, history: [_history('Warfarin')]);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('signed, it names the medicine, and opens to the rest', (
    t,
  ) async {
    await show(t, signed: true, history: [_history('Warfarin')]);
    expect(find.textContaining('INR'), findsOneWidget);
    await t.tap(find.byType(SafetyLine));
    await t.pumpAndSettle();
    expect(find.text('Before you start'), findsOneWidget);
    expect(find.text('Reviewed'), findsOneWidget);
  });

  testWidgets('no history on file is said, never passed as fine', (t) async {
    await show(t, signed: true);
    expect(find.byType(Text), findsOneWidget);
    expect(find.textContaining('safe'), findsNothing);
  });

  testWidgets('a review of the same lines goes quiet, of others it does not', (
    t,
  ) async {
    final history = _history('Warfarin');
    final lines = procedureCheck(SafetyHistory.of(history.data), const [
      PlannedProcedure('Extraction'),
    ]).lines;
    DentalRecord review(List<String> shown) => DentalRecord.create(
      'p',
      RecKind.safetyReview,
      {'about': 'Extraction', 'shown': shown, 'byName': 'Dr Rao'},
    );
    await show(t, signed: true, history: [history], reviews: [review(lines)]);
    expect(find.textContaining('Reviewed by Dr Rao'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await show(
      t,
      signed: true,
      history: [history],
      reviews: [
        review(const ['Something else']),
      ],
    );
    expect(find.textContaining('Reviewed by'), findsNothing);
  });

  testWidgets('a prescription is checked against what they take', (t) async {
    await show(
      t,
      signed: true,
      history: [_history('Warfarin')],
      line: const SafetyLine.prescription(
        patientId: 'p',
        medicines: ['Metrogyl 400'],
      ),
    );
    expect(find.textContaining('warfarin'), findsOneWidget);
  });

  test('the visit reason is read as procedures', () {
    expect(
      [
        for (final p in proceduresIn('Extraction, Crown (estimated ₹4500)'))
          p.name,
      ],
      ['Extraction', 'Crown'],
    );
    expect(proceduresIn(' '), isEmpty);
  });

  test('visit checks come only from signed rules and a real history', () {
    const visits = [
      (id: 'v1', patientId: 'p', treatment: 'Extraction'),
      (id: 'v2', patientId: 'q', treatment: 'Extraction'),
    ];
    final history = [_history('Warfarin')];
    expect(procedureChecksFor(visits, history, signed: false), isEmpty);
    expect(procedureChecksFor(visits, history, signed: true).keys, ['v1']);
  });

  testWidgets('a guess from a scan is not ticked', (t) async {
    final found = medicinesInScan('Tab Ecosprin 75\nTab Warferin 2mg');
    List<String>? got;
    await t.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => got = await showDialog<List<String>>(
                context: context,
                builder: (_) => ScannedMedicinesDialog(found: found),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.textContaining('Check it'), findsOneWidget);
    await t.tap(find.text('Add 1'));
    await t.pumpAndSettle();
    expect(got, ['Tab Ecosprin 75']);
  });
}
