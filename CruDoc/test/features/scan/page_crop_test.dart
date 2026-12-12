import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/scan/data/docscan/page_crop.dart';

void main() {
  test('a drag never leaves the picture or goes under the minimum', () {
    const whole = kCropWhole;
    final past = dragCrop(whole, CropHandle.topLeft, const Offset(2, 2));
    expect(past.left, closeTo(1 - kCropMinSide, 1e-9));
    expect(past.right, 1.0);
    expect(past.width, closeTo(kCropMinSide, 1e-9));
    final out = dragCrop(whole, CropHandle.right, const Offset(0.5, 0));
    expect(out, whole);
    final moved = dragCrop(
      const Rect.fromLTRB(0.2, 0.2, 0.6, 0.6),
      CropHandle.move,
      const Offset(1, -1),
    );
    expect(moved.right, 1.0);
    expect(moved.top, 0.0);
    expect(moved.width, closeTo(0.4, 1e-9));
  });

  test('corners win over edges and edges over the inside', () {
    const r = Rect.fromLTRB(100, 100, 300, 400);
    expect(hitCrop(r, const Offset(104, 98)), CropHandle.topLeft);
    expect(hitCrop(r, const Offset(200, 105)), CropHandle.top);
    expect(hitCrop(r, const Offset(200, 250)), CropHandle.move);
    expect(hitCrop(r, const Offset(20, 20)), isNull);
  });

  test('pixels stay inside the picture', () {
    expect(cropPixels(const Rect.fromLTRB(0.5, 0.5, 1, 1), 101, 51), (
      51,
      26,
      50,
      25,
    ));
    expect(cropIsWhole(const Rect.fromLTRB(0.001, 0, 1, 0.999)), isTrue);
    expect(cropIsWhole(const Rect.fromLTRB(0.1, 0, 1, 1)), isFalse);
  });
}
