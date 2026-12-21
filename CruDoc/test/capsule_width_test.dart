// A capsule button must be as wide as its label, not as wide as whatever
// box it is dropped into. It used to centre its row with the container's own
// `alignment`, and a Container that aligns its child fills every bounded
// width it is offered — so in a Wrap each capsule took the whole row and the
// buttons stacked one per line instead of sitting side by side.
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hostWidth = 400.0;

  Widget host(Widget child) => MaterialApp(
    theme: CruTheme.day(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: hostWidth,
          // Loosened on the way in. A bare SizedBox hands its child a tight
          // 400, and then a capsule asked to be 300 wide comes out 400 and
          // the test measures the host instead of the widget.
          child: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );

  List<Size> capsuleSizes(WidgetTester tester) => tester
      .widgetList<CruCapsuleButton>(find.byType(CruCapsuleButton))
      .map((b) => tester.getSize(find.byWidget(b)))
      .toList();

  testWidgets('a row of capsules keeps each one label-width', (tester) async {
    await tester.pumpWidget(
      host(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruCapsuleButton(label: 'Date', onPressed: () {}),
            const SizedBox(width: CruSpace.s8),
            CruCapsuleButton(label: 'Time', onPressed: () {}),
          ],
        ),
      ),
    );

    final widths = capsuleSizes(tester).map((s) => s.width).toList();
    expect(widths, hasLength(2));
    // A Row hands out unbounded width, so this is the natural width and was
    // never wrong. It is the yardstick the Wrap case is measured against.
    for (final w in widths) {
      expect(w, lessThan(hostWidth / 2));
    }
  });

  testWidgets('capsules in a Wrap sit side by side, not stacked', (
    tester,
  ) async {
    Future<List<double>> naturalWidths() async {
      await tester.pumpWidget(
        host(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CruCapsuleButton(label: 'Date', onPressed: () {}),
              CruCapsuleButton(label: 'Time', onPressed: () {}),
            ],
          ),
        ),
      );
      return capsuleSizes(tester).map((s) => s.width).toList();
    }

    final natural = await naturalWidths();

    await tester.pumpWidget(
      host(
        Wrap(
          spacing: CruSpace.s8,
          children: [
            CruCapsuleButton(label: 'Date', onPressed: () {}),
            CruCapsuleButton(label: 'Time', onPressed: () {}),
          ],
        ),
      ),
    );

    final inWrap = capsuleSizes(tester);
    expect(inWrap, hasLength(2));

    // Each capsule is its own width, not the width of the row it is in.
    for (var i = 0; i < inWrap.length; i++) {
      expect(
        inWrap[i].width,
        moreOrLessEquals(natural[i], epsilon: 0.5),
        reason: 'a capsule in a Wrap must be as wide as the same capsule '
            'in a Row; filling the row is the stacking bug',
      );
    }

    // Both fit on one line, so they share a top edge.
    final tops = tester
        .widgetList<CruCapsuleButton>(find.byType(CruCapsuleButton))
        .map((b) => tester.getTopLeft(find.byWidget(b)).dy)
        .toList();
    expect(tops.first, moreOrLessEquals(tops.last, epsilon: 0.5));
  });

  testWidgets('a capsule given a width of its own still centres its label', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 300,
          child: CruCapsuleButton(label: 'Date', onPressed: () {}),
        ),
      ),
    );

    expect(capsuleSizes(tester).single.width, 300);
    // The capsule spans 0..300 inside a host pinned to the left edge.
    expect(tester.getCenter(find.text('Date')).dx, moreOrLessEquals(150, epsilon: 0.5));
  });

  testWidgets('a squeezed capsule ellipsizes instead of overflowing', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 90,
          child: CruCapsuleButton(
            label: 'Send the whole treatment plan',
            onPressed: () {},
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(capsuleSizes(tester).single.width, 90);
  });
}
