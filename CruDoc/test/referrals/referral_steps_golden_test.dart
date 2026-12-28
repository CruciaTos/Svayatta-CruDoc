// Golden images of the New referral sheet on a phone, one step at a time.
//
// Rendered 393 x 852 at 3x with the bundled Geist and Phosphor fonts.
// Regenerate with:
//   flutter test --update-goldens --tags golden test/referrals
@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_dialogs.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../golden_fonts.dart';
import '../patients/patients_fixtures.dart' show meeraJoshi;

const List<ReferralContact> _contacts = [
  ReferralContact(
    id: 'c_endo',
    name: 'Dr. Anita Kulkarni',
    specialty: 'Endodontist',
  ),
  ReferralContact(
    id: 'c_surg',
    name: 'Dr. Vikas Shah',
    specialty: 'Oral surgeon',
  ),
];

Future<void> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(393, 852) * 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        referralContactsProvider.overrideWithValue(_contacts),
        isDentalProvider.overrideWithValue(true),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: CruTheme.day(),
        home: Builder(
          builder: (context) => Scaffold(
            backgroundColor: CruColors.of(CruAppearance.day).canvas,
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => ReferralEditDialog(initialPatient: meeraJoshi),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.text('Next'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('Step 1, patient', (tester) async {
    await _open(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/referral_step1_patient.png'),
    );
  });

  testWidgets('Step 2, referring to', (tester) async {
    await _open(tester);
    await _next(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/referral_step2_contact.png'),
    );
  });

  testWidgets('Step 3, reason', (tester) async {
    await _open(tester);
    await _next(tester);
    await _next(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/referral_step3_reason.png'),
    );
  });

  testWidgets('Step 4, clinical details', (tester) async {
    await _open(tester);
    await _next(tester);
    await _next(tester);
    await tester.enterText(
      find.byType(EditableText).first,
      'Retreatment 36',
    );
    await tester.pumpAndSettle();
    await _next(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/referral_step4_details.png'),
    );
  });
}
