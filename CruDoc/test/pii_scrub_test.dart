import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/utils/pii_scrub.dart';

void main() {
  group('scrubPii', () {
    test('phone numbers in several formats', () {
      for (final p in [
        '9876543210',
        '98765 43210',
        '+91 98765 43210',
        '+91-9876543210',
        '09876543210',
        '98765-43210',
        '987 654 3210',
      ]) {
        expect(scrubPii('call $p now'), 'call [phone] now', reason: p);
      }
    });

    test('a 12 digit run with the 91 prefix is removed (as an id)', () {
      expect(scrubPii('no 919876543210.'), 'no [id].');
    });

    test('email, Aadhaar, ABHA and PAN', () {
      expect(scrubPii('mail a.b+c@clinic.co.in.'), 'mail [email].');
      expect(scrubPii('id 1234 5678 9012'), 'id [id]');
      expect(scrubPii('id 123456789012'), 'id [id]');
      expect(scrubPii('abha 12-3456-7890-1234'), 'abha [id]');
      expect(scrubPii('abha 12345678901234'), 'abha [id]');
      expect(scrubPii('pan abcde1234f'), 'pan [id]');
    });

    test('leaves dates, amounts and ids that are not identifiers', () {
      const t =
          'On 2026-12-17 at 10:30 paid 15000, bill 4821, uuid '
          '3f2a-1234-5678-9012-abcd, ts 1765843200000.';
      expect(scrubPii(t), t);
    });

    test('names: full, partial, any case, whole words only', () {
      expect(
        scrubPii(
          'Rahul Sharma came. rahul said SHARMA ok.',
          names: ['Rahul Sharma'],
        ),
        'the patient came. the patient said the patient ok.',
      );
      // Not inside a longer word.
      expect(
        scrubPii('He lives in Rahulpur.', names: ['Rahul Sharma']),
        'He lives in Rahulpur.',
      );
      // Parts under 3 letters are left alone.
      expect(scrubPii('Ms Li and Dr Ng', names: ['Li Ng']), 'Ms Li and Dr Ng');
      // Hyphenated parts.
      final hy = scrubPii('Anna-Marie went', names: ['Anna-Marie Joshi']);
      expect(hy.contains('Anna') || hy.contains('Marie'), isFalse);
    });

    test('names and numbers together', () {
      expect(
        scrubPii('Asha Patil, 98765 43210, asha@x.com', names: ['Asha Patil']),
        'the patient, [phone], [email]',
      );
    });
  });
}
