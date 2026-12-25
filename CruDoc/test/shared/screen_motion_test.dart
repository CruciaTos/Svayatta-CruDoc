import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/lazy_rows.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget home) => MaterialApp(
  theme: CruTheme.day().copyWith(
    platform: TargetPlatform.android,
    pageTransitionsTheme: CruPageMotion.theme,
  ),
  home: home,
);

void _phone(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(400, 800);
  addTearDown(tester.view.reset);
}

class _Host extends StatefulWidget {
  const _Host(this.starts);

  final List<bool> starts;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool ready = false;

  void show() => setState(() => ready = true);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: StagePage(
      ready: ready,
      label: 'Preparing 3D view',
      back: const Text('back'),
      builder: (context, start) {
        widget.starts.add(start);
        return start ? const Text('teeth') : const SizedBox.expand();
      },
    ),
  );
}

void main() {
  testWidgets('a slow first frame does not eat the slide', (tester) async {
    _phone(tester);
    PacedSimulation.enabled = true;
    addTearDown(() => PacedSimulation.enabled = false);
    await tester.pumpWidget(_app(const Text('first')));
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          CruPageRoute<void>(
            builder: (_) => const SizedBox.expand(key: Key('second')),
          ),
        );
    await tester.pump();
    // Building the page took 300 of the slide's 340 ms.
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(find.byKey(const Key('second'))).dx, greaterThan(150));
    var last = 400.0;
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final x = tester.getTopLeft(find.byKey(const Key('second'))).dx;
      expect(x, lessThanOrEqualTo(last));
      last = x;
    }
    expect(last, 0);
    // And back out, all the way.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const Key('second')), findsNothing);
  });

  testWidgets('sheets still open, take a value and close', (tester) async {
    _phone(tester);
    late BuildContext at;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            at = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final result = showCruSheet<int>(
      context: at,
      builder: (context) => TextButton(
        onPressed: () => Navigator.pop(context, 7),
        child: const Text('take'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('take'));
    await tester.pumpAndSettle();
    expect(await result, 7);
    expect(find.text('take'), findsNothing);
  });

  testWidgets('the 3D page starts after the stage has arrived, and shows '
      'when ready', (tester) async {
    _phone(tester);
    final starts = <bool>[];
    await tester.pumpWidget(_app(const Text('patient')));
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(StageRoute<void>(builder: (_) => _Host(starts)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(starts, everyElement(isFalse));
    expect(find.text('teeth'), findsNothing);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('teeth'), findsOneWidget);
    expect(find.text('back'), findsOneWidget);

    tester.state<_HostState>(find.byType(_Host)).show();
    await tester.pumpAndSettle();
    expect(find.text('back'), findsNothing);
    expect(find.text('Preparing 3D view'), findsNothing);

    // Going back: the stage has closed over the view before the screen fades.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    expect(find.text('teeth').hitTestable(), findsNothing);
    expect(find.text('teeth'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('patient'), findsOneWidget);
    expect(find.byType(_Host), findsNothing);
  });

  testWidgets('a 3D page that never answers is shown anyway', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const Text('patient')));
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(StageRoute<void>(builder: (_) => _Host([])));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('back'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('back'), findsNothing);
    expect(find.text('teeth'), findsOneWidget);
  });

  testWidgets('long lists open with the first rows and grow to the end', (
    tester,
  ) async {
    _phone(tester);
    final built = <int>{};
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: LazyRows(
              count: 300,
              builder: (_, i) {
                built.add(i);
                return SizedBox(height: 60, child: Text('row $i'));
              },
            ),
          ),
        ),
      ),
    );
    expect(built.length, 14);
    expect(find.text('row 13'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(built.length, lessThan(60));
    await tester.dragUntilVisible(
      find.text('row 299'),
      find.byType(SingleChildScrollView),
      const Offset(0, -600),
      maxIteration: 100,
    );
    expect(built.length, 300);
  });
}
