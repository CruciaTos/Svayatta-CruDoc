import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/scan/data/scan_reader.dart';

void main() {
  group('ScanReader.numbersKept', () {
    test('accepts a re-sorted text that keeps every number', () {
      expect(
        ScanReader.numbersKept('Pt c/o pain 36. Amox 500 TDS x5d. BP 120/80', [
          'Presenting complaint\nPain 36\n\nMedicines\n- Amox 500 TDS x5d\n\n'
              'Vitals\nBP 120/80',
        ]),
        isTrue,
      );
    });

    test('rejects a dropped or changed number', () {
      expect(ScanReader.numbersKept('Amox 500 x5d', ['Amox 500']), isFalse);
      expect(ScanReader.numbersKept('Amox 500', ['Amox 250']), isFalse);
    });

    test('rejects an invented number', () {
      expect(
        ScanReader.numbersKept('Amox 500', ['Amox 500 for 5 days']),
        isFalse,
      );
    });

    test('a record date field stands in for the date in the text', () {
      expect(
        ScanReader.numbersKept('Hb 10.2 on 29/10/26', [
          'Hb 10.2',
        ], date: DateTime(2026, 10, 29)),
        isTrue,
      );
    });
  });
}
