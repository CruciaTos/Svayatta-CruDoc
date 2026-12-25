import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_pictures.dart';

const _teeth = [
  ...DentalChart.adultUpper,
  ...DentalChart.adultLower,
  ...DentalChart.childUpper,
  ...DentalChart.childLower,
];

void main() {
  test('every tooth has a picture for every finding and treatment', () {
    final missing = <String>{};
    void need(String path) {
      if (!File(path).existsSync()) missing.add(path);
    }

    for (final n in _teeth) {
      final s = ToothSpec.of(n);
      for (final c in [null, ...ToothCondition.values]) {
        need(ToothPictures.card(s, condition: c));
      }
      // Cards are per tooth: there are none for braces or aligners.
      for (final t in ToothTreatment.perTooth) {
        need(ToothPictures.card(s, treatment: t));
      }
      for (final c in [null, ...ToothCondition.values]) {
        for (final t in [null, ...ToothTreatment.values]) {
          final v = ToothVisual(
            number: n,
            state: ToothState.healthy,
            condition: c,
            treatment: t,
          );
          for (final side in ToothSide.values) {
            need(ToothPictures.view(s, side, v));
          }
        }
      }
    }
    expect(_teeth.length, 52);
    expect(missing, isEmpty);
  });

  test('right-side teeth mirror the same tooth on the left', () {
    for (final (left, right) in [('27', '17'), ('36', '46'), ('65', '55')]) {
      final l = ToothPictures.source(ToothSpec.of(left));
      final r = ToothPictures.source(ToothSpec.of(right));
      expect(l.$1, r.$1);
      expect(l.$2, isFalse);
      expect(r.$2, isTrue);
    }
  });

  test('outlines are full unit shapes the size of the drawn tooth', () {
    for (final n in [...DentalChart.adultUpper, ...DentalChart.adultLower]) {
      final s = ToothSpec.of(n);
      final o = ToothPictures.outline(s);
      expect(o.md, closeTo(s.md, 1), reason: n);
      expect(o.bl, closeTo(s.bl, 1), reason: n);
      expect(o.points.length, 36);
      final box = Rect.fromLTRB(
        o.points.map((p) => p.dx).reduce((a, b) => a < b ? a : b),
        o.points.map((p) => p.dy).reduce((a, b) => a < b ? a : b),
        o.points.map((p) => p.dx).reduce((a, b) => a > b ? a : b),
        o.points.map((p) => p.dy).reduce((a, b) => a > b ? a : b),
      );
      expect(box.width, closeTo(2, 0.08), reason: n);
      expect(box.height, closeTo(2, 0.08), reason: n);
    }
  });
}
