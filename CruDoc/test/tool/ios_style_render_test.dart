import 'dart:io';
import 'dart:ui' as ui;

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/features/mobile/mobile_nav_bar.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _dpr = 2.0;
const _phoneSize = Size(393, 852);
const _outDir = 'build/ios_renders';

void main() {
  setUpAll(() async {
    Directory(_outDir).createSync(recursive: true);
    final loader = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await loader.load();
    debugDefaultTargetPlatformOverride = null;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    LowEndMode.enabled.value = false;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> snap(
    WidgetTester tester,
    GlobalKey boundary,
    String fileName,
  ) async {
    await tester.runAsync(() async {
      final ro =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await ro.toImage(pixelRatio: _dpr);
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_outDir/$fileName').writeAsBytesSync(bd!.buffer.asUint8List());
    });
  }

  Future<BuildContext> pumpHost(
    WidgetTester tester,
    GlobalKey boundary, {
    Widget? body,
  }) async {
    tester.view.devicePixelRatio = _dpr;
    tester.view.physicalSize = _phoneSize * _dpr;
    tester.view.viewPadding = const FakeViewPadding(
      top: 59 * _dpr,
      bottom: 34 * _dpr,
    );
    tester.view.padding = const FakeViewPadding(
      top: 59 * _dpr,
      bottom: 34 * _dpr,
    );
    addTearDown(tester.view.reset);

    late BuildContext captured;
    await tester.pumpWidget(
      ProviderScope(
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: CruTheme.day(),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  captured = context;
                  return body ?? const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return captured;
  }

  testWidgets('renders iOS date picker panel in light theme', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final boundary = GlobalKey();
    final ctx = await pumpHost(tester, boundary);

    final future = pickDate(
      ctx,
      initialDate: DateTime(2026, 12, 15),
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Visit date',
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await snap(tester, boundary, 'date_picker_ios.png');

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(await future, isNotNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renders iOS time picker panel in light theme', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final boundary = GlobalKey();
    final ctx = await pumpHost(tester, boundary);

    final future = pickTime(
      ctx,
      initialTime: const TimeOfDay(hour: 15, minute: 30),
      helpText: 'Start time',
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await snap(tester, boundary, 'time_picker_ios.png');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await future, isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renders destructive showCruConfirm on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final boundary = GlobalKey();
    final ctx = await pumpHost(tester, boundary);

    final future = showCruConfirm(
      ctx,
      title: 'Delete appointment?',
      message: 'This visit will be removed from your schedule.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    await snap(tester, boundary, 'confirm_destructive_ios.png');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await future, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renders showCruActions with 3 actions on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final boundary = GlobalKey();
    final ctx = await pumpHost(tester, boundary);

    final future = showCruActions(
      ctx,
      title: 'Add files',
      actions: [
        CruAction(label: 'Scan a document', onTap: () {}),
        CruAction(label: 'Take a photo', onTap: () {}),
        CruAction(label: 'Remove all', destructive: true, onTap: () {}),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoActionSheet), findsOneWidget);
    await snap(tester, boundary, 'actions_ios.png');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await future;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renders MobileNavPill glass vs LowEndMode solid', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final boundary = GlobalKey();

    Widget busyScene() => Stack(
      children: [
        Positioned.fill(
          child: Column(
            children: [
              Expanded(child: Container(color: const Color(0xFF1D3591))),
              Expanded(child: Container(color: const Color(0xFF15803D))),
              Expanded(child: Container(color: const Color(0xFFB45309))),
              Expanded(child: Container(color: const Color(0xFF7E3FC2))),
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: Container(color: const Color(0xFF0369A1))),
                    Expanded(child: Container(color: const Color(0xFFDC2626))),
                    Expanded(child: Container(color: const Color(0xFF0F766E))),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 40,
          child: MobileNavBar.selection(
            selected: 1,
            onSelect: (_) {},
            items: const [
              MobileNavItem('Home', CruIcons.home),
              MobileNavItem('Schedule', CruIcons.calendar),
              MobileNavItem('Patients', CruIcons.patients),
              MobileNavItem('Tasks', CruIcons.check),
              MobileNavItem('More', CruIcons.more),
            ],
          ),
        ),
      ],
    );

    LowEndMode.enabled.value = false;
    await pumpHost(tester, boundary, body: busyScene());
    expect(
      find.descendant(
        of: find.byType(MobileNavPill),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    await snap(tester, boundary, 'nav_pill_ios_glass.png');

    LowEndMode.enabled.value = true;
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(MobileNavPill),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    await snap(tester, boundary, 'nav_pill_ios_low_end_solid.png');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('renders Material date picker when platform is not overridden', (
    tester,
  ) async {
    final boundary = GlobalKey();
    final ctx = await pumpHost(tester, boundary);

    final future = pickDate(
      ctx,
      initialDate: DateTime(2026, 12, 15),
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2030, 12, 31),
      helpText: 'Visit date',
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoDatePicker), findsNothing);
    expect(find.byType(CalendarDatePicker), findsOneWidget);
    await snap(tester, boundary, 'date_picker_material.png');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await future, isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
