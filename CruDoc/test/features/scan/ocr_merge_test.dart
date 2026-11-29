import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/scan/data/ocr/ocr_merge.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';

/// A line at [top], from [left] to [right], 0.03 tall.
OcrLine line(
  String text,
  double top, {
  double left = 0.1,
  double right = 0.6,
  double? confidence,
}) => OcrLine(
  text,
  box: Rect.fromLTRB(left, top, right, top + 0.03),
  confidence: confidence,
);

List<String> texts(List<OcrLine> lines) => [for (final l in lines) l.text];

void main() {
  group('devanagariShare', () {
    test('counts letters and digits only', () {
      expect(devanagariShare('रोगी का नाम: '), 1);
      expect(devanagariShare('Patient Name'), 0);
      expect(devanagariShare('।  --  :'), 0);
      expect(devanagariShare('दवा Tab'), closeTo(0.5, 0.01));
    });
  });

  group('mergeReadings', () {
    test('takes the Hindi reading of a Hindi line, keeping the other', () {
      final merged = mergeReadings(
        [line('Xlclt dl dl4', 0.1, confidence: 0.3)],
        [line('रोगी का नाम', 0.101, confidence: 0.9)],
      );
      expect(texts(merged), ['रोगी का नाम']);
      expect(merged.single.alternates, ['Xlclt dl dl4']);
      expect(merged.single.confidence, 0.9);
    });

    test('takes the Latin reading of a Latin line', () {
      final merged = mergeReadings(
        [line('Tab Paracetamol 650 mg', 0.2)],
        [line('Tab Paracetarnol 65O mg', 0.2)],
      );
      expect(texts(merged), ['Tab Paracetamol 650 mg']);
      expect(merged.single.alternates, ['Tab Paracetarnol 65O mg']);
    });

    test('one stray Devanagari glyph does not win', () {
      final merged = mergeReadings(
        [line('Age 45', 0.2)],
        [line('Age 4५', 0.2)],
      );
      expect(texts(merged), ['Age 45']);
    });

    test('equal readings leave no alternate', () {
      final merged = mergeReadings(
        [line('Follow up', 0.2)],
        [line('Follow up', 0.2)],
      );
      expect(merged.single.alternates, isEmpty);
    });

    test('keeps lines only one reader saw, each once, in reading order', () {
      final merged = mergeReadings(
        [line('City Clinic', 0.1), line('Rx', 0.5)],
        [line('City Clinic', 0.1), line('बुखार और खांसी', 0.3)],
      );
      expect(texts(merged), ['City Clinic', 'बुखार और खांसी', 'Rx']);
    });

    test('the same words slightly apart are one line', () {
      final merged = mergeReadings(
        [line('Total 450', 0.100)],
        [line('Total 450', 0.125)],
      );
      expect(texts(merged), ['Total 450']);
    });

    test('the same words far apart are two lines', () {
      final merged = mergeReadings(
        [line('Total 450', 0.1)],
        [line('Total 450', 0.8)],
      );
      expect(merged, hasLength(2));
    });

    test('neighbouring lines on a skewed page pair with their own', () {
      // Boxes half overlap the neighbour.
      final merged = mergeReadings(
        [line('first line', 0.100), line('second line', 0.118)],
        [line('first 1ine', 0.101), line('second 1ine', 0.119)],
      );
      expect(texts(merged), ['first line', 'second line']);
      expect(merged[0].alternates, ['first 1ine']);
      expect(merged[1].alternates, ['second 1ine']);
    });

    test('a short Hindi fragment does not replace a whole line', () {
      final merged = mergeReadings(
        [line('Diagnosis: viral fever since 3 days', 0.2, right: 0.9)],
        [line('बुखार', 0.2, right: 0.25)],
      );
      expect(texts(merged), ['Diagnosis: viral fever since 3 days']);
      expect(merged.single.alternates, ['बुखार']);
    });

    test('a Hindi line split in two replaces the joined Latin misreading', () {
      final merged = mergeReadings(
        [line('qwz xkv prt lmn', 0.2, right: 0.9)],
        [
          line('रोगी का नाम', 0.2, right: 0.52),
          line('सोहम कुमार', 0.2, left: 0.55, right: 0.9),
        ],
      );
      expect(texts(merged), ['रोगी का नाम', 'सोहम कुमार']);
      expect(merged.first.alternates, ['qwz xkv prt lmn']);
    });

    test('a Latin line split in two absorbs into the joined winner', () {
      final merged = mergeReadings(
        [
          line('abc', 0.2, right: 0.45),
          line('def', 0.2, left: 0.5, right: 0.9),
        ],
        [line('दवा दिन में दो बार', 0.2, right: 0.9)],
      );
      expect(texts(merged), ['दवा दिन में दो बार']);
      expect(merged.single.alternates, containsAll(['abc', 'def']));
    });

    test('lines without positions are not paired, and duplicates drop', () {
      final merged = mergeReadings(
        const [OcrLine('Name')],
        const [OcrLine('Name'), OcrLine('Age')],
      );
      expect(texts(merged), ['Name', 'Age']);
    });

    test('either reader may see nothing', () {
      expect(texts(mergeReadings([line('a', 0.1)], const [])), ['a']);
      expect(texts(mergeReadings(const [], [line('ब', 0.1)])), ['ब']);
      expect(mergeReadings(const [], const []), isEmpty);
    });
  });

  group('inReadingOrder', () {
    test('top to bottom, then left to right within a row', () {
      final ordered = inReadingOrder([
        line('below', 0.30),
        line('right', 0.100, left: 0.6, right: 0.9),
        line('left', 0.108, left: 0.1, right: 0.3),
      ]);
      expect(texts(ordered), ['left', 'right', 'below']);
    });

    test('lines a full height apart are separate rows', () {
      final ordered = inReadingOrder([
        line('second', 0.135, left: 0.1),
        line('first', 0.100, left: 0.5, right: 0.9),
      ]);
      expect(texts(ordered), ['first', 'second']);
    });

    test('lines without a position keep their order at the end', () {
      final ordered = inReadingOrder([
        const OcrLine('x'),
        line('top', 0.1),
        const OcrLine('y'),
      ]);
      expect(texts(ordered), ['top', 'x', 'y']);
    });
  });
}
