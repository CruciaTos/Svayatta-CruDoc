// A patient who has not agreed: their 3D scan is not sent.
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DentalRecord answer(String use, bool agreed, int version) =>
    DentalRecord.create('p1', RecKind.aiConsent, {
      'use': use,
      'agreed': agreed,
      'version': version,
    });

void main() {
  /// Asks as the 3D viewer does, and says what came of it.
  Future<String> ask(
    WidgetTester tester,
    List<DentalRecord> records, {
    String patientId = 'p1',
  }) async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    var outcome = 'waiting';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          patientRecordsProvider.overrideWith((ref, k) async => records),
          patientsStreamProvider.overrideWith((ref) => Stream.value([])),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () async {
                try {
                  outcome =
                      await askScanToSend(context, ref, patientId: patientId)
                      ? 'send'
                      : 'closed';
                } on XrayNotSent catch (e) {
                  outcome = e.message;
                }
              },
              child: const Text('Split'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();
    return outcome;
  }

  testWidgets('a no, or no patient, sends nothing', (tester) async {
    expect(
      await ask(tester, [answer('scan', false, kScanAiConsentVersion)]),
      'This patient said no to the AI looking at their 3D scans.',
    );
    await tester.pumpWidget(const SizedBox());
    expect(
      await ask(tester, const [], patientId: ''),
      contains('Link this scan to a patient first'),
    );
  });

  testWidgets('a yes to X-rays is not a yes to 3D scans', (tester) async {
    expect(await ask(tester, [answer('xray', true, 1)]), 'waiting');
    expect(find.text(kScanAiConsentText), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(kScanAiConsentText), findsNothing);
  });

  testWidgets('a yes to the old words is asked again', (tester) async {
    expect(await ask(tester, [answer('scan', true, 1)]), 'waiting');
    expect(find.text(kScanAiConsentText), findsOneWidget);
  });

  testWidgets('a yes to these words sends', (tester) async {
    expect(
      await ask(tester, [answer('scan', true, kScanAiConsentVersion)]),
      'send',
    );
  });
}
