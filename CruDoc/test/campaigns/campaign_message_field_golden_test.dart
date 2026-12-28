// Golden image of the campaign message box: what the doctor writes, and
// what the tokens look like while they write it.
//
// Rendered 393 wide at 3x with the bundled Geist and Phosphor fonts.
// Regenerate with:
//   flutter test --update-goldens --tags golden test/campaigns
@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/campaigns/presentation/campaign_message_field.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../golden_fonts.dart';

Future<void> _pump(WidgetTester tester, String text) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(393, 420) * 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: CruTheme.day(),
      home: Scaffold(
        backgroundColor: CruColors.of(CruAppearance.day).surface,
        body: Padding(
          padding: const EdgeInsets.all(CruSpace.s20),
          child: CampaignMessageField(
            controller: CampaignMessageController(text: text),
            maxLines: 6,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('Empty, showing the hint', (tester) async {
    await _pump(tester, '');
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/campaign_message_empty.png'),
    );
  });

  testWidgets('Written, with the names picked out', (tester) async {
    await _pump(
      tester,
      'Dear [Patient name],\n\n'
      'We are holding a free checkup camp at [Clinic name] this Sunday, '
      '9 AM to 1 PM. Walk in any time.\n\n'
      'Best regards,\n[Your name]',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/campaign_message_written.png'),
    );
  });
}
