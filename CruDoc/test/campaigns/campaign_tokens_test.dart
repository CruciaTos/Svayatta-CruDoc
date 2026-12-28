// What the doctor writes turns into what the sender understands, and back.
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/campaigns/data/services/campaign_tokens.dart';

void main() {
  group('campaignMessageForStorage', () {
    test('turns the written names into the sent ones', () {
      expect(
        campaignMessageForStorage(
          'Dear [Patient name],\n\nCome to [Clinic name].\n\n[Your name]',
        ),
        'Dear {{patient_name}},\n\nCome to {{clinic_name}}.\n\n{{doctor_name}}',
      );
    });

    test('ignores case and spaces inside the brackets', () {
      expect(
        campaignMessageForStorage('Hi [ patient name ] and [CLINIC NAME]'),
        'Hi {{patient_name}} and {{clinic_name}}',
      );
    });

    test('leaves other square brackets alone', () {
      const written = 'Park at the back [see the map] and ask for [Dr Rao]';
      expect(campaignMessageForStorage(written), written);
    });

    test('keeps a message already written in the sent spelling', () {
      expect(
        campaignMessageForStorage('Dear {{patient_name}},'),
        'Dear {{patient_name}},',
      );
    });
  });

  group('campaignMessageForComposer', () {
    test('shows a stored message in plain words', () {
      expect(
        campaignMessageForComposer('Dear {{patient_name}}, from {{clinic_name}}'),
        'Dear [Patient name], from [Clinic name]',
      );
    });

    test('understands the older names too', () {
      expect(
        campaignMessageForComposer('Hi {{first_name}} on {{phone}}'),
        'Hi [First name] on [Phone]',
      );
    });

    test('round-trips what the composer shows', () {
      const written =
          'Dear [Patient name],\n\nSee you at [Clinic name].\n\n[Your name]';
      expect(
        campaignMessageForComposer(campaignMessageForStorage(written)),
        written,
      );
    });
  });

  test('campaignTokenMatches finds only the known names', () {
    final matches = campaignTokenMatches(
      'Dear [Patient name], at [Clinic name]. [Not a token]',
    );
    expect(matches.map((m) => m[0]).toList(), [
      '[Patient name]',
      '[Clinic name]',
    ]);
  });
}
