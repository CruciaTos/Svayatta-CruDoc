import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/screens/screen_frame.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Starts with [open] windows already up.
class _Windows extends ScreenWindows {
  _Windows(this.open_);
  final List<ScreenWindow> open_;

  @override
  List<ScreenWindow> build() {
    super.build();
    return open_;
  }
}

ScreenWindow _window(int view, [WidgetBuilder? page]) => ScreenWindow(
  view: view,
  id: 'test:$view',
  title: 'Test',
  builder: page ?? (_) => const SizedBox(),
);

void main() {
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('crudoc/screens'), (
          call,
        ) async {
          calls.add(call.method);
          return null;
        });
    ScreenWindows.supported = true;
  });

  tearDown(() => ScreenWindows.supported = false);

  void onWindows(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          await body(t);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 9));
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  Widget app(List<ScreenWindow> windows, Widget home) => ProviderScope(
    overrides: [screenWindowsProvider.overrideWith(() => _Windows(windows))],
    child: MaterialApp(
      theme: CruTheme.day(),
      home: Scaffold(body: home),
    ),
  );

  onWindows('Back on the page closes its window, with no button inside', (
    t,
  ) async {
    final window = _window(
      1,
      (_) => Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              MoveToScreenButton(
                id: 'x',
                title: 'X',
                page: (_) => const SizedBox(),
              ),
              TextButton(
                onPressed: () => leaveRoute(context),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          screenWindowsProvider.overrideWith(() => _Windows([window])),
        ],
        child: ScreenFrame(window: window, onSignOut: () async {}),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(CruIconButton), findsNothing);

    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(calls, contains('close'));
  });

  onWindows('a page moved away shows only the way to it', (t) async {
    await t.pumpWidget(
      app(
        [_window(1)],
        const UnlessOnOtherScreen(
          id: 'test:1',
          top: Text('search'),
          child: Text('the chart'),
        ),
      ),
    );
    expect(find.text('the chart'), findsNothing);
    expect(find.text('search'), findsOneWidget);
    await t.tap(find.text('Show it'));
    await t.pump();
    expect(calls, contains('front'));
  });

  onWindows('no button where another window can’t be opened', (t) async {
    ScreenWindows.supported = false;
    await t.pumpWidget(
      app(
        const [],
        MoveToScreenButton(id: 'x', title: 'X', page: (_) => const SizedBox()),
      ),
    );
    expect(find.byType(CruIconButton), findsNothing);
  });

  onWindows('a page that stays open opens nothing', (t) async {
    await t.pumpWidget(
      app(
        const [],
        MoveToScreenButton(
          id: 'x',
          title: 'X',
          page: (_) => const SizedBox(),
          leave: () async => false,
        ),
      ),
    );
    await t.tap(find.byType(CruIconButton));
    await t.pumpAndSettle();
    expect(calls, isNot(contains('open')));
  });

  onWindows('with every screen used, it says so and stays', (t) async {
    var left = false;
    await t.pumpWidget(
      app(
        [_window(1), _window(2), _window(3)],
        MoveToScreenButton(
          id: 'x',
          title: 'X',
          page: (_) => const SizedBox(),
          leave: () async => left = true,
        ),
      ),
    );
    await t.tap(find.byType(CruIconButton));
    await t.pump();
    expect(find.textContaining('already on 4 screens'), findsOneWidget);
    expect(left, isFalse);
    expect(calls, isNot(contains('open')));
  });
}
