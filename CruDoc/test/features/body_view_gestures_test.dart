import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _View extends Fake implements PlatformViewController {
  @override
  int get viewId => 0;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}

  @override
  Future<void> clearFocus() async {}
}

/// Two gestures under one type name put a red error where the 3D body goes.
void main() {
  for (final inPage in [true, false]) {
    testWidgets('Flutter takes the 3D body’s gestures, in a page: $inPage', (
      t,
    ) async {
      await t.pumpWidget(
        PlatformViewSurface(
          controller: _View(),
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          gestureRecognizers: BodyView.gestures(inPage: inPage),
        ),
      );
      expect(t.takeException(), isNull);
      final all = BodyView.gestures(inPage: inPage);
      expect({for (final f in all) f.type}, hasLength(all.length));
    });
  }
}
