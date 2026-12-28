import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_form.dart';
import 'package:doctor_management_app/features/revenue/data/payment_receipt.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _created = DateTime(2025, 6, 10, 9, 30);

Patient _patient(DateTime dob, {String notes = '', String gender = 'Female'}) =>
    Patient(
      id: 'p',
      firstName: 'Asha',
      lastName: 'Rao',
      phone: '9876543210',
      gender: gender,
      dateOfBirth: dob,
      diagnosis: const [],
      notes: notes,
      packageBalance: 0,
      isArchived: false,
      createdAt: _created,
      updatedAt: _created,
    );

void main() {
  group('unknown date of birth', () {
    test('every placeholder reads as unknown', () {
      final placeholders = [
        _patient(DateTime(2025, 6, 10)),
        // A missing value read back as "now".
        _patient(DateTime(2025, 8, 1)),
        _patient(
          DateTime(1995),
          notes: 'Added quickly. Details to be completed.',
        ),
        _patient(DateTime(1995), notes: 'Added from a radiology referral'),
        _patient(
          DateTime(2025, 6, 9),
          notes: '$dobMissingNote\nImported from a.csv on 09/06/2025',
        ),
      ];
      for (final p in placeholders) {
        expect(p.age, isNull, reason: '${p.dateOfBirth} ${p.notes}');
        expect(p.knownDateOfBirth, isNull);
        expect(missingDetails(p), ['date of birth']);
        expect(patientDetailsPending(p), isTrue);
        expect(PatientFormat.ageSex(p), 'F');
      }
    });

    test('real dates stay known', () {
      expect(_patient(DateTime(1995)).age, isNotNull);
      expect(
        _patient(DateTime(1988, 3, 4), notes: quickAddNote).age,
        isNotNull,
      );
      // Edited after an import: the old note no longer matters.
      final imported = _patient(
        DateTime(1970, 5, 5),
        notes: '$dobMissingNote\nImported from a.csv on 10/06/2025',
      );
      expect(imported.age, isNotNull);
    });

    test('entering a date on a quick patient clears unknown', () {
      final p = quickPatient('Ravi', phone: '9876543210');
      expect(p.age, isNull);
      expect(p.gender, '');
      final edited = p.copyWith(
        gender: 'Male',
        dateOfBirth: DateTime(1990, 2, 2),
      );
      expect(edited.age, isNotNull);
      expect(patientDetailsPending(edited), isFalse);
    });

    test('age 0 is not mistaken for unknown', () {
      final now = DateTime.now();
      final baby = quickPatient(
        'Baby',
      ).copyWith(dateOfBirth: dobForAge(0, now));
      expect(baby.age, 0);
    });

    test('a receipt prints only what is known', () {
      String? line(Patient p) => paymentReceiptPdfData(
        PaymentReceipt(
          reference: 'r1',
          patientName: p.fullName,
          amount: 500,
          mode: PaymentMode.cash,
          collectedAt: _created,
          lines: const [],
          patient: p,
        ),
      ).patient.ageGender;
      expect(line(_patient(_created)), 'Female');
      expect(line(_patient(_created, gender: '')), isEmpty);
      final known = _patient(DateTime(1990));
      expect(line(known), '${known.age} Y / Female');
    });

    test('unknown sex is flagged', () {
      final p = _patient(DateTime(1990), gender: '');
      expect(missingDetails(p), ['gender']);
    });
  });

  group('phone form', () {
    Future<(GlobalKey<PatientFormState>, List<PatientFormResult>)> pumpForm(
      WidgetTester tester,
    ) async {
      final key = GlobalKey<PatientFormState>();
      final saved = <PatientFormResult>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PatientForm(
                  key: key,
                  formKey: GlobalKey<FormState>(),
                  initialName: 'Maya Patel',
                  initialPhone: '9876543210',
                  onSubmit: saved.add,
                ),
              ),
            ),
          ),
        ),
      );
      return (key, saved);
    }

    testWidgets('no sex: not saved', (tester) async {
      final (key, saved) = await pumpForm(tester);
      expect(key.currentState!.submit(), isFalse);
      await tester.pump();
      expect(find.text('Choose one.'), findsOneWidget);
      expect(saved, isEmpty);
    });

    testWidgets('no age: the date of birth stays unknown', (tester) async {
      final (key, saved) = await pumpForm(tester);
      await tester.tap(find.text('Female'));
      await tester.pump();
      expect(key.currentState!.submit(), isTrue);
      expect(saved.single.dateOfBirth, isNull);
    });

    testWidgets('age only works out the date', (tester) async {
      final (key, saved) = await pumpForm(tester);
      await tester.tap(find.text('Female'));
      await tester.enterText(
        find.descendant(
          of: find.widgetWithText(CruTextField, 'Age'),
          matching: find.byType(TextField),
        ),
        '42',
      );
      await tester.pump();
      expect(key.currentState!.submit(), isTrue);
      expect(saved.single.dateOfBirth!.year, DateTime.now().year - 42);
    });
  });
}
