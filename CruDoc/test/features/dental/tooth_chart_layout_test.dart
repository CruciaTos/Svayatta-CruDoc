import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_art.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_2d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chart teeth are as long as their row allows and never overlap', () {
    for (final child in [false, true]) {
      final (upper, lower) = ToothSpec.arches(child: child);
      for (final n in [...upper, ...lower]) {
        final s = ToothSpec.of(n);
        final b = BuccalShape.of(s, k: 1, cx: 0, edgeY: 0);
        expect(b.silhouette.getBounds().height, lessThan(s.crown + s.root + 0.6), reason: n);
      }
      for (final width in [360.0, 800.0, 1100.0]) {
        for (final row in toothChartBoxes(width, child: child)) {
          for (var i = 1; i < row.length; i++) {
            expect(row[i].left, greaterThanOrEqualTo(row[i - 1].right - 0.01), reason: '$child $width $i');
          }
        }
      }
    }
  });
}
