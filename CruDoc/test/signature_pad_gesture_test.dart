import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/signature_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pad lives inside the consent dialog's scroll view. A finger drawn on
/// it must draw, and must not scroll the dialog out from under the hand.
///
/// This is the bug these tests pin down: both the pad and the enclosing
/// scrollable wait for the touch slop, the scrollable wins that race, and the
/// page moves while the stroke is being drawn.
void main() {
  /// The pad, with enough above and below it that the page can scroll.
  Widget harness(SignatureController pad, ScrollController scroll) => MaterialApp(
    theme: CruTheme.day(),
    home: Scaffold(
      body: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            // Short enough that the pad is on screen in the 800x600 test
            // surface, long enough below that the page can still scroll.
            const SizedBox(height: 200, child: Placeholder()),
            SizedBox(width: 300, child: SignaturePad(controller: pad)),
            const SizedBox(height: 900, child: Placeholder()),
          ],
        ),
      ),
    ),
  );

  testWidgets('a vertical stroke on the pad draws and does not scroll', (
    tester,
  ) async {
    final pad = SignatureController();
    final scroll = ScrollController();
    await tester.pumpWidget(harness(pad, scroll));

    expect(pad.isEmpty, isTrue, reason: 'nothing drawn yet');

    // Straight UP the pad. Upward is the direction that actually scrolls:
    // at offset 0 a downward drag is clamped, so it would pass this test
    // even while the bug was present.
    final centre = tester.getCenter(find.byType(SignaturePad));
    final gesture = await tester.startGesture(centre);
    for (var i = 1; i <= 10; i++) {
      await gesture.moveBy(const Offset(0, -6));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      pad.isEmpty,
      isFalse,
      reason: 'the stroke should have been drawn on the pad',
    );
    expect(
      scroll.offset,
      0,
      reason: 'the page must not move while signing',
    );
  });

  testWidgets('a drag outside the pad still scrolls the page', (tester) async {
    final pad = SignatureController();
    final scroll = ScrollController();
    await tester.pumpWidget(harness(pad, scroll));

    // Well above the pad, in the ordinary body of the dialog. Dragging the
    // scroll view by its centre would land on the pad itself.
    await tester.dragFrom(const Offset(400, 80), const Offset(0, -200));
    await tester.pumpAndSettle();

    expect(
      scroll.offset,
      greaterThan(0),
      reason: 'scrolling elsewhere must keep working',
    );
    expect(pad.isEmpty, isTrue, reason: 'and must not draw');
  });

  testWidgets('a stroke starts where the finger landed, not a slop later', (
    tester,
  ) async {
    final pad = SignatureController();
    final scroll = ScrollController();
    await tester.pumpWidget(harness(pad, scroll));

    final topLeft = tester.getTopLeft(find.byType(SignaturePad));
    final start = topLeft + const Offset(10, 10);
    final gesture = await tester.startGesture(start);
    // One move shorter than the touch slop would have been swallowed before.
    await gesture.moveBy(const Offset(4, 4));
    await tester.pump();
    await gesture.moveBy(const Offset(4, 4));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      pad.isEmpty,
      isFalse,
      reason: 'short strokes must register, not be eaten by the slop',
    );
  });
}
