// Golden images of the Morning huddle: the desktop card and list, and the
// phone page. Regenerate with:
//   flutter test --update-goldens --tags golden test/dashboard
@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_huddle.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'dashboard_fixtures.dart';
import 'dashboard_harness.dart';
import 'huddle_fixtures.dart';

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'}));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('Desktop card and list', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1148);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      dashboardApp(
        evening: false,
        overrides: [
          ...huddleOverrides(),
          // Suggestions name real dates, so the picture would change every day.
          adviceProvider.overrideWithValue(const []),
        ],
      ),
    );
    await settle(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/huddle_card.png'),
    );
    await tester.tap(find.text("See today's list"));
    await settle(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/huddle_list.png'),
    );
  });

  testWidgets('Phone row and page', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(393, 852) * 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...dashboardOverrides(evening: false),
          ...huddleOverrides(),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: CruTheme.day(),
          home: const Scaffold(
            body: MobileBackdropPage(
              child: SafeArea(child: Column(children: [MobileHuddleRow()])),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('3 of 8 patients have something pending'), findsOneWidget);
    await tester.tap(find.text('Morning huddle'));
    await settle(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/huddle_phone.png'),
    );
  });
}
